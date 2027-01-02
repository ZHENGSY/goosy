/* Declarations for the opt-in data-stack watermark observer
   (GS_STACK_WATERMARK / GS_STACK_WATERMARK_JSON). A program that enables the
   observer gets these declarations in its C; the implementation follows in
   the embedded runtime or comes from the separately built runtime object. */
#ifndef GS_WM_EMIT_FN_TYPEDEF
#define GS_WM_EMIT_FN_TYPEDEF
typedef void (*gs_wm_emit_fn)(const char *chunk, size_t size, void *ctx);
#endif
GS_API void gs_wm_set_build_id(const char *id);
GS_API void gs_wm_register(void);
GS_API void gs_wm_register_meta(const char *region_kind, const char *owner);
GS_API void gs_wm_touch(gs_stack *stack, uint8_t *top);
GS_API void gs_wm_report(void);
GS_API void gs_wm_report_json(void);
GS_API void gs_wm_report_exit(int json, int suppress);
GS_API void gs_wm_leave(void);
GS_API void gs_wm_snapshot_report(void);
GS_API void gs_wm_snapshot_json(void);
GS_API size_t gs_wm_snapshot_json_buf(char *buf, size_t cap);
GS_API void gs_wm_snapshot_stream(gs_wm_emit_fn emit, void *ctx);
GS_API void gs_wm_reset_peak(void);
GS_API void gs_wm_reset_high(void);
