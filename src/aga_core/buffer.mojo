"""64-byte aligned Copy-on-Write BufferRef, linear Arena64, and SIMD byte copy."""

from .pal import (
    AGA_DLPACK_FLOAT,
    AGA_DLPACK_UINT,
    AGA_KDL_CPU,
    DLPackHandle,
    pal_alloc_aligned,
    pal_buf_alloc,
    pal_buf_data,
    pal_buf_refcount,
    pal_buf_release,
    pal_buf_retain,
    pal_buf_size,
    pal_dlpack_export,
    pal_free_aligned,
)


@always_inline
def align_up_64(n: Int) -> Int:
    return (n + 63) & ~63


@always_inline
def copy_bytes(dst_addr: Int, src_addr: Int, count: Int):
    """SIMD-accelerated non-overlapping byte copy (32 bytes/iter + scalar tail)."""
    if count <= 0:
        return
    var dst = Pointer[UInt8, MutAnyOrigin](unsafe_from_address=dst_addr)
    var src = Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=src_addr)
    var i = 0
    while i + 32 <= count:
        var v = src.unsafe_offset(i).unsafe_load[width=32]()
        dst.unsafe_offset(i).unsafe_store[width=32](v)
        i += 32
    while i < count:
        dst[unsafe_offset=i] = src[unsafe_offset=i]
        i += 1


struct BufferRef(Copyable, Movable):
    """Atomic-refcounted 64B-aligned buffer supporting zero-copy sharing, CoW, and DLPack v1.0."""

    var handle: Int

    def __init__(out self):
        self.handle = 0

    def __init__(out self, byte_size: Int, alignment: Int = 64, zero_init: Bool = False) raises:
        var h = pal_buf_alloc(byte_size, alignment, zero_init)
        if h == 0:
            raise Error("Failed to allocate aligned BufferRef")
        self.handle = h

    def __init__(out self, *, copy: Self):
        self.handle = copy.handle
        pal_buf_retain(self.handle)

    def __init__(out self, *, deinit move: Self):
        self.handle = move.handle

    def __deinit__(deinit self):
        pal_buf_release(self.handle)

    @always_inline
    def is_valid(self) -> Bool:
        return self.handle != 0

    @always_inline
    def refcount(self) -> Int64:
        return pal_buf_refcount(self.handle)

    @always_inline
    def is_unique(self) -> Bool:
        return self.handle != 0 and pal_buf_refcount(self.handle) == 1

    @always_inline
    def byte_len(self) -> Int:
        return pal_buf_size(self.handle)

    @always_inline
    def data_addr(self) -> Int:
        return pal_buf_data(self.handle)

    @always_inline
    def read_ptr(self) -> Pointer[UInt8, ImmutAnyOrigin]:
        return Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=pal_buf_data(self.handle))

    @always_inline
    def write_ptr(self) -> Pointer[UInt8, MutUntrackedOrigin]:
        return Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=pal_buf_data(self.handle))

    def make_unique(mut self) raises:
        """Performs Copy-on-Write clone only when shared (`refcount > 1`)."""
        if self.handle == 0 or self.is_unique():
            return
        var n = self.byte_len()
        var fresh = BufferRef(n, 64, False)
        copy_bytes(fresh.data_addr(), self.data_addr(), n)
        self = fresh^

    def export_dlpack_u8(self, shape: List[Int64], strides: List[Int64], byte_offset: Int = 0) -> DLPackHandle:
        return pal_dlpack_export(
            self.handle,
            byte_offset,
            AGA_KDL_CPU,
            0,
            AGA_DLPACK_UINT,
            8,
            shape,
            strides,
            0,
        )

    def export_dlpack_f32(self, shape: List[Int64], strides: List[Int64], byte_offset: Int = 0) -> DLPackHandle:
        return pal_dlpack_export(
            self.handle,
            byte_offset,
            AGA_KDL_CPU,
            0,
            AGA_DLPACK_FLOAT,
            32,
            shape,
            strides,
            0,
        )


struct Arena64(Movable):
    """Linear 64-byte aligned bump arena for O(1) document/frame lifetime reclamation."""

    var base_addr: Int
    var capacity: Int
    var offset: Int

    def __init__(out self, capacity: Int) raises:
        var cap = align_up_64(capacity if capacity > 64 else 64)
        var addr = pal_alloc_aligned(cap, 64)
        if addr == 0:
            raise Error("Failed to allocate Arena64")
        self.base_addr = addr
        self.capacity = cap
        self.offset = 0

    def __init__(out self, *, deinit move: Self):
        self.base_addr = move.base_addr
        self.capacity = move.capacity
        self.offset = move.offset

    def __deinit__(deinit self):
        if self.base_addr != 0:
            pal_free_aligned(self.base_addr)

    def alloc(mut self, byte_size: Int) raises -> Int:
        var need = align_up_64(byte_size if byte_size > 0 else 1)
        if self.offset + need > self.capacity:
            raise Error("Arena64 capacity exceeded")
        var addr = self.base_addr + self.offset
        self.offset += need
        return addr

    @always_inline
    def reset(mut self):
        self.offset = 0

    @always_inline
    def used_bytes(self) -> Int:
        return self.offset
