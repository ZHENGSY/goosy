/* Direct runtime regression for the opt-in stack watermark observer:
   per-region high-water across sequential reuse, simultaneous M(t)/M_peak
   across main and a live worker, removal of a worker's contribution when it
   exits without calling gs_wm_leave (both normal return and contained
   abort), and fresh high-water state for a new worker thread program. */
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#endif
#define GS_STACK_WATERMARK 1
#define GS_NEED_THREADS 1
#define GS_MAX_STACKS 64
#define GS_STACK_RESERVE (256u << 10)
#define GS_STACK_GAP (64u << 10)
#include "../../src/runtime/runtime.h"
#include "../../src/runtime/runtime_impl.h"
#include "../../src/runtime/runtime_memstats_api.h"
#include "../../src/runtime/runtime_memstats.h"
#include "../../src/runtime/runtime_threads.h"
#undef gs_release_regions

static void check(int ok, const char *what) {
    if (!ok) {
        fprintf(stderr, "runtime memstats check failed: %s\n", what);
        exit(2);
    }
}

static gs_mutex test_mutex = GS_MUTEX_INIT;
static gs_cond test_cond = GS_COND_INIT;
static int worker_touched, gate_open;


typedef struct stream_acc {
    char data[16384];
    size_t n;
    int chunks;
    size_t maxchunk;
} stream_acc;

static void stream_emit(const char *chunk, size_t size, void *ctx) {
    stream_acc *a = (stream_acc *)ctx;
    if (a->n + size <= sizeof a->data) {
        memcpy(a->data + a->n, chunk, size);
        a->n += size;
    }
    a->chunks++;
    if (size > a->maxchunk) a->maxchunk = size;
}

static size_t count_sub(const char *hay, const char *needle) {
    size_t n = 0, l = strlen(needle);
    const char *p = hay;
    while ((p = strstr(p, needle)) != NULL) { n++; p += l; }
    return n;
}

/* Gated concurrent workers: all four hold 10000 bytes live simultaneously
   while main holds another 3000 on a registered region, so an exact lock-free
   M_peak of 43000 must be observed with no lost atomic deltas. */
static gs_mutex peak_mutex = GS_MUTEX_INIT;
static gs_cond peak_cond = GS_COND_INIT;
static int peak_ready, peak_open;

static void worker_hold_peak(uint8_t *args) {
    (void)args;
    gs_stack_block(1);
    gs_wm_register();
    uint8_t *base = GS(0)->top;
    gs_wm_touch(GS(0), base + 10000);
    gs_mutex_lock(&peak_mutex);
    peak_ready++;
    gs_cond_broadcast(&peak_cond);
    while (!peak_open) gs_cond_wait(&peak_cond, &peak_mutex);
    gs_mutex_unlock(&peak_mutex);
    gs_wm_touch(GS(0), base);
    /* Return without gs_wm_leave: gs_release_regions macro in worker teardown
       runs gs_wm_leave, which must not double-subtract (thread_total is 0 now). */
}

static void worker_touch_then_return(uint8_t *args) {
    (void)args;
    gs_stack_block(1);
    gs_wm_register();
    uint8_t *base = GS(0)->top;
    gs_wm_touch(GS(0), base + 4096);
    GS(0)->top = base + 4096;
    check(gs_wm_high[0] == 4096, "worker records its own high-water");
    check(gs_wm_cur[0] == 4096, "worker cur reflects live use");
    gs_mutex_lock(&test_mutex);
    worker_touched = 1;
    gs_cond_broadcast(&test_cond);
    while (!gate_open) gs_cond_wait(&test_cond, &test_mutex);
    gs_mutex_unlock(&test_mutex);
    /* Deliberately no gs_wm_report/gs_wm_leave: gs_thread_main's
       gs_release_regions call must remove this thread program's live
       contribution and free its watermark state. */
}

static void worker_fresh_state(uint8_t *args) {
    (void)args;
    gs_stack_block(1);
    gs_wm_register();
    uint8_t *base = GS(0)->top;
    gs_wm_touch(GS(0), base + 1024);
    check(gs_wm_high[0] == 1024, "new worker program starts with fresh high-water");
    check(gs_wm_cur[0] == 1024, "new worker program starts with zero current use");
}

static void worker_abort(uint8_t *args) {
    (void)args;
    gs_stack_block(1);
    gs_wm_register();
    uint8_t *base = GS(0)->top;
    gs_wm_touch(GS(0), base + 2048);
    GS(0)->top = base + 2048;
    gs_abort_msg((const uint8_t *)"wm abort", 8, __FILE__, __LINE__);
}

int main(void) {
    gs_rt_start(0, NULL, GS_STACK_RESERVE, GS_STACK_GAP, GS_STACK_BUDGET, 96, 16, 0);
    gs_stack_block(2);
    gs_wm_register();
    check(gs_wm_total == 0 && gs_wm_peak == 0, "program lifetime starts at zero");
    check(gs_wm_n == 2, "both main regions registered");

    uint8_t *base0 = GS(0)->top, *base1 = GS(1)->top;

    /* Sequential reuse of one region: high-water is the maximum (8192), not
       the sum (12288), and restoring returns current use and M(t) to zero. */
    gs_wm_touch(GS(0), base0 + 4096);
    check(gs_wm_high[0] == 4096 && gs_wm_cur[0] == 4096 && gs_wm_total == 4096,
          "first sequential use accounted");
    gs_wm_touch(GS(0), base0);
    check(gs_wm_cur[0] == 0 && gs_wm_total == 0 && gs_wm_peak == 4096,
          "restore clears current use, keeps peak");
    gs_wm_touch(GS(0), base0 + 8192);
    check(gs_wm_high[0] == 8192 && gs_wm_cur[0] == 8192 && gs_wm_total == 8192,
          "second sequential use is max, not sum");
    gs_wm_touch(GS(0), base0);
    check(gs_wm_high[0] == 8192 && gs_wm_total == 0 && gs_wm_peak == 8192,
          "high-water persists across reuse within thread program");

    /* Simultaneous regions sum into M(t) and M_peak. */
    gs_wm_touch(GS(0), base0 + 1000);
    gs_wm_touch(GS(1), base1 + 2000);
    check(gs_wm_total == 3000 && gs_wm_peak == 8192, "simultaneous regions sum into M(t)");
    gs_wm_touch(GS(1), base1);
    check(gs_wm_total == 1000, "one region restore lowers M(t)");
    gs_wm_touch(GS(0), base0);
    check(gs_wm_total == 0 && gs_wm_peak == 8192, "M_peak survives restores");

    /* Main live 1000 + worker live 4096; worker exits without leave. */
    gs_wm_touch(GS(0), base0 + 1000);
    int64_t first = gs_thread_spawn(worker_touch_then_return, NULL, 0, 0);
    gs_mutex_lock(&test_mutex);
    while (!worker_touched) gs_cond_wait(&test_cond, &test_mutex);
    gs_mutex_unlock(&test_mutex);
    check(gs_wm_total == 5096, "live worker contributes to M(t)");
    check(gs_wm_peak >= 5096, "simultaneous main+worker peak recorded");
    gs_mutex_lock(&test_mutex);
    gate_open = 1;
    gs_cond_broadcast(&test_cond);
    gs_mutex_unlock(&test_mutex);
    gs_thread_wait(first, NULL, NULL, __FILE__, __LINE__);
    check(gs_wm_total == 1000, "worker exit removes its M(t) contribution");

    /* A new worker thread program gets fresh per-region state. */
    int64_t second = gs_thread_spawn(worker_fresh_state, NULL, 0, 0);
    gs_thread_wait(second, NULL, NULL, __FILE__, __LINE__);
    check(gs_wm_total == 1000, "second worker exit removes its contribution");

    /* A contained worker that aborts still leaves the live total. */
    int64_t third = gs_thread_spawn(worker_abort, NULL, 0, 1);
    uint8_t *msg = NULL;
    int64_t len = 0;
    uint8_t returned = gs_thread_wait(third, &msg, &len, __FILE__, __LINE__);
    check(!returned && msg != NULL, "contained abort reported");
    gs_free_msg(msg);
    check(gs_wm_total == 1000, "aborted worker exit removes its contribution");

    gs_wm_touch(GS(0), base0);
    check(gs_wm_total == 0, "main restore leaves total at zero");

    /* O(1) hash index lookup across 42 registered regions (2 block indexed +
       40 simulated dedicated stacks, as codegen inits dedicated stacks). */
    gs_stack extra[40];
    for (int k = 0; k < 40; k++) {
        gs_stack_init(&extra[k]);
        gs_wm_register();
    }
    check(gs_wm_n == 42 && gs_wm_blockn == 2, "all dedicated regions registered after the block");
    for (int k = 0; k < 40; k++)
        check(gs_wm_index_of(&extra[k]) == 2 + k && gs_wm_index_of(GS(k < 2 ? k : 0)) >= 0,
              "hash index returns exact registry position");
    check(gs_wm_index_of(GS(0)) == 0 && gs_wm_index_of(GS(1)) == 1, "indexed stacks map to indices 0 and 1");
    int64_t expected_total = 0;
    for (int step = 0; step < 40; step++) {
        int k = (step * 17 + 5) % 40;
        int64_t used = 100 + k * 3;
        gs_wm_touch(&extra[k], gs_wm_base[2 + k] + used);
        expected_total += used;
        check(gs_wm_high[2 + k] == used && gs_wm_cur[2 + k] == used,
              "touches land on the exact hash-indexed region");
        check(gs_wm_total == expected_total, "global M(t) accumulates scattered touches exactly");
    }
    gs_stack fake;
    memset(&fake, 0, sizeof fake);
    gs_wm_touch(&fake, (uint8_t *)4096);
    check(gs_wm_total == expected_total, "unregistered stack touch is ignored without side effects");
    for (int k = 0; k < 40; k++) gs_wm_touch(&extra[k], gs_wm_base[2 + k]);
    check(gs_wm_total == 0, "restoring all 40 regions returns M(t) to zero");

    /* JSON snapshot buffer contract: exact sizing, NUL termination, truncation
       with intact canaries, kind labels indexed vs dedicated. */
    size_t need = gs_wm_snapshot_json_buf(NULL, 0);
    check(need > 0, "snapshot size query returns positive length");
    char *full = (char *)malloc(need + 1);
    check(full != NULL, "snapshot buffer allocated");
    memset(full, 'Z', need + 1);
    check(gs_wm_snapshot_json_buf(full, need + 1) == need, "snapshot write returns full length");
    check(strlen(full) == need && full[need] == 0, "exact-size snapshot is NUL-terminated");
    check(strncmp(full, "{\"version\":1", 12) == 0 && strstr(full, "\"recordType\":\"snapshot\"") != NULL,
          "snapshot JSON is an object with recordType snapshot");
    check(count_sub(full, "\"kind\":\"indexed\"") == 2 &&
          count_sub(full, "\"kind\":\"dedicated\"") == 40,
          "indexed and dedicated region kinds match block size");
    char small[32];
    memset(small, 'X', sizeof small);
    check(gs_wm_snapshot_json_buf(small, 17) == need, "truncating write still returns full length");
    check(small[16] == 0 && memcmp(small, full, 16) == 0 &&
          small[17] == 'X' && small[31] == 'X', "small buffer truncates with canaries intact");
    char one[4] = { 'Q', 'Q', 'Q', 'Q' };
    check(gs_wm_snapshot_json_buf(one, 1) == need && one[0] == 0 && one[1] == 'Q',
          "cap=1 writes only NUL");
    check(gs_wm_snapshot_json_buf(NULL, 16) == need, "NULL buffer with positive cap is safe");
    check(gs_wm_snapshot_json_buf(full, need) == need && full[need - 1] == 0,
          "buffer of length need without NUL room truncates last byte safely");
    free(full);

    /* Fine region metadata (kind/owner), build id, and streaming JSON. */
    gs_stack meta_stack;
    gs_stack_init(&meta_stack);
    gs_wm_register_meta("global_dedicated", "growable");
    check(gs_wm_n == 43 && strcmp(gs_wm_rkind[42], "global_dedicated") == 0 &&
          strcmp(gs_wm_owner[42], "growable") == 0,
          "register_meta records fine kind and owner");
    check(strcmp(gs_wm_rkind[0], "indexed") == 0 && gs_wm_owner[0] == NULL,
          "legacy register keeps indexed kind with null owner");
    gs_wm_set_build_id("0123456789abcdef");
    size_t meta_need = gs_wm_snapshot_json_buf(NULL, 0);
    char *meta_json = (char *)malloc(meta_need + 1);
    check(meta_json != NULL, "meta snapshot allocated");
    check(gs_wm_snapshot_json_buf(meta_json, meta_need + 1) == meta_need &&
          strstr(meta_json, "\"buildId\":\"0123456789abcdef\"") != NULL &&
          strstr(meta_json, "\"regionKind\":\"global_dedicated\",\"owner\":\"growable\"") != NULL &&
          strstr(meta_json, "\"overflowed\":false") != NULL,
          "JSON carries build id, fine region kind and owner");
    stream_acc acc;
    memset(&acc, 0, sizeof acc);
    gs_wm_snapshot_stream(stream_emit, &acc);
    check(acc.n == meta_need && memcmp(acc.data, meta_json, meta_need) == 0,
          "streamed snapshot reassembles to buffer JSON exactly");
    check(acc.chunks > 1 && acc.maxchunk <= 192, "stream emits multiple bounded-size chunks");
    gs_wm_snapshot_stream(NULL, NULL);
    free(meta_json);

    /* reset_peak pins M_peak to current live M(t). */
    gs_wm_touch(&extra[0], gs_wm_base[2] + 1500);
    check(gs_wm_total == 1500 && gs_wm_peak >= 1500, "live 1500 bytes before reset");
    gs_wm_reset_peak();
    check(gs_wm_peak == 1500 && gs_wm_total == 1500, "reset_peak sets M_peak to current M(t)");
    gs_wm_touch(&extra[0], gs_wm_base[2]);
    check(gs_wm_total == 0 && gs_wm_peak == 1500, "M_peak stays after restore until next reset");

    /* reset_high re-baselines per-region high-water and lowers M_peak to the
       current live total, leaving live currentBytes and totals untouched. */
    gs_wm_touch(&extra[1], gs_wm_base[3] + 1000);
    gs_wm_touch(&extra[1], gs_wm_base[3]);
    check(gs_wm_high[3] == 1000 && gs_wm_cur[3] == 0 && gs_wm_total == 0,
          "pre-reset high-water recorded while live returns to zero");
    gs_wm_reset_high();
    check(gs_wm_high[3] == 0 && gs_wm_peak == 0, "reset_high clears high-water and lowers peak");
    gs_wm_touch(&extra[1], gs_wm_base[3] + 600);
    check(gs_wm_high[3] == 600 && gs_wm_cur[3] == 600 && gs_wm_total == 600,
          "post-reset growth is measured from the reset point");
    gs_wm_reset_high();
    check(gs_wm_high[3] == 600 && gs_wm_cur[3] == 600 && gs_wm_total == 600 &&
          gs_wm_peak == 600,
          "reset_high keeps current high when live equals it");
    gs_wm_touch(&extra[1], gs_wm_base[3]);
    check(gs_wm_total == 0 && gs_wm_peak == 600, "peak survives restore after reset_high");

    /* Gated lock-free M(t)/M_peak concurrency: main holds 3000 on extra[0],
       four workers each hold 10000 -> exact simultaneous peak 43000. */
    gs_wm_touch(&extra[0], gs_wm_base[2] + 3000);
    gs_wm_reset_peak();
    int64_t tids[4];
    for (int i = 0; i < 4; i++) tids[i] = gs_thread_spawn(worker_hold_peak, NULL, 0, 0);
    gs_mutex_lock(&peak_mutex);
    while (peak_ready < 4) gs_cond_wait(&peak_cond, &peak_mutex);
    gs_mutex_unlock(&peak_mutex);
    check(gs_wm_total == 43000, "all four workers plus main live simultaneously sum into M(t)");
    check(gs_wm_peak == 43000, "lock-free M_peak captures the exact concurrent maximum");
    gs_mutex_lock(&peak_mutex);
    peak_open = 1;
    gs_cond_broadcast(&peak_cond);
    gs_mutex_unlock(&peak_mutex);
    for (int i = 0; i < 4; i++) gs_thread_wait(tids[i], NULL, NULL, __FILE__, __LINE__);
    check(gs_wm_total == 3000, "worker exits remove exactly their own live contribution");
    gs_wm_touch(&extra[0], gs_wm_base[2]);
    check(gs_wm_total == 0, "main hold restore leaves M(t) at zero");

    /* Saturating totals flag overflow instead of wrapping around. */
    gs_wm_atomic_add_sat(&gs_wm_total, INT64_MAX);
    check(gs_wm_total == INT64_MAX && !gs_wm_overflowed,
          "adding up to INT64_MAX does not flag overflow");
    gs_wm_atomic_add_sat(&gs_wm_total, 1);
    check(gs_wm_total == INT64_MAX && gs_wm_overflowed,
          "saturating add pins total at INT64_MAX and flags overflow");
    size_t ovf_need = gs_wm_snapshot_json_buf(NULL, 0);
    char *ovf = (char *)malloc(ovf_need + 1);
    check(ovf != NULL, "overflow snapshot allocated");
    check(gs_wm_snapshot_json_buf(ovf, ovf_need + 1) == ovf_need && ovf[ovf_need] == 0 &&
          strstr(ovf, "\"overflowed\":true") != NULL &&
          strstr(ovf, "\"liveNowBytes\":9223372036854775807") != NULL,
          "snapshot reports overflow flag with saturated live bytes");
    free(ovf);
    gs_wm_atomic_add_sat(&gs_wm_total, -INT64_MAX);
    gs_wm_overflowed = 0;
    check(gs_wm_total == 0, "overflow test restores zero before leave");

    /* Idempotent leave: double leave neither double-subtracts nor crashes, and
       post-leave snapshot buffer still yields a well-formed empty JSON object. */
    gs_wm_leave();
    check(gs_wm_n == 0 && gs_wm_total == 0 && !gs_wm_base && !gs_wm_hcap, "first leave cleans state");
    gs_wm_leave();
    check(gs_wm_total == 0, "second leave is a no-op");
    size_t nleft = gs_wm_snapshot_json_buf(NULL, 0);
    char *left = (char *)malloc(nleft + 1);
    check(left && gs_wm_snapshot_json_buf(left, nleft + 1) == nleft &&
          strstr(left, "\"regions\":[]") != NULL && strstr(left, "\"liveNowBytes\":0") != NULL,
          "post-leave snapshot reports zero live bytes and empty regions");
    free(left);
    gs_wm_leave();
    gs_rt_stop();
    printf("runtime memstats ok\n");
    return 0;
}
