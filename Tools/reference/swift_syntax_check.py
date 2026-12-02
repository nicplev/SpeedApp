"""Parses every Swift file with tree-sitter and reports syntax errors.

This is a syntax check only. It does not type-check and does not replace a
build in Xcode.

Needs: pip install tree-sitter tree-sitter-swift
Run:   python3 Tools/reference/swift_syntax_check.py <folder>
"""
import pathlib
import sys

import tree_sitter_swift
from tree_sitter import Language, Parser

parser = Parser(Language(tree_sitter_swift.language()))


def errors(node, out):
    if node.type == "ERROR" or node.is_missing:
        out.append(node)
        return
    for child in node.children:
        if child.has_error or child.is_missing:
            errors(child, out)


root = pathlib.Path(sys.argv[1])
bad = 0
files = sorted(root.rglob("*.swift"))
for path in files:
    source = path.read_bytes()
    tree = parser.parse(source)
    found = []
    if tree.root_node.has_error:
        errors(tree.root_node, found)
    for node in found:
        bad += 1
        line = node.start_point[0] + 1
        text = source.splitlines()[node.start_point[0]].decode(errors="replace").strip()
        print(f"{path.relative_to(root)}:{line}: {node.type} {'(missing)' if node.is_missing else ''} | {text[:100]}")
print(f"{len(files)} files, {bad} syntax problems")
