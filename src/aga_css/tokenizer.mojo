"""SIMD-accelerated CSS3 tokenizer, selector parser, and color/length decoders."""

from std.benchmark import keep
from aga_core import (
    ascii_tolower_byte,
    is_ascii_ws,
    simd_find_any_2,
    simd_find_any_4,
    simd_find_byte,
    simd_skip_ascii_ws,
    slice_to_lower_string,
    slice_to_string,
)
from .stylesheet import (
    CssDeclaration,
    CssLength,
    CssSelector,
    LEN_AUTO,
    LEN_EM,
    LEN_PERCENT,
    LEN_PX,
    LEN_REM,
    LEN_VH,
    LEN_VW,
    MAX_CSS_DECLS,
    SEL_COMB_CHILD,
    SEL_COMB_DESCENDANT,
    SEL_COMB_NONE,
    SimpleSelector,
    Stylesheet,
    pack_rgba,
)


def _trim_slice(ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int) -> Tuple[Int, Int]:
    var s = start
    var e = end
    while s < e and is_ascii_ws(ptr[unsafe_offset=s]):
        s += 1
    while e > s and is_ascii_ws(ptr[unsafe_offset = e - 1]):
        e -= 1
    return Tuple[Int, Int](s, e)


def _hex_nibble(b: UInt8) -> Int:
    if b >= 48 and b <= 57:
        return Int(b - 48)
    if b >= 65 and b <= 70:
        return Int(b - 65) + 10
    if b >= 97 and b <= 102:
        return Int(b - 97) + 10
    return -1


def parse_css_float(text: String) -> Tuple[Bool, Float32]:
    var b = text.as_bytes()
    var n = len(b)
    var i = 0
    while i < n and is_ascii_ws(b[i]):
        i += 1
    if i >= n:
        return Tuple[Bool, Float32](False, 0.0)
    var neg = False
    if b[i] == 45:  # '-'
        neg = True
        i += 1
    elif b[i] == 43:  # '+'
        i += 1
    var int_part: Float64 = 0.0
    var frac_part: Float64 = 0.0
    var frac_div: Float64 = 1.0
    var saw_digit = False
    var in_frac = False
    while i < n:
        var c = b[i]
        if c >= 48 and c <= 57:
            saw_digit = True
            var d = Float64(Int(c - 48))
            if in_frac:
                frac_div *= 10.0
                frac_part += d / frac_div
            else:
                int_part = int_part * 10.0 + d
        elif c == 46 and not in_frac:  # '.'
            in_frac = True
        else:
            break
        i += 1
    if not saw_digit:
        return Tuple[Bool, Float32](False, 0.0)
    var val = int_part + frac_part
    if neg:
        val = -val
    return Tuple[Bool, Float32](True, Float32(val))


def parse_css_length(raw: String) -> CssLength:
    var b = raw.as_bytes()
    var n = len(b)
    var s = 0
    while s < n and is_ascii_ws(b[s]):
        s += 1
    var e = n
    while e > s and is_ascii_ws(b[e - 1]):
        e -= 1
    if s >= e:
        return CssLength(0.0, LEN_AUTO)
    var trimmed = String(raw[byte=s:e])
    if trimmed == "auto":
        return CssLength(0.0, LEN_AUTO)
    var num_res = parse_css_float(trimmed)
    if not num_res[0]:
        return CssLength(0.0, LEN_AUTO)
    var val = num_res[1]
    if trimmed.endswith("px") or val == 0.0:
        return CssLength(val, LEN_PX)
    if trimmed.endswith("%"):
        return CssLength(val, LEN_PERCENT)
    if trimmed.endswith("rem"):
        return CssLength(val, LEN_REM)
    if trimmed.endswith("em"):
        return CssLength(val, LEN_EM)
    if trimmed.endswith("vw"):
        return CssLength(val, LEN_VW)
    if trimmed.endswith("vh"):
        return CssLength(val, LEN_VH)
    return CssLength(val, LEN_PX)


def parse_css_color(raw: String) -> Tuple[Bool, UInt32]:
    var b = raw.as_bytes()
    var n = len(b)
    var s = 0
    while s < n and is_ascii_ws(b[s]):
        s += 1
    var e = n
    while e > s and is_ascii_ws(b[e - 1]):
        e -= 1
    if s >= e:
        return Tuple[Bool, UInt32](False, 0)

    var lower = String()
    for i in range(s, e):
        lower += chr(Int(ascii_tolower_byte(b[i])))
    var lb = lower.as_bytes()
    var ln = len(lb)

    if lb[0] == 35:  # '#'
        if ln == 4:
            var r = _hex_nibble(lb[1])
            var g = _hex_nibble(lb[2])
            var bl = _hex_nibble(lb[3])
            if r >= 0 and g >= 0 and bl >= 0:
                return Tuple[Bool, UInt32](True, pack_rgba(UInt8(r * 17), UInt8(g * 17), UInt8(bl * 17), 255))
        elif ln == 7 or ln == 9:
            var r1 = _hex_nibble(lb[1])
            var r2 = _hex_nibble(lb[2])
            var g1 = _hex_nibble(lb[3])
            var g2 = _hex_nibble(lb[4])
            var b1 = _hex_nibble(lb[5])
            var b2 = _hex_nibble(lb[6])
            if r1 >= 0 and r2 >= 0 and g1 >= 0 and g2 >= 0 and b1 >= 0 and b2 >= 0:
                var a: UInt8 = 255
                if ln == 9:
                    var a1 = _hex_nibble(lb[7])
                    var a2 = _hex_nibble(lb[8])
                    if a1 >= 0 and a2 >= 0:
                        a = UInt8((a1 << 4) | a2)
                return Tuple[Bool, UInt32](
                    True, pack_rgba(UInt8((r1 << 4) | r2), UInt8((g1 << 4) | g2), UInt8((b1 << 4) | b2), a)
                )
        return Tuple[Bool, UInt32](False, 0)

    if lower.startswith("rgb(") or lower.startswith("rgba("):
        var lp = 4 if lower.startswith("rgb(") else 5
        var inner_e = ln - 1 if lb[ln - 1] == 41 else ln
        var comps = List[Float32]()
        var tok = String()
        for i in range(lp, inner_e):
            if lb[i] == 44 or lb[i] == 47:  # ',' or '/'
                var f = parse_css_float(tok)
                if f[0]:
                    comps.append(f[1])
                tok = ""
            else:
                tok += chr(Int(lb[i]))
        if tok.byte_length() > 0:
            var f = parse_css_float(tok)
            if f[0]:
                comps.append(f[1])
        if len(comps) >= 3:
            var r = UInt8(Int(comps[0]) if comps[0] >= 0.0 and comps[0] <= 255.0 else (255 if comps[0] > 255.0 else 0))
            var g = UInt8(Int(comps[1]) if comps[1] >= 0.0 and comps[1] <= 255.0 else (255 if comps[1] > 255.0 else 0))
            var bl = UInt8(Int(comps[2]) if comps[2] >= 0.0 and comps[2] <= 255.0 else (255 if comps[2] > 255.0 else 0))
            var a: UInt8 = 255
            if len(comps) >= 4:
                var av = comps[3] * 255.0 if comps[3] <= 1.0 else comps[3]
                a = UInt8(Int(av) if av >= 0.0 and av <= 255.0 else (255 if av > 255.0 else 0))
            return Tuple[Bool, UInt32](True, pack_rgba(r, g, bl, a))
        return Tuple[Bool, UInt32](False, 0)

    if lower == "transparent":
        return Tuple[Bool, UInt32](True, pack_rgba(0, 0, 0, 0))
    if lower == "white":
        return Tuple[Bool, UInt32](True, pack_rgba(255, 255, 255, 255))
    if lower == "black":
        return Tuple[Bool, UInt32](True, pack_rgba(0, 0, 0, 255))
    if lower == "red":
        return Tuple[Bool, UInt32](True, pack_rgba(239, 68, 68, 255))
    if lower == "green":
        return Tuple[Bool, UInt32](True, pack_rgba(16, 185, 129, 255))
    if lower == "blue":
        return Tuple[Bool, UInt32](True, pack_rgba(59, 130, 246, 255))
    if lower == "gray" or lower == "grey":
        return Tuple[Bool, UInt32](True, pack_rgba(128, 128, 128, 255))
    if lower == "gold" or lower == "yellow":
        return Tuple[Bool, UInt32](True, pack_rgba(234, 179, 8, 255))
    return Tuple[Bool, UInt32](False, 0)


def _parse_single_selector(raw: String) -> CssSelector:
    var sel = CssSelector()
    var b = raw.as_bytes()
    var n = len(b)
    var i = 0
    var ids: UInt32 = 0
    var classes: UInt32 = 0
    var tags: UInt32 = 0
    var pending_comb = SEL_COMB_NONE

    while i < n:
        while i < n and is_ascii_ws(b[i]):
            i += 1
        if i >= n:
            break
        if b[i] == 62:  # '>'
            pending_comb = SEL_COMB_CHILD
            i += 1
            continue

        var part = SimpleSelector()
        part.combinator = pending_comb if len(sel.parts) > 0 else SEL_COMB_NONE
        var saw_any = False
        while i < n and not is_ascii_ws(b[i]) and b[i] != 62:
            var c = b[i]
            if c == 42:  # '*'
                part.universal = True
                saw_any = True
                i += 1
            elif c == 35:  # '#'
                i += 1
                var s = i
                while i < n and not is_ascii_ws(b[i]) and b[i] != 46 and b[i] != 35 and b[i] != 62 and b[i] != 58:
                    i += 1
                if i > s:
                    part.id_val = String(raw[byte=s:i])
                    ids += 1
                    saw_any = True
            elif c == 46:  # '.'
                i += 1
                var s = i
                while i < n and not is_ascii_ws(b[i]) and b[i] != 46 and b[i] != 35 and b[i] != 62 and b[i] != 58:
                    i += 1
                if i > s:
                    part.class_name = String(raw[byte=s:i])
                    classes += 1
                    saw_any = True
            elif c == 58:  # ':hover' etc. skip pseudo for v0.1 base matching
                i += 1
                while i < n and not is_ascii_ws(b[i]) and b[i] != 62:
                    i += 1
            else:
                var s = i
                while i < n and not is_ascii_ws(b[i]) and b[i] != 46 and b[i] != 35 and b[i] != 62 and b[i] != 58:
                    i += 1
                if i > s:
                    var t = String()
                    for k in range(s, i):
                        t += chr(Int(ascii_tolower_byte(b[k])))
                    part.tag = t^
                    tags += 1
                    saw_any = True
        if saw_any:
            sel.parts.append(part^)
            pending_comb = SEL_COMB_DESCENDANT

    sel.specificity = (ids << 20) | (classes << 10) | tags
    return sel^


def parse_declarations_into(
    ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int, mut out_decls: List[CssDeclaration]
) -> Tuple[Int32, Int32]:
    """Parses `prop: value; ...` using SIMD `;` and `:` scanning."""
    var d_start = Int32(len(out_decls))
    var pos = start
    while pos < end and len(out_decls) < MAX_CSS_DECLS:
        pos = simd_skip_ascii_ws(ptr, pos, end)
        if pos >= end:
            break
        var semi = simd_find_byte(ptr, pos, end, 59)  # ';'
        var colon = simd_find_byte(ptr, pos, semi, 58)  # ':'
        if colon < semi:
            var p_span = _trim_slice(ptr, pos, colon)
            var v_span = _trim_slice(ptr, colon + 1, semi)
            if p_span[1] > p_span[0] and v_span[1] > v_span[0]:
                var prop = slice_to_lower_string(ptr, p_span[0], p_span[1] - p_span[0])
                var val = slice_to_string(ptr, v_span[0], v_span[1] - v_span[0])
                var important = False
                if val.endswith("!important"):
                    important = True
                    var cut = val.byte_length() - 10
                    while cut > 0 and is_ascii_ws(val.as_bytes()[cut - 1]):
                        cut -= 1
                    var stripped = String(val[byte=0:cut])
                    val = stripped^
                out_decls.append(CssDeclaration(prop, val, important))
        pos = semi + 1 if semi < end else end
    var d_len = Int32(len(out_decls)) - d_start
    return Tuple[Int32, Int32](d_start, d_len)


def _strip_css_comments(ptr: Pointer[UInt8, ImmutAnyOrigin], length: Int) -> List[UInt8]:
    var out = List[UInt8]()
    out.reserve(length)
    var pos = 0
    while pos < length:
        var slash = simd_find_byte(ptr, pos, length, 47)  # '/'
        for i in range(pos, slash):
            out.append(ptr[unsafe_offset=i])
        if slash >= length:
            break
        if slash + 1 < length and ptr[unsafe_offset = slash + 1] == 42:  # '*'
            var scan = slash + 2
            var closed = False
            while scan < length:
                var star = simd_find_byte(ptr, scan, length, 42)
                if star + 1 < length and ptr[unsafe_offset = star + 1] == 47:
                    pos = star + 2
                    closed = True
                    break
                if star >= length:
                    break
                scan = star + 1
            if not closed:
                pos = length
        else:
            out.append(47)
            pos = slash + 1
    return out^


def parse_stylesheet_bytes(ptr: Pointer[UInt8, ImmutAnyOrigin], length: Int) -> Stylesheet:
    """Parses CSS3 text into a bucket-indexed Stylesheet with hard adversarial limits."""
    var sheet = Stylesheet()
    if length <= 0:
        return sheet^
    var cleaned = _strip_css_comments(ptr, length)
    var n = len(cleaned)
    if n == 0:
        return sheet^
    var cptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(cleaned.unsafe_ptr()))

    var pos = 0
    while pos < n:
        pos = simd_skip_ascii_ws(cptr, pos, n)
        if pos >= n:
            break

        # Skip @-rules safely (supports nested braces like @media).
        if cptr[unsafe_offset=pos] == 64:  # '@'
            var brace_or_semi = simd_find_any_2(cptr, pos, n, 123, 59)  # '{' or ';'
            if brace_or_semi >= n:
                break
            if cptr[unsafe_offset=brace_or_semi] == 59:
                pos = brace_or_semi + 1
                continue
            var depth = 1
            pos = brace_or_semi + 1
            while pos < n and depth > 0:
                var next_b = simd_find_any_2(cptr, pos, n, 123, 125)
                if next_b >= n:
                    pos = n
                    break
                if cptr[unsafe_offset=next_b] == 123:
                    depth += 1
                else:
                    depth -= 1
                pos = next_b + 1
            continue

        var lbrace = simd_find_byte(cptr, pos, n, 123)  # '{'
        if lbrace >= n:
            break
        var rbrace = simd_find_byte(cptr, lbrace + 1, n, 125)  # '}'
        if rbrace >= n:
            rbrace = n

        var decl_range = parse_declarations_into(cptr, lbrace + 1, rbrace, sheet.decls)
        if decl_range[1] > 0:
            var sel_pos = pos
            while sel_pos < lbrace:
                var comma = simd_find_byte(cptr, sel_pos, lbrace, 44)  # ','
                var s_span = _trim_slice(cptr, sel_pos, comma)
                if s_span[1] > s_span[0]:
                    var sel_str = slice_to_string(cptr, s_span[0], s_span[1] - s_span[0])
                    var parsed = _parse_single_selector(sel_str)
                    if len(parsed.parts) > 0:
                        sheet.add_rule(parsed^, decl_range[0], decl_range[1])
                sel_pos = comma + 1 if comma < lbrace else lbrace
        pos = rbrace + 1 if rbrace < n else n

    keep(cleaned)
    return sheet^


def parse_stylesheet(css: String) -> Stylesheet:
    var b = css.as_bytes()
    var ptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(b.unsafe_ptr()))
    var sheet = parse_stylesheet_bytes(ptr, len(b))
    keep(b)
    return sheet^
