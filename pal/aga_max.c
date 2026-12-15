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

typedef int      CUresult;
typedef int      CUdevice;
typedef void*    CUcontext;
typedef void*    CUmodule;
typedef void*    CUfunction;
typedef uint64_t CUdeviceptr;
typedef void*    nvrtcProgram;
typedef int      nvrtcResult;

typedef CUresult (*FnCuInit)(unsigned int);
typedef CUresult (*FnCuDeviceGetCount)(int*);
typedef CUresult (*FnCuDeviceGet)(CUdevice*, int);
typedef CUresult (*FnCuDeviceGetName)(char*, int, CUdevice);
typedef CUresult (*FnCuDeviceTotalMem)(size_t*, CUdevice);
typedef CUresult (*FnCuDeviceGetAttribute)(int*, int, CUdevice);
typedef CUresult (*FnCuPrimaryCtxRetain)(CUcontext*, CUdevice);
typedef CUresult (*FnCuPrimaryCtxRelease)(CUdevice);
typedef CUresult (*FnCuCtxSetCurrent)(CUcontext);
typedef CUresult (*FnCuMemAlloc)(CUdeviceptr*, size_t);
typedef CUresult (*FnCuMemFree)(CUdeviceptr);
typedef CUresult (*FnCuMemcpyHtoD)(CUdeviceptr, const void*, size_t);
typedef CUresult (*FnCuMemcpyDtoH)(void*, CUdeviceptr, size_t);
typedef CUresult (*FnCuModuleLoadData)(CUmodule*, const void*);
typedef CUresult (*FnCuModuleUnload)(CUmodule);
typedef CUresult (*FnCuModuleGetFunction)(CUfunction*, CUmodule, const char*);
typedef CUresult (*FnCuLaunchKernel)(
    CUfunction, unsigned int, unsigned int, unsigned int,
    unsigned int, unsigned int, unsigned int,
    unsigned int, void*, void**, void**
);
typedef CUresult (*FnCuCtxSync)(void);

typedef nvrtcResult (*FnNvrtcVersion)(int*, int*);
typedef nvrtcResult (*FnNvrtcCreateProgram)(nvrtcProgram*, const char*, const char*, int, const char* const*, const char* const*);
typedef nvrtcResult (*FnNvrtcDestroyProgram)(nvrtcProgram*);
typedef nvrtcResult (*FnNvrtcCompileProgram)(nvrtcProgram, int, const char* const*);
typedef nvrtcResult (*FnNvrtcGetPTXSize)(nvrtcProgram, size_t*);
typedef nvrtcResult (*FnNvrtcGetPTX)(nvrtcProgram, char*);

typedef int (*FnVkEnumInstanceVersion)(uint32_t*);

static void* g_cuda_lib = NULL;
static void* g_nvrtc_lib = NULL;
static void* g_vulkan_lib = NULL;

typedef struct {
    uint32_t               ready;
    CUdevice               dev;
    CUcontext              ctx;
    CUmodule               mod;
    CUfunction             fn_gemv_f32;
    int                    sm_major;
    int                    sm_minor;
    FnCuPrimaryCtxRetain   primary_retain;
    FnCuPrimaryCtxRelease  primary_release;
    FnCuCtxSetCurrent      ctx_set;
    FnCuMemAlloc           mem_alloc;
    FnCuMemFree            mem_free;
    FnCuMemcpyHtoD         htod;
    FnCuMemcpyDtoH         dtoh;
    FnCuModuleLoadData     mod_load;
    FnCuModuleUnload       mod_unload;
    FnCuModuleGetFunction  mod_get_fn;
    FnCuLaunchKernel       launch;
    FnCuCtxSync            sync;
} AgaGpuState;

static AgaGpuState g_gpu;

/* Vectorized float4 (128-bit coalesced) warp-reduced F32 GEMV kernel compiled JIT via NVRTC. */
static const char AGA_CUDA_GEMV_SRC[] =
"extern \"C\" __global__ void aga_k_gemv_f32(\n"
"    const float* __restrict__ W,\n"
"    const float* __restrict__ x,\n"
"    float* __restrict__ y,\n"
"    unsigned int rows,\n"
"    unsigned int cols\n"
") {\n"
"    unsigned int row = blockIdx.x;\n"
"    if (row >= rows) return;\n"
"    const float* wrow = W + (size_t)row * (size_t)cols;\n"
"    float sum = 0.0f;\n"
"    unsigned int vec_cols = cols >> 2u;\n"
"    const float4* w4 = (const float4*)wrow;\n"
"    const float4* x4 = (const float4*)x;\n"
"    for (unsigned int c = threadIdx.x; c < vec_cols; c += blockDim.x) {\n"
"        float4 wv = w4[c];\n"
"        float4 xv = x4[c];\n"
"        sum = fmaf(wv.x, xv.x, sum);\n"
"        sum = fmaf(wv.y, xv.y, sum);\n"
"        sum = fmaf(wv.z, xv.z, sum);\n"
"        sum = fmaf(wv.w, xv.w, sum);\n"
"    }\n"
"    for (unsigned int c = (vec_cols << 2u) + threadIdx.x; c < cols; c += blockDim.x) {\n"
"        sum = fmaf(wrow[c], x[c], sum);\n"
"    }\n"
"    for (int off = 16; off > 0; off >>= 1) {\n"
"        sum += __shfl_down_sync(0xffffffffu, sum, off);\n"
"    }\n"
"    __shared__ float warp_sums[8];\n"
"    unsigned int lane = threadIdx.x & 31u;\n"
"    unsigned int wid  = threadIdx.x >> 5u;\n"
"    if (lane == 0u) warp_sums[wid] = sum;\n"
"    __syncthreads();\n"
"    if (wid == 0u) {\n"
"        float val = (lane < (blockDim.x >> 5u)) ? warp_sums[lane] : 0.0f;\n"
"        for (int off = 16; off > 0; off >>= 1) {\n"
"            val += __shfl_down_sync(0xffffffffu, val, off);\n"
"        }\n"
"        if (lane == 0u) y[row] = val;\n"
"    }\n"
"}\n";

static uint64_t aga_fnv1a_cstr(const char* s) {
    uint64_t h = 14695981039346656037ULL;
    for (const uint8_t* p = (const uint8_t*)s; *p != 0u; ++p) {
        h ^= (uint64_t)(*p);
        h *= 1099511628211ULL;
    }
    return h;
}

static void aga_probe_cuda(AgaAccelInfo* info) {
    if (g_cuda_lib == NULL) g_cuda_lib = dlopen("libcuda.so.1", RTLD_NOW | RTLD_LOCAL);
    if (g_cuda_lib == NULL) return;

    FnCuInit cu_init = (FnCuInit)dlsym(g_cuda_lib, "cuInit");
    FnCuDeviceGetCount cu_cnt = (FnCuDeviceGetCount)dlsym(g_cuda_lib, "cuDeviceGetCount");
    FnCuDeviceGet cu_get = (FnCuDeviceGet)dlsym(g_cuda_lib, "cuDeviceGet");
    FnCuDeviceGetName cu_name = (FnCuDeviceGetName)dlsym(g_cuda_lib, "cuDeviceGetName");
    FnCuDeviceTotalMem cu_mem = (FnCuDeviceTotalMem)dlsym(g_cuda_lib, "cuDeviceTotalMem_v2");
    if (!cu_mem) cu_mem = (FnCuDeviceTotalMem)dlsym(g_cuda_lib, "cuDeviceTotalMem");
    FnCuDeviceGetAttribute cu_attr = (FnCuDeviceGetAttribute)dlsym(g_cuda_lib, "cuDeviceGetAttribute");

    int count = 0;
    if (cu_init && cu_cnt && cu_init(0u) == 0 && cu_cnt(&count) == 0 && count > 0) {
        info->caps_mask |= AGA_CAP_CUDA;
        info->cuda_device_count = (uint32_t)count;
        int dev = 0;
        if (cu_get && cu_get(&dev, 0) == 0) {
            if (cu_name) (void)cu_name((char*)info->gpu_name, (int)sizeof(info->gpu_name) - 1, dev);
            if (cu_mem) {
                size_t bytes = 0;
                if (cu_mem(&bytes, dev) == 0) info->cuda_vram_bytes = (uint64_t)bytes;
            }
            if (cu_attr) {
                int maj = 0, min = 0;
                if (cu_attr(&maj, AGA_CU_ATTR_MAJOR, dev) == 0) info->cuda_sm_major = (uint32_t)maj;
                if (cu_attr(&min, AGA_CU_ATTR_MINOR, dev) == 0) info->cuda_sm_minor = (uint32_t)min;
            }
        }
    }
}

static void aga_probe_nvrtc(AgaAccelInfo* info) {
    if (g_nvrtc_lib == NULL) {
        const char* candidates[] = {"libnvrtc.so", "libnvrtc.so.13", "libnvrtc.so.12"};
        for (size_t i = 0; i < sizeof(candidates) / sizeof(candidates[0]); ++i) {
            g_nvrtc_lib = dlopen(candidates[i], RTLD_NOW | RTLD_LOCAL);
            if (g_nvrtc_lib != NULL) break;
        }
    }
    if (g_nvrtc_lib == NULL) return;
    FnNvrtcVersion ver = (FnNvrtcVersion)dlsym(g_nvrtc_lib, "nvrtcVersion");
    int maj = 0, min = 0;
    if (ver && ver(&maj, &min) == 0) {
        info->caps_mask |= AGA_CAP_NVRTC;
        info->nvrtc_major = (uint32_t)maj;
        info->nvrtc_minor = (uint32_t)min;
    }
}

static void aga_probe_vulkan(AgaAccelInfo* info) {
    if (g_vulkan_lib == NULL) g_vulkan_lib = dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
    if (g_vulkan_lib == NULL) return;
    FnVkEnumInstanceVersion fn = (FnVkEnumInstanceVersion)dlsym(g_vulkan_lib, "vkEnumerateInstanceVersion");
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
    if (host == NULL || host[0] == '\0' || port == 0u || port > 65535u) return;
    char req[256];
    int n = snprintf(req, sizeof(req), "GET /v1/models HTTP/1.1\r\nHost: %s:%u\r\nConnection: close\r\n\r\n", host, port);
    if (n <= 0 || (size_t)n >= sizeof(req)) return;
    uint8_t* resp = NULL;
    uint64_t resp_len = 0u;
    int32_t rc = aga_net_exchange(host, port, 0u, (const uint8_t*)req, (uint64_t)n, 150u, 65536u, &resp, &resp_len);
    if (rc == AGA_NET_OK && resp != NULL && resp_len >= 12u) {
        if (memcmp(resp, "HTTP/1.", 7) == 0 && (memcmp(resp + 9, "200", 3) == 0 || memcmp(resp + 9, "401", 3) == 0)) {
            info->caps_mask |= AGA_CAP_MAX_SERVE;
        }
    }
    aga_free_aligned(resp);
}

int32_t aga_accel_probe(const char* max_host, uint32_t max_port, AgaAccelInfo* out_info) {
    if (out_info == NULL) return AGA_PAL_ERR_INVALID;
    memset(out_info, 0, sizeof(*out_info));
    if (aga_net_tls_available()) out_info->caps_mask |= AGA_CAP_TLS;
    aga_probe_cuda(out_info);
    aga_probe_nvrtc(out_info);
    aga_probe_vulkan(out_info);
    if (max_host != NULL && max_host[0] != '\0' && max_port > 0u) {
        aga_probe_max_serve(max_host, max_port, out_info);
    }
    return AGA_PAL_OK;
}

static int32_t aga_gpu_ensure_init(void) {
    if (g_gpu.ready) {
        (void)g_gpu.ctx_set(g_gpu.ctx);
        return AGA_PAL_OK;
    }
    AgaAccelInfo info;
    memset(&info, 0, sizeof(info));
    aga_probe_cuda(&info);
    aga_probe_nvrtc(&info);
    if (!(info.caps_mask & AGA_CAP_CUDA) || !(info.caps_mask & AGA_CAP_NVRTC)) {
        return AGA_PAL_ERR_IO;
    }

    FnCuDeviceGet cu_get = (FnCuDeviceGet)dlsym(g_cuda_lib, "cuDeviceGet");
    g_gpu.primary_retain = (FnCuPrimaryCtxRetain)dlsym(g_cuda_lib, "cuDevicePrimaryCtxRetain");
    g_gpu.primary_release = (FnCuPrimaryCtxRelease)dlsym(g_cuda_lib, "cuDevicePrimaryCtxRelease");
    g_gpu.ctx_set = (FnCuCtxSetCurrent)dlsym(g_cuda_lib, "cuCtxSetCurrent");
    g_gpu.mem_alloc = (FnCuMemAlloc)dlsym(g_cuda_lib, "cuMemAlloc_v2");
    if (!g_gpu.mem_alloc) g_gpu.mem_alloc = (FnCuMemAlloc)dlsym(g_cuda_lib, "cuMemAlloc");
    g_gpu.mem_free = (FnCuMemFree)dlsym(g_cuda_lib, "cuMemFree_v2");
    if (!g_gpu.mem_free) g_gpu.mem_free = (FnCuMemFree)dlsym(g_cuda_lib, "cuMemFree");
    g_gpu.htod = (FnCuMemcpyHtoD)dlsym(g_cuda_lib, "cuMemcpyHtoD_v2");
    if (!g_gpu.htod) g_gpu.htod = (FnCuMemcpyHtoD)dlsym(g_cuda_lib, "cuMemcpyHtoD");
    g_gpu.dtoh = (FnCuMemcpyDtoH)dlsym(g_cuda_lib, "cuMemcpyDtoH_v2");
    if (!g_gpu.dtoh) g_gpu.dtoh = (FnCuMemcpyDtoH)dlsym(g_cuda_lib, "cuMemcpyDtoH");
    g_gpu.mod_load = (FnCuModuleLoadData)dlsym(g_cuda_lib, "cuModuleLoadData");
    g_gpu.mod_unload = (FnCuModuleUnload)dlsym(g_cuda_lib, "cuModuleUnload");
    g_gpu.mod_get_fn = (FnCuModuleGetFunction)dlsym(g_cuda_lib, "cuModuleGetFunction");
    g_gpu.launch = (FnCuLaunchKernel)dlsym(g_cuda_lib, "cuLaunchKernel");
    g_gpu.sync = (FnCuCtxSync)dlsym(g_cuda_lib, "cuCtxSynchronize");

    if (!cu_get || !g_gpu.primary_retain || !g_gpu.ctx_set || !g_gpu.mem_alloc ||
        !g_gpu.mem_free || !g_gpu.htod || !g_gpu.dtoh || !g_gpu.mod_load ||
        !g_gpu.mod_get_fn || !g_gpu.launch || !g_gpu.sync) {
        return AGA_PAL_ERR_IO;
    }

    if (cu_get(&g_gpu.dev, 0) != 0) return AGA_PAL_ERR_IO;
    if (g_gpu.primary_retain(&g_gpu.ctx, g_gpu.dev) != 0) return AGA_PAL_ERR_IO;
    if (g_gpu.ctx_set(g_gpu.ctx) != 0) return AGA_PAL_ERR_IO;
    g_gpu.sm_major = (int)info.cuda_sm_major;
    g_gpu.sm_minor = (int)info.cuda_sm_minor;

    /* Check FNV-1a PTX disk cache first (same pattern as Phoenix). */
    char cache_path[160];
    snprintf(
        cache_path,
        sizeof(cache_path),
        "/tmp/agares_ptx_sm%d%d_%016llx.ptx",
        g_gpu.sm_major,
        g_gpu.sm_minor,
        (unsigned long long)aga_fnv1a_cstr(AGA_CUDA_GEMV_SRC)
    );

    uint8_t* ptx_data = NULL;
    uint64_t ptx_size = 0u;
    uint32_t is_mmap = 0u;
    int loaded_from_cache = 0;

    if (aga_file_read_open(cache_path, &ptx_data, &ptx_size, &is_mmap) == AGA_PAL_OK && ptx_size > 16u) {
        char* nul_ptx = (char*)aga_alloc_zeroed(ptx_size + 1u, 64u);
        if (nul_ptx) {
            memcpy(nul_ptx, ptx_data, (size_t)ptx_size);
            if (g_gpu.mod_load(&g_gpu.mod, nul_ptx) == 0) {
                loaded_from_cache = 1;
            }
            aga_free_aligned(nul_ptx);
        }
        aga_file_read_close(ptx_data, ptx_size, is_mmap);
    }

    if (!loaded_from_cache) {
        FnNvrtcCreateProgram fn_create = (FnNvrtcCreateProgram)dlsym(g_nvrtc_lib, "nvrtcCreateProgram");
        FnNvrtcDestroyProgram fn_destroy = (FnNvrtcDestroyProgram)dlsym(g_nvrtc_lib, "nvrtcDestroyProgram");
        FnNvrtcCompileProgram fn_compile = (FnNvrtcCompileProgram)dlsym(g_nvrtc_lib, "nvrtcCompileProgram");
        FnNvrtcGetPTXSize fn_ptx_sz = (FnNvrtcGetPTXSize)dlsym(g_nvrtc_lib, "nvrtcGetPTXSize");
        FnNvrtcGetPTX fn_ptx = (FnNvrtcGetPTX)dlsym(g_nvrtc_lib, "nvrtcGetPTX");
        if (!fn_create || !fn_destroy || !fn_compile || !fn_ptx_sz || !fn_ptx) return AGA_PAL_ERR_IO;

        nvrtcProgram prog = NULL;
        if (fn_create(&prog, AGA_CUDA_GEMV_SRC, "agares_gemv.cu", 0, NULL, NULL) != 0) return AGA_PAL_ERR_IO;
        char arch_opt[64];
        snprintf(arch_opt, sizeof(arch_opt), "--gpu-architecture=compute_%d%d", g_gpu.sm_major, g_gpu.sm_minor);
        const char* opts[2] = { arch_opt, "--use_fast_math" };
        nvrtcResult crc = fn_compile(prog, 2, opts);
        if (crc != 0) {
            fn_destroy(&prog);
            return AGA_PAL_ERR_IO;
        }
        size_t sz = 0;
        fn_ptx_sz(prog, &sz);
        char* ptx = (char*)aga_alloc_zeroed((uint64_t)sz + 1u, 64u);
        if (!ptx) { fn_destroy(&prog); return AGA_PAL_ERR_ALLOC; }
        fn_ptx(prog, ptx);
        fn_destroy(&prog);

        (void)aga_file_write_all(cache_path, (const uint8_t*)ptx, (uint64_t)sz);
        CUresult mrc = g_gpu.mod_load(&g_gpu.mod, ptx);
        aga_free_aligned(ptx);
        if (mrc != 0) return AGA_PAL_ERR_IO;
    }

    if (g_gpu.mod_get_fn(&g_gpu.fn_gemv_f32, g_gpu.mod, "aga_k_gemv_f32") != 0) {
        return AGA_PAL_ERR_IO;
    }
    g_gpu.ready = 1u;
    return AGA_PAL_OK;
}

int32_t aga_gpu_matvec_f32(
    const float* w_host,
    const float* x_host,
    float*       y_host,
    uint32_t     rows,
    uint32_t     cols,
    uint32_t     iters,
    double*      out_vram_us,
    double*      out_pcie_us
) {
    if (!w_host || !x_host || !y_host || rows == 0u || cols == 0u) return AGA_PAL_ERR_INVALID;
    if (aga_gpu_ensure_init() != AGA_PAL_OK) return AGA_PAL_ERR_IO;

    size_t w_bytes = (size_t)rows * (size_t)cols * sizeof(float);
    size_t x_bytes = (size_t)cols * sizeof(float);
    size_t y_bytes = (size_t)rows * sizeof(float);
    uint32_t reps = iters == 0u ? 1u : iters;

    CUdeviceptr d_w = 0, d_x = 0, d_y = 0;
    if (g_gpu.mem_alloc(&d_w, w_bytes) != 0 ||
        g_gpu.mem_alloc(&d_x, x_bytes) != 0 ||
        g_gpu.mem_alloc(&d_y, y_bytes) != 0) {
        if (d_w) g_gpu.mem_free(d_w);
        if (d_x) g_gpu.mem_free(d_x);
        if (d_y) g_gpu.mem_free(d_y);
        return AGA_PAL_ERR_ALLOC;
    }

    uint64_t t_pcie0 = aga_time_ns();
    (void)g_gpu.htod(d_w, w_host, w_bytes);
    (void)g_gpu.htod(d_x, x_host, x_bytes);

    void* params[5] = { &d_w, &d_x, &d_y, &rows, &cols };
    /* Warmup launches to settle GPU P0 boost clocks before timing. */
    for (uint32_t w_i = 0u; w_i < 16u; ++w_i) {
        (void)g_gpu.launch(g_gpu.fn_gemv_f32, rows, 1u, 1u, 256u, 1u, 1u, 0u, NULL, params, NULL);
    }
    (void)g_gpu.sync();

    uint64_t t_vram0 = aga_time_ns();
    for (uint32_t i = 0u; i < reps; ++i) {
        (void)g_gpu.launch(g_gpu.fn_gemv_f32, rows, 1u, 1u, 256u, 1u, 1u, 0u, NULL, params, NULL);
    }
    (void)g_gpu.sync();
    uint64_t t_vram1 = aga_time_ns();

    (void)g_gpu.dtoh(y_host, d_y, y_bytes);
    uint64_t t_pcie1 = aga_time_ns();

    g_gpu.mem_free(d_y);
    g_gpu.mem_free(d_x);
    g_gpu.mem_free(d_w);

    if (out_vram_us) *out_vram_us = ((double)(t_vram1 - t_vram0) / 1000.0) / (double)reps;
    if (out_pcie_us) *out_pcie_us = (double)(t_pcie1 - t_pcie0) / 1000.0;
    return AGA_PAL_OK;
}

void aga_gpu_shutdown(void) {
    if (!g_gpu.ready) return;
    if (g_gpu.mod && g_gpu.mod_unload) (void)g_gpu.mod_unload(g_gpu.mod);
    if (g_gpu.primary_release) (void)g_gpu.primary_release(g_gpu.dev);
    memset(&g_gpu, 0, sizeof(g_gpu));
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
    if (hlen <= 0 || (size_t)hlen >= sizeof(header)) return AGA_NET_ERR_INVALID;

    uint64_t total_len = (uint64_t)hlen + json_len;
    uint8_t* req = (uint8_t*)aga_alloc_aligned(total_len, 64u);
    if (req == NULL) return AGA_NET_ERR_ALLOC;
    memcpy(req, header, (size_t)hlen);
    memcpy(req + hlen, json_body, (size_t)json_len);

    int32_t rc = aga_net_exchange(
        host, port, 0u, req, total_len, timeout_ms == 0u ? 10000u : timeout_ms, AGA_MAX_JSON_RESP, out_resp, out_resp_len
    );
    aga_free_aligned(req);
    return rc;
}
