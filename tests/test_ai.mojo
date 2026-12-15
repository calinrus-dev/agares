"""Standalone test suite for `aga_ai` (SIMD F32/Q8_0 accuracy vs Float64, Attention, DLPack, Semantic Ranking)."""

from std.math import exp, sqrt
from std.testing import assert_equal, assert_true
from aga_ai import (
    MaxClient,
    Q8Matrix,
    TensorF32,
    analyze_page_signals,
    dot_f32_simd,
    matvec_f32_simd,
    matvec_q8_0_simd,
    rank_semantic_nodes,
    rmsnorm_simd,
    scaled_dot_product_attention,
    silu_simd,
    softmax_simd,
)
from aga_core import pal_pool_shutdown
from aga_dom import extract_semantic_tree, parse_html


def test_simd_gemv_q8_and_dlpack() raises:
    var rows = 64
    var cols = 128
    var w = TensorF32(rows, cols, False)
    var x = TensorF32(1, cols, False)
    var y_f32 = TensorF32(1, rows, True)
    var y_q8 = TensorF32(1, rows, True)

    var wp = w.write_ptr()
    var xp = x.write_ptr()
    for r in range(rows):
        for c in range(cols):
            wp[unsafe_offset = r * cols + c] = Float32(((r * 17 + c * 31) % 200) - 100) * 0.01
    for c in range(cols):
        xp[unsafe_offset=c] = Float32(((c * 13) % 100) - 50) * 0.02

    matvec_f32_simd(w, x, y_f32, 2)

    var q8 = Q8Matrix(rows, cols)
    q8.quantize_from_f32(w)
    matvec_q8_0_simd(q8, x, y_q8, 2)

    # Compare F32 SIMD and Q8_0 SIMD against exact Float64 scalar reference.
    var max_f32_err: Float64 = 0.0
    var max_q8_err: Float64 = 0.0
    var yf = y_f32.read_ptr()
    var yq = y_q8.read_ptr()
    for r in range(rows):
        var ref64: Float64 = 0.0
        for c in range(cols):
            ref64 += Float64(wp[unsafe_offset = r * cols + c]) * Float64(xp[unsafe_offset=c])
        var ef = Float64(yf[unsafe_offset=r]) - ref64
        if ef < 0.0:
            ef = -ef
        if ef > max_f32_err:
            max_f32_err = ef
        var eq = Float64(yq[unsafe_offset=r]) - ref64
        if eq < 0.0:
            eq = -eq
        if eq > max_q8_err:
            max_q8_err = eq

    assert_true(max_f32_err < 1e-4)
    assert_true(max_q8_err < 0.06)

    # Verify zero-copy DLPack v1.0 export on TensorF32.
    var dl = w.export_dlpack()
    assert_true(dl.is_valid())
    assert_equal(w.storage.refcount(), 2)
    dl.release()
    assert_equal(w.storage.refcount(), 1)


def test_transformer_primitives() raises:
    var dim = 16
    var x = TensorF32(1, dim, False)
    var g = TensorF32(1, dim, False)
    var out = TensorF32(1, dim, True)
    for i in range(dim):
        x.write_ptr()[unsafe_offset=i] = Float32(i + 1) * 0.1
        g.write_ptr()[unsafe_offset=i] = 1.0

    rmsnorm_simd(x.read_ptr(), g.read_ptr(), out.write_ptr(), dim)
    var rms_sq: Float32 = 0.0
    for i in range(dim):
        var v = out.read_ptr()[unsafe_offset=i]
        rms_sq += v * v
    var mean_sq = rms_sq / Float32(dim)
    assert_true(mean_sq > 0.99 and mean_sq < 1.01)

    silu_simd(x.read_ptr(), out.write_ptr(), dim)
    assert_true(out.read_ptr()[unsafe_offset=0] > 0.05)

    softmax_simd(x.read_ptr(), out.write_ptr(), dim)
    var prob_sum: Float32 = 0.0
    for i in range(dim):
        prob_sum += out.read_ptr()[unsafe_offset=i]
    assert_true(prob_sum > 0.999 and prob_sum < 1.001)

    # Scaled dot-product attention [4 x 16]
    var q = TensorF32(4, 16, True)
    var k = TensorF32(4, 16, True)
    var v = TensorF32(4, 16, True)
    var ao = TensorF32(4, 16, True)
    for r in range(4):
        q.write_ptr()[unsafe_offset = r * 16 + r] = 4.0
        k.write_ptr()[unsafe_offset = r * 16 + r] = 4.0
        v.write_ptr()[unsafe_offset = r * 16 + r] = Float32(r + 1)
    scaled_dot_product_attention(q, k, v, ao, True)
    # Row 0 with causal mask attends 100% to token 0 -> value == 1.0 at col 0
    assert_true(ao.read_ptr()[unsafe_offset=0] > 0.99 and ao.read_ptr()[unsafe_offset=0] < 1.01)


def test_local_semantic_ranking_and_max_fallback() raises:
    var html = (
        "<html><head><title>Agares Docs</title></head><body>"
        "<h1>Agares Browser Engine</h1>"
        "<p>Mojo SIMD rasterizer and 64-byte display lists render pages natively.</p>"
        "<p>Cooking pasta requires boiling salted water for ten minutes.</p>"
        "<script src='https://cdn.example.com/analytics-tracker.js'></script>"
        "</body></html>"
    )
    var doc = parse_html(html)
    var sem = extract_semantic_tree(doc, 512)
    var ranked = rank_semantic_nodes(sem, "SIMD rasterizer display lists", 2)
    assert_true(len(ranked) >= 1)
    assert_true(ranked[0].text.startswith("Mojo SIMD rasterizer"))

    var sig = analyze_page_signals(doc)
    assert_equal(sig.script_count, 1)
    assert_equal(sig.tracker_hits, 1)
    assert_true(sig.risk_score > 0.2)

    # Tier-0 fallback works cleanly when MAX is offline (port 1).
    var client = MaxClient("http://127.0.0.1:1")
    var res = client.query_semantic_tree(sem, "SIMD rasterizer", 2, False)
    assert_equal(res.backend_used, "tier0-mojo-simd")
    assert_true(res.answer.byte_length() > 10)


def main() raises:
    test_simd_gemv_q8_and_dlpack()
    test_transformer_primitives()
    test_local_semantic_ranking_and_max_fallback()
    pal_pool_shutdown()
    print("PASS aga_ai suite")
