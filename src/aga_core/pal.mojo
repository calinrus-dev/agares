"""Single C11 FFI boundary (`aga_core.pal`) for Agares OS, Threads, Net/TLS, and MAX bridge."""

from std.benchmark import keep
from std.ffi import external_call
from std.sys import size_of

comptime AGA_PAL_OK: Int32 = 0
comptime AGA_PAL_ERR_INVALID: Int32 = -1
comptime AGA_PAL_ERR_ALLOC: Int32 = -2
comptime AGA_PAL_ERR_IO: Int32 = -3
comptime AGA_PAL_ERR_THREAD: Int32 = -4
comptime AGA_PAL_ERR_LIMIT: Int32 = -5

comptime AGA_NET_OK: Int32 = 0
comptime AGA_NET_ERR_INVALID: Int32 = -1
comptime AGA_NET_ERR_DNS: Int32 = -2
comptime AGA_NET_ERR_CONNECT: Int32 = -3
comptime AGA_NET_ERR_TIMEOUT: Int32 = -4
comptime AGA_NET_ERR_TLS: Int32 = -5
comptime AGA_NET_ERR_IO: Int32 = -6
comptime AGA_NET_ERR_LIMIT: Int32 = -7
comptime AGA_NET_ERR_ALLOC: Int32 = -8

comptime AGA_KDL_CPU: Int32 = 1
comptime AGA_KDL_CUDA: Int32 = 2
comptime AGA_DLPACK_INT: UInt8 = 0
comptime AGA_DLPACK_UINT: UInt8 = 1
comptime AGA_DLPACK_FLOAT: UInt8 = 2

comptime AGA_CAP_TLS: UInt32 = 1
comptime AGA_CAP_CUDA: UInt32 = 2
comptime AGA_CAP_NVRTC: UInt32 = 4
comptime AGA_CAP_VULKAN: UInt32 = 8
comptime AGA_CAP_MAX_SERVE: UInt32 = 16

comptime WorkJobFn = def(
    UInt32, UInt32, UInt32, OpaquePointer[MutUntrackedOrigin]
) thin abi("C") -> None


@always_inline
def _optr(addr: Int) -> OpaquePointer[MutUntrackedOrigin]:
    return OpaquePointer[MutUntrackedOrigin](unsafe_from_address=addr)


@always_inline
def _u8_in(addr: Int) -> Pointer[UInt8, ImmutAnyOrigin]:
    return Pointer[UInt8, ImmutAnyOrigin](unsafe_from_address=addr)


@always_inline
def _u8_out(addr: Int) -> Pointer[UInt8, MutUntrackedOrigin]:
    return Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=addr)


def _cstr_to_string(addr: Int, max_len: Int = 512) -> String:
    if addr == 0:
        return ""
    var ptr = _u8_in(addr)
    var out = String()
    for i in range(max_len):
        var b = ptr[unsafe_offset=i]
        if b == 0:
            break
        out += chr(Int(b))
    return out


def _alloc_cstr(text: String) -> Int:
    var bytes = text.as_bytes()
    var n = len(bytes)
    var buf_addr = pal_alloc_aligned(n + 1, 64)
    if buf_addr == 0:
        return 0
    var p = _u8_out(buf_addr)
    for i in range(n):
        p[unsafe_offset=i] = bytes[i]
    p[unsafe_offset=n] = 0
    keep(text)
    return buf_addr


# ==================== Allocator, Timing, Threads ====================


@always_inline
def pal_alloc_aligned(byte_size: Int, alignment: Int = 64) -> Int:
    return external_call["aga_alloc_aligned", Int](UInt64(byte_size), UInt64(alignment))


@always_inline
def pal_alloc_zeroed(byte_size: Int, alignment: Int = 64) -> Int:
    return external_call["aga_alloc_zeroed", Int](UInt64(byte_size), UInt64(alignment))


@always_inline
def pal_free_aligned(addr: Int):
    if addr != 0:
        external_call["aga_free_aligned", NoneType](_optr(addr))


@always_inline
def pal_time_ns() -> UInt64:
    return external_call["aga_time_ns", UInt64]()


@always_inline
def pal_cpu_count() -> Int:
    return Int(external_call["aga_cpu_count", UInt32]())


@always_inline
def pal_peak_rss_kb() -> UInt64:
    return external_call["aga_peak_rss_kb", UInt64]()


def pal_write_stderr(msg: String):
    var bytes = msg.as_bytes()
    if len(bytes) > 0:
        external_call["aga_write_stderr", NoneType](
            _u8_in(Int(bytes.unsafe_ptr())), UInt64(len(bytes))
        )
        keep(msg)


def pal_exit(code: Int32):
    external_call["aga_exit", NoneType](code)


@always_inline
def pal_pool_init(max_threads: Int = 0) -> Int32:
    return external_call["aga_pool_init", Int32](UInt32(max_threads))


@always_inline
def pal_pool_dispatch(
    fn_ptr: WorkJobFn,
    ctx_addr: Int,
    item_count: Int,
    grain_size: Int,
    requested_threads: Int = 0,
):
    external_call["aga_pool_dispatch", NoneType](
        fn_ptr, _optr(ctx_addr), UInt32(item_count), UInt32(grain_size), UInt32(requested_threads)
    )


@always_inline
def pal_pool_shutdown():
    external_call["aga_pool_shutdown", NoneType]()


@always_inline
def pal_pool_thread_count() -> Int:
    return Int(external_call["aga_pool_thread_count", UInt32]())


# ==================== Atomic CoW Buffers & DLPack v1.0 ====================


@always_inline
def pal_buf_alloc(byte_size: Int, alignment: Int = 64, zero_init: Bool = False) -> Int:
    return external_call["aga_buf_alloc", Int](
        UInt64(byte_size), UInt64(alignment), UInt32(1 if zero_init else 0)
    )


@always_inline
def pal_buf_retain(handle: Int):
    if handle != 0:
        external_call["aga_buf_retain", NoneType](_optr(handle))


@always_inline
def pal_buf_release(handle: Int):
    if handle != 0:
        external_call["aga_buf_release", NoneType](_optr(handle))


@always_inline
def pal_buf_refcount(handle: Int) -> Int64:
    if handle == 0:
        return 0
    return external_call["aga_buf_refcount", Int64](_optr(handle))


@always_inline
def pal_buf_data(handle: Int) -> Int:
    if handle == 0:
        return 0
    return external_call["aga_buf_data", Int](_optr(handle))


@always_inline
def pal_buf_size(handle: Int) -> Int:
    if handle == 0:
        return 0
    return Int(external_call["aga_buf_size", UInt64](_optr(handle)))


struct DLPackHandle(Movable):
    """Owning handle to an official DLManagedTensorVersioned v1.0 struct."""

    var ptr_addr: Int

    def __init__(out self, ptr_addr: Int):
        self.ptr_addr = ptr_addr

    def __init__(out self, *, deinit move: Self):
        self.ptr_addr = move.ptr_addr

    def __deinit__(deinit self):
        if self.ptr_addr != 0:
            external_call["aga_dlpack_consume_and_release", NoneType](_optr(self.ptr_addr))

    @always_inline
    def is_valid(self) -> Bool:
        return self.ptr_addr != 0

    def release(mut self):
        if self.ptr_addr != 0:
            external_call["aga_dlpack_consume_and_release", NoneType](_optr(self.ptr_addr))
            self.ptr_addr = 0


def pal_dlpack_export(
    buf_handle: Int,
    byte_offset: Int,
    device_type: Int32,
    device_id: Int32,
    dtype_code: UInt8,
    dtype_bits: UInt8,
    shape: List[Int64],
    strides: List[Int64],
    flags: UInt64 = 0,
) -> DLPackHandle:
    var ndim = len(shape)
    var shape_addr = Int(shape.unsafe_ptr()) if ndim > 0 else 0
    var stride_addr = Int(strides.unsafe_ptr()) if len(strides) == ndim and ndim > 0 else 0
    var raw = external_call["aga_dlpack_export_buffer", Int](
        _optr(buf_handle),
        UInt64(byte_offset),
        device_type,
        device_id,
        dtype_code,
        dtype_bits,
        Int32(ndim),
        _optr(shape_addr),
        _optr(stride_addr),
        flags,
    )
    keep(shape)
    keep(strides)
    return DLPackHandle(raw)


# ==================== Safe File I/O ====================


struct MappedFile(Movable):
    """RAII zero-copy mmap (or buffered pipe fallback) file view."""

    var data_addr: Int
    var size: Int
    var is_mmap: UInt32

    def __init__(out self):
        self.data_addr = 0
        self.size = 0
        self.is_mmap = 0

    def __init__(out self, path: String) raises:
        self.data_addr = 0
        self.size = 0
        self.is_mmap = 0
        var cpath = _alloc_cstr(path)
        if cpath == 0:
            raise Error("Out of memory allocating file path")
        var out_data_addr: Int = 0
        var out_size: UInt64 = 0
        var out_mmap: UInt32 = 0
        var rc = external_call["aga_file_read_open", Int32](
            _u8_in(cpath),
            Pointer(to=out_data_addr),
            Pointer(to=out_size),
            Pointer(to=out_mmap),
        )
        pal_free_aligned(cpath)
        if rc != AGA_PAL_OK:
            raise Error("Failed to open file: " + path)
        self.data_addr = out_data_addr
        self.size = Int(out_size)
        self.is_mmap = out_mmap

    def __init__(out self, *, deinit move: Self):
        self.data_addr = move.data_addr
        self.size = move.size
        self.is_mmap = move.is_mmap

    def __deinit__(deinit self):
        if self.data_addr != 0:
            external_call["aga_file_read_close", NoneType](
                _u8_out(self.data_addr), UInt64(self.size), self.is_mmap
            )

    @always_inline
    def read_ptr(self) -> Pointer[UInt8, ImmutAnyOrigin]:
        return _u8_in(self.data_addr)


def pal_file_write_all(path: String, data_addr: Int, size: Int) raises:
    var cpath = _alloc_cstr(path)
    if cpath == 0:
        raise Error("Out of memory allocating output path")
    var rc = external_call["aga_file_write_all", Int32](
        _u8_in(cpath), _u8_in(data_addr), UInt64(size)
    )
    pal_free_aligned(cpath)
    if rc != AGA_PAL_OK:
        raise Error("Failed to write file: " + path)


# ==================== Network / TLS & Accelerator / MAX Bridge ====================


def pal_net_tls_available() -> Bool:
    return external_call["aga_net_tls_available", UInt32]() != 0


struct RawOwnedBytes(Movable):
    """Owns a PAL-allocated aligned byte buffer returned by C11 net/MAX calls."""

    var addr: Int
    var size: Int

    def __init__(out self, addr: Int = 0, size: Int = 0):
        self.addr = addr
        self.size = size

    def __init__(out self, *, deinit move: Self):
        self.addr = move.addr
        self.size = move.size

    def __deinit__(deinit self):
        if self.addr != 0:
            pal_free_aligned(self.addr)

    @always_inline
    def read_ptr(self) -> Pointer[UInt8, ImmutAnyOrigin]:
        return _u8_in(self.addr)


def pal_net_exchange(
    host: String,
    port: Int,
    use_tls: Bool,
    request_bytes: String,
    timeout_ms: Int = 5000,
    max_resp_bytes: Int = 16 * 1024 * 1024,
) raises -> RawOwnedBytes:
    var chost = _alloc_cstr(host)
    if chost == 0:
        raise Error("Out of memory allocating host string")
    var req = request_bytes.as_bytes()
    var out_addr: Int = 0
    var out_len: UInt64 = 0
    var rc = external_call["aga_net_exchange", Int32](
        _u8_in(chost),
        UInt32(port),
        UInt32(1 if use_tls else 0),
        _u8_in(Int(req.unsafe_ptr())),
        UInt64(len(req)),
        UInt32(timeout_ms),
        UInt64(max_resp_bytes),
        Pointer(to=out_addr),
        Pointer(to=out_len),
    )
    keep(request_bytes)
    pal_free_aligned(chost)
    if rc != AGA_NET_OK:
        raise Error("Network exchange failed with code " + String(rc) + " for host " + host)
    return RawOwnedBytes(out_addr, Int(out_len))


struct AccelProbeInfo(Copyable, Movable):
    """Hardware and runtime capability probe result from pal/aga_max.c."""

    var caps_mask: UInt32
    var cuda_device_count: UInt32
    var cuda_sm_major: UInt32
    var cuda_sm_minor: UInt32
    var nvrtc_major: UInt32
    var nvrtc_minor: UInt32
    var vulkan_major: UInt32
    var vulkan_minor: UInt32
    var cuda_vram_bytes: UInt64
    var gpu_name: String

    def __init__(out self):
        self.caps_mask = 0
        self.cuda_device_count = 0
        self.cuda_sm_major = 0
        self.cuda_sm_minor = 0
        self.nvrtc_major = 0
        self.nvrtc_minor = 0
        self.vulkan_major = 0
        self.vulkan_minor = 0
        self.cuda_vram_bytes = 0
        self.gpu_name = ""

    def has_tls(self) -> Bool:
        return (self.caps_mask & AGA_CAP_TLS) != 0

    def has_cuda(self) -> Bool:
        return (self.caps_mask & AGA_CAP_CUDA) != 0

    def has_nvrtc(self) -> Bool:
        return (self.caps_mask & AGA_CAP_NVRTC) != 0

    def has_vulkan(self) -> Bool:
        return (self.caps_mask & AGA_CAP_VULKAN) != 0

    def has_max_serve(self) -> Bool:
        return (self.caps_mask & AGA_CAP_MAX_SERVE) != 0


def pal_accel_probe(max_host: String = "127.0.0.1", max_port: Int = 8000) -> AccelProbeInfo:
    var out = AccelProbeInfo()
    var raw = pal_alloc_zeroed(168, 64)
    if raw == 0:
        return out^
    var chost = _alloc_cstr(max_host) if max_host.byte_length() > 0 else 0
    _ = external_call["aga_accel_probe", Int32](
        _u8_in(chost), UInt32(max_port), _optr(raw)
    )
    if chost != 0:
        pal_free_aligned(chost)

    var u32p = Pointer[UInt32, ImmutAnyOrigin](unsafe_from_address=raw)
    var u64p = Pointer[UInt64, ImmutAnyOrigin](unsafe_from_address=raw + 32)
    out.caps_mask = u32p[unsafe_offset=0]
    out.cuda_device_count = u32p[unsafe_offset=1]
    out.cuda_sm_major = u32p[unsafe_offset=2]
    out.cuda_sm_minor = u32p[unsafe_offset=3]
    out.nvrtc_major = u32p[unsafe_offset=4]
    out.nvrtc_minor = u32p[unsafe_offset=5]
    out.vulkan_major = u32p[unsafe_offset=6]
    out.vulkan_minor = u32p[unsafe_offset=7]
    out.cuda_vram_bytes = u64p[unsafe_offset=0]
    out.gpu_name = _cstr_to_string(raw + 40, 128)
    pal_free_aligned(raw)
    return out^


def pal_max_http_post_json(
    host: String,
    port: Int,
    path: String,
    json_body: String,
    timeout_ms: Int = 10000,
) raises -> RawOwnedBytes:
    var chost = _alloc_cstr(host)
    var cpath = _alloc_cstr(path)
    if chost == 0 or cpath == 0:
        if chost != 0:
            pal_free_aligned(chost)
        if cpath != 0:
            pal_free_aligned(cpath)
        raise Error("Out of memory allocating MAX request strings")
    var body = json_body.as_bytes()
    var out_addr: Int = 0
    var out_len: UInt64 = 0
    var rc = external_call["aga_max_http_post_json", Int32](
        _u8_in(chost),
        UInt32(port),
        _u8_in(cpath),
        _u8_in(Int(body.unsafe_ptr())),
        UInt64(len(body)),
        UInt32(timeout_ms),
        Pointer(to=out_addr),
        Pointer(to=out_len),
    )
    keep(json_body)
    pal_free_aligned(chost)
    pal_free_aligned(cpath)
    if rc != AGA_NET_OK:
        raise Error("MAX Serve HTTP POST failed with code " + String(rc))
    return RawOwnedBytes(out_addr, Int(out_len))
