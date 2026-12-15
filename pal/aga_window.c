#define _POSIX_C_SOURCE 200809L

#include "aga_window.h"
#include "aga_pal.h"

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

_Static_assert(sizeof(AgaInputEvent) == 16, "AgaInputEvent ABI size mismatch");

#define AGA_EV_QUEUE_CAP 64u

/* ==================== Self-Contained Wayland ABI ==================== */

struct wl_proxy;
struct wl_display;
struct wl_registry;
struct wl_compositor;
struct wl_surface;
struct wl_shm;
struct wl_shm_pool;
struct wl_buffer;
struct wl_seat;
struct wl_pointer;
struct wl_keyboard;
struct wl_interface;

typedef int32_t wl_fixed_t;
typedef struct { size_t size; size_t alloc; void* data; } wl_array;
typedef struct { const char* name; const char* signature; const struct wl_interface** types; } wl_message;
typedef struct wl_interface { const char* name; int32_t version; int32_t method_count; const wl_message* methods; int32_t event_count; const wl_message* events; } wl_interface;
typedef union  { int32_t i; uint32_t u; wl_fixed_t f; const char* s; void* o; uint32_t n; wl_array* a; int32_t h; } wl_argument;

typedef struct wl_display* (*FnWlConnect)(const char*);
typedef void               (*FnWlDisconnect)(struct wl_display*);
typedef int                (*FnWlGetFd)(struct wl_display*);
typedef int                (*FnWlRoundtrip)(struct wl_display*);
typedef int                (*FnWlDispatchPending)(struct wl_display*);
typedef int                (*FnWlPrepareRead)(struct wl_display*);
typedef int                (*FnWlReadEvents)(struct wl_display*);
typedef void               (*FnWlCancelRead)(struct wl_display*);
typedef int                (*FnWlFlush)(struct wl_display*);
typedef int                (*FnWlAddListener)(struct wl_proxy*, void (**)(void), void*);
typedef void               (*FnWlProxyDestroy)(struct wl_proxy*);
typedef struct wl_proxy*   (*FnWlMarshal)(struct wl_proxy*, uint32_t, const wl_interface*, uint32_t, uint32_t, wl_argument*);

typedef struct { void (*global)(void*, struct wl_registry*, uint32_t, const char*, uint32_t); void (*global_remove)(void*, struct wl_registry*, uint32_t); } wl_registry_listener;
typedef struct { void (*capabilities)(void*, struct wl_seat*, uint32_t); void (*name)(void*, struct wl_seat*, const char*); } wl_seat_listener;
typedef struct {
    void (*enter)(void*, struct wl_pointer*, uint32_t, struct wl_surface*, wl_fixed_t, wl_fixed_t);
    void (*leave)(void*, struct wl_pointer*, uint32_t, struct wl_surface*);
    void (*motion)(void*, struct wl_pointer*, uint32_t, wl_fixed_t, wl_fixed_t);
    void (*button)(void*, struct wl_pointer*, uint32_t, uint32_t, uint32_t, uint32_t);
    void (*axis)(void*, struct wl_pointer*, uint32_t, uint32_t, wl_fixed_t);
    void (*frame)(void*, struct wl_pointer*);
    void (*axis_source)(void*, struct wl_pointer*, uint32_t);
    void (*axis_stop)(void*, struct wl_pointer*, uint32_t, uint32_t);
    void (*axis_discrete)(void*, struct wl_pointer*, uint32_t, int32_t);
    void (*axis_value120)(void*, struct wl_pointer*, uint32_t, int32_t);
    void (*axis_relative_direction)(void*, struct wl_pointer*, uint32_t, uint32_t);
    void (*warp)(void*, struct wl_pointer*, wl_fixed_t, wl_fixed_t);
} wl_pointer_listener;
typedef struct {
    void (*keymap)(void*, struct wl_keyboard*, uint32_t, int32_t, uint32_t);
    void (*enter)(void*, struct wl_keyboard*, uint32_t, struct wl_surface*, wl_array*);
    void (*leave)(void*, struct wl_keyboard*, uint32_t, struct wl_surface*);
    void (*key)(void*, struct wl_keyboard*, uint32_t, uint32_t, uint32_t, uint32_t);
    void (*modifiers)(void*, struct wl_keyboard*, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t);
    void (*repeat_info)(void*, struct wl_keyboard*, int32_t, int32_t);
} wl_keyboard_listener;
typedef struct { void (*ping)(void*, void*, uint32_t); } xdg_wm_base_listener;
typedef struct { void (*configure)(void*, void*, uint32_t); } xdg_surface_listener;
typedef struct { void (*configure)(void*, void*, int32_t, int32_t, wl_array*); void (*close)(void*, void*); } xdg_toplevel_listener;
typedef struct { void (*release)(void*, struct wl_buffer*); } wl_buffer_listener;

/* ==================== Self-Contained XCB ABI ==================== */

typedef struct xcb_connection_t xcb_connection_t;
typedef struct { uint32_t sequence; } xcb_void_cookie_t;
typedef struct { uint32_t sequence; } xcb_intern_atom_cookie_t;
typedef struct { uint8_t response_type; uint8_t pad0; uint16_t sequence; uint32_t length; uint32_t atom; } xcb_intern_atom_reply_t;
typedef struct { uint32_t root; uint32_t default_colormap; uint32_t white_pixel; uint32_t black_pixel; uint32_t current_input_masks; uint16_t width_in_pixels; uint16_t height_in_pixels; uint16_t width_in_millimeters; uint16_t height_in_millimeters; uint16_t min_installed_maps; uint16_t max_installed_maps; uint32_t root_visual; uint8_t backing_stores; uint8_t save_unders; uint8_t root_depth; uint8_t allowed_depths_len; } xcb_screen_t;
typedef struct { xcb_screen_t* data; int rem; int index; } xcb_screen_iterator_t;
typedef struct { uint8_t response_type; uint8_t pad0; uint16_t sequence; uint32_t pad[7]; uint32_t full_sequence; } xcb_generic_event_t;
typedef struct { uint8_t response_type; uint8_t detail; uint16_t sequence; uint32_t time; uint32_t root; uint32_t event; uint32_t child; int16_t root_x; int16_t root_y; int16_t event_x; int16_t event_y; uint16_t state; uint8_t same_screen; uint8_t pad0; } xcb_pointer_event_t;
typedef struct { uint8_t response_type; uint8_t pad0; uint16_t sequence; uint32_t event; uint32_t window; uint32_t above_sibling; int16_t x; int16_t y; uint16_t width; uint16_t height; uint16_t border_width; uint8_t override_redirect; uint8_t pad1; } xcb_configure_notify_event_t;
typedef struct { uint8_t response_type; uint8_t format; uint16_t sequence; uint32_t window; uint32_t type; uint32_t data32[5]; } xcb_client_message_event_t;

typedef xcb_connection_t*        (*FnXcbConnect)(const char*, int*);
typedef int                      (*FnXcbHasErr)(xcb_connection_t*);
typedef void                     (*FnXcbDisconnect)(xcb_connection_t*);
typedef int                      (*FnXcbFlush)(xcb_connection_t*);
typedef int                      (*FnXcbGetFd)(xcb_connection_t*);
typedef const void*              (*FnXcbGetSetup)(xcb_connection_t*);
typedef xcb_screen_iterator_t    (*FnXcbRootsIter)(const void*);
typedef uint32_t                 (*FnXcbGenId)(xcb_connection_t*);
typedef xcb_void_cookie_t        (*FnXcbCreateWin)(xcb_connection_t*, uint8_t, uint32_t, uint32_t, int16_t, int16_t, uint16_t, uint16_t, uint16_t, uint16_t, uint32_t, uint32_t, const void*);
typedef xcb_void_cookie_t        (*FnXcbCreateGc)(xcb_connection_t*, uint32_t, uint32_t, uint32_t, const void*);
typedef xcb_void_cookie_t        (*FnXcbMapWin)(xcb_connection_t*, uint32_t);
typedef xcb_void_cookie_t        (*FnXcbChangeProp)(xcb_connection_t*, uint8_t, uint32_t, uint32_t, uint32_t, uint8_t, uint32_t, const void*);
typedef xcb_intern_atom_cookie_t (*FnXcbInternAtom)(xcb_connection_t*, uint8_t, uint16_t, const char*);
typedef xcb_intern_atom_reply_t* (*FnXcbInternReply)(xcb_connection_t*, xcb_intern_atom_cookie_t, void**);
typedef xcb_generic_event_t*     (*FnXcbPollEvent)(xcb_connection_t*);
typedef xcb_void_cookie_t        (*FnXcbPutImage)(xcb_connection_t*, uint8_t, uint32_t, uint32_t, uint16_t, uint16_t, int16_t, int16_t, uint8_t, uint8_t, uint32_t, const uint8_t*);

/* ==================== Unified Window Handle ==================== */

typedef struct {
    uint32_t      backend;
    uint32_t      width;
    uint32_t      height;
    float         mouse_x;
    float         mouse_y;
    uint32_t      mods;
    uint32_t      should_close;
    uint32_t      resized;
    uint32_t      ev_count;
    AgaInputEvent ev_queue[AGA_EV_QUEUE_CAP];

    /* Wayland fields */
    void*                wl_lib;
    struct wl_display*   wl_display;
    struct wl_registry*  wl_registry;
    struct wl_compositor* wl_compositor;
    struct wl_shm*       wl_shm;
    struct wl_surface*   wl_surface;
    struct wl_seat*      wl_seat;
    struct wl_pointer*   wl_pointer;
    struct wl_keyboard*  wl_keyboard;
    void*                xdg_wm_base;
    void*                xdg_surface;
    void*                xdg_toplevel;
    int32_t              wl_fd;
    uint32_t             wl_configured;
    uint32_t             wl_pending_w;
    uint32_t             wl_pending_h;
    int                  shm_fd;
    uint8_t*             shm_map;
    uint64_t             shm_size;
    struct wl_shm_pool*  shm_pool;
    struct wl_buffer*    shm_buf;
    uint32_t             shm_w;
    uint32_t             shm_h;

    FnWlConnect          wl_connect;
    FnWlDisconnect       wl_disconnect;
    FnWlGetFd            wl_get_fd;
    FnWlRoundtrip        wl_roundtrip;
    FnWlDispatchPending  wl_dispatch_pending;
    FnWlPrepareRead      wl_prepare_read;
    FnWlReadEvents       wl_read_events;
    FnWlCancelRead       wl_cancel_read;
    FnWlFlush            wl_flush;
    FnWlAddListener      wl_add_listener;
    FnWlProxyDestroy     wl_proxy_destroy;
    FnWlMarshal          wl_marshal;
    const wl_interface*  if_registry;
    const wl_interface*  if_compositor;
    const wl_interface*  if_surface;
    const wl_interface*  if_shm;
    const wl_interface*  if_shm_pool;
    const wl_interface*  if_buffer;
    const wl_interface*  if_seat;
    const wl_interface*  if_pointer;
    const wl_interface*  if_keyboard;
    const wl_interface*  types_null[4];
    const wl_interface*  types_get_xdg[2];
    const wl_interface*  types_get_top[1];
    wl_message           xdg_wm_reqs[4];
    wl_message           xdg_wm_evs[1];
    wl_message           xdg_surf_reqs[5];
    wl_message           xdg_surf_evs[1];
    wl_message           xdg_top_reqs[14];
    wl_message           xdg_top_evs[2];
    wl_interface         if_xdg_wm;
    wl_interface         if_xdg_surf;
    wl_interface         if_xdg_top;

    /* XCB fields */
    void*                xcb_lib;
    xcb_connection_t*    xcb_conn;
    uint32_t             xcb_win;
    uint32_t             xcb_gc;
    uint8_t              xcb_depth;
    int32_t              xcb_fd;
    uint32_t             xcb_wm_delete;
    uint8_t*             xcb_bgra;
    uint64_t             xcb_bgra_cap;
    FnXcbDisconnect      xcb_disconnect;
    FnXcbFlush           xcb_flush;
    FnXcbPollEvent       xcb_poll_event;
    FnXcbPutImage        xcb_put_image;
    FnXcbChangeProp      xcb_change_prop;
} AgaWindow;

#define LOAD_SYM(dst, lib, name) \
    do { void* _s = dlsym((lib), (name)); memcpy(&(dst), &_s, sizeof(dst)); } while (0)

static void aga_push_ev(AgaWindow* w, uint32_t kind, uint32_t code, float x, float y) {
    if (w->ev_count < AGA_EV_QUEUE_CAP) {
        w->ev_queue[w->ev_count++] = (AgaInputEvent){ kind, code, x, y };
    }
}

static void rgba_to_xrgb8888(const uint8_t* src, uint8_t* dst, uint32_t px_count) {
    for (uint32_t i = 0u; i < px_count; ++i) {
        uint32_t o = i * 4u;
        dst[o + 0u] = src[o + 2u]; /* B */
        dst[o + 1u] = src[o + 1u]; /* G */
        dst[o + 2u] = src[o + 0u]; /* R */
        dst[o + 3u] = 0xFFu;       /* X */
    }
}

/* ==================== Wayland Implementation ==================== */

static void* wl_call(AgaWindow* w, void* proxy, uint32_t op, const wl_interface* iface, uint32_t flags, wl_argument* args) {
    return w->wl_marshal((struct wl_proxy*)proxy, op, iface, iface ? (uint32_t)iface->version : 1u, flags, args);
}
static void wl_listen(AgaWindow* w, void* proxy, const void* listener) {
    w->wl_add_listener((struct wl_proxy*)proxy, (void (**)(void))listener, w);
}

static void on_xdg_ping(void* d, void* x, uint32_t serial) {
    AgaWindow* w = (AgaWindow*)d;
    wl_argument a[1]; a[0].u = serial;
    wl_call(w, x, 3u /* PONG */, NULL, 0u, a);
}
static void on_xdg_surf_cfg(void* d, void* s, uint32_t serial) {
    AgaWindow* w = (AgaWindow*)d;
    wl_argument a[1]; a[0].u = serial;
    wl_call(w, s, 4u /* ACK_CONFIGURE */, NULL, 0u, a);
    w->wl_configured = 1u;
    if (w->wl_pending_w > 0u && w->wl_pending_h > 0u &&
        (w->wl_pending_w != w->width || w->wl_pending_h != w->height)) {
        w->width = w->wl_pending_w;
        w->height = w->wl_pending_h;
        w->resized = 1u;
        aga_push_ev(w, AGA_EVENT_RESIZE, 0u, (float)w->width, (float)w->height);
    }
}
static void on_xdg_top_cfg(void* d, void* t, int32_t width, int32_t height, wl_array* states) {
    (void)t; (void)states;
    AgaWindow* w = (AgaWindow*)d;
    if (width > 0 && height > 0) {
        w->wl_pending_w = (uint32_t)width;
        w->wl_pending_h = (uint32_t)height;
    }
}
static void on_xdg_top_close(void* d, void* t) { (void)t; ((AgaWindow*)d)->should_close = 1u; }
static void on_buf_release(void* d, struct wl_buffer* b) { (void)d; (void)b; }

static void on_ptr_enter(void* d, struct wl_pointer* p, uint32_t s, struct wl_surface* sf, wl_fixed_t fx, wl_fixed_t fy) {
    (void)p; (void)s; (void)sf;
    AgaWindow* w = (AgaWindow*)d;
    w->mouse_x = (float)fx / 256.0f;
    w->mouse_y = (float)fy / 256.0f;
}
static void on_ptr_leave(void* d, struct wl_pointer* p, uint32_t s, struct wl_surface* sf) { (void)d; (void)p; (void)s; (void)sf; }
static void on_ptr_motion(void* d, struct wl_pointer* p, uint32_t t, wl_fixed_t fx, wl_fixed_t fy) {
    (void)p; (void)t;
    AgaWindow* w = (AgaWindow*)d;
    w->mouse_x = (float)fx / 256.0f;
    w->mouse_y = (float)fy / 256.0f;
    aga_push_ev(w, AGA_EVENT_POINTER_MOVE, 0u, w->mouse_x, w->mouse_y);
}
static void on_ptr_button(void* d, struct wl_pointer* p, uint32_t s, uint32_t t, uint32_t btn, uint32_t st) {
    (void)p; (void)s; (void)t;
    AgaWindow* w = (AgaWindow*)d;
    uint32_t b = (btn == 272u) ? AGA_MOUSE_LEFT : (btn == 273u ? AGA_MOUSE_RIGHT : (btn == 274u ? AGA_MOUSE_MIDDLE : 0u));
    if (b != 0u) aga_push_ev(w, AGA_EVENT_POINTER_BTN, st ? b : (b | AGA_MOUSE_RELEASE_BIT), w->mouse_x, w->mouse_y);
}
static void on_ptr_axis(void* d, struct wl_pointer* p, uint32_t t, uint32_t axis, wl_fixed_t val) {
    (void)p; (void)t;
    AgaWindow* w = (AgaWindow*)d;
    float delta = -(float)val / 2560.0f;
    if (axis == 0u) aga_push_ev(w, AGA_EVENT_POINTER_SCROLL, 0u, 0.0f, delta);
    else aga_push_ev(w, AGA_EVENT_POINTER_SCROLL, 0u, -delta, 0.0f);
}
static void on_ptr_frame(void* d, struct wl_pointer* p) { (void)d; (void)p; }
static void on_ptr_u32(void* d, struct wl_pointer* p, uint32_t a) { (void)d; (void)p; (void)a; }
static void on_ptr_uu(void* d, struct wl_pointer* p, uint32_t a, uint32_t b) { (void)d; (void)p; (void)a; (void)b; }
static void on_ptr_ui(void* d, struct wl_pointer* p, uint32_t a, int32_t b) { (void)d; (void)p; (void)a; (void)b; }
static void on_ptr_warp(void* d, struct wl_pointer* p, wl_fixed_t a, wl_fixed_t b) { (void)d; (void)p; (void)a; (void)b; }

static void on_kbd_keymap(void* d, struct wl_keyboard* k, uint32_t f, int32_t fd, uint32_t sz) { (void)d; (void)k; (void)f; (void)sz; if (fd >= 0) close(fd); }
static void on_kbd_enter(void* d, struct wl_keyboard* k, uint32_t s, struct wl_surface* sf, wl_array* keys) { (void)d; (void)k; (void)s; (void)sf; (void)keys; }
static void on_kbd_leave(void* d, struct wl_keyboard* k, uint32_t s, struct wl_surface* sf) { (void)k; (void)s; (void)sf; ((AgaWindow*)d)->mods = 0u; }
static void on_kbd_key(void* d, struct wl_keyboard* k, uint32_t s, uint32_t t, uint32_t key, uint32_t state) {
    (void)k; (void)s; (void)t;
    AgaWindow* w = (AgaWindow*)d;
    uint32_t mb = aga_evdev_mod_bit(key);
    if (mb != 0u) { if (state) w->mods |= mb; else w->mods &= ~mb; }
    uint32_t ak = aga_evdev_to_key(key);
    if (ak != AGA_KEY_NONE) aga_push_ev(w, state ? AGA_EVENT_KEY : AGA_EVENT_KEY_UP, ak, w->mouse_x, w->mouse_y);
    if (state && (w->mods & (AGA_MOD_CTRL | AGA_MOD_ALT)) == 0u) {
        uint32_t ch = aga_evdev_to_ascii(key, (w->mods & AGA_MOD_SHIFT) ? 1u : 0u);
        if (ch >= 32u && ch <= 126u) aga_push_ev(w, AGA_EVENT_TEXT_CHAR, ch, w->mouse_x, w->mouse_y);
    }
}
static void on_kbd_mods(void* d, struct wl_keyboard* k, uint32_t s, uint32_t dep, uint32_t lat, uint32_t loc, uint32_t grp) {
    (void)k; (void)s; (void)lat; (void)loc; (void)grp;
    AgaWindow* w = (AgaWindow*)d;
    uint32_t m = 0u;
    if (dep & 0x01u) m |= AGA_MOD_SHIFT;
    if (dep & 0x04u) m |= AGA_MOD_CTRL;
    if (dep & 0x08u) m |= AGA_MOD_ALT;
    w->mods = m;
}
static void on_kbd_repeat(void* d, struct wl_keyboard* k, int32_t r, int32_t dl) { (void)d; (void)k; (void)r; (void)dl; }

static const wl_pointer_listener   g_ptr_l  = { on_ptr_enter, on_ptr_leave, on_ptr_motion, on_ptr_button, on_ptr_axis, on_ptr_frame, on_ptr_u32, on_ptr_uu, on_ptr_ui, on_ptr_ui, on_ptr_uu, on_ptr_warp };
static const wl_keyboard_listener  g_kbd_l  = { on_kbd_keymap, on_kbd_enter, on_kbd_leave, on_kbd_key, on_kbd_mods, on_kbd_repeat };
static const xdg_wm_base_listener  g_xdg_l  = { on_xdg_ping };
static const xdg_surface_listener  g_xsrf_l = { on_xdg_surf_cfg };
static const xdg_toplevel_listener g_xtop_l = { on_xdg_top_cfg, on_xdg_top_close };
static const wl_buffer_listener    g_buf_l  = { on_buf_release };

static void on_seat_caps(void* d, struct wl_seat* seat, uint32_t caps) {
    AgaWindow* w = (AgaWindow*)d;
    wl_argument a[1]; a[0].o = NULL;
    if ((caps & 1u) && !w->wl_pointer) {
        w->wl_pointer = (struct wl_pointer*)wl_call(w, seat, 0u, w->if_pointer, 0u, a);
        if (w->wl_pointer) wl_listen(w, w->wl_pointer, &g_ptr_l);
    }
    if ((caps & 2u) && !w->wl_keyboard) {
        w->wl_keyboard = (struct wl_keyboard*)wl_call(w, seat, 1u, w->if_keyboard, 0u, a);
        if (w->wl_keyboard) wl_listen(w, w->wl_keyboard, &g_kbd_l);
    }
}
static void on_seat_name(void* d, struct wl_seat* s, const char* n) { (void)d; (void)s; (void)n; }
static const wl_seat_listener g_seat_l = { on_seat_caps, on_seat_name };

static void* wl_bind(AgaWindow* w, struct wl_registry* reg, uint32_t name, const wl_interface* iface, uint32_t ver) {
    wl_argument a[4];
    a[0].u = name; a[1].s = iface->name; a[2].u = ver; a[3].o = NULL;
    return w->wl_marshal((struct wl_proxy*)reg, 0u /* BIND */, iface, ver, 0u, a);
}
static void on_reg_global(void* d, struct wl_registry* reg, uint32_t name, const char* iface, uint32_t ver) {
    AgaWindow* w = (AgaWindow*)d;
    if (strcmp(iface, "wl_compositor") == 0 && !w->wl_compositor) {
        w->wl_compositor = (struct wl_compositor*)wl_bind(w, reg, name, w->if_compositor, ver < 4u ? ver : 4u);
    } else if (strcmp(iface, "wl_shm") == 0 && !w->wl_shm && w->if_shm) {
        w->wl_shm = (struct wl_shm*)wl_bind(w, reg, name, w->if_shm, 1u);
    } else if (strcmp(iface, "xdg_wm_base") == 0 && !w->xdg_wm_base) {
        w->xdg_wm_base = wl_bind(w, reg, name, &w->if_xdg_wm, ver < 2u ? ver : 2u);
        if (w->xdg_wm_base) wl_listen(w, w->xdg_wm_base, &g_xdg_l);
    } else if (strcmp(iface, "wl_seat") == 0 && !w->wl_seat) {
        w->wl_seat = (struct wl_seat*)wl_bind(w, reg, name, w->if_seat, ver < 5u ? ver : 5u);
        if (w->wl_seat) wl_listen(w, w->wl_seat, &g_seat_l);
    }
}
static void on_reg_remove(void* d, struct wl_registry* r, uint32_t n) { (void)d; (void)r; (void)n; }
static const wl_registry_listener g_reg_l = { on_reg_global, on_reg_remove };

static void wl_init_xdg(AgaWindow* w) {
    w->types_get_xdg[0] = &w->if_xdg_surf; w->types_get_xdg[1] = w->if_surface;
    w->types_get_top[0] = &w->if_xdg_top;
    w->xdg_wm_reqs[0] = (wl_message){ "destroy", "", w->types_null };
    w->xdg_wm_reqs[1] = (wl_message){ "create_positioner", "n", w->types_null };
    w->xdg_wm_reqs[2] = (wl_message){ "get_xdg_surface", "no", w->types_get_xdg };
    w->xdg_wm_reqs[3] = (wl_message){ "pong", "u", w->types_null };
    w->xdg_wm_evs[0]  = (wl_message){ "ping", "u", w->types_null };
    w->if_xdg_wm      = (wl_interface){ "xdg_wm_base", 2, 4, w->xdg_wm_reqs, 1, w->xdg_wm_evs };

    w->xdg_surf_reqs[0] = (wl_message){ "destroy", "", w->types_null };
    w->xdg_surf_reqs[1] = (wl_message){ "get_toplevel", "n", w->types_get_top };
    w->xdg_surf_reqs[2] = (wl_message){ "get_popup", "n?oo", w->types_null };
    w->xdg_surf_reqs[3] = (wl_message){ "set_window_geometry", "iiii", w->types_null };
    w->xdg_surf_reqs[4] = (wl_message){ "ack_configure", "u", w->types_null };
    w->xdg_surf_evs[0]  = (wl_message){ "configure", "u", w->types_null };
    w->if_xdg_surf      = (wl_interface){ "xdg_surface", 2, 5, w->xdg_surf_reqs, 1, w->xdg_surf_evs };

    w->xdg_top_reqs[0]  = (wl_message){ "destroy", "", w->types_null };
    w->xdg_top_reqs[1]  = (wl_message){ "set_parent", "?o", w->types_null };
    w->xdg_top_reqs[2]  = (wl_message){ "set_title", "s", w->types_null };
    w->xdg_top_reqs[3]  = (wl_message){ "set_app_id", "s", w->types_null };
    w->xdg_top_reqs[4]  = (wl_message){ "show_window_menu", "ouii", w->types_null };
    w->xdg_top_reqs[5]  = (wl_message){ "move", "ou", w->types_null };
    w->xdg_top_reqs[6]  = (wl_message){ "resize", "ouu", w->types_null };
    w->xdg_top_reqs[7]  = (wl_message){ "set_max_size", "ii", w->types_null };
    w->xdg_top_reqs[8]  = (wl_message){ "set_min_size", "ii", w->types_null };
    w->xdg_top_reqs[9]  = (wl_message){ "set_maximized", "", w->types_null };
    w->xdg_top_reqs[10] = (wl_message){ "unset_maximized", "", w->types_null };
    w->xdg_top_reqs[11] = (wl_message){ "set_fullscreen", "?o", w->types_null };
    w->xdg_top_reqs[12] = (wl_message){ "unset_fullscreen", "", w->types_null };
    w->xdg_top_reqs[13] = (wl_message){ "set_minimized", "", w->types_null };
    w->xdg_top_evs[0]   = (wl_message){ "configure", "iia", w->types_null };
    w->xdg_top_evs[1]   = (wl_message){ "close", "", w->types_null };
    w->if_xdg_top       = (wl_interface){ "xdg_toplevel", 2, 14, w->xdg_top_reqs, 2, w->xdg_top_evs };
}

static void wl_shm_destroy(AgaWindow* w) {
    if (w->shm_buf) { w->wl_proxy_destroy((struct wl_proxy*)w->shm_buf); w->shm_buf = NULL; }
    if (w->shm_pool) { w->wl_proxy_destroy((struct wl_proxy*)w->shm_pool); w->shm_pool = NULL; }
    if (w->shm_map && w->shm_size > 0u) { munmap(w->shm_map, (size_t)w->shm_size); w->shm_map = NULL; }
    if (w->shm_fd >= 0) { close(w->shm_fd); w->shm_fd = -1; }
    w->shm_size = 0u; w->shm_w = 0u; w->shm_h = 0u;
}

static int32_t wl_shm_ensure(AgaWindow* w, uint32_t width, uint32_t height) {
    if (w->shm_buf && w->shm_w == width && w->shm_h == height) return AGA_PAL_OK;
    wl_shm_destroy(w);
    uint64_t stride = (uint64_t)width * 4u;
    uint64_t size = stride * (uint64_t)height;
    char tmpl[] = "/tmp/agares_wl_shm_XXXXXX";
    int fd = mkstemp(tmpl);
    if (fd < 0) return AGA_PAL_ERR_IO;
    unlink(tmpl);
    if (ftruncate(fd, (off_t)size) != 0) { close(fd); return AGA_PAL_ERR_IO; }
    void* map = mmap(NULL, (size_t)size, PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (map == MAP_FAILED) { close(fd); return AGA_PAL_ERR_ALLOC; }

    wl_argument a_pool[3];
    a_pool[0].o = NULL; a_pool[1].h = fd; a_pool[2].i = (int32_t)size;
    struct wl_shm_pool* pool = (struct wl_shm_pool*)wl_call(w, w->wl_shm, 0u /* CREATE_POOL */, w->if_shm_pool, 0u, a_pool);
    if (!pool) { munmap(map, (size_t)size); close(fd); return AGA_PAL_ERR_IO; }

    wl_argument a_buf[6];
    a_buf[0].o = NULL; a_buf[1].i = 0; a_buf[2].i = (int32_t)width;
    a_buf[3].i = (int32_t)height; a_buf[4].i = (int32_t)stride; a_buf[5].u = 1u /* WL_SHM_FORMAT_XRGB8888 */;
    struct wl_buffer* buf = (struct wl_buffer*)wl_call(w, pool, 0u /* CREATE_BUFFER */, w->if_buffer, 0u, a_buf);
    if (!buf) { w->wl_proxy_destroy((struct wl_proxy*)pool); munmap(map, (size_t)size); close(fd); return AGA_PAL_ERR_IO; }
    wl_listen(w, buf, &g_buf_l);

    w->shm_fd = fd; w->shm_map = (uint8_t*)map; w->shm_size = size;
    w->shm_pool = pool; w->shm_buf = buf; w->shm_w = width; w->shm_h = height;
    return AGA_PAL_OK;
}

static int32_t try_open_wayland(AgaWindow* w, uint32_t width, uint32_t height, const char* title) {
    const char* env_be = getenv("AGARES_BACKEND");
    if (env_be && strcmp(env_be, "xcb") == 0) return -1;
    if (!getenv("WAYLAND_DISPLAY")) return -1;

    void* lib = dlopen("libwayland-client.so.0", RTLD_NOW | RTLD_LOCAL);
    if (!lib) return -1;
    w->wl_lib = lib;
    w->wl_fd = -1;
    w->shm_fd = -1;

    LOAD_SYM(w->wl_connect,          lib, "wl_display_connect");
    LOAD_SYM(w->wl_disconnect,       lib, "wl_display_disconnect");
    LOAD_SYM(w->wl_get_fd,           lib, "wl_display_get_fd");
    LOAD_SYM(w->wl_roundtrip,        lib, "wl_display_roundtrip");
    LOAD_SYM(w->wl_dispatch_pending, lib, "wl_display_dispatch_pending");
    LOAD_SYM(w->wl_prepare_read,     lib, "wl_display_prepare_read");
    LOAD_SYM(w->wl_read_events,      lib, "wl_display_read_events");
    LOAD_SYM(w->wl_cancel_read,      lib, "wl_display_cancel_read");
    LOAD_SYM(w->wl_flush,            lib, "wl_display_flush");
    LOAD_SYM(w->wl_add_listener,     lib, "wl_proxy_add_listener");
    LOAD_SYM(w->wl_proxy_destroy,    lib, "wl_proxy_destroy");
    LOAD_SYM(w->wl_marshal,          lib, "wl_proxy_marshal_array_flags");

    w->if_registry   = (const wl_interface*)dlsym(lib, "wl_registry_interface");
    w->if_compositor = (const wl_interface*)dlsym(lib, "wl_compositor_interface");
    w->if_surface    = (const wl_interface*)dlsym(lib, "wl_surface_interface");
    w->if_shm        = (const wl_interface*)dlsym(lib, "wl_shm_interface");
    w->if_shm_pool   = (const wl_interface*)dlsym(lib, "wl_shm_pool_interface");
    w->if_buffer     = (const wl_interface*)dlsym(lib, "wl_buffer_interface");
    w->if_seat       = (const wl_interface*)dlsym(lib, "wl_seat_interface");
    w->if_pointer    = (const wl_interface*)dlsym(lib, "wl_pointer_interface");
    w->if_keyboard   = (const wl_interface*)dlsym(lib, "wl_keyboard_interface");

    if (!w->wl_connect || !w->wl_marshal || !w->if_compositor || !w->if_shm || !w->if_shm_pool || !w->if_buffer) {
        return -2;
    }

    wl_init_xdg(w);
    w->wl_display = w->wl_connect(NULL);
    if (!w->wl_display) return -3;

    wl_argument a0[1]; a0[0].o = NULL;
    w->wl_registry = (struct wl_registry*)wl_call(w, w->wl_display, 1u /* GET_REGISTRY */, w->if_registry, 0u, a0);
    if (!w->wl_registry) return -4;
    wl_listen(w, w->wl_registry, &g_reg_l);
    w->wl_roundtrip(w->wl_display);
    w->wl_roundtrip(w->wl_display);
    if (!w->wl_compositor || !w->wl_shm || !w->xdg_wm_base) return -5;

    w->wl_surface = (struct wl_surface*)wl_call(w, w->wl_compositor, 0u /* CREATE_SURFACE */, w->if_surface, 0u, a0);
    if (!w->wl_surface) return -6;

    wl_argument ax[2]; ax[0].o = NULL; ax[1].o = w->wl_surface;
    w->xdg_surface = wl_call(w, w->xdg_wm_base, 2u /* GET_XDG_SURFACE */, &w->if_xdg_surf, 0u, ax);
    if (!w->xdg_surface) return -7;
    wl_listen(w, w->xdg_surface, &g_xsrf_l);

    w->xdg_toplevel = wl_call(w, w->xdg_surface, 1u /* GET_TOPLEVEL */, &w->if_xdg_top, 0u, a0);
    if (!w->xdg_toplevel) return -8;
    wl_listen(w, w->xdg_toplevel, &g_xtop_l);

    wl_argument at[1]; at[0].s = title ? title : "Agares";
    wl_call(w, w->xdg_toplevel, 2u /* SET_TITLE */, NULL, 0u, at);
    at[0].s = "dev.calinrus.agares";
    wl_call(w, w->xdg_toplevel, 3u /* SET_APP_ID */, NULL, 0u, at);
    wl_call(w, w->wl_surface, 6u /* COMMIT */, NULL, 0u, NULL);
    w->wl_roundtrip(w->wl_display);

    w->width = width;
    w->height = height;
    w->wl_fd = (int32_t)w->wl_get_fd(w->wl_display);
    w->backend = AGA_WIN_BACKEND_WAYLAND;
    return 0;
}

/* ==================== XCB Fallback Implementation ==================== */

static int32_t try_open_xcb(AgaWindow* w, uint32_t width, uint32_t height, const char* title) {
    void* lib = dlopen("libxcb.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!lib) lib = dlopen("libxcb.so", RTLD_NOW | RTLD_LOCAL);
    if (!lib) return -1;
    w->xcb_lib = lib;

    FnXcbConnect fn_conn = NULL; FnXcbHasErr fn_err = NULL; FnXcbGetFd fn_fd = NULL;
    FnXcbGetSetup fn_setup = NULL; FnXcbRootsIter fn_roots = NULL; FnXcbGenId fn_gid = NULL;
    FnXcbCreateWin fn_cwin = NULL; FnXcbCreateGc fn_cgc = NULL; FnXcbMapWin fn_map = NULL;
    FnXcbInternAtom fn_ia = NULL; FnXcbInternReply fn_ir = NULL;

    LOAD_SYM(fn_conn, lib, "xcb_connect"); LOAD_SYM(fn_err, lib, "xcb_connection_has_error");
    LOAD_SYM(fn_fd, lib, "xcb_get_file_descriptor"); LOAD_SYM(fn_setup, lib, "xcb_get_setup");
    LOAD_SYM(fn_roots, lib, "xcb_setup_roots_iterator"); LOAD_SYM(fn_gid, lib, "xcb_generate_id");
    LOAD_SYM(fn_cwin, lib, "xcb_create_window"); LOAD_SYM(fn_cgc, lib, "xcb_create_gc");
    LOAD_SYM(fn_map, lib, "xcb_map_window"); LOAD_SYM(fn_ia, lib, "xcb_intern_atom");
    LOAD_SYM(fn_ir, lib, "xcb_intern_atom_reply");
    LOAD_SYM(w->xcb_disconnect, lib, "xcb_disconnect"); LOAD_SYM(w->xcb_flush, lib, "xcb_flush");
    LOAD_SYM(w->xcb_poll_event, lib, "xcb_poll_for_event"); LOAD_SYM(w->xcb_put_image, lib, "xcb_put_image");
    LOAD_SYM(w->xcb_change_prop, lib, "xcb_change_property");

    if (!fn_conn || !fn_err || !fn_cwin || !fn_cgc || !fn_map || !w->xcb_put_image || !w->xcb_poll_event) return -2;

    int scr_idx = 0;
    w->xcb_conn = fn_conn(NULL, &scr_idx);
    if (!w->xcb_conn || fn_err(w->xcb_conn)) return -3;

    xcb_screen_t* scr = fn_roots(fn_setup(w->xcb_conn)).data;
    if (!scr) return -4;

    w->xcb_win = fn_gid(w->xcb_conn);
    w->xcb_gc  = fn_gid(w->xcb_conn);
    w->xcb_depth = scr->root_depth;
    uint32_t ev_mask = 0x00008000u | 0x00000004u | 0x00000008u | 0x00000040u | 0x00000001u | 0x00000002u | 0x00020000u;
    uint32_t vals[2] = { scr->black_pixel, ev_mask };
    fn_cwin(w->xcb_conn, 0u, w->xcb_win, scr->root, 0, 0, (uint16_t)width, (uint16_t)height, 0u, 1u, scr->root_visual, 0x00000002u | 0x00000800u, vals);
    uint32_t gc_vals[1] = { 0u };
    fn_cgc(w->xcb_conn, w->xcb_gc, w->xcb_win, 0x00010000u /* GRAPHICS_EXPOSURES */, gc_vals);

    const char* t = title ? title : "Agares";
    w->xcb_change_prop(w->xcb_conn, 0u, w->xcb_win, 39u, 31u, 8u, (uint32_t)strlen(t), t);

    xcb_intern_atom_reply_t* rp = fn_ir(w->xcb_conn, fn_ia(w->xcb_conn, 1u, 12u, "WM_PROTOCOLS"), NULL);
    xcb_intern_atom_reply_t* rd = fn_ir(w->xcb_conn, fn_ia(w->xcb_conn, 0u, 16u, "WM_DELETE_WINDOW"), NULL);
    if (rp && rd) {
        w->xcb_wm_delete = rd->atom;
        w->xcb_change_prop(w->xcb_conn, 0u, w->xcb_win, rp->atom, 4u, 32u, 1u, &rd->atom);
    }
    free(rp); free(rd);

    fn_map(w->xcb_conn, w->xcb_win);
    w->xcb_flush(w->xcb_conn);
    w->xcb_fd = (int32_t)fn_fd(w->xcb_conn);
    w->width = width;
    w->height = height;
    w->backend = AGA_WIN_BACKEND_XCB;
    return 0;
}

/* ==================== Public C11 Window API ==================== */

void* aga_win_open(uint32_t width, uint32_t height, const char* title) {
    if (width == 0u || height == 0u) return NULL;
    AgaWindow* w = (AgaWindow*)calloc(1u, sizeof(AgaWindow));
    if (!w) return NULL;
    w->wl_fd = -1; w->shm_fd = -1; w->xcb_fd = -1;

    if (try_open_wayland(w, width, height, title) == 0) return w;
    aga_win_close(w);

    w = (AgaWindow*)calloc(1u, sizeof(AgaWindow));
    if (!w) return NULL;
    w->wl_fd = -1; w->shm_fd = -1; w->xcb_fd = -1;
    if (try_open_xcb(w, width, height, title) == 0) return w;
    aga_win_close(w);
    return NULL;
}

uint32_t aga_win_backend(void* win) {
    return win ? ((AgaWindow*)win)->backend : AGA_WIN_BACKEND_NONE;
}

uint32_t aga_win_modifiers(void* win) {
    return win ? ((AgaWindow*)win)->mods : 0u;
}

int32_t aga_win_present_rgba(void* win, const uint8_t* rgba, uint32_t width, uint32_t height) {
    if (!win || !rgba || width == 0u || height == 0u) return AGA_PAL_ERR_INVALID;
    AgaWindow* w = (AgaWindow*)win;

    if (w->backend == AGA_WIN_BACKEND_WAYLAND) {
        if (wl_shm_ensure(w, width, height) != AGA_PAL_OK) return AGA_PAL_ERR_IO;
        rgba_to_xrgb8888(rgba, w->shm_map, width * height);
        wl_argument aa[3]; aa[0].o = w->shm_buf; aa[1].i = 0; aa[2].i = 0;
        wl_call(w, w->wl_surface, 1u /* ATTACH */, NULL, 0u, aa);
        wl_argument ad[4]; ad[0].i = 0; ad[1].i = 0; ad[2].i = (int32_t)width; ad[3].i = (int32_t)height;
        wl_call(w, w->wl_surface, 2u /* DAMAGE */, NULL, 0u, ad);
        wl_call(w, w->wl_surface, 6u /* COMMIT */, NULL, 0u, NULL);
        w->wl_flush(w->wl_display);
        return AGA_PAL_OK;
    }

    if (w->backend == AGA_WIN_BACKEND_XCB) {
        uint64_t bytes = (uint64_t)width * (uint64_t)height * 4u;
        if (bytes > w->xcb_bgra_cap) {
            aga_free_aligned(w->xcb_bgra);
            w->xcb_bgra = (uint8_t*)aga_alloc_aligned(bytes, 64u);
            if (!w->xcb_bgra) { w->xcb_bgra_cap = 0u; return AGA_PAL_ERR_ALLOC; }
            w->xcb_bgra_cap = bytes;
        }
        rgba_to_xrgb8888(rgba, w->xcb_bgra, width * height);
        uint32_t stride = width * 4u;
        uint32_t rows_per_band = 65536u / (stride > 0u ? stride : 4u);
        if (rows_per_band < 1u) rows_per_band = 1u;
        for (uint32_t y = 0u; y < height; y += rows_per_band) {
            uint32_t h = (y + rows_per_band <= height) ? rows_per_band : (height - y);
            w->xcb_put_image(
                w->xcb_conn, 2u /* Z_PIXMAP */, w->xcb_win, w->xcb_gc,
                (uint16_t)width, (uint16_t)h, 0, (int16_t)y, 0u, w->xcb_depth,
                h * stride, w->xcb_bgra + (size_t)y * stride
            );
        }
        w->xcb_flush(w->xcb_conn);
        return AGA_PAL_OK;
    }
    return AGA_PAL_ERR_INVALID;
}

uint32_t aga_win_poll_events(
    void*          win,
    int32_t        timeout_ms,
    AgaInputEvent* out_events,
    uint32_t       max_events,
    uint32_t*      out_width,
    uint32_t*      out_height,
    uint32_t*      out_closed
) {
    if (out_closed) *out_closed = 0u;
    if (!win) return 0u;
    AgaWindow* w = (AgaWindow*)win;

    if (w->backend == AGA_WIN_BACKEND_WAYLAND) {
        while (w->wl_prepare_read(w->wl_display) != 0) {
            w->wl_dispatch_pending(w->wl_display);
        }
        w->wl_flush(w->wl_display);
        struct pollfd pfd = { w->wl_fd, POLLIN, 0 };
        if (w->ev_count == 0u && !w->should_close) {
            int prc = poll(&pfd, 1, timeout_ms);
            if (prc > 0 && (pfd.revents & POLLIN)) {
                w->wl_read_events(w->wl_display);
            } else {
                w->wl_cancel_read(w->wl_display);
            }
        } else {
            w->wl_cancel_read(w->wl_display);
        }
        w->wl_dispatch_pending(w->wl_display);
    } else if (w->backend == AGA_WIN_BACKEND_XCB) {
        if (w->ev_count == 0u && timeout_ms != 0) {
            struct pollfd pfd = { w->xcb_fd, POLLIN, 0 };
            (void)poll(&pfd, 1, timeout_ms);
        }
        xcb_generic_event_t* ev;
        while ((ev = w->xcb_poll_event(w->xcb_conn)) != NULL) {
            uint8_t k = ev->response_type & 0x7Fu;
            if (k == 33u) {
                if (((const xcb_client_message_event_t*)ev)->data32[0] == w->xcb_wm_delete) w->should_close = 1u;
            } else if (k == 22u) {
                const xcb_configure_notify_event_t* cn = (const xcb_configure_notify_event_t*)ev;
                if (cn->width > 0u && cn->height > 0u && (cn->width != w->width || cn->height != w->height)) {
                    w->width = cn->width; w->height = cn->height;
                    aga_push_ev(w, AGA_EVENT_RESIZE, 0u, (float)w->width, (float)w->height);
                }
            } else if (k == 6u) {
                const xcb_pointer_event_t* pe = (const xcb_pointer_event_t*)ev;
                w->mouse_x = (float)pe->event_x; w->mouse_y = (float)pe->event_y;
                aga_push_ev(w, AGA_EVENT_POINTER_MOVE, 0u, w->mouse_x, w->mouse_y);
            } else if (k == 4u || k == 5u) {
                const xcb_pointer_event_t* pe = (const xcb_pointer_event_t*)ev;
                w->mouse_x = (float)pe->event_x; w->mouse_y = (float)pe->event_y;
                if (k == 4u && (pe->detail == 4u || pe->detail == 5u)) {
                    aga_push_ev(w, AGA_EVENT_POINTER_SCROLL, 0u, 0.0f, pe->detail == 4u ? 1.0f : -1.0f);
                } else if (pe->detail >= 1u && pe->detail <= 3u) {
                    uint32_t code = (k == 5u) ? ((uint32_t)pe->detail | AGA_MOUSE_RELEASE_BIT) : (uint32_t)pe->detail;
                    aga_push_ev(w, AGA_EVENT_POINTER_BTN, code, w->mouse_x, w->mouse_y);
                }
            } else if (k == 2u || k == 3u) {
                const xcb_pointer_event_t* ke = (const xcb_pointer_event_t*)ev;
                uint32_t evdev = ke->detail >= 8u ? (uint32_t)(ke->detail - 8u) : 0u;
                uint32_t pressed = (k == 2u) ? 1u : 0u;
                uint32_t mb = aga_evdev_mod_bit(evdev);
                if (mb) { if (pressed) w->mods |= mb; else w->mods &= ~mb; }
                uint32_t ak = aga_evdev_to_key(evdev);
                if (ak) aga_push_ev(w, pressed ? AGA_EVENT_KEY : AGA_EVENT_KEY_UP, ak, w->mouse_x, w->mouse_y);
                if (pressed && (w->mods & (AGA_MOD_CTRL | AGA_MOD_ALT)) == 0u) {
                    uint32_t ch = aga_evdev_to_ascii(evdev, (w->mods & AGA_MOD_SHIFT) ? 1u : 0u);
                    if (ch >= 32u && ch <= 126u) aga_push_ev(w, AGA_EVENT_TEXT_CHAR, ch, w->mouse_x, w->mouse_y);
                }
            }
            free(ev);
        }
    }

    if (out_width) *out_width = w->width;
    if (out_height) *out_height = w->height;
    if (out_closed) *out_closed = w->should_close;

    uint32_t n = w->ev_count < max_events ? w->ev_count : max_events;
    if (out_events && n > 0u) memcpy(out_events, w->ev_queue, (size_t)n * sizeof(AgaInputEvent));
    w->ev_count = 0u;
    return n;
}

void aga_win_set_title(void* win, const char* title) {
    if (!win || !title) return;
    AgaWindow* w = (AgaWindow*)win;
    if (w->backend == AGA_WIN_BACKEND_WAYLAND && w->xdg_toplevel) {
        wl_argument at[1]; at[0].s = title;
        wl_call(w, w->xdg_toplevel, 2u /* SET_TITLE */, NULL, 0u, at);
        w->wl_flush(w->wl_display);
    } else if (w->backend == AGA_WIN_BACKEND_XCB && w->xcb_conn && w->xcb_change_prop) {
        w->xcb_change_prop(w->xcb_conn, 0u, w->xcb_win, 39u, 31u, 8u, (uint32_t)strlen(title), title);
        w->xcb_flush(w->xcb_conn);
    }
}

void aga_win_close(void* win) {
    if (!win) return;
    AgaWindow* w = (AgaWindow*)win;
    if (w->wl_display) {
        wl_shm_destroy(w);
        if (w->xdg_toplevel) w->wl_proxy_destroy((struct wl_proxy*)w->xdg_toplevel);
        if (w->xdg_surface)  w->wl_proxy_destroy((struct wl_proxy*)w->xdg_surface);
        if (w->wl_surface)   w->wl_proxy_destroy((struct wl_proxy*)w->wl_surface);
        if (w->wl_pointer)   w->wl_proxy_destroy((struct wl_proxy*)w->wl_pointer);
        if (w->wl_keyboard)  w->wl_proxy_destroy((struct wl_proxy*)w->wl_keyboard);
        if (w->wl_seat)      w->wl_proxy_destroy((struct wl_proxy*)w->wl_seat);
        if (w->wl_shm)       w->wl_proxy_destroy((struct wl_proxy*)w->wl_shm);
        if (w->xdg_wm_base)  w->wl_proxy_destroy((struct wl_proxy*)w->xdg_wm_base);
        if (w->wl_compositor) w->wl_proxy_destroy((struct wl_proxy*)w->wl_compositor);
        if (w->wl_registry)  w->wl_proxy_destroy((struct wl_proxy*)w->wl_registry);
        w->wl_disconnect(w->wl_display);
    }
    if (w->xcb_conn && w->xcb_disconnect) w->xcb_disconnect(w->xcb_conn);
    aga_free_aligned(w->xcb_bgra);
    free(w);
}
