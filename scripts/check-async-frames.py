#!/usr/bin/env python3
"""Refuse a build whose objects give one shared async function more than one frame size.

The linker keeps one copy of a function that many objects define. It selects the code and the frame size apart,
so with two sizes the code can write past its frame, and the process aborts with "freed pointer was not the last
allocation". A debug build optimizes only some targets, which gives such copies (Sources/DirigibleCore/OneCopy.swift).

Usage: scripts/check-async-frames.py <build folder>, for example .build/debug. scripts/test-shards.sh runs it.
"""

import collections
import pathlib
import struct
import subprocess
import sys

MACHO_64 = b"\xcf\xfa\xed\xfe"
SEGMENT_64, SYMTAB = 0x19, 0x2
WEAK_DEFINITION = 0x80


def frames(data):
    """The name and the frame size of each weak async function pointer (a symbol that ends with Tu)."""
    if data[:4] != MACHO_64:
        return
    commands, at = struct.unpack_from("<I", data, 16)[0], 32
    sections, table = [], None
    for _ in range(commands):
        command, size = struct.unpack_from("<II", data, at)
        if command == SEGMENT_64:
            count = struct.unpack_from("<I", data, at + 64)[0]
            sections += [struct.unpack_from("<QQI", data, at + 104 + 80 * index) for index in range(count)]
        elif command == SYMTAB:
            table = struct.unpack_from("<IIII", data, at + 8)
        at += size
    if table is None:
        return
    symbols, count, strings, _ = table
    for index in range(count):
        name, kind, section, flags, value = struct.unpack_from("<IBBHQ", data, symbols + 16 * index)
        if kind & 0xEE != 0x0E or not flags & WEAK_DEFINITION:
            continue
        start = strings + name
        text = data[start : data.index(b"\0", start)]
        if text.endswith(b"Tu"):
            address, _, offset = sections[section - 1]
            yield text.decode(), struct.unpack_from("<iI", data, offset + value - address)[1]


def main():
    if len(sys.argv) != 2:
        sys.exit("usage: check-async-frames.py <build folder>")
    root = pathlib.Path(sys.argv[1])
    objects = sorted(root.glob("*.build/**/*.o"))
    if not objects:
        sys.exit(f"check-async-frames: no object in {root}")
    sizes = collections.defaultdict(lambda: collections.defaultdict(set))
    for path in objects:
        for name, size in frames(path.read_bytes()):
            sizes[name][size].add(path.relative_to(root).parts[0].removesuffix(".build"))
    mixed = {name: by_size for name, by_size in sizes.items() if len(by_size) > 1}
    if not mixed:
        return
    for name, by_size in sorted(mixed.items()):
        plain = subprocess.run(["xcrun", "swift-demangle", "-compact", name], capture_output=True, text=True)
        where = "; ".join(f"{size} bytes in {', '.join(sorted(targets))}" for size, targets in sorted(by_size.items()))
        print(f"check-async-frames: {plain.stdout.strip() or name}: {where}", file=sys.stderr)
    sys.exit("check-async-frames: call it through one function of DirigibleCore, as Sources/DirigibleCore/OneCopy.swift does")


if __name__ == "__main__":
    main()
