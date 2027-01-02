/* C host for watermark_library.goose, built with -DGS_STACK_WATERMARK_JSON=1
   (run_tests.py host_program defines=...). Prototypes for gs_wm_* come from the
   generated watermark_library.h. */
#include "watermark_library.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static char *get_json(size_t *outn) {
    size_t need = gs_wm_snapshot_json_buf(NULL, 0);
    char *buf = (char *)malloc(need + 1);
    if (!buf) exit(3);
    size_t n = gs_wm_snapshot_json_buf(buf, need + 1);
    if (n != need || buf[n] != 0) exit(4);
    *outn = n;
    return buf;
}

static long long field(const char *s, const char *key) {
    const char *p = strstr(s, key);
    if (!p) return -1;
    return strtoll(p + strlen(key), NULL, 10);
}

static char stream_buf[16384];
static size_t stream_len, stream_max;
static int stream_chunks;

static void stream_emit(const char *chunk, size_t size, void *ctx) {
    (void)ctx;
    if (stream_len + size <= sizeof stream_buf) {
        memcpy(stream_buf + stream_len, chunk, size);
        stream_len += size;
    }
    stream_chunks++;
    if (size > stream_max) stream_max = size;
}

int main(int argc, char **argv) {
    setvbuf(stdout, NULL, _IONBF, 0);

    goose_init(argc, argv);
    size_t n1 = 0, n2 = 0;
    char *s1 = get_json(&n1);
    long long live1 = field(s1, "\"liveNowBytes\":");
    long long peak1 = field(s1, "\"programPeakLiveMemoryBytes\":");

    long long last = 0;
    for (int k = 0; k < 4; k++) last = append_block(20000);
    char *s2 = get_json(&n2);
    long long live2 = field(s2, "\"liveNowBytes\":");
    long long peak2 = field(s2, "\"programPeakLiveMemoryBytes\":");

    /* Identity metadata and streaming output: the live JSON snapshot must
       match the compiled program's build id and global owner, and streamed
       chunks must reassemble to exactly the buffer API's JSON. */
    int identity_ok = strstr(s2, "\"buildId\":\"") != NULL &&
                      strstr(s2, "\"buildId\":\"\"") == NULL &&
                      strstr(s2, "\"regionKind\":\"global_dedicated\"") != NULL &&
                      strstr(s2, "\"owner\":\"buf\"") != NULL &&
                      strstr(s2, "\"overflowed\":false") != NULL;
    gs_wm_snapshot_stream(stream_emit, NULL);
    int stream_ok = stream_len == n2 && memcmp(stream_buf, s2, n2) == 0 &&
                    stream_chunks > 1 && stream_max <= 192;

    /* Buffer API contract on a live non-trivial record. */
    size_t need = gs_wm_snapshot_json_buf(NULL, 0);
    char small[32];
    memset(small, 'X', sizeof small);
    size_t rsmall = gs_wm_snapshot_json_buf(small, 17);
    char one[4] = { 'Q', 'Q', 'Q', 'Q' };
    size_t rone = gs_wm_snapshot_json_buf(one, 1);

    gs_wm_reset_peak();
    char *s3 = get_json(&n1);
    long long peak3 = field(s3, "\"programPeakLiveMemoryBytes\":");

    /* Stderr snapshot must not clear high-water, live total, or M_peak. */
    gs_wm_snapshot_json();
    char *s4 = get_json(&n1);
    long long peak4 = field(s4, "\"programPeakLiveMemoryBytes\":");
    long long live4 = field(s4, "\"liveNowBytes\":");

    /* reset_high re-baselines high-water and peak to current live usage. */
    gs_wm_reset_high();
    char *s6 = get_json(&n1);
    long long peak6 = field(s6, "\"programPeakLiveMemoryBytes\":");
    long long live6 = field(s6, "\"liveNowBytes\":");
    long long high6 = field(s6, "\"regionHighWatermarkBytes\":");
    int reset_high_ok = live6 == live2 && peak6 == live2 && high6 == live2;

    printf("buflen=%lld live_grew=%d peak_grew=%d\n", last, live2 > live1, peak2 > peak1);
    printf("json_size=%d prefix_ok=%d trunc_ok=%d cap1_ok=%d\n",
           (int)(strlen(s2) == n2), s2[0] == '{' && strstr(s2, "\"recordType\":\"snapshot\"") != NULL,
           rsmall == need && small[16] == 0 && memcmp(small, s2, 16) == 0 &&
           small[17] == 'X' && small[31] == 'X',
           rone == need && one[0] == 0 && one[1] == 'Q');
    printf("reset_ok=%d snapshot_nondestructive=%d\n", peak3 == live2, peak4 == peak3 && live4 == live2);
    printf("kinds_present=%d\n", strstr(s2, "\"kind\":\"dedicated\"") != NULL);
    printf("identity_ok=%d stream_ok=%d reset_high_ok=%d\n", identity_ok, stream_ok, reset_high_ok);

    free(s1); free(s2); free(s3); free(s4); free(s6);

    goose_exit();
    goose_exit();  /* Guarded no-op when already ended. */
    size_t ne = 0;
    char *se = get_json(&ne);
    printf("after_exit_empty=%d\n",
           field(se, "\"liveNowBytes\":") == 0 && strstr(se, "\"regions\":[]") != NULL);
    free(se);

    /* Second start: fresh globals (buf.len == 0) and fresh M(t)/M_peak. */
    goose_init(argc, argv);
    size_t n5 = 0;
    char *s5 = get_json(&n5);
    long long live5 = field(s5, "\"liveNowBytes\":");
    long long peak5 = field(s5, "\"programPeakLiveMemoryBytes\":");
    printf("reinit_fresh=%d reinit_peak_reset=%d\n",
           buf_len() == 0 && live5 == live1, peak5 == peak1 && peak5 < peak2);
    free(s5);
    goose_exit();
    puts("lib wm host ok");
    return 0;
}
