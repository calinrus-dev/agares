"""Standalone test suite for `aga_css`."""

from std.testing import assert_equal, assert_true
from aga_core import pal_pool_shutdown
from aga_css import (
    DISPLAY_FLEX,
    FLEX_DIR_ROW,
    compute_styles,
    pack_rgba,
    parse_css_color,
    parse_stylesheet,
)
from aga_dom import parse_html


def test_css_specificity_cascade_and_inheritance() raises:
    var html = (
        "<html><head><style>"
        "/* theme */"
        "body { color: #e2e8f0; background-color: #0b1120; }"
        "div { background-color: #111111; padding: 12px 24px; }"
        ".card { background-color: #1e293b; border-radius: 8px; display: flex; gap: 16px; }"
        "#hero { background-color: #10b981; }"
        "main > p { font-size: 20px; }"
        "</style></head>"
        "<body><main><div id='hero' class='card' style='margin: 10px;'>"
        "<p>Hello Cascade</p>"
        "</div><p>Direct Child</p></main></body></html>"
    )
    var doc = parse_html(html)
    var sheet = parse_stylesheet(doc.extract_style_blocks())
    assert_equal(sheet.rule_count(), 5)

    var styles = compute_styles(doc, sheet)
    var hero = Int(doc.query_by_id("hero"))
    assert_true(hero > 0)
    var hst = styles.styles[hero].copy()
    # #hero overrides .card and div on background-color
    assert_equal(hst.bg_rgba, pack_rgba(0x10, 0xB9, 0x81, 255))
    assert_equal(hst.display, DISPLAY_FLEX)
    assert_equal(hst.flex_direction, FLEX_DIR_ROW)
    assert_equal(Int(hst.gap), 16)
    assert_equal(Int(hst.margin_top), 10)
    assert_equal(Int(hst.padding_left), 24)

    # Verify child combinator `main > p` matched second <p> but not nested <p> inside #hero
    var ps = doc.query_by_tag("p")
    assert_equal(len(ps), 2)
    assert_equal(Int(styles.styles[Int(ps[0])].font_size), 16)
    assert_equal(Int(styles.styles[Int(ps[1])].font_size), 20)

    var c = parse_css_color("rgba(16, 185, 129, 0.5)")
    assert_true(c[0])
    assert_equal(c[1], pack_rgba(16, 185, 129, 127))


def main() raises:
    test_css_specificity_cascade_and_inheritance()
    pal_pool_shutdown()
    print("PASS aga_css suite")
