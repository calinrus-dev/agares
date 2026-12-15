"""FNV-1a keyed zero-copy in-memory HTTP response cache backed by BufferRef."""

from aga_core import fnv1a_64_string
from .http import HttpResponse


struct CacheEntry(Copyable, Movable):
    var key_hash: UInt64
    var url_key: String
    var response: HttpResponse

    def __init__(out self, key_hash: UInt64, url_key: String, var response: HttpResponse):
        self.key_hash = key_hash
        self.url_key = url_key
        self.response = response^


struct NetCache(Copyable, Movable):
    """Bounded in-memory cache returning zero-copy CoW BufferRef hits."""

    var entries: List[CacheEntry]
    var max_entries: Int
    var hits: Int
    var misses: Int

    def __init__(out self, max_entries: Int = 128):
        self.entries = List[CacheEntry]()
        self.max_entries = max_entries if max_entries > 0 else 1
        self.hits = 0
        self.misses = 0

    def lookup(mut self, url_key: String) -> Tuple[Bool, HttpResponse]:
        var h = fnv1a_64_string(url_key)
        for i in range(len(self.entries)):
            if self.entries[i].key_hash == h and self.entries[i].url_key == url_key:
                self.hits += 1
                var out = self.entries[i].response.copy()
                out.from_cache = True
                return Tuple[Bool, HttpResponse](True, out^)
        self.misses += 1
        return Tuple[Bool, HttpResponse](False, HttpResponse())

    def store(mut self, url_key: String, response: HttpResponse):
        var h = fnv1a_64_string(url_key)
        for i in range(len(self.entries)):
            if self.entries[i].key_hash == h and self.entries[i].url_key == url_key:
                self.entries[i].response = response.copy()
                return
        if len(self.entries) >= self.max_entries:
            # Evict oldest entry (FIFO/ring simplicity with bounded RAM).
            var next = List[CacheEntry]()
            for i in range(1, len(self.entries)):
                next.append(self.entries[i].copy())
            self.entries = next^
        self.entries.append(CacheEntry(h, url_key, response.copy()))

    def clear(mut self):
        self.entries = List[CacheEntry]()
        self.hits = 0
        self.misses = 0

    def size(self) -> Int:
        return len(self.entries)
