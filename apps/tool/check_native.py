#!/usr/bin/env python3
"""The native code in an APK or a bundle: apps/tool/check_native.py <file> [kind of processor]...

Fails when a kind of processor it carries has no Flutter engine and app code (the app would install there and stop at once),
when one of the asked kinds is missing, or when 64 bit code is not laid out for phones with 16 KB memory pages, which Google
Play refuses.
"""
import struct
import sys
import zipfile


def page_size(elf: bytes) -> int:
    """The smallest alignment of the parts a 64 bit library is loaded in."""
    if elf[:4] != b"\x7fELF" or elf[4] != 2:
        raise ValueError("not a 64 bit library")
    (offset,) = struct.unpack_from("<Q", elf, 32)
    size, count = struct.unpack_from("<HH", elf, 54)
    return min(
        struct.unpack_from("<Q", elf, offset + i * size + 48)[0]
        for i in range(count)
        if struct.unpack_from("<I", elf, offset + i * size)[0] == 1  # PT_LOAD
    )


def main() -> int:
    path, asked = sys.argv[1], set(sys.argv[2:])
    kinds: dict[str, set[str]] = {}
    problems = []
    with zipfile.ZipFile(path) as z:
        for name in z.namelist():
            parts = name.split("/")
            if name.endswith(".so") and "lib" in parts[:-1]:
                kind = parts[parts.index("lib") + 1]
                kinds.setdefault(kind, set()).add(parts[-1])
                if kind.endswith("64") or kind.endswith("v8a"):
                    align = page_size(z.read(name))
                    if align < 16384:
                        problems.append(f"{name}: laid out for pages of {align} bytes, not 16384")
    for kind, libraries in sorted(kinds.items()):
        print(f"{kind}: {', '.join(sorted(libraries))}")
        for needed in ("libflutter.so", "libapp.so"):
            if needed not in libraries:
                problems.append(f"{kind}: no {needed}")
    problems += [f"{kind}: missing" for kind in sorted(asked - set(kinds))]
    for p in problems:
        print(f"  {p}", file=sys.stderr)
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
