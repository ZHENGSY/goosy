/* Declarations for the opt-in data-stack watermark observer
   (GS_STACK_WATERMARK / GS_STACK_WATERMARK_JSON). A program that enables the
   observer gets these declarations in its C; the implementation follows in
   the embedded runtime or comes from the separately built runtime object. */
GS_API void gs_wm_register(void);
GS_API void gs_wm_touch(gs_stack *stack, uint8_t *top);
GS_API void gs_wm_report(void);
GS_API void gs_wm_report_json(void);
GS_API void gs_wm_leave(void);
GS_API void gs_wm_snapshot_report(void);
GS_API void gs_wm_snapshot_json(void);
GS_API size_t gs_wm_snapshot_json_buf(char *buf, size_t cap);
GS_API void gs_wm_reset_peak(void);
