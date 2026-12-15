"""Tier-0 in-process Mojo SIMD semantic embedder, DOM ranker, and tracker signal classifier."""

from std.math import sqrt
from aga_core import (
    FNV1A_OFFSET_BASIS,
    FNV1A_PRIME,
    ascii_tolower_byte,
)
from aga_dom import DomDocument, SemanticTree, semantic_role_name
from .tensor_ops import TensorF32, cosine_similarity_simd

comptime EMBED_DIM: Int = 128


@always_inline
def _is_token_char(b: UInt8) -> Bool:
    return (
        (b >= 97 and b <= 122)
        or (b >= 65 and b <= 90)
        or (b >= 48 and b <= 57)
        or b == 45
        or b == 95
    )


def embed_text_local(text: String) raises -> TensorF32:
    """Deterministic sub-millisecond signed feature-hashing + trigram L2-normalized embedding (DIM=128)."""
    var vec = TensorF32(1, EMBED_DIM, True)
    var out = vec.write_ptr()
    var b = text.as_bytes()
    var n = len(b)

    # 1. Word-level signed projections (weight 2.0)
    var i = 0
    while i < n:
        while i < n and not _is_token_char(b[i]):
            i += 1
        var s = i
        while i < n and _is_token_char(b[i]):
            i += 1
        var wlen = i - s
        if wlen >= 2:
            var h = FNV1A_OFFSET_BASIS
            for k in range(s, i):
                h ^= UInt64(ascii_tolower_byte(b[k]))
                h *= FNV1A_PRIME
            var idx = Int(h & UInt64(EMBED_DIM - 1))
            var sign: Float32 = 2.0 if ((h >> 16) & 1) == 0 else -2.0
            out[unsafe_offset=idx] += sign

            # 2. Subword character trigrams for fuzzy morphology matching (weight 0.6)
            if wlen >= 3:
                for t in range(s, i - 2):
                    var th = FNV1A_OFFSET_BASIS
                    th ^= UInt64(ascii_tolower_byte(b[t]))
                    th *= FNV1A_PRIME
                    th ^= UInt64(ascii_tolower_byte(b[t + 1]))
                    th *= FNV1A_PRIME
                    th ^= UInt64(ascii_tolower_byte(b[t + 2]))
                    th *= FNV1A_PRIME
                    var tidx = Int(th & UInt64(EMBED_DIM - 1))
                    var tsign: Float32 = 0.6 if ((th >> 17) & 1) == 0 else -0.6
                    out[unsafe_offset=tidx] += tsign

    # L2 normalize
    var norm_sq: Float32 = 0.0
    for d in range(EMBED_DIM):
        var v = out[unsafe_offset=d]
        norm_sq += v * v
    if norm_sq > 1e-12:
        var inv = Float32(1.0) / sqrt(norm_sq)
        for d in range(EMBED_DIM):
            out[unsafe_offset=d] = out[unsafe_offset=d] * inv
    return vec^


struct RankedSemanticMatch(Copyable, Movable):
    var node_index: Int
    var dom_node: Int32
    var role_name: String
    var text: String
    var score: Float32

    def __init__(out self, node_index: Int, dom_node: Int32, role_name: String, text: String, score: Float32):
        self.node_index = node_index
        self.dom_node = dom_node
        self.role_name = role_name
        self.text = text
        self.score = score


def rank_semantic_nodes(
    sem: SemanticTree, query: String, top_k: Int = 5
) raises -> List[RankedSemanticMatch]:
    """Ranks SemanticTree nodes against `query` using SIMD cosine similarity in-process."""
    var q_emb = embed_text_local(query)
    var q_ptr = q_emb.read_ptr()
    var scored = List[RankedSemanticMatch]()

    for i in range(len(sem.nodes)):
        var txt = sem.nodes[i].text
        if txt.byte_length() == 0:
            continue
        var n_emb = embed_text_local(txt)
        var sim = cosine_similarity_simd(q_ptr, n_emb.read_ptr(), EMBED_DIM)
        scored.append(
            RankedSemanticMatch(
                i, sem.nodes[i].dom_node, semantic_role_name(sem.nodes[i].role), txt, sim
            )
        )

    # Insertion sort descending by score
    var m = len(scored)
    for a in range(1, m):
        var cur = scored[a].copy()
        var b = a - 1
        while b >= 0 and scored[b].score < cur.score:
            scored[b + 1] = scored[b].copy()
            b -= 1
        scored[b + 1] = cur^

    var limit = top_k if top_k < m else m
    var out = List[RankedSemanticMatch]()
    for i in range(limit):
        out.append(scored[i].copy())
    return out^


struct PageSafetySignals(Copyable, Movable):
    var script_count: Int
    var external_link_count: Int
    var tracker_hits: Int
    var risk_score: Float32

    def __init__(out self):
        self.script_count = 0
        self.external_link_count = 0
        self.tracker_hits = 0
        self.risk_score = 0.0


def _contains_substr(haystack: String, needle: String) -> Bool:
    var hb = haystack.as_bytes()
    var nb = needle.as_bytes()
    var hn = len(hb)
    var nn = len(nb)
    if nn == 0 or nn > hn:
        return False
    for i in range(hn - nn + 1):
        var ok = True
        for k in range(nn):
            if ascii_tolower_byte(hb[i + k]) != ascii_tolower_byte(nb[k]):
                ok = False
                break
        if ok:
            return True
    return False


def analyze_page_signals(doc: DomDocument) -> PageSafetySignals:
    """Fast local heuristic + tracker signal pass over the flat SoA DOM (0 network calls)."""
    var sig = PageSafetySignals()
    var scripts = doc.query_by_tag("script")
    sig.script_count = len(scripts)
    for i in range(len(scripts)):
        var src = doc.get_attr(Int(scripts[i]), "src")
        if (
            _contains_substr(src, "analytics")
            or _contains_substr(src, "doubleclick")
            or _contains_substr(src, "gtag")
            or _contains_substr(src, "pixel")
            or _contains_substr(src, "tracker")
        ):
            sig.tracker_hits += 1

    var links = doc.query_by_tag("a")
    for i in range(len(links)):
        var href = doc.get_attr(Int(links[i]), "href")
        if href.startswith("http://") or href.startswith("https://"):
            sig.external_link_count += 1

    var raw_risk = Float32(sig.tracker_hits) * 0.25 + Float32(sig.script_count) * 0.02
    sig.risk_score = raw_risk if raw_risk <= 1.0 else Float32(1.0)
    return sig^
