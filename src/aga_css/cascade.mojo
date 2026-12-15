"""CSS3 selector matching, cascade, inheritance, and SoA ComputedStyleTable."""

from std.benchmark import keep
from aga_core import (
    ATOM_A,
    ATOM_ARTICLE,
    ATOM_ASIDE,
    ATOM_BODY,
    ATOM_BUTTON,
    ATOM_DIV,
    ATOM_FOOTER,
    ATOM_FORM,
    ATOM_H1,
    ATOM_H2,
    ATOM_H3,
    ATOM_H4,
    ATOM_H5,
    ATOM_H6,
    ATOM_HEAD,
    ATOM_HEADER,
    ATOM_HTML,
    ATOM_LI,
    ATOM_LINK,
    ATOM_MAIN,
    ATOM_META,
    ATOM_NAV,
    ATOM_NOSCRIPT,
    ATOM_OL,
    ATOM_P,
    ATOM_PRE,
    ATOM_SCRIPT,
    ATOM_SECTION,
    ATOM_STRONG,
    ATOM_STYLE,
    ATOM_TEMPLATE,
    ATOM_TITLE,
    ATOM_UL,
    AtomId,
    is_ascii_ws,
)
from aga_dom import DomDocument, NODE_ELEMENT, NODE_TEXT
from .stylesheet import (
    ALIGN_CENTER,
    ALIGN_END,
    ALIGN_START,
    ALIGN_STRETCH,
    CssDeclaration,
    CssLength,
    CssSelector,
    DISPLAY_BLOCK,
    DISPLAY_FLEX,
    DISPLAY_INLINE,
    DISPLAY_NONE,
    FLEX_DIR_COLUMN,
    FLEX_DIR_ROW,
    JUSTIFY_CENTER,
    JUSTIFY_END,
    JUSTIFY_SPACE_BETWEEN,
    JUSTIFY_START,
    LEN_AUTO,
    LEN_PX,
    SEL_COMB_CHILD,
    SimpleSelector,
    Stylesheet,
    pack_rgba,
)
from .tokenizer import (
    parse_css_color,
    parse_css_float,
    parse_css_length,
    parse_declarations_into,
)


struct ComputedStyle(Copyable, Movable):
    var display: UInt8
    var flex_direction: UInt8
    var justify_content: UInt8
    var align_items: UInt8
    var font_bold: Bool
    var flex_grow: Float32
    var gap: Float32
    var width: CssLength
    var height: CssLength
    var margin_top: Float32
    var margin_right: Float32
    var margin_bottom: Float32
    var margin_left: Float32
    var padding_top: Float32
    var padding_right: Float32
    var padding_bottom: Float32
    var padding_left: Float32
    var border_width: Float32
    var border_radius: Float32
    var bg_rgba: UInt32
    var border_rgba: UInt32
    var color_rgba: UInt32
    var font_size: Float32
    var line_height: Float32

    def __init__(out self):
        self.display = DISPLAY_INLINE
        self.flex_direction = FLEX_DIR_ROW
        self.justify_content = JUSTIFY_START
        self.align_items = ALIGN_STRETCH
        self.font_bold = False
        self.flex_grow = 0.0
        self.gap = 0.0
        self.width = CssLength(0.0, LEN_AUTO)
        self.height = CssLength(0.0, LEN_AUTO)
        self.margin_top = 0.0
        self.margin_right = 0.0
        self.margin_bottom = 0.0
        self.margin_left = 0.0
        self.padding_top = 0.0
        self.padding_right = 0.0
        self.padding_bottom = 0.0
        self.padding_left = 0.0
        self.border_width = 0.0
        self.border_radius = 0.0
        self.bg_rgba = pack_rgba(0, 0, 0, 0)
        self.border_rgba = pack_rgba(0, 0, 0, 0)
        self.color_rgba = pack_rgba(226, 232, 240, 255)
        self.font_size = 16.0
        self.line_height = 24.0


struct ComputedStyleTable(Copyable, Movable):
    """Flat table of ComputedStyle aligned 1:1 with DomDocument node indices."""

    var styles: List[ComputedStyle]

    def __init__(out self):
        self.styles = List[ComputedStyle]()

    def __init__(out self, *, copy: Self):
        self.styles = copy.styles.copy()

    def __init__(out self, *, deinit move: Self):
        self.styles = move.styles^

    @always_inline
    def count(self) -> Int:
        return len(self.styles)


def _apply_ua_defaults(tag: AtomId, mut st: ComputedStyle):
    if (
        tag == ATOM_HEAD
        or tag == ATOM_TITLE
        or tag == ATOM_META
        or tag == ATOM_LINK
        or tag == ATOM_STYLE
        or tag == ATOM_SCRIPT
        or tag == ATOM_NOSCRIPT
        or tag == ATOM_TEMPLATE
    ):
        st.display = DISPLAY_NONE
        return

    if (
        tag == ATOM_HTML
        or tag == ATOM_BODY
        or tag == ATOM_DIV
        or tag == ATOM_MAIN
        or tag == ATOM_HEADER
        or tag == ATOM_NAV
        or tag == ATOM_SECTION
        or tag == ATOM_ARTICLE
        or tag == ATOM_FOOTER
        or tag == ATOM_ASIDE
        or tag == ATOM_FORM
        or tag == ATOM_UL
        or tag == ATOM_OL
        or tag == ATOM_LI
        or tag == ATOM_PRE
    ):
        st.display = DISPLAY_BLOCK
    elif tag == ATOM_P:
        st.display = DISPLAY_BLOCK
        st.margin_top = 8.0
        st.margin_bottom = 8.0
    elif tag == ATOM_H1:
        st.display = DISPLAY_BLOCK
        st.font_size = 32.0
        st.line_height = 40.0
        st.font_bold = True
        st.margin_top = 12.0
        st.margin_bottom = 12.0
    elif tag == ATOM_H2:
        st.display = DISPLAY_BLOCK
        st.font_size = 24.0
        st.line_height = 32.0
        st.font_bold = True
        st.margin_top = 10.0
        st.margin_bottom = 10.0
    elif tag == ATOM_H3 or tag == ATOM_H4 or tag == ATOM_H5 or tag == ATOM_H6:
        st.display = DISPLAY_BLOCK
        st.font_size = 18.0
        st.line_height = 26.0
        st.font_bold = True
        st.margin_top = 8.0
        st.margin_bottom = 8.0
    elif tag == ATOM_A:
        st.color_rgba = pack_rgba(56, 189, 248, 255)
    elif tag == ATOM_BUTTON:
        st.display = DISPLAY_INLINE
        st.padding_top = 8.0
        st.padding_bottom = 8.0
        st.padding_left = 14.0
        st.padding_right = 14.0
        st.border_radius = 6.0
        st.bg_rgba = pack_rgba(16, 185, 129, 255)
        st.color_rgba = pack_rgba(10, 14, 20, 255)
    elif tag == ATOM_STRONG:
        st.font_bold = True

    if tag == ATOM_BODY:
        st.bg_rgba = pack_rgba(15, 23, 42, 255)
        st.color_rgba = pack_rgba(241, 245, 249, 255)
        st.padding_top = 24.0
        st.padding_right = 24.0
        st.padding_bottom = 24.0
        st.padding_left = 24.0


def _parse_four_sides(val: String) -> Tuple[Float32, Float32, Float32, Float32]:
    var parts = List[Float32]()
    var b = val.as_bytes()
    var n = len(b)
    var i = 0
    while i < n:
        while i < n and is_ascii_ws(b[i]):
            i += 1
        var s = i
        while i < n and not is_ascii_ws(b[i]):
            i += 1
        if i > s:
            var l = parse_css_length(String(val[byte=s:i]))
            parts.append(l.value)
    if len(parts) == 1:
        var v = parts[0]
        return Tuple[Float32, Float32, Float32, Float32](v, v, v, v)
    if len(parts) == 2:
        return Tuple[Float32, Float32, Float32, Float32](parts[0], parts[1], parts[0], parts[1])
    if len(parts) == 3:
        return Tuple[Float32, Float32, Float32, Float32](parts[0], parts[1], parts[2], parts[1])
    if len(parts) >= 4:
        return Tuple[Float32, Float32, Float32, Float32](parts[0], parts[1], parts[2], parts[3])
    return Tuple[Float32, Float32, Float32, Float32](0.0, 0.0, 0.0, 0.0)


def _apply_declaration(decl: CssDeclaration, mut st: ComputedStyle):
    var p = decl.property
    var v = decl.value
    if p == "display":
        if v == "none":
            st.display = DISPLAY_NONE
        elif v == "block":
            st.display = DISPLAY_BLOCK
        elif v == "flex":
            st.display = DISPLAY_FLEX
        elif v == "inline" or v == "inline-block":
            st.display = DISPLAY_INLINE
    elif p == "flex-direction":
        st.flex_direction = FLEX_DIR_COLUMN if v == "column" else FLEX_DIR_ROW
    elif p == "justify-content":
        if v == "center":
            st.justify_content = JUSTIFY_CENTER
        elif v == "flex-end" or v == "end":
            st.justify_content = JUSTIFY_END
        elif v == "space-between":
            st.justify_content = JUSTIFY_SPACE_BETWEEN
        else:
            st.justify_content = JUSTIFY_START
    elif p == "align-items":
        if v == "center":
            st.align_items = ALIGN_CENTER
        elif v == "flex-start" or v == "start":
            st.align_items = ALIGN_START
        elif v == "flex-end" or v == "end":
            st.align_items = ALIGN_END
        else:
            st.align_items = ALIGN_STRETCH
    elif p == "flex-grow" or p == "flex":
        var f = parse_css_float(v)
        if f[0]:
            st.flex_grow = f[1]
    elif p == "gap":
        st.gap = parse_css_length(v).value
    elif p == "width":
        st.width = parse_css_length(v)
    elif p == "height":
        st.height = parse_css_length(v)
    elif p == "margin":
        var sides = _parse_four_sides(v)
        st.margin_top = sides[0]
        st.margin_right = sides[1]
        st.margin_bottom = sides[2]
        st.margin_left = sides[3]
    elif p == "margin-top":
        st.margin_top = parse_css_length(v).value
    elif p == "margin-right":
        st.margin_right = parse_css_length(v).value
    elif p == "margin-bottom":
        st.margin_bottom = parse_css_length(v).value
    elif p == "margin-left":
        st.margin_left = parse_css_length(v).value
    elif p == "padding":
        var sides = _parse_four_sides(v)
        st.padding_top = sides[0]
        st.padding_right = sides[1]
        st.padding_bottom = sides[2]
        st.padding_left = sides[3]
    elif p == "padding-top":
        st.padding_top = parse_css_length(v).value
    elif p == "padding-right":
        st.padding_right = parse_css_length(v).value
    elif p == "padding-bottom":
        st.padding_bottom = parse_css_length(v).value
    elif p == "padding-left":
        st.padding_left = parse_css_length(v).value
    elif p == "background-color" or p == "background":
        var col = parse_css_color(v)
        if col[0]:
            st.bg_rgba = col[1]
    elif p == "color":
        var col = parse_css_color(v)
        if col[0]:
            st.color_rgba = col[1]
    elif p == "border-color":
        var col = parse_css_color(v)
        if col[0]:
            st.border_rgba = col[1]
    elif p == "border-width":
        st.border_width = parse_css_length(v).value
    elif p == "border":
        # Parse simple shorthand `1px solid #334155`
        var b = v.as_bytes()
        var i = 0
        while i < len(b):
            while i < len(b) and is_ascii_ws(b[i]):
                i += 1
            var s = i
            while i < len(b) and not is_ascii_ws(b[i]):
                i += 1
            if i > s:
                var tok = String(v[byte=s:i])
                var col = parse_css_color(tok)
                if col[0]:
                    st.border_rgba = col[1]
                elif tok.endswith("px"):
                    st.border_width = parse_css_length(tok).value
    elif p == "border-radius":
        st.border_radius = parse_css_length(v).value
    elif p == "font-size":
        var l = parse_css_length(v)
        if l.value > 0.0:
            st.font_size = l.value
            st.line_height = l.value * 1.4
    elif p == "line-height":
        var l = parse_css_length(v)
        if l.value > 0.0:
            st.line_height = l.value if l.value >= 8.0 else st.font_size * l.value
    elif p == "font-weight":
        st.font_bold = v == "bold" or v == "600" or v == "700" or v == "800"


def _matches_simple(doc: DomDocument, node_idx: Int, part: SimpleSelector) -> Bool:
    if node_idx <= 0 or doc.kind[node_idx] != NODE_ELEMENT:
        return False
    if part.tag.byte_length() > 0:
        if doc.tag_name(node_idx) != part.tag:
            return False
    if part.id_val.byte_length() > 0:
        var nid = doc.interner.resolve(doc.id_atom[node_idx])
        if nid != part.id_val:
            return False
    if part.class_name.byte_length() > 0:
        if not doc.has_class(node_idx, part.class_name):
            return False
    return True


def _matches_selector(doc: DomDocument, node_idx: Int, sel: CssSelector) -> Bool:
    var plen = len(sel.parts)
    if plen == 0:
        return False
    if not _matches_simple(doc, node_idx, sel.parts[plen - 1]):
        return False
    var cur_node = node_idx
    var part_idx = plen - 1
    while part_idx > 0:
        var comb = sel.parts[part_idx].combinator
        var prev_part = sel.parts[part_idx - 1].copy()
        if comb == SEL_COMB_CHILD:
            var p = Int(doc.parent[cur_node])
            if not _matches_simple(doc, p, prev_part):
                return False
            cur_node = p
        else:
            var p = Int(doc.parent[cur_node])
            var found = False
            while p > 0:
                if _matches_simple(doc, p, prev_part):
                    cur_node = p
                    found = True
                    break
                p = Int(doc.parent[p])
            if not found:
                return False
        part_idx -= 1
    return True


def compute_styles(doc: DomDocument, sheet: Stylesheet) -> ComputedStyleTable:
    """Computes cascaded and inherited styles for every node in `doc`."""
    var table = ComputedStyleTable()
    var n = doc.node_count()
    table.styles.reserve(n)

    var inline_decls = List[CssDeclaration]()
    var matched_keys = List[UInt64]()
    var matched_rules = List[Int32]()

    for i in range(n):
        var st = ComputedStyle()
        var parent_idx = Int(doc.parent[i])
        if parent_idx >= 0 and parent_idx < len(table.styles):
            var pst = table.styles[parent_idx].copy()
            # Inherited properties
            st.color_rgba = pst.color_rgba
            st.font_size = pst.font_size
            st.line_height = pst.line_height
            st.font_bold = pst.font_bold

        var k = doc.kind[i]
        if k == NODE_TEXT:
            st.display = DISPLAY_INLINE
            table.styles.append(st^)
            continue

        if k != NODE_ELEMENT:
            st.display = DISPLAY_BLOCK
            table.styles.append(st^)
            continue

        _apply_ua_defaults(doc.tag_atom[i], st)

        # Gather candidate rules from buckets matching this element's id/class/tag + universal.
        matched_keys.clear()
        matched_rules.clear()

        if doc.id_atom[i] != 0:
            for bi in range(len(sheet.id_rule_indices)):
                var ridx = Int(sheet.id_rule_indices[bi])
                if _matches_selector(doc, i, sheet.rules[ridx].selector):
                    var sort_key = (UInt64(sheet.rules[ridx].selector.specificity) << 32) | UInt64(sheet.rules[ridx].order)
                    matched_keys.append(sort_key)
                    matched_rules.append(Int32(ridx))

        if doc.class_len[i] > 0:
            for bi in range(len(sheet.class_rule_indices)):
                var ridx = Int(sheet.class_rule_indices[bi])
                if _matches_selector(doc, i, sheet.rules[ridx].selector):
                    var sort_key = (UInt64(sheet.rules[ridx].selector.specificity) << 32) | UInt64(sheet.rules[ridx].order)
                    matched_keys.append(sort_key)
                    matched_rules.append(Int32(ridx))

        for bi in range(len(sheet.tag_rule_indices)):
            var ridx = Int(sheet.tag_rule_indices[bi])
            if _matches_selector(doc, i, sheet.rules[ridx].selector):
                var sort_key = (UInt64(sheet.rules[ridx].selector.specificity) << 32) | UInt64(sheet.rules[ridx].order)
                matched_keys.append(sort_key)
                matched_rules.append(Int32(ridx))

        for bi in range(len(sheet.universal_rule_indices)):
            var ridx = Int(sheet.universal_rule_indices[bi])
            if _matches_selector(doc, i, sheet.rules[ridx].selector):
                var sort_key = (UInt64(sheet.rules[ridx].selector.specificity) << 32) | UInt64(sheet.rules[ridx].order)
                matched_keys.append(sort_key)
                matched_rules.append(Int32(ridx))

        # Insertion sort matched rules by (specificity, order) — tiny N per element.
        var m = len(matched_rules)
        for a in range(1, m):
            var key = matched_keys[a]
            var r = matched_rules[a]
            var b = a - 1
            while b >= 0 and matched_keys[b] > key:
                matched_keys[b + 1] = matched_keys[b]
                matched_rules[b + 1] = matched_rules[b]
                b -= 1
            matched_keys[b + 1] = key
            matched_rules[b + 1] = r

        for mi in range(m):
            var rule = sheet.rules[Int(matched_rules[mi])].copy()
            var ds = Int(rule.decl_start)
            var dl = Int(rule.decl_len)
            for di in range(ds, ds + dl):
                _apply_declaration(sheet.decls[di], st)

        # Inline `style="..."` attribute overrides stylesheet rules.
        var inline_css = doc.get_attr(i, "style")
        if inline_css.byte_length() > 0:
            inline_decls.clear()
            var ib = inline_css.as_bytes()
            var iptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(ib.unsafe_ptr()))
            _ = parse_declarations_into(iptr, 0, len(ib), inline_decls)
            keep(ib)
            for di in range(len(inline_decls)):
                _apply_declaration(inline_decls[di], st)

        table.styles.append(st^)

    return table^
