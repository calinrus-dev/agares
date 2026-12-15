#define _POSIX_C_SOURCE 200809L

#include "aga_max.h"
#include "aga_net.h"
#include "aga_pal.h"

#include <dlfcn.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

_Static_assert(sizeof(AgaAccelInfo) == 168, "AgaAccelInfo ABI size mismatch");
_Static_assert(offsetof(AgaAccelInfo, cuda_vram_bytes) == 32, "AgaAccelInfo vram offset mismatch");
_Static_assert(offsetof(AgaAccelInfo, gpu_name) == 40, "AgaAccelInfo name offset mismatch");

#define AGA_CU_ATTR_MAJOR 75
#define AGA_CU_ATTR_MINOR 76
#define AGA_MAX_JSON_RESP (8ULL * 1024ULL * 1024ULL)

static void* g_cuda_lib = NULL;
static void* g_nvrtc_lib = NULL;
static void* g_vulkan_lib = NULL;

typedef int (*FnCuInit)(unsigned int flags);
typedef int (*FnCuDeviceGetCount)(int* count);
typedef int (*FnCuDeviceGet)(int* dev, int ordinal);
typedef int (*FnCuDeviceGetName)(char* name, int len, int dev);
typedef int (*FnCuDeviceTotalMem)(size_t* bytes, int dev);
typedef int (*FnCuDeviceGetAttribute)(int* pi, int attrib, int dev);

typedef int (*FnNvrtcVersion)(int* major, int* minor);
typedef int (*FnVkEnumInstanceVersion)(uint32_t* api_version);

static void aga_probe_cuda(AgaAccelInfo* info) {
    if (g_cuda_lib == NULL) {
        g_cuda_lib = dlopen("libcuda.so.1", RTLD_NOW | RTLD_LOCAL);
    }
    void* lib = g_cuda_lib;
    if (lib == NULL) {
        return;
    }
    FnCuInit cu_init = (FnCuInit)dlsym(lib, "cuInit");
    FnCuDeviceGetCount cu_cnt = (FnCuDeviceGetCount)dlsym(lib, "cuDeviceGetCount");
    FnCuDeviceGet cu_get = (FnCuDeviceGet)dlsym(lib, "cuDeviceGet");
    FnCuDeviceGetName cu_name = (FnCuDeviceGetName)dlsym(lib, "cuDeviceGetName");
    FnCuDeviceTotalMem cu_mem = (FnCuDeviceTotalMem)dlsym(lib, "cuDeviceTotalMem_v2");
    if (cu_mem == NULL) {
        cu_mem = (FnCuDeviceTotalMem)dlsym(lib, "cuDeviceTotalMem");
    }
    FnCuDeviceGetAttribute cu_attr = (FnCuDeviceGetAttribute)dlsym(lib, "cuDeviceGetAttribute");

    int count = 0;
    if (cu_init && cu_cnt && cu_init(0u) == 0 && cu_cnt(&count) == 0 && count > 0) {
        info->caps_mask |= AGA_CAP_CUDA;
        info->cuda_device_count = (uint32_t)count;
        int dev = 0;
        if (cu_get && cu_get(&dev, 0) == 0) {
            if (cu_name) {
                (void)cu_name((char*)info->gpu_name, (int)sizeof(info->gpu_name) - 1, dev);
            }
            if (cu_mem) {
                size_t bytes = 0;
                if (cu_mem(&bytes, dev) == 0) {
                    info->cuda_vram_bytes = (uint64_t)bytes;
                }
            }
            if (cu_attr) {
                int maj = 0, min = 0;
                if (cu_attr(&maj, AGA_CU_ATTR_MAJOR, dev) == 0) {
                    info->cuda_sm_major = (uint32_t)maj;
                }
                if (cu_attr(&min, AGA_CU_ATTR_MINOR, dev) == 0) {
                    info->cuda_sm_minor = (uint32_t)min;
                }
            }
        }
    }
}

static void aga_probe_nvrtc(AgaAccelInfo* info) {
    if (g_nvrtc_lib == NULL) {
        const char* candidates[] = {"libnvrtc.so", "libnvrtc.so.13", "libnvrtc.so.12"};
        for (size_t i = 0; i < sizeof(candidates) / sizeof(candidates[0]); ++i) {
            g_nvrtc_lib = dlopen(candidates[i], RTLD_NOW | RTLD_LOCAL);
            if (g_nvrtc_lib != NULL) {
                break;
            }
        }
    }
    void* lib = g_nvrtc_lib;
    if (lib == NULL) {
        return;
    }
    FnNvrtcVersion ver = (FnNvrtcVersion)dlsym(lib, "nvrtcVersion");
    int maj = 0, min = 0;
    if (ver && ver(&maj, &min) == 0) {
        info->caps_mask |= AGA_CAP_NVRTC;
        info->nvrtc_major = (uint32_t)maj;
        info->nvrtc_minor = (uint32_t)min;
    }
}

static void aga_probe_vulkan(AgaAccelInfo* info) {
    if (g_vulkan_lib == NULL) {
        g_vulkan_lib = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
    }
    void* lib = g_vulkan_lib;
    if (lib == NULL) {
        return;
    }
    FnVkEnumInstanceVersion fn = (FnVkEnumInstanceVersion)dlsym(lib, "vkEnumerateInstanceVersion");
    uint32_t api_ver = (1u << 22);
    if (fn != NULL && fn(&api_ver) == 0) {
        info->caps_mask |= AGA_CAP_VULKAN;
        info->vulkan_major = (api_ver >> 22) & 0x7fu;
        info->vulkan_minor = (api_ver >> 12) & 0x3ffu;
    } else {
        info->caps_mask |= AGA_CAP_VULKAN;
        info->vulkan_major = 1u;
        info->vulkan_minor = 0u;
    }
}

static void aga_probe_max_serve(const char* host, uint32_t port, AgaAccelInfo* info) {
    if (host == NULL || host[0] == '\0' || port == 0u || port > 65535u) {
        return;
    }
    char req[256];
    int n = snprintf(
        req,
        sizeof(req),
        "GET /v1/models HTTP/1.1\r\nHost: %s:%u\r\nConnection: close\r\n\r\n",
        host,
        port
    );
    if (n <= 0 || (size_t)n >= sizeof(req)) {
        return;
    }
    uint8_t* resp = NULL;
    uint64_t resp_len = 0u;
    int32_t rc = aga_net_exchange(
        host,
        port,
        0u,
        (const uint8_t*)req,
        (uint64_t)n,
        150u,
        65536u,
        &resp,
        &resp_len
    );
    if (rc == AGA_NET_OK && resp != NULL && resp_len >= 12u) {
        if (memcmp(resp, "HTTP/1.", 7) == 0 &&
            (memcmp(resp + 9, "200", 3) == 0 || memcmp(resp + 9, "401", 3) == 0)) {
            info->caps_mask |= AGA_CAP_MAX_SERVE;
        }
    }
    aga_free_aligned(resp);
}

int32_t aga_accel_probe(const char* max_host, uint32_t max_port, AgaAccelInfo* out_info) {
    if (out_info == NULL) {
        return AGA_PAL_ERR_INVALID;
    }
    memset(out_info, 0, sizeof(*out_info));
    if (aga_net_tls_available()) {
        out_info->caps_mask |= AGA_CAP_TLS;
    }
    aga_probe_cuda(out_info);
    aga_probe_nvrtc(out_info);
    aga_probe_vulkan(out_info);
    if (max_host != NULL && max_host[0] != '\0' && max_port > 0u) {
        aga_probe_max_serve(max_host, max_port, out_info);
    }
    return AGA_PAL_OK;
}

int32_t aga_max_http_post_json(
    const char*    host,
    uint32_t       port,
    const char*    path,
    const uint8_t* json_body,
    uint64_t       json_len,
    uint32_t       timeout_ms,
    uint8_t**      out_resp,
    uint64_t*      out_resp_len
) {
    if (host == NULL || path == NULL || json_body == NULL || json_len == 0u ||
        out_resp == NULL || out_resp_len == NULL) {
        return AGA_NET_ERR_INVALID;
    }

    char header[512];
    int hlen = snprintf(
        header,
        sizeof(header),
        "POST %s HTTP/1.1\r\n"
        "Host: %s:%u\r\n"
        "Content-Type: application/json\r\n"
        "Content-Length: %llu\r\n"
        "Connection: close\r\n\r\n",
        path,
        host,
        port,
        (unsigned long long)json_len
    );
    if (hlen <= 0 || (size_t)hlen >= sizeof(header)) {
        return AGA_NET_ERR_INVALID;
    }

    uint64_t total_len = (uint64_t)hlen + json_len;
    uint8_t* req = (uint8_t*)aga_alloc_aligned(total_len, 64u);
    if (req == NULL) {
        return AGA_NET_ERR_ALLOC;
    }
    memcpy(req, header, (size_t)hlen);
    memcpy(req + hlen, json_body, (size_t)json_len);

    int32_t rc = aga_net_exchange(
        host,
        port,
        0u,
        req,
        total_len,
        timeout_ms == 0u ? 10000u : timeout_ms,
        AGA_MAX_JSON_RESP,
        out_resp,
        out_resp_len
    );
    aga_free_aligned(req);
    return rc;
}
