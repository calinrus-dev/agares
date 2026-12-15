"""Agares navigation pipeline orchestrating Fetch -> SIMD HTML5 -> CSS -> Layout -> DisplayList -> Raster."""

from aga_core import pal_peak_rss_kb, pal_time_ns
from aga_css import ComputedStyleTable, Stylesheet, compute_styles, parse_stylesheet
from aga_dom import DomDocument, parse_html_bytes
from aga_layout import (
    DisplayList,
    Framebuffer,
    LayoutTree,
    build_display_list,
    compute_layout,
    rasterize_display_list,
)
from aga_net import HttpResponse, NetCache, fetch_url


struct NavigationTiming(Copyable, Movable):
    var fetch_us: Float64
    var parse_us: Float64
    var style_us: Float64
    var layout_us: Float64
    var display_us: Float64
    var raster_us: Float64
    var total_us: Float64
    var bytes_in: Int
    var dom_nodes: Int
    var css_rules: Int
    var layout_boxes: Int
    var display_cmds: Int
    var peak_rss_kb: UInt64

    def __init__(out self):
        self.fetch_us = 0.0
        self.parse_us = 0.0
        self.style_us = 0.0
        self.layout_us = 0.0
        self.display_us = 0.0
        self.raster_us = 0.0
        self.total_us = 0.0
        self.bytes_in = 0
        self.dom_nodes = 0
        self.css_rules = 0
        self.layout_boxes = 0
        self.display_cmds = 0
        self.peak_rss_kb = 0


struct PagePipelineResult(Movable):
    var response: HttpResponse
    var doc: DomDocument
    var sheet: Stylesheet
    var styles: ComputedStyleTable
    var layout: LayoutTree
    var display_list: DisplayList
    var framebuffer: Framebuffer
    var has_framebuffer: Bool
    var timing: NavigationTiming

    def __init__(
        out self,
        var response: HttpResponse,
        var doc: DomDocument,
        var sheet: Stylesheet,
        var styles: ComputedStyleTable,
        var layout: LayoutTree,
        var display_list: DisplayList,
        var framebuffer: Framebuffer,
        has_framebuffer: Bool,
        var timing: NavigationTiming,
    ):
        self.response = response^
        self.doc = doc^
        self.sheet = sheet^
        self.styles = styles^
        self.layout = layout^
        self.display_list = display_list^
        self.framebuffer = framebuffer^
        self.has_framebuffer = has_framebuffer
        self.timing = timing^

    def __init__(out self, *, deinit move: Self):
        self.response = move.response^
        self.doc = move.doc^
        self.sheet = move.sheet^
        self.styles = move.styles^
        self.layout = move.layout^
        self.display_list = move.display_list^
        self.framebuffer = move.framebuffer^
        self.has_framebuffer = move.has_framebuffer
        self.timing = move.timing^


struct BrowserEngine(Copyable, Movable):
    """Top-level Agares tab/navigation engine with zero-copy NetCache."""

    var cache: NetCache

    def __init__(out self, cache_capacity: Int = 64):
        self.cache = NetCache(cache_capacity)

    def load_document(mut self, target: String, timeout_ms: Int = 5000) raises -> Tuple[HttpResponse, DomDocument, Float64, Float64]:
        var t0 = pal_time_ns()
        var resp = fetch_url(target, self.cache, timeout_ms)
        var t1 = pal_time_ns()
        var doc = parse_html_bytes(resp.body.read_ptr(), resp.body_len)
        var t2 = pal_time_ns()
        var fetch_us = Float64(t1 - t0) / 1000.0
        var parse_us = Float64(t2 - t1) / 1000.0
        return Tuple[HttpResponse, DomDocument, Float64, Float64](resp^, doc^, fetch_us, parse_us)

    def run_pipeline(
        mut self,
        target: String,
        viewport_w: Int = 1280,
        viewport_h: Int = 720,
        do_raster: Bool = False,
        threads: Int = 0,
        timeout_ms: Int = 5000,
    ) raises -> PagePipelineResult:
        var t_all0 = pal_time_ns()
        var timing = NavigationTiming()

        var t0 = pal_time_ns()
        var resp = fetch_url(target, self.cache, timeout_ms)
        var t1 = pal_time_ns()
        var doc = parse_html_bytes(resp.body.read_ptr(), resp.body_len)
        var t2 = pal_time_ns()

        var css_src = doc.extract_style_blocks()
        var sheet = parse_stylesheet(css_src)
        var styles = compute_styles(doc, sheet)
        var t3 = pal_time_ns()

        var layout = compute_layout(doc, styles, viewport_w, viewport_h)
        var t4 = pal_time_ns()

        var dl = build_display_list(doc, styles, layout)
        var t5 = pal_time_ns()

        var fb = Framebuffer(1, 1)
        if do_raster:
            fb = rasterize_display_list(dl, threads)
        var t6 = pal_time_ns()

        timing.fetch_us = Float64(t1 - t0) / 1000.0
        timing.parse_us = Float64(t2 - t1) / 1000.0
        timing.style_us = Float64(t3 - t2) / 1000.0
        timing.layout_us = Float64(t4 - t3) / 1000.0
        timing.display_us = Float64(t5 - t4) / 1000.0
        timing.raster_us = Float64(t6 - t5) / 1000.0 if do_raster else 0.0
        timing.total_us = Float64(t6 - t_all0) / 1000.0
        timing.bytes_in = resp.body_len
        timing.dom_nodes = doc.node_count()
        timing.css_rules = sheet.rule_count()
        timing.layout_boxes = layout.box_count()
        timing.display_cmds = dl.cmd_count()
        timing.peak_rss_kb = pal_peak_rss_kb()

        return PagePipelineResult(
            resp^,
            doc^,
            sheet^,
            styles^,
            layout^,
            dl^,
            fb^,
            do_raster,
            timing^,
        )
