#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-only
"""Writes the Metal shader that LiveRenderer/Renderer.mm carries as a string to a .metal file.

The phone compiles that string when backboardd starts. A mistake in it does not crash anything:
the live renderer just never switches on and the glass falls back to its still picture. So the
build compiles the same text with Xcode's Metal compiler first and stops on any error.

Usage: extract_shader.py <Renderer.mm> <out.metal>
"""
import sys


def main():
    if len(sys.argv) != 3:
        print(__doc__)
        return 2
    text = open(sys.argv[1], encoding="utf-8").read()
    opening, closing = 'kShaderSrc = R"MSL(', ')MSL";'
    start = text.find(opening)
    if start < 0 or text.count(opening) != 1:
        print("the shader string was not found exactly once", file=sys.stderr)
        return 1
    start += len(opening)
    end = text.find(closing, start)
    if end < 0:
        print("the shader string has no end", file=sys.stderr)
        return 1
    shader = text[start:end]
    with open(sys.argv[2], "w", encoding="utf-8", newline="\n") as out:
        out.write(shader)
    print("%d lines of Metal source written to %s" % (shader.count("\n"), sys.argv[2]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
