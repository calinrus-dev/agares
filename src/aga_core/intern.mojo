"""FNV-1a open-addressed StringInterner with pre-seeded HTML5/CSS AtomIds."""

from std.benchmark import keep
from .simd_scan import (
    ascii_tolower_byte,
    fnv1a_64_bytes,
    fnv1a_64_lower_bytes,
    slice_to_lower_string,
    slice_to_string,
)

comptime AtomId = UInt32

# Pre-seeded HTML5 tag atoms (stable indices 0..43 for 1-cycle integer tag checks).
comptime ATOM_NONE: AtomId = 0
comptime ATOM_HTML: AtomId = 1
comptime ATOM_HEAD: AtomId = 2
comptime ATOM_TITLE: AtomId = 3
comptime ATOM_BODY: AtomId = 4
comptime ATOM_DIV: AtomId = 5
comptime ATOM_SPAN: AtomId = 6
comptime ATOM_P: AtomId = 7
comptime ATOM_A: AtomId = 8
comptime ATOM_H1: AtomId = 9
comptime ATOM_H2: AtomId = 10
comptime ATOM_H3: AtomId = 11
comptime ATOM_H4: AtomId = 12
comptime ATOM_H5: AtomId = 13
comptime ATOM_H6: AtomId = 14
comptime ATOM_UL: AtomId = 15
comptime ATOM_OL: AtomId = 16
comptime ATOM_LI: AtomId = 17
comptime ATOM_HEADER: AtomId = 18
comptime ATOM_NAV: AtomId = 19
comptime ATOM_MAIN: AtomId = 20
comptime ATOM_SECTION: AtomId = 21
comptime ATOM_ARTICLE: AtomId = 22
comptime ATOM_FOOTER: AtomId = 23
comptime ATOM_ASIDE: AtomId = 24
comptime ATOM_BUTTON: AtomId = 25
comptime ATOM_INPUT: AtomId = 26
comptime ATOM_IMG: AtomId = 27
comptime ATOM_STYLE: AtomId = 28
comptime ATOM_SCRIPT: AtomId = 29
comptime ATOM_META: AtomId = 30
comptime ATOM_LINK: AtomId = 31
comptime ATOM_BR: AtomId = 32
comptime ATOM_HR: AtomId = 33
comptime ATOM_FORM: AtomId = 34
comptime ATOM_LABEL: AtomId = 35
comptime ATOM_CODE: AtomId = 36
comptime ATOM_PRE: AtomId = 37
comptime ATOM_TABLE: AtomId = 38
comptime ATOM_TR: AtomId = 39
comptime ATOM_TD: AtomId = 40
comptime ATOM_TH: AtomId = 41
comptime ATOM_STRONG: AtomId = 42
comptime ATOM_EM: AtomId = 43
comptime ATOM_NOSCRIPT: AtomId = 44
comptime ATOM_TEMPLATE: AtomId = 45


@always_inline
def is_html_void_atom(atom: AtomId) -> Bool:
    return (
        atom == ATOM_META
        or atom == ATOM_LINK
        or atom == ATOM_IMG
        or atom == ATOM_INPUT
        or atom == ATOM_BR
        or atom == ATOM_HR
    )


@always_inline
def is_html_rawtext_atom(atom: AtomId) -> Bool:
    return atom == ATOM_SCRIPT or atom == ATOM_STYLE


struct StringInterner(Copyable, Movable):
    """Open-addressed FNV-1a interning table assigning dense UInt32 AtomIds."""

    var strings: List[String]
    var hashes: List[UInt64]
    var slots: List[Int32]
    var slot_mask: Int

    def __init__(out self, seed_html: Bool = True):
        self.strings = List[String]()
        self.hashes = List[UInt64]()
        self.slots = List[Int32]()
        var init_cap = 256
        self.slot_mask = init_cap - 1
        for _ in range(init_cap):
            self.slots.append(-1)
        # Slot 0 is ATOM_NONE ("")
        _ = self.intern("")
        if seed_html:
            self._seed_html_atoms()

    def __init__(out self, *, copy: Self):
        self.strings = copy.strings.copy()
        self.hashes = copy.hashes.copy()
        self.slots = copy.slots.copy()
        self.slot_mask = copy.slot_mask

    def __init__(out self, *, deinit move: Self):
        self.strings = move.strings^
        self.hashes = move.hashes^
        self.slots = move.slots^
        self.slot_mask = move.slot_mask

    def _seed_html_atoms(mut self):
        _ = self.intern("html")
        _ = self.intern("head")
        _ = self.intern("title")
        _ = self.intern("body")
        _ = self.intern("div")
        _ = self.intern("span")
        _ = self.intern("p")
        _ = self.intern("a")
        _ = self.intern("h1")
        _ = self.intern("h2")
        _ = self.intern("h3")
        _ = self.intern("h4")
        _ = self.intern("h5")
        _ = self.intern("h6")
        _ = self.intern("ul")
        _ = self.intern("ol")
        _ = self.intern("li")
        _ = self.intern("header")
        _ = self.intern("nav")
        _ = self.intern("main")
        _ = self.intern("section")
        _ = self.intern("article")
        _ = self.intern("footer")
        _ = self.intern("aside")
        _ = self.intern("button")
        _ = self.intern("input")
        _ = self.intern("img")
        _ = self.intern("style")
        _ = self.intern("script")
        _ = self.intern("meta")
        _ = self.intern("link")
        _ = self.intern("br")
        _ = self.intern("hr")
        _ = self.intern("form")
        _ = self.intern("label")
        _ = self.intern("code")
        _ = self.intern("pre")
        _ = self.intern("table")
        _ = self.intern("tr")
        _ = self.intern("td")
        _ = self.intern("th")
        _ = self.intern("strong")
        _ = self.intern("em")
        _ = self.intern("noscript")
        _ = self.intern("template")

    def _rehash(mut self):
        var new_cap = (self.slot_mask + 1) * 2
        self.slot_mask = new_cap - 1
        var new_slots = List[Int32]()
        new_slots.reserve(new_cap)
        for _ in range(new_cap):
            new_slots.append(-1)
        for idx in range(len(self.strings)):
            var pos = Int(self.hashes[idx] & UInt64(self.slot_mask))
            while new_slots[pos] != -1:
                pos = (pos + 1) & self.slot_mask
            new_slots[pos] = Int32(idx)
        self.slots = new_slots^

    def _slice_matches_entry(
        self, idx: Int, ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, length: Int, lower: Bool
    ) -> Bool:
        var entry = self.strings[idx].as_bytes()
        if len(entry) != length:
            return False
        if lower:
            for i in range(length):
                if entry[i] != ascii_tolower_byte(ptr[unsafe_offset = start + i]):
                    return False
        else:
            for i in range(length):
                if entry[i] != ptr[unsafe_offset = start + i]:
                    return False
        return True

    def intern_bytes(
        mut self, ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, length: Int, lower: Bool = False
    ) -> AtomId:
        if length <= 0:
            return ATOM_NONE
        if len(self.strings) * 2 >= (self.slot_mask + 1):
            self._rehash()
        var h = fnv1a_64_lower_bytes(ptr, start, length) if lower else fnv1a_64_bytes(ptr, start, length)
        var pos = Int(h & UInt64(self.slot_mask))
        while True:
            var existing = self.slots[pos]
            if existing == -1:
                var new_id = len(self.strings)
                var text = slice_to_lower_string(ptr, start, length) if lower else slice_to_string(ptr, start, length)
                self.strings.append(text^)
                self.hashes.append(h)
                self.slots[pos] = Int32(new_id)
                return AtomId(new_id)
            var idx = Int(existing)
            if self.hashes[idx] == h and self._slice_matches_entry(idx, ptr, start, length, lower):
                return AtomId(idx)
            pos = (pos + 1) & self.slot_mask

    def lookup_bytes(
        self, ptr: Pointer[UInt8, ImmutAnyOrigin], start: Int, length: Int, lower: Bool = False
    ) -> AtomId:
        if length <= 0:
            return ATOM_NONE
        var h = fnv1a_64_lower_bytes(ptr, start, length) if lower else fnv1a_64_bytes(ptr, start, length)
        var pos = Int(h & UInt64(self.slot_mask))
        while True:
            var existing = self.slots[pos]
            if existing == -1:
                return ATOM_NONE
            var idx = Int(existing)
            if self.hashes[idx] == h and self._slice_matches_entry(idx, ptr, start, length, lower):
                return AtomId(idx)
            pos = (pos + 1) & self.slot_mask

    def intern(mut self, text: String) -> AtomId:
        var b = text.as_bytes()
        if len(b) == 0:
            if len(self.strings) == 0:
                self.strings.append("")
                self.hashes.append(0)
            return ATOM_NONE
        var ptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(b.unsafe_ptr()))
        var id = self.intern_bytes(ptr, 0, len(b), False)
        keep(text)
        return id

    def intern_lower(mut self, text: String) -> AtomId:
        var b = text.as_bytes()
        if len(b) == 0:
            return ATOM_NONE
        var ptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(b.unsafe_ptr()))
        var id = self.intern_bytes(ptr, 0, len(b), True)
        keep(text)
        return id

    def lookup_lower(self, text: String) -> AtomId:
        var b = text.as_bytes()
        if len(b) == 0:
            return ATOM_NONE
        var ptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=Int(b.unsafe_ptr()))
        var id = self.lookup_bytes(ptr, 0, len(b), True)
        keep(text)
        return id

    def resolve(self, atom: AtomId) -> String:
        var idx = Int(atom)
        if idx < 0 or idx >= len(self.strings):
            return ""
        return self.strings[idx]

    @always_inline
    def count(self) -> Int:
        return len(self.strings)
