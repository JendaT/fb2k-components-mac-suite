#!/bin/bash
#
# check_shared_versions.sh - Two builds of a shared header with different versions, loaded into one process, each keep
# their own (p7-design K16, D218's hygiene at run time). Run for shared/JLPlayRouterCore.h (W11),
# shared/jl_pasteboard.h (W9) and shared/jl_playlist_kinds.h (display-profiles design A1).
#
# Every component that adopts the play router, the drag contract or the playlist kinds contract compiles its own copy
# of the header into its own bundle, and two installed components may carry different versions of it. The header's
# body is in "#pragma GCC visibility push(hidden)" so no bundle exports a jl_router, jl_pb or jl_kinds symbol: the
# dynamic loader coalesces exported weak definitions (inline functions) across images, which would make one component
# run the other's code.
#
# What it does for each header, in build/tests/shared_versions/<router|pasteboard|kinds>:
#   1. own1 is the header as it is (version V, read from its version constant's line: kRouterVersion,
#      kPasteboardVersion, kPlaylistKindsVersion); own2 the same with V+1. Both keep the inline namespace, the worst
#      case: a later version that forgot to bump it, so their symbols have the same names.
#   2. control1 and control2 are own1 and own2 with the two visibility pragmas taken out.
#   3. A library source is built against each into its own dylib, at -O0 so its inline call stays a call:
#      Tests/SharedVersionsLib.cpp as C++ for the router (jl_router::lockName()), Tests/SharedVersionsPasteboardLib.mm
#      as Objective-C++ with ARC, Foundation and AppKit for the pasteboard (jl_pb::entitiesPlist()'s v),
#      Tests/SharedVersionsKindsLib.cpp as C++ for the playlist kinds (jl_kinds::versionName()).
#      Tests/SharedVersionsMain.cpp loads them (RTLD_NOW | RTLD_GLOBAL).
#   4. nm -gU: the own dylibs export no symbol of the header's namespace; the control dylibs do (so the grep can see one).
#   5. own1 and own2 loaded together, in both orders: each reports its own version.
#   6. Control: control1 and control2 loaded together: the second reports the first's version. If it doesn't, the
#      loader didn't coalesce on this system, step 5 proves nothing here, and the check fails so someone looks.
#
# Run by run_tests.sh as the suite shared_versions, so build.sh and build_probe.sh run it on every build.
#
# Usage: check_shared_versions.sh
# Exits non-zero if any step fails.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_DIR="$(cd "$PROJECT_DIR/../.." && pwd)"
OUT_ROOT="$PROJECT_DIR/build/tests/shared_versions"
MAIN_SOURCE="$PROJECT_DIR/Tests/SharedVersionsMain.cpp"
MAIN="$OUT_ROOT/shared_versions_main"

if [ $# -gt 0 ]; then
    echo "ERROR: check_shared_versions.sh takes no arguments" >&2
    exit 1
fi

failures=0
fail() {
    echo "    FAIL $1"
    failures=$((failures + 1))
}

CXX_FLAGS=(-std=gnu++20 -mmacosx-version-min=12.0 -O0 -Wall
           -I "$PROJECT_DIR/../../core" -I "$PROJECT_DIR/../../shared/mac")
OBJCXX_FLAGS=(-x objective-c++ -fobjc-arc "${CXX_FLAGS[@]}")

mkdir -p "$OUT_ROOT"
if ! clang++ "${CXX_FLAGS[@]}" "$MAIN_SOURCE" -o "$MAIN"; then
    echo "    FAIL building the loader"
    echo "==> shared_versions: 1 failed"
    exit 1
fi

# check_header <tag> <header> <version constant> <namespace> <library source> <c++|objc++>
# Adds to failures; prints one summary line when the header passed every step.
check_header() {
    local tag="$1" header="$2" constant="$3" namespace="$4" lib_source="$5" language="$6"
    local out="$OUT_ROOT/$tag" file version_line v1 v2 side dir exported removed
    local before=$failures
    file="$(basename "$header")"
    version_line="^inline constexpr int $constant = [0-9][0-9]*;"

    echo "    -- $file"
    if [ "$(grep -c "$version_line" "$header" || true)" != "1" ]; then
        fail "$header has no single 'inline constexpr int $constant = N;' line: update this script"
        return
    fi
    v1="$(sed -n "s/^inline constexpr int $constant = \([0-9][0-9]*\);.*/\1/p" "$header")"
    v2=$((v1 + 1))

    mkdir -p "$out/own1" "$out/own2" "$out/control1" "$out/control2"
    cp "$header" "$out/own1/$file"
    sed "s/^inline constexpr int $constant = $v1;/inline constexpr int $constant = $v2;/" "$header" > "$out/own2/$file"
    for side in 1 2; do
        grep -v '^#pragma GCC visibility' "$out/own$side/$file" > "$out/control$side/$file"
    done
    if ! grep -q "^inline constexpr int $constant = $v2;" "$out/own2/$file"; then
        fail "$tag own2 didn't get version $v2"
    fi
    for side in 1 2; do
        removed=$(( $(wc -l < "$out/own$side/$file") - $(wc -l < "$out/control$side/$file") ))
        if [ "$removed" != "2" ]; then
            fail "$tag control$side: expected to take out 2 visibility pragmas (push and pop), took out $removed"
        fi
    done

    local flags=() link=()
    if [ "$language" = "objc++" ]; then
        flags=("${OBJCXX_FLAGS[@]}")
        link=(-framework Foundation -framework AppKit)
    else
        flags=("${CXX_FLAGS[@]}")
    fi
    for dir in own1 own2 control1 control2; do
        # link is empty for C++; expanding an empty array trips set -u on bash 3.2 (macOS), hence the +-form.
        if ! clang++ "${flags[@]}" -dynamiclib -install_name "@rpath/lib_${tag}_$dir.dylib" -I"$out/$dir" "$lib_source" \
            ${link[@]+"${link[@]}"} -o "$out/$dir/lib_${tag}_$dir.dylib"; then
            fail "building the $tag $dir dylib"
        fi
    done
    if [ "$failures" -gt "$before" ]; then
        return
    fi

    # Mangled names hold the namespace as written ("9jl_router", "5jl_pb", "8jl_kinds"), so a plain grep finds them.
    for dir in own1 own2; do
        exported="$(nm -gU "$out/$dir/lib_${tag}_$dir.dylib" | grep -c "$namespace" || true)"
        if [ "$exported" = "0" ]; then
            echo "    ok   $dir exports no $namespace symbol"
        else
            fail "$tag $dir exports $exported $namespace symbols"
        fi
    done
    for dir in control1 control2; do
        exported="$(nm -gU "$out/$dir/lib_${tag}_$dir.dylib" | grep -c "$namespace" || true)"
        if [ "$exported" = "0" ]; then
            fail "$tag $dir exports no $namespace symbol without the pragmas, so the nm check above can't see one"
        else
            echo "    ok   $dir exports $exported $namespace symbols without the pragmas"
        fi
    done

    if "$MAIN" own "$tag" "$out/own1/lib_${tag}_own1.dylib" "$v1" "$out/own2/lib_${tag}_own2.dylib" "$v2"; then
        echo "    ok   own1 then own2: each its own version"
    else
        fail "$tag own1 then own2: a dylib ran the other's code"
    fi
    if "$MAIN" own "$tag" "$out/own2/lib_${tag}_own2.dylib" "$v2" "$out/own1/lib_${tag}_own1.dylib" "$v1"; then
        echo "    ok   own2 then own1: each its own version"
    else
        fail "$tag own2 then own1: a dylib ran the other's code"
    fi
    if "$MAIN" mixed "$tag" "$out/control1/lib_${tag}_control1.dylib" "$v1" \
        "$out/control2/lib_${tag}_control2.dylib" "$v2"; then
        echo "    ok   control: without the pragmas the loader mixes the versions, so the check above can fail"
    else
        fail "$tag control: without the pragmas each kept its own version, so the loader didn't coalesce here and the own check proves nothing"
    fi

    if [ "$failures" -eq "$before" ]; then
        echo "    ok   $file versions $v1 and $v2 keep their own in one process; the control mixes them"
    fi
}

check_header router "$REPO_DIR/shared/JLPlayRouterCore.h" kRouterVersion jl_router \
    "$PROJECT_DIR/Tests/SharedVersionsLib.cpp" c++
check_header pasteboard "$REPO_DIR/shared/jl_pasteboard.h" kPasteboardVersion jl_pb \
    "$PROJECT_DIR/Tests/SharedVersionsPasteboardLib.mm" objc++
check_header kinds "$REPO_DIR/shared/jl_playlist_kinds.h" kPlaylistKindsVersion jl_kinds \
    "$PROJECT_DIR/Tests/SharedVersionsKindsLib.cpp" c++

if [ "$failures" -gt 0 ]; then
    echo "==> shared_versions: $failures failed"
    exit 1
fi
echo "==> shared_versions: JLPlayRouterCore.h, jl_pasteboard.h and jl_playlist_kinds.h each keep their own version in one process; the controls mix them"
