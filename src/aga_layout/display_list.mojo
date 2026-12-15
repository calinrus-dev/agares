"""Cache-line aligned 64-byte DisplayCmd stream shared between CPU rasterizer and future Vulkan 1.3 GPU."""

from std.sys import size_of

comptime CMD_RECT: UInt32 = 1
comptime CMD_ROUNDED_RECT: UInt32 = 2
comptime CMD_BORDER: UInt32 = 3
comptime CMD_TEXT_RUN: UInt32 = 4
comptime CMD_CLIP_PUSH: UInt32 = 5
comptime CMD_CLIP_POP: UInt32 = 6

comptime CMD_FLAG_BOLD: UInt32 = 1


struct DisplayCmd(Copyable, Movable):
    """Exact 64-byte display command matching cache lines and GPU upload rings."""

    var kind: UInt32
    var flags: UInt32
    var x: Float32
    var y: Float32
    var w: Float32
    var h: Float32
    var rgba: UInt32
    var aux_rgba: UInt32
    var radius: Float32
    var stroke_w: Float32
    var text_off: UInt32
    var text_len: UInt32
    var font_size: Float32
    var node_idx: Int32
    var pad0: UInt32
    var pad1: UInt32

    def __init__(
        out self,
        kind: UInt32 = 0,
        x: Float32 = 0.0,
        y: Float32 = 0.0,
        w: Float32 = 0.0,
        h: Float32 = 0.0,
        rgba: UInt32 = 0,
        radius: Float32 = 0.0,
        stroke_w: Float32 = 0.0,
        text_off: UInt32 = 0,
        text_len: UInt32 = 0,
        font_size: Float32 = 16.0,
        node_idx: Int32 = -1,
        flags: UInt32 = 0,
    ):
        self.kind = kind
        self.flags = flags
        self.x = x
        self.y = y
        self.w = w
        self.h = h
        self.rgba = rgba
        self.aux_rgba = 0
        self.radius = radius
        self.stroke_w = stroke_w
        self.text_off = text_off
        self.text_len = text_len
        self.font_size = font_size
        self.node_idx = node_idx
        self.pad0 = 0
        self.pad1 = 0


comptime _ASSERT_DISPLAY_CMD_64B = size_of[DisplayCmd]() == 64


def verify_display_cmd_layout():
    comptime assert size_of[DisplayCmd]() == 64, "DisplayCmd must be exactly 64 bytes"


struct DisplayList(Copyable, Movable):
    var viewport_w: Int
    var viewport_h: Int
    var cmds: List[DisplayCmd]
    var text_buf: List[UInt8]

    def __init__(out self, viewport_w: Int, viewport_h: Int):
        verify_display_cmd_layout()
        self.viewport_w = viewport_w
        self.viewport_h = viewport_h
        self.cmds = List[DisplayCmd]()
        self.text_buf = List[UInt8]()

    def __init__(out self, *, copy: Self):
        self.viewport_w = copy.viewport_w
        self.viewport_h = copy.viewport_h
        self.cmds = copy.cmds.copy()
        self.text_buf = copy.text_buf.copy()

    def __init__(out self, *, deinit move: Self):
        self.viewport_w = move.viewport_w
        self.viewport_h = move.viewport_h
        self.cmds = move.cmds^
        self.text_buf = move.text_buf^

    def push_rect(
        mut self, x: Float32, y: Float32, w: Float32, h: Float32, rgba: UInt32, radius: Float32, node_idx: Int32
    ):
        if (rgba & 0xFF) == 0 or w <= 0.0 or h <= 0.0:
            return
        var k = CMD_ROUNDED_RECT if radius > 0.5 else CMD_RECT
        self.cmds.append(DisplayCmd(k, x, y, w, h, rgba, radius, 0.0, 0, 0, 0.0, node_idx, 0))

    def push_border(
        mut self,
        x: Float32,
        y: Float32,
        w: Float32,
        h: Float32,
        rgba: UInt32,
        stroke_w: Float32,
        radius: Float32,
        node_idx: Int32,
    ):
        if (rgba & 0xFF) == 0 or stroke_w <= 0.0 or w <= 0.0 or h <= 0.0:
            return
        self.cmds.append(DisplayCmd(CMD_BORDER, x, y, w, h, rgba, radius, stroke_w, 0, 0, 0.0, node_idx, 0))

    def push_text(
        mut self,
        x: Float32,
        y: Float32,
        text: String,
        rgba: UInt32,
        font_size: Float32,
        bold: Bool,
        node_idx: Int32,
    ):
        var b = text.as_bytes()
        if len(b) == 0 or (rgba & 0xFF) == 0:
            return
        var off = UInt32(len(self.text_buf))
        for i in range(len(b)):
            self.text_buf.append(b[i])
        var flags: UInt32 = CMD_FLAG_BOLD if bold else 0
        self.cmds.append(
            DisplayCmd(CMD_TEXT_RUN, x, y, 0.0, 0.0, rgba, 0.0, 0.0, off, UInt32(len(b)), font_size, node_idx, flags)
        )

    @always_inline
    def cmd_count(self) -> Int:
        return len(self.cmds)
