"""Token-budgeted Semantic/Accessibility Tree extractor for local AI & Modular MAX."""

from aga_core import (
    ATOM_A,
    ATOM_ARTICLE,
    ATOM_BUTTON,
    ATOM_H1,
    ATOM_H2,
    ATOM_H3,
    ATOM_H4,
    ATOM_H5,
    ATOM_H6,
    ATOM_HEAD,
    ATOM_IMG,
    ATOM_INPUT,
    ATOM_LI,
    ATOM_MAIN,
    ATOM_NAV,
    ATOM_NOSCRIPT,
    ATOM_P,
    ATOM_SCRIPT,
    ATOM_STYLE,
    ATOM_TEMPLATE,
    AtomId,
)
from .tree import DomDocument, NODE_ELEMENT, NODE_TEXT

comptime ROLE_HEADING: UInt8 = 1
comptime ROLE_LINK: UInt8 = 2
comptime ROLE_BUTTON: UInt8 = 3
comptime ROLE_INPUT: UInt8 = 4
comptime ROLE_PARAGRAPH: UInt8 = 5
comptime ROLE_LIST_ITEM: UInt8 = 6
comptime ROLE_IMAGE: UInt8 = 7
comptime ROLE_LANDMARK: UInt8 = 8
comptime ROLE_TEXT: UInt8 = 9


def semantic_role_name(role: UInt8) -> String:
    if role == ROLE_HEADING:
        return "heading"
    if role == ROLE_LINK:
        return "link"
    if role == ROLE_BUTTON:
        return "button"
    if role == ROLE_INPUT:
        return "input"
    if role == ROLE_PARAGRAPH:
        return "paragraph"
    if role == ROLE_LIST_ITEM:
        return "list_item"
    if role == ROLE_IMAGE:
        return "image"
    if role == ROLE_LANDMARK:
        return "landmark"
    return "text"


struct SemanticNode(Copyable, Movable):
    var role: UInt8
    var level: UInt8
    var dom_node: Int32
    var text: String
    var href: String

    def __init__(out self, role: UInt8, level: UInt8, dom_node: Int32, text: String, href: String = ""):
        self.role = role
        self.level = level
        self.dom_node = dom_node
        self.text = text
        self.href = href


struct SemanticTree(Copyable, Movable):
    """Compact AI-ready projection of DomDocument stripping script/style noise."""

    var title: String
    var nodes: List[SemanticNode]
    var estimated_tokens: Int
    var budget_truncated: Bool

    def __init__(out self):
        self.title = ""
        self.nodes = List[SemanticNode]()
        self.estimated_tokens = 0
        self.budget_truncated = False

    def __init__(out self, *, copy: Self):
        self.title = copy.title
        self.nodes = copy.nodes.copy()
        self.estimated_tokens = copy.estimated_tokens
        self.budget_truncated = copy.budget_truncated

    def __init__(out self, *, deinit move: Self):
        self.title = move.title^
        self.nodes = move.nodes^
        self.estimated_tokens = move.estimated_tokens
        self.budget_truncated = move.budget_truncated

    def format_compact(self) -> String:
        var out = String()
        if self.title.byte_length() > 0:
            out += "# TITLE: " + self.title + "\n"
        for i in range(len(self.nodes)):
            var n = self.nodes[i].copy()
            out += "[" + semantic_role_name(n.role)
            if n.level > 0:
                out += ":" + String(n.level)
            out += " #" + String(n.dom_node) + "] " + n.text
            if n.href.byte_length() > 0:
                out += " (" + n.href + ")"
            out += "\n"
        if self.budget_truncated:
            out += "... [truncated to token budget]\n"
        return out^


@always_inline
def _is_skipped_subtree(tag: AtomId) -> Bool:
    return (
        tag == ATOM_SCRIPT
        or tag == ATOM_STYLE
        or tag == ATOM_NOSCRIPT
        or tag == ATOM_TEMPLATE
        or tag == ATOM_HEAD
    )


@always_inline
def _heading_level(tag: AtomId) -> UInt8:
    if tag == ATOM_H1:
        return 1
    if tag == ATOM_H2:
        return 2
    if tag == ATOM_H3:
        return 3
    if tag == ATOM_H4:
        return 4
    if tag == ATOM_H5:
        return 5
    if tag == ATOM_H6:
        return 6
    return 0


def _approx_tokens(text: String) -> Int:
    var n = text.byte_length()
    return (n + 3) // 4 + 2


def extract_semantic_tree(doc: DomDocument, token_budget: Int = 1024) -> SemanticTree:
    """Projects SoA DomDocument into a token-budgeted SemanticTree without recursion."""
    var tree = SemanticTree()
    tree.title = doc.extract_title()
    var budget = token_budget if token_budget > 0 else 1024
    if tree.title.byte_length() > 0:
        tree.estimated_tokens += _approx_tokens(tree.title)

    var stack = List[Int32]()
    stack.append(Int32(doc.find_body()))

    while len(stack) > 0:
        var cur = Int(stack.pop())
        if cur < 0 or cur >= doc.node_count():
            continue
        var k = doc.kind[cur]
        if k == NODE_ELEMENT:
            var tag = doc.tag_atom[cur]
            if _is_skipped_subtree(tag):
                continue

            var h_lvl = _heading_level(tag)
            var emitted = False
            if h_lvl > 0:
                var txt = doc.collect_text_subtree(cur, 512)
                if txt.byte_length() > 0:
                    var cost = _approx_tokens(txt)
                    if tree.estimated_tokens + cost > budget:
                        tree.budget_truncated = True
                        break
                    tree.nodes.append(SemanticNode(ROLE_HEADING, h_lvl, Int32(cur), txt))
                    tree.estimated_tokens += cost
                    emitted = True
            elif tag == ATOM_A:
                var txt = doc.collect_text_subtree(cur, 256)
                var href = doc.get_attr(cur, "href")
                if txt.byte_length() > 0 or href.byte_length() > 0:
                    var cost = _approx_tokens(txt) + _approx_tokens(href)
                    if tree.estimated_tokens + cost > budget:
                        tree.budget_truncated = True
                        break
                    tree.nodes.append(SemanticNode(ROLE_LINK, 0, Int32(cur), txt, href))
                    tree.estimated_tokens += cost
                    emitted = True
            elif tag == ATOM_BUTTON:
                var txt = doc.collect_text_subtree(cur, 128)
                if txt.byte_length() > 0:
                    var cost = _approx_tokens(txt)
                    if tree.estimated_tokens + cost > budget:
                        tree.budget_truncated = True
                        break
                    tree.nodes.append(SemanticNode(ROLE_BUTTON, 0, Int32(cur), txt))
                    tree.estimated_tokens += cost
                    emitted = True
            elif tag == ATOM_INPUT:
                var label = doc.get_attr(cur, "placeholder")
                if label.byte_length() == 0:
                    label = doc.get_attr(cur, "name")
                if label.byte_length() == 0:
                    label = doc.get_attr(cur, "type")
                var cost = _approx_tokens(label)
                if tree.estimated_tokens + cost > budget:
                    tree.budget_truncated = True
                    break
                tree.nodes.append(SemanticNode(ROLE_INPUT, 0, Int32(cur), label))
                tree.estimated_tokens += cost
                emitted = True
            elif tag == ATOM_IMG:
                var alt = doc.get_attr(cur, "alt")
                var src = doc.get_attr(cur, "src")
                if alt.byte_length() > 0 or src.byte_length() > 0:
                    var cost = _approx_tokens(alt) + _approx_tokens(src)
                    if tree.estimated_tokens + cost > budget:
                        tree.budget_truncated = True
                        break
                    tree.nodes.append(SemanticNode(ROLE_IMAGE, 0, Int32(cur), alt, src))
                    tree.estimated_tokens += cost
                    emitted = True
            elif tag == ATOM_P or tag == ATOM_LI:
                var txt = doc.collect_text_subtree(cur, 1024)
                if txt.byte_length() > 0:
                    var cost = _approx_tokens(txt)
                    if tree.estimated_tokens + cost > budget:
                        tree.budget_truncated = True
                        break
                    var role = ROLE_PARAGRAPH if tag == ATOM_P else ROLE_LIST_ITEM
                    tree.nodes.append(SemanticNode(role, 0, Int32(cur), txt))
                    tree.estimated_tokens += cost
                    emitted = True
            elif tag == ATOM_NAV or tag == ATOM_MAIN or tag == ATOM_ARTICLE:
                var name = doc.interner.resolve(tag)
                if tree.estimated_tokens + 3 <= budget:
                    tree.nodes.append(SemanticNode(ROLE_LANDMARK, 0, Int32(cur), name))
                    tree.estimated_tokens += 3

            if not emitted:
                var children = List[Int32]()
                var ch = doc.first_child[cur]
                while ch != -1:
                    children.append(ch)
                    ch = doc.next_sibling[Int(ch)]
                var idx = len(children) - 1
                while idx >= 0:
                    stack.append(children[idx])
                    idx -= 1

    return tree^
