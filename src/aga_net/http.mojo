"""SIMD-accelerated HTTP/1.1 parser with hardened bounds and chunked decoding."""

from std.benchmark import keep
from aga_core import (
    AGA_ENC_BROTLI,
    AGA_ENC_CAP_BROTLI,
    AGA_ENC_CAP_GZIP,
    AGA_ENC_CAP_ZSTD,
    AGA_ENC_DEFLATE,
    AGA_ENC_GZIP,
    AGA_ENC_IDENTITY,
    AGA_ENC_ZSTD,
    BufferRef,
    ascii_tolower_byte,
    bytes_eq_ignore_ascii_case,
    copy_bytes,
    is_ascii_ws,
    pal_net_codec_caps,
    pal_net_decompress,
    simd_find_byte,
    slice_to_lower_string,
    slice_to_string,
)

comptime MAX_HTTP_HEADERS: Int = 256
comptime MAX_HTTP_HEADER_BYTES: Int = 65536
comptime MAX_HTTP_BODY_BYTES: Int = 32 * 1024 * 1024


struct HttpHeader(Copyable, Movable):
    var name: String
    var value: String

    def __init__(out self, name: String, value: String):
        self.name = name
        self.value = value


struct HttpResponse(Copyable, Movable):
    var status_code: Int
    var reason: String
    var content_type: String
    var headers: List[HttpHeader]
    var body: BufferRef
    var body_len: Int
    var from_cache: Bool

    def __init__(out self):
        self.status_code = 0
        self.reason = ""
        self.content_type = "application/octet-stream"
        self.headers = List[HttpHeader]()
        self.body = BufferRef()
        self.body_len = 0
        self.from_cache = False

    def __init__(out self, *, copy: Self):
        self.status_code = copy.status_code
        self.reason = copy.reason
        self.content_type = copy.content_type
        self.headers = copy.headers.copy()
        self.body = copy.body.copy()
        self.body_len = copy.body_len
        self.from_cache = copy.from_cache

    def __init__(out self, *, deinit move: Self):
        self.status_code = move.status_code
        self.reason = move.reason^
        self.content_type = move.content_type^
        self.headers = move.headers^
        self.body = move.body^
        self.body_len = move.body_len
        self.from_cache = move.from_cache

    def get_header(self, lower_name: String) -> String:
        for i in range(len(self.headers)):
            if self.headers[i].name == lower_name:
                return self.headers[i].value
        return ""

    def body_as_string(self) -> String:
        if not self.body.is_valid() or self.body_len <= 0:
            return ""
        return slice_to_string(self.body.read_ptr(), 0, self.body_len)


def _find_line_end(ptr: Pointer[UInt8, ImmutAnyOrigin], pos: Int, end: Int) -> Int:
    return simd_find_byte(ptr, pos, end, 10)  # '\n'


def _parse_uint_checked(ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int, max_val: Int) raises -> Int:
    var s = start
    while s < end and is_ascii_ws(ptr[unsafe_offset=s]):
        s += 1
    var e = end
    while e > s and is_ascii_ws(ptr[unsafe_offset = e - 1]):
        e -= 1
    if s >= e:
        raise Error("Empty integer in HTTP header")
    var acc = 0
    for i in range(s, e):
        var c = ptr[unsafe_offset=i]
        if c < 48 or c > 57:
            raise Error("Invalid digit in HTTP integer")
        var digit = Int(c - 48)
        if acc > (max_val - digit) // 10:
            raise Error("HTTP integer overflow")
        acc = acc * 10 + digit
    return acc


def _hex_digit(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b - 48)
    if b >= 65 and b <= 70:
        return Int(b - 65) + 10
    if b >= 97 and b <= 102:
        return Int(b - 97) + 10
    return -1


def decode_chunked_body(ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int) raises -> Tuple[BufferRef, Int]:
    """Decodes HTTP/1.1 Transfer-Encoding: chunked with strict bounds and overflow guards."""
    var out = List[UInt8]()
    var pos = start
    while pos < end:
        var lf = _find_line_end(ptr, pos, end)
        if lf >= end:
            raise Error("Truncated HTTP chunk header")
        var line_end = lf - 1 if (lf > pos and ptr[unsafe_offset = lf - 1] == 13) else lf
        var chunk_sz = 0
        var saw_digit = False
        var i = pos
        while i < line_end:
            var b = ptr[unsafe_offset=i]
            if b == 59 or b == 32 or b == 9:  # ';' chunk extension or OWS
                break
            var d = _hex_digit(b)
            if d < 0:
                raise Error("Invalid hex digit in HTTP chunk size")
            saw_digit = True
            if chunk_sz > (MAX_HTTP_BODY_BYTES - d) // 16:
                raise Error("HTTP chunk size exceeds limit")
            chunk_sz = chunk_sz * 16 + d
            i += 1
        if not saw_digit:
            raise Error("Missing HTTP chunk size")
        pos = lf + 1
        if chunk_sz == 0:
            break
        if pos + chunk_sz > end:
            raise Error("Truncated HTTP chunk payload")
        if len(out) + chunk_sz > MAX_HTTP_BODY_BYTES:
            raise Error("Decoded chunked body exceeds size limit")
        for k in range(chunk_sz):
            out.append(ptr[unsafe_offset = pos + k])
        pos += chunk_sz
        if pos + 1 < end and ptr[unsafe_offset=pos] == 13 and ptr[unsafe_offset = pos + 1] == 10:
            pos += 2
        elif pos < end and ptr[unsafe_offset=pos] == 10:
            pos += 1
        else:
            raise Error("Missing CRLF after HTTP chunk")

    var n = len(out)
    var buf = BufferRef(n if n > 0 else 1, 64, True)
    if n > 0:
        copy_bytes(buf.data_addr(), Int(out.unsafe_ptr()), n)
        keep(out)
    return Tuple[BufferRef, Int](buf^, n)


def parse_http_response(ptr: Pointer[UInt8, ImmutAnyOrigin], length: Int) raises -> HttpResponse:
    """Parses raw HTTP/1.x wire bytes into an HttpResponse with CoW body BufferRef."""
    if length <= 0:
        raise Error("Empty HTTP response")
    var resp = HttpResponse()
    var line_lf = _find_line_end(ptr, 0, length)
    if line_lf >= length or line_lf < 12:
        raise Error("Malformed HTTP status line")
    var line_end = line_lf - 1 if ptr[unsafe_offset = line_lf - 1] == 13 else line_lf

    if not bytes_eq_ignore_ascii_case(ptr, 0, 5, "HTTP/"):
        raise Error("Response does not start with HTTP/")

    var sp1 = simd_find_byte(ptr, 0, line_end, 32)
    if sp1 >= line_end or sp1 + 4 > line_end:
        raise Error("Missing HTTP status code")
    var code_start = sp1 + 1
    var code_end = simd_find_byte(ptr, code_start, line_end, 32)
    if code_end - code_start != 3:
        raise Error("HTTP status code must be 3 digits")
    resp.status_code = _parse_uint_checked(ptr, code_start, code_end, 999)
    if code_end + 1 < line_end:
        resp.reason = slice_to_string(ptr, code_end + 1, line_end - (code_end + 1))

    var pos = line_lf + 1
    var header_count = 0
    var has_content_len = False
    var content_len = 0
    var is_chunked = False
    var content_enc = AGA_ENC_IDENTITY

    while pos < length:
        if pos > MAX_HTTP_HEADER_BYTES:
            raise Error("HTTP header block exceeds maximum size")
        var lf = _find_line_end(ptr, pos, length)
        if lf >= length:
            raise Error("Unterminated HTTP header block")
        var lend = lf - 1 if (lf > pos and ptr[unsafe_offset = lf - 1] == 13) else lf
        if lend == pos:
            pos = lf + 1
            break
        header_count += 1
        if header_count > MAX_HTTP_HEADERS:
            raise Error("Too many HTTP headers")
        var colon = simd_find_byte(ptr, pos, lend, 58)  # ':'
        if colon <= pos or colon >= lend:
            raise Error("Malformed HTTP header missing ':'")
        var name = slice_to_lower_string(ptr, pos, colon - pos)
        var vs = colon + 1
        while vs < lend and (ptr[unsafe_offset=vs] == 32 or ptr[unsafe_offset=vs] == 9):
            vs += 1
        var ve = lend
        while ve > vs and (ptr[unsafe_offset = ve - 1] == 32 or ptr[unsafe_offset = ve - 1] == 9):
            ve -= 1
        var val = slice_to_string(ptr, vs, ve - vs)

        if name == "content-length":
            var parsed_cl = _parse_uint_checked(ptr, vs, ve, MAX_HTTP_BODY_BYTES)
            if has_content_len and parsed_cl != content_len:
                raise Error("Conflicting duplicate Content-Length headers")
            has_content_len = True
            content_len = parsed_cl
        elif name == "transfer-encoding":
            var lower_val = slice_to_lower_string(ptr, vs, ve - vs)
            if lower_val == "chunked":
                is_chunked = True
        elif name == "content-type":
            resp.content_type = val
        elif name == "content-encoding":
            var enc_low = slice_to_lower_string(ptr, vs, ve - vs)
            if enc_low == "gzip" or enc_low == "x-gzip":
                content_enc = AGA_ENC_GZIP
            elif enc_low == "deflate":
                content_enc = AGA_ENC_DEFLATE
            elif enc_low == "br":
                content_enc = AGA_ENC_BROTLI
            elif enc_low == "zstd":
                content_enc = AGA_ENC_ZSTD

        resp.headers.append(HttpHeader(name, val))
        pos = lf + 1

    if is_chunked:
        var decoded = decode_chunked_body(ptr, pos, length)
        resp.body = decoded[0].copy()
        resp.body_len = decoded[1]
    else:
        var avail = length - pos
        var body_n = content_len if (has_content_len and content_len < avail) else avail
        if body_n > MAX_HTTP_BODY_BYTES:
            raise Error("HTTP body exceeds size limit")
        var buf = BufferRef(body_n if body_n > 0 else 1, 64, True)
        if body_n > 0:
            copy_bytes(buf.data_addr(), Int(ptr) + pos, body_n)
        resp.body = buf^
        resp.body_len = body_n

    if content_enc != AGA_ENC_IDENTITY and resp.body_len > 0:
        var dec = pal_net_decompress(content_enc, resp.body.data_addr(), resp.body_len, MAX_HTTP_BODY_BYTES)
        var out_buf = BufferRef(dec.size if dec.size > 0 else 1, 64, True)
        if dec.size > 0:
            copy_bytes(out_buf.data_addr(), dec.addr, dec.size)
        var out_n = dec.size
        keep(dec)
        resp.body = out_buf^
        resp.body_len = out_n
    return resp^


def build_http_get_request(host: String, port: Int, target: String, use_tls: Bool) -> String:
    var host_hdr = host
    var def_port = 443 if use_tls else 80
    if port != def_port and port > 0:
        host_hdr += ":" + String(port)
    var caps = pal_net_codec_caps()
    var enc_hdr = String()
    if (caps & AGA_ENC_CAP_GZIP) != 0:
        enc_hdr += "gzip"
    if (caps & AGA_ENC_CAP_BROTLI) != 0:
        if enc_hdr.byte_length() > 0:
            enc_hdr += ", "
        enc_hdr += "br"
    if (caps & AGA_ENC_CAP_ZSTD) != 0:
        if enc_hdr.byte_length() > 0:
            enc_hdr += ", "
        enc_hdr += "zstd"
    if enc_hdr.byte_length() == 0:
        enc_hdr = "identity"
    return (
        "GET "
        + target
        + " HTTP/1.1\r\n"
        + "Host: "
        + host_hdr
        + "\r\n"
        + "User-Agent: Agares/0.2 (Mojo 1.2)\r\n"
        + "Accept: text/html,text/css,application/json,*/*;q=0.8\r\n"
        + "Accept-Encoding: "
        + enc_hdr
        + "\r\n"
        + "Connection: close\r\n\r\n"
    )
