"""Interactive native Linux browser window (`agares open`) over Wayland/XCB + 64B DisplayList chrome."""

from std.benchmark import keep
from aga_ai import MaxClient, analyze_page_signals
from aga_core import (
    AGA_EVENT_KEY,
    AGA_EVENT_POINTER_BTN,
    AGA_EVENT_POINTER_SCROLL,
    AGA_EVENT_RESIZE,
    AGA_EVENT_TEXT_CHAR,
    AGA_KEY_BACKSPACE,
    AGA_KEY_DOWN,
    AGA_KEY_ENTER,
    AGA_KEY_ESC,
    AGA_KEY_F5,
    AGA_KEY_PGDN,
    AGA_KEY_PGUP,
    AGA_KEY_SPACE,
    AGA_KEY_UP,
    AGA_MOD_CTRL,
    AGA_MOUSE_LEFT,
    ATOM_A,
    InputEvent,
    NativeWindow,
    pal_peak_rss_kb,
    parse_url,
    resolve_url,
)
from aga_css import pack_rgba
from aga_dom import SemanticTree, extract_semantic_tree
from aga_layout import (
    DisplayList,
    build_display_list,
    compute_layout,
    rasterize_display_list,
)
from aga_browser.engine import BrowserEngine, PagePipelineResult

comptime CHROME_TOP_H: Int = 52
comptime CHROME_BOT_H: Int = 26
comptime AI_SIDEBAR_W: Int = 340


def _find_link_at(res: PagePipelineResult, px: Float32, py: Float32) -> String:
    """Hit-tests `LayoutTree` boxes in reverse paint order to locate an enclosing `<a href>`."""
    var i = res.layout.box_count() - 1
    while i >= 0:
        var b = res.layout.boxes[i].copy()
        if px >= b.x and px <= b.x + b.w and py >= b.y and py <= b.y + b.h:
            var cur = Int(b.node_idx)
            while cur > 0 and cur < res.doc.node_count():
                if res.doc.tag_atom[cur] == ATOM_A:
                    var href = res.doc.get_attr(cur, "href")
                    if href.byte_length() > 0:
                        return href^
                cur = Int(res.doc.parent[cur])
        i -= 1
    return ""


def _resolve_navigation_target(current_url: String, href: String) -> String:
    if (
        href.startswith("http://")
        or href.startswith("https://")
        or href.startswith("file://")
    ):
        return href
    try:
        var base = parse_url(current_url)
        return resolve_url(base, href).format()
    except:
        return href


def _compose_window_display_list(
    res: PagePipelineResult,
    win_w: Int,
    win_h: Int,
    scroll_y: Float32,
    url_text: String,
    url_focused: Bool,
    ai_open: Bool,
    ai_summary: String,
    status_line: String,
) -> DisplayList:
    """Composes scrolled page commands + native 64B DisplayCmd browser chrome & optional AI panel."""
    var content_w = win_w - AI_SIDEBAR_W if (ai_open and win_w > AI_SIDEBAR_W + 320) else win_w
    var page_dl = build_display_list(res.doc, res.styles, res.layout)
    var out = DisplayList(win_w, win_h)

    # 1. Page viewport backdrop
    out.push_rect(0.0, Float32(CHROME_TOP_H), Float32(content_w), Float32(win_h - CHROME_TOP_H - CHROME_BOT_H), pack_rgba(11, 17, 32, 255), 0.0, -1)

    # 2. Emit scrolled page commands clipped to content viewport
    var y_top = Float32(CHROME_TOP_H)
    var y_bot = Float32(win_h - CHROME_BOT_H)
    for i in range(len(page_dl.cmds)):
        var cmd = page_dl.cmds[i].copy()
        cmd.y = cmd.y + y_top - scroll_y
        if cmd.y + cmd.h < y_top and cmd.h > 0.0:
            continue
        if cmd.y > y_bot:
            continue
        if cmd.x >= Float32(content_w):
            continue
        if cmd.kind == 4:  # CMD_TEXT_RUN: re-copy text into `out`
            var ts = Int(cmd.text_off)
            var tl = Int(cmd.text_len)
            var s = String()
            for k in range(tl):
                if ts + k < len(page_dl.text_buf):
                    s += chr(Int(page_dl.text_buf[ts + k]))
            out.push_text(cmd.x, cmd.y, s, cmd.rgba, cmd.font_size, (cmd.flags & 1) != 0, cmd.node_idx)
        else:
            if cmd.x + cmd.w > Float32(content_w):
                cmd.w = Float32(content_w) - cmd.x
            out.cmds.append(cmd^)

    # 3. Top browser chrome (always paints over scrolled content)
    out.push_rect(0.0, 0.0, Float32(win_w), Float32(CHROME_TOP_H), pack_rgba(15, 23, 42, 255), 0.0, -1)
    out.push_rect(0.0, Float32(CHROME_TOP_H - 1), Float32(win_w), 1.0, pack_rgba(51, 65, 85, 255), 0.0, -1)

    # Back button [10..44]
    out.push_rect(10.0, 10.0, 34.0, 32.0, pack_rgba(30, 41, 59, 255), 6.0, -1)
    out.push_text(21.0, 19.0, "<", pack_rgba(226, 232, 240, 255), 14.0, True, -1)

    # Reload button [50..84]
    out.push_rect(50.0, 10.0, 34.0, 32.0, pack_rgba(30, 41, 59, 255), 6.0, -1)
    out.push_text(61.0, 19.0, "R", pack_rgba(226, 232, 240, 255), 14.0, True, -1)

    # URL omnibox [94 .. win_w - 86]
    var url_x: Float32 = 94.0
    var url_w = Float32(win_w - 180) if win_w > 260 else Float32(80)
    var url_bg = pack_rgba(17, 24, 39, 255)
    var url_bd = pack_rgba(16, 185, 129, 255) if url_focused else pack_rgba(51, 65, 85, 255)
    out.push_rect(url_x, 10.0, url_w, 32.0, url_bg, 6.0, -1)
    out.push_border(url_x, 10.0, url_w, 32.0, url_bd, 1.0, 6.0, -1)
    var display_url = url_text + ("_" if url_focused else "")
    var max_url_chars = Int((url_w - 20.0) / 6.0)
    if max_url_chars > 4 and display_url.byte_length() > max_url_chars:
        var start_cut = display_url.byte_length() - max_url_chars
        var sliced = String(display_url[byte=start_cut:])
        display_url = sliced^
    out.push_text(url_x + 10.0, 20.0, display_url, pack_rgba(241, 245, 249, 255), 12.0, False, -1)

    # AI / MAX sidebar toggle button [win_w - 76 .. win_w - 10]
    var ai_btn_x = Float32(win_w - 76)
    var ai_bg = pack_rgba(16, 185, 129, 255) if ai_open else pack_rgba(30, 41, 59, 255)
    var ai_fg = pack_rgba(10, 14, 20, 255) if ai_open else pack_rgba(16, 185, 129, 255)
    out.push_rect(ai_btn_x, 10.0, 66.0, 32.0, ai_bg, 6.0, -1)
    out.push_text(ai_btn_x + 14.0, 19.0, "AI/MAX", ai_fg, 12.0, True, -1)

    # 4. Optional AI / MAX Sidebar
    if ai_open and win_w > AI_SIDEBAR_W + 320:
        var sx = Float32(content_w)
        out.push_rect(sx, y_top, Float32(AI_SIDEBAR_W), y_bot - y_top, pack_rgba(15, 23, 42, 255), 0.0, -1)
        out.push_rect(sx, y_top, 1.0, y_bot - y_top, pack_rgba(51, 65, 85, 255), 0.0, -1)
        out.push_text(sx + 14.0, y_top + 14.0, "AGARES LOCAL AI / MAX", pack_rgba(16, 185, 129, 255), 12.0, True, -1)
        # Render wrapped lines from ai_summary
        var b = ai_summary.as_bytes()
        var line_y = y_top + 38.0
        var cur = String()
        for i in range(len(b)):
            var c = b[i]
            if c == 10 or cur.byte_length() >= 48:
                out.push_text(sx + 14.0, line_y, cur, pack_rgba(203, 213, 225, 255), 10.0, False, -1)
                line_y += 16.0
                cur = ""
                if line_y > y_bot - 18.0:
                    break
                if c != 10:
                    cur += chr(Int(c))
            else:
                cur += chr(Int(c))
        if cur.byte_length() > 0 and line_y <= y_bot - 18.0:
            out.push_text(sx + 14.0, line_y, cur, pack_rgba(203, 213, 225, 255), 10.0, False, -1)

    # 5. Bottom telemetry status bar
    out.push_rect(0.0, y_bot, Float32(win_w), Float32(CHROME_BOT_H), pack_rgba(10, 15, 28, 255), 0.0, -1)
    out.push_rect(0.0, y_bot, Float32(win_w), 1.0, pack_rgba(30, 41, 59, 255), 0.0, -1)
    out.push_text(12.0, y_bot + 7.0, status_line, pack_rgba(148, 163, 184, 255), 10.0, False, -1)
    return out^


def run_interactive_browser(
    initial_target: String = "examples/welcome.html",
    init_w: Int = 1280,
    init_h: Int = 800,
    max_url: String = "http://127.0.0.1:8000",
    threads: Int = 0,
) raises:
    """Opens native Wayland/XCB browser window with 0.0% idle wait and interactive navigation."""
    var win = NativeWindow(init_w, init_h, "Agares Browser")
    var backend_str = win.backend_name()
    var win_w = init_w
    var win_h = init_h
    var engine = BrowserEngine()
    var history = List[String]()
    var current_url = initial_target
    var url_input = initial_target
    var url_focused = False
    var ai_open = False
    var scroll_y: Float32 = 0.0

    var res = engine.run_pipeline(current_url, win_w, win_h - CHROME_TOP_H - CHROME_BOT_H, False, threads)
    var title = res.doc.extract_title()
    if title.byte_length() > 0:
        win.set_title(title + " - Agares")
    var ai_summary = String("Press Ctrl+K or AI/MAX for local analysis.")
    var dirty = True
    var events = List[InputEvent]()

    while True:
        if dirty:
            var content_w = win_w - AI_SIDEBAR_W if (ai_open and win_w > AI_SIDEBAR_W + 320) else win_w
            var content_h = win_h - CHROME_TOP_H - CHROME_BOT_H
            if res.layout.viewport_w != content_w or res.layout.viewport_h != content_h:
                res.layout = compute_layout(res.doc, res.styles, content_w, content_h)

            var max_scroll = res.layout.content_height() - Float32(content_h) + 32.0
            if max_scroll < 0.0:
                max_scroll = 0.0
            if scroll_y < 0.0:
                scroll_y = 0.0
            elif scroll_y > max_scroll:
                scroll_y = max_scroll

            var status = (
                backend_str
                + " | nodes="
                + String(res.timing.dom_nodes)
                + " | parse="
                + String(Int(res.timing.parse_us))
                + "us | layout="
                + String(Int(res.timing.layout_us))
                + "us | RSS="
                + String(pal_peak_rss_kb() // 1024)
                + "MiB | Ctrl+L URL | Ctrl+K AI"
            )
            var dl = _compose_window_display_list(
                res, win_w, win_h, scroll_y, url_input, url_focused, ai_open, ai_summary, status
            )
            var fb = rasterize_display_list(dl, threads)
            win.present_rgba(fb.pixels.data_addr(), fb.width, fb.height)
            keep(fb)
            dirty = False

        # True 0.0% CPU blocking idle wait until next OS event arrives.
        var poll_res = win.poll_events(-1, events)
        if poll_res[2]:
            break
        if poll_res[0] > 0 and poll_res[1] > 0 and (poll_res[0] != win_w or poll_res[1] != win_h):
            win_w = poll_res[0]
            win_h = poll_res[1]
            dirty = True

        var mods = win.modifiers()
        for ei in range(len(events)):
            var ev = events[ei].copy()
            if ev.kind == AGA_EVENT_RESIZE:
                dirty = True
            elif ev.kind == AGA_EVENT_POINTER_SCROLL:
                scroll_y -= ev.y * 48.0
                dirty = True
            elif ev.kind == AGA_EVENT_POINTER_BTN and ev.code == AGA_MOUSE_LEFT:
                var mx = ev.x
                var my = ev.y
                if my < Float32(CHROME_TOP_H):
                    if mx >= 10.0 and mx <= 44.0 and len(history) > 0:
                        current_url = history.pop()
                        url_input = current_url
                        url_focused = False
                        scroll_y = 0.0
                        try:
                            res = engine.run_pipeline(current_url, win_w, win_h - CHROME_TOP_H - CHROME_BOT_H, False, threads)
                            var t = res.doc.extract_title()
                            win.set_title((t + " - Agares") if t.byte_length() > 0 else "Agares")
                        except:
                            pass
                        dirty = True
                    elif mx >= 50.0 and mx <= 84.0:
                        url_focused = False
                        scroll_y = 0.0
                        try:
                            engine.cache.clear()
                            res = engine.run_pipeline(current_url, win_w, win_h - CHROME_TOP_H - CHROME_BOT_H, False, threads)
                        except:
                            pass
                        dirty = True
                    elif mx >= Float32(win_w - 76):
                        ai_open = not ai_open
                        if ai_open:
                            var sem = extract_semantic_tree(res.doc, 512)
                            var sig = analyze_page_signals(res.doc)
                            var client = MaxClient(max_url)
                            try:
                                var ans = client.query_semantic_tree(sem, "Summarize main sections and links", 5, True)
                                ai_summary = (
                                    "Backend: " + ans.backend_used + "\n"
                                    + "Scripts: " + String(sig.script_count)
                                    + " | Trackers: " + String(sig.tracker_hits) + "\n\n"
                                    + ans.answer
                                )
                            except:
                                ai_summary = sem.format_compact()
                        dirty = True
                    elif mx >= 94.0 and mx < Float32(win_w - 82):
                        url_focused = True
                        dirty = True
                else:
                    url_focused = False
                    var href = _find_link_at(res, mx, my - Float32(CHROME_TOP_H) + scroll_y)
                    if href.byte_length() > 0:
                        var next_url = _resolve_navigation_target(current_url, href)
                        history.append(current_url)
                        current_url = next_url
                        url_input = current_url
                        scroll_y = 0.0
                        try:
                            res = engine.run_pipeline(current_url, win_w, win_h - CHROME_TOP_H - CHROME_BOT_H, False, threads)
                            var t = res.doc.extract_title()
                            win.set_title((t + " - Agares") if t.byte_length() > 0 else "Agares")
                        except:
                            pass
                    dirty = True
            elif ev.kind == AGA_EVENT_TEXT_CHAR and url_focused:
                url_input += chr(Int(ev.code))
                dirty = True
            elif ev.kind == AGA_EVENT_KEY:
                if (mods & AGA_MOD_CTRL) != 0 and ev.code == UInt32(ord("L")):
                    url_focused = True
                    dirty = True
                elif (mods & AGA_MOD_CTRL) != 0 and ev.code == UInt32(ord("K")):
                    ai_open = not ai_open
                    if ai_open:
                        var sem = extract_semantic_tree(res.doc, 512)
                        var client = MaxClient(max_url)
                        try:
                            var ans = client.query_semantic_tree(sem, "Summarize page", 5, True)
                            ai_summary = "Backend: " + ans.backend_used + "\n\n" + ans.answer
                        except:
                            ai_summary = sem.format_compact()
                    dirty = True
                elif ev.code == AGA_KEY_ESC and url_focused:
                    url_focused = False
                    url_input = current_url
                    dirty = True
                elif ev.code == AGA_KEY_BACKSPACE and url_focused:
                    var blen = url_input.byte_length()
                    if blen > 0:
                        var shortened = String(url_input[byte = 0 : blen - 1])
                        url_input = shortened^
                        dirty = True
                elif ev.code == AGA_KEY_ENTER and url_focused:
                    url_focused = False
                    var target = url_input
                    if (
                        not target.startswith("http://")
                        and not target.startswith("https://")
                        and not target.startswith("file://")
                        and not target.startswith("/")
                        and not target.startswith("examples/")
                        and not target.startswith("./")
                    ):
                        target = "https://" + target
                    history.append(current_url)
                    current_url = target
                    url_input = current_url
                    scroll_y = 0.0
                    try:
                        res = engine.run_pipeline(current_url, win_w, win_h - CHROME_TOP_H - CHROME_BOT_H, False, threads)
                        var t = res.doc.extract_title()
                        win.set_title((t + " - Agares") if t.byte_length() > 0 else "Agares")
                    except e:
                        ai_open = True
                        ai_summary = "Navigation error:\n" + String(e)
                    dirty = True
                elif not url_focused:
                    if ev.code == AGA_KEY_DOWN:
                        scroll_y += 48.0
                        dirty = True
                    elif ev.code == AGA_KEY_UP:
                        scroll_y -= 48.0
                        dirty = True
                    elif ev.code == AGA_KEY_PGDN or ev.code == AGA_KEY_SPACE:
                        scroll_y += Float32(win_h - CHROME_TOP_H - CHROME_BOT_H) * 0.85
                        dirty = True
                    elif ev.code == AGA_KEY_PGUP:
                        scroll_y -= Float32(win_h - CHROME_TOP_H - CHROME_BOT_H) * 0.85
                        dirty = True
                    elif ev.code == AGA_KEY_F5:
                        try:
                            engine.cache.clear()
                            res = engine.run_pipeline(current_url, win_w, win_h - CHROME_TOP_H - CHROME_BOT_H, False, threads)
                        except:
                            pass
                        dirty = True
