"""Built-in reproducible micro-benchmark suite (`agares bench`)."""

from std.benchmark import keep
from aga_ai import (
    Q8Matrix,
    TensorF32,
    matvec_f32_gpu,
    matvec_f32_simd,
    matvec_q8_0_simd,
)
from aga_core import pal_cpu_count, pal_peak_rss_kb, pal_time_ns
from aga_css import compute_styles, parse_stylesheet
from aga_dom import extract_semantic_tree, parse_html_bytes
from aga_layout import build_display_list, compute_layout, rasterize_display_list


def _generate_synthetic_html(cards: Int) -> String:
    var out = String(
        "<!DOCTYPE html><html><head><title>Agares Benchmark Document</title><style>"
        "body { background-color: #0b1120; color: #e2e8f0; padding: 24px; }"
        ".header { background-color: #111827; padding: 16px; border-radius: 8px; margin-bottom: 16px; }"
        ".row { display: flex; gap: 16px; margin-bottom: 12px; }"
        ".card { flex-grow: 1; background-color: #1e293b; border: 1px solid #334155; border-radius: 8px; padding: 14px; }"
        ".tag { color: #10b981; font-size: 14px; }"
        "h1 { color: #f8fafc; font-size: 28px; }"
        "h2 { color: #38bdf8; font-size: 18px; }"
        "p { color: #cbd5e1; font-size: 14px; }"
        "</style></head><body>"
        "<header class='header'><h1>Agares Native Mojo 1.2 Benchmark</h1>"
        "<p>Data-oriented SoA DOM, SIMD parsers, Flexbox layout, 64B DisplayList, and local AI.</p></header>"
        "<main>"
    )
    var rows = (cards + 2) // 3
    var idx = 0
    for _ in range(rows):
        out += "<div class='row'>"
        for _ in range(3):
            if idx >= cards:
                break
            out += (
                "<article class='card' id='card-"
                + String(idx)
                + "'><h2>Subsystem #"
                + String(idx)
                + "</h2><p>SIMD structural scanning processes 32 bytes per iteration with SoA cache locality and zero pointer chasing.</p>"
                + "<a class='tag' href='https://agares.dev/module/"
                + String(idx)
                + "'>Inspect module "
                + String(idx)
                + "</a></article>"
            )
            idx += 1
        out += "</div>"
    out += "</main></body></html>"
    return out^


def _median_us(mut samples: List[Float64]) -> Float64:
    var n = len(samples)
    if n == 0:
        return 0.0
    for i in range(1, n):
        var key = samples[i]
        var j = i - 1
        while j >= 0 and samples[j] > key:
            samples[j + 1] = samples[j]
            j -= 1
        samples[j + 1] = key
    return samples[n // 2]


def run_builtin_bench(
    cards: Int = 300,
    viewport_w: Int = 1280,
    viewport_h: Int = 720,
    iters: Int = 7,
    threads: Int = 0,
    as_json: Bool = False,
    run_gpu: Bool = False,
) raises:
    var html = _generate_synthetic_html(cards)
    var hb = html.as_bytes()
    var hptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(hb.unsafe_ptr()))
    var html_bytes = len(hb)
    var runs = iters if iters >= 3 else 3

    # Warmup
    var warm_doc = parse_html_bytes(hptr, html_bytes)
    var css_text = warm_doc.extract_style_blocks()
    var warm_sheet = parse_stylesheet(css_text)
    var warm_styles = compute_styles(warm_doc, warm_sheet)
    var warm_layout = compute_layout(warm_doc, warm_styles, viewport_w, viewport_h)
    var warm_dl = build_display_list(warm_doc, warm_styles, warm_layout)
    var warm_fb = rasterize_display_list(warm_dl, threads)
    keep(warm_fb)

    var parse_samples = List[Float64]()
    var style_samples = List[Float64]()
    var layout_samples = List[Float64]()
    var semantic_samples = List[Float64]()
    var raster_1t_samples = List[Float64]()
    var raster_mt_samples = List[Float64]()

    for _ in range(runs):
        var t0 = pal_time_ns()
        var doc = parse_html_bytes(hptr, html_bytes)
        var t1 = pal_time_ns()
        parse_samples.append(Float64(t1 - t0) / 1000.0)

        var ts0 = pal_time_ns()
        var sheet = parse_stylesheet(css_text)
        var styles = compute_styles(doc, sheet)
        var ts1 = pal_time_ns()
        style_samples.append(Float64(ts1 - ts0) / 1000.0)

        var tl0 = pal_time_ns()
        var layout = compute_layout(doc, styles, viewport_w, viewport_h)
        var dl = build_display_list(doc, styles, layout)
        var tl1 = pal_time_ns()
        layout_samples.append(Float64(tl1 - tl0) / 1000.0)

        var te0 = pal_time_ns()
        var sem = extract_semantic_tree(doc, 2048)
        var te1 = pal_time_ns()
        keep(sem)
        semantic_samples.append(Float64(te1 - te0) / 1000.0)

        var tr0 = pal_time_ns()
        var fb1 = rasterize_display_list(dl, 1)
        var tr1 = pal_time_ns()
        keep(fb1)
        raster_1t_samples.append(Float64(tr1 - tr0) / 1000.0)

        var tm0 = pal_time_ns()
        var fbm = rasterize_display_list(dl, threads)
        var tm1 = pal_time_ns()
        keep(fbm)
        raster_mt_samples.append(Float64(tm1 - tm0) / 1000.0)

    keep(hb)

    # Local AI Inference micro-bench: 512 x 1024 F32 and Q8_0 SIMD GEMV
    var m_rows = 512
    var m_cols = 1024
    var w = TensorF32(m_rows, m_cols, False)
    var x = TensorF32(1, m_cols, False)
    var y = TensorF32(1, m_rows, True)
    var wp = w.write_ptr()
    var xp = x.write_ptr()
    for i in range(m_rows * m_cols):
        wp[unsafe_offset=i] = Float32(((i * 19) % 200) - 100) * 0.005
    for i in range(m_cols):
        xp[unsafe_offset=i] = Float32(((i * 7) % 100) - 50) * 0.01
    var q8 = Q8Matrix(m_rows, m_cols)
    q8.quantize_from_f32(w)

    # Warmup AI kernels
    matvec_f32_simd(w, x, y, threads)
    matvec_q8_0_simd(q8, x, y, threads)

    var f32_samples = List[Float64]()
    var q8_samples = List[Float64]()
    var ai_reps = 20
    for _ in range(runs):
        var a0 = pal_time_ns()
        for _ in range(ai_reps):
            matvec_f32_simd(w, x, y, threads)
        var a1 = pal_time_ns()
        f32_samples.append((Float64(a1 - a0) / 1000.0) / Float64(ai_reps))

        var q0 = pal_time_ns()
        for _ in range(ai_reps):
            matvec_q8_0_simd(q8, x, y, threads)
        var q1 = pal_time_ns()
        q8_samples.append((Float64(q1 - q0) / 1000.0) / Float64(ai_reps))

    var med_parse = _median_us(parse_samples)
    var med_style = _median_us(style_samples)
    var med_layout = _median_us(layout_samples)
    var med_sem = _median_us(semantic_samples)
    var med_r1 = _median_us(raster_1t_samples)
    var med_rmt = _median_us(raster_mt_samples)
    var med_f32 = _median_us(f32_samples)
    var med_q8 = _median_us(q8_samples)

    var parse_mbps = (Float64(html_bytes) / (1024.0 * 1024.0)) / (med_parse / 1e6) if med_parse > 0.0 else 0.0
    var mpix = Float64(viewport_w * viewport_h) / 1e6
    var r1_mpix_s = mpix / (med_r1 / 1e6) if med_r1 > 0.0 else 0.0
    var rmt_mpix_s = mpix / (med_rmt / 1e6) if med_rmt > 0.0 else 0.0
    var flops = 2.0 * Float64(m_rows) * Float64(m_cols)
    var f32_gflops = (flops / 1e9) / (med_f32 / 1e6) if med_f32 > 0.0 else 0.0
    var q8_gflops = (flops / 1e9) / (med_q8 / 1e6) if med_q8 > 0.0 else 0.0

    var rss_kb = pal_peak_rss_kb()
    var eff_threads = threads if threads > 0 else pal_cpu_count()

    # Optional CUDA/NVRTC GPU GEMV benchmark (4096x4096 LLM projection layer, 64 MiB) + accuracy vs CPU AVX2.
    var gpu_ok = False
    var gpu_vram_us: Float64 = 0.0
    var gpu_pcie_us: Float64 = 0.0
    var gpu_vram_gflops: Float64 = 0.0
    var gpu_cpu_us: Float64 = 0.0
    var gpu_mae: Float64 = 0.0
    if run_gpu:
        var gr = 4096
        var gc = 4096
        var gw = TensorF32(gr, gc, False)
        var gx = TensorF32(1, gc, False)
        var gy_cpu = TensorF32(1, gr, True)
        var gy_gpu = TensorF32(1, gr, True)
        var gwp = gw.write_ptr()
        var gxp = gx.write_ptr()
        for i in range(gr * gc):
            gwp[unsafe_offset=i] = Float32(((i * 17) % 200) - 100) * 0.002
        for i in range(gc):
            gxp[unsafe_offset=i] = Float32(((i * 11) % 100) - 50) * 0.01
        matvec_f32_simd(gw, gx, gy_cpu, threads)
        var c0 = pal_time_ns()
        for _ in range(5):
            matvec_f32_simd(gw, gx, gy_cpu, threads)
        var c1 = pal_time_ns()
        gpu_cpu_us = (Float64(c1 - c0) / 1000.0) / 5.0
        try:
            var gres = matvec_f32_gpu(gw, gx, gy_gpu, 30)
            gpu_vram_us = gres[0]
            gpu_pcie_us = gres[1]
            var gflops_4k = 2.0 * Float64(gr) * Float64(gc)
            gpu_vram_gflops = (gflops_4k / 1e9) / (gpu_vram_us / 1e6) if gpu_vram_us > 0.0 else 0.0
            var err_sum: Float64 = 0.0
            for i in range(gr):
                var d = Float64(gy_cpu.read_ptr()[unsafe_offset=i]) - Float64(gy_gpu.read_ptr()[unsafe_offset=i])
                err_sum += d if d >= 0.0 else -d
            gpu_mae = err_sum / Float64(gr)
            gpu_ok = True
        except:
            gpu_ok = False

    if as_json:
        print(
            '{"cards":'
            + String(cards)
            + ',"html_bytes":'
            + String(html_bytes)
            + ',"dom_nodes":'
            + String(warm_doc.node_count())
            + ',"layout_boxes":'
            + String(warm_layout.box_count())
            + ',"display_cmds":'
            + String(warm_dl.cmd_count())
            + ',"viewport_w":'
            + String(viewport_w)
            + ',"viewport_h":'
            + String(viewport_h)
            + ',"threads":'
            + String(eff_threads)
            + ',"parse_us":'
            + String(med_parse)
            + ',"parse_mb_s":'
            + String(parse_mbps)
            + ',"style_us":'
            + String(med_style)
            + ',"layout_us":'
            + String(med_layout)
            + ',"semantic_us":'
            + String(med_sem)
            + ',"raster_1t_us":'
            + String(med_r1)
            + ',"raster_1t_mpix_s":'
            + String(r1_mpix_s)
            + ',"raster_mt_us":'
            + String(med_rmt)
            + ',"raster_mt_mpix_s":'
            + String(rmt_mpix_s)
            + ',"ai_f32_gemv_us":'
            + String(med_f32)
            + ',"ai_f32_gflops":'
            + String(f32_gflops)
            + ',"ai_q8_gemv_us":'
            + String(med_q8)
            + ',"ai_q8_gflops":'
            + String(q8_gflops)
            + ',"gpu_bench_ok":'
            + ("true" if gpu_ok else "false")
            + ',"gpu_gemv_2048_vram_us":'
            + String(gpu_vram_us)
            + ',"gpu_gemv_2048_pcie_us":'
            + String(gpu_pcie_us)
            + ',"gpu_gemv_2048_gflops":'
            + String(gpu_vram_gflops)
            + ',"gpu_gemv_2048_cpu_us":'
            + String(gpu_cpu_us)
            + ',"gpu_gemv_2048_mae":'
            + String(gpu_mae)
            + ',"peak_rss_kb":'
            + String(rss_kb)
            + "}"
        )
        return

    print("Agares 0.2.0 Built-in Benchmark (median of " + String(runs) + " warm runs)")
    print(
        "  Document : "
        + String(cards)
        + " cards, "
        + String(html_bytes)
        + " bytes, "
        + String(warm_doc.node_count())
        + " DOM nodes, "
        + String(warm_layout.box_count())
        + " layout boxes, "
        + String(warm_dl.cmd_count())
        + " display cmds"
    )
    print("  Viewport : " + String(viewport_w) + "x" + String(viewport_h) + " | Threads: " + String(eff_threads))
    print("  HTML5 SIMD Parse      : " + String(med_parse) + " us (" + String(parse_mbps) + " MB/s)")
    print("  CSS3 Parse + Cascade  : " + String(med_style) + " us")
    print("  Flex/Block + 64B DL   : " + String(med_layout) + " us")
    print("  SemanticTree Extract  : " + String(med_sem) + " us")
    print("  SIMD Raster (1T)      : " + String(med_r1) + " us (" + String(r1_mpix_s) + " MPix/s)")
    print("  SIMD Raster (MT)      : " + String(med_rmt) + " us (" + String(rmt_mpix_s) + " MPix/s)")
    print("  AI F32 GEMV 512x1024  : " + String(med_f32) + " us (" + String(f32_gflops) + " GFLOP/s)")
    print("  AI Q8_0 GEMV 512x1024 : " + String(med_q8) + " us (" + String(q8_gflops) + " GFLOP/s)")
    if gpu_ok:
        var sp = gpu_cpu_us / gpu_vram_us if gpu_vram_us > 0.0 else 0.0
        print(
            "  GPU CUDA GEMV 4096^2  : "
            + String(gpu_vram_us)
            + " us VRAM ("
            + String(gpu_vram_gflops)
            + " GFLOP/s, "
            + String(sp)
            + "x vs "
            + String(eff_threads)
            + "T CPU "
            + String(gpu_cpu_us)
            + " us, MAE="
            + String(gpu_mae)
            + ")"
        )
    print("  Peak RSS              : " + String(rss_kb) + " KiB")
