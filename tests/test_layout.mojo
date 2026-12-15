"""Standalone test suite for `aga_layout`."""

from std.sys import size_of
from std.testing import assert_equal, assert_true
from aga_core import pal_pool_shutdown
from aga_css import compute_styles, pack_rgba, parse_stylesheet
from aga_dom import parse_html
from aga_layout import (
    DisplayCmd,
    build_display_list,
    compute_layout,
    rasterize_display_list,
)


def test_flex_layout_display_list_and_simd_raster() raises:
    comptime assert size_of[DisplayCmd]() == 64, "DisplayCmd ABI size must be 64B"

    var html = (
        "<html><head><style>"
        "body { background-color: #0b1120; padding: 20px; }"
        ".row { display: flex; gap: 20px; }"
        ".card { flex-grow: 1; background-color: #10b981; padding: 16px; border-radius: 8px; height: 100px; }"
        "</style></head>"
        "<body><div class='row'>"
        "<div id='c1' class='card'><h1>Agares</h1></div>"
        "<div id='c2' class='card'><p>Mojo SIMD</p></div>"
        "</div></body></html>"
    )
    var doc = parse_html(html)
    var sheet = parse_stylesheet(doc.extract_style_blocks())
    var styles = compute_styles(doc, sheet)
    var layout = compute_layout(doc, styles, 640, 360)
    assert_true(layout.box_count() >= 4)

    # Locate the two flex cards and verify side-by-side placement with 20px gap.
    var c1_node = doc.query_by_id("c1")
    var c2_node = doc.query_by_id("c2")
    var c1_x: Float32 = -1.0
    var c2_x: Float32 = -1.0
    var c1_w: Float32 = 0.0
    for i in range(layout.box_count()):
        if layout.boxes[i].node_idx == c1_node:
            c1_x = layout.boxes[i].x
            c1_w = layout.boxes[i].w
        elif layout.boxes[i].node_idx == c2_node:
            c2_x = layout.boxes[i].x
    assert_true(c1_x >= 19.5 and c1_x <= 20.5)
    assert_true(c1_w > 280.0 and c1_w < 300.0)
    assert_true(c2_x > c1_x + c1_w + 19.0)

    var dl = build_display_list(doc, styles, layout)
    assert_true(dl.cmd_count() >= 4)

    # Single-thread and multi-thread rasterization must match bit-for-bit.
    var fb1 = rasterize_display_list(dl, 1)
    var fb4 = rasterize_display_list(dl, 4)
    assert_equal(fb1.pixel_rgba(5, 5), pack_rgba(0x0B, 0x11, 0x20, 255))
    assert_equal(fb1.pixel_rgba(60, 60), pack_rgba(0x10, 0xB9, 0x81, 255))
    assert_equal(fb1.pixel_rgba(60, 60), fb4.pixel_rgba(60, 60))

    # Zero-copy DLPack v1.0 framebuffer export increments & releases refcount cleanly.
    var dlp = fb1.export_dlpack()
    assert_true(dlp.is_valid())
    assert_equal(fb1.pixels.refcount(), 2)
    dlp.release()
    assert_equal(fb1.pixels.refcount(), 1)


def main() raises:
    test_flex_layout_display_list_and_simd_raster()
    pal_pool_shutdown()
    print("PASS aga_layout suite")
