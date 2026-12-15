"""Portable 32-byte SIMD structural scanners and FNV-1a hashing for web parsers."""

from std.bit import count_trailing_zeros
from std.memory import pack_bits

comptime SIMD_SCAN_W: Int = 32
comptime FNV1A_OFFSET_BASIS: UInt64 = 14695981039346656037
comptime FNV1A_PRIME: UInt64 = 1099511628211


@always_inline
def ascii_tolower_byte(b: UInt8) -> UInt8:
    if b >= 65 and b <= 90:
        return b + 32
    return b


@always_inline
def is_ascii_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13 or b == 12


@always_inline
def _first_match_lane(mask: SIMD[DType.bool, SIMD_SCAN_W]) -> Int:
    var bits = pack_bits[DType.uint32](mask)
    return Int(count_trailing_zeros(bits))


@always_inline
def simd_find_byte(
    ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int, needle: UInt8
) -> Int:
    """Finds the first occurrence of `needle` in [start, end) scanning 32 bytes/iter."""
    var i = start
    var vneedle = SIMD[DType.uint8, SIMD_SCAN_W](needle)
    while i + SIMD_SCAN_W <= end:
        var chunk = ptr.unsafe_offset(i).unsafe_load[width=SIMD_SCAN_W]()
        var m = chunk.eq(vneedle)
        if m.reduce_or():
            return i + _first_match_lane(m)
        i += SIMD_SCAN_W
    while i < end:
        if ptr[unsafe_offset=i] == needle:
            return i
        i += 1
    return end


@always_inline
def simd_find_any_2(
    ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int, b0: UInt8, b1: UInt8
) -> Int:
    """Finds the first byte matching `b0` or `b1` in [start, end) using 32B SIMD."""
    var i = start
    var v0 = SIMD[DType.uint8, SIMD_SCAN_W](b0)
    var v1 = SIMD[DType.uint8, SIMD_SCAN_W](b1)
    while i + SIMD_SCAN_W <= end:
        var chunk = ptr.unsafe_offset(i).unsafe_load[width=SIMD_SCAN_W]()
        var m = chunk.eq(v0) | chunk.eq(v1)
        if m.reduce_or():
            return i + _first_match_lane(m)
        i += SIMD_SCAN_W
    while i < end:
        var c = ptr[unsafe_offset=i]
        if c == b0 or c == b1:
            return i
        i += 1
    return end


@always_inline
def simd_find_any_4(
    ptr: Pointer[UInt8, ImmutAnyOrigin],
    start: Int,
    end: Int,
    b0: UInt8,
    b1: UInt8,
    b2: UInt8,
    b3: UInt8,
) -> Int:
    """Finds the first byte matching any of 4 delimiters in [start, end) using 32B SIMD."""
    var i = start
    var v0 = SIMD[DType.uint8, SIMD_SCAN_W](b0)
    var v1 = SIMD[DType.uint8, SIMD_SCAN_W](b1)
    var v2 = SIMD[DType.uint8, SIMD_SCAN_W](b2)
    var v3 = SIMD[DType.uint8, SIMD_SCAN_W](b3)
    while i + SIMD_SCAN_W <= end:
        var chunk = ptr.unsafe_offset(i).unsafe_load[width=SIMD_SCAN_W]()
        var m = chunk.eq(v0) | chunk.eq(v1) | chunk.eq(v2) | chunk.eq(v3)
        if m.reduce_or():
            return i + _first_match_lane(m)
        i += SIMD_SCAN_W
    while i < end:
        var c = ptr[unsafe_offset=i]
        if c == b0 or c == b1 or c == b2 or c == b3:
            return i
        i += 1
    return end


@always_inline
def simd_skip_ascii_ws(ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, end: Int) -> Int:
    """Advances past ASCII whitespace (` `, `\\t`, `\\n`, `\\r`, `\\f`) in 32B SIMD chunks."""
    var i = start
    var sp = SIMD[DType.uint8, SIMD_SCAN_W](32)
    var tb = SIMD[DType.uint8, SIMD_SCAN_W](9)
    var lf = SIMD[DType.uint8, SIMD_SCAN_W](10)
    var cr = SIMD[DType.uint8, SIMD_SCAN_W](13)
    var ff = SIMD[DType.uint8, SIMD_SCAN_W](12)
    while i + SIMD_SCAN_W <= end:
        var chunk = ptr.unsafe_offset(i).unsafe_load[width=SIMD_SCAN_W]()
        var is_ws = chunk.eq(sp) | chunk.eq(tb) | chunk.eq(lf) | chunk.eq(cr) | chunk.eq(ff)
        var non_ws = ~is_ws
        if non_ws.reduce_or():
            return i + _first_match_lane(non_ws)
        i += SIMD_SCAN_W
    while i < end and is_ascii_ws(ptr[unsafe_offset=i]):
        i += 1
    return i


@always_inline
def bytes_eq_ignore_ascii_case(
    ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, length: Int, literal: String
) -> Bool:
    var lbytes = literal.as_bytes()
    if len(lbytes) != length:
        return False
    for i in range(length):
        if ascii_tolower_byte(ptr[unsafe_offset = start + i]) != ascii_tolower_byte(lbytes[i]):
            return False
    return True


@always_inline
def fnv1a_64_bytes(ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, length: Int) -> UInt64:
    var h = FNV1A_OFFSET_BASIS
    for i in range(length):
        h ^= UInt64(ptr[unsafe_offset = start + i])
        h *= FNV1A_PRIME
    return h


@always_inline
def fnv1a_64_lower_bytes(ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, length: Int) -> UInt64:
    var h = FNV1A_OFFSET_BASIS
    for i in range(length):
        h ^= UInt64(ascii_tolower_byte(ptr[unsafe_offset = start + i]))
        h *= FNV1A_PRIME
    return h


def fnv1a_64_string(text: String) -> UInt64:
    var b = text.as_bytes()
    var h = FNV1A_OFFSET_BASIS
    for i in range(len(b)):
        h ^= UInt64(b[i])
        h *= FNV1A_PRIME
    return h


def slice_to_string(ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, length: Int) -> String:
    var out = String()
    for i in range(length):
        out += chr(Int(ptr[unsafe_offset = start + i]))
    return out


def slice_to_lower_string(ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, length: Int) -> String:
    var out = String()
    for i in range(length):
        out += chr(Int(ascii_tolower_byte(ptr[unsafe_offset = start + i])))
    return out
