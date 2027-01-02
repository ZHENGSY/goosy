/* Opt-in data-stack watermark and simultaneous-peak observation
   (GS_STACK_WATERMARK / GS_STACK_WATERMARK_JSON). Off by default: no
   generated code calls this and the default generated C never includes this
   file. When enabled, generated bumps and restores call gs_wm_touch with the
   stack's current top. A program built with -DGS_STACK_WATERMARK* also gets
   the declarations of the snapshot/reset helpers in its --header header.

   Metrics (see docs/goosy-memory-report-schema.md):
     region_high_watermark
       For one region r (one data stack descriptor within a thread program),
       the historical maximum of U_r(t) = max(0, top_r(t) - base_r), where
       base_r is the region's top when it was registered. It persists while
       that region/thread program lives, including across sequential scope
       reuse of the same stack, and resets for a new thread program (a new
       worker or a restarted program).
     M(t) = live_now
       The sum of U_r(t) over all currently live regions of all currently
       active thread programs. A thread program contributes its live regions
       from registration until it leaves; its whole contribution is removed
       on exit (normal or aborted), so it never remains in later M(t).
     program_peak_live_memory = M_peak
       max_t M(t) over the lifetime of the current program instance since the
       main thread program started. It never decreases during that instance
       (except by an explicit gs_wm_reset_peak call) and is reset when a new
       main program instance starts.

   Invariants: per-thread base/high/cur arrays, lookup table, gs_wm_n and
   gs_wm_thread_total are TLS and touched only by that thread program. Global
   gs_wm_total and gs_wm_peak are lock-free atomics: every delta is published
   with an atomic add-fetch, and positive additions refresh gs_wm_peak with an
   atomic max. Because the atomic add-fetch total defines a total order of
   M(t) values T_0..T_n and the thread producing any rising edge T_{i-1} -> T_i
   receives T_i as its add-fetch result, max of all returned results equals
   max_t M(t) exactly without a mutex. Lookup is O(1): indexed block stacks
   map by pointer arithmetic on gs_stks and every registered stack pointer is
   also in a TLS open-addressing hash table (rebuilt only when the registry
   grows, with a linear scan fallback that registers late stacks).

   Lifetime:    gs_wm_leave is idempotent and runs at a thread program's end
   (normal or via the gs_release_regions hook for contained aborts), and at
   goose_exit in --header library builds. It is deliberately NOT called at the
   end of goose_init, so export fn calls after goose_init stay observed.
   Indexed vs dedicated classification uses gs_wm_blockn, captured at the
   thread program's first gs_wm_register right after gs_stack_block. */

#include <stdarg.h>

static GS_TLS uint8_t **gs_wm_base;
static GS_TLS int64_t *gs_wm_high, *gs_wm_cur;
static GS_TLS long gs_wm_cap, gs_wm_n, gs_wm_blockn;
static GS_TLS int64_t gs_wm_thread_total;
static GS_TLS int gs_wm_started;

/* Open-addressing map from gs_regions[i].stack (non-NULL) to registry index i.
   Power-of-two capacity, load factor kept <= 1/2 by rebuilding on register. */
static GS_TLS uintptr_t *gs_wm_hkey;
static GS_TLS long *gs_wm_hval;
static GS_TLS long gs_wm_hcap;

static volatile int64_t gs_wm_total, gs_wm_peak;

#ifdef _MSC_VER
#include <intrin.h>
static int64_t gs_wm_atomic_load(volatile int64_t *p) {
    return (int64_t)InterlockedOr64((volatile LONGLONG *)p, 0);
}
static int64_t gs_wm_atomic_add(volatile int64_t *p, int64_t d) {
    return (int64_t)_InterlockedExchangeAdd64((volatile LONGLONG *)p, (LONGLONG)d) + d;
}
static void gs_wm_atomic_max(volatile int64_t *p, int64_t v) {
    LONGLONG cur = InterlockedOr64((volatile LONGLONG *)p, 0);
    while (v > cur) {
        LONGLONG prev = _InterlockedCompareExchange64((volatile LONGLONG *)p, (LONGLONG)v, cur);
        if (prev == cur) break;
        cur = prev;
    }
}
static void gs_wm_atomic_peak_to(volatile int64_t *p, int64_t v) {
    LONGLONG cur = InterlockedOr64((volatile LONGLONG *)p, 0);
    while (v < cur) {
        LONGLONG prev = _InterlockedCompareExchange64((volatile LONGLONG *)p, (LONGLONG)v, cur);
        if (prev == cur) break;
        cur = prev;
    }
}
#else
static int64_t gs_wm_atomic_load(volatile int64_t *p) {
    return __atomic_load_n(p, __ATOMIC_SEQ_CST);
}
static int64_t gs_wm_atomic_add(volatile int64_t *p, int64_t d) {
    return __atomic_add_fetch(p, d, __ATOMIC_SEQ_CST);
}
static void gs_wm_atomic_max(volatile int64_t *p, int64_t v) {
    int64_t cur = __atomic_load_n(p, __ATOMIC_SEQ_CST);
    while (v > cur && !__atomic_compare_exchange_n(p, &cur, v, 1, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {}
}
static void gs_wm_atomic_peak_to(volatile int64_t *p, int64_t v) {
    int64_t cur = __atomic_load_n(p, __ATOMIC_SEQ_CST);
    while (v < cur && !__atomic_compare_exchange_n(p, &cur, v, 1, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST)) {}
}
#endif

static size_t gs_wm_hash_ptr(uintptr_t p) {
    p ^= p >> 33;
    p *= (uintptr_t)0xff51afd7ed558ccdULL;
    p ^= p >> 33;
    return (size_t)p;
}

/* Rebuilds the TLS hash table over gs_regions[0..gs_wm_n) for the current
   gs_wm_n entries. Called only from gs_wm_register (never from touch). */
static void gs_wm_rehash(void) {
    long target = 64;
    while (target < 2 * (gs_wm_n + 1)) target *= 2;
    uintptr_t *keys = (uintptr_t *)calloc((size_t)target, sizeof(uintptr_t));
    long *vals = (long *)calloc((size_t)target, sizeof(long));
    if (!keys || !vals) {
        free(keys);
        free(vals);
        gs_panic("out of memory allocating stack watermark index");
    }
    free(gs_wm_hkey);
    free(gs_wm_hval);
    gs_wm_hkey = keys;
    gs_wm_hval = vals;
    gs_wm_hcap = target;
    for (long i = 0; i < gs_wm_n; i++) {
        uintptr_t k = (uintptr_t)gs_regions[i].stack;
        if (!k) continue;
        size_t slot = gs_wm_hash_ptr(k) & (size_t)(target - 1);
        while (gs_wm_hkey[slot] && gs_wm_hkey[slot] != k)
            slot = (slot + 1) & (size_t)(target - 1);
        gs_wm_hkey[slot] = k;
        gs_wm_hval[slot] = i;
    }
}

/* Registry index of `stack` for this thread program, or -1 if unknown. */
static long gs_wm_index_of(gs_stack *stack) {
    if (!stack || gs_wm_n == 0) return -1;
    if (gs_wm_hcap > 0) {
        size_t mask = (size_t)(gs_wm_hcap - 1);
        size_t slot = gs_wm_hash_ptr((uintptr_t)stack) & mask;
        while (gs_wm_hkey[slot]) {
            if (gs_wm_hkey[slot] == (uintptr_t)stack) return gs_wm_hval[slot];
            slot = (slot + 1) & mask;
        }
    }
    /* Fallback for a stack whose registration hook has not run yet. */
    for (long i = 0; i < gs_wm_n; i++)
        if (gs_regions[i].stack == stack) return i;
    return -1;
}

/* Marks a thread program's watermark state as begun (once per thread
   program) and records every newly reserved region's initial top as its
   base. The main thread program's first registration resets the global
   lifetime total/peak; a worker or a later program instance starts its
   own TLS arrays afresh. Regions are reserved in gs_stack_block and by each
   dedicated stack init; generated code calls this after each such init,
   before the stack can grow. */
GS_API void gs_wm_register(void) {
    if (!gs_wm_started) {
        gs_wm_started = 1;
        /* Generated code first calls gs_wm_register right after the thread
           program's gs_stack_block: regions registered so far are the block's
           indexed stacks, before any dedicated stack is initialized. */
        gs_wm_blockn = (long)gs_nregions;
        gs_wm_thread_total = 0;
        if (gs_current_thread_id < 0) {
#ifdef _MSC_VER
            _InterlockedExchange64((volatile LONGLONG *)&gs_wm_total, 0);
            _InterlockedExchange64((volatile LONGLONG *)&gs_wm_peak, 0);
#else
            __atomic_store_n(&gs_wm_total, 0, __ATOMIC_SEQ_CST);
            __atomic_store_n(&gs_wm_peak, 0, __ATOMIC_SEQ_CST);
#endif
        }
    }
    if (gs_regions_cap > gs_wm_cap) {
        long cap = gs_regions_cap;
        uint8_t **nb = (uint8_t **)realloc(gs_wm_base, (size_t)cap * sizeof(gs_wm_base[0]));
        int64_t *nh = (int64_t *)realloc(gs_wm_high, (size_t)cap * sizeof(gs_wm_high[0]));
        int64_t *nc = (int64_t *)realloc(gs_wm_cur, (size_t)cap * sizeof(gs_wm_cur[0]));
        if (!nb || !nh || !nc) {
            /* Keep whichever succeeded assigned so leave can free them. */
            if (nb) gs_wm_base = nb;
            if (nh) gs_wm_high = nh;
            if (nc) gs_wm_cur = nc;
            gs_panic("out of memory allocating stack watermark state");
        }
        gs_wm_base = nb;
        gs_wm_high = nh;
        gs_wm_cur = nc;
        for (long i = gs_wm_cap; i < cap; i++) {
            gs_wm_base[i] = NULL;
            gs_wm_high[i] = 0;
            gs_wm_cur[i] = 0;
        }
        gs_wm_cap = cap;
    }
    int changed = 0;
    while (gs_wm_n < gs_nregions) {
        long i = gs_wm_n++;
        gs_wm_base[i] = gs_regions[i].stack ? gs_regions[i].stack->top : gs_regions[i].base;
        gs_wm_high[i] = 0;
        gs_wm_cur[i] = 0;
        changed = 1;
    }
    if (changed || gs_wm_hcap == 0) gs_wm_rehash();
}

/* One top update on a region's descriptor, after a bump or a watermark
   restore. The base is the region's initial top, so the usage excludes the
   region's alignment pad. */
GS_API void gs_wm_touch(gs_stack *stack, uint8_t *top) {
    long i = gs_wm_index_of(stack);
    if (i < 0 && gs_nregions > gs_wm_n) {
        /* A region appeared without a register hook between bumps. */
        gs_wm_register();
        i = gs_wm_index_of(stack);
    }
    if (i < 0 || i >= gs_wm_n || !gs_wm_base) return;
    uint8_t *base = gs_wm_base[i];
    int64_t used = top > base ? (int64_t)(top - base) : 0;
    if (used > gs_wm_high[i]) gs_wm_high[i] = used;
    int64_t delta = used - gs_wm_cur[i];
    if (!delta) return;
    gs_wm_cur[i] = used;
    gs_wm_thread_total += delta;
    int64_t total = gs_wm_atomic_add(&gs_wm_total, delta);
    if (delta > 0) gs_wm_atomic_max(&gs_wm_peak, total);
}

static void gs_wm_name(char *buf, size_t n) {
    if (gs_current_thread_id < 0) snprintf(buf, n, "main");
    else snprintf(buf, n, "worker %lld", (long long)gs_current_thread_id);
}

typedef struct gs_wm_sbuf { char *p; size_t n, cap; int bad; } gs_wm_sbuf;

static void gs_wm_sb_need(gs_wm_sbuf *b, size_t add) {
    if (b->bad) return;
    if (b->n + add + 1 > b->cap) {
        size_t nc = b->cap ? b->cap : 512;
        while (nc < b->n + add + 1) nc *= 2;
        char *np = (char *)realloc(b->p, nc);
        if (!np) { b->bad = 1; return; }
        b->p = np;
        b->cap = nc;
    }
}

static void gs_wm_sb_addn(gs_wm_sbuf *b, const char *s, size_t n) {
    gs_wm_sb_need(b, n);
    if (b->bad) return;
    if (n) memcpy(b->p + b->n, s, n);
    b->n += n;
    b->p[b->n] = 0;
}

static void gs_wm_sb_str(gs_wm_sbuf *b, const char *s) {
    gs_wm_sb_addn(b, s, strlen(s));
}

static void gs_wm_sb_fmt(gs_wm_sbuf *b, const char *fmt, ...) {
    char tmp[256];
    va_list ap;
    va_start(ap, fmt);
    int k = vsnprintf(tmp, sizeof tmp, fmt, ap);
    va_end(ap);
    if (k < 0) { b->bad = 1; return; }
    if ((size_t)k < sizeof tmp) {
        gs_wm_sb_addn(b, tmp, (size_t)k);
        return;
    }
    gs_wm_sb_need(b, (size_t)k);
    if (b->bad) return;
    va_start(ap, fmt);
    vsnprintf(b->p + b->n, (size_t)k + 1, fmt, ap);
    va_end(ap);
    b->n += (size_t)k;
}

/* Builds one single-line JSON object (no trailing newline). Caller frees. */
static char *gs_wm_make_json(const char *rectype, size_t *outlen) {
    char who[40];
    gs_wm_name(who, sizeof who);
    int64_t now = gs_wm_atomic_load(&gs_wm_total);
    int64_t peak = gs_wm_atomic_load(&gs_wm_peak);
    gs_wm_sbuf b = { NULL, 0, 0, 0 };
    gs_wm_sb_str(&b, "{\"version\":1,\"recordType\":\"");
    gs_wm_sb_str(&b, rectype);
    gs_wm_sb_str(&b, "\",\"thread\":\"");
    gs_wm_sb_str(&b, who);
    gs_wm_sb_fmt(&b, "\",\"threadId\":%lld,\"liveNowBytes\":%lld,\"programPeakLiveMemoryBytes\":%lld,\"regions\":[",
                 (long long)gs_current_thread_id, (long long)now, (long long)peak);
    for (long i = 0; i < gs_wm_n; i++)
        gs_wm_sb_fmt(&b, "%s{\"index\":%ld,\"kind\":\"%s\",\"currentBytes\":%lld,\"regionHighWatermarkBytes\":%lld}",
                     i ? "," : "", i, i < gs_wm_blockn ? "indexed" : "dedicated",
                     (long long)gs_wm_cur[i], (long long)gs_wm_high[i]);
    gs_wm_sb_str(&b, "]}");
    if (b.bad || !b.p) {
        free(b.p);
        const char *fallback = "{\"version\":1,\"oom\":true}";
        size_t flen = strlen(fallback);
        b.p = (char *)malloc(flen + 1);
        if (!b.p) { *outlen = 0; return NULL; }
        memcpy(b.p, fallback, flen + 1);
        *outlen = flen;
        return b.p;
    }
    *outlen = b.n;
    return b.p;
}

/* Shared text report body: unchanged format from the original observer. */
static void gs_wm_text_report(void) {
    char who[40];
    gs_wm_name(who, sizeof who);
    int64_t now = gs_wm_atomic_load(&gs_wm_total), peak = gs_wm_atomic_load(&gs_wm_peak);
    fprintf(stderr, "goose stack watermark: %s: program_peak_live_memory %lld bytes, "
                    "live_now %lld bytes across thread programs\n", who, (long long)peak,
            (long long)now);
    for (long i = 0; i < gs_wm_n; i++)
        fprintf(stderr, "goose stack watermark: %s: stack %ld: region_high_watermark %lld bytes\n",
                who, i, (long long)gs_wm_high[i]);
}

/* End-of-thread-program reports (GS_STACK_WATERMARK / GS_STACK_WATERMARK_JSON).
   The JSON line is emitted with a single fprintf call so concurrent worker
   records never interleave. */
GS_API void gs_wm_report(void) {
    gs_wm_text_report();
}

GS_API void gs_wm_report_json(void) {
    size_t len = 0;
    char *s = gs_wm_make_json("exit", &len);
    if (s) {
        fprintf(stderr, "goose stack watermark json: %s\n", s);
        free(s);
    }
}

/* On-demand observation that leaves the thread program registered and keeps
   its high-water marks and M_peak running. */
GS_API void gs_wm_snapshot_report(void) {
    gs_wm_text_report();
}

GS_API void gs_wm_snapshot_json(void) {
    size_t len = 0;
    char *s = gs_wm_make_json("snapshot", &len);
    if (s) {
        fprintf(stderr, "goose stack watermark json: %s\n", s);
        free(s);
    }
}

/* Writes the snapshot JSON object (no prefix, no newline) into buf. Always
   NUL-terminates when buf != NULL and cap > 0, truncating if cap is small.
   Returns the full JSON byte length excluding NUL; call with (NULL, 0) to
   size the buffer first. Safe to call on any thread for its own regions. */
GS_API size_t gs_wm_snapshot_json_buf(char *buf, size_t cap) {
    size_t len = 0;
    char *s = gs_wm_make_json("snapshot", &len);
    if (buf && cap > 0) {
        size_t n = (!s) ? 0 : (len < cap - 1 ? len : cap - 1);
        if (s && n) memcpy(buf, s, n);
        buf[n] = 0;
    }
    free(s);
    return len;
}

/* Resets M_peak to the current live total M(t) (never above concurrent rises),
   so callers can measure peak memory of a later phase independently. */
GS_API void gs_wm_reset_peak(void) {
    int64_t now = gs_wm_atomic_load(&gs_wm_total);
    gs_wm_atomic_peak_to(&gs_wm_peak, now);
}

/* Removes this thread program's contribution from M(t) and releases its
   watermark state. Idempotent: generated thread ends, goose_exit and the
   release hook below all call it without double-subtracting. */
GS_API void gs_wm_leave(void) {
    if (!gs_wm_started && gs_wm_n == 0 && !gs_wm_base && !gs_wm_hcap) return;
    if (gs_wm_thread_total) gs_wm_atomic_add(&gs_wm_total, -gs_wm_thread_total);
    gs_wm_thread_total = 0;
    free(gs_wm_base);
    free(gs_wm_high);
    free(gs_wm_cur);
    free(gs_wm_hkey);
    free(gs_wm_hval);
    gs_wm_base = NULL;
    gs_wm_high = NULL;
    gs_wm_cur = NULL;
    gs_wm_hkey = NULL;
    gs_wm_hval = NULL;
    gs_wm_cap = gs_wm_n = gs_wm_hcap = gs_wm_blockn = 0;
    gs_wm_started = 0;
}

/* Hook the worker teardown path without editing runtime_threads.h's default
   text: calls to gs_release_regions() in runtime_threads (included after this
   file in watermark builds) first run gs_wm_leave(), then the real release.
   The macro is undefined by the assembler immediately after that section. */
#define gs_release_regions() (gs_wm_leave(), gs_release_regions())
