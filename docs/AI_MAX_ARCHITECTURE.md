# Local AI Inference & Modular MAX Architecture

Agares treats local AI inference as a first-class browser subsystem (`aga_ai` + `pal/aga_max.c`), built directly on top of the SoA DOM (`aga_dom`) and zero-copy 64B-aligned buffers (`aga_core`).

---

## Three-Tier Local Inference Strategy

| Tier | Execution Path | Latency Target | Use Cases | External Dependencies |
| :--- | :--- | :---: | :--- | :--- |
| **Tier 0: In-Process Mojo SIMD** | Pure Mojo 1.2 AVX2/NEON kernels inside `aga_ai` | `< 1 ms` | Semantic DOM ranking, omnibox & tab embeddings, local ad/tracker/phishing classifier, compact transformer layers (`F32` / `Q8_0`). | **None** (100% standalone `MIT OR Apache-2.0`) |
| **Tier 1: Zero-Copy DLPack v1.0** | `DLManagedTensorVersioned` (`kDLCPU` & `kDLCUDA`) | Zero-copy handoff | Passing RGBA8 viewport tiles, DOM token tensors, or KV/embedding buffers to MAX, CUDA, or PyTorch without serialization. | Runtime `dlopen` (`libcuda.so.1` for `kDLCUDA`) |
| **Tier 2: Modular MAX Serving Bridge** | `pal/aga_max.c` HTTP/IPC bridge to `max serve` / MAX Engine | Interactive streaming | Full local LLMs & VLMs (summarization, structured extraction, agentic page QA, multimodal viewport reasoning) running on GPU (e.g. RTX 3070 Ti). | Optional `max` Pixi env (`pixi run -e max ...`) or external `MAX_ENDPOINT` |

---

## 1. Semantic Tree Projection (`aga_dom.semantic`)

Legacy browser AI integrations serialize entire HTML documents (hundreds of kilobytes of `<div>` wrappers, inline SVGs, tracking scripts, and CSS) into LLM prompts. Agares projects its flat SoA `DomDocument` directly into a dense `SemanticTree`:

- Strips non-content subtrees (`<script>`, `<style>`, `<noscript>`, `<template>`, comments).
- Assigns compact semantic roles (`HEADING`, `LINK`, `BUTTON`, `INPUT`, `PARAGRAPH`, `LIST_ITEM`, `NAV`, `MAIN`, `IMAGE`) with source `node_idx` back-references so AI decisions map deterministically back to DOM nodes and `LayoutTree` bounding boxes.
- Enforces an explicit **token budget** (`--budget N`) while preserving document hierarchy (`title`, headings, primary links, and visible text) before truncating tail content.

## 2. In-Process Mojo SIMD Kernels (`aga_ai.tensor_ops`)

`aga_ai` implements freestanding Mojo 1.2 SIMD inference primitives with zero Python and zero external BLAS dependencies:

- **F32 SIMD Dot & GEMV (`dot_f32_simd`, `matvec_f32_simd`):** 8-wide FMA accumulation with horizontal vector reduction (`SIMD[DType.float32, 8]`) over 64B-aligned weight rows.
- **Q8_0 Block-32 Quantized GEMV (`quantize_q8_0`, `matvec_q8_0_simd`):** Symmetric per-block quantization (`32 x Int8` + `Float32` scale per block, matching GGUF/MAX Q8_0 layout) cutting weight memory bandwidth by ~3.5x while preserving sub-`1e-2` relative error against `Float64`.
- **Transformer Primitives:** `rmsnorm_simd`, `silu_simd`, `softmax_simd` (numerically stable max-shifted), and `scaled_dot_product_attention` (causal/bidirectional single-head and multi-head building blocks).
- **Local Semantic Scorer (`SemanticScorer`):** Deterministic byte/word hash-projection embedder + SIMD cosine similarity scoring over `SemanticTree` nodes, enabling instant local page search and relevance extraction without an external server.

## 3. Zero-Copy DLPack v1.0 (`aga_ai.dlpack_bridge`)

Both `aga_ai` tensor buffers and `aga_layout` RGBA8 rendered framebuffers share `aga_core.BufferRef` (atomic-refcounted 64B-aligned PAL memory). Calling `export_dlpack_f32` or `framebuffer.export_dlpack()` constructs an official `DLManagedTensorVersioned` v1.0 struct:

- Retains the underlying `AgaBufferBlock` refcount on export.
- Populates exact `shape`, element `strides`, `dtype` (`kDLFloat`/`kDLUInt`/`kDLInt`), and `device` (`kDLCPU` or `kDLCUDA`).
- Attaches a C11 deleter that frees the DLPack wrapper and decrements the buffer refcount when the consumer (MAX, PyTorch, JAX, or a native plugin) finishes.

## 4. Connecting Agares to Modular MAX (`pal/aga_max.c`)

Agares discovers a local Modular MAX server automatically via `AGARES_MAX_ENDPOINT` (default `http://127.0.0.1:8000`) or `--max-url`:

```bash
# Option A: Run Modular MAX in the opt-in Pixi environment (separate from core build)
pixi run -e max max serve --model <local-model-id>

# Query a page locally through Agares -> SemanticTree -> Modular MAX
./build/agares ai examples/welcome.html --query "Summarize the key architectural components" \
  --max-url http://127.0.0.1:8000

# Option B: Offline in-process Mojo SIMD semantic inference (no daemon required)
./build/agares ai examples/welcome.html --query "SIMD layout rasterizer"
```

When no MAX daemon is running, `agares devices` reports `MAX Serve: offline` cleanly and `agares ai` falls back to Tier 0 in-process Mojo SIMD inference without errors or crashes.
