#!/usr/bin/env python3
"""Splice the tables printed by SPL_GOLDEN_RECORD=1 into SimPlaylistViewListGoldenTests.mm.

Usage: SPL_GOLDEN_RECORD=1 build/tests/SimPlaylistViewListGoldenTests | Scripts/rerecord_golden.py
       (or pass a file of that output as the one argument)
"""
import re, sys, pathlib

root = pathlib.Path(__file__).resolve().parent.parent
test = root / "Tests" / "SimPlaylistViewListGoldenTests.mm"
out = pathlib.Path(sys.argv[1]).read_text() if len(sys.argv) > 1 else sys.stdin.read()

def table(text, header):
    m = re.search(r"^" + re.escape(header) + r" = \{\n.*?^\};\n", text, re.S | re.M)
    if not m:
        sys.exit("table not found: " + header)
    return m.group(0)

src = test.read_text()
for header in ("const Recorded kRecorded[]", "const Recorded2x kRecorded2x[]"):
    src = src.replace(table(src, header), table(out, header), 1)
test.write_text(src)
print("updated", test)
