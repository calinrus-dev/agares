"""Unified fetch client for file://, http://, and https:// with redirects and caching."""

from std.benchmark import keep
from aga_core import (
    BufferRef,
    MappedFile,
    Url,
    copy_bytes,
    pal_net_exchange,
    parse_url,
    resolve_url,
)
from .cache import NetCache
from .http import HttpResponse, build_http_get_request, parse_http_response

comptime MAX_REDIRECTS: Int = 5


def _infer_file_content_type(path: String) -> String:
    var b = path.as_bytes()
    var n = len(b)
    if n >= 5 and path[byte = n - 5 :] == ".html":
        return "text/html; charset=utf-8"
    if n >= 4 and path[byte = n - 4 :] == ".htm":
        return "text/html; charset=utf-8"
    if n >= 4 and path[byte = n - 4 :] == ".css":
        return "text/css; charset=utf-8"
    if n >= 5 and path[byte = n - 5 :] == ".json":
        return "application/json; charset=utf-8"
    return "text/plain; charset=utf-8"


def load_local_file_response(path: String) raises -> HttpResponse:
    var mapped = MappedFile(path)
    var resp = HttpResponse()
    resp.status_code = 200
    resp.reason = "OK"
    resp.content_type = _infer_file_content_type(path)
    var buf = BufferRef(mapped.size if mapped.size > 0 else 1, 64, True)
    if mapped.size > 0:
        copy_bytes(buf.data_addr(), mapped.data_addr, mapped.size)
    resp.body_len = mapped.size
    keep(mapped)
    resp.body = buf^
    return resp^


def fetch_url(raw_target: String, mut cache: NetCache, timeout_ms: Int = 5000) raises -> HttpResponse:
    """Fetches a local path, `file://`, `http://`, or `https://` URL with bounded redirects."""
    var is_url = (
        raw_target.startswith("http://")
        or raw_target.startswith("https://")
        or raw_target.startswith("file://")
    )
    if not is_url:
        var cached_local = cache.lookup("file://" + raw_target)
        if cached_local[0]:
            return cached_local[1].copy()
        var local_resp = load_local_file_response(raw_target)
        cache.store("file://" + raw_target, local_resp)
        return local_resp^

    var current = parse_url(raw_target)
    var hops = 0
    while True:
        var key = current.format()
        var hit = cache.lookup(key)
        if hit[0]:
            return hit[1].copy()

        if current.scheme == "file":
            var fresp = load_local_file_response(current.path)
            cache.store(key, fresp)
            return fresp^

        if current.scheme != "http" and current.scheme != "https":
            raise Error("Unsupported URL scheme: " + current.scheme)

        var use_tls = current.scheme == "https"
        var req = build_http_get_request(
            current.host, current.effective_port(), current.request_target(), use_tls
        )
        var raw = pal_net_exchange(
            current.host, current.effective_port(), use_tls, req, timeout_ms
        )
        var resp = parse_http_response(raw.read_ptr(), raw.size)
        if (
            resp.status_code == 301
            or resp.status_code == 302
            or resp.status_code == 303
            or resp.status_code == 307
            or resp.status_code == 308
        ):
            var loc = resp.get_header("location")
            if loc.byte_length() > 0 and hops < MAX_REDIRECTS:
                current = resolve_url(current, loc)
                hops += 1
                continue
        if resp.status_code == 200:
            cache.store(key, resp)
        return resp^
