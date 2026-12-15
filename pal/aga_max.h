#ifndef AGARES_MAX_H
#define AGARES_MAX_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Agares Hardware Accelerator, Runtime-Loaded CUDA/NVRTC GPU Compute & Modular MAX Bridge.
 * Zero link-time CUDA/Vulkan/MAX dependencies; degrades cleanly on CPU-only hosts.
 */

#define AGA_CAP_TLS        (1u << 0)
#define AGA_CAP_CUDA       (1u << 1)
#define AGA_CAP_NVRTC      (1u << 2)
#define AGA_CAP_VULKAN     (1u << 3)
#define AGA_CAP_MAX_SERVE  (1u << 4)

typedef struct {
    uint32_t caps_mask;
    uint32_t cuda_device_count;
    uint32_t cuda_sm_major;
    uint32_t cuda_sm_minor;
    uint32_t nvrtc_major;
    uint32_t nvrtc_minor;
    uint32_t vulkan_major;
    uint32_t vulkan_minor;
    uint64_t cuda_vram_bytes;
    uint8_t  gpu_name[128];
} AgaAccelInfo;

/* Probes TLS, CUDA Driver, NVRTC, Vulkan loader, and local Modular MAX endpoint. */
int32_t aga_accel_probe(const char* max_host, uint32_t max_port, AgaAccelInfo* out_info);

/*
 * Executes warp-reduced F32 GEMV (`y = W @ x`) on GPU via runtime dlopen CUDA + NVRTC JIT
 * (SM-targeted PTX cached on disk by FNV-1a source hash). Returns 0 on success.
 */
int32_t aga_gpu_matvec_f32(
    const float* w_host,
    const float* x_host,
    float*       y_host,
    uint32_t     rows,
    uint32_t     cols,
    uint32_t     iters,
    double*      out_vram_us,
    double*      out_pcie_us
);

/* Releases cached CUDA module/context resources (safe no-op if unused). */
void aga_gpu_shutdown(void);

/*
 * Sends an HTTP/1.1 JSON POST request to a local Modular MAX Serve endpoint.
 * Allocates *out_resp via aga_alloc_aligned; caller frees with aga_free_aligned.
 */
int32_t aga_max_http_post_json(
    const char*    host,
    uint32_t       port,
    const char*    path,
    const uint8_t* json_body,
    uint64_t       json_len,
    uint32_t       timeout_ms,
    uint8_t**      out_resp,
    uint64_t*      out_resp_len
);

#ifdef __cplusplus
}
#endif

#endif /* AGARES_MAX_H */
