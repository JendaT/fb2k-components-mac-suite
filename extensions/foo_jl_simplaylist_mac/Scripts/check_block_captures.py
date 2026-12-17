#!/usr/bin/env python3
"""The block_captures suite (run_tests.sh): no block literal in src/ uses a C++ reference parameter of the function or
method around it, unless the block goes to a callee known to run it at once.

Clang captures a variable of reference type in a block as the reference: the block holds the address of the caller's
object, not a copy of it (knowledge_base/16_BLOCKS_AND_CPP_REFERENCES.md). A block that runs later, through
dispatch_async, a timer or a completion, then reads whatever is at that address once the caller's object is gone. Local
search's deliver() did that with a JobPtr and crashed the app at its first search (2026-12-17). Copy the value into a
local first (JobPtr held = job;) or take the parameter by value.

What it reads: C functions and Objective-C methods in src/**/*.mm and *.m, comments and string literals blanked out. A
use of the name right before a colon (a selector's label, `cover:`) doesn't count. Blocks passed straight to a callee in
SYNC_CALLEES run before it returns, so they are left out. A negative control runs first: a sample with one deferred
capture must be reported, or the suite fails.

Usage: check_block_captures.py [files...]   (no files: every .mm and .m under src/)
Exit 0 with none found, 1 with any (each printed as path:line), 2 when the control fails.
"""

import os
import re
import sys

# Callees that run the block before they return: a C function's name, or an Objective-C selector's last label.
SYNC_CALLEES = {
    "runGuarded",  # Core/RunGuarded.h: the body runs at once inside its try
    "guarded",     # SourceHost.mm: a provider call, at once
    "enumerateIndexesUsingBlock",
    "enumerateObjectsUsingBlock",
    "enumerateKeysAndObjectsUsingBlock",
    "indexesOfObjectsPassingTest",
    "sortedArrayUsingComparator",
    "sortUsingComparator",
}

CONTROL = """
void later(const std::shared_ptr<int> &value) {
    dispatch_async(dispatch_get_main_queue(), ^{
        use(*value);
    });
}
- (void)now:(const std::string &)text {
    simplaylist::runGuarded("Now", ^{
        use(text);
    });
}
"""


def blank(src):
    """src with comments and the insides of string and character literals blanked, offsets and newlines kept."""
    out = list(src)
    i, n = 0, len(src)
    while i < n:
        if src.startswith("//", i):
            j = src.find("\n", i)
            j = n if j < 0 else j
            for k in range(i, j):
                out[k] = " "
            i = j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2)
            j = n if j < 0 else j + 2
            for k in range(i, j):
                if out[k] != "\n":
                    out[k] = " "
            i = j
        elif src[i] in "\"'":
            quote = src[i]
            j = i + 1
            while j < n and src[j] != quote and src[j] != "\n":
                j += 2 if src[j] == "\\" else 1
            for k in range(i + 1, min(j, n)):
                out[k] = " "
            i = j + 1
        else:
            i += 1
    return "".join(out)


def closing_brace(text, at):
    """The index of the brace that closes the one at text[at]."""
    depth = 0
    for j in range(at, len(text)):
        if text[j] == "{":
            depth += 1
        elif text[j] == "}":
            depth -= 1
            if depth == 0:
                return j
    return len(text)


FUNCTION = re.compile(r"(?:^|\n)[A-Za-z_][^;{}()\n#]*?\(([^;{}]*?)\)\s*(?:const\s*)?(?:override\s*)?(?:noexcept\s*)?\{",
                      re.S)
METHOD = re.compile(r"\n[-+]\s*\([^)]*\)[^{;]*?\{", re.S)
REF_PARAM = re.compile(r"&\s*([A-Za-z_]\w*)\s*$")
METHOD_REF_PARAM = re.compile(r":\s*\((?:const\s+)?[\w:<>,\s\*]+&\s*\)\s*([A-Za-z_]\w*)")
BLOCK = re.compile(r"\^\s*(?:\([^)]*\))?\s*(?:->\s*[\w:<>]+\s*)?\{")


def callee_of(text, caret):
    """The function or selector label a block literal at text[caret] is passed to, or None."""
    depth = 0
    i = caret - 1
    while i >= 0:
        c = text[i]
        if c in ")]":
            depth += 1
        elif c in "([":
            if depth == 0:
                if c == "(":
                    m = re.search(r"([A-Za-z_]\w*)\s*$", text[:i])
                    return m.group(1) if m else None
                return None
            depth -= 1
        elif c == ":" and depth == 0 and (i == 0 or text[i - 1] != ":") and text[i + 1:i + 2] != ":":
            m = re.search(r"([A-Za-z_]\w*)\s*$", text[:i])
            return m.group(1) if m else None
        elif c in ";{}" and depth == 0:
            return None
        i -= 1
    return None


def uses(block, name):
    for m in re.finditer(r"(?<![\w.>])" + re.escape(name) + r"(?!\w)", block):
        rest = block[m.end():].lstrip()
        if rest.startswith(":") and not rest.startswith("::"):
            continue  # a selector's label
        return True
    return False


def findings(raw):
    """(line, parameter) for each block that uses a reference parameter of its function or method."""
    text = blank(raw)
    found = []
    spans = []
    for m in FUNCTION.finditer(text):
        refs = []
        for param in m.group(1).split(","):
            if "(^" in param:
                continue
            pm = REF_PARAM.search(param.strip())
            if pm:
                refs.append(pm.group(1))
        spans.append((m.end() - 1, refs))
    for m in METHOD.finditer(text):
        spans.append((m.end() - 1, METHOD_REF_PARAM.findall(text[m.start():m.end()])))
    for open_at, refs in spans:
        if not refs:
            continue
        close_at = closing_brace(text, open_at)
        body = text[open_at:close_at]
        for b in BLOCK.finditer(body):
            if callee_of(body, b.start()) in SYNC_CALLEES:
                continue
            start = b.end() - 1
            block = body[start:closing_brace(body, start)]
            for name in refs:
                if uses(block, name):
                    found.append((raw.count("\n", 0, open_at + start) + 1, name))
                    break
    return sorted(set(found))


def main():
    control = findings(CONTROL)
    if [name for _, name in control] != ["value"]:
        print("the negative control wasn't caught as it should be: %s" % control)
        return 2
    root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
    files = sys.argv[1:]
    if not files:
        for folder, _, names in os.walk(os.path.join(root, "src")):
            files += [os.path.join(folder, n) for n in sorted(names) if n.endswith((".mm", ".m"))]
    bad = 0
    for path in sorted(files):
        with open(path, encoding="utf-8", errors="replace") as f:
            raw = f.read()
        for line, name in findings(raw):
            print("%s:%d: a block uses the reference parameter %s; copy it into a local first"
                  % (os.path.relpath(path, root), line, name))
            bad += 1
    if bad:
        return 1
    print("block_captures: %d files, no block uses a reference parameter" % len(files))
    return 0


if __name__ == "__main__":
    sys.exit(main())
