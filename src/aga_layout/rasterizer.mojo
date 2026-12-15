"""Multi-threaded Mojo 1.2 SIMD tile rasterizer producing RGBA8 DLPack v1.0 framebuffers."""

from std.benchmark import keep
from std.math import sqrt
from aga_core import (
    BufferRef,
    DLPackHandle,
    pal_file_write_all,
    pal_pool_dispatch,
)
from aga_css import unpack_a, unpack_b, unpack_g, unpack_r
from .display_list import (
    CMD_BORDER,
    CMD_FLAG_BOLD,
    CMD_RECT,
    CMD_ROUNDED_RECT,
    CMD_TEXT_RUN,
    DisplayCmd,
    DisplayList,
)
from .font5x7 import glyph_row_bits


@always_inline
def _pack_rgba_le(r: UInt8, g: UInt8, b: UInt8, a: UInt8) -> UInt32:
    """Packs R,G,B,A in memory byte order [R, G, B, A] on little-endian hosts."""
    return UInt32(r) | (UInt32(g) << 8) | (UInt32(b) << 16) | (UInt32(a) << 24)


@always_inline
def _blend_pixel(dst: Pointer[UInt8, MutUntrackedOrigin], off: Int, r: UInt8, g: UInt8, b: UInt8, a: UInt8):
    if a == 255:
        dst[unsafe_offset=off] = r
        dst[unsafe_offset = off + 1] = g
        dst[unsafe_offset = off + 2] = b
        dst[unsafe_offset = off + 3] = 255
        return
    if a == 0:
        return
    var alpha = Int(a)
    var inv = 255 - alpha
    dst[unsafe_offset=off] = UInt8((Int(r) * alpha + Int(dst[unsafe_offset=off]) * inv + 127) // 255)
    dst[unsafe_offset = off + 1] = UInt8((Int(g) * alpha + Int(dst[unsafe_offset = off + 1]) * inv + 127) // 255)
    dst[unsafe_offset = off + 2] = UInt8((Int(b) * alpha + Int(dst[unsafe_offset = off + 2]) * inv + 127) // 255)
    dst[unsafe_offset = off + 3] = 255


@always_inline
def _fill_span_simd(
    dst_u32: Pointer[UInt32, MutUntrackedOrigin],
    row_base: Int,
    x0: Int,
    x1: Int,
    packed_le: UInt32,
):
    """Fills opaque RGBA8 span using 8-wide SIMD stores (32 bytes/iter)."""
    var vec = SIMD[DType.uint32, 8](packed_le)
    var x = x0
    while x + 8 <= x1:
        dst_u32.unsafe_offset(row_base + x).unsafe_store[width=8](vec)
        x += 8
    while x < x1:
        dst_u32[unsafe_offset = row_base + x] = packed_le
        x += 1


struct _RasterBandCtx:
    var pixels_addr: Int
    var width: Int
    var height: Int
    var cmds_addr: Int
    var cmd_count: Int
    var text_addr: Int
    var text_len: Int

    def __init__(
        out self,
        pixels_addr: Int,
        width: Int,
        height: Int,
        cmds_addr: Int,
        cmd_count: Int,
        text_addr: Int,
        text_len: Int,
    ):
        self.pixels_addr = pixels_addr
        self.width = width
        self.height = height
        self.cmds_addr = cmds_addr
        self.cmd_count = cmd_count
        self.text_addr = text_addr
        self.text_len = text_len


def _rasterize_band_worker(
    start_row: UInt32, end_row: UInt32, worker_id: UInt32, raw_ctx: OpaquePointer[MutUntrackedOrigin]
) abi("C"):
    _ = worker_id
    var ctx = Pointer[_RasterBandCtx, ImmutAnyOrigin](unsafe_from_address=Int(raw_ctx))
    var width = ctx[].width
    var y_min = Int(start_row)
    var y_max = Int(end_row)
    var dst_u8 = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=ctx[].pixels_addr)
    var dst_u32 = Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=ctx[].pixels_addr)
    var cmds = Pointer[DisplayCmd, ImmutAnyOrigin](unsafe_from_address=ctx[].cmds_addr)
    var text_ptr = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=ctx[].text_addr)
    var cmd_count = ctx[].cmd_count

    for ci in range(cmd_count):
        var cmd = cmds[unsafe_offset=ci].copy()
        var r = unpack_r(cmd.rgba)
        var g = unpack_g(cmd.rgba)
        var b = unpack_b(cmd.rgba)
        var a = unpack_a(cmd.rgba)
        if a == 0:
            continue

        if cmd.kind == CMD_RECT or cmd.kind == CMD_ROUNDED_RECT:
            var rx0 = Int(cmd.x)
            var ry0 = Int(cmd.y)
            var rx1 = Int(cmd.x + cmd.w)
            var ry1 = Int(cmd.y + cmd.h)
            if ry1 <= y_min or ry0 >= y_max or rx1 <= 0 or rx0 >= width:
                continue
            var cx0 = rx0 if rx0 > 0 else 0
            var cx1 = rx1 if rx1 < width else width
            var cy0 = ry0 if ry0 > y_min else y_min
            var cy1 = ry1 if ry1 < y_max else y_max
            var packed = _pack_rgba_le(r, g, b, a)

            if cmd.kind == CMD_RECT or cmd.radius <= 0.5:
                if a == 255:
                    for py in range(cy0, cy1):
                        _fill_span_simd(dst_u32, py * width, cx0, cx1, packed)
                else:
                    for py in range(cy0, cy1):
                        var row_off = py * width * 4
                        for px in range(cx0, cx1):
                            _blend_pixel(dst_u8, row_off + px * 4, r, g, b, a)
            else:
                var rad = cmd.radius
                var max_r = (cmd.w if cmd.w < cmd.h else cmd.h) * 0.5
                if rad > max_r:
                    rad = max_r
                var half_w = cmd.w * 0.5
                var half_h = cmd.h * 0.5
                var mid_x = cmd.x + half_w
                var mid_y = cmd.y + half_h
                var inner_w = half_w - rad
                var inner_h = half_h - rad
                var inner_top = Int(cmd.y + rad + 1.0)
                var inner_bot = Int(cmd.y + cmd.h - rad - 1.0)

                for py in range(cy0, cy1):
                    # Fast SIMD fill on middle rows completely inside rounded corners!
                    if a == 255 and py >= inner_top and py <= inner_bot:
                        _fill_span_simd(dst_u32, py * width, cx0, cx1, packed)
                        continue
                    var fy = Float32(py) + 0.5 - mid_y
                    var ay = fy if fy >= 0.0 else -fy
                    var qy = ay - inner_h
                    var qy_pos = qy if qy > 0.0 else Float32(0.0)
                    var row_off = py * width * 4
                    for px in range(cx0, cx1):
                        var fx = Float32(px) + 0.5 - mid_x
                        var ax = fx if fx >= 0.0 else -fx
                        var qx = ax - inner_w
                        var qx_pos = qx if qx > 0.0 else Float32(0.0)
                        var dist = sqrt(qx_pos * qx_pos + qy_pos * qy_pos) - rad
                        if dist <= -0.5:
                            _blend_pixel(dst_u8, row_off + px * 4, r, g, b, a)
                        elif dist < 0.5:
                            var cov = Float32(0.5) - dist
                            var ea = UInt8(Int(Float32(a) * cov))
                            _blend_pixel(dst_u8, row_off + px * 4, r, g, b, ea)

        elif cmd.kind == CMD_BORDER:
            var rx0 = Int(cmd.x)
            var ry0 = Int(cmd.y)
            var rx1 = Int(cmd.x + cmd.w)
            var ry1 = Int(cmd.y + cmd.h)
            var bw = Int(cmd.stroke_w)
            if bw < 1:
                bw = 1
            if ry1 <= y_min or ry0 >= y_max or rx1 <= 0 or rx0 >= width:
                continue
            var cx0 = rx0 if rx0 > 0 else 0
            var cx1 = rx1 if rx1 < width else width
            var cy0 = ry0 if ry0 > y_min else y_min
            var cy1 = ry1 if ry1 < y_max else y_max
            var packed = _pack_rgba_le(r, g, b, a)
            for py in range(cy0, cy1):
                if py < ry0 + bw or py >= ry1 - bw:
                    if a == 255:
                        _fill_span_simd(dst_u32, py * width, cx0, cx1, packed)
                    else:
                        var row_off = py * width * 4
                        for px in range(cx0, cx1):
                            _blend_pixel(dst_u8, row_off + px * 4, r, g, b, a)
                else:
                    var row_off = py * width * 4
                    var lx1 = rx0 + bw if rx0 + bw < cx1 else cx1
                    for px in range(cx0, lx1):
                        _blend_pixel(dst_u8, row_off + px * 4, r, g, b, a)
                    var rx_s = rx1 - bw if rx1 - bw > cx0 else cx0
                    for px in range(rx_s, cx1):
                        _blend_pixel(dst_u8, row_off + px * 4, r, g, b, a)

        elif cmd.kind == CMD_TEXT_RUN:
            var scale = Int(cmd.font_size / 8.0)
            if scale < 1:
                scale = 1
            var ty0 = Int(cmd.y)
            var ty1 = ty0 + 7 * scale
            if ty1 <= y_min or ty0 >= y_max:
                continue
            var bold = (cmd.flags & CMD_FLAG_BOLD) != 0
            var tx = Int(cmd.x)
            var adv = 6 * scale
            var toff = Int(cmd.text_off)
            var tlen = Int(cmd.text_len)
            if toff + tlen > ctx[].text_len:
                continue
            for gi in range(tlen):
                var gx0 = tx + gi * adv
                if gx0 >= width:
                    break
                if gx0 + 5 * scale <= 0:
                    continue
                var ch = text_ptr[unsafe_offset = toff + gi]
                for gr in range(7):
                    var bits = glyph_row_bits(ch, gr)
                    if bits == 0:
                        continue
                    var sy0 = ty0 + gr * scale
                    var sy1 = sy0 + scale
                    if sy1 <= y_min or sy0 >= y_max:
                        continue
                    var py0 = sy0 if sy0 > y_min else y_min
                    var py1 = sy1 if sy1 < y_max else y_max
                    for gc in range(5):
                        if ((bits >> UInt8(4 - gc)) & 1) == 0:
                            continue
                        var sx0 = gx0 + gc * scale
                        var sx1 = sx0 + scale + (1 if bold else 0)
                        var px0 = sx0 if sx0 > 0 else 0
                        var px1 = sx1 if sx1 < width else width
                        for py in range(py0, py1):
                            var row_off = py * width * 4
                            for px in range(px0, px1):
                                _blend_pixel(dst_u8, row_off + px * 4, r, g, b, a)


struct Framebuffer(Copyable, Movable):
    """64B-aligned RGBA8 rendered framebuffer with zero-copy DLPack v1.0 & PPM export."""

    var width: Int
    var height: Int
    var pixels: BufferRef

    def __init__(out self, width: Int, height: Int) raises:
        var w = width if width > 0 else 1
        var h = height if height > 0 else 1
        self.width = w
        self.height = h
        self.pixels = BufferRef(w * h * 4, 64, True)

    def __init__(out self, *, copy: Self):
        self.width = copy.width
        self.height = copy.height
        self.pixels = copy.pixels.copy()

    def __init__(out self, *, deinit move: Self):
        self.width = move.width
        self.height = move.height
        self.pixels = move.pixels^

    def clear_rgba(mut self, r: UInt8, g: UInt8, b: UInt8, a: UInt8 = 255):
        var total_px = self.width * self.height
        var packed = _pack_rgba_le(r, g, b, a)
        var dst = Pointer[UInt32, MutUntrackedOrigin](unsafe_from_address=self.pixels.data_addr())
        _fill_span_simd(dst, 0, 0, total_px, packed)

    def pixel_rgba(self, x: Int, y: Int) -> UInt32:
        if x < 0 or x >= self.width or y < 0 or y >= self.height:
            return 0
        var off = (y * self.width + x) * 4
        var p = self.pixels.read_ptr()
        return (
            (UInt32(p[unsafe_offset=off]) << 24)
            | (UInt32(p[unsafe_offset = off + 1]) << 16)
            | (UInt32(p[unsafe_offset = off + 2]) << 8)
            | UInt32(p[unsafe_offset = off + 3])
        )

    def export_dlpack(self) -> DLPackHandle:
        """Exports RGBA8 framebuffer zero-copy as DLPack v1.0 [H, W, 4] UInt8 tensor."""
        var shape = List[Int64]()
        shape.append(Int64(self.height))
        shape.append(Int64(self.width))
        shape.append(4)
        var strides = List[Int64]()
        strides.append(Int64(self.width * 4))
        strides.append(4)
        strides.append(1)
        return self.pixels.export_dlpack_u8(shape, strides, 0)

    def write_ppm(self, path: String) raises:
        """Writes binary P6 PPM image via PAL chunked writer."""
        var header = "P6\n" + String(self.width) + " " + String(self.height) + "\n255\n"
        var hb = header.as_bytes()
        var hlen = len(hb)
        var rgb_bytes = self.width * self.height * 3
        var total_bytes = hlen + rgb_bytes
        var out = BufferRef(total_bytes, 64, False)
        var dst = out.write_ptr()
        for i in range(hlen):
            dst[unsafe_offset=i] = hb[i]
        keep(header)
        var src = self.pixels.read_ptr()
        var total_px = self.width * self.height
        var di = hlen
        for p in range(total_px):
            var si = p * 4
            dst[unsafe_offset=di] = src[unsafe_offset=si]
            dst[unsafe_offset = di + 1] = src[unsafe_offset = si + 1]
            dst[unsafe_offset = di + 2] = src[unsafe_offset = si + 2]
            di += 3
        pal_file_write_all(path, out.data_addr(), total_bytes)
        keep(out)


def rasterize_display_list(dl: DisplayList, threads: Int = 0) raises -> Framebuffer:
    """Rasterizes a 64B DisplayList across the PAL work-stealing thread pool into RGBA8."""
    var fb = Framebuffer(dl.viewport_w, dl.viewport_h)
    fb.clear_rgba(15, 23, 42, 255)
    if dl.cmd_count() == 0:
        return fb^

    var ctx = _RasterBandCtx(
        fb.pixels.data_addr(),
        fb.width,
        fb.height,
        Int(dl.cmds.unsafe_ptr()),
        len(dl.cmds),
        Int(dl.text_buf.unsafe_ptr()) if len(dl.text_buf) > 0 else 0,
        len(dl.text_buf),
    )
    var grain = 32
    pal_pool_dispatch(_rasterize_band_worker, Int(Pointer(to=ctx)), fb.height, grain, threads)
    keep(ctx)
    keep(dl.cmds)
    keep(dl.text_buf)
    return fb^
