"""SoA Block, Inline Text-Wrap, and Flexbox Layout Engine emitting 64B DisplayLists."""

from aga_core import is_ascii_ws
from aga_css import (
    ComputedStyle,
    ComputedStyleTable,
    DISPLAY_FLEX,
    DISPLAY_INLINE,
    DISPLAY_NONE,
    FLEX_DIR_COLUMN,
    FLEX_DIR_ROW,
    JUSTIFY_CENTER,
    JUSTIFY_END,
    JUSTIFY_SPACE_BETWEEN,
)
from aga_dom import DomDocument, NODE_ELEMENT, NODE_TEXT
from .display_list import DisplayList

comptime MAX_LAYOUT_DEPTH: Int = 256


struct LayoutBox(Copyable, Movable):
    var node_idx: Int32
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32
    var content_x: Float32
    var content_y: Float32
    var content_w: Float32
    var content_h: Float32
    var first_child: Int32
    var next_sibling: Int32

    def __init__(out self, node_idx: Int32 = -1):
        self.node_idx = node_idx
        self.x = 0.0
        self.y = 0.0
        self.w = 0.0
        self.h = 0.0
        self.content_x = 0.0
        self.content_y = 0.0
        self.content_w = 0.0
        self.content_h = 0.0
        self.first_child = -1
        self.next_sibling = -1


struct TextLine(Copyable, Movable):
    var text: String
    var x: Float32
    var y: Float32
    var font_size: Float32
    var rgba: UInt32
    var bold: Bool
    var node_idx: Int32

    def __init__(
        out self, text: String, x: Float32, y: Float32, font_size: Float32, rgba: UInt32, bold: Bool, node_idx: Int32
    ):
        self.text = text
        self.x = x
        self.y = y
        self.font_size = font_size
        self.rgba = rgba
        self.bold = bold
        self.node_idx = node_idx


struct LayoutTree(Copyable, Movable):
    """Flat layout box table and wrapped text runs produced by `compute_layout`."""

    var viewport_w: Int
    var viewport_h: Int
    var boxes: List[LayoutBox]
    var text_lines: List[TextLine]

    def __init__(out self, viewport_w: Int, viewport_h: Int):
        self.viewport_w = viewport_w
        self.viewport_h = viewport_h
        self.boxes = List[LayoutBox]()
        self.text_lines = List[TextLine]()

    def __init__(out self, *, copy: Self):
        self.viewport_w = copy.viewport_w
        self.viewport_h = copy.viewport_h
        self.boxes = copy.boxes.copy()
        self.text_lines = copy.text_lines.copy()

    def __init__(out self, *, deinit move: Self):
        self.viewport_w = move.viewport_w
        self.viewport_h = move.viewport_h
        self.boxes = move.boxes^
        self.text_lines = move.text_lines^

    @always_inline
    def box_count(self) -> Int:
        return len(self.boxes)

    def content_height(self) -> Float32:
        var max_y: Float32 = 0.0
        for i in range(len(self.boxes)):
            var bottom = self.boxes[i].y + self.boxes[i].h
            if bottom > max_y:
                max_y = bottom
        return max_y


@always_inline
def char_advance(font_size: Float32) -> Float32:
    var scale = Int(font_size / 8.0)
    if scale < 1:
        scale = 1
    return Float32(6 * scale)


def _collapse_ws(raw: String) -> String:
    var b = raw.as_bytes()
    var out = String()
    var prev_ws = True
    for i in range(len(b)):
        if is_ascii_ws(b[i]):
            if not prev_ws:
                out += " "
                prev_ws = True
        else:
            out += chr(Int(b[i]))
            prev_ws = False
    var ob = out.as_bytes()
    if len(ob) > 0 and ob[len(ob) - 1] == 32:
        return String(out[byte = 0 : len(ob) - 1])
    return out^


def _wrap_text(
    text: String,
    origin_x: Float32,
    origin_y: Float32,
    max_w: Float32,
    st: ComputedStyle,
    node_idx: Int32,
    mut out_lines: List[TextLine],
) -> Float32:
    """Deterministic word wrapper emitting TextLine items; returns consumed height."""
    var clean = _collapse_ws(text)
    if clean.byte_length() == 0:
        return 0.0
    var adv = char_advance(st.font_size)
    var max_chars = Int(max_w / adv) if max_w > adv else 1
    if max_chars < 1:
        max_chars = 1

    var b = clean.as_bytes()
    var n = len(b)
    var cur_line = String()
    var cur_len = 0
    var y = origin_y
    var line_h = st.line_height if st.line_height >= st.font_size else st.font_size * 1.4
    var lines_emitted = 0

    var i = 0
    while i < n:
        while i < n and b[i] == 32:
            i += 1
        var ws = i
        while i < n and b[i] != 32:
            i += 1
        var wlen = i - ws
        if wlen == 0:
            break
        var word = String(clean[byte=ws:i])
        var need = wlen if cur_len == 0 else cur_len + 1 + wlen
        if need <= max_chars or cur_len == 0:
            if cur_len > 0:
                cur_line += " "
                cur_len += 1
            cur_line += word
            cur_len += wlen
        else:
            out_lines.append(TextLine(cur_line, origin_x, y, st.font_size, st.color_rgba, st.font_bold, node_idx))
            y += line_h
            lines_emitted += 1
            cur_line = word
            cur_len = wlen

    if cur_len > 0:
        out_lines.append(TextLine(cur_line, origin_x, y, st.font_size, st.color_rgba, st.font_bold, node_idx))
        lines_emitted += 1

    return Float32(lines_emitted) * line_h


def _shift_subtree(
    mut tree: LayoutTree, box_idx: Int, first_text_idx: Int, dx: Float32, dy: Float32
):
    if dx == 0.0 and dy == 0.0:
        return
    var stack = List[Int32]()
    stack.append(Int32(box_idx))
    while len(stack) > 0:
        var bi = Int(stack.pop())
        tree.boxes[bi].x += dx
        tree.boxes[bi].y += dy
        tree.boxes[bi].content_x += dx
        tree.boxes[bi].content_y += dy
        var ch = tree.boxes[bi].first_child
        while ch != -1:
            stack.append(ch)
            ch = tree.boxes[Int(ch)].next_sibling
    for ti in range(first_text_idx, len(tree.text_lines)):
        tree.text_lines[ti].x += dx
        tree.text_lines[ti].y += dy


def _layout_node(
    doc: DomDocument,
    styles: ComputedStyleTable,
    node_idx: Int,
    avail_x: Float32,
    avail_y: Float32,
    avail_w: Float32,
    vw: Float32,
    vh: Float32,
    depth: Int,
    mut tree: LayoutTree,
) -> Int32:
    if depth >= MAX_LAYOUT_DEPTH or node_idx < 0 or node_idx >= doc.node_count():
        return -1
    var st = styles.styles[node_idx].copy()
    if st.display == DISPLAY_NONE:
        return -1

    var k = doc.kind[node_idx]
    if k == NODE_TEXT:
        var txt = doc.node_text(node_idx)
        var th = _wrap_text(txt, avail_x, avail_y, avail_w, st, Int32(node_idx), tree.text_lines)
        if th <= 0.0:
            return -1
        var bidx = Int32(len(tree.boxes))
        var b = LayoutBox(Int32(node_idx))
        b.x = avail_x
        b.y = avail_y
        b.w = avail_w
        b.h = th
        b.content_x = avail_x
        b.content_y = avail_y
        b.content_w = avail_w
        b.content_h = th
        tree.boxes.append(b^)
        return bidx

    var box_idx = Int32(len(tree.boxes))
    var box = LayoutBox(Int32(node_idx))
    var pad_x = st.padding_left + st.padding_right + st.border_width * 2.0
    var pad_y = st.padding_top + st.padding_bottom + st.border_width * 2.0

    var outer_w = avail_w - st.margin_left - st.margin_right
    if not st.width.is_auto():
        outer_w = st.width.resolve(avail_w, st.font_size, vw, vh)
    if outer_w < 0.0:
        outer_w = 0.0

    box.x = avail_x + st.margin_left
    box.y = avail_y + st.margin_top
    box.w = outer_w
    var bx_cx = box.x + st.border_width + st.padding_left
    var bx_cy = box.y + st.border_width + st.padding_top
    var bx_cw = outer_w - pad_x if outer_w > pad_x else Float32(0.0)
    box.content_x = bx_cx
    box.content_y = bx_cy
    box.content_w = bx_cw
    tree.boxes.append(box^)

    # Collect visible children.
    var dom_children = List[Int32]()
    var ch = doc.first_child[node_idx]
    while ch != -1:
        var ci = Int(ch)
        if styles.styles[ci].display != DISPLAY_NONE:
            if doc.kind[ci] == NODE_TEXT:
                var trimmed = _collapse_ws(doc.node_text(ci))
                if trimmed.byte_length() > 0:
                    dom_children.append(ch)
            elif doc.kind[ci] == NODE_ELEMENT:
                dom_children.append(ch)
        ch = doc.next_sibling[ci]

    var content_h: Float32
    var last_child_box: Int32 = -1

    if st.display == DISPLAY_FLEX and st.flex_direction == FLEX_DIR_ROW and len(dom_children) > 0:
        var n_items = len(dom_children)
        var total_gap = st.gap * Float32(n_items - 1) if n_items > 1 else Float32(0.0)
        var free_w = bx_cw - total_gap if bx_cw > total_gap else Float32(0.0)
        var fixed_sum: Float32 = 0.0
        var grow_sum: Float32 = 0.0
        var auto_count = 0

        for ci_idx in range(n_items):
            var cnode = Int(dom_children[ci_idx])
            var cst = styles.styles[cnode].copy()
            if not cst.width.is_auto():
                fixed_sum += cst.width.resolve(bx_cw, cst.font_size, vw, vh) + cst.margin_left + cst.margin_right
            elif cst.flex_grow > 0.0:
                grow_sum += cst.flex_grow
            else:
                auto_count += 1

        var rem_w = free_w - fixed_sum if free_w > fixed_sum else Float32(0.0)
        var child_boxes = List[Int32]()
        var child_text_starts = List[Int]()
        var cur_x = bx_cx
        var max_row_h: Float32 = 0.0

        for ci_idx in range(n_items):
            var cnode = Int(dom_children[ci_idx])
            var cst = styles.styles[cnode].copy()
            var item_w: Float32
            if not cst.width.is_auto():
                item_w = cst.width.resolve(bx_cw, cst.font_size, vw, vh) + cst.margin_left + cst.margin_right
            elif grow_sum > 0.0 and cst.flex_grow > 0.0:
                item_w = rem_w * (cst.flex_grow / grow_sum)
            elif auto_count > 0:
                item_w = rem_w / Float32(auto_count)
            else:
                item_w = free_w / Float32(n_items)

            var t_start = len(tree.text_lines)
            var cbox = _layout_node(
                doc, styles, cnode, cur_x, bx_cy, item_w, vw, vh, depth + 1, tree
            )
            if cbox >= 0:
                if tree.boxes[Int(box_idx)].first_child == -1:
                    tree.boxes[Int(box_idx)].first_child = cbox
                else:
                    tree.boxes[Int(last_child_box)].next_sibling = cbox
                last_child_box = cbox
                child_boxes.append(cbox)
                child_text_starts.append(t_start)
                var ch_h = tree.boxes[Int(cbox)].h + cst.margin_top + cst.margin_bottom
                if ch_h > max_row_h:
                    max_row_h = ch_h
                cur_x += item_w + st.gap

        # Apply justify-content horizontal offset if unused space remains.
        var used_w = cur_x - bx_cx - (st.gap if len(child_boxes) > 0 else Float32(0.0))
        var extra = bx_cw - used_w if bx_cw > used_w else Float32(0.0)
        if extra > 0.5 and len(child_boxes) > 0:
            if st.justify_content == JUSTIFY_CENTER:
                for k_i in range(len(child_boxes)):
                    _shift_subtree(tree, Int(child_boxes[k_i]), child_text_starts[k_i], extra * 0.5, 0.0)
            elif st.justify_content == JUSTIFY_END:
                for k_i in range(len(child_boxes)):
                    _shift_subtree(tree, Int(child_boxes[k_i]), child_text_starts[k_i], extra, 0.0)
            elif st.justify_content == JUSTIFY_SPACE_BETWEEN and len(child_boxes) > 1:
                var step = extra / Float32(len(child_boxes) - 1)
                for k_i in range(1, len(child_boxes)):
                    _shift_subtree(tree, Int(child_boxes[k_i]), child_text_starts[k_i], step * Float32(k_i), 0.0)

        content_h = max_row_h
    else:
        # Block flow or flex-direction: column
        var cur_y = bx_cy
        var item_gap = st.gap if (st.display == DISPLAY_FLEX and st.flex_direction == FLEX_DIR_COLUMN) else Float32(0.0)
        var emitted = 0
        for ci_idx in range(len(dom_children)):
            var cnode = Int(dom_children[ci_idx])
            var cst = styles.styles[cnode].copy()
            if emitted > 0 and item_gap > 0.0:
                cur_y += item_gap
            var cbox = _layout_node(
                doc, styles, cnode, bx_cx, cur_y, bx_cw, vw, vh, depth + 1, tree
            )
            if cbox >= 0:
                if tree.boxes[Int(box_idx)].first_child == -1:
                    tree.boxes[Int(box_idx)].first_child = cbox
                else:
                    tree.boxes[Int(last_child_box)].next_sibling = cbox
                last_child_box = cbox
                cur_y = tree.boxes[Int(cbox)].y + tree.boxes[Int(cbox)].h + cst.margin_bottom
                emitted += 1
        content_h = cur_y - bx_cy

    var outer_h = content_h + pad_y
    if not st.height.is_auto():
        var explicit_h = st.height.resolve(vh, st.font_size, vw, vh)
        if explicit_h > outer_h:
            outer_h = explicit_h
    tree.boxes[Int(box_idx)].content_h = content_h
    tree.boxes[Int(box_idx)].h = outer_h
    return box_idx


def compute_layout(
    doc: DomDocument, styles: ComputedStyleTable, viewport_w: Int = 1280, viewport_h: Int = 720
) -> LayoutTree:
    """Computes SoA Block/Flex/Inline layout starting from `<body>` (or document root)."""
    var tree = LayoutTree(viewport_w, viewport_h)
    var root = doc.find_body()
    _ = _layout_node(
        doc,
        styles,
        root,
        0.0,
        0.0,
        Float32(viewport_w),
        Float32(viewport_w),
        Float32(viewport_h),
        0,
        tree,
    )
    return tree^


def build_display_list(doc: DomDocument, styles: ComputedStyleTable, tree: LayoutTree) -> DisplayList:
    """Emits a flat 64B DisplayCmd list from the computed LayoutTree."""
    var dl = DisplayList(tree.viewport_w, tree.viewport_h)

    # Paint document/body backdrop across entire viewport.
    var body_idx = doc.find_body()
    if body_idx >= 0 and body_idx < styles.count():
        var bg = styles.styles[body_idx].bg_rgba
        if (bg & 0xFF) > 0:
            dl.push_rect(0.0, 0.0, Float32(tree.viewport_w), Float32(tree.viewport_h), bg, 0.0, Int32(body_idx))

    for i in range(len(tree.boxes)):
        var b = tree.boxes[i].copy()
        var ni = Int(b.node_idx)
        if ni < 0 or ni >= styles.count():
            continue
        if doc.kind[ni] == NODE_TEXT:
            continue
        var st = styles.styles[ni].copy()
        if (st.bg_rgba & 0xFF) > 0:
            dl.push_rect(b.x, b.y, b.w, b.h, st.bg_rgba, st.border_radius, b.node_idx)
        if st.border_width > 0.0 and (st.border_rgba & 0xFF) > 0:
            dl.push_border(b.x, b.y, b.w, b.h, st.border_rgba, st.border_width, st.border_radius, b.node_idx)

    for i in range(len(tree.text_lines)):
        var tl = tree.text_lines[i].copy()
        dl.push_text(tl.x, tl.y, tl.text, tl.rgba, tl.font_size, tl.bold, tl.node_idx)

    return dl^
