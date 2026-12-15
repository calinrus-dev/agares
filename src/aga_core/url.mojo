"""WHATWG-aligned URL parser, relative resolver, percent-decoder, and Origin model."""

from .simd_scan import ascii_tolower_byte, is_ascii_ws

comptime MAX_URL_LEN: Int = 65536


def _hex_val(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b - 48)
    if b >= 65 and b <= 70:
        return Int(b - 65) + 10
    if b >= 97 and b <= 102:
        return Int(b - 97) + 10
    return -1


def percent_decode(raw: String) -> String:
    var b = raw.as_bytes()
    var n = len(b)
    var out = String()
    var i = 0
    while i < n:
        if b[i] == 37 and i + 2 < n:  # '%'
            var hi = _hex_val(b[i + 1])
            var lo = _hex_val(b[i + 2])
            if hi >= 0 and lo >= 0:
                out += chr((hi << 4) | lo)
                i += 3
                continue
        out += chr(Int(b[i]))
        i += 1
    return out


def default_port_for_scheme(scheme: String) -> Int:
    if scheme == "http" or scheme == "ws":
        return 80
    if scheme == "https" or scheme == "wss":
        return 443
    return 0


struct Origin(Copyable, Movable):
    """Explicit web security origin tuple `(scheme, host, port)`."""

    var scheme: String
    var host: String
    var port: Int
    var opaque: Bool

    def __init__(out self, scheme: String = "", host: String = "", port: Int = 0, opaque: Bool = True):
        self.scheme = scheme
        self.host = host
        self.port = port
        self.opaque = opaque

    def same_origin(self, other: Origin) -> Bool:
        if self.opaque or other.opaque:
            return False
        return self.scheme == other.scheme and self.host == other.host and self.port == other.port

    def serialize(self) -> String:
        if self.opaque:
            return "null"
        var def_port = default_port_for_scheme(self.scheme)
        if self.port == 0 or self.port == def_port:
            return self.scheme + "://" + self.host
        return self.scheme + "://" + self.host + ":" + String(self.port)


struct Url(Copyable, Movable):
    """Parsed and normalized URL."""

    var scheme: String
    var host: String
    var port: Int
    var path: String
    var query: String
    var fragment: String

    def __init__(out self):
        self.scheme = ""
        self.host = ""
        self.port = 0
        self.path = "/"
        self.query = ""
        self.fragment = ""

    def effective_port(self) -> Int:
        if self.port > 0:
            return self.port
        return default_port_for_scheme(self.scheme)

    def origin(self) -> Origin:
        if self.scheme == "http" or self.scheme == "https" or self.scheme == "ws" or self.scheme == "wss":
            if self.host.byte_length() > 0:
                return Origin(self.scheme, self.host, self.effective_port(), False)
        return Origin("", "", 0, True)

    def request_target(self) -> String:
        var p = self.path if self.path.byte_length() > 0 else String("/")
        if self.query.byte_length() > 0:
            return p + "?" + self.query
        return p

    def format(self) -> String:
        if self.scheme == "file":
            return "file://" + self.path
        var out = self.scheme + "://" + self.host
        var def_p = default_port_for_scheme(self.scheme)
        if self.port > 0 and self.port != def_p:
            out += ":" + String(self.port)
        out += self.path if self.path.byte_length() > 0 else String("/")
        if self.query.byte_length() > 0:
            out += "?" + self.query
        if self.fragment.byte_length() > 0:
            out += "#" + self.fragment
        return out


def _trim_ascii(raw: String) -> String:
    var b = raw.as_bytes()
    var s = 0
    var e = len(b)
    while s < e and is_ascii_ws(b[s]):
        s += 1
    while e > s and is_ascii_ws(b[e - 1]):
        e -= 1
    var out = String()
    for i in range(s, e):
        var c = b[i]
        if c != 10 and c != 13 and c != 9:
            out += chr(Int(c))
    return out


def _normalize_dot_segments(path: String) -> String:
    var b = path.as_bytes()
    var n = len(b)
    if n == 0:
        return "/"
    var segs = List[String]()
    var cur = String()
    for i in range(n):
        if b[i] == 47:  # '/'
            if cur == "..":
                if len(segs) > 0:
                    _ = segs.pop()
            elif cur != "." and cur.byte_length() > 0:
                segs.append(cur)
            cur = ""
        else:
            cur += chr(Int(b[i]))
    if cur == "..":
        if len(segs) > 0:
            _ = segs.pop()
    elif cur != "." and cur.byte_length() > 0:
        segs.append(cur)

    var trailing_slash = n > 1 and b[n - 1] == 47
    var out = String("/")
    for i in range(len(segs)):
        if i > 0:
            out += "/"
        out += segs[i]
    if trailing_slash and len(segs) > 0:
        out += "/"
    return out


def parse_url(raw_input: String) raises -> Url:
    """Parses `http://`, `https://`, `ws://`, `wss://`, or `file://` URLs safely."""
    var trimmed = _trim_ascii(raw_input)
    if trimmed.byte_length() == 0 or trimmed.byte_length() > MAX_URL_LEN:
        raise Error("URL is empty or exceeds maximum length")

    var b = trimmed.as_bytes()
    var n = len(b)
    var scheme_end = -1
    for i in range(n):
        if b[i] == 58:  # ':'
            scheme_end = i
            break
    if scheme_end <= 0:
        raise Error("URL missing scheme: " + trimmed)

    var url = Url()
    for i in range(scheme_end):
        var c = ascii_tolower_byte(b[i])
        var is_alpha = c >= 97 and c <= 122
        var is_ok = is_alpha or (i > 0 and ((c >= 48 and c <= 57) or c == 43 or c == 45 or c == 46))
        if not is_ok:
            raise Error("Invalid scheme character in URL")
        url.scheme += chr(Int(c))

    var pos = scheme_end + 1
    if pos + 1 >= n or b[pos] != 47 or b[pos + 1] != 47:
        raise Error("URL missing '//' authority delimiter")
    pos += 2

    if url.scheme == "file":
        var fpath = String()
        while pos < n and b[pos] != 63 and b[pos] != 35:
            fpath += chr(Int(b[pos]))
            pos += 1
        if fpath.byte_length() == 0:
            raise Error("Empty file:// path")
        url.path = percent_decode(fpath)
        return url^

    # Parse authority (host[:port]) up to '/', '?', or '#'.
    var auth_start = pos
    while pos < n and b[pos] != 47 and b[pos] != 63 and b[pos] != 35:
        pos += 1
    var auth_end = pos
    if auth_end <= auth_start:
        raise Error("URL missing host")

    # Reject userinfo control injection / locate optional :port.
    var host_start = auth_start
    for i in range(auth_start, auth_end):
        if b[i] == 64:  # '@'
            host_start = i + 1
    var colon_pos = -1
    var in_bracket = False
    for i in range(host_start, auth_end):
        if b[i] == 91:  # '['
            in_bracket = True
        elif b[i] == 93:  # ']'
            in_bracket = False
        elif b[i] == 58 and not in_bracket:
            colon_pos = i

    var host_end = colon_pos if colon_pos >= 0 else auth_end
    if host_end <= host_start:
        raise Error("URL has empty host")
    for i in range(host_start, host_end):
        var c = b[i]
        if c <= 32 or c == 127:
            raise Error("Invalid control character in URL host")
        url.host += chr(Int(ascii_tolower_byte(c)))

    if colon_pos >= 0:
        var port_val = 0
        var digits = 0
        for i in range(colon_pos + 1, auth_end):
            var c = b[i]
            if c < 48 or c > 57:
                raise Error("Invalid non-digit character in URL port")
            port_val = port_val * 10 + Int(c - 48)
            digits += 1
            if port_val > 65535:
                raise Error("URL port out of range")
        if digits == 0 or port_val == 0:
            raise Error("Invalid URL port")
        var def_p = default_port_for_scheme(url.scheme)
        url.port = 0 if port_val == def_p else port_val

    # Path
    var raw_path = String()
    while pos < n and b[pos] != 63 and b[pos] != 35:
        raw_path += chr(Int(b[pos]))
        pos += 1
    url.path = _normalize_dot_segments(raw_path) if raw_path.byte_length() > 0 else String("/")

    # Query
    if pos < n and b[pos] == 63:  # '?'
        pos += 1
        while pos < n and b[pos] != 35:
            url.query += chr(Int(b[pos]))
            pos += 1

    # Fragment
    if pos < n and b[pos] == 35:  # '#'
        pos += 1
        while pos < n:
            url.fragment += chr(Int(b[pos]))
            pos += 1

    return url^


def resolve_url(base: Url, reference: String) raises -> Url:
    """Resolves a relative or absolute reference against `base`."""
    var trimmed = _trim_ascii(reference)
    if trimmed.byte_length() == 0:
        return base.copy()
    var b = trimmed.as_bytes()
    # Check if absolute scheme://
    for i in range(len(b)):
        if b[i] == 58 and i + 2 < len(b) and b[i + 1] == 47 and b[i + 2] == 47:
            return parse_url(trimmed)
        if b[i] == 47 or b[i] == 63 or b[i] == 35:
            break

    if len(b) >= 2 and b[0] == 47 and b[1] == 47:
        return parse_url(base.scheme + ":" + trimmed)

    var out = base.copy()
    out.fragment = ""
    if b[0] == 35:  # '#'
        out.fragment = String(trimmed[byte=1:])
        return out^
    if b[0] == 63:  # '?'
        out.query = String(trimmed[byte=1:])
        return out^

    out.query = ""
    if b[0] == 47:  # '/'
        return parse_url(out.origin().serialize() + trimmed)

    # Merge relative path against base directory.
    var bp = base.path.as_bytes()
    var last_slash = 0
    for i in range(len(bp)):
        if bp[i] == 47:
            last_slash = i
    var dir_part = String()
    for i in range(last_slash + 1):
        dir_part += chr(Int(bp[i]))
    return parse_url(out.origin().serialize() + dir_part + trimmed)
