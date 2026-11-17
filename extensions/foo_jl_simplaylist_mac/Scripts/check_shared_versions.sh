#!/bin/bash
#
# check_shared_versions.sh - Two builds of a shared header with different versions, loaded into one process, each keep
# their own (p7-design K16, D218's hygiene at run time).
#
# Every component that adopts the play router compiles its own copy of shared/JLPlayRouterCore.h into its own bundle,
# and two installed components may carry different versions of it. The header's body is in "#pragma GCC visibility
# push(hidden)" so no bundle exports a jl_router symbol: the dynamic loader coalesces exported weak definitions (inline
# functions) across images, which would make one component run the other's router code.
#
# What it does, in build/tests/shared_versions:
#   1. own1 is the header as it is (version V, read from its kRouterVersion line); own2 the same with V+1. Both keep the
#      inline namespace, the worst case: a later version that forgot to bump it, so their symbols have the same names.
#   2. control1 and control2 are own1 and own2 with the two visibility pragmas taken out.
#   3. Tests/SharedVersionsLib.cpp is built against each into its own dylib, at -O0 so jl_router::lockName() stays a
#      call, and Tests/SharedVersionsMain.cpp loads them (RTLD_NOW | RTLD_GLOBAL).
#   4. nm -gU: the own dylibs export no jl_router symbol; the control dylibs do (so the grep can see one).
#   5. own1 and own2 loaded together, in both orders: each reports its own version.
#   6. Control: control1 and control2 loaded together: the second reports the first's version. If it doesn't, the
#      loader didn't coalesce on this system, step 5 proves nothing here, and the check fails so someone looks.
#
# W9 adds shared/jl_pasteboard.h (Objective-C++, Foundation) the same way.
#
# Run by run_tests.sh as the suite shared_versions, so build.sh and build_probe.sh run it on every build.
#
# Usage: check_shared_versions.sh
# Exits non-zero if any step fails.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
REPO_DIR="$(cd "$PROJECT_DIR/../.." && pwd)"
OUT="$PROJECT_DIR/build/tests/shared_versions"
HEADER="$REPO_DIR/shared/JLPlayRouterCore.h"
LIB_SOURCE="$PROJECT_DIR/Tests/SharedVersionsLib.cpp"
MAIN_SOURCE="$PROJECT_DIR/Tests/SharedVersionsMain.cpp"

if [ $# -gt 0 ]; then
    echo "ERROR: check_shared_versions.sh takes no arguments" >&2
    exit 1
fi

failures=0
fail() {
    echo "    FAIL $1"
    failures=$((failures + 1))
}

VERSION_LINE='^inline constexpr int kRouterVersion = [0-9][0-9]*;'
if [ "$(grep -c "$VERSION_LINE" "$HEADER" || true)" != "1" ]; then
    echo "    FAIL $HEADER has no single 'inline constexpr int kRouterVersion = N;' line: update this script"
    echo "==> shared_versions: 1 failed"
    exit 1
fi
V1="$(sed -n 's/^inline constexpr int kRouterVersion = \([0-9][0-9]*\);.*/\1/p' "$HEADER")"
V2=$((V1 + 1))

mkdir -p "$OUT/own1" "$OUT/own2" "$OUT/control1" "$OUT/control2"
cp "$HEADER" "$OUT/own1/JLPlayRouterCore.h"
sed "s/^inline constexpr int kRouterVersion = $V1;/inline constexpr int kRouterVersion = $V2;/" "$HEADER" \
    > "$OUT/own2/JLPlayRouterCore.h"
for side in 1 2; do
    grep -v '^#pragma GCC visibility' "$OUT/own$side/JLPlayRouterCore.h" > "$OUT/control$side/JLPlayRouterCore.h"
done
if ! grep -q "^inline constexpr int kRouterVersion = $V2;" "$OUT/own2/JLPlayRouterCore.h"; then
    fail "own2 didn't get version $V2"
fi
for side in 1 2; do
    removed=$(( $(wc -l < "$OUT/own$side/JLPlayRouterCore.h") - $(wc -l < "$OUT/control$side/JLPlayRouterCore.h") ))
    if [ "$removed" != "2" ]; then
        fail "control$side: expected to take out 2 visibility pragmas (push and pop), took out $removed"
    fi
done

FLAGS=(-std=gnu++20 -mmacosx-version-min=12.0 -O0 -Wall)
for dir in own1 own2 control1 control2; do
    if ! clang++ "${FLAGS[@]}" -dynamiclib -install_name "@rpath/lib_$dir.dylib" -I"$OUT/$dir" "$LIB_SOURCE" \
        -o "$OUT/$dir/lib_$dir.dylib"; then
        fail "building the $dir dylib"
    fi
done
if ! clang++ "${FLAGS[@]}" "$MAIN_SOURCE" -o "$OUT/shared_versions_main"; then
    fail "building the loader"
fi
if [ "$failures" -gt 0 ]; then
    echo "==> shared_versions: $failures failed"
    exit 1
fi

# Mangled names hold the namespace as written ("9jl_router"), so a plain grep finds them.
for dir in own1 own2; do
    exported="$(nm -gU "$OUT/$dir/lib_$dir.dylib" | grep -c jl_router || true)"
    if [ "$exported" = "0" ]; then
        echo "    ok   $dir exports no jl_router symbol"
    else
        fail "$dir exports $exported jl_router symbols"
    fi
done
for dir in control1 control2; do
    exported="$(nm -gU "$OUT/$dir/lib_$dir.dylib" | grep -c jl_router || true)"
    if [ "$exported" = "0" ]; then
        fail "$dir exports no jl_router symbol without the pragmas, so the nm check above can't see one"
    else
        echo "    ok   $dir exports $exported jl_router symbols without the pragmas"
    fi
done

if "$OUT/shared_versions_main" own "$OUT/own1/lib_own1.dylib" "$V1" "$OUT/own2/lib_own2.dylib" "$V2"; then
    echo "    ok   own1 then own2: each its own version"
else
    fail "own1 then own2: a dylib ran the other's router code"
fi
if "$OUT/shared_versions_main" own "$OUT/own2/lib_own2.dylib" "$V2" "$OUT/own1/lib_own1.dylib" "$V1"; then
    echo "    ok   own2 then own1: each its own version"
else
    fail "own2 then own1: a dylib ran the other's router code"
fi
if "$OUT/shared_versions_main" mixed "$OUT/control1/lib_control1.dylib" "$V1" "$OUT/control2/lib_control2.dylib" "$V2"; then
    echo "    ok   control: without the pragmas the loader mixes the versions, so the check above can fail"
else
    fail "control: without the pragmas each kept its own version, so the loader didn't coalesce here and the own check proves nothing"
fi

if [ "$failures" -gt 0 ]; then
    echo "==> shared_versions: $failures failed"
    exit 1
fi
echo "==> shared_versions: JLPlayRouterCore.h versions $V1 and $V2 keep their own in one process; the control mixes them"
