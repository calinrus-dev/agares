"""Standalone Agares Layout & SIMD Rasterizer Package (`aga_layout`)."""

from .box_tree import LayoutBox, LayoutTree, TextLine, build_display_list, char_advance, compute_layout
from .display_list import (
    CMD_BORDER,
    CMD_CLIP_POP,
    CMD_CLIP_PUSH,
    CMD_FLAG_BOLD,
    CMD_RECT,
    CMD_ROUNDED_RECT,
    CMD_TEXT_RUN,
    DisplayCmd,
    DisplayList,
    verify_display_cmd_layout,
)
from .rasterizer import Framebuffer, rasterize_display_list
