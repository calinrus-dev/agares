#define _POSIX_C_SOURCE 200809L

#include "aga_net.h"
#include "aga_pal.h"

#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/types.h>
#include <unistd.h>

#define AGA_SSL_VERIFY_PEER              1
#define AGA_SSL_CTRL_SET_TLSEXT_HOSTNAME 55
#define AGA_TLSEXT_NAMETYPE_HOST_NAME    0L
#define AGA_NET_INIT_BUF                 (16u * 1024u)

/* ==================== Runtime-Loaded OpenSSL 3.x TLS ==================== */

typedef void* (*FnTlsClientMethod)(void);
typedef void* (*FnSslCtxNew)(const void* method);
typedef void  (*FnSslCtxFree)(void* ctx);
typedef int   (*FnSslCtxDefaultVerify)(void* ctx);
typedef void  (*FnSslCtxSetVerify)(void* ctx, int mode, void* cb);
typedef void* (*FnSslNew)(void* ctx);
typedef void  (*FnSslFree)(void* ssl);
typedef int   (*FnSslSetFd)(void* ssl, int fd);
typedef long  (*FnSslCtrl)(void* ssl, int cmd, long larg, void* parg);
typedef int   (*FnSslSet1Host)(void* ssl, const char* host);
typedef int   (*FnSslConnect)(void* ssl);
typedef int   (*FnSslWrite)(void* ssl, const void* buf, int num);
typedef int   (*FnSslRead)(void* ssl, void* buf, int num);
typedef int   (*FnSslShutdown)(void* ssl);

typedef struct {
    void*                 libssl;
    uint32_t              ready;
    FnTlsClientMethod     tls_client_method;
    FnSslCtxNew           ctx_new;
    FnSslCtxFree          ctx_free;
    FnSslCtxDefaultVerify ctx_default_verify;
    FnSslCtxSetVerify     ctx_set_verify;
    FnSslNew              ssl_new;
    FnSslFree             ssl_free;
    FnSslSetFd            ssl_set_fd;
    FnSslCtrl             ssl_ctrl;
    FnSslSet1Host         ssl_set1_host;
    FnSslConnect          ssl_connect;
    FnSslWrite            ssl_write;
    FnSslRead             ssl_read;
    FnSslShutdown         ssl_shutdown;
} AgaTlsApi;

static AgaTlsApi g_tls;
static pthread_once_t g_tls_once = PTHREAD_ONCE_INIT;

static void aga_tls_init_once(void) {
    const char* candidates[] = {"libssl.so.3", "libssl.so", "libssl.so.1.1"};
    void* handle = NULL;
    for (size_t i = 0; i < sizeof(candidates) / sizeof(candidates[0]); ++i) {
        handle = dlopen(candidates[i], RTLD_NOW | RTLD_LOCAL);
        if (handle != NULL) break;
    }
    if (handle == NULL) return;

    g_tls.libssl = handle;
    g_tls.tls_client_method = (FnTlsClientMethod)dlsym(handle, "TLS_client_method");
    g_tls.ctx_new = (FnSslCtxNew)dlsym(handle, "SSL_CTX_new");
    g_tls.ctx_free = (FnSslCtxFree)dlsym(handle, "SSL_CTX_free");
    g_tls.ctx_default_verify = (FnSslCtxDefaultVerify)dlsym(handle, "SSL_CTX_set_default_verify_paths");
    g_tls.ctx_set_verify = (FnSslCtxSetVerify)dlsym(handle, "SSL_CTX_set_verify");
    g_tls.ssl_new = (FnSslNew)dlsym(handle, "SSL_new");
    g_tls.ssl_free = (FnSslFree)dlsym(handle, "SSL_free");
    g_tls.ssl_set_fd = (FnSslSetFd)dlsym(handle, "SSL_set_fd");
    g_tls.ssl_ctrl = (FnSslCtrl)dlsym(handle, "SSL_ctrl");
    g_tls.ssl_set1_host = (FnSslSet1Host)dlsym(handle, "SSL_set1_host");
    g_tls.ssl_connect = (FnSslConnect)dlsym(handle, "SSL_connect");
    g_tls.ssl_write = (FnSslWrite)dlsym(handle, "SSL_write");
    g_tls.ssl_read = (FnSslRead)dlsym(handle, "SSL_read");
    g_tls.ssl_shutdown = (FnSslShutdown)dlsym(handle, "SSL_shutdown");

    if (g_tls.tls_client_method && g_tls.ctx_new && g_tls.ctx_free &&
        g_tls.ctx_default_verify && g_tls.ctx_set_verify &&
        g_tls.ssl_new && g_tls.ssl_free && g_tls.ssl_set_fd &&
        g_tls.ssl_ctrl && g_tls.ssl_connect && g_tls.ssl_write &&
        g_tls.ssl_read && g_tls.ssl_shutdown) {
        g_tls.ready = 1u;
    }
}

uint32_t aga_net_tls_available(void) {
    pthread_once(&g_tls_once, aga_tls_init_once);
    return g_tls.ready;
}

/* ==================== Runtime-Loaded Content Decoders (zlib / brotli / zstd) ==================== */

typedef struct {
    const uint8_t* next_in;
    unsigned int   avail_in;
    unsigned long  total_in;
    uint8_t*       next_out;
    unsigned int   avail_out;
    unsigned long  total_out;
    const char*    msg;
    void*          state;
    void*          zalloc;
    void*          zfree;
    void*          opaque;
    int            data_type;
    unsigned long  adler;
    unsigned long  reserved;
} AgaZStream;

typedef int         (*FnZInflateInit2)(AgaZStream* strm, int window_bits, const char* ver, int strm_size);
typedef int         (*FnZInflate)(AgaZStream* strm, int flush);
typedef int         (*FnZInflateEnd)(AgaZStream* strm);
typedef const char* (*FnZVersion)(void);

typedef void* (*FnBrCreate)(void* alloc_fn, void* free_fn, void* opaque);
typedef void  (*FnBrDestroy)(void* state);
typedef int   (*FnBrDecompressStream)(void* state, size_t* avail_in, const uint8_t** next_in, size_t* avail_out, uint8_t** next_out, size_t* total_out);

typedef struct { const void* src; size_t size; size_t pos; } AgaZstdInBuf;
typedef struct { void* dst; size_t size; size_t pos; }       AgaZstdOutBuf;
typedef void*    (*FnZstdCreateDStream)(void);
typedef size_t   (*FnZstdFreeDStream)(void* zds);
typedef size_t   (*FnZstdDecompressStream)(void* zds, AgaZstdOutBuf* out, AgaZstdInBuf* in);
typedef unsigned (*FnZstdIsError)(size_t code);

typedef struct {
    uint32_t               caps;
    void*                  libz;
    FnZInflateInit2        z_init2;
    FnZInflate             z_inflate;
    FnZInflateEnd          z_end;
    FnZVersion             z_version;
    void*                  libbr;
    FnBrCreate             br_create;
    FnBrDestroy            br_destroy;
    FnBrDecompressStream   br_stream;
    void*                  libzstd;
    FnZstdCreateDStream    zstd_create;
    FnZstdFreeDStream      zstd_free;
    FnZstdDecompressStream zstd_stream;
    FnZstdIsError          zstd_is_err;
} AgaCodecApi;

static AgaCodecApi g_codecs;
static pthread_once_t g_codecs_once = PTHREAD_ONCE_INIT;

static void aga_codecs_init_once(void) {
    g_codecs.libz = dlopen("libz.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!g_codecs.libz) g_codecs.libz = dlopen("libz.so", RTLD_NOW | RTLD_LOCAL);
    if (g_codecs.libz) {
        g_codecs.z_init2 = (FnZInflateInit2)dlsym(g_codecs.libz, "inflateInit2_");
        g_codecs.z_inflate = (FnZInflate)dlsym(g_codecs.libz, "inflate");
        g_codecs.z_end = (FnZInflateEnd)dlsym(g_codecs.libz, "inflateEnd");
        g_codecs.z_version = (FnZVersion)dlsym(g_codecs.libz, "zlibVersion");
        if (g_codecs.z_init2 && g_codecs.z_inflate && g_codecs.z_end && g_codecs.z_version) {
            g_codecs.caps |= AGA_ENC_CAP_GZIP;
        }
    }

    g_codecs.libbr = dlopen("libbrotlidec.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!g_codecs.libbr) g_codecs.libbr = dlopen("libbrotlidec.so", RTLD_NOW | RTLD_LOCAL);
    if (g_codecs.libbr) {
        g_codecs.br_create = (FnBrCreate)dlsym(g_codecs.libbr, "BrotliDecoderCreateInstance");
        g_codecs.br_destroy = (FnBrDestroy)dlsym(g_codecs.libbr, "BrotliDecoderDestroyInstance");
        g_codecs.br_stream = (FnBrDecompressStream)dlsym(g_codecs.libbr, "BrotliDecoderDecompressStream");
        if (g_codecs.br_create && g_codecs.br_destroy && g_codecs.br_stream) {
            g_codecs.caps |= AGA_ENC_CAP_BROTLI;
        }
    }

    g_codecs.libzstd = dlopen("libzstd.so.1", RTLD_NOW | RTLD_LOCAL);
    if (!g_codecs.libzstd) g_codecs.libzstd = dlopen("libzstd.so", RTLD_NOW | RTLD_LOCAL);
    if (g_codecs.libzstd) {
        g_codecs.zstd_create = (FnZstdCreateDStream)dlsym(g_codecs.libzstd, "ZSTD_createDStream");
        g_codecs.zstd_free = (FnZstdFreeDStream)dlsym(g_codecs.libzstd, "ZSTD_freeDStream");
        g_codecs.zstd_stream = (FnZstdDecompressStream)dlsym(g_codecs.libzstd, "ZSTD_decompressStream");
        g_codecs.zstd_is_err = (FnZstdIsError)dlsym(g_codecs.libzstd, "ZSTD_isError");
        if (g_codecs.zstd_create && g_codecs.zstd_free && g_codecs.zstd_stream && g_codecs.zstd_is_err) {
            g_codecs.caps |= AGA_ENC_CAP_ZSTD;
        }
    }
}

uint32_t aga_net_codec_caps(void) {
    pthread_once(&g_codecs_once, aga_codecs_init_once);
    return g_codecs.caps;
}

static int32_t aga_grow_out_buf(uint8_t** buf, uint64_t* cap, uint64_t used, uint64_t max_out) {
    if (used >= max_out) return AGA_NET_ERR_LIMIT;
    uint64_t next = (*cap) * 2u;
    if (next < 16384u) next = 16384u;
    if (next > max_out) next = max_out;
    uint8_t* fresh = (uint8_t*)aga_alloc_aligned(next, 64u);
    if (!fresh) return AGA_NET_ERR_ALLOC;
    if (used > 0u && *buf != NULL) {
        memcpy(fresh, *buf, (size_t)used);
    }
    aga_free_aligned(*buf);
    *buf = fresh;
    *cap = next;
    return AGA_NET_OK;
}

static int32_t aga_decompress_zlib(
    const uint8_t* src, uint64_t src_len, int wbits, uint64_t max_out, uint8_t** out_data, uint64_t* out_len
) {
    if (!(aga_net_codec_caps() & AGA_ENC_CAP_GZIP)) return AGA_NET_ERR_DECODE;
    AgaZStream strm;
    memset(&strm, 0, sizeof(strm));
    if (g_codecs.z_init2(&strm, wbits, g_codecs.z_version(), (int)sizeof(strm)) != 0) {
        return AGA_NET_ERR_DECODE;
    }

    uint64_t cap = src_len * 3u + 4096u;
    if (cap > max_out) cap = max_out;
    if (cap < 4096u) cap = 4096u;
    uint8_t* out = (uint8_t*)aga_alloc_aligned(cap, 64u);
    if (!out) {
        g_codecs.z_end(&strm);
        return AGA_NET_ERR_ALLOC;
    }

    strm.next_in = src;
    strm.avail_in = (unsigned int)(src_len > 0x7fffffffu ? 0x7fffffffu : src_len);
    uint64_t produced = 0u;
    int32_t status = AGA_NET_OK;

    for (;;) {
        if (produced >= cap) {
            int32_t grc = aga_grow_out_buf(&out, &cap, produced, max_out);
            if (grc != AGA_NET_OK) { status = grc; break; }
        }
        strm.next_out = out + produced;
        uint64_t avail = cap - produced;
        strm.avail_out = (unsigned int)(avail > 0x40000000u ? 0x40000000u : avail);
        int zrc = g_codecs.z_inflate(&strm, 0);
        produced = (uint64_t)strm.total_out;
        if (zrc == 1 /* Z_STREAM_END */) break;
        if (zrc != 0 /* Z_OK */) {
            status = AGA_NET_ERR_DECODE;
            break;
        }
        if (strm.avail_in == 0u && strm.avail_out > 0u) break;
    }
    g_codecs.z_end(&strm);
    if (status != AGA_NET_OK) {
        aga_free_aligned(out);
        return status;
    }
    *out_data = out;
    *out_len = produced;
    return AGA_NET_OK;
}

static int32_t aga_decompress_brotli(
    const uint8_t* src, uint64_t src_len, uint64_t max_out, uint8_t** out_data, uint64_t* out_len
) {
    if (!(aga_net_codec_caps() & AGA_ENC_CAP_BROTLI)) return AGA_NET_ERR_DECODE;
    void* st = g_codecs.br_create(NULL, NULL, NULL);
    if (!st) return AGA_NET_ERR_ALLOC;

    uint64_t cap = src_len * 3u + 4096u;
    if (cap > max_out) cap = max_out;
    if (cap < 4096u) cap = 4096u;
    uint8_t* out = (uint8_t*)aga_alloc_aligned(cap, 64u);
    if (!out) {
        g_codecs.br_destroy(st);
        return AGA_NET_ERR_ALLOC;
    }

    size_t avail_in = (size_t)src_len;
    const uint8_t* next_in = src;
    uint64_t produced = 0u;
    int32_t status = AGA_NET_OK;

    for (;;) {
        if (produced >= cap) {
            int32_t grc = aga_grow_out_buf(&out, &cap, produced, max_out);
            if (grc != AGA_NET_OK) { status = grc; break; }
        }
        size_t avail_out = (size_t)(cap - produced);
        uint8_t* next_out = out + produced;
        size_t total_out = 0;
        int rc = g_codecs.br_stream(st, &avail_in, &next_in, &avail_out, &next_out, &total_out);
        produced = (uint64_t)total_out;
        if (rc == 1 /* BROTLI_DECODER_RESULT_SUCCESS */) break;
        if (rc == 3 /* BROTLI_DECODER_RESULT_NEEDS_MORE_OUTPUT */) continue;
        status = AGA_NET_ERR_DECODE;
        break;
    }
    g_codecs.br_destroy(st);
    if (status != AGA_NET_OK) {
        aga_free_aligned(out);
        return status;
    }
    *out_data = out;
    *out_len = produced;
    return AGA_NET_OK;
}

static int32_t aga_decompress_zstd(
    const uint8_t* src, uint64_t src_len, uint64_t max_out, uint8_t** out_data, uint64_t* out_len
) {
    if (!(aga_net_codec_caps() & AGA_ENC_CAP_ZSTD)) return AGA_NET_ERR_DECODE;
    void* zds = g_codecs.zstd_create();
    if (!zds) return AGA_NET_ERR_ALLOC;

    uint64_t cap = src_len * 3u + 4096u;
    if (cap > max_out) cap = max_out;
    if (cap < 4096u) cap = 4096u;
    uint8_t* out = (uint8_t*)aga_alloc_aligned(cap, 64u);
    if (!out) {
        g_codecs.zstd_free(zds);
        return AGA_NET_ERR_ALLOC;
    }

    AgaZstdInBuf in_b = { src, (size_t)src_len, 0 };
    uint64_t produced = 0u;
    int32_t status = AGA_NET_OK;

    while (in_b.pos < in_b.size) {
        if (produced >= cap) {
            int32_t grc = aga_grow_out_buf(&out, &cap, produced, max_out);
            if (grc != AGA_NET_OK) { status = grc; break; }
        }
        AgaZstdOutBuf out_b = { out + produced, (size_t)(cap - produced), 0 };
        size_t rc = g_codecs.zstd_stream(zds, &out_b, &in_b);
        if (g_codecs.zstd_is_err(rc)) {
            status = AGA_NET_ERR_DECODE;
            break;
        }
        produced += (uint64_t)out_b.pos;
        if (rc == 0 && in_b.pos >= in_b.size) break;
    }
    g_codecs.zstd_free(zds);
    if (status != AGA_NET_OK) {
        aga_free_aligned(out);
        return status;
    }
    *out_data = out;
    *out_len = produced;
    return AGA_NET_OK;
}

int32_t aga_net_decompress(
    uint32_t       encoding,
    const uint8_t* src,
    uint64_t       src_len,
    uint64_t       max_out_bytes,
    uint8_t**      out_data,
    uint64_t*      out_len
) {
    if (src == NULL || out_data == NULL || out_len == NULL) return AGA_NET_ERR_INVALID;
    *out_data = NULL;
    *out_len = 0u;
    uint64_t limit = max_out_bytes == 0u ? (32ULL * 1024ULL * 1024ULL) : max_out_bytes;
    if (encoding == AGA_ENC_GZIP) {
        return aga_decompress_zlib(src, src_len, 16 + 15, limit, out_data, out_len);
    }
    if (encoding == AGA_ENC_DEFLATE) {
        int32_t rc = aga_decompress_zlib(src, src_len, 15, limit, out_data, out_len);
        if (rc != AGA_NET_OK) {
            rc = aga_decompress_zlib(src, src_len, -15, limit, out_data, out_len);
        }
        return rc;
    }
    if (encoding == AGA_ENC_BROTLI) {
        return aga_decompress_brotli(src, src_len, limit, out_data, out_len);
    }
    if (encoding == AGA_ENC_ZSTD) {
        return aga_decompress_zstd(src, src_len, limit, out_data, out_len);
    }
    return AGA_NET_ERR_INVALID;
}

/* ==================== TCP + TLS Exchange ==================== */

static int aga_connect_timeout(const char* host, uint32_t port, uint32_t timeout_ms) {
    char port_str[16];
    snprintf(port_str, sizeof(port_str), "%u", port);

    struct addrinfo hints;
    memset(&hints, 0, sizeof(hints));
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_family = AF_UNSPEC;

    struct addrinfo* res = NULL;
    if (getaddrinfo(host, port_str, &hints, &res) != 0 || res == NULL) {
        return -2;
    }

    int connected_fd = -3;
    for (struct addrinfo* it = res; it != NULL; it = it->ai_next) {
        int fd = socket(it->ai_family, it->ai_socktype, it->ai_protocol);
        if (fd < 0) continue;
        int flags = fcntl(fd, F_GETFL, 0);
        if (flags >= 0) (void)fcntl(fd, F_SETFL, flags | O_NONBLOCK);

        int rc = connect(fd, it->ai_addr, it->ai_addrlen);
        if (rc == 0) {
            if (flags >= 0) (void)fcntl(fd, F_SETFL, flags);
            connected_fd = fd;
            break;
        }
        if (errno == EINPROGRESS) {
            struct pollfd pfd;
            pfd.fd = fd;
            pfd.events = POLLOUT;
            pfd.revents = 0;
            int prc = poll(&pfd, 1, (int)timeout_ms);
            if (prc > 0) {
                int so_err = 0;
                socklen_t slen = sizeof(so_err);
                if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &so_err, &slen) == 0 && so_err == 0) {
                    if (flags >= 0) (void)fcntl(fd, F_SETFL, flags);
                    connected_fd = fd;
                    break;
                }
            } else if (prc == 0) {
                connected_fd = -4;
            }
        }
        close(fd);
    }

    freeaddrinfo(res);
    return connected_fd;
}

static void aga_set_socket_timeouts(int fd, uint32_t timeout_ms) {
    struct timeval tv;
    tv.tv_sec = (time_t)(timeout_ms / 1000u);
    tv.tv_usec = (suseconds_t)((timeout_ms % 1000u) * 1000u);
    (void)setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    (void)setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
}

int32_t aga_net_exchange(
    const char*    host,
    uint32_t       port,
    uint32_t       use_tls,
    const uint8_t* req_data,
    uint64_t       req_len,
    uint32_t       timeout_ms,
    uint64_t       max_resp_bytes,
    uint8_t**      out_resp,
    uint64_t*      out_resp_len
) {
    if (host == NULL || host[0] == '\0' || port == 0u || port > 65535u ||
        req_data == NULL || req_len == 0u || out_resp == NULL || out_resp_len == NULL) {
        return AGA_NET_ERR_INVALID;
    }
    *out_resp = NULL;
    *out_resp_len = 0u;

    uint32_t eff_timeout = timeout_ms == 0u ? 5000u : timeout_ms;
    uint64_t cap_limit = max_resp_bytes == 0u ? (16ULL * 1024ULL * 1024ULL) : max_resp_bytes;

    if (use_tls && !aga_net_tls_available()) return AGA_NET_ERR_TLS;

    int fd = aga_connect_timeout(host, port, eff_timeout);
    if (fd < 0) {
        if (fd == -2) return AGA_NET_ERR_DNS;
        if (fd == -4) return AGA_NET_ERR_TIMEOUT;
        return AGA_NET_ERR_CONNECT;
    }
    aga_set_socket_timeouts(fd, eff_timeout);

    void* ssl_ctx = NULL;
    void* ssl = NULL;
    if (use_tls) {
        ssl_ctx = g_tls.ctx_new(g_tls.tls_client_method());
        if (ssl_ctx == NULL) { close(fd); return AGA_NET_ERR_TLS; }
        (void)g_tls.ctx_default_verify(ssl_ctx);
        g_tls.ctx_set_verify(ssl_ctx, AGA_SSL_VERIFY_PEER, NULL);
        ssl = g_tls.ssl_new(ssl_ctx);
        if (ssl == NULL) { g_tls.ctx_free(ssl_ctx); close(fd); return AGA_NET_ERR_TLS; }
        (void)g_tls.ssl_set_fd(ssl, fd);
        (void)g_tls.ssl_ctrl(ssl, AGA_SSL_CTRL_SET_TLSEXT_HOSTNAME, AGA_TLSEXT_NAMETYPE_HOST_NAME, (void*)host);
        if (g_tls.ssl_set1_host != NULL) (void)g_tls.ssl_set1_host(ssl, host);
        if (g_tls.ssl_connect(ssl) != 1) {
            g_tls.ssl_free(ssl);
            g_tls.ctx_free(ssl_ctx);
            close(fd);
            return AGA_NET_ERR_TLS;
        }
    }

    uint64_t sent = 0u;
    int32_t rc = AGA_NET_OK;
    while (sent < req_len) {
        uint64_t rem = req_len - sent;
        int chunk = rem > 65536u ? 65536 : (int)rem;
        ssize_t n = use_tls ? (ssize_t)g_tls.ssl_write(ssl, req_data + sent, chunk)
                            : send(fd, req_data + sent, (size_t)chunk, 0);
        if (n > 0) sent += (uint64_t)n;
        else if (!use_tls && n < 0 && errno == EINTR) continue;
        else { rc = AGA_NET_ERR_IO; break; }
    }

    uint64_t buf_cap = AGA_NET_INIT_BUF;
    uint64_t buf_len = 0u;
    uint8_t* buf = NULL;
    if (rc == AGA_NET_OK) {
        buf = (uint8_t*)aga_alloc_aligned(buf_cap, 64u);
        if (buf == NULL) rc = AGA_NET_ERR_ALLOC;
    }

    while (rc == AGA_NET_OK) {
        if (buf_len + 4096u > buf_cap) {
            int32_t grc = aga_grow_out_buf(&buf, &buf_cap, buf_len, cap_limit);
            if (grc != AGA_NET_OK) { rc = grc; break; }
        }
        uint64_t space = buf_cap - buf_len;
        int chunk = space > 65536u ? 65536 : (int)space;
        ssize_t n = use_tls ? (ssize_t)g_tls.ssl_read(ssl, buf + buf_len, chunk)
                            : recv(fd, buf + buf_len, (size_t)chunk, 0);
        if (n > 0) buf_len += (uint64_t)n;
        else if (n == 0) break;
        else if (!use_tls && errno == EINTR) continue;
        else if (!use_tls && (errno == EAGAIN || errno == EWOULDBLOCK)) {
            rc = buf_len > 0u ? AGA_NET_OK : AGA_NET_ERR_TIMEOUT;
            break;
        } else {
            rc = buf_len > 0u ? AGA_NET_OK : AGA_NET_ERR_IO;
            break;
        }
    }

    if (use_tls) {
        (void)g_tls.ssl_shutdown(ssl);
        g_tls.ssl_free(ssl);
        g_tls.ctx_free(ssl_ctx);
    }
    close(fd);

    if (rc != AGA_NET_OK) {
        aga_free_aligned(buf);
        return rc;
    }

    *out_resp = buf;
    *out_resp_len = buf_len;
    return AGA_NET_OK;
}
