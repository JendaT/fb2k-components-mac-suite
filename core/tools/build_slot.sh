#!/bin/bash
#
# build_slot.sh - Run a command while holding one of the machine's 3 build slots.
#
# Usage: build_slot.sh <command> [arguments...]
#
# Waits until a slot is free. Refuses to start the command, with exit status 75, if less than 8 GB of disk is free.
# Otherwise the exit status is the command's. Within a slot, a command that calls build_slot.sh again just runs.
#
# A slot is a lock on an open file (lockf), which the system drops when this process ends, however it ends. Nothing
# has to be cleaned up after a kill. The command doesn't inherit the file: a server it leaves behind holds no slot.
#
# At most 10 tests run at once on the machine: 2 in each of these slots, and 4 more through test_slot.sh.

set -uo pipefail

readonly SLOTS="${JL_BUILD_SLOTS:-3}"
readonly MIN_FREE_GB=8
readonly NOT_STARTED=75
SLOT_DIR="${JL_BUILD_SLOT_DIR:-$HOME/Library/Caches/jl-build-slots}"

if [ $# -eq 0 ]; then
    echo "Usage: build_slot.sh <command> [arguments...]" >&2
    exit 2
fi

check_disk() {
    local free_kb
    free_kb="$(df -k "$PWD" | awk 'NR == 2 { print $4 }')"
    if [ -z "$free_kb" ]; then
        echo "build_slot: can't read the free space of $PWD" >&2
        exit $NOT_STARTED
    fi
    if [ "$free_kb" -lt $((MIN_FREE_GB * 1024 * 1024)) ]; then
        echo "build_slot: not started: $((free_kb / 1024 / 1024)) GB of disk free, $MIN_FREE_GB GB needed. Delete build folders first." >&2
        exit $NOT_STARTED
    fi
}

check_disk
if [ -n "${JL_BUILD_SLOT:-}" ]; then
    exec "$@"
fi

mkdir -p "$SLOT_DIR" || exit $NOT_STARTED
slot=0
waiting=0
# Those who wait longest go first: a ticket is a file named by its time and process.
mkdir -p "$SLOT_DIR/queue" || exit $NOT_STARTED
ticket="$SLOT_DIR/queue/$(perl -MTime::HiRes=time -e 'printf "%.6f", time').$$"
: > "$ticket" || exit $NOT_STARTED
trap 'rm -f "$ticket"' EXIT
trap 'exit 143' TERM HUP INT

my_turn() {
    local other before=0
    for other in "$SLOT_DIR"/queue/*; do
        [ "$other" != "$ticket" ] || break
        if kill -0 "${other##*.}" 2>/dev/null; then before=$((before + 1)); else rm -f "$other"; fi
    done
    [ "$before" -lt "$SLOTS" ]
}

while [ "$slot" = 0 ]; do
    for n in $(seq 1 $SLOTS); do
        my_turn || break
        exec 9>>"$SLOT_DIR/slot$n" || exit $NOT_STARTED
        if lockf -s -t 0 9; then
            slot=$n
            break
        fi
        exec 9>&-
    done
    if [ "$slot" = 0 ]; then
        if [ "$waiting" = 0 ]; then
            echo "build_slot: all $SLOTS slots are taken, waiting" >&2
            waiting=1
        fi
        sleep "${JL_SLOT_POLL:-2}"
    fi
done
rm -f "$ticket"
# The wait may have been long.
check_disk

# Someone works on this machine meanwhile: builds and their tests give way.
renice 10 $$ > /dev/null 2>&1 || true
export JL_BUILD_SLOT=$slot
export CTEST_PARALLEL_LEVEL="${JL_SLOT_TESTS:-2}" SPL_TEST_JOBS="${JL_SLOT_TESTS:-2}" JL_COMPILE_JOBS="${JL_COMPILE_JOBS:-4}"
"$@" 9>&- <&0 &
child=$!
# TERM for an interrupt too: a script's background command ignores INT.
trap 'kill -TERM $child 2>/dev/null' TERM HUP INT
status=0
while :; do
    wait "$child"
    status=$?
    # A signal ends wait early; go on until the command itself has ended.
    kill -0 "$child" 2>/dev/null || break
done
exit $status
