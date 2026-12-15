"""Standalone Agares Networking Package (`aga_net`, depends on `aga_core` only)."""

from .cache import CacheEntry, NetCache
from .client import MAX_REDIRECTS, fetch_url, load_local_file_response
from .http import (
    HttpHeader,
    HttpResponse,
    MAX_HTTP_BODY_BYTES,
    MAX_HTTP_HEADERS,
    build_http_get_request,
    decode_chunked_body,
    parse_http_response,
)
