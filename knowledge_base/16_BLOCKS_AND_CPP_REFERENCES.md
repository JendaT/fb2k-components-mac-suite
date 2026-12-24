# Blocks and C++ references

**Last Updated:** 2026-12-17 (SimPlaylist 2.1, U2-1's first sandbox run)

## The rule

In Objective-C++, a block that uses a variable of **C++ reference type** captures the reference, not a copy of the object
it refers to. The block holds the address of the caller's object. If the block runs later (`dispatch_async`,
`dispatch_after`, a timer, a completion handler) and the caller's object is gone by then, the block reads freed memory.

Values and smart pointers held in **non-reference** locals or parameters are copied into the block (the copy constructor
runs, so a `std::shared_ptr` keeps its object alive). C++ lambdas don't have the problem: `[=]` copies the referred-to
object.

Verified with Apple clang (Xcode 26, `-fblocks -fobjc-arc`): a block made in `void keep(const std::shared_ptr<int> &p)`
sees `&p` at the caller's local's address, and the `shared_ptr`'s use count stays 1.

## What it looked like

SimPlaylist's Local search source (`LocalSourceProvider.mm`) completed a job one hop later:

```objc
void deliver(const JobPtr &job) {
    dispatch_async(dispatch_get_main_queue(), ^{
        deliverNow(job);   // job: the caller's JobPtr, by address
    });
}
```

`flushPending` called it with `pending.job` from a local vector that was destroyed before the hop ran. The first
keystrokes' tasks are cancelled while the first snapshot is taken, so the app crashed at its first search: `EXC_BAD_ACCESS`
in `deliverNow`'s erase from the live-task list, at an address like `0x110afad371feaf2a` (an obfuscated malloc free-list
pointer, so the `Job` had been freed). No unit test reached it: it needs the main queue hop with the caller gone.

## The fix

Copy before the block, or take the parameter by value:

```objc
void deliver(const JobPtr &job) {
    JobPtr held = job;
    dispatch_async(dispatch_get_main_queue(), ^{
        deliverNow(held);
    });
}

void flowAfter(FlowRunPtr run, int64_t ms, void (^body)(void)) {   // by value: the block copies it
    afterMs(ms, ^{ flowGuard(run, body); });
}
```

A block that the callee runs before it returns (a `runGuarded` body, `enumerateIndexesUsingBlock:`) can use a reference
safely.

## The check

SimPlaylist's `Scripts/check_block_captures.py` (the `block_captures` suite of `run_tests.sh`, so every `build.sh`) reads
the C functions and Objective-C methods under `src/` and fails on a block literal that uses a reference parameter of the
function around it, unless the block goes to a callee in its `SYNC_CALLEES` list. A negative control runs first. It
doesn't follow references held in locals (`const auto &x = ...;` then a block using `x`); keep those out of deferred
blocks too.
