"""Standalone Agares DOM Package (`aga_dom`, depends on `aga_core` only)."""

from .semantic import (
    ROLE_BUTTON,
    ROLE_HEADING,
    ROLE_IMAGE,
    ROLE_INPUT,
    ROLE_LANDMARK,
    ROLE_LINK,
    ROLE_LIST_ITEM,
    ROLE_PARAGRAPH,
    ROLE_TEXT,
    SemanticNode,
    SemanticTree,
    extract_semantic_tree,
    semantic_role_name,
)
from .tokenizer import parse_html, parse_html_bytes
from .tree import (
    DomAttr,
    DomDocument,
    MAX_DOM_ATTRS,
    MAX_DOM_DEPTH,
    MAX_DOM_NODES,
    NODE_COMMENT,
    NODE_DOCUMENT,
    NODE_ELEMENT,
    NODE_TEXT,
)
