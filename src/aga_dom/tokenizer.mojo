"""32-byte SIMD structural HTML5 tokenizer and non-recursive SoA DOM builder."""

from std.benchmark import keep
from aga_core import (
    ATOM_NONE,
    AtomId,
    ascii_tolower_byte,
    bytes_eq_ignore_ascii_case,
    is_ascii_ws,
    is_html_rawtext_atom,
    is_html_void_atom,
    simd_find_any_2,
    simd_find_any_4,
    simd_find_byte,
    simd_skip_ascii_ws,
)
from .tree import (
    DomAttr,
    DomDocument,
    MAX_DOM_ATTRS,
    MAX_DOM_DEPTH,
    NODE_ELEMENT,
)


@always_inline
def _is_tag_name_char(b: UInt8) -> Bool:
    return (
        (b >= 97 and b <= 122)
        or (b >= 65 and b <= 90)
        or (b >= 48 and b <= 57)
        or b == 45  # '-'
        or b == 95  # '_'
        or b == 58  # ':'
    )


def _append_utf8_codepoint(mut arena: List[UInt8], cp: Int):
    if cp <= 0 or cp > 0x10FFFF:
        arena.append(63)  # '?'
        return
    if cp < 0x80:
        arena.append(UInt8(cp))
    elif cp < 0x800:
        arena.append(UInt8(0xC0 | (cp >> 6)))
        arena.append(UInt8(0x80 | (cp & 0x3F)))
    elif cp < 0x10000:
        arena.append(UInt8(0xE0 | (cp >> 12)))
        arena.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        arena.append(UInt8(0x80 | (cp & 0x3F)))
    else:
        arena.append(UInt8(0xF0 | (cp >> 18)))
        arena.append(UInt8(0x80 | ((cp >> 12) & 0x3F)))
        arena.append(UInt8(0x80 | ((cp >> 6) & 0x3F)))
        arena.append(UInt8(0x80 | (cp & 0x3F)))


def _decode_entity(
    ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int, mut arena: List[UInt8]
) -> Int:
    """Decodes an HTML character reference starting at `&`; returns next byte index."""
    var limit = start + 12 if start + 12 < end else end
    var semi = simd_find_byte(ptr, start + 1, limit, 59)  # ';'
    if semi >= limit:
        arena.append(38)  # '&'
        return start + 1
    var body_s = start + 1
    var body_len = semi - body_s
    if body_len <= 0:
        arena.append(38)
        return start + 1

    if ptr[unsafe_offset=body_s] == 35:  # '#'
        var cp = 0
        var i = body_s + 1
        if i < semi and (ptr[unsafe_offset=i] == 120 or ptr[unsafe_offset=i] == 88):
            i += 1
            var digits = 0
            while i < semi:
                var c = ptr[unsafe_offset=i]
                var d = -1
                if c >= 48 and c <= 57:
                    d = Int(c - 48)
                elif c >= 65 and c <= 70:
                    d = Int(c - 65) + 10
                elif c >= 97 and c <= 102:
                    d = Int(c - 97) + 10
                if d < 0:
                    break
                cp = cp * 16 + d
                digits += 1
                i += 1
            if digits > 0 and i == semi:
                _append_utf8_codepoint(arena, cp)
                return semi + 1
        else:
            var digits = 0
            while i < semi:
                var c = ptr[unsafe_offset=i]
                if c < 48 or c > 57:
                    break
                cp = cp * 10 + Int(c - 48)
                digits += 1
                i += 1
            if digits > 0 and i == semi:
                _append_utf8_codepoint(arena, cp)
                return semi + 1
        arena.append(38)
        return start + 1

    if bytes_eq_ignore_ascii_case(ptr, body_s, body_len, "amp"):
        arena.append(38)
        return semi + 1
    if bytes_eq_ignore_ascii_case(ptr, body_s, body_len, "lt"):
        arena.append(60)
        return semi + 1
    if bytes_eq_ignore_ascii_case(ptr, body_s, body_len, "gt"):
        arena.append(62)
        return semi + 1
    if bytes_eq_ignore_ascii_case(ptr, body_s, body_len, "quot"):
        arena.append(34)
        return semi + 1
    if bytes_eq_ignore_ascii_case(ptr, body_s, body_len, "apos"):
        arena.append(39)
        return semi + 1
    if bytes_eq_ignore_ascii_case(ptr, body_s, body_len, "nbsp"):
        arena.append(32)
        return semi + 1

    arena.append(38)
    return start + 1


def _append_decoded_bytes(
    ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int, mut arena: List[UInt8]
) -> Tuple[Int32, Int32]:
    var out_off = Int32(len(arena))
    var pos = start
    while pos < end:
        var amp = simd_find_byte(ptr, pos, end, 38)  # '&'
        if amp > pos:
            for i in range(pos, amp):
                arena.append(ptr[unsafe_offset=i])
        if amp >= end:
            break
        pos = _decode_entity(ptr, amp, end, arena)
    var out_len = Int32(len(arena)) - out_off
    return Tuple[Int32, Int32](out_off, out_len)


def _find_rawtext_close(
    ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int, tag_name: String
) -> Tuple[Int, Int]:
    """Scans rawtext (`<script>`/`<style>`) using SIMD `<` search for `</tag>`."""
    var tlen = tag_name.byte_length()
    var pos = start
    while pos < end:
        var lt = simd_find_byte(ptr, pos, end, 60)  # '<'
        if lt >= end:
            return Tuple[Int, Int](end, end)
        if lt + 2 + tlen <= end and ptr[unsafe_offset = lt + 1] == 47:  # '/'
            if bytes_eq_ignore_ascii_case(ptr, lt + 2, tlen, tag_name):
                var after = lt + 2 + tlen
                var gt = simd_find_byte(ptr, after, end, 62)  # '>'
                if gt < end:
                    return Tuple[Int, Int](lt, gt + 1)
                return Tuple[Int, Int](lt, end)
        pos = lt + 1
    return Tuple[Int, Int](end, end)


def parse_html_bytes(ptr: Pointer[UInt8, ImmutAnyOrigin], length: Int) -> DomDocument:
    """Parses HTML bytes into a flat SoA DomDocument using 32B SIMD structural scanning."""
    var doc = DomDocument()
    if length <= 0:
        return doc^

    doc.text_arena.reserve(length // 2 + 64)
    var id_key_atom = doc.interner.intern("id")
    var class_key_atom = doc.interner.intern("class")

    var open_stack = List[Int32]()
    open_stack.append(0)  # Document root

    var pos = 0
    while pos < length:
        var parent_idx = open_stack[len(open_stack) - 1]
        var next_lt = simd_find_byte(ptr, pos, length, 60)  # '<'
        if next_lt > pos:
            var slice_res = _append_decoded_bytes(ptr, pos, next_lt, doc.text_arena)
            if slice_res[1] > 0:
                _ = doc.append_text_slice(parent_idx, slice_res[0], slice_res[1], len(open_stack))
        if next_lt >= length:
            break

        pos = next_lt + 1
        if pos >= length:
            break

        var first = ptr[unsafe_offset=pos]
        # Comment or DOCTYPE: <!-- ... --> or <!...>
        if first == 33:  # '!'
            if (
                pos + 2 < length
                and ptr[unsafe_offset = pos + 1] == 45
                and ptr[unsafe_offset = pos + 2] == 45
            ):
                var scan = pos + 3
                var closed = False
                while scan < length:
                    var dash = simd_find_byte(ptr, scan, length, 45)  # '-'
                    if dash + 2 < length and ptr[unsafe_offset = dash + 1] == 45 and ptr[unsafe_offset = dash + 2] == 62:
                        pos = dash + 3
                        closed = True
                        break
                    if dash >= length:
                        break
                    scan = dash + 1
                if not closed:
                    pos = length
                continue
            var gt = simd_find_byte(ptr, pos + 1, length, 62)
            pos = gt + 1 if gt < length else length
            continue

        # Processing instruction <? ... ?>
        if first == 63:  # '?'
            var gt = simd_find_byte(ptr, pos + 1, length, 62)
            pos = gt + 1 if gt < length else length
            continue

        # End tag </name>
        if first == 47:  # '/'
            pos += 1
            var ns = pos
            while pos < length and _is_tag_name_char(ptr[unsafe_offset=pos]):
                pos += 1
            var close_atom = doc.interner.lookup_bytes(ptr, ns, pos - ns, True)
            var gt = simd_find_byte(ptr, pos, length, 62)
            pos = gt + 1 if gt < length else length
            if close_atom != ATOM_NONE and len(open_stack) > 1:
                var match_idx = -1
                var k = len(open_stack) - 1
                while k >= 1:
                    if doc.tag_atom[Int(open_stack[k])] == close_atom:
                        match_idx = k
                        break
                    k -= 1
                if match_idx >= 1:
                    while len(open_stack) > match_idx:
                        _ = open_stack.pop()
            continue

        # Start tag <name attrs...>
        if not _is_tag_name_char(first):
            # Stray '<' treated as literal text.
            var off = Int32(len(doc.text_arena))
            doc.text_arena.append(60)
            _ = doc.append_text_slice(parent_idx, off, 1, len(open_stack))
            continue

        var name_start = pos
        while pos < length and _is_tag_name_char(ptr[unsafe_offset=pos]):
            pos += 1
        var tag_atom = doc.interner.intern_bytes(ptr, name_start, pos - name_start, True)
        var elem_idx = doc.append_element(parent_idx, tag_atom, len(open_stack))
        var self_closing = False

        # Parse attributes using SIMD skips.
        while pos < length:
            pos = simd_skip_ascii_ws(ptr, pos, length)
            if pos >= length:
                break
            var c = ptr[unsafe_offset=pos]
            if c == 62:  # '>'
                pos += 1
                break
            if c == 47:  # '/'
                if pos + 1 < length and ptr[unsafe_offset = pos + 1] == 62:
                    self_closing = True
                    pos += 2
                    break
                pos += 1
                continue

            var attr_ns = pos
            while pos < length:
                var ac = ptr[unsafe_offset=pos]
                if is_ascii_ws(ac) or ac == 61 or ac == 62 or ac == 47:
                    break
                pos += 1
            var attr_nlen = pos - attr_ns
            if attr_nlen <= 0:
                pos += 1
                continue
            var attr_atom = doc.interner.intern_bytes(ptr, attr_ns, attr_nlen, True)
            pos = simd_skip_ascii_ws(ptr, pos, length)

            var val_off: Int32 = 0
            var val_len: Int32 = 0
            if pos < length and ptr[unsafe_offset=pos] == 61:  # '='
                pos += 1
                pos = simd_skip_ascii_ws(ptr, pos, length)
                if pos < length:
                    var q = ptr[unsafe_offset=pos]
                    if q == 34 or q == 39:  # '"' or "'"
                        pos += 1
                        var vs = pos
                        var ve = simd_find_byte(ptr, pos, length, q)
                        var dec = _append_decoded_bytes(ptr, vs, ve, doc.text_arena)
                        val_off = dec[0]
                        val_len = dec[1]
                        pos = ve + 1 if ve < length else length
                    else:
                        var vs = pos
                        var ve = simd_find_any_4(ptr, pos, length, 32, 9, 10, 62)
                        while ve > vs and ptr[unsafe_offset = ve - 1] == 13:
                            ve -= 1
                        var dec = _append_decoded_bytes(ptr, vs, ve, doc.text_arena)
                        val_off = dec[0]
                        val_len = dec[1]
                        pos = ve

            if elem_idx >= 0 and len(doc.attrs) < MAX_DOM_ATTRS:
                doc.attrs.append(DomAttr(attr_atom, val_off, val_len))
                doc.attr_len[Int(elem_idx)] += 1
                if attr_atom == id_key_atom and val_len > 0:
                    var aptr = Pointer[UInt8, ImmutAnyOrigin](
                        unsafe_from_address=Int(doc.text_arena.unsafe_ptr())
                    )
                    doc.id_atom[Int(elem_idx)] = doc.interner.intern_bytes(
                        aptr, Int(val_off), Int(val_len), False
                    )
                    keep(doc.text_arena)
                elif attr_atom == class_key_atom and val_len > 0:
                    doc.class_off[Int(elem_idx)] = val_off
                    doc.class_len[Int(elem_idx)] = val_len

        if elem_idx < 0:
            continue

        if is_html_rawtext_atom(tag_atom) and not self_closing:
            var raw_end = _find_rawtext_close(ptr, pos, length, doc.interner.resolve(tag_atom))
            var raw_len = raw_end[0] - pos
            if raw_len > 0:
                var roff = Int32(len(doc.text_arena))
                for i in range(pos, raw_end[0]):
                    doc.text_arena.append(ptr[unsafe_offset=i])
                _ = doc.append_text_slice(elem_idx, roff, Int32(raw_len), len(open_stack) + 1)
            pos = raw_end[1]
            continue

        if not self_closing and not is_html_void_atom(tag_atom):
            if len(open_stack) < MAX_DOM_DEPTH:
                open_stack.append(elem_idx)
            else:
                doc.truncated = True

    return doc^


def parse_html(html: String) -> DomDocument:
    var b = html.as_bytes()
    var ptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(b.unsafe_ptr()))
    var doc = parse_html_bytes(ptr, len(b))
    keep(b)
    return doc^
