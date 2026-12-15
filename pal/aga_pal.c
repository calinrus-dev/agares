#define _POSIX_C_SOURCE 200809L

#include "aga_pal.h"

#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/resource.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define AGA_MAX_POOL_THREADS  64u
#define AGA_WRITE_CHUNK_BYTES (4u * 1024u * 1024u)
#define AGA_READ_CHUNK_BYTES  (64u * 1024u)
#define AGA_MAX_PIPE_BYTES    (128u * 1024u * 1024u)

/* ---------- Aligned Allocation ---------- */

static uint64_t aga_sanitize_align(uint64_t alignment) {
    uint64_t a = alignment < 64u ? 64u : alignment;
    if ((a & (a - 1u)) != 0u) {
        uint64_t p = 64u;
        while (p < a && p < (1ULL << 20)) {
            p <<= 1u;
        }
        a = p;
    }
    return a;
}

void* aga_alloc_aligned(uint64_t byte_size, uint64_t alignment) {
    uint64_t size = byte_size == 0u ? 1u : byte_size;
    uint64_t align = aga_sanitize_align(alignment);
    void* ptr = NULL;
    if (posix_memalign(&ptr, (size_t)align, (size_t)size) != 0) {
        return NULL;
    }
    return ptr;
}

void* aga_alloc_zeroed(uint64_t byte_size, uint64_t alignment) {
    uint64_t size = byte_size == 0u ? 1u : byte_size;
    void* ptr = aga_alloc_aligned(size, alignment);
    if (ptr != NULL) {
        memset(ptr, 0, (size_t)size);
    }
    return ptr;
}

void aga_free_aligned(void* ptr) {
    free(ptr);
}

/* ---------- Clock & System Telemetry ---------- */

uint64_t aga_time_ns(void) {
    struct timespec ts;
    if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0) {
        return 0u;
    }
    return (uint64_t)ts.tv_sec * 1000000000ULL + (uint64_t)ts.tv_nsec;
}

uint32_t aga_cpu_count(void) {
    long n = sysconf(_SC_NPROCESSORS_ONLN);
    if (n < 1) {
        return 1u;
    }
    if (n > (long)AGA_MAX_POOL_THREADS) {
        return AGA_MAX_POOL_THREADS;
    }
    return (uint32_t)n;
}

uint64_t aga_peak_rss_kb(void) {
    struct rusage ru;
    if (getrusage(RUSAGE_SELF, &ru) != 0) {
        return 0u;
    }
    return ru.ru_maxrss > 0 ? (uint64_t)ru.ru_maxrss : 0u;
}

void aga_write_stderr(const uint8_t* data, uint64_t len) {
    if (data == NULL || len == 0u) {
        return;
    }
    uint64_t off = 0u;
    while (off < len) {
        ssize_t w = write(STDERR_FILENO, data + off, (size_t)(len - off));
        if (w > 0) {
            off += (uint64_t)w;
        } else if (w < 0 && errno == EINTR) {
            continue;
        } else {
            break;
        }
    }
}

void aga_exit(int32_t code) {
    aga_pool_shutdown();
    exit((int)code);
}

/* ---------- Persistent Hybrid-Core Work-Stealing Pool ---------- */

typedef struct {
    pthread_mutex_t mu;
    pthread_cond_t  work_cv;
    pthread_cond_t  done_cv;
    pthread_mutex_t dispatch_mu;

    pthread_t       workers[AGA_MAX_POOL_THREADS];
    uint32_t        worker_ids[AGA_MAX_POOL_THREADS];
    uint32_t        num_bg_workers;
    uint32_t        initialized;
    uint32_t        shutting_down;

    uint64_t        generation;
    uint32_t        active_bg_for_job;
    uint32_t        completed_bg;

    AgaWorkJobFn    fn;
    void*           ctx;
    uint32_t        item_count;
    uint32_t        grain_size;
    _Atomic uint32_t next_item;
} AgaThreadPool;

static AgaThreadPool g_pool;
static pthread_mutex_t g_pool_init_mu = PTHREAD_MUTEX_INITIALIZER;
static _Thread_local uint32_t g_in_pool_worker = 0u;

static void aga_pool_execute_loop(AgaThreadPool* p, uint32_t worker_id) {
    const uint32_t total = p->item_count;
    const uint32_t grain = p->grain_size == 0u ? 1u : p->grain_size;
    AgaWorkJobFn fn = p->fn;
    void* ctx = p->ctx;
    uint32_t prev_worker = g_in_pool_worker;
    g_in_pool_worker = 1u;
    for (;;) {
        uint32_t start = atomic_fetch_add_explicit(&p->next_item, grain, memory_order_relaxed);
        if (start >= total) {
            break;
        }
        uint32_t end = start + grain;
        if (end > total || end < start) {
            end = total;
        }
        fn(start, end, worker_id, ctx);
    }
    g_in_pool_worker = prev_worker;
}

static void* aga_pool_worker_main(void* arg) {
    uint32_t worker_id = *(uint32_t*)arg;
    uint64_t seen_gen = 0u;
    for (;;) {
        pthread_mutex_lock(&g_pool.mu);
        while (!g_pool.shutting_down &&
               (g_pool.generation == seen_gen || worker_id > g_pool.active_bg_for_job)) {
            pthread_cond_wait(&g_pool.work_cv, &g_pool.mu);
        }
        if (g_pool.shutting_down) {
            pthread_mutex_unlock(&g_pool.mu);
            break;
        }
        seen_gen = g_pool.generation;
        pthread_mutex_unlock(&g_pool.mu);

        aga_pool_execute_loop(&g_pool, worker_id);

        pthread_mutex_lock(&g_pool.mu);
        g_pool.completed_bg += 1u;
        if (g_pool.completed_bg == g_pool.active_bg_for_job) {
            pthread_cond_signal(&g_pool.done_cv);
        }
        pthread_mutex_unlock(&g_pool.mu);
    }
    return NULL;
}

int32_t aga_pool_init(uint32_t max_threads) {
    pthread_mutex_lock(&g_pool_init_mu);
    if (g_pool.initialized) {
        pthread_mutex_unlock(&g_pool_init_mu);
        return AGA_PAL_OK;
    }

    uint32_t target = max_threads == 0u ? aga_cpu_count() : max_threads;
    if (target < 1u) {
        target = 1u;
    }
    if (target > AGA_MAX_POOL_THREADS) {
        target = AGA_MAX_POOL_THREADS;
    }

    memset(&g_pool, 0, sizeof(g_pool));
    if (pthread_mutex_init(&g_pool.mu, NULL) != 0 ||
        pthread_cond_init(&g_pool.work_cv, NULL) != 0 ||
        pthread_cond_init(&g_pool.done_cv, NULL) != 0 ||
        pthread_mutex_init(&g_pool.dispatch_mu, NULL) != 0) {
        pthread_mutex_unlock(&g_pool_init_mu);
        return AGA_PAL_ERR_THREAD;
    }

    uint32_t bg = target > 1u ? (target - 1u) : 0u;
    for (uint32_t i = 0u; i < bg; ++i) {
        g_pool.worker_ids[i] = i + 1u;
        if (pthread_create(&g_pool.workers[i], NULL, aga_pool_worker_main, &g_pool.worker_ids[i]) != 0) {
            bg = i;
            break;
        }
    }
    g_pool.num_bg_workers = bg;
    g_pool.initialized = 1u;
    pthread_mutex_unlock(&g_pool_init_mu);
    return AGA_PAL_OK;
}

uint32_t aga_pool_thread_count(void) {
    if (!g_pool.initialized) {
        return aga_cpu_count();
    }
    return g_pool.num_bg_workers + 1u;
}

void aga_pool_dispatch(
    AgaWorkJobFn fn,
    void*        ctx,
    uint32_t     item_count,
    uint32_t     grain_size,
    uint32_t     requested_threads
) {
    if (fn == NULL || item_count == 0u) {
        return;
    }
    uint32_t grain = grain_size == 0u ? 1u : grain_size;
    if (g_in_pool_worker || requested_threads == 1u || item_count <= grain) {
        fn(0u, item_count, 0u, ctx);
        return;
    }

    if (!g_pool.initialized) {
        if (aga_pool_init(0u) != AGA_PAL_OK) {
            fn(0u, item_count, 0u, ctx);
            return;
        }
    }

    uint32_t max_avail = g_pool.num_bg_workers + 1u;
    uint32_t want = (requested_threads == 0u || requested_threads > max_avail)
                        ? max_avail
                        : requested_threads;
    uint32_t needed_workers = (item_count + grain - 1u) / grain;
    if (want > needed_workers) {
        want = needed_workers;
    }
    if (want <= 1u) {
        fn(0u, item_count, 0u, ctx);
        return;
    }

    pthread_mutex_lock(&g_pool.dispatch_mu);

    pthread_mutex_lock(&g_pool.mu);
    g_pool.fn = fn;
    g_pool.ctx = ctx;
    g_pool.item_count = item_count;
    g_pool.grain_size = grain;
    atomic_store_explicit(&g_pool.next_item, 0u, memory_order_release);
    g_pool.active_bg_for_job = want - 1u;
    g_pool.completed_bg = 0u;
    g_pool.generation += 1u;
    pthread_cond_broadcast(&g_pool.work_cv);
    pthread_mutex_unlock(&g_pool.mu);

    /* Calling thread executes as worker 0 to prevent oversubscription. */
    aga_pool_execute_loop(&g_pool, 0u);

    pthread_mutex_lock(&g_pool.mu);
    while (g_pool.completed_bg < g_pool.active_bg_for_job) {
        pthread_cond_wait(&g_pool.done_cv, &g_pool.mu);
    }
    g_pool.active_bg_for_job = 0u;
    pthread_mutex_unlock(&g_pool.mu);

    pthread_mutex_unlock(&g_pool.dispatch_mu);
}

void aga_pool_shutdown(void) {
    pthread_mutex_lock(&g_pool_init_mu);
    if (!g_pool.initialized) {
        pthread_mutex_unlock(&g_pool_init_mu);
        return;
    }
    pthread_mutex_lock(&g_pool.mu);
    g_pool.shutting_down = 1u;
    pthread_cond_broadcast(&g_pool.work_cv);
    pthread_mutex_unlock(&g_pool.mu);

    for (uint32_t i = 0u; i < g_pool.num_bg_workers; ++i) {
        pthread_join(g_pool.workers[i], NULL);
    }

    pthread_mutex_destroy(&g_pool.dispatch_mu);
    pthread_cond_destroy(&g_pool.done_cv);
    pthread_cond_destroy(&g_pool.work_cv);
    pthread_mutex_destroy(&g_pool.mu);
    memset(&g_pool, 0, sizeof(g_pool));
    pthread_mutex_unlock(&g_pool_init_mu);
}

/* ---------- Atomic Refcounted CoW Buffer & DLPack v1.0 ---------- */

typedef struct {
    _Atomic int64_t refcount;
    uint64_t        size;
    uint8_t*        data;
} AgaBufferBlock;

void* aga_buf_alloc(uint64_t byte_size, uint64_t alignment, uint32_t zero_init) {
    AgaBufferBlock* blk = (AgaBufferBlock*)malloc(sizeof(AgaBufferBlock));
    if (blk == NULL) {
        return NULL;
    }
    uint8_t* mem = zero_init ? (uint8_t*)aga_alloc_zeroed(byte_size, alignment)
                             : (uint8_t*)aga_alloc_aligned(byte_size, alignment);
    if (mem == NULL) {
        free(blk);
        return NULL;
    }
    atomic_init(&blk->refcount, 1);
    blk->size = byte_size;
    blk->data = mem;
    return blk;
}

void aga_buf_retain(void* handle) {
    if (handle == NULL) {
        return;
    }
    AgaBufferBlock* blk = (AgaBufferBlock*)handle;
    atomic_fetch_add_explicit(&blk->refcount, 1, memory_order_relaxed);
}

void aga_buf_release(void* handle) {
    if (handle == NULL) {
        return;
    }
    AgaBufferBlock* blk = (AgaBufferBlock*)handle;
    int64_t prev = atomic_fetch_sub_explicit(&blk->refcount, 1, memory_order_acq_rel);
    if (prev == 1) {
        aga_free_aligned(blk->data);
        free(blk);
    }
}

int64_t aga_buf_refcount(void* handle) {
    if (handle == NULL) {
        return 0;
    }
    AgaBufferBlock* blk = (AgaBufferBlock*)handle;
    return atomic_load_explicit(&blk->refcount, memory_order_acquire);
}

uint8_t* aga_buf_data(void* handle) {
    if (handle == NULL) {
        return NULL;
    }
    return ((AgaBufferBlock*)handle)->data;
}

uint64_t aga_buf_size(void* handle) {
    if (handle == NULL) {
        return 0u;
    }
    return ((AgaBufferBlock*)handle)->size;
}

typedef struct {
    void*   buf_handle;
    int64_t shape_buf[8];
    int64_t strides_buf[8];
} AgaDLPackCtx;

static void aga_dlpack_deleter(AgaDLManagedTensorVersioned* self) {
    if (self == NULL) {
        return;
    }
    AgaDLPackCtx* ctx = (AgaDLPackCtx*)self->manager_ctx;
    if (ctx != NULL) {
        aga_buf_release(ctx->buf_handle);
        free(ctx);
    }
    free(self);
}

AgaDLManagedTensorVersioned* aga_dlpack_export_buffer(
    void*          buf_handle,
    uint64_t       byte_offset,
    int32_t        device_type,
    int32_t        device_id,
    uint8_t        dtype_code,
    uint8_t        dtype_bits,
    int32_t        ndim,
    const int64_t* shape,
    const int64_t* strides,
    uint64_t       flags
) {
    if (buf_handle == NULL || ndim < 0 || ndim > 8) {
        return NULL;
    }
    if (ndim > 0 && shape == NULL) {
        return NULL;
    }
    AgaBufferBlock* blk = (AgaBufferBlock*)buf_handle;
    if (byte_offset > blk->size) {
        return NULL;
    }

    AgaDLManagedTensorVersioned* t =
        (AgaDLManagedTensorVersioned*)calloc(1, sizeof(AgaDLManagedTensorVersioned));
    AgaDLPackCtx* ctx = (AgaDLPackCtx*)calloc(1, sizeof(AgaDLPackCtx));
    if (t == NULL || ctx == NULL) {
        free(t);
        free(ctx);
        return NULL;
    }

    aga_buf_retain(buf_handle);
    ctx->buf_handle = buf_handle;
    for (int32_t i = 0; i < ndim; ++i) {
        ctx->shape_buf[i] = shape[i];
        ctx->strides_buf[i] = strides != NULL ? strides[i] : 0;
    }

    t->version.major = AGA_DLPACK_MAJOR_VERSION;
    t->version.minor = AGA_DLPACK_MINOR_VERSION;
    t->manager_ctx = ctx;
    t->deleter = aga_dlpack_deleter;
    t->flags = flags;
    t->dl_tensor.data = blk->data;
    t->dl_tensor.device.device_type = device_type;
    t->dl_tensor.device.device_id = device_id;
    t->dl_tensor.ndim = ndim;
    t->dl_tensor.dtype.code = dtype_code;
    t->dl_tensor.dtype.bits = dtype_bits;
    t->dl_tensor.dtype.lanes = 1u;
    t->dl_tensor.shape = ndim > 0 ? ctx->shape_buf : NULL;
    t->dl_tensor.strides = (ndim > 0 && strides != NULL) ? ctx->strides_buf : NULL;
    t->dl_tensor.byte_offset = byte_offset;
    return t;
}

void aga_dlpack_consume_and_release(AgaDLManagedTensorVersioned* tensor) {
    if (tensor != NULL && tensor->deleter != NULL) {
        tensor->deleter(tensor);
    }
}

/* ---------- Safe File I/O (mmap + Pipe Fallback + Chunked Write) ---------- */

static int32_t aga_read_fd_buffered(int fd, uint8_t** out_data, uint64_t* out_size) {
    uint64_t cap = AGA_READ_CHUNK_BYTES;
    uint64_t len = 0u;
    uint8_t* buf = (uint8_t*)aga_alloc_aligned(cap, 64u);
    if (buf == NULL) {
        return AGA_PAL_ERR_ALLOC;
    }
    for (;;) {
        if (len + AGA_READ_CHUNK_BYTES > cap) {
            uint64_t next_cap = cap * 2u;
            if (next_cap > AGA_MAX_PIPE_BYTES) {
                aga_free_aligned(buf);
                return AGA_PAL_ERR_LIMIT;
            }
            uint8_t* grown = (uint8_t*)aga_alloc_aligned(next_cap, 64u);
            if (grown == NULL) {
                aga_free_aligned(buf);
                return AGA_PAL_ERR_ALLOC;
            }
            memcpy(grown, buf, (size_t)len);
            aga_free_aligned(buf);
            buf = grown;
            cap = next_cap;
        }
        ssize_t n = read(fd, buf + len, (size_t)(cap - len));
        if (n > 0) {
            len += (uint64_t)n;
        } else if (n == 0) {
            break;
        } else if (errno == EINTR) {
            continue;
        } else {
            aga_free_aligned(buf);
            return AGA_PAL_ERR_IO;
        }
    }
    *out_data = buf;
    *out_size = len;
    return AGA_PAL_OK;
}

int32_t aga_file_read_open(
    const char* path,
    uint8_t**   out_data,
    uint64_t*   out_size,
    uint32_t*   out_is_mmap
) {
    if (path == NULL || out_data == NULL || out_size == NULL || out_is_mmap == NULL) {
        return AGA_PAL_ERR_INVALID;
    }
    *out_data = NULL;
    *out_size = 0u;
    *out_is_mmap = 0u;

    int fd = open(path, O_RDONLY);
    if (fd < 0) {
        return AGA_PAL_ERR_IO;
    }

    struct stat st;
    if (fstat(fd, &st) != 0) {
        close(fd);
        return AGA_PAL_ERR_IO;
    }

    if (S_ISREG(st.st_mode) && st.st_size > 0) {
        uint64_t sz = (uint64_t)st.st_size;
        void* mapped = mmap(NULL, (size_t)sz, PROT_READ, MAP_PRIVATE, fd, 0);
        close(fd);
        if (mapped == MAP_FAILED) {
            return AGA_PAL_ERR_IO;
        }
        (void)posix_madvise(mapped, (size_t)sz, POSIX_MADV_SEQUENTIAL);
        *out_data = (uint8_t*)mapped;
        *out_size = sz;
        *out_is_mmap = 1u;
        return AGA_PAL_OK;
    }

    if (S_ISREG(st.st_mode) && st.st_size == 0) {
        close(fd);
        *out_data = (uint8_t*)aga_alloc_zeroed(1u, 64u);
        *out_size = 0u;
        *out_is_mmap = 0u;
        return *out_data != NULL ? AGA_PAL_OK : AGA_PAL_ERR_ALLOC;
    }

    int32_t rc = aga_read_fd_buffered(fd, out_data, out_size);
    close(fd);
    return rc;
}

void aga_file_read_close(uint8_t* data, uint64_t size, uint32_t is_mmap) {
    if (data == NULL) {
        return;
    }
    if (is_mmap && size > 0u) {
        munmap(data, (size_t)size);
    } else {
        aga_free_aligned(data);
    }
}

int32_t aga_file_write_all(const char* path, const uint8_t* data, uint64_t size) {
    if (path == NULL || (size > 0u && data == NULL)) {
        return AGA_PAL_ERR_INVALID;
    }
    int fd = open(path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (fd < 0) {
        return AGA_PAL_ERR_IO;
    }
    uint64_t off = 0u;
    while (off < size) {
        uint64_t rem = size - off;
        uint64_t chunk = rem > AGA_WRITE_CHUNK_BYTES ? AGA_WRITE_CHUNK_BYTES : rem;
        ssize_t w = write(fd, data + off, (size_t)chunk);
        if (w > 0) {
            off += (uint64_t)w;
        } else if (w < 0 && errno == EINTR) {
            continue;
        } else {
            close(fd);
            return AGA_PAL_ERR_IO;
        }
    }
    if (close(fd) != 0) {
        return AGA_PAL_ERR_IO;
    }
    return AGA_PAL_OK;
}
