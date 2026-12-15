"""Standalone test suite for `aga_core`."""

from std.testing import assert_equal, assert_false, assert_true
from aga_core import (
    ATOM_BODY,
    ATOM_DIV,
    ATOM_HTML,
    Arena64,
    BufferRef,
    StringInterner,
    bytes_eq_ignore_ascii_case,
    fnv1a_64_string,
    pal_pool_shutdown,
    parse_url,
    percent_decode,
    resolve_url,
    simd_find_any_2,
    simd_find_any_4,
    simd_find_byte,
    simd_skip_ascii_ws,
)


def test_buffer_cow_and_arena() raises:
    var b1 = BufferRef(256, 64, True)
    assert_equal(b1.refcount(), 1)
    assert_true((b1.data_addr() & 63) == 0)
    b1.write_ptr()[unsafe_offset=10] = 99

    var b2 = b1.copy()
    assert_equal(b1.refcount(), 2)
    b2.make_unique()
    assert_equal(b1.refcount(), 1)
    assert_equal(b2.refcount(), 1)
    b2.write_ptr()[unsafe_offset=10] = 42
    assert_equal(Int(b1.read_ptr()[unsafe_offset=10]), 99)

    var shape = List[Int64]()
    shape.append(64)
    var strides = List[Int64]()
    strides.append(1)
    var dl = b1.export_dlpack_f32(shape, strides)
    assert_true(dl.is_valid())
    assert_equal(b1.refcount(), 2)
    dl.release()
    assert_equal(b1.refcount(), 1)

    var arena = Arena64(1024)
    var p0 = arena.alloc(17)
    var p1 = arena.alloc(33)
    assert_true((p0 & 63) == 0 and (p1 & 63) == 0)
    assert_equal(p1 - p0, 64)
    arena.reset()
    assert_equal(arena.used_bytes(), 0)


def test_simd_scanner() raises:
    var text = "     " + "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa<div id='x'>&amp;hello\r\n"
    var bytes = text.as_bytes()
    var ptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(bytes.unsafe_ptr()))
    var n = len(bytes)

    var ws_end = simd_skip_ascii_ws(ptr, 0, n)
    assert_equal(ws_end, 5)
    var lt = simd_find_byte(ptr, ws_end, n, 60)  # '<'
    assert_equal(lt, 41)
    var amp_or_gt = simd_find_any_2(ptr, lt + 1, n, 62, 38)  # '>' or '&'
    assert_equal(Int(ptr[unsafe_offset=amp_or_gt]), 62)
    var crlf = simd_find_any_4(ptr, amp_or_gt, n, 13, 10, 59, 0)
    assert_equal(Int(ptr[unsafe_offset=crlf]), 59)  # ';' in &amp;
    assert_true(bytes_eq_ignore_ascii_case(ptr, lt + 1, 3, "DIV"))


def test_interner_and_url() raises:
    var interner = StringInterner(True)
    assert_equal(interner.intern_lower("HTML"), ATOM_HTML)
    assert_equal(interner.intern_lower("Body"), ATOM_BODY)
    assert_equal(interner.intern_lower("DIV"), ATOM_DIV)
    var custom1 = interner.intern("x-agares-card")
    var custom2 = interner.intern("x-agares-card")
    assert_equal(custom1, custom2)
    assert_equal(interner.resolve(custom1), "x-agares-card")
    assert_true(fnv1a_64_string("agares") != fnv1a_64_string("phoenix"))

    var u = parse_url("HTTPS://Example.COM:443/a/b/../c/index.html?q=1#top")
    assert_equal(u.scheme, "https")
    assert_equal(u.host, "example.com")
    assert_equal(u.effective_port(), 443)
    assert_equal(u.path, "/a/c/index.html")
    assert_equal(u.query, "q=1")
    assert_equal(u.fragment, "top")
    assert_equal(u.origin().serialize(), "https://example.com")

    var rel = resolve_url(u, "../style.css")
    assert_equal(rel.format(), "https://example.com/a/style.css")
    assert_true(u.origin().same_origin(rel.origin()))
    assert_equal(percent_decode("hello%20world%21"), "hello world!")

    var f = parse_url("file:///tmp/test%20page.html")
    assert_equal(f.scheme, "file")
    assert_equal(f.path, "/tmp/test page.html")
    assert_true(f.origin().opaque)


def main() raises:
    test_buffer_cow_and_arena()
    test_simd_scanner()
    test_interner_and_url()
    pal_pool_shutdown()
    print("PASS aga_core suite")
