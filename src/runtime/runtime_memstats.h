/* Opt-in data-stack watermark and simultaneous-peak observation
   (GS_STACK_WATERMARK). Off by default: no generated code calls this and the
   default runtime never includes this file. When enabled, generated bumps and
   restores call gs_wm_touch with the stack's current top; each region keeps
   its historical high-water mark, while the sum of live stacks over all thread
   programs is tracked as M(t) and its maximum as M_peak. Profiling only: it
   neither enforces a limit nor changes failure behavior. */

static GS_TLS uint8_t **gs_wm_base;
static GS_TLS int64_t *gs_wm_high, *gs_wm_cur;
static GS_TLS long gs_wm_cap, gs_wm_n;
static GS_TLS int64_t gs_wm_thread_total;
static int64_t gs_wm_total, gs_wm_peak;
#if GS_NEED_THREADS || GS_PAR
static gs_mutex gs_wm_mutex = GS_MUTEX_INIT;
static void gs_wm_lock(void) { gs_mutex_lock(&gs_wm_mutex); }
static void gs_wm_unlock(void) { gs_mutex_unlock(&gs_wm_mutex); }
#else
static void gs_wm_lock(void) {}
static void gs_wm_unlock(void) {}
#endif

/* Records every newly reserved region's initial top as its base. Regions are
   reserved in gs_stack_block and by each dedicated stack init; generated code
   calls this after each such init, before the stack can grow. */
GS_API void gs_wm_register(void) {
    if (gs_current_thread_id < 0 && !gs_wm_base) {
        gs_wm_lock();
        gs_wm_total = 0;
        gs_wm_peak = 0;
        gs_wm_unlock();
    }
    if (gs_regions_cap > gs_wm_cap) {
        long cap = gs_regions_cap;
        gs_wm_base = (uint8_t **)realloc(gs_wm_base, (size_t)cap * sizeof(gs_wm_base[0]));
        gs_wm_high = (int64_t *)realloc(gs_wm_high, (size_t)cap * sizeof(gs_wm_high[0]));
        gs_wm_cur = (int64_t *)realloc(gs_wm_cur, (size_t)cap * sizeof(gs_wm_cur[0]));
        if (!gs_wm_base || !gs_wm_high || !gs_wm_cur)
            gs_panic("out of memory allocating stack watermark state");
        for (long i = gs_wm_cap; i < cap; i++) {
            gs_wm_base[i] = NULL;
            gs_wm_high[i] = 0;
            gs_wm_cur[i] = 0;
        }
        gs_wm_cap = cap;
    }
    while (gs_wm_n < gs_nregions) {
        long i = gs_wm_n++;
        gs_wm_base[i] = gs_regions[i].stack ? gs_regions[i].stack->top : gs_regions[i].base;
        gs_wm_high[i] = 0;
        gs_wm_cur[i] = 0;
    }
}

/* One top update on a region's descriptor, after a bump or a watermark
   restore. The base is the region's initial top, so the usage excludes the
   region's alignment pad. */
GS_API void gs_wm_touch(gs_stack *stack, uint8_t *top) {
    long i;
    for (i = 0; i < gs_wm_n; i++)
        if (gs_regions[i].stack == stack) break;
    if (i >= gs_wm_n) return;
    uint8_t *base = gs_wm_base[i];
    int64_t used = top > base ? (int64_t)(top - base) : 0;
    if (used > gs_wm_high[i]) gs_wm_high[i] = used;
    int64_t delta = used - gs_wm_cur[i];
    if (!delta) return;
    gs_wm_cur[i] = used;
    gs_wm_thread_total += delta;
    gs_wm_lock();
    gs_wm_total += delta;
    if (gs_wm_total > gs_wm_peak) gs_wm_peak = gs_wm_total;
    gs_wm_unlock();
}

/* What a thread program reports as it ends under GS_STACK_WATERMARK: its
   per-stack high-water marks and the simultaneous M(t) maximum so far across
   every thread program. */
GS_API void gs_wm_report(void) {
    char who[40];
    if (gs_current_thread_id < 0) snprintf(who, sizeof who, "main");
    else snprintf(who, sizeof who, "worker %lld", (long long)gs_current_thread_id);
    gs_wm_lock();
    int64_t now = gs_wm_total, peak = gs_wm_peak;
    gs_wm_unlock();
    fprintf(stderr, "goose stack watermark: %s: M_now %lld bytes, M_peak %lld bytes across "
                    "thread programs\n", who, (long long)now, (long long)peak);
    for (long i = 0; i < gs_wm_n; i++)
        fprintf(stderr, "goose stack watermark: %s: stack %ld: high-water %lld bytes\n",
                who, i, (long long)gs_wm_high[i]);
}

/* The thread program leaves the simultaneous total after reporting. */
GS_API void gs_wm_leave(void) {
    gs_wm_lock();
    gs_wm_total -= gs_wm_thread_total;
    gs_wm_unlock();
    gs_wm_thread_total = 0;
    free(gs_wm_base);
    free(gs_wm_high);
    free(gs_wm_cur);
    gs_wm_base = NULL;
    gs_wm_high = NULL;
    gs_wm_cur = NULL;
    gs_wm_cap = gs_wm_n = 0;
}
