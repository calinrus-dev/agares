"""Standalone test suite for `aga_dom`."""

from std.testing import assert_equal, assert_false, assert_true
from aga_core import pal_pool_shutdown
from aga_dom import (
    MAX_DOM_DEPTH,
    ROLE_HEADING,
    ROLE_LINK,
    extract_semantic_tree,
    parse_html,
)


def test_simd_html_parser_and_soa_dom() raises:
    var html = (
        "<!DOCTYPE html><html><head><title>Agares &amp; Mojo</title>"
        "<style>body { color: #fff; }</style></head>"
        "<body><!-- comment --><main id='app' class='hero dark'>"
        "<h1>Fast &lt;Native&gt; Web</h1>"
        "<p>Zero legacy bloat &#33;</p>"
        "<a href='https://example.com'>Docs</a>"
        "<script>var x = '<div>ignored</div>';</script>"
        "<img src='logo.png' alt='Agares Seal' />"
        "</main></body></html>"
    )
    var doc = parse_html(html)
    assert_false(doc.truncated)
    assert_equal(doc.extract_title(), "Agares & Mojo")
    assert_equal(doc.count_links(), 1)
    assert_true(doc.extract_style_blocks().startswith("body { color: #fff; }"))

    var app_idx = doc.query_by_id("app")
    assert_true(app_idx > 0)
    assert_true(doc.has_class(Int(app_idx), "hero"))
    assert_true(doc.has_class(Int(app_idx), "dark"))
    assert_false(doc.has_class(Int(app_idx), "missing"))

    var h1s = doc.query_by_tag("h1")
    assert_equal(len(h1s), 1)
    assert_equal(doc.collect_text_subtree(Int(h1s[0])), "Fast <Native> Web")

    var sem = extract_semantic_tree(doc, 512)
    assert_equal(sem.title, "Agares & Mojo")
    assert_true(len(sem.nodes) >= 4)
    var saw_heading = False
    var saw_link = False
    for i in range(len(sem.nodes)):
        if sem.nodes[i].role == ROLE_HEADING and sem.nodes[i].text == "Fast <Native> Web":
            saw_heading = True
        if sem.nodes[i].role == ROLE_LINK and sem.nodes[i].href == "https://example.com":
            saw_link = True
    assert_true(saw_heading)
    assert_true(saw_link)


def test_adversarial_depth_guard() raises:
    var deep = String()
    for _ in range(MAX_DOM_DEPTH + 64):
        deep += "<div>"
    deep += "leaf"
    var doc = parse_html(deep)
    assert_true(doc.truncated)
    assert_true(doc.max_depth_seen <= MAX_DOM_DEPTH)


def main() raises:
    test_simd_html_parser_and_soa_dom()
    test_adversarial_depth_guard()
    pal_pool_shutdown()
    print("PASS aga_dom suite")
