#ifndef AGARES_MAX_H
#define AGARES_MAX_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Agares Hardware Accelerator & Modular MAX Runtime Bridge.
 * Uses runtime dlopen for CUDA/NVRTC/Vulkan and bounded local HTTP/IPC for Modular MAX Serve
 * so the core engine stays clean-room MIT/Apache-2.0 with zero proprietary link dependencies.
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

/* Probes TLS, CUDA Driver, NVRTC, Vulkan 1.3 loader, and local Modular MAX endpoint. */
int32_t aga_accel_probe(const char* max_host, uint32_t max_port, AgaAccelInfo* out_info);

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
