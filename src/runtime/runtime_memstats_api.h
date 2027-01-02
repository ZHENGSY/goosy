/* Declarations for the opt-in data-stack watermark observer
   (GS_STACK_WATERMARK). A program that defines GS_STACK_WATERMARK gets these
   declarations in its C; the implementation follows in the embedded runtime
   or comes from the separately built runtime object. */
GS_API void gs_wm_register(void);
GS_API void gs_wm_touch(gs_stack *stack, uint8_t *top);
GS_API void gs_wm_report(void);
GS_API void gs_wm_leave(void);
