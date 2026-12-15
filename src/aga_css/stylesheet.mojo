"""Compact CSS3 types, packed RGBA8 colors, specificity, and bucket-indexed Stylesheet."""

from aga_core import ATOM_NONE, AtomId, ascii_tolower_byte, is_ascii_ws

comptime DISPLAY_NONE: UInt8 = 0
comptime DISPLAY_BLOCK: UInt8 = 1
comptime DISPLAY_INLINE: UInt8 = 2
comptime DISPLAY_FLEX: UInt8 = 3

comptime FLEX_DIR_ROW: UInt8 = 0
comptime FLEX_DIR_COLUMN: UInt8 = 1

comptime JUSTIFY_START: UInt8 = 0
comptime JUSTIFY_CENTER: UInt8 = 1
comptime JUSTIFY_END: UInt8 = 2
comptime JUSTIFY_SPACE_BETWEEN: UInt8 = 3

comptime ALIGN_STRETCH: UInt8 = 0
comptime ALIGN_START: UInt8 = 1
comptime ALIGN_CENTER: UInt8 = 2
comptime ALIGN_END: UInt8 = 3

comptime LEN_AUTO: UInt8 = 0
comptime LEN_PX: UInt8 = 1
comptime LEN_PERCENT: UInt8 = 2
comptime LEN_EM: UInt8 = 3
comptime LEN_REM: UInt8 = 4
comptime LEN_VW: UInt8 = 5
comptime LEN_VH: UInt8 = 6

comptime SEL_COMB_NONE: UInt8 = 0
comptime SEL_COMB_DESCENDANT: UInt8 = 1
comptime SEL_COMB_CHILD: UInt8 = 2

comptime MAX_CSS_RULES: Int = 65536
comptime MAX_CSS_DECLS: Int = 262144


@always_inline
def pack_rgba(r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255) -> UInt32:
    return (UInt32(r) << 24) | (UInt32(g) << 16) | (UInt32(b) << 8) | UInt32(a)


@always_inline
def unpack_r(rgba: UInt32) -> UInt8:
    return UInt8((rgba >> 24) & 0xFF)


@always_inline
def unpack_g(rgba: UInt32) -> UInt8:
    return UInt8((rgba >> 16) & 0xFF)


@always_inline
def unpack_b(rgba: UInt32) -> UInt8:
    return UInt8((rgba >> 8) & 0xFF)


@always_inline
def unpack_a(rgba: UInt32) -> UInt8:
    return UInt8(rgba & 0xFF)


struct CssLength(Copyable, Movable):
    var value: Float32
    var unit: UInt8

    def __init__(out self, value: Float32 = 0.0, unit: UInt8 = LEN_AUTO):
        self.value = value
        self.unit = unit

    @always_inline
    def is_auto(self) -> Bool:
        return self.unit == LEN_AUTO

    @always_inline
    def resolve(self, basis: Float32, font_px: Float32, vw: Float32, vh: Float32) -> Float32:
        if self.unit == LEN_PX:
            return self.value
        if self.unit == LEN_PERCENT:
            return basis * (self.value * 0.01)
        if self.unit == LEN_EM:
            return self.value * font_px
        if self.unit == LEN_REM:
            return self.value * 16.0
        if self.unit == LEN_VW:
            return vw * (self.value * 0.01)
        if self.unit == LEN_VH:
            return vh * (self.value * 0.01)
        return 0.0


struct CssDeclaration(Copyable, Movable):
    var property: String
    var value: String
    var important: Bool

    def __init__(out self, property: String, value: String, important: Bool = False):
        self.property = property
        self.value = value
        self.important = important


struct SimpleSelector(Copyable, Movable):
    """Compound simple selector (`tag#id.class`) plus combinator to parent segment."""

    var tag: String
    var id_val: String
    var class_name: String
    var universal: Bool
    var combinator: UInt8

    def __init__(out self):
        self.tag = ""
        self.id_val = ""
        self.class_name = ""
        self.universal = False
        self.combinator = SEL_COMB_NONE


struct CssSelector(Copyable, Movable):
    var parts: List[SimpleSelector]
    var specificity: UInt32

    def __init__(out self):
        self.parts = List[SimpleSelector]()
        self.specificity = 0

    def __init__(out self, *, copy: Self):
        self.parts = copy.parts.copy()
        self.specificity = copy.specificity

    def __init__(out self, *, deinit move: Self):
        self.parts = move.parts^
        self.specificity = move.specificity


struct CssRule(Copyable, Movable):
    var selector: CssSelector
    var decl_start: Int32
    var decl_len: Int32
    var order: UInt32

    def __init__(out self, var selector: CssSelector, decl_start: Int32, decl_len: Int32, order: UInt32):
        self.selector = selector^
        self.decl_start = decl_start
        self.decl_len = decl_len
        self.order = order

    def __init__(out self, *, copy: Self):
        self.selector = copy.selector.copy()
        self.decl_start = copy.decl_start
        self.decl_len = copy.decl_len
        self.order = copy.order

    def __init__(out self, *, deinit move: Self):
        self.selector = move.selector^
        self.decl_start = move.decl_start
        self.decl_len = move.decl_len
        self.order = move.order


struct Stylesheet(Copyable, Movable):
    """Flat CSS3 stylesheet with right-key rule buckets for O(1) candidate lookup."""

    var rules: List[CssRule]
    var decls: List[CssDeclaration]
    var id_rule_indices: List[Int32]
    var class_rule_indices: List[Int32]
    var tag_rule_indices: List[Int32]
    var universal_rule_indices: List[Int32]
    var truncated: Bool

    def __init__(out self):
        self.rules = List[CssRule]()
        self.decls = List[CssDeclaration]()
        self.id_rule_indices = List[Int32]()
        self.class_rule_indices = List[Int32]()
        self.tag_rule_indices = List[Int32]()
        self.universal_rule_indices = List[Int32]()
        self.truncated = False

    def __init__(out self, *, copy: Self):
        self.rules = copy.rules.copy()
        self.decls = copy.decls.copy()
        self.id_rule_indices = copy.id_rule_indices.copy()
        self.class_rule_indices = copy.class_rule_indices.copy()
        self.tag_rule_indices = copy.tag_rule_indices.copy()
        self.universal_rule_indices = copy.universal_rule_indices.copy()
        self.truncated = copy.truncated

    def __init__(out self, *, deinit move: Self):
        self.rules = move.rules^
        self.decls = move.decls^
        self.id_rule_indices = move.id_rule_indices^
        self.class_rule_indices = move.class_rule_indices^
        self.tag_rule_indices = move.tag_rule_indices^
        self.universal_rule_indices = move.universal_rule_indices^
        self.truncated = move.truncated

    def add_rule(mut self, var selector: CssSelector, decl_start: Int32, decl_len: Int32):
        if len(self.rules) >= MAX_CSS_RULES or len(selector.parts) == 0:
            if len(self.rules) >= MAX_CSS_RULES:
                self.truncated = True
            return
        var idx = Int32(len(self.rules))
        var key_part = selector.parts[len(selector.parts) - 1].copy()
        if key_part.id_val.byte_length() > 0:
            self.id_rule_indices.append(idx)
        elif key_part.class_name.byte_length() > 0:
            self.class_rule_indices.append(idx)
        elif key_part.tag.byte_length() > 0:
            self.tag_rule_indices.append(idx)
        else:
            self.universal_rule_indices.append(idx)
        self.rules.append(CssRule(selector^, decl_start, decl_len, UInt32(idx)))

    @always_inline
    def rule_count(self) -> Int:
        return len(self.rules)

    @always_inline
    def decl_count(self) -> Int:
        return len(self.decls)
