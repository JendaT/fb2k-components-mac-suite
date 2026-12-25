#!/bin/bash
#
# test_slot.sh - Run one test program, or ctest with one test at a time, while holding one of the machine's 4 test slots.
#
# Usage: test_slot.sh <command> [arguments...]
#
# With JL_TEST_LIMIT=<seconds> the command is ended after that time; waiting for the slot does not count.
#
# For tests outside a build; ctest puts every program of core through it by itself. Builds take build_slot.sh, which describes how a slot works.

export JL_BUILD_SLOTS=4 JL_SLOT_TESTS=1 JL_SLOT_POLL=0.2 JL_BUILD_SLOT_DIR="${JL_TEST_SLOT_DIR:-$HOME/Library/Caches/jl-test-slots}"
# No sounds from the tests. Wine's programs are silent by the prefix they run in.
case " $* " in
    "  "|*.exe\ *) ;;
    *) QUIET="$("$(dirname "$0")/quiet.sh")"; [ -z "$QUIET" ] || set -- env DYLD_INSERT_LIBRARIES="$QUIET" "$@" ;;
esac
if [ -z "${JL_TEST_LIMIT:-}" ] || [ $# -eq 0 ]; then
    exec "$(dirname "$0")/build_slot.sh" "$@"
fi
# The limit counts from the program's start, not from the start of the wait. It ends the whole process group.
exec "$(dirname "$0")/build_slot.sh" perl -e '
    my $limit = shift; my $pid = fork; defined $pid or exit 126;
    if (!$pid) { setpgrp; exec @ARGV; exit 127 }
    $SIG{ALRM} = sub { print STDERR "test_slot: ended after $limit s\n"; kill "KILL", -$pid; exit 124 };
    $SIG{TERM} = $SIG{INT} = $SIG{HUP} = sub { kill "KILL", -$pid; exit 143 };
    alarm $limit; waitpid $pid, 0; exit($? & 127 ? 128 + ($? & 127) : $? >> 8)' "$JL_TEST_LIMIT" "$@"
