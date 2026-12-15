"""Freestanding Mojo 1.2 SIMD inference kernels (F32, Q8_0 block-32, RMSNorm, SiLU, Softmax, Attention) + DLPack v1.0."""

from std.benchmark import keep
from std.math import exp, sqrt
from aga_core import BufferRef, DLPackHandle, pal_gpu_matvec_f32, pal_pool_dispatch

comptime SIMD_F32_W: Int = 8
comptime Q8_BLOCK_SIZE: Int = 32


struct TensorF32(Copyable, Movable):
    """64B-aligned 1D/2D Float32 tensor backed by CoW BufferRef with zero-copy DLPack v1.0 export."""

    var rows: Int
    var cols: Int
    var storage: BufferRef

    def __init__(out self, rows: Int, cols: Int, zero_init: Bool = True) raises:
        var r = rows if rows > 0 else 1
        var c = cols if cols > 0 else 1
        self.rows = r
        self.cols = c
        self.storage = BufferRef(r * c * 4, 64, zero_init)

    def __init__(out self, *, copy: Self):
        self.rows = copy.rows
        self.cols = copy.cols
        self.storage = copy.storage.copy()

    def __init__(out self, *, deinit move: Self):
        self.rows = move.rows
        self.cols = move.cols
        self.storage = move.storage^

    @always_inline
    def numel(self) -> Int:
        return self.rows * self.cols

    @always_inline
    def read_ptr(self) -> Pointer[Float32, ImmutAnyOrigin]:
        return Pointer[Float32, ImmutAnyOrigin](unsafe_from_address=self.storage.data_addr())

    @always_inline
    def write_ptr(self) -> Pointer[Float32, MutUntrackedOrigin]:
        return Pointer[Float32, MutUntrackedOrigin](unsafe_from_address=self.storage.data_addr())

    def export_dlpack(self) -> DLPackHandle:
        var shape = List[Int64]()
        var strides = List[Int64]()
        if self.rows == 1:
            shape.append(Int64(self.cols))
            strides.append(1)
        else:
            shape.append(Int64(self.rows))
            shape.append(Int64(self.cols))
            strides.append(Int64(self.cols))
            strides.append(1)
        return self.storage.export_dlpack_f32(shape, strides, 0)


@always_inline
def dot_f32_simd(
    a: Pointer[Float32, ImmutAnyOrigin], b: Pointer[Float32, ImmutAnyOrigin], n: Int
) -> Float32:
    """8-wide SIMD FMA dot product."""
    var acc = SIMD[DType.float32, SIMD_F32_W](0.0)
    var i = 0
    while i + SIMD_F32_W <= n:
        var va = a.unsafe_offset(i).unsafe_load[width=SIMD_F32_W]()
        var vb = b.unsafe_offset(i).unsafe_load[width=SIMD_F32_W]()
        acc = va.fma(vb, acc)
        i += SIMD_F32_W
    var total = acc.reduce_add()
    while i < n:
        total += a[unsafe_offset=i] * b[unsafe_offset=i]
        i += 1
    return total


@always_inline
def cosine_similarity_simd(
    a: Pointer[Float32, ImmutAnyOrigin], b: Pointer[Float32, ImmutAnyOrigin], n: Int
) -> Float32:
    var dot_v = SIMD[DType.float32, SIMD_F32_W](0.0)
    var na_v = SIMD[DType.float32, SIMD_F32_W](0.0)
    var nb_v = SIMD[DType.float32, SIMD_F32_W](0.0)
    var i = 0
    while i + SIMD_F32_W <= n:
        var va = a.unsafe_offset(i).unsafe_load[width=SIMD_F32_W]()
        var vb = b.unsafe_offset(i).unsafe_load[width=SIMD_F32_W]()
        dot_v = va.fma(vb, dot_v)
        na_v = va.fma(va, na_v)
        nb_v = vb.fma(vb, nb_v)
        i += SIMD_F32_W
    var dot = dot_v.reduce_add()
    var na = na_v.reduce_add()
    var nb = nb_v.reduce_add()
    while i < n:
        var fa = a[unsafe_offset=i]
        var fb = b[unsafe_offset=i]
        dot += fa * fb
        na += fa * fa
        nb += fb * fb
        i += 1
    var denom = sqrt(na * nb)
    if denom <= 1e-12:
        return 0.0
    return dot / denom


struct _MatVecF32Ctx:
    var w_addr: Int
    var x_addr: Int
    var y_addr: Int
    var cols: Int

    def __init__(out self, w_addr: Int, x_addr: Int, y_addr: Int, cols: Int):
        self.w_addr = w_addr
        self.x_addr = x_addr
        self.y_addr = y_addr
        self.cols = cols


def _matvec_f32_worker(
    start_row: UInt32, end_row: UInt32, worker_id: UInt32, raw_ctx: OpaquePointer[MutUntrackedOrigin]
) abi("C"):
    _ = worker_id
    var ctx = Pointer[_MatVecF32Ctx, ImmutAnyOrigin](unsafe_from_address=Int(raw_ctx))
    var cols = ctx[].cols
    var w_ptr = Pointer[Float32, ImmutAnyOrigin](unsafe_from_address=ctx[].w_addr)
    var x_ptr = Pointer[Float32, ImmutAnyOrigin](unsafe_from_address=ctx[].x_addr)
    var y_ptr = Pointer[Float32, MutUntrackedOrigin](unsafe_from_address=ctx[].y_addr)
    for r in range(Int(start_row), Int(end_row)):
        y_ptr[unsafe_offset=r] = dot_f32_simd(w_ptr.unsafe_offset(r * cols), x_ptr, cols)


def matvec_f32_simd(
    weights: TensorF32, x: TensorF32, mut out_y: TensorF32, threads: Int = 1
) raises:
    """Computes `out_y = weights @ x` using 8-wide SIMD FMA and optional PAL pool parallelism."""
    if x.numel() < weights.cols or out_y.numel() < weights.rows:
        raise Error("matvec_f32_simd dimension mismatch")
    var ctx = _MatVecF32Ctx(
        weights.storage.data_addr(),
        x.storage.data_addr(),
        out_y.storage.data_addr(),
        weights.cols,
    )
    var grain = 16
    pal_pool_dispatch(_matvec_f32_worker, Int(Pointer(to=ctx)), weights.rows, grain, threads)
    keep(ctx)
    keep(weights)
    keep(x)
    keep(out_y)


def matvec_f32_gpu(
    weights: TensorF32, x: TensorF32, mut out_y: TensorF32, iters: Int = 1
) raises -> Tuple[Float64, Float64]:
    """Executes warp-reduced F32 GEMV on CUDA/NVRTC GPU; returns (vram_us, pcie_us)."""
    if x.numel() < weights.cols or out_y.numel() < weights.rows:
        raise Error("matvec_f32_gpu dimension mismatch")
    var res = pal_gpu_matvec_f32(
        weights.storage.data_addr(),
        x.storage.data_addr(),
        out_y.storage.data_addr(),
        weights.rows,
        weights.cols,
        iters,
    )
    keep(weights)
    keep(x)
    keep(out_y)
    return res


struct Q8Matrix(Copyable, Movable):
    """Symmetric block-32 Q8_0 quantized weight matrix (32 x Int8 + Float32 scale per block)."""

    var rows: Int
    var cols: Int
    var blocks_per_row: Int
    var q_weights: BufferRef  # Int8 [rows * blocks_per_row * 32]
    var scales: BufferRef  # Float32 [rows * blocks_per_row]

    def __init__(out self, rows: Int, cols: Int) raises:
        var r = rows if rows > 0 else 1
        var c = cols if cols > 0 else 1
        var bpr = (c + Q8_BLOCK_SIZE - 1) // Q8_BLOCK_SIZE
        self.rows = r
        self.cols = c
        self.blocks_per_row = bpr
        self.q_weights = BufferRef(r * bpr * Q8_BLOCK_SIZE, 64, True)
        self.scales = BufferRef(r * bpr * 4, 64, True)

    def __init__(out self, *, copy: Self):
        self.rows = copy.rows
        self.cols = copy.cols
        self.blocks_per_row = copy.blocks_per_row
        self.q_weights = copy.q_weights.copy()
        self.scales = copy.scales.copy()

    def __init__(out self, *, deinit move: Self):
        self.rows = move.rows
        self.cols = move.cols
        self.blocks_per_row = move.blocks_per_row
        self.q_weights = move.q_weights^
        self.scales = move.scales^

    def quantize_from_f32(mut self, src: TensorF32) raises:
        if src.rows != self.rows or src.cols != self.cols:
            raise Error("Q8Matrix quantize dimension mismatch")
        var sptr = src.read_ptr()
        var qptr = Pointer[Int8, MutUntrackedOrigin](unsafe_from_address=self.q_weights.data_addr())
        var scptr = Pointer[Float32, MutUntrackedOrigin](unsafe_from_address=self.scales.data_addr())

        for r in range(self.rows):
            for b in range(self.blocks_per_row):
                var c0 = b * Q8_BLOCK_SIZE
                var c1 = c0 + Q8_BLOCK_SIZE
                if c1 > self.cols:
                    c1 = self.cols
                var amax: Float32 = 0.0
                for c in range(c0, c1):
                    var v = sptr[unsafe_offset = r * self.cols + c]
                    var av = v if v >= 0.0 else -v
                    if av > amax:
                        amax = av
                var scale = amax / 127.0 if amax > 0.0 else Float32(0.0)
                var inv_scale = 127.0 / amax if amax > 0.0 else Float32(0.0)
                scptr[unsafe_offset = r * self.blocks_per_row + b] = scale
                var qbase = (r * self.blocks_per_row + b) * Q8_BLOCK_SIZE
                for k in range(Q8_BLOCK_SIZE):
                    var col = c0 + k
                    if col < self.cols and amax > 0.0:
                        var scaled = sptr[unsafe_offset = r * self.cols + col] * inv_scale
                        var rounded = Int(scaled + 0.5) if scaled >= 0.0 else Int(scaled - 0.5)
                        if rounded > 127:
                            rounded = 127
                        elif rounded < -127:
                            rounded = -127
                        qptr[unsafe_offset = qbase + k] = Int8(rounded)
                    else:
                        qptr[unsafe_offset = qbase + k] = 0


struct _MatVecQ8Ctx:
    var q_addr: Int
    var sc_addr: Int
    var x_addr: Int
    var y_addr: Int
    var cols: Int
    var bpr: Int

    def __init__(out self, q_addr: Int, sc_addr: Int, x_addr: Int, y_addr: Int, cols: Int, bpr: Int):
        self.q_addr = q_addr
        self.sc_addr = sc_addr
        self.x_addr = x_addr
        self.y_addr = y_addr
        self.cols = cols
        self.bpr = bpr


def _matvec_q8_worker(
    start_row: UInt32, end_row: UInt32, worker_id: UInt32, raw_ctx: OpaquePointer[MutUntrackedOrigin]
) abi("C"):
    _ = worker_id
    var ctx = Pointer[_MatVecQ8Ctx, ImmutAnyOrigin](unsafe_from_address=Int(raw_ctx))
    var qptr = Pointer[Int8, ImmutAnyOrigin](unsafe_from_address=ctx[].q_addr)
    var scptr = Pointer[Float32, ImmutAnyOrigin](unsafe_from_address=ctx[].sc_addr)
    var xptr = Pointer[Float32, ImmutAnyOrigin](unsafe_from_address=ctx[].x_addr)
    var yptr = Pointer[Float32, MutUntrackedOrigin](unsafe_from_address=ctx[].y_addr)
    var cols = ctx[].cols
    var bpr = ctx[].bpr

    for r in range(Int(start_row), Int(end_row)):
        var row_sum: Float32 = 0.0
        for b in range(bpr):
            var scale = scptr[unsafe_offset = r * bpr + b]
            var qbase = (r * bpr + b) * Q8_BLOCK_SIZE
            var xbase = b * Q8_BLOCK_SIZE
            if xbase + Q8_BLOCK_SIZE <= cols:
                var acc = SIMD[DType.float32, 8](0.0)
                # 4 x 8-wide SIMD dequant+FMA covering all 32 elements of the Q8_0 block.
                var q0 = qptr.unsafe_offset(qbase).unsafe_load[width=8]().cast[DType.float32]()
                var x0 = xptr.unsafe_offset(xbase).unsafe_load[width=8]()
                acc = q0.fma(x0, acc)

                var q1 = qptr.unsafe_offset(qbase + 8).unsafe_load[width=8]().cast[DType.float32]()
                var x1 = xptr.unsafe_offset(xbase + 8).unsafe_load[width=8]()
                acc = q1.fma(x1, acc)

                var q2 = qptr.unsafe_offset(qbase + 16).unsafe_load[width=8]().cast[DType.float32]()
                var x2 = xptr.unsafe_offset(xbase + 16).unsafe_load[width=8]()
                acc = q2.fma(x2, acc)

                var q3 = qptr.unsafe_offset(qbase + 24).unsafe_load[width=8]().cast[DType.float32]()
                var x3 = xptr.unsafe_offset(xbase + 24).unsafe_load[width=8]()
                acc = q3.fma(x3, acc)

                row_sum += acc.reduce_add() * scale
            else:
                var partial: Float32 = 0.0
                var rem = cols - xbase
                for k in range(rem):
                    partial += Float32(qptr[unsafe_offset = qbase + k]) * xptr[unsafe_offset = xbase + k]
                row_sum += partial * scale
        yptr[unsafe_offset=r] = row_sum


def matvec_q8_0_simd(
    weights: Q8Matrix, x: TensorF32, mut out_y: TensorF32, threads: Int = 1
) raises:
    """Computes `out_y = dequant(Q8_0) @ x` with register-resident SIMD dequantization."""
    if x.numel() < weights.cols or out_y.numel() < weights.rows:
        raise Error("matvec_q8_0_simd dimension mismatch")
    var ctx = _MatVecQ8Ctx(
        weights.q_weights.data_addr(),
        weights.scales.data_addr(),
        x.storage.data_addr(),
        out_y.storage.data_addr(),
        weights.cols,
        weights.blocks_per_row,
    )
    pal_pool_dispatch(_matvec_q8_worker, Int(Pointer(to=ctx)), weights.rows, 16, threads)
    keep(ctx)
    keep(weights)
    keep(x)
    keep(out_y)


def rmsnorm_simd(
    x: Pointer[Float32, ImmutAnyOrigin],
    weight: Pointer[Float32, ImmutAnyOrigin],
    out_ptr: Pointer[Float32, MutUntrackedOrigin],
    n: Int,
    eps: Float32 = 1e-5,
):
    """SIMD RMSNorm: `out[i] = (x[i] / sqrt(mean(x^2) + eps)) * weight[i]`."""
    var sq_v = SIMD[DType.float32, SIMD_F32_W](0.0)
    var i = 0
    while i + SIMD_F32_W <= n:
        var v = x.unsafe_offset(i).unsafe_load[width=SIMD_F32_W]()
        sq_v = v.fma(v, sq_v)
        i += SIMD_F32_W
    var sq = sq_v.reduce_add()
    while i < n:
        var v = x[unsafe_offset=i]
        sq += v * v
        i += 1
    var inv_rms = Float32(1.0) / sqrt(sq / Float32(n) + eps)
    var inv_v = SIMD[DType.float32, SIMD_F32_W](inv_rms)
    i = 0
    while i + SIMD_F32_W <= n:
        var vx = x.unsafe_offset(i).unsafe_load[width=SIMD_F32_W]()
        var vw = weight.unsafe_offset(i).unsafe_load[width=SIMD_F32_W]()
        out_ptr.unsafe_offset(i).unsafe_store[width=SIMD_F32_W](vx * inv_v * vw)
        i += SIMD_F32_W
    while i < n:
        out_ptr[unsafe_offset=i] = x[unsafe_offset=i] * inv_rms * weight[unsafe_offset=i]
        i += 1


def silu_simd(
    x: Pointer[Float32, ImmutAnyOrigin],
    out_ptr: Pointer[Float32, MutUntrackedOrigin],
    n: Int,
):
    """SiLU activation: `x / (1 + exp(-x))`."""
    for i in range(n):
        var v = x[unsafe_offset=i]
        out_ptr[unsafe_offset=i] = v / (Float32(1.0) + exp(-v))


def softmax_simd(
    x: Pointer[Float32, ImmutAnyOrigin],
    out_ptr: Pointer[Float32, MutUntrackedOrigin],
    n: Int,
):
    """Numerically stable max-shifted Softmax."""
    if n <= 0:
        return
    var max_v = x[unsafe_offset=0]
    for i in range(1, n):
        if x[unsafe_offset=i] > max_v:
            max_v = x[unsafe_offset=i]
    var sum_exp: Float32 = 0.0
    for i in range(n):
        var e = exp(x[unsafe_offset=i] - max_v)
        out_ptr[unsafe_offset=i] = e
        sum_exp += e
    var inv_sum = Float32(1.0) / sum_exp if sum_exp > 0.0 else Float32(0.0)
    var inv_vec = SIMD[DType.float32, SIMD_F32_W](inv_sum)
    var i = 0
    while i + SIMD_F32_W <= n:
        var v = out_ptr.unsafe_offset(i).unsafe_load[width=SIMD_F32_W]()
        out_ptr.unsafe_offset(i).unsafe_store[width=SIMD_F32_W](v * inv_vec)
        i += SIMD_F32_W
    while i < n:
        out_ptr[unsafe_offset=i] = out_ptr[unsafe_offset=i] * inv_sum
        i += 1


def scaled_dot_product_attention(
    q: TensorF32, k: TensorF32, v: TensorF32, mut out: TensorF32, causal: Bool = False
) raises:
    """Single-head scaled dot-product attention: `softmax((Q @ K^T) / sqrt(d)) @ V`."""
    var seq_q = q.rows
    var seq_k = k.rows
    var dim = q.cols
    if k.cols != dim or v.rows != seq_k or v.cols != dim or out.rows != seq_q or out.cols != dim:
        raise Error("scaled_dot_product_attention shape mismatch")

    var inv_sqrt_d = Float32(1.0) / sqrt(Float32(dim))
    var scores = TensorF32(1, seq_k, False)
    var probs = TensorF32(1, seq_k, False)
    var q_ptr = q.read_ptr()
    var k_ptr = k.read_ptr()
    var v_ptr = v.read_ptr()
    var o_ptr = out.write_ptr()
    var sc_w = scores.write_ptr()
    var sc_r = scores.read_ptr()
    var pr_w = probs.write_ptr()
    var pr_r = probs.read_ptr()

    for qi in range(seq_q):
        var q_row = q_ptr.unsafe_offset(qi * dim)
        for ki in range(seq_k):
            if causal and ki > qi:
                sc_w[unsafe_offset=ki] = -1e9
            else:
                sc_w[unsafe_offset=ki] = dot_f32_simd(q_row, k_ptr.unsafe_offset(ki * dim), dim) * inv_sqrt_d
        softmax_simd(sc_r, pr_w, seq_k)

        var out_row = o_ptr.unsafe_offset(qi * dim)
        for d in range(dim):
            out_row[unsafe_offset=d] = 0.0
        for ki in range(seq_k):
            var p_w = pr_r[unsafe_offset=ki]
            var pv = SIMD[DType.float32, SIMD_F32_W](p_w)
            var v_row = v_ptr.unsafe_offset(ki * dim)
            var d = 0
            while d + SIMD_F32_W <= dim:
                var acc = out_row.unsafe_offset(d).unsafe_load[width=SIMD_F32_W]()
                var vv = v_row.unsafe_offset(d).unsafe_load[width=SIMD_F32_W]()
                out_row.unsafe_offset(d).unsafe_store[width=SIMD_F32_W](vv.fma(pv, acc))
                d += SIMD_F32_W
            while d < dim:
                out_row[unsafe_offset=d] += p_w * v_row[unsafe_offset=d]
                d += 1
