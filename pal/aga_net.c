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

#define AGA_SSL_VERIFY_PEER             1
#define AGA_SSL_CTRL_SET_TLSEXT_HOSTNAME 55
#define AGA_TLSEXT_NAMETYPE_HOST_NAME   0L
#define AGA_NET_INIT_BUF                (16u * 1024u)

/* Minimal runtime-loaded OpenSSL 3.x ABI subset. */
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

static void* aga_load_sym(void* lib, const char* name) {
    return dlsym(lib, name);
}

static void aga_tls_init_once(void) {
    const char* candidates[] = {"libssl.so.3", "libssl.so", "libssl.so.1.1"};
    void* handle = NULL;
    for (size_t i = 0; i < sizeof(candidates) / sizeof(candidates[0]); ++i) {
        handle = dlopen(candidates[i], RTLD_NOW | RTLD_LOCAL);
        if (handle != NULL) {
            break;
        }
    }
    if (handle == NULL) {
        return;
    }

    g_tls.libssl = handle;
    g_tls.tls_client_method = (FnTlsClientMethod)aga_load_sym(handle, "TLS_client_method");
    g_tls.ctx_new = (FnSslCtxNew)aga_load_sym(handle, "SSL_CTX_new");
    g_tls.ctx_free = (FnSslCtxFree)aga_load_sym(handle, "SSL_CTX_free");
    g_tls.ctx_default_verify = (FnSslCtxDefaultVerify)aga_load_sym(handle, "SSL_CTX_set_default_verify_paths");
    g_tls.ctx_set_verify = (FnSslCtxSetVerify)aga_load_sym(handle, "SSL_CTX_set_verify");
    g_tls.ssl_new = (FnSslNew)aga_load_sym(handle, "SSL_new");
    g_tls.ssl_free = (FnSslFree)aga_load_sym(handle, "SSL_free");
    g_tls.ssl_set_fd = (FnSslSetFd)aga_load_sym(handle, "SSL_set_fd");
    g_tls.ssl_ctrl = (FnSslCtrl)aga_load_sym(handle, "SSL_ctrl");
    g_tls.ssl_set1_host = (FnSslSet1Host)aga_load_sym(handle, "SSL_set1_host");
    g_tls.ssl_connect = (FnSslConnect)aga_load_sym(handle, "SSL_connect");
    g_tls.ssl_write = (FnSslWrite)aga_load_sym(handle, "SSL_write");
    g_tls.ssl_read = (FnSslRead)aga_load_sym(handle, "SSL_read");
    g_tls.ssl_shutdown = (FnSslShutdown)aga_load_sym(handle, "SSL_shutdown");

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
        if (fd < 0) {
            continue;
        }
        int flags = fcntl(fd, F_GETFL, 0);
        if (flags >= 0) {
            (void)fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        }

        int rc = connect(fd, it->ai_addr, it->ai_addrlen);
        if (rc == 0) {
            if (flags >= 0) {
                (void)fcntl(fd, F_SETFL, flags);
            }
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
                    if (flags >= 0) {
                        (void)fcntl(fd, F_SETFL, flags);
                    }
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

    if (use_tls && !aga_net_tls_available()) {
        return AGA_NET_ERR_TLS;
    }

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
        if (ssl_ctx == NULL) {
            close(fd);
            return AGA_NET_ERR_TLS;
        }
        (void)g_tls.ctx_default_verify(ssl_ctx);
        g_tls.ctx_set_verify(ssl_ctx, AGA_SSL_VERIFY_PEER, NULL);
        ssl = g_tls.ssl_new(ssl_ctx);
        if (ssl == NULL) {
            g_tls.ctx_free(ssl_ctx);
            close(fd);
            return AGA_NET_ERR_TLS;
        }
        (void)g_tls.ssl_set_fd(ssl, fd);
        (void)g_tls.ssl_ctrl(ssl, AGA_SSL_CTRL_SET_TLSEXT_HOSTNAME, AGA_TLSEXT_NAMETYPE_HOST_NAME, (void*)host);
        if (g_tls.ssl_set1_host != NULL) {
            (void)g_tls.ssl_set1_host(ssl, host);
        }
        if (g_tls.ssl_connect(ssl) != 1) {
            g_tls.ssl_free(ssl);
            g_tls.ctx_free(ssl_ctx);
            close(fd);
            return AGA_NET_ERR_TLS;
        }
    }

    /* Send entire request payload. */
    uint64_t sent = 0u;
    int32_t rc = AGA_NET_OK;
    while (sent < req_len) {
        uint64_t rem = req_len - sent;
        int chunk = rem > 65536u ? 65536 : (int)rem;
        ssize_t n = use_tls ? (ssize_t)g_tls.ssl_write(ssl, req_data + sent, chunk)
                            : send(fd, req_data + sent, (size_t)chunk, 0);
        if (n > 0) {
            sent += (uint64_t)n;
        } else if (!use_tls && n < 0 && errno == EINTR) {
            continue;
        } else {
            rc = AGA_NET_ERR_IO;
            break;
        }
    }

    uint64_t buf_cap = AGA_NET_INIT_BUF;
    uint64_t buf_len = 0u;
    uint8_t* buf = NULL;
    if (rc == AGA_NET_OK) {
        buf = (uint8_t*)aga_alloc_aligned(buf_cap, 64u);
        if (buf == NULL) {
            rc = AGA_NET_ERR_ALLOC;
        }
    }

    while (rc == AGA_NET_OK) {
        if (buf_len + 4096u > buf_cap) {
            uint64_t next_cap = buf_cap * 2u;
            if (next_cap > cap_limit) {
                next_cap = cap_limit;
            }
            if (buf_len >= cap_limit) {
                rc = AGA_NET_ERR_LIMIT;
                break;
            }
            uint8_t* grown = (uint8_t*)aga_alloc_aligned(next_cap, 64u);
            if (grown == NULL) {
                rc = AGA_NET_ERR_ALLOC;
                break;
            }
            memcpy(grown, buf, (size_t)buf_len);
            aga_free_aligned(buf);
            buf = grown;
            buf_cap = next_cap;
        }
        uint64_t space = buf_cap - buf_len;
        int chunk = space > 65536u ? 65536 : (int)space;
        ssize_t n = use_tls ? (ssize_t)g_tls.ssl_read(ssl, buf + buf_len, chunk)
                            : recv(fd, buf + buf_len, (size_t)chunk, 0);
        if (n > 0) {
            buf_len += (uint64_t)n;
        } else if (n == 0) {
            break;
        } else if (!use_tls && errno == EINTR) {
            continue;
        } else if (!use_tls && (errno == EAGAIN || errno == EWOULDBLOCK)) {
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
