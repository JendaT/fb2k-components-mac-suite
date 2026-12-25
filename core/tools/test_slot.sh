#!/bin/bash
#
# test_slot.sh - Run one test program, or ctest with one test at a time, while holding one of the machine's 4 test slots.
#
# Usage: test_slot.sh <command> [arguments...]
#
# For tests outside a build; ctest puts every program of core through it by itself. Builds take build_slot.sh, which describes how a slot works.

export JL_BUILD_SLOTS=4 JL_SLOT_TESTS=1 JL_SLOT_POLL=0.2 JL_BUILD_SLOT_DIR="${JL_TEST_SLOT_DIR:-$HOME/Library/Caches/jl-test-slots}"
exec "$(dirname "$0")/build_slot.sh" "$@"
