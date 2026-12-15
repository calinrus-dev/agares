"""Standalone Agares Local AI & Modular MAX Package (`aga_ai`, depends on `aga_core` and `aga_dom`)."""

from .max_client import MaxClient, MaxInferenceResult, json_escape_string
from .semantic_engine import (
    EMBED_DIM,
    PageSafetySignals,
    RankedSemanticMatch,
    analyze_page_signals,
    embed_text_local,
    rank_semantic_nodes,
)
from .tensor_ops import (
    Q8_BLOCK_SIZE,
    Q8Matrix,
    SIMD_F32_W,
    TensorF32,
    cosine_similarity_simd,
    dot_f32_simd,
    matvec_f32_gpu,
    matvec_f32_simd,
    matvec_q8_0_simd,
    rmsnorm_simd,
    scaled_dot_product_attention,
    silu_simd,
    softmax_simd,
)
