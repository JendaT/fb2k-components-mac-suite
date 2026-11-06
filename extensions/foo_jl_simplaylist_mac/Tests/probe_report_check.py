#!/usr/bin/env python3
"""Checks Scripts/probe_report.py against the synthetic launches in probe_report_fixtures/.

Run by Scripts/run_tests.sh. Every number in the fixtures is made up, and picked so the results
below can be worked out by hand. expected-report.md is the whole report as it should come out.
"""

import importlib.util
import os
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True  # no __pycache__ in the worktree

HERE = os.path.dirname(os.path.abspath(__file__))
FIXTURES = os.path.join(HERE, "probe_report_fixtures")
SCRIPT = os.path.join(HERE, "..", "Scripts", "probe_report.py")

spec = importlib.util.spec_from_file_location("probe_report", SCRIPT)
report = importlib.util.module_from_spec(spec)
spec.loader.exec_module(report)

failures = []
checks = 0


def check(what, actual, expected):
    global checks
    checks += 1
    if actual != expected:
        failures.append("%s: got %r, wanted %r" % (what, actual, expected))


def check_true(what, condition):
    check(what, bool(condition), True)


launches, left_out = report.load_launches(FIXTURES, "fixture")
for launch in launches:
    report.analyse_launch(launch)
by_name = {launch.name: launch for launch in launches}


def trial(name, index):
    return next(t for t in by_name[name].trials if t.index == index)


# Which launches count.
check("only finished launches of the label, and the latest attempt of each", sorted(by_name), [
    "fixture.10k-deep.r1.app.a1", "fixture.10k-deep.r1.os.a1", "fixture.10k-deep.r2.app.a1",
    "fixture.10k-deep.r2.os.a1", "fixture.10k-mid.r1.app.a1", "fixture.50k-none.r1.app.a2",
    "fixture.cached-saved.r1.app.a1", "fixture.cached-saved.r2.app.a1"])
check("an unfinished attempt and a replaced one are left out", left_out, 2)

# Sync path, cold: loadView at 2000 ms, proc_start at 0.
cold = trial("fixture.10k-deep.r1.app.a1", 0)
check("cold first paint from loadView", cold.metrics["first_paint"], 110.0)
check("positioned waits for the anchor", cold.metrics["positioned_paint"], 160.0)
check("grouped waits for detection to cover the anchor", cold.metrics["grouped_paint"], 490.0)
check("visible art waits for no placeholders", cold.metrics["art_complete"], 700.0)
check("full detection", cold.metrics["detection_complete"], 438.0)
check("first paint from p_starttime", cold.metrics["first_paint_launch"], 2110.0)
check("art from p_starttime", cold.metrics["art_complete_launch"], 2700.0)
check("launch to loadView", cold.metrics["launch_to_load_view"], 2000.0)
check("unaccounted is the gap on main before the draw, nesting counted once", cold.metrics["unaccounted"], 19.0)
check("handle copy", cold.metrics["handle_copy"], 2.0)
check("sync prefix", cold.metrics["sync_build"], 50.0)
check("durations", cold.metrics["durations"], 10.0)
check("cache read", cold.metrics["cache_read"], 1.0)
check("groups from the last draw", cold.metrics["groups"], 1000)
check("cache outcome", cold.cache, "miss")
check("completion path", cold.completion, "sync merge")
check("art requests", cold.metrics["art_requests"], 3)
check("no flags on a clean trial", cold.flags, [])

# Sync path, switch: the same, from switch_req.
first_visit = trial("fixture.10k-deep.r2.app.a1", 1)
check("a first visit counts from switch_req", first_visit.metrics["first_paint"], 260.0)
check("host callbacks", first_visit.metrics["host_switch"], 20.0)
check("host callbacks count as unaccounted", first_visit.metrics["unaccounted"], 30.0)
check("switch has no p_starttime rows", "first_paint_launch" in first_visit.metrics, False)
check("the column of a first visit", report.column_of(by_name["fixture.10k-deep.r2.app.a1"], first_visit), "first visit")
check("the column of a revisit",
      report.column_of(by_name["fixture.10k-deep.r2.app.a1"], trial("fixture.10k-deep.r2.app.a1", 2)), "revisit")
check("the columns of the two cold launches",
      (report.column_of(by_name["fixture.10k-deep.r1.os.a1"], trial("fixture.10k-deep.r1.os.a1", 0)),
       report.column_of(by_name["fixture.10k-deep.r1.app.a1"], cold)), ("cold OS", "cold app"))

# Windows: a switch trial doesn't take the cold trial's spans.
check("a window holds only its own span", first_visit.metrics["out_save"], 4.0)

# Async path: flat first paint with no groups, grouped once detection is done.
flat = trial("fixture.50k-none.r1.app.a2", 0)
check("the later attempt's first paint", flat.metrics["first_paint"], 50.0)
check("no anchor: positioned is the first paint", flat.metrics["positioned_paint"], 50.0)
check("a flat paint isn't grouped", flat.metrics["grouped_paint"], 950.0)
check("a full flat paint isn't visible art", flat.metrics["art_complete"], 1200.0)
check("async completion", flat.completion, "async")

# Cache label against outcome, and a span that returned early.
hit = trial("fixture.cached-saved.r1.app.a1", 0)
check("a hit, as labelled", (hit.cache, hit.flags), ("hit", []))
miss = trial("fixture.cached-saved.r2.app.a1", 0)
check("a miss against a hit label is flagged", miss.flags, ["cache miss, label hit"])
check("sync full completion", miss.completion, "sync full")
events = by_name["fixture.cached-saved.r2.app.a1"].events
check("cache_valid with no end ends at cache_e", report.span_ms(events, "cache_valid"), 6.0)
check("and shows in the split", miss.metrics["cache_valid"], 6.0)
check("a hit's split", (hit.metrics["cache_get"], hit.metrics["cache_parse"], hit.metrics["cache_valid"],
                        hit.metrics["cache_apply"]), (1.0, 1.0, 1.0, 1.0))
check("a span with no end and no cache_e is left out", report.spans_of([report.Event(1, "sync_b", 1, 0, 0, 0)], "sync"), [])
overlapping = [report.Event(0, "art_mgr_b", 7, 0, 0, 0), report.Event(1000000, "art_mgr_b", 8, 0, 0, 0),
               report.Event(5000000, "art_mgr_e", 7, 1, 0, 0), report.Event(9000000, "art_mgr_e", 8, 1, 0, 0)]
check("art loads overlap, and each pairs on its own thread", report.span_ms(overlapping, "art_mgr"), 13.0)
crossing = [report.Event(0, "cont_hop_b", 7, 0, 0, 0), report.Event(2000000, "cont_hop_e", 1, 0, 0, 0)]
check("a hop ends on another thread", report.span_ms(crossing, "cont_hop"), 2.0)

# Perturbed, timed out, ordered front, dropped.
perturbed = trial("fixture.10k-mid.r1.app.a1", 0)
check("perturbed", perturbed.perturbed, True)
check("perturbed says why", perturbed.flags, ["perturbed: h_metadb 1, rebuilds 2"])
timed_out = trial("fixture.10k-mid.r1.app.a1", 1)
check("timed out", timed_out.flags[:2], ["timeout", "the window was ordered front"])
check("no paint is flagged too", "no visible paint" in timed_out.flags, True)
check("dropped events are counted", by_name["fixture.10k-mid.r1.app.a1"].dropped, 5)

# The whole report.
text, count = report.make_report(FIXTURES, "fixture")
check("launch count", count, 8)
with open(os.path.join(FIXTURES, "expected-report.md"), encoding="utf-8") as f:
    expected_text = f.read()
if text != expected_text:
    failures.append("the report differs from expected-report.md")
    with tempfile.NamedTemporaryFile("w", suffix="-report.md", delete=False, encoding="utf-8") as f:
        f.write(text)
    failures.append("what came out: " + f.name)
checks += 1

# Labels and counts only: the fixtures carry these in their plans and headers on purpose.
for marker in ("SENTINEL", "AAAAAAAA-0000", "/Users/", "playlist-", "probe 10k"):
    check_true("the report doesn't hold '%s'" % marker, marker not in text)

# Medians and mins in the table.
check_true("median / min of two samples", "| First paint | 160.0 / 150.0 | 120.0 / 110.0 | - | 250.0 / 240.0 |" in text)
check_true("a mismatch shows in the table", "hit 1, miss 1 (label hit) FLAG" in text)

# The command line.
with tempfile.TemporaryDirectory() as folder:
    target = os.path.join(folder, "out.md")
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, FIXTURES, "--label", "fixture", "--output", target],
                          stdout=subprocess.DEVNULL)
    check("the command exits 0", done.returncode, 0)
    with open(target, encoding="utf-8") as f:
        check("the command writes the same report", f.read(), text)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, FIXTURES, "--label", "nothing", "--output", target],
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    check("no launches for a label is an error", done.returncode, 1)

if failures:
    for failure in failures:
        print("FAIL: " + failure)
    print("probe report: %d checks, %d failed" % (checks, len(failures)))
    sys.exit(1)
print("probe report: %d checks passed" % checks)
