"""Flat Structure-of-Arrays (SoA) DOM Document arena indexed by dense Int32 handles."""

from std.benchmark import keep
from aga_core import (
    ATOM_A,
    ATOM_BODY,
    ATOM_NONE,
    ATOM_STYLE,
    ATOM_TITLE,
    AtomId,
    StringInterner,
    ascii_tolower_byte,
    is_ascii_ws,
    slice_to_string,
)

comptime NODE_DOCUMENT: UInt8 = 0
comptime NODE_ELEMENT: UInt8 = 1
comptime NODE_TEXT: UInt8 = 2
comptime NODE_COMMENT: UInt8 = 3

comptime MAX_DOM_DEPTH: Int = 256
comptime MAX_DOM_NODES: Int = 1000000
comptime MAX_DOM_ATTRS: Int = 2000000


struct DomAttr(Copyable, Movable):
    """Compact attribute descriptor referencing text_arena byte slice."""

    var name_atom: AtomId
    var val_off: Int32
    var val_len: Int32

    def __init__(out self, name_atom: AtomId, val_off: Int32, val_len: Int32):
        self.name_atom = name_atom
        self.val_off = val_off
        self.val_len = val_len


struct DomDocument(Copyable, Movable):
    """Data-oriented SoA DOM arena with contiguous text storage and interned AtomIds."""

    var interner: StringInterner
    var kind: List[UInt8]
    var tag_atom: List[AtomId]
    var parent: List[Int32]
    var first_child: List[Int32]
    var last_child: List[Int32]
    var next_sibling: List[Int32]
    var attr_start: List[Int32]
    var attr_len: List[Int32]
    var text_off: List[Int32]
    var text_len: List[Int32]
    var id_atom: List[AtomId]
    var class_off: List[Int32]
    var class_len: List[Int32]
    var depth: List[UInt16]

    var attrs: List[DomAttr]
    var text_arena: List[UInt8]
    var truncated: Bool
    var max_depth_seen: Int

    def __init__(out self):
        self.interner = StringInterner(True)
        self.kind = List[UInt8]()
        self.tag_atom = List[AtomId]()
        self.parent = List[Int32]()
        self.first_child = List[Int32]()
        self.last_child = List[Int32]()
        self.next_sibling = List[Int32]()
        self.attr_start = List[Int32]()
        self.attr_len = List[Int32]()
        self.text_off = List[Int32]()
        self.text_len = List[Int32]()
        self.id_atom = List[AtomId]()
        self.class_off = List[Int32]()
        self.class_len = List[Int32]()
        self.depth = List[UInt16]()
        self.attrs = List[DomAttr]()
        self.text_arena = List[UInt8]()
        self.truncated = False
        self.max_depth_seen = 0
        # Node 0 is always the Document root.
        _ = self._push_node(NODE_DOCUMENT, ATOM_NONE, -1, 0)

    def __init__(out self, *, copy: Self):
        self.interner = copy.interner.copy()
        self.kind = copy.kind.copy()
        self.tag_atom = copy.tag_atom.copy()
        self.parent = copy.parent.copy()
        self.first_child = copy.first_child.copy()
        self.last_child = copy.last_child.copy()
        self.next_sibling = copy.next_sibling.copy()
        self.attr_start = copy.attr_start.copy()
        self.attr_len = copy.attr_len.copy()
        self.text_off = copy.text_off.copy()
        self.text_len = copy.text_len.copy()
        self.id_atom = copy.id_atom.copy()
        self.class_off = copy.class_off.copy()
        self.class_len = copy.class_len.copy()
        self.depth = copy.depth.copy()
        self.attrs = copy.attrs.copy()
        self.text_arena = copy.text_arena.copy()
        self.truncated = copy.truncated
        self.max_depth_seen = copy.max_depth_seen

    def __init__(out self, *, deinit move: Self):
        self.interner = move.interner^
        self.kind = move.kind^
        self.tag_atom = move.tag_atom^
        self.parent = move.parent^
        self.first_child = move.first_child^
        self.last_child = move.last_child^
        self.next_sibling = move.next_sibling^
        self.attr_start = move.attr_start^
        self.attr_len = move.attr_len^
        self.text_off = move.text_off^
        self.text_len = move.text_len^
        self.id_atom = move.id_atom^
        self.class_off = move.class_off^
        self.class_len = move.class_len^
        self.depth = move.depth^
        self.attrs = move.attrs^
        self.text_arena = move.text_arena^
        self.truncated = move.truncated
        self.max_depth_seen = move.max_depth_seen

    @always_inline
    def node_count(self) -> Int:
        return len(self.kind)

    @always_inline
    def attr_count(self) -> Int:
        return len(self.attrs)

    @always_inline
    def text_bytes(self) -> Int:
        return len(self.text_arena)

    def _push_node(mut self, node_kind: UInt8, tag: AtomId, parent_idx: Int32, d: Int) -> Int32:
        if len(self.kind) >= MAX_DOM_NODES:
            self.truncated = True
            return -1
        var idx = Int32(len(self.kind))
        self.kind.append(node_kind)
        self.tag_atom.append(tag)
        self.parent.append(parent_idx)
        self.first_child.append(-1)
        self.last_child.append(-1)
        self.next_sibling.append(-1)
        self.attr_start.append(Int32(len(self.attrs)))
        self.attr_len.append(0)
        self.text_off.append(0)
        self.text_len.append(0)
        self.id_atom.append(ATOM_NONE)
        self.class_off.append(0)
        self.class_len.append(0)
        self.depth.append(UInt16(d))
        if d > self.max_depth_seen:
            self.max_depth_seen = d

        if parent_idx >= 0:
            var p = Int(parent_idx)
            var lc = self.last_child[p]
            if lc == -1:
                self.first_child[p] = idx
                self.last_child[p] = idx
            else:
                self.next_sibling[Int(lc)] = idx
                self.last_child[p] = idx
        return idx

    def append_element(mut self, parent_idx: Int32, tag: AtomId, d: Int) -> Int32:
        return self._push_node(NODE_ELEMENT, tag, parent_idx, d)

    def append_text_slice(mut self, parent_idx: Int32, off: Int32, length: Int32, d: Int) -> Int32:
        if length <= 0:
            return -1
        var idx = self._push_node(NODE_TEXT, ATOM_NONE, parent_idx, d)
        if idx >= 0:
            self.text_off[Int(idx)] = off
            self.text_len[Int(idx)] = length
        return idx

    def arena_slice_string(self, off: Int32, length: Int32) -> String:
        var s = Int(off)
        var n = Int(length)
        if n <= 0 or s < 0 or s + n > len(self.text_arena):
            return ""
        var ptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(self.text_arena.unsafe_ptr()))
        var out = slice_to_string(ptr, s, n)
        keep(self.text_arena)
        return out^

    def node_text(self, node_idx: Int) -> String:
        if node_idx < 0 or node_idx >= len(self.kind):
            return ""
        return self.arena_slice_string(self.text_off[node_idx], self.text_len[node_idx])

    def tag_name(self, node_idx: Int) -> String:
        if node_idx < 0 or node_idx >= len(self.kind):
            return ""
        return self.interner.resolve(self.tag_atom[node_idx])

    def get_attr(self, node_idx: Int, lower_name: String) -> String:
        var atom = self.interner.lookup_lower(lower_name)
        if atom == ATOM_NONE:
            return ""
        return self.get_attr_atom(node_idx, atom)

    def get_attr_atom(self, node_idx: Int, name_atom: AtomId) -> String:
        if node_idx < 0 or node_idx >= len(self.kind):
            return ""
        var start = Int(self.attr_start[node_idx])
        var count = Int(self.attr_len[node_idx])
        for i in range(start, start + count):
            if self.attrs[i].name_atom == name_atom:
                return self.arena_slice_string(self.attrs[i].val_off, self.attrs[i].val_len)
        return ""

    def has_class(self, node_idx: Int, cls_name: String) -> Bool:
        var clen = Int(self.class_len[node_idx])
        if clen <= 0:
            return False
        var coff = Int(self.class_off[node_idx])
        var target = cls_name.as_bytes()
        var tlen = len(target)
        if tlen == 0 or tlen > clen:
            return False
        var i = 0
        while i < clen:
            while i < clen and is_ascii_ws(self.text_arena[coff + i]):
                i += 1
            var tok_s = i
            while i < clen and not is_ascii_ws(self.text_arena[coff + i]):
                i += 1
            if i - tok_s == tlen:
                var eq = True
                for k in range(tlen):
                    if self.text_arena[coff + tok_s + k] != target[k]:
                        eq = False
                        break
                if eq:
                    return True
        return False

    def collect_text_subtree(self, root_idx: Int, max_chars: Int = 4096) -> String:
        """Iterative pre-order text collection with whitespace normalization."""
        var out = String()
        var out_len = 0
        var stack = List[Int32]()
        stack.append(Int32(root_idx))
        var prev_space = True
        while len(stack) > 0 and out_len < max_chars:
            var cur = Int(stack.pop())
            if self.kind[cur] == NODE_TEXT:
                var off = Int(self.text_off[cur])
                var n = Int(self.text_len[cur])
                for i in range(n):
                    if out_len >= max_chars:
                        break
                    var b = self.text_arena[off + i]
                    if is_ascii_ws(b):
                        if not prev_space:
                            out += " "
                            out_len += 1
                            prev_space = True
                    else:
                        out += chr(Int(b))
                        out_len += 1
                        prev_space = False
            else:
                # Push children in reverse so first child pops first.
                var children = List[Int32]()
                var ch = self.first_child[cur]
                while ch != -1:
                    children.append(ch)
                    ch = self.next_sibling[Int(ch)]
                var k = len(children) - 1
                while k >= 0:
                    stack.append(children[k])
                    k -= 1
        # Trim trailing space
        var ob = out.as_bytes()
        if len(ob) > 0 and ob[len(ob) - 1] == 32:
            return String(out[byte = 0 : len(ob) - 1])
        return out^

    def extract_title(self) -> String:
        for i in range(len(self.kind)):
            if self.kind[i] == NODE_ELEMENT and self.tag_atom[i] == ATOM_TITLE:
                return self.collect_text_subtree(i, 256)
        return ""

    def extract_style_blocks(self) -> String:
        var css = String()
        for i in range(len(self.kind)):
            if self.kind[i] == NODE_ELEMENT and self.tag_atom[i] == ATOM_STYLE:
                var ch = self.first_child[i]
                while ch != -1:
                    if self.kind[Int(ch)] == NODE_TEXT:
                        css += self.node_text(Int(ch)) + "\n"
                    ch = self.next_sibling[Int(ch)]
        return css^

    def find_body(self) -> Int:
        for i in range(len(self.kind)):
            if self.kind[i] == NODE_ELEMENT and self.tag_atom[i] == ATOM_BODY:
                return i
        return 0

    def query_by_tag(self, lower_tag: String) -> List[Int32]:
        var out = List[Int32]()
        var atom = self.interner.lookup_lower(lower_tag)
        if atom == ATOM_NONE:
            return out^
        for i in range(len(self.kind)):
            if self.kind[i] == NODE_ELEMENT and self.tag_atom[i] == atom:
                out.append(Int32(i))
        return out^

    def query_by_id(self, id_str: String) -> Int32:
        var idb = id_str.as_bytes()
        var atom = self.interner.lookup_bytes(
            Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(idb.unsafe_ptr())),
            0,
            len(idb),
            False,
        )
        keep(id_str)
        if atom == ATOM_NONE:
            return -1
        for i in range(len(self.kind)):
            if self.kind[i] == NODE_ELEMENT and self.id_atom[i] == atom:
                return Int32(i)
        return -1

    def count_elements(self) -> Int:
        var c = 0
        for i in range(len(self.kind)):
            if self.kind[i] == NODE_ELEMENT:
                c += 1
        return c

    def count_links(self) -> Int:
        var c = 0
        for i in range(len(self.kind)):
            if self.kind[i] == NODE_ELEMENT and self.tag_atom[i] == ATOM_A:
                c += 1
        return c
