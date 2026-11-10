#!/usr/bin/env python3
"""Syntax check of all Swift sources (tree-sitter). Not a substitute for an Xcode build."""
import sys, pathlib, tree_sitter, tree_sitter_swift
p = tree_sitter.Parser(tree_sitter.Language(tree_sitter_swift.language()))
bad = 0
def walk(n, out):
    if n.type == "ERROR" or n.is_missing: out.append(n)
    for c in n.children:
        if c.has_error or c.is_missing: walk(c, out)
for f in sorted(pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "LifeOS").rglob("*.swift")):
    src = f.read_bytes(); t = p.parse(src)
    if t.root_node.has_error:
        errs = []; walk(t.root_node, errs); bad += 1
        for e in errs[:4]: print(f"{f}:{e.start_point[0]+1}: syntax error near: {src[e.start_byte:e.start_byte+60]!r}")
print("files with errors:", bad)
sys.exit(1 if bad else 0)
