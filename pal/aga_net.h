#ifndef AGARES_NET_H
#define AGARES_NET_H

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/*
 * Agares C11 Network, Runtime-Loaded TLS 1.3 & Content-Encoding PAL.
 * Dynamically resolves libssl, libz, libbrotlidec, and libzstd via dlopen
 * with zero hard link-time dependencies.
 */

#define AGA_NET_OK            0
#define AGA_NET_ERR_INVALID  -1
#define AGA_NET_ERR_DNS      -2
#define AGA_NET_ERR_CONNECT  -3
#define AGA_NET_ERR_TIMEOUT  -4
#define AGA_NET_ERR_TLS      -5
#define AGA_NET_ERR_IO       -6
#define AGA_NET_ERR_LIMIT    -7
#define AGA_NET_ERR_ALLOC    -8
#define AGA_NET_ERR_DECODE   -9

#define AGA_ENC_IDENTITY      0u
#define AGA_ENC_GZIP          1u
#define AGA_ENC_DEFLATE       2u
#define AGA_ENC_BROTLI        3u
#define AGA_ENC_ZSTD          4u

#define AGA_ENC_CAP_GZIP      (1u << 0)
#define AGA_ENC_CAP_BROTLI    (1u << 1)
#define AGA_ENC_CAP_ZSTD      (1u << 2)

/* Returns 1 if runtime dlopen TLS (OpenSSL 3.x) is available, 0 otherwise. */
uint32_t aga_net_tls_available(void);

/* Bitmask of AGA_ENC_CAP_* runtime-loaded content decoders available via dlopen. */
uint32_t aga_net_codec_caps(void);

/*
 * Performs a bounded blocking TCP or TLS request/response exchange with poll() timeouts.
 * Allocates *out_resp via aga_alloc_aligned; caller must free with aga_free_aligned.
 */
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
);

/*
 * Streaming anti-zip-bomb decompression for gzip, deflate, brotli, and zstd.
 * Allocates *out_data via aga_alloc_aligned; caller must free with aga_free_aligned.
 */
int32_t aga_net_decompress(
    uint32_t       encoding,
    const uint8_t* src,
    uint64_t       src_len,
    uint64_t       max_out_bytes,
    uint8_t**      out_data,
    uint64_t*      out_len
);

#ifdef __cplusplus
}
#endif

#endif /* AGARES_NET_H */
