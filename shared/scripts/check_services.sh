#!/bin/bash
#
# check_services.sh - Check a built component: its registered services, and that nothing of the shared core is exported.
#
# A file that only registers an SDK service leaves no unresolved symbol when it's missing from the build, so the
# registered classes in the binary are compared with core/<component>/services.txt. They are found by their factories:
# service_factory_*<Class>::instance_create exists only where a factory object does, while a vtable of the class would
# also be there for one made with service_new. A class registered several times counts once. Namespaces are left out:
# a class may change its own on the way to core. And no jl:: name may be exported: the Mac loader merges weak symbols of
# different bundles, so two components with different versions of core would share functions.
#
# Usage: check_services.sh [--record] <component> [binary]
#   component  as in core/ (vectorscope), or the folder in extensions/
#   --record   write services.txt instead of comparing with it
#   binary     default: the component's build/Release

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RECORD=0
if [ "${1:-}" = "--record" ]; then
    RECORD=1
    shift
fi
if [ $# -lt 1 ] || [ $# -gt 2 ]; then
    echo "Usage: check_services.sh [--record] <component> [binary]" >&2
    exit 2
fi

COMPONENT="${1#foo_jl_}"
COMPONENT="${COMPONENT%_mac}"
COMPONENT="${COMPONENT%_ext}"
LIST="$ROOT/core/$COMPONENT/services.txt"

BINARY="${2:-}"
if [ -z "$BINARY" ]; then
    for candidate in "$ROOT/extensions/foo_jl_$COMPONENT"_*/build/Release/"foo_jl_$COMPONENT.component/Contents/MacOS/foo_jl_$COMPONENT"; do
        BINARY="$candidate"
    done
fi
if [ ! -f "$BINARY" ]; then
    echo "ERROR: no binary at $BINARY: build the component first" >&2
    exit 2
fi

services() {
    nm -U "$BINARY" | c++filt | sed -n 's/^.*service_factory_[a-z0-9_]*<\(.*\)>::instance_create(.*$/\1/p' \
        | sed -E 's/\(anonymous namespace\):://g; s/[A-Za-z_][A-Za-z0-9_]*:://g' | LC_ALL=C sort -u
}

FOUND="$(services)"
if [ -z "$FOUND" ]; then
    echo "ERROR: no service in $BINARY" >&2
    exit 1
fi

# The lines of demangled symbols that name the core. A component's own function may take the core's types: its name is the
# component's, so its parameter list doesn't count. Core types in template arguments do, function types among them: the
# loader would merge such a symbol with another component's. So a "(...)" is left out only outside "<...>", and not after a
# space: there it holds the name of a function that returns a function pointer, "void (*name(int))(char)". A line whose
# brackets don't pair up, as with a comparison in a template argument, counts with all it has.
core_names() {
    awk '
        function is_core(text) { return text ~ /(^|[^A-Za-z0-9_:])jl::/ }
        !is_core($0) { next }
        {
            name = ""; angles = 0; parens = 0; groups = 0; paired = 1
            for (i = 1; i <= length($0); i++) {
                c = substr($0, i, 1)
                if (c == "o" && substr($0, i - 1, 1) !~ /[A-Za-z0-9_]/ &&
                    match(substr($0, i), /^operator(<=>|<<=|>>=|->\*|<<|>>|<=|>=|->|<|>)/)) {
                    if (!parens) name = name "operator"
                    i += RLENGTH - 1
                    continue
                }
                if (!angles && c == "(") {
                    if (!parens && substr($0, i - 1, 1) == " ") groups++
                    else parens++
                } else if (!angles && c == ")") {
                    if (parens) { parens--; continue }
                    if (--groups < 0) { paired = 0; break }
                }
                if (parens) continue
                if (c == "<") angles++
                if (c == ">" && --angles < 0) { paired = 0; break }
                name = name c
            }
            if (!paired || angles || parens || groups || is_core(name)) print
        }'
}

# Controls: the names the check has to tell apart.
REFUSED='T jl::text::lower(char)
T vtable for jl::Lane
T guard variable for jl::router::names()::all
T Callbacks<void (jl::Event const&)>::n() const
T bool operator< <jl::Event>(Box<jl::Event> const&, int)
T Queue<jl::Event>::operator->() const
T std::enable_if<(1) > (0), jl::Event>::type made<int>(int)
T jl::Event made<int>(int)
T void (*jl::handler(int))(char)
T void (*&List<void (*)(jl::Event const&)>::add(int))(char)
T int (Row::*Box<jl::Event>::member(int))(char)'
ALLOWED='T open(jl::Event const&)
T (anonymous namespace)::Panel::open(std::vector<jl::Event> const&, void (*)(jl::Event)) const
T operator<(Row const&, jl::Event const&)
T Row::operator->*(jl::Event const&)
T Box<int>::add(Callbacks<void (jl::Event)> const&)
T open(jl::Event const&)::count
T void (*handler(jl::Event const&))(jl::Event const&)
T my_jl::open(int)
T Panel::jl::open(int)'
if [ "$(echo "$REFUSED" | core_names)" != "$REFUSED" ] || [ -n "$(echo "$ALLOWED" | core_names)" ]; then
    echo "ERROR: check_services.sh doesn't tell the core's names from a component's" >&2
    exit 2
fi

FAILED=0
EXPORTED="$(nm -gU "$BINARY" | c++filt | core_names)"
if [ -n "$EXPORTED" ]; then
    echo "FAIL $COMPONENT exports names of the shared core:"
    echo "$EXPORTED" | head -20
    FAILED=1
fi

if [ "$RECORD" = 1 ]; then
    mkdir -p "$(dirname "$LIST")"
    echo "$FOUND" > "$LIST"
    echo "services: $COMPONENT: $(echo "$FOUND" | wc -l | tr -d ' ') recorded in $LIST"
    exit $FAILED
fi

if [ ! -f "$LIST" ]; then
    echo "ERROR: $LIST is missing: record it from the component as it is before its first step" >&2
    exit 2
fi
if ! DIFFERENCE="$(diff <(echo "$FOUND") "$LIST")"; then
    echo "FAIL $COMPONENT: services differ from $LIST (< in the binary, > in the list):"
    echo "$DIFFERENCE"
    FAILED=1
fi
[ "$FAILED" = 0 ] && echo "services: $COMPONENT: $(echo "$FOUND" | wc -l | tr -d ' ') found, none missing, no jl:: name exported"
exit $FAILED
