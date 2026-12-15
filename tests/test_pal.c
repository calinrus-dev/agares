#define _POSIX_C_SOURCE 200809L

#include "aga_max.h"
#include "aga_net.h"
#include "aga_pal.h"
#include "aga_window.h"

#include <assert.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

typedef struct {
    _Atomic uint64_t sum;
    uint32_t         visited[1024];
} PoolTestCtx;

static void pool_worker_cb(uint32_t start, uint32_t end, uint32_t worker_id, void* raw_ctx) {
    PoolTestCtx* ctx = (PoolTestCtx*)raw_ctx;
    (void)worker_id;
    uint64_t local = 0u;
    for (uint32_t i = start; i < end; ++i) {
        ctx->visited[i] += 1u;
        local += (uint64_t)(i + 1u);
    }
    atomic_fetch_add_explicit(&ctx->sum, local, memory_order_relaxed);
}

static void test_aligned_and_cow_dlpack(void) {
    void* p = aga_alloc_zeroed(4096u, 64u);
    assert(p != NULL);
    assert(((uintptr_t)p & 63u) == 0u);
    aga_free_aligned(p);

    void* blk = aga_buf_alloc(2048u, 64u, 1u);
    assert(blk != NULL);
    assert(aga_buf_refcount(blk) == 1);
    assert(aga_buf_size(blk) == 2048u);
    assert(((uintptr_t)aga_buf_data(blk) & 63u) == 0u);

    aga_buf_retain(blk);
    assert(aga_buf_refcount(blk) == 2);

    int64_t shape[2] = {16, 32};
    int64_t strides[2] = {32, 1};
    AgaDLManagedTensorVersioned* dl = aga_dlpack_export_buffer(
        blk,
        0u,
        AGA_KDL_CPU,
        0,
        AGA_DLPACK_FLOAT,
        32u,
        2,
        shape,
        strides,
        0u
    );
    assert(dl != NULL);
    assert(dl->version.major == 1u && dl->version.minor == 0u);
    assert(dl->dl_tensor.ndim == 2);
    assert(dl->dl_tensor.shape[0] == 16 && dl->dl_tensor.shape[1] == 32);
    assert(aga_buf_refcount(blk) == 3);

    aga_dlpack_consume_and_release(dl);
    assert(aga_buf_refcount(blk) == 2);
    aga_buf_release(blk);
    assert(aga_buf_refcount(blk) == 1);
    aga_buf_release(blk);
}

static void pool_recursive_cb(uint32_t start, uint32_t end, uint32_t worker_id, void* raw_ctx) {
    (void)worker_id;
    PoolTestCtx* inner = (PoolTestCtx*)raw_ctx;
    aga_pool_dispatch(pool_worker_cb, inner, end - start, 1u, 4u);
}

static void test_work_pool(void) {
    assert(aga_pool_init(4u) == AGA_PAL_OK);
    assert(aga_pool_thread_count() >= 1u);

    for (int iter = 0; iter < 16; ++iter) {
        PoolTestCtx ctx;
        memset(&ctx, 0, sizeof(ctx));
        atomic_init(&ctx.sum, 0u);

        aga_pool_dispatch(pool_worker_cb, &ctx, 1024u, 16u, 4u);
        uint64_t expected = (1024ULL * 1025ULL) / 2ULL;
        assert(atomic_load(&ctx.sum) == expected);
        for (uint32_t i = 0u; i < 1024u; ++i) {
            assert(ctx.visited[i] == 1u);
        }
    }

    /* Recursive dispatch from inside a worker must run inline without deadlock. */
    PoolTestCtx inner;
    memset(&inner, 0, sizeof(inner));
    atomic_init(&inner.sum, 0u);
    aga_pool_dispatch(pool_recursive_cb, &inner, 16u, 4u, 4u);
    assert(inner.visited[0] == 4u && inner.visited[3] == 4u);

    aga_pool_shutdown();
}

static void test_file_io(void) {
    char path[128];
    snprintf(path, sizeof(path), "/tmp/agares_pal_test_%ld.txt", (long)getpid());
    const char* msg = "<html><body>Agares PAL C11 test</body></html>";
    uint64_t len = (uint64_t)strlen(msg);

    assert(aga_file_write_all(path, (const uint8_t*)msg, len) == AGA_PAL_OK);

    uint8_t* data = NULL;
    uint64_t sz = 0u;
    uint32_t is_mmap = 0u;
    assert(aga_file_read_open(path, &data, &sz, &is_mmap) == AGA_PAL_OK);
    assert(sz == len);
    assert(is_mmap == 1u);
    assert(memcmp(data, msg, (size_t)len) == 0);
    aga_file_read_close(data, sz, is_mmap);

    /* Empty regular file fallback (must not mmap 0 bytes). */
    assert(aga_file_write_all(path, (const uint8_t*)"", 0u) == AGA_PAL_OK);
    assert(aga_file_read_open(path, &data, &sz, &is_mmap) == AGA_PAL_OK);
    assert(sz == 0u);
    assert(is_mmap == 0u);
    aga_file_read_close(data, sz, is_mmap);

    unlink(path);
}

static void test_accel_and_net_guards(void) {
    assert(aga_accel_probe(NULL, 0u, NULL) == AGA_PAL_ERR_INVALID);
    assert(aga_gpu_matvec_f32(NULL, NULL, NULL, 0u, 0u, 1u, NULL, NULL) == AGA_PAL_ERR_INVALID);
    assert(aga_win_open(0u, 0u, "bad") == NULL);
    assert(aga_win_backend(NULL) == AGA_WIN_BACKEND_NONE);
    assert(aga_cpu_count() >= 1u);
    assert(aga_time_ns() > 0u);

    uint8_t* resp = NULL;
    uint64_t resp_len = 0u;
    assert(aga_net_exchange("", 80u, 0u, (const uint8_t*)"GET /", 5u, 100u, 1024u, &resp, &resp_len) == AGA_NET_ERR_INVALID);
    assert(aga_max_http_post_json(NULL, 8000u, "/v1/chat/completions", (const uint8_t*)"{}", 2u, 100u, &resp, &resp_len) == AGA_NET_ERR_INVALID);
    assert(resp == NULL);

    /* Real gzip decompression test ("hello agares" gzipped via RFC 1952). */
    if (aga_net_codec_caps() & AGA_ENC_CAP_GZIP) {
        static const uint8_t gz_hello[] = {
            0x1f, 0x8b, 0x08, 0x00, 0x00, 0x00, 0x00, 0x00, 0x02, 0xff,
            0xcb, 0x48, 0xcd, 0xc9, 0xc9, 0x57, 0x48, 0x4c, 0x4f, 0x2c,
            0x4a, 0x2d, 0x06, 0x00, 0xb8, 0x1f, 0x21, 0x2e, 0x0c, 0x00,
            0x00, 0x00
        };
        uint8_t* dec = NULL;
        uint64_t dec_len = 0u;
        assert(aga_net_decompress(AGA_ENC_GZIP, gz_hello, sizeof(gz_hello), 1024u, &dec, &dec_len) == AGA_NET_OK);
        assert(dec_len == 12u);
        assert(memcmp(dec, "hello agares", 12u) == 0);
        aga_free_aligned(dec);
    }
}

int main(void) {
    test_aligned_and_cow_dlpack();
    test_work_pool();
    test_file_io();
    test_accel_and_net_guards();
    printf("PASS C11 PAL ASan/UBSan suite (cpus=%u, tls=%u, peak_rss=%llu KiB)\n",
           aga_cpu_count(),
           aga_net_tls_available(),
           (unsigned long long)aga_peak_rss_kb());
    return 0;
}
