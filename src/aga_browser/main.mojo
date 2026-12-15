"""Agares CLI entrypoint (`agares devices | fetch | parse | layout | render | semantic | ai | bench`)."""

from std.sys import argv
from aga_ai import MaxClient, analyze_page_signals
from aga_core import (
    AGA_ENC_CAP_BROTLI,
    AGA_ENC_CAP_GZIP,
    AGA_ENC_CAP_ZSTD,
    pal_accel_probe,
    pal_cpu_count,
    pal_exit,
    pal_gpu_shutdown,
    pal_net_codec_caps,
    pal_peak_rss_kb,
    pal_pool_shutdown,
    pal_write_stderr,
)
from aga_dom import NODE_ELEMENT, NODE_TEXT, extract_semantic_tree
from aga_browser.bench_cmd import run_builtin_bench
from aga_browser.engine import BrowserEngine
from aga_browser.window_app import run_interactive_browser


def print_help():
    print("Agares 0.2.0 — Clean-room data-oriented web browser engine in Mojo 1.2 + C11 PAL")
    print("")
    print("Usage:")
    print("  agares open [url_or_path] [--viewport WxH] [--max-url URL] [--threads N]")
    print("  agares devices [--json] [--max-url http://127.0.0.1:8000]")
    print("  agares fetch <url_or_path> [--headers]")
    print("  agares parse <url_or_path> [--stats] [--tree]")
    print("  agares layout <url_or_path> [--viewport WxH] [--dump]")
    print("  agares render <url_or_path> -o <out.ppm> [--viewport WxH] [--threads N]")
    print("  agares semantic <url_or_path> [--budget N]")
    print('  agares ai <url_or_path> [--query "..."] [--budget N] [--top K] [--max-url URL] [--model NAME] [--offline]')
    print("  agares bench [--cards N] [--viewport WxH] [--iters K] [--threads N] [--gpu] [--json]")


def _parse_viewport(spec: String) raises -> Tuple[Int, Int]:
    var b = spec.as_bytes()
    var x_pos = -1
    for i in range(len(b)):
        if b[i] == 120 or b[i] == 88:  # 'x' or 'X'
            x_pos = i
            break
    if x_pos <= 0 or x_pos + 1 >= len(b):
        raise Error("Invalid viewport format (expected WxH): " + spec)
    var w = Int(String(spec[byte=0:x_pos]))
    var h = Int(String(spec[byte = x_pos + 1 :]))
    if w <= 0 or h <= 0 or w > 8192 or h > 8192:
        raise Error("Viewport dimensions out of range (1..8192): " + spec)
    return Tuple[Int, Int](w, h)


def _cmd_devices(as_json: Bool, max_url: String):
    var client = MaxClient(max_url)
    var info = client.probe()
    var cpus = pal_cpu_count()
    var vram_mib = info.cuda_vram_bytes // (1024 * 1024)
    var codecs = pal_net_codec_caps()
    var enc_list = String()
    if (codecs & AGA_ENC_CAP_GZIP) != 0:
        enc_list += "gzip"
    if (codecs & AGA_ENC_CAP_BROTLI) != 0:
        if enc_list.byte_length() > 0:
            enc_list += ","
        enc_list += "br"
    if (codecs & AGA_ENC_CAP_ZSTD) != 0:
        if enc_list.byte_length() > 0:
            enc_list += ","
        enc_list += "zstd"
    if enc_list.byte_length() == 0:
        enc_list = "identity"
    if as_json:
        print(
            '{"cpus":'
            + String(cpus)
            + ',"tls":'
            + ("true" if info.has_tls() else "false")
            + ',"http_codecs":"'
            + enc_list
            + '","cuda":'
            + ("true" if info.has_cuda() else "false")
            + ',"cuda_devices":'
            + String(info.cuda_device_count)
            + ',"cuda_sm":"'
            + String(info.cuda_sm_major)
            + "."
            + String(info.cuda_sm_minor)
            + '","cuda_vram_mib":'
            + String(vram_mib)
            + ',"gpu_name":"'
            + info.gpu_name
            + '","nvrtc":'
            + ("true" if info.has_nvrtc() else "false")
            + ',"vulkan":'
            + ("true" if info.has_vulkan() else "false")
            + ',"vulkan_api":"'
            + String(info.vulkan_major)
            + "."
            + String(info.vulkan_minor)
            + '","max_serve":'
            + ("true" if info.has_max_serve() else "false")
            + ',"max_endpoint":"'
            + max_url
            + '"}'
        )
        return

    print("Agares 0.2.0 Runtime & Accelerator Discovery")
    print("  CPU Logical Threads : " + String(cpus) + " (hybrid-core PAL work-stealing pool)")
    print("  TLS 1.3 (dlopen)    : " + ("available (libssl)" if info.has_tls() else "unavailable"))
    print("  HTTP Codecs (dlopen): " + enc_list)
    if info.has_cuda():
        print(
            "  CUDA Driver         : "
            + info.gpu_name
            + " (SM "
            + String(info.cuda_sm_major)
            + "."
            + String(info.cuda_sm_minor)
            + ", "
            + String(vram_mib)
            + " MiB VRAM)"
        )
    else:
        print("  CUDA Driver         : none (CPU-only host)")
    if info.has_nvrtc():
        print("  NVRTC JIT           : " + String(info.nvrtc_major) + "." + String(info.nvrtc_minor))
    else:
        print("  NVRTC JIT           : unavailable")
    if info.has_vulkan():
        print("  Vulkan Loader       : " + String(info.vulkan_major) + "." + String(info.vulkan_minor))
    else:
        print("  Vulkan Loader       : unavailable")
    print(
        "  Modular MAX Serve   : "
        + ("online at " + max_url if info.has_max_serve() else "offline (" + max_url + "; Tier-0 Mojo SIMD active)")
    )


def _cmd_fetch(target: String, show_headers: Bool) raises:
    var engine = BrowserEngine()
    var res = engine.load_document(target)
    var resp = res[0].copy()
    print(
        "HTTP "
        + String(resp.status_code)
        + " "
        + resp.reason
        + " | "
        + resp.content_type
        + " | "
        + String(resp.body_len)
        + " bytes | "
        + String(res[2])
        + " us"
    )
    if show_headers:
        for i in range(len(resp.headers)):
            print("  " + resp.headers[i].name + ": " + resp.headers[i].value)


def _cmd_parse(target: String, show_stats: Bool, show_tree: Bool) raises:
    var engine = BrowserEngine()
    var res = engine.load_document(target)
    var resp = res[0].copy()
    var doc = res[1].copy()
    print("Title    : " + doc.extract_title())
    print(
        "Nodes    : "
        + String(doc.node_count())
        + " (elements="
        + String(doc.count_elements())
        + ", links="
        + String(doc.count_links())
        + ", attrs="
        + String(doc.attr_count())
        + ", max_depth="
        + String(doc.max_depth_seen)
        + ")"
    )
    if show_stats or not show_tree:
        print(
            "Timing   : fetch="
            + String(res[2])
            + " us | parse="
            + String(res[3])
            + " us | bytes="
            + String(resp.body_len)
            + " | truncated="
            + ("true" if doc.truncated else "false")
        )
    if show_tree:
        var limit = doc.node_count() if doc.node_count() < 120 else 120
        for i in range(limit):
            var indent = String()
            for _ in range(Int(doc.depth[i])):
                indent += "  "
            if doc.kind[i] == NODE_ELEMENT:
                print(indent + "<" + doc.tag_name(i) + "> #" + String(i))
            elif doc.kind[i] == NODE_TEXT:
                var txt = doc.node_text(i)
                if txt.byte_length() > 60:
                    txt = String(txt[byte=0:60]) + "..."
                print(indent + '"' + txt + '"')


def _cmd_layout(target: String, vw: Int, vh: Int, dump: Bool) raises:
    var engine = BrowserEngine()
    var res = engine.run_pipeline(target, vw, vh, False, 1)
    print(
        "Layout   : viewport="
        + String(vw)
        + "x"
        + String(vh)
        + " | boxes="
        + String(res.timing.layout_boxes)
        + " | display_cmds="
        + String(res.timing.display_cmds)
        + " | content_h="
        + String(res.layout.content_height())
        + " px"
    )
    print(
        "Timing   : fetch="
        + String(res.timing.fetch_us)
        + " us | parse="
        + String(res.timing.parse_us)
        + " us | style="
        + String(res.timing.style_us)
        + " us | layout="
        + String(res.timing.layout_us)
        + " us | dl="
        + String(res.timing.display_us)
        + " us"
    )
    if dump:
        var limit = res.layout.box_count() if res.layout.box_count() < 80 else 80
        for i in range(limit):
            var b = res.layout.boxes[i].copy()
            var label = res.doc.tag_name(Int(b.node_idx))
            if label.byte_length() == 0:
                label = "#text"
            print(
                "  box["
                + String(i)
                + "] <"
                + label
                + "> x="
                + String(b.x)
                + " y="
                + String(b.y)
                + " w="
                + String(b.w)
                + " h="
                + String(b.h)
            )


def _cmd_render(target: String, out_path: String, vw: Int, vh: Int, threads: Int) raises:
    if out_path.byte_length() == 0:
        raise Error("agares render requires -o <output.ppm>")
    var engine = BrowserEngine()
    var res = engine.run_pipeline(target, vw, vh, True, threads)
    res.framebuffer.write_ppm(out_path)
    print(
        "Rendered : "
        + out_path
        + " ("
        + String(vw)
        + "x"
        + String(vh)
        + ", "
        + String(res.timing.display_cmds)
        + " cmds)"
    )
    print(
        "Timing   : parse="
        + String(res.timing.parse_us)
        + " us | style="
        + String(res.timing.style_us)
        + " us | layout="
        + String(res.timing.layout_us)
        + " us | raster="
        + String(res.timing.raster_us)
        + " us | total="
        + String(res.timing.total_us)
        + " us | rss="
        + String(res.timing.peak_rss_kb)
        + " KiB"
    )


def _cmd_semantic(target: String, budget: Int) raises:
    var engine = BrowserEngine()
    var res = engine.load_document(target)
    var sem = extract_semantic_tree(res[1], budget)
    print(sem.format_compact())
    print(
        "Semantic : nodes="
        + String(len(sem.nodes))
        + " | est_tokens="
        + String(sem.estimated_tokens)
        + "/"
        + String(budget)
    )


def _cmd_ai(
    target: String,
    query: String,
    budget: Int,
    top_k: Int,
    max_url: String,
    model: String,
    offline: Bool,
) raises:
    var engine = BrowserEngine()
    var res = engine.load_document(target)
    var doc = res[1].copy()
    var sem = extract_semantic_tree(doc, budget)
    var safety = analyze_page_signals(doc)

    var effective_query = query if query.byte_length() > 0 else String("architecture summary performance")
    var client = MaxClient(max_url, model)
    var ai_res = client.query_semantic_tree(sem, effective_query, top_k, not offline)

    print("Backend  : " + ai_res.backend_used + " (MAX online=" + ("true" if ai_res.max_online else "false") + ")")
    print(
        "Safety   : scripts="
        + String(safety.script_count)
        + ", trackers="
        + String(safety.tracker_hits)
        + ", external_links="
        + String(safety.external_link_count)
        + ", risk="
        + String(safety.risk_score)
    )
    print(ai_res.answer)


def _dispatch() raises:
    var args = argv()
    var argc = len(args)
    if argc < 2:
        print_help()
        return

    var cmd = String(args[1])
    if cmd == "--help" or cmd == "-h" or cmd == "help":
        print_help()
        return
    if cmd == "--version" or cmd == "-V":
        print("agares 0.2.0 (Mojo 1.2 + C11 PAL)")
        return

    if cmd == "open":
        var target = String("examples/welcome.html")
        var vw = 1280
        var vh = 800
        var max_url = String("http://127.0.0.1:8000")
        var threads = 0
        var i = 2
        if i < argc and not String(args[i]).startswith("-"):
            target = String(args[i])
            i += 1
        while i < argc:
            var a = String(args[i])
            if a == "--viewport" and i + 1 < argc:
                var vp = _parse_viewport(String(args[i + 1]))
                vw = vp[0]
                vh = vp[1]
                i += 2
            elif a == "--max-url" and i + 1 < argc:
                max_url = String(args[i + 1])
                i += 2
            elif (a == "--threads" or a == "-t") and i + 1 < argc:
                threads = Int(String(args[i + 1]))
                i += 2
            else:
                raise Error("Unknown flag for agares open: " + a)
        run_interactive_browser(target, vw, vh, max_url, threads)
        return

    if cmd == "devices":
        var as_json = False
        var max_url = String("http://127.0.0.1:8000")
        var i = 2
        while i < argc:
            var a = String(args[i])
            if a == "--json":
                as_json = True
                i += 1
            elif a == "--max-url" and i + 1 < argc:
                max_url = String(args[i + 1])
                i += 2
            else:
                raise Error("Unknown flag for agares devices: " + a)
        _cmd_devices(as_json, max_url)
        return

    if cmd == "fetch":
        if argc < 3:
            raise Error("agares fetch requires a URL or file path")
        var target = String(args[2])
        var show_hdrs = False
        for i in range(3, argc):
            var a = String(args[i])
            if a == "--headers":
                show_hdrs = True
            else:
                raise Error("Unknown flag for agares fetch: " + a)
        _cmd_fetch(target, show_hdrs)
        return

    if cmd == "parse":
        if argc < 3:
            raise Error("agares parse requires a URL or file path")
        var target = String(args[2])
        var show_stats = False
        var show_tree = False
        for i in range(3, argc):
            var a = String(args[i])
            if a == "--stats":
                show_stats = True
            elif a == "--tree":
                show_tree = True
            else:
                raise Error("Unknown flag for agares parse: " + a)
        _cmd_parse(target, show_stats, show_tree)
        return

    if cmd == "layout":
        if argc < 3:
            raise Error("agares layout requires a URL or file path")
        var target = String(args[2])
        var vw = 1280
        var vh = 720
        var dump = False
        var i = 3
        while i < argc:
            var a = String(args[i])
            if a == "--viewport" and i + 1 < argc:
                var vp = _parse_viewport(String(args[i + 1]))
                vw = vp[0]
                vh = vp[1]
                i += 2
            elif a == "--dump":
                dump = True
                i += 1
            else:
                raise Error("Unknown flag for agares layout: " + a)
        _cmd_layout(target, vw, vh, dump)
        return

    if cmd == "render":
        if argc < 3:
            raise Error("agares render requires a URL or file path and -o <out.ppm>")
        var target = String(args[2])
        var out_path = String("")
        var vw = 1280
        var vh = 720
        var threads = 0
        var i = 3
        while i < argc:
            var a = String(args[i])
            if (a == "-o" or a == "--output") and i + 1 < argc:
                out_path = String(args[i + 1])
                i += 2
            elif a == "--viewport" and i + 1 < argc:
                var vp = _parse_viewport(String(args[i + 1]))
                vw = vp[0]
                vh = vp[1]
                i += 2
            elif (a == "--threads" or a == "-t") and i + 1 < argc:
                threads = Int(String(args[i + 1]))
                i += 2
            else:
                raise Error("Unknown flag for agares render: " + a)
        _cmd_render(target, out_path, vw, vh, threads)
        return

    if cmd == "semantic":
        if argc < 3:
            raise Error("agares semantic requires a URL or file path")
        var target = String(args[2])
        var budget = 1024
        var i = 3
        while i < argc:
            var a = String(args[i])
            if a == "--budget" and i + 1 < argc:
                budget = Int(String(args[i + 1]))
                i += 2
            else:
                raise Error("Unknown flag for agares semantic: " + a)
        _cmd_semantic(target, budget)
        return

    if cmd == "ai":
        if argc < 3:
            raise Error("agares ai requires a URL or file path")
        var target = String(args[2])
        var query = String("")
        var budget = 1024
        var top_k = 5
        var max_url = String("http://127.0.0.1:8000")
        var model = String("default")
        var offline = False
        var i = 3
        while i < argc:
            var a = String(args[i])
            if a == "--query" and i + 1 < argc:
                query = String(args[i + 1])
                i += 2
            elif a == "--budget" and i + 1 < argc:
                budget = Int(String(args[i + 1]))
                i += 2
            elif a == "--top" and i + 1 < argc:
                top_k = Int(String(args[i + 1]))
                i += 2
            elif a == "--max-url" and i + 1 < argc:
                max_url = String(args[i + 1])
                i += 2
            elif a == "--model" and i + 1 < argc:
                model = String(args[i + 1])
                i += 2
            elif a == "--offline":
                offline = True
                i += 1
            else:
                raise Error("Unknown flag for agares ai: " + a)
        _cmd_ai(target, query, budget, top_k, max_url, model, offline)
        return

    if cmd == "bench":
        var cards = 300
        var vw = 1280
        var vh = 720
        var iters = 7
        var threads = 0
        var as_json = False
        var run_gpu = False
        var i = 2
        while i < argc:
            var a = String(args[i])
            if a == "--cards" and i + 1 < argc:
                cards = Int(String(args[i + 1]))
                i += 2
            elif a == "--viewport" and i + 1 < argc:
                var vp = _parse_viewport(String(args[i + 1]))
                vw = vp[0]
                vh = vp[1]
                i += 2
            elif a == "--iters" and i + 1 < argc:
                iters = Int(String(args[i + 1]))
                i += 2
            elif (a == "--threads" or a == "-t") and i + 1 < argc:
                threads = Int(String(args[i + 1]))
                i += 2
            elif a == "--json":
                as_json = True
                i += 1
            elif a == "--gpu":
                run_gpu = True
                i += 1
            else:
                raise Error("Unknown flag for agares bench: " + a)
        run_builtin_bench(cards, vw, vh, iters, threads, as_json, run_gpu)
        return

    raise Error("Unknown command: " + cmd)


def main():
    try:
        _dispatch()
        pal_gpu_shutdown()
        pal_pool_shutdown()
    except e:
        pal_gpu_shutdown()
        pal_write_stderr("agares error: " + String(e) + "\n")
        pal_exit(1)
