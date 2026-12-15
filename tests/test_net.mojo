"""Standalone test suite for `aga_net`."""

from std.benchmark import keep
from std.testing import assert_equal, assert_false, assert_true
from aga_core import pal_file_write_all, pal_pool_shutdown
from aga_net import NetCache, build_http_get_request, fetch_url, parse_http_response


def test_http_parser_and_chunked() raises:
    var raw = (
        "HTTP/1.1 200 OK\r\n"
        "Content-Type: text/html; charset=utf-8\r\n"
        "Content-Length: 18\r\n"
        "X-Engine: Agares\r\n\r\n"
        "<h1>Hello Web</h1>"
    )
    var b = raw.as_bytes()
    var ptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(b.unsafe_ptr()))
    var resp = parse_http_response(ptr, len(b))
    keep(b)
    assert_equal(resp.status_code, 200)
    assert_equal(resp.get_header("x-engine"), "Agares")
    assert_equal(resp.body_as_string(), "<h1>Hello Web</h1>")

    var chunked = (
        "HTTP/1.1 200 OK\r\n"
        "Transfer-Encoding: chunked\r\n"
        "Content-Type: text/plain\r\n\r\n"
        "6\r\nAgares\r\n"
        "8\r\n Browser\r\n"
        "0\r\n\r\n"
    )
    var cb = chunked.as_bytes()
    var cptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(cb.unsafe_ptr()))
    var cresp = parse_http_response(cptr, len(cb))
    keep(cb)
    assert_equal(cresp.body_as_string(), "Agares Browser")

    # Conflicting Content-Length smuggling attempt must fail.
    var smuggle = (
        "HTTP/1.1 200 OK\r\n"
        "Content-Length: 5\r\n"
        "Content-Length: 10\r\n\r\n"
        "hello"
    )
    var sb = smuggle.as_bytes()
    var sptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(sb.unsafe_ptr()))
    var failed = False
    try:
        _ = parse_http_response(sptr, len(sb))
    except:
        failed = True
    keep(sb)
    assert_true(failed)


def test_cache_and_file_fetch() raises:
    var path = "/tmp/agares_net_test.html"
    var html = "<html><body>Cached Page</body></html>"
    var hb = html.as_bytes()
    pal_file_write_all(path, Int(hb.unsafe_ptr()), len(hb))
    keep(hb)

    var cache = NetCache(4)
    var r1 = fetch_url("file://" + path, cache)
    assert_equal(r1.status_code, 200)
    assert_false(r1.from_cache)
    assert_equal(r1.body_as_string(), html)
    assert_equal(cache.misses, 1)

    var r2 = fetch_url("file://" + path, cache)
    assert_true(r2.from_cache)
    assert_equal(r2.body_as_string(), html)
    assert_equal(cache.hits, 1)

    var req = build_http_get_request("example.com", 443, "/index.html", True)
    assert_true(req.startswith("GET /index.html HTTP/1.1\r\nHost: example.com\r\n"))


def main() raises:
    test_http_parser_and_chunked()
    test_cache_and_file_fetch()
    pal_pool_shutdown()
    print("PASS aga_net suite")
