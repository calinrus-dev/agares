"""Compact built-in 5x7 crisp bitmap glyph table packed into 35-bit UInt64 masks (zero font deps)."""


@always_inline
def _pack7(r0: Int, r1: Int, r2: Int, r3: Int, r4: Int, r5: Int, r6: Int) -> UInt64:
    return (
        UInt64(r0)
        | (UInt64(r1) << 5)
        | (UInt64(r2) << 10)
        | (UInt64(r3) << 15)
        | (UInt64(r4) << 20)
        | (UInt64(r5) << 25)
        | (UInt64(r6) << 30)
    )


def _glyph_mask(code: UInt8) -> UInt64:
    var c = Int(code)
    if c == 32:
        return 0
    if c == 33:
        return _pack7(4, 4, 4, 4, 4, 0, 4)
    if c == 37:
        return _pack7(25, 26, 2, 4, 8, 11, 19)
    if c == 40:
        return _pack7(2, 4, 8, 8, 8, 4, 2)
    if c == 41:
        return _pack7(8, 4, 2, 2, 2, 4, 8)
    if c == 43:
        return _pack7(0, 4, 4, 31, 4, 4, 0)
    if c == 44:
        return _pack7(0, 0, 0, 0, 12, 4, 8)
    if c == 45:
        return _pack7(0, 0, 0, 14, 0, 0, 0)
    if c == 46:
        return _pack7(0, 0, 0, 0, 0, 12, 12)
    if c == 47:
        return _pack7(1, 2, 2, 4, 8, 8, 16)
    if c == 58:
        return _pack7(0, 12, 12, 0, 12, 12, 0)
    if c == 60:
        return _pack7(2, 4, 8, 16, 8, 4, 2)
    if c == 61:
        return _pack7(0, 0, 31, 0, 31, 0, 0)
    if c == 62:
        return _pack7(8, 4, 2, 1, 2, 4, 8)
    if c == 95:
        return _pack7(0, 0, 0, 0, 0, 0, 31)

    # Digits 0..9
    if c == 48:
        return _pack7(14, 17, 19, 21, 25, 17, 14)
    if c == 49:
        return _pack7(4, 12, 4, 4, 4, 4, 14)
    if c == 50:
        return _pack7(14, 17, 1, 6, 8, 16, 31)
    if c == 51:
        return _pack7(30, 1, 1, 14, 1, 1, 30)
    if c == 52:
        return _pack7(2, 6, 10, 18, 31, 2, 2)
    if c == 53:
        return _pack7(31, 16, 30, 1, 1, 17, 14)
    if c == 54:
        return _pack7(6, 8, 16, 30, 17, 17, 14)
    if c == 55:
        return _pack7(31, 1, 2, 4, 8, 8, 8)
    if c == 56:
        return _pack7(14, 17, 17, 14, 17, 17, 14)
    if c == 57:
        return _pack7(14, 17, 17, 15, 1, 2, 12)

    # Uppercase A..Z
    if c == 65:
        return _pack7(14, 17, 17, 31, 17, 17, 17)
    if c == 66:
        return _pack7(30, 17, 17, 30, 17, 17, 30)
    if c == 67:
        return _pack7(14, 17, 16, 16, 16, 17, 14)
    if c == 68:
        return _pack7(30, 17, 17, 17, 17, 17, 30)
    if c == 69:
        return _pack7(31, 16, 16, 30, 16, 16, 31)
    if c == 70:
        return _pack7(31, 16, 16, 30, 16, 16, 16)
    if c == 71:
        return _pack7(14, 17, 16, 23, 17, 17, 14)
    if c == 72:
        return _pack7(17, 17, 17, 31, 17, 17, 17)
    if c == 73:
        return _pack7(14, 4, 4, 4, 4, 4, 14)
    if c == 74:
        return _pack7(7, 2, 2, 2, 18, 18, 12)
    if c == 75:
        return _pack7(17, 18, 20, 24, 20, 18, 17)
    if c == 76:
        return _pack7(16, 16, 16, 16, 16, 16, 31)
    if c == 77:
        return _pack7(17, 27, 21, 21, 17, 17, 17)
    if c == 78:
        return _pack7(17, 25, 21, 19, 17, 17, 17)
    if c == 79:
        return _pack7(14, 17, 17, 17, 17, 17, 14)
    if c == 80:
        return _pack7(30, 17, 17, 30, 16, 16, 16)
    if c == 81:
        return _pack7(14, 17, 17, 17, 21, 18, 13)
    if c == 82:
        return _pack7(30, 17, 17, 30, 20, 18, 17)
    if c == 83:
        return _pack7(15, 16, 16, 14, 1, 1, 30)
    if c == 84:
        return _pack7(31, 4, 4, 4, 4, 4, 4)
    if c == 85:
        return _pack7(17, 17, 17, 17, 17, 17, 14)
    if c == 86:
        return _pack7(17, 17, 17, 17, 17, 10, 4)
    if c == 87:
        return _pack7(17, 17, 17, 21, 21, 27, 17)
    if c == 88:
        return _pack7(17, 17, 10, 4, 10, 17, 17)
    if c == 89:
        return _pack7(17, 17, 10, 4, 4, 4, 4)
    if c == 90:
        return _pack7(31, 1, 2, 4, 8, 16, 31)

    # Lowercase a..z
    if c == 97:
        return _pack7(0, 0, 14, 1, 15, 17, 15)
    if c == 98:
        return _pack7(16, 16, 30, 17, 17, 17, 30)
    if c == 99:
        return _pack7(0, 0, 14, 16, 16, 17, 14)
    if c == 100:
        return _pack7(1, 1, 15, 17, 17, 17, 15)
    if c == 101:
        return _pack7(0, 0, 14, 17, 31, 16, 14)
    if c == 102:
        return _pack7(6, 8, 28, 8, 8, 8, 8)
    if c == 103:
        return _pack7(0, 15, 17, 15, 1, 17, 14)
    if c == 104:
        return _pack7(16, 16, 30, 17, 17, 17, 17)
    if c == 105:
        return _pack7(4, 0, 12, 4, 4, 4, 14)
    if c == 106:
        return _pack7(2, 0, 6, 2, 2, 18, 12)
    if c == 107:
        return _pack7(16, 16, 18, 20, 24, 20, 18)
    if c == 108:
        return _pack7(12, 4, 4, 4, 4, 4, 14)
    if c == 109:
        return _pack7(0, 0, 26, 21, 21, 21, 21)
    if c == 110:
        return _pack7(0, 0, 30, 17, 17, 17, 17)
    if c == 111:
        return _pack7(0, 0, 14, 17, 17, 17, 14)
    if c == 112:
        return _pack7(0, 30, 17, 17, 30, 16, 16)
    if c == 113:
        return _pack7(0, 15, 17, 17, 15, 1, 1)
    if c == 114:
        return _pack7(0, 0, 22, 25, 16, 16, 16)
    if c == 115:
        return _pack7(0, 0, 15, 16, 14, 1, 30)
    if c == 116:
        return _pack7(8, 8, 28, 8, 8, 9, 6)
    if c == 117:
        return _pack7(0, 0, 17, 17, 17, 19, 13)
    if c == 118:
        return _pack7(0, 0, 17, 17, 17, 10, 4)
    if c == 119:
        return _pack7(0, 0, 17, 21, 21, 21, 10)
    if c == 120:
        return _pack7(0, 0, 17, 10, 4, 10, 17)
    if c == 121:
        return _pack7(0, 17, 17, 15, 1, 17, 14)
    if c == 122:
        return _pack7(0, 0, 31, 2, 4, 8, 31)

    return _pack7(14, 17, 17, 17, 17, 17, 14)


@always_inline
def glyph_row_bits(code: UInt8, row: Int) -> UInt8:
    return UInt8((_glyph_mask(code) >> UInt64(row * 5)) & 31)
