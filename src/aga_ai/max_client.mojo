"""Tier-2 Modular MAX Serve HTTP bridge with safe JSON escaping and Tier-0 Mojo SIMD fallback."""

from aga_core import (
    AccelProbeInfo,
    pal_accel_probe,
    pal_max_http_post_json,
    parse_url,
    slice_to_string,
)
from aga_dom import SemanticTree
from .semantic_engine import RankedSemanticMatch, rank_semantic_nodes


def json_escape_string(text: String) -> String:
    var b = text.as_bytes()
    var out = String()
    for i in range(len(b)):
        var c = b[i]
        if c == 34:  # '"'
            out += '\\"'
        elif c == 92:  # '\\'
            out += "\\\\"
        elif c == 10:  # '\n'
            out += "\\n"
        elif c == 13:  # '\r'
            out += "\\r"
        elif c == 9:  # '\t'
            out += "\\t"
        elif c >= 32 and c < 127:
            out += chr(Int(c))
        else:
            out += " "
    return out^


def _extract_json_content_field(resp_text: String) -> String:
    """Extracts the first `"content":"..."` field from an OpenAI/MAX Serve chat JSON response."""
    var b = resp_text.as_bytes()
    var n = len(b)
    var key = '"content"'
    var kb = key.as_bytes()
    var kn = len(kb)
    var pos = -1
    for i in range(n - kn):
        var eq = True
        for k in range(kn):
            if b[i + k] != kb[k]:
                eq = False
                break
        if eq:
            pos = i + kn
            break
    if pos < 0:
        return ""
    while pos < n and (b[pos] == 32 or b[pos] == 58 or b[pos] == 9):
        pos += 1
    if pos >= n or b[pos] != 34:
        return ""
    pos += 1
    var out = String()
    while pos < n:
        var c = b[pos]
        if c == 92 and pos + 1 < n:  # escape
            var nxt = b[pos + 1]
            if nxt == 110:
                out += "\n"
            elif nxt == 116:
                out += "\t"
            elif nxt == 34:
                out += '"'
            elif nxt == 92:
                out += "\\"
            else:
                out += chr(Int(nxt))
            pos += 2
            continue
        if c == 34:
            break
        out += chr(Int(c))
        pos += 1
    return out^


struct MaxInferenceResult(Copyable, Movable):
    var backend_used: String
    var max_online: Bool
    var answer: String
    var matches: List[RankedSemanticMatch]

    def __init__(out self):
        self.backend_used = "tier0-mojo-simd"
        self.max_online = False
        self.answer = ""
        self.matches = List[RankedSemanticMatch]()

    def __init__(out self, *, copy: Self):
        self.backend_used = copy.backend_used
        self.max_online = copy.max_online
        self.answer = copy.answer
        self.matches = copy.matches.copy()

    def __init__(out self, *, deinit move: Self):
        self.backend_used = move.backend_used^
        self.max_online = move.max_online
        self.answer = move.answer^
        self.matches = move.matches^


struct MaxClient(Copyable, Movable):
    """Connects Agares SemanticTree queries to local Modular MAX Serve with Tier-0 fallback."""

    var host: String
    var port: Int
    var model: String

    def __init__(out self, endpoint_url: String = "http://127.0.0.1:8000", model: String = "default"):
        self.host = "127.0.0.1"
        self.port = 8000
        self.model = model
        try:
            var u = parse_url(endpoint_url)
            if u.host.byte_length() > 0:
                self.host = u.host
            if u.effective_port() > 0:
                self.port = u.effective_port()
        except:
            pass

    def probe(self) -> AccelProbeInfo:
        return pal_accel_probe(self.host, self.port)

    def query_semantic_tree(
        self, sem: SemanticTree, query: String, top_k: Int = 5, use_max_if_online: Bool = True
    ) raises -> MaxInferenceResult:
        var res = MaxInferenceResult()
        # Always run sub-millisecond Tier-0 local Mojo SIMD ranking for grounding.
        res.matches = rank_semantic_nodes(sem, query, top_k)

        if use_max_if_online:
            var info = self.probe()
            res.max_online = info.has_max_serve()
            if res.max_online:
                var ctx = sem.format_compact()
                var prompt = "Page semantic tree:\n" + ctx + "\nQuestion: " + query
                var body = (
                    '{"model":"'
                    + json_escape_string(self.model)
                    + '","temperature":0.1,"max_tokens":256,"messages":['
                    + '{"role":"system","content":"Answer concisely using only the provided Agares SemanticTree."},'
                    + '{"role":"user","content":"'
                    + json_escape_string(prompt)
                    + '"}]}'
                )
                try:
                    var raw = pal_max_http_post_json(
                        self.host, self.port, "/v1/chat/completions", body, 15000
                    )
                    var raw_str = slice_to_string(raw.read_ptr(), 0, raw.size)
                    var extracted = _extract_json_content_field(raw_str)
                    if extracted.byte_length() > 0:
                        res.backend_used = "tier2-modular-max"
                        res.answer = extracted^
                        return res^
                except:
                    pass

        res.backend_used = "tier0-mojo-simd"
        if len(res.matches) > 0:
            var summary = String("Top local semantic matches:")
            for i in range(len(res.matches)):
                summary += (
                    "\n  - ["
                    + res.matches[i].role_name
                    + " #"
                    + String(res.matches[i].dom_node)
                    + "] "
                    + res.matches[i].text
                )
            res.answer = summary^
        else:
            res.answer = "No semantic content extracted."
        return res^
