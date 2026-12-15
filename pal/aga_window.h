#ifndef AGARES_WINDOW_H
#define AGARES_WINDOW_H

#include "aga_keys.h"
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Native Linux Wayland (wl_shm + xdg-shell) + XCB (xcb_put_image) windowing PAL.
 * 100% runtime dlopen: zero compile-time Wayland or XCB header dependencies.
 */

#define AGA_WIN_BACKEND_NONE    0u
#define AGA_WIN_BACKEND_WAYLAND 1u
#define AGA_WIN_BACKEND_XCB     2u

/* Opens a native window (Wayland preferred when WAYLAND_DISPLAY is set, else XCB). */
void*    aga_win_open(uint32_t width, uint32_t height, const char* title);

/* Returns AGA_WIN_BACKEND_* for an open window handle. */
uint32_t aga_win_backend(void* win);

/* Returns current keyboard modifiers bitmask (AGA_MOD_*). */
uint32_t aga_win_modifiers(void* win);

/* Presents an RGBA8 framebuffer (converting RGBA -> XRGB8888) to the native window. */
int32_t  aga_win_present_rgba(void* win, const uint8_t* rgba, uint32_t width, uint32_t height);

/* Blocks up to timeout_ms (-1 = 0.0% idle wait) and drains pending input/resize/close events. */
uint32_t aga_win_poll_events(
    void*          win,
    int32_t        timeout_ms,
    AgaInputEvent* out_events,
    uint32_t       max_events,
    uint32_t*      out_width,
    uint32_t*      out_height,
    uint32_t*      out_closed
);

/* Updates native window title bar. */
void     aga_win_set_title(void* win, const char* title);

/* Closes window and releases all Wayland/XCB/SHM resources cleanly (0 leaks). */
void     aga_win_close(void* win);

#ifdef __cplusplus
}
#endif

#endif /* AGARES_WINDOW_H */
