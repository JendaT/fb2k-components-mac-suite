#!/usr/bin/env python3
"""Turn Resources/Renderers into src/UI/GpuRendererSources.cpp and core's DesignTable.cpp.

The GPU designs ship as shader source inside the binary and are compiled at run
time. build.sh runs this before every build. The shaders' file is git-ignored;
the table of the designs is committed, as other platforms' builds don't run
this: commit it with a changed approach.json. Files are only written when their
content changes, so an unchanged tree recompiles nothing.

Usage: embed_renderers.py [--check]
  --check  write nothing, and fail when core's table is not up to date
"""

import json
import os
import re
import sys

PROJECT_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
RENDERERS = os.path.join(PROJECT_DIR, "Resources", "Renderers")
SHADERS = os.path.join(PROJECT_DIR, "src", "UI", "GpuRendererSources.cpp")
TABLE = os.path.join(PROJECT_DIR, "..", "..", "core", "wave_seekbar", "DesignTable.cpp")
DELIMITER = "JLGPU"
MAX_SETTLES = 600   # kMaxSettles in DesignProgram.h
FIRST_OWN_SLOT = 8  # kFirstOwnSlot in ShaderLayout.h
MAX_WRITTEN = 8     # d3d::kMaxWritten in ShaderLayout.h


def fail(message):
    sys.exit("embed_renderers.py: " + message)


def read(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except (OSError, UnicodeDecodeError) as e:
        fail("%s: %s" % (path, e))


def literal(text, path):
    if ")" + DELIMITER + '"' in text or "\0" in text:
        fail("%s cannot be embedded as a raw string" % path)
    return 'R"%s(%s)%s"' % (DELIMITER, text, DELIMITER)


def check(design, path):
    """The keys the engine must not guess at; it checks them again, and the rest, when it compiles."""
    if not isinstance(design, dict) or not isinstance(design.get("passes"), list):
        fail("%s: no passes" % path)
    if not isinstance(design.get("nativeResolution", False), bool):
        fail("%s: nativeResolution is not true or false" % path)
    for index, entry in enumerate(design["passes"]):
        if not isinstance(entry, dict):
            fail("%s: pass %d is not an object" % (path, index))
        if "counts" in entry:
            sizes = {b.get("name"): b.get("count", 0) * b.get("stride", 0) for b in design.get("buffers", []) if isinstance(b, dict)}
            if entry.get("type") != "draw" or sizes.get(entry["counts"], 0) < 8:
                fail("%s: pass %d: counts is not a buffer of two uints for a draw" % (path, index))
        if "settles" not in entry:
            continue
        if type(entry["settles"]) is not int or not 1 <= entry["settles"] <= MAX_SETTLES:
            fail("%s: pass %d: settles is not a whole number from 1 to %d" % (path, index, MAX_SETTLES))
        if entry.get("target") == "screen":
            fail("%s: pass %d: a pass to the screen cannot settle" % (path, index))


def flags(shader):
    """The columns of DesignSource that say what a shader reads."""
    words = (("accent(u)", "u.acR", "u.acG", "u.acB"), ("bgCol(u)", "u.bgR", "u.bgG", "u.bgB"),
             ("[[buffer(1)]]",), ("[[buffer(2)]]",), ("[[buffer(3)]]",))
    return ", ".join("true" if any(w in shader for w in group) else "false" for group in words)


def written(parameters):
    """The (kind, slot) pairs of a parameter list that the function may write."""
    found = set()
    for parameter in parameters.split(","):
        m = re.search(r"\[\[\s*(buffer|texture)\s*\(\s*(\d+)\s*\)\s*\]\]", parameter)
        # A template's arguments are cut at the comma too, so its access stands in the part with the slot
        if m and (re.search(r"\bdevice\b", parameter) and not re.search(r"\bconst\b", parameter) if m.group(1) == "buffer"
                  else re.search(r"access::(write|read_write)\b", parameter)):
            found.add((m.group(1), int(m.group(2))))
    return found


def writes(design, shader, path):
    """The PassWrites of DesignSource: what each pass writes of its own textures and buffers."""
    code = re.sub(r"//[^\n]*|/\*.*?\*/", " ", shader, flags=re.DOTALL)
    kernels = {}

    def take(m):
        kernels[m.group(1)] = written(m.group(2))
        return ""
    # Up to the body; a slot's brackets are the only ones in it
    rest = re.sub(r"\bkernel\s+void\s+(\w+)\s*\(([^{]*)\)\s*\{", take, code)
    if written(rest):
        fail("%s: something else than a kernel writes a texture or buffer" % path)
    masks = []
    for index, entry in enumerate(design["passes"]):
        mask = {"texture": 0, "buffer": 0}
        if entry.get("type") == "compute":
            if entry.get("fn") not in kernels:
                fail("%s: pass %d: no kernel %s" % (path, index, entry.get("fn")))
            own = {"texture": len(entry.get("tex", [])), "buffer": len(entry.get("buf", []))}
            for kind, slot in kernels[entry["fn"]]:
                if not 0 <= slot - FIRST_OWN_SLOT < own[kind]:
                    fail("%s: pass %d writes %s %d, which is not its own" % (path, index, kind, slot))
                mask[kind] |= 1 << (slot - FIRST_OWN_SLOT)
            if sum(bin(m).count("1") for m in mask.values()) > MAX_WRITTEN:
                fail("%s: pass %d writes more than %d textures and buffers" % (path, index, MAX_WRITTEN))
        masks.append("{ 0x%x, 0x%x }" % (mask["texture"], mask["buffer"]))
    return ", ".join(masks)


def write(path, content):
    if os.path.exists(path) and read(path) == content:
        return False
    temporary = path + ".tmp"
    with open(temporary, "w", encoding="utf-8", newline="\n") as f:
        f.write(content)
    os.replace(temporary, path)
    return True


def main():
    checking = sys.argv[1:] == ["--check"]
    if sys.argv[1:] and not checking:
        fail("unknown option " + sys.argv[1])
    if not os.path.isdir(RENDERERS):
        fail("no folder " + RENDERERS)
    folders = sorted(d for d in os.listdir(RENDERERS) if os.path.isdir(os.path.join(RENDERERS, d)))
    shaders, table, masks, seen = [], [], [], set()
    for folder in folders:
        m = re.fullmatch(r"(\d\d)-([a-z0-9-]+)", folder)
        if not m:
            fail("folder %s is not named NN-slug" % folder)
        number, slug = int(m.group(1)), m.group(2)
        if number in seen or slug in seen:
            fail("%s: number or slug used twice" % folder)
        seen.update((number, slug))
        json_path = os.path.join(RENDERERS, folder, "approach.json")
        shader_path = os.path.join(RENDERERS, folder, "shader.metal")
        try:
            design = json.loads(read(json_path))
        except ValueError as e:
            fail("%s: %s" % (json_path, e))
        check(design, json_path)
        text = json.dumps(design, ensure_ascii=False, separators=(",", ":"))
        shader = read(shader_path)
        shaders.append('    {"%s",\n%s},\n' % (slug, literal(shader, shader_path)))
        masks.append("    static constexpr PassWrites kWrites%d[] = { %s };\n" % (number, writes(design, shader, shader_path)))
        table.append('    { %d, "%s",\n      %s,\n      %s, kWrites%d },\n' % (number, slug, literal(text, json_path), flags(shader), number))
    if not shaders:
        fail("no designs in " + RENDERERS)

    common_path = os.path.join(RENDERERS, "common.metal")
    source = (
        "// Generated by Scripts/embed_renderers.py from Resources/Renderers. Do not edit.\n\n"
        '#include "GpuRendererSources.h"\n\n'
        "JL_COMPONENT_BEGIN(wave_seekbar)\n\n"
        "const char *const kCommonShaderSource = " + literal(read(common_path), common_path) + ";\n\n"
        "const ShaderSource kShaderSources[] = {\n" + "".join(shaders) + "};\n"
        "const size_t kShaderSourceCount = %d;\n\n" % len(shaders)
        + "JL_COMPONENT_END\n")
    designs = (
        "//\n//  DesignTable.cpp\n//  foo_wave_seekbar_mac\n//\n"
        "//  Written by embed_renderers.py from the Mac component's Resources/Renderers.\n"
        "//  Do not edit.\n//\n\n"
        '#include "wave_seekbar/DesignTable.h"\n\n'
        "JL_COMPONENT_BEGIN(wave_seekbar)\n\n"
        "std::span<const DesignSource> designSources() {\n"
        + "".join(masks) +
        "    static constexpr DesignSource kSources[] = {\n" + "".join(table) + "    };\n"
        "    return kSources;\n}\n\n"
        "JL_COMPONENT_END\n")

    if checking:
        if not os.path.exists(TABLE) or read(TABLE) != designs:
            fail("core/wave_seekbar/DesignTable.cpp is not up to date: run this script and commit it")
        return
    for path, content in ((SHADERS, source), (TABLE, designs)):
        if write(path, content):
            print("Embedded %d GPU designs in %s" % (len(shaders), os.path.relpath(path, PROJECT_DIR)))


main()
