#!/usr/bin/env python3
"""Checks Scripts/probe_report.py against the synthetic launches in probe_report_fixtures/.

Run by Scripts/run_tests.sh. Every number in the fixtures is made up, and picked so the results
below can be worked out by hand. expected-report.md is the whole report as it should come out.
"""

import hashlib
import importlib.util
import json
import os
import re
import shutil
import struct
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
    "fixture.10k-deep.r2.os.a1", "fixture.10k-mid.r1.app.a1", "fixture.50k-mid.r1.os.a1",
    "fixture.50k-none.r1.app.a2", "fixture.cached-saved.r1.app.a1", "fixture.cached-saved.r2.app.a1",
    "fixture.p2-saved.r1.app.a1", "fixture.p2-saved.r1.os.a1", "fixture.p4-saved.r1.os.a1",
    "fixture.p4-saved.r2.os.a1"])
check("an unfinished attempt and a replaced one are left out", left_out, 2)

# A label of "any" is neither hit nor miss, so nothing to flag.
check("the any label flags nothing", [f for f in trial("fixture.p4-saved.r2.os.a1", 0).flags if "label" in f], [])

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
check("a clean trial's one flag is what a prefix did: its first draw at the top, and then the anchor",
      cold.flags, ["the view moved after its first draw, on a list with an anchor: 8000 rows, 0.00 px"])
check("how far, in rows", cold.metrics["moved_rows"], 8000)
check("and no px, as the top isn't the same", cold.metrics["moved_px"], 0.0)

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
check("the restore before its first draw", hit.metrics["open_restore"], 1.0)

# Whether the first paint is the positioned one, trial by trial, as a median can hide one that isn't.
check("a first paint at the anchor", hit.first_at_anchor, True)
check("one at the wrong rows", cold.first_at_anchor, False)
check("no anchor, nothing to be at", flat.first_at_anchor, None)
check("a span with no end and no cache_e is left out", report.spans_of([report.Event(1, "sync_b", 1, 0, 0, 0)], "sync"), [])
overlapping = [report.Event(0, "art_mgr_b", 7, 0, 0, 0), report.Event(1000000, "art_mgr_b", 8, 0, 0, 0),
               report.Event(5000000, "art_mgr_e", 7, 1, 0, 0), report.Event(9000000, "art_mgr_e", 8, 1, 0, 0)]
check("art loads overlap, and each pairs on its own thread", report.span_ms(overlapping, "art_mgr"), 13.0)
crossing = [report.Event(0, "cont_hop_b", 7, 0, 0, 0), report.Event(2000000, "cont_hop_e", 1, 0, 0, 0)]
check("a hop ends on another thread", report.span_ms(crossing, "cont_hop"), 2.0)

# Perturbed, timed out, ordered front, dropped.
perturbed = trial("fixture.10k-mid.r1.app.a1", 0)
check("perturbed", perturbed.perturbed, True)
check("perturbed says why", perturbed.flags, ["perturbed: h_metadb 1, orphan_sweep 1, rebuilds 2"])
timed_out = trial("fixture.10k-mid.r1.app.a1", 1)
check("timed out", timed_out.flags[:2], ["timeout", "the window was ordered front"])
check("no paint is flagged too", "no visible paint" in timed_out.flags, True)
check("and has nothing to say about the anchor", timed_out.first_at_anchor, None)
check("dropped events are counted", by_name["fixture.10k-mid.r1.app.a1"].dropped, 5)
check("a ring that wrapped is noted", by_name["fixture.10k-mid.r1.app.a1"].ring_wrapped, True)
check("art loads out at the plan's end after 60 s are an error, and so is a recheck after 3 s", by_name["fixture.10k-mid.r1.app.a1"].errors,
      ["art loads were still out 60 s after the plan's end, so it quit with them running",
       "a recheck was still out 3 s after its abort at the plan's end, so it quit with one in the host"])
check("those that came back aren't", by_name["fixture.cached-saved.r1.app.a1"].errors, [])
check("and one that didn't isn't", by_name["fixture.cached-saved.r1.app.a1"].ring_wrapped, False)

# The host's switch away, 430 ms after loadView, after a grouped paint at 410. Then, all of which
# must not count: the target's merge and groups_complete, the panel's rebuild on the host's
# playlist, the host's add, and a full draw with all its art.
switched = trial("fixture.50k-mid.r1.os.a1", 0)
check("a host's switch is no flag, and active_ok=0 is normal for it", switched.flags, [])
check("the host switched", switched.host_cut, True)
check("when", switched.metrics["host_switch_at"], 430.0)
check("first paint before it", switched.metrics["first_paint"], 410.0)
check("grouped paint before it", switched.metrics["grouped_paint"], 410.0)
check("first paint from p_starttime", switched.metrics["first_paint_launch"], 2410.0)
check("handle copy: the first rebuild's, not the second's", switched.metrics["handle_copy"], 2.0)
check("cache read: the first rebuild's", switched.metrics["cache_read"], 1.0)
check("sync detection: the first rebuild's", switched.metrics["sync_build"], 200.0)
check("durations: the first rebuild's", switched.metrics["durations"], 100.0)
check("rebuild: the first one", switched.metrics["rebuild"], 319.0)
check("unaccounted: loadView's end to the draw, whatever came after", switched.metrics["unaccounted"], 79.0)
check("the rebuilds and the add after the switch aren't a perturbation", switched.perturbed, False)
check("cache outcome: the first rebuild's", switched.cache, "miss")
for metric in ("art_complete", "detection_complete", "art_complete_launch", "detection_complete_launch", "out_save",
               "groups", "anchor_shift_rows", "anchor_shift_px", "art_requests", "merge", "hop_back", "art_manager"):
    check_true("no %s from a sample the switch cut off" % metric, metric not in switched.metrics)
check("no completion from one either, though its signal came", switched.completion, None)

# At a deep anchor: a first paint, but the prefix doesn't cover it before the switch.
deep_cut = trial("fixture.p4-saved.r1.os.a1", 0)
check("first paint, deep", deep_cut.metrics["first_paint"], 380.0)
check("positioned, deep", deep_cut.metrics["positioned_paint"], 380.0)
check_true("no grouped paint before the switch", "grouped_paint" not in deep_cut.metrics)
check("which isn't a flag either", deep_cut.flags, [])

# The switch before any paint: the only draw is of the host's playlist.
unpainted = trial("fixture.p4-saved.r2.os.a1", 0)
check("no paint on the target is a flag", unpainted.flags, ["no paint on the target before the host's switch"])
check_true("no first paint", "first_paint" not in unpainted.metrics)
check_true("no unaccounted without a first paint", "unaccounted" not in unpainted.metrics)
check("what came before it still counts", unpainted.metrics["sync_build"], 200.0)

# The first rebuild elsewhere: nothing here says anything about the target.
elsewhere = trial("fixture.p2-saved.r1.os.a1", 0)
check("the config edit not working", elsewhere.flags, ["the first rebuild wasn't on the target, with no switch from the host before it"])
check("it counts in no number", elsewhere.metrics, {})
check("off the target", (elsewhere.off_target, elsewhere.host_cut), (True, False))
host_first = trial("fixture.p2-saved.r1.app.a1", 0)
check("the host's switch first", host_first.flags, ["the first rebuild wasn't on the target, the host's switch came first"])
check("it counts in no number either", host_first.metrics, {})

# The whole report.
text, count = report.make_report(FIXTURES, "fixture")
check("launch count", count, 13)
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
check_true("a first paint off the anchor flags its cell",
           "| First paint at the anchor | 0 of 2 FLAG | 0 of 2 FLAG | - | 2 of 2 |" in text)

# Cold rows and the host's switch, in the table.
def section_of(report_text, title):
    start = report_text.index(title)
    ends = [i for i in (report_text.find("\n## ", start + 1), report_text.find("\n### ", start + 1)) if i >= 0]
    return report_text[start:min(ends)] if ends else report_text[start:]

def section(title):
    return section_of(text, "## " + title)

with_first_visit = section("50k, anchor mid")
check_true("it says how many switched", "| Host switched away | 1 of 1 | - | - | - |" in with_first_visit)
check_true("full detection is n/a", "| Full detection | n/a | - | - | - |" in with_first_visit)
check_true("visible art is n/a", "| Visible art (target under 300) | n/a | - | - | - |" in with_first_visit)
check_true("grouped paint before the switch is a number", "| Grouped paint (target under 100) | 410.0 / 410.0 | - | - | - |" in with_first_visit)
check_true("when it switched", "| Host's switch away, from loadView | 430.0 / 430.0 | - | - | - |" in with_first_visit)
check_true("the note points at the first visit column", "are in the first visit column." in with_first_visit)
no_first_visit = section("p4, anchor saved")
check_true("a number from part of a cell says so", "| First paint | 380.0 / 380.0 (1 of 2) | - | - | - |" in no_first_visit)
check_true("grouped paint is n/a if none came before the switch", "| Grouped paint (target under 100) | n/a | - | - | - |" in no_first_visit)
check_true("the note says there's no first visit to go to", "this table has no first visit samples" in no_first_visit)
off_target = section("p2, anchor saved")
check_true("it says the first rebuild was elsewhere", "| First rebuild elsewhere | 1 of 1 | 1 of 1 | - | - |" in off_target)
check_true("first paint is n/a", "| First paint | n/a | n/a | - | - |" in off_target)
check_true("no note where nobody switched", "n/a in a cold column" not in section("10k, anchor deep"))
check_true("no row for it with no cold samples", "Host switched away" not in section("50k, anchor deep"))
check_true("no first-paint row where no sample had an anchor", "First paint at the anchor" not in section("50k, anchor none"))

# A volume cut goes by what each launch's run copy had.
cut_text, cut_count = report.make_report(FIXTURES, "cut")
check("the launches of a cut label", cut_count, 2)
cut_lines = cut_text.split("\n")
check("a cut label says so in the title", cut_lines[0], "# Open-path timings: cut, volume cut")
check_true("and what it means", any(l.startswith("Volume cut: the run copy had no volume bookmarks in 2 of 2 launches")
                                    for l in cut_lines))
check_true("with what art cost", "Art fetched in those launches: 6.0 ms over 6 requests, 1.00 ms each." in cut_text)
check_true("and what that holds", "Art fetched is all of a load on its worker: the cover file beside the track, the host's manager, the encode "
           "for the store, the decode and, after a not-found, the check that the track is there." in cut_text)
check_true("a cut label alone isn't mixed", "mixes" not in cut_text)

# Art in a cut label: every load comes back empty. The redraw that asks for shows no art, so the draw
# says nothing, with it or without.
cut_launches = {launch.phase: launch for launch in report.load_launches(FIXTURES, "cut")[0]}
for launch in cut_launches.values():
    report.analyse_launch(launch)
no_draw_after = cut_launches["app"].trials[0]
other_draw_after = cut_launches["os"].trials[0]
check("a trial may end before the redraw",
      report.draw_records(cut_launches["app"].events, cut_launches["app"].main_thread)[-1]["placeholders"], 3)
check_true("no visible art with no draw after the empty loads", "art_complete" not in no_draw_after.metrics)
check_true("none from the draw after them", "art_complete" not in other_draw_after.metrics)
check_true("nor from p_starttime", "art_complete_launch" not in other_draw_after.metrics)
check("the last answer needs no draw", no_draw_after.metrics["art_answered"], 9505.5)
check("and a later draw doesn't move it", other_draw_after.metrics["art_answered"], 9505.5)
check("no art flag for what a cut always does", [f for f in no_draw_after.flags if "art" in f], [])
check_true("no Visible art row", "| Visible art" not in cut_text)
check_true("a Last art answer row", "| Last art answer | 9505.5 / 9505.5 | 9505.5 / 9505.5 | - | - |" in cut_text)
check_true("the report says which one compares", "Visible art has no number. Last art answer is what compares" in cut_text)
check_true("and no longer says an empty load asks for no redraw", "no redraw" not in cut_text)
check_true("and doesn't call it the cost of finding no art", "finding no art" not in cut_text)
answered, unasked = report.Trial(0), report.Trial(1)
answered.metrics["art_answered"] = 400.0
check_true("a sample that asked for no art isn't in the number, and the cell says so",
           "| Last art answer | - | - | - | 400.0 / 400.0 (1 of 2) |" in report.table_rows({"revisit": [answered, unasked]}))
check_true("no row with no answers at all",
           not any(l.startswith("| Last art answer") for l in report.table_rows({"revisit": [unasked]})))
cold_cut = report.Trial(0)
cold_cut.fields["kind"] = "cold"
cold_cut.host_cut = True
check_true("the note under a cut table doesn't point at visible art",
           "Full detection and the last art answer for this target and anchor are in the first visit column." in
           report.cut_note({"cold app": [cold_cut], "first visit": [report.Trial(1)]}, True))
check_true("with no first visit either",
           "Full detection and the last art answer come from a first visit" in
           report.cut_note({"cold app": [cold_cut]}, True))

mixed_text, mixed_count = report.make_report(FIXTURES, "mixed")
check("the launches of a mixed label", mixed_count, 2)
check("a mixed label's title doesn't say cut", mixed_text.split("\n")[0], "# Open-path timings: mixed")
check_true("it counts the cut ones", "in 1 of 2 launches" in mixed_text)
check_true("and flags the mix", "- this label mixes 1 launches with the volume cut and 1 without" in mixed_text)
mixed_launches = {launch.phase: launch for launch in report.load_launches(FIXTURES, "mixed")[0]}
for launch in mixed_launches.values():
    report.analyse_launch(launch)
check("a normal launch keeps its visible art", mixed_launches["os"].trials[0].metrics["art_complete"], 9700.0)
check("and has the last answer too, before the redraw", mixed_launches["os"].trials[0].metrics["art_answered"], 9505.5)
check_true("the rule goes launch by launch", "art_complete" not in mixed_launches["app"].trials[0].metrics)
check_true("a normal label doesn't mention it", "olume cut" not in text)

# The art store: what each key in view came to, against the label.
store_text, store_count = report.make_report(FIXTURES, "store")
check("the launches of a store label", store_count, 1)
check_true("what came from where, with overscan left out",
           "| Art store, in view | - | image 2, no art 1, miss 1, corrupt 1 (label hit) FLAG | - | - |" in store_text)
check_true("flags a miss in view against a hit label", "art store: 1 misses in view, label hit" in store_text)
check_true("and a corrupt file, whatever the label", "art store: 1 corrupt files in view" in store_text)
check_true("the time on the lane", "| Art store, read and decode, summed | - | 9.0 / 9.0 | - | - |" in store_text)
check_true("what rechecks found",
           "Rechecks in these launches: 5, 14.0 ms each. An image with the bytes stored 1, with other bytes 1, "
           "not found 1, failed 1, aborted 1." in store_text)
check_true("a store label isn't a cut", "olume cut" not in store_text)
check_true("the sweep, where a launch lasted", "Art store sweep, on its lane: 1 launches, 2.0 ms median, 2.0 ms longest." in store_text)
check_true("and no line where none did", "Art store sweep" not in report.make_report(FIXTURES, "storecut")[0])
check_true("no fetch, so no art fetched", "| Art fetched" not in store_text)
check_true("and no word on what that holds", "Art fetched is all of a load" not in store_text)
check_true("the wait at quit", "The wait at quit: 1 launches, 3.0 ms median, 3.0 ms longest." in store_text)
check_true("and who it left", "2 tasks were still in the host when the wait at quit ended" in store_text)
check_true("no such line from a build before it", "wait at quit" not in report.make_report(FIXTURES, "storecut")[0])

cut_store_text, _ = report.make_report(FIXTURES, "storecut")
check_true("a cut label with art from the store says so", ", volume cut" in cut_store_text.split("\n")[0])
check_true("and has its Visible art", "| Visible art (target under 300) | - | 9509.0 / 9509.0 | - | - |" in cut_store_text)
check_true("with nothing to flag", "art store:" not in cut_store_text)
check_true("no rechecks, no line", "Rechecks" not in cut_store_text)
check_true("and the report says why", "A trial that draws covers has its Visible art as usual" in cut_store_text)

empty_store_text, _ = report.make_report(FIXTURES, "storeempty")
check_true("a hit against a miss label flags", "art store: 1 hits in view, label miss" in empty_store_text)
check_true("as the cell does", "image 1, miss 1 (label miss) FLAG" in empty_store_text)
check_true("a label from before the store has no such row", "Art store" not in text)
for marker in ("SENTINEL", "AAAAAAAA-0000", "/Users/", "playlist-", "probe 10k"):
    check_true("the cut report doesn't hold '%s'" % marker, marker not in cut_text)

# Visible art from what the draws put on screen (draw_r4), whatever the source and whatever the rect.
drawn_launches = report.load_launches(FIXTURES, "drawn")[0]
for launch in drawn_launches:
    report.analyse_launch(launch)
drawn = drawn_launches[0].trials
check("a redraw of the art column is the draw that finishes", drawn[0].metrics["art_complete"], 40.0)
check("no flag for it being no full draw", drawn[0].flags, [])
check("all in memory, with nothing read: the first draw", drawn[1].metrics["art_complete"], 10.0)
check("and that revisit asked for nothing", "art_answered" in drawn[1].metrics, False)
check("a strip with no placeholder, and a rect outside it with one: the later draw", drawn[2].metrics["art_complete"], 40.0)
check("a placeholder for a group whose art isn't in view doesn't hold it back", drawn[3].metrics["art_complete"], 10.0)
check("the settle boundary: the draw after the trial's end counts", drawn[4].metrics["art_complete"], 530.0)
check("and comes after the last answer", drawn[4].metrics["art_answered"], 500.0)
check("with no flag", drawn[4].flags, [])
check_true("none that never gets there", "art_complete" not in drawn[5].metrics)
check("and that one says so", drawn[5].flags, ["timeout", report.NEVER_ALL_ART])
drawn_text = report.make_report(FIXTURES, "drawn")[0]
check_true("a row of them", "| Visible art (target under 300) | - | - | 40.0 / 10.0 | 10.0 / 10.0 |" in drawn_text)
check_true("a label with draw_r4 isn't a cut", "olume cut" not in drawn_text)

drawncut_launches = report.load_launches(FIXTURES, "drawncut")[0]
for launch in drawncut_launches:
    report.analyse_launch(launch)
overscan_hit, memory_cut = drawncut_launches[0].trials
check_true("a cut label's hit near the view only isn't art in view", "art_complete" not in overscan_hit.metrics)
check("and isn't a flag", overscan_hit.flags, [])
check("a cut label's covers from memory are", memory_cut.metrics["art_complete"], 10.0)
check("with none from the store", sum(1 for e in drawncut_launches[0].events
                                      if e.name == "art_store_e" and e.t >= memory_cut.begin_t), 0)
check_true("in the table, one sample in its own column",
           "| Visible art (target under 300) | - | - | - | 10.0 / 10.0 |" in report.make_report(FIXTURES, "drawncut")[0])

# The same questions of a draw with no draw_r4, as in every label from before it.
def switch_launch(events, end_fields=None, cut=False, after_end=None):
    launch = report.Launch("old.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
    launch.main_thread = 259
    launch.done = {"volume_bookmarks": "0" if cut else "1"}
    start = [(0, "switch_req", 259, 0, 0, 0), (1000000, "rebuild_b", 259, 0, 0, 0), (2000000, "groups_complete", 259, 3, 0, 0)]
    launch.events = [report.Event(*e) for e in start + events + (after_end or [])]
    launch.events.sort(key=lambda e: e.t)
    trial = report.Trial(0)
    trial.fields = {"kind": "switch", "label": "10k", "anchor": "none", "visit": "first"}
    trial.begin_t, trial.end_t = 0, 5000000000
    trial.end_fields = dict({"status": "settled", "active_ok": "1", "anchor_index": "-1"}, **(end_fields or {}))
    launch.trials = [trial]
    report.analyse_launch(launch)
    return trial

def old_draw(t, placeholders, flags=3):
    return [(t - 1000000, "draw_b", 259, 0, 0, 0), (t, "draw_e", 259, 0, 0, 0), (t, "draw_r1", 259, 0, 30, 100),
            (t, "draw_r2", 259, 10, 0, 100), (t, "draw_r3", 259, placeholders, flags, 8192)]

# A window's paint isn't a grouped one while any group in view is estimated, and a label from before
# the flag never has it, so it reads as it did.
ESTIMATED = report.DRAW_ESTIMATED_IN_VIEW | 3
estimated_window = switch_launch(old_draw(100000000, 0, flags=ESTIMATED) + old_draw(200000000, 0))
check("an estimated group in view waits for the draw without one", estimated_window.metrics["grouped_paint"], 200.0)
check("that draw is still a first paint", estimated_window.metrics["first_paint"], 100.0)
check_true("all estimated to the end is never a grouped paint",
           "never a grouped paint" in switch_launch(old_draw(100000000, 0, flags=ESTIMATED)).flags)
check("no flag: the first draw", switch_launch(old_draw(100000000, 0)).metrics["grouped_paint"], 100.0)

check("no draw_r4: a full draw with no placeholder", switch_launch(old_draw(100000000, 2) + old_draw(200000000, 0)).metrics["art_complete"], 200.0)
check_true("and a part of the view doesn't count", "art_complete" not in switch_launch(old_draw(100000000, 2) + old_draw(200000000, 0, flags=2)).metrics)
overscan_read = [(150000000, "art_store_e", 400, 1, 1, 0)]
in_view_read = [(150000000, "art_store_e", 400, 1, 0, 0)]
old_overscan = switch_launch(old_draw(100000000, 2) + overscan_read + old_draw(200000000, 0), cut=True)
check_true("no draw_r4, on a cut: a store hit near the view only is no art in view", "art_complete" not in old_overscan.metrics)
check("and isn't a flag", old_overscan.flags, [])
check("one in view is", switch_launch(old_draw(100000000, 2) + in_view_read + old_draw(200000000, 0), cut=True).metrics["art_complete"], 200.0)
check_true("covers from memory, on a cut, can't be told apart there", "art_complete" not in switch_launch(old_draw(100000000, 0), cut=True).metrics)

# t1-normal's trial, as it ran: the last answer, trial_end 3 ms later, and the redraw's draw.
settle_after = [(5014000000, "art_redraw", 259, 0, 0, 0)] + old_draw(5027000000, 0)
settle_events = old_draw(100000000, 1) + [(4997000000, "art_done", 259, 1, 0, 0)]
settle = switch_launch(settle_events, after_end=settle_after)
check("no draw_r4: the draw after trial_end", settle.metrics["art_complete"], 5027.0)
check("no flag", settle.flags, [])
check("only the first one after it", report.NEVER_ALL_ART in
      switch_launch(settle_events, after_end=old_draw(5010000000, 1) + old_draw(5027000000, 0)).flags, True)
check("and nothing after a rebuild, which isn't this trial's", report.NEVER_ALL_ART in
      switch_launch(settle_events, after_end=[(5010000000, "rebuild_b", 259, 0, 0, 0)] + old_draw(5027000000, 0)).flags, True)

# A return. Red: the list comes back and nothing draws, so three covers that landed while it was away and two
# that were withdrawn are left on the placeholder, with the sixth exempt as it has no art.
def return_trial(label):
    launches = report.load_launches(FIXTURES, label)[0]
    for launch in launches:
        report.analyse_launch(launch)
    return launches[0], next(t for t in launches[0].trials if t.fields.get("kind") == "return")

red_launch, red = return_trial("retred")
check("red: no draw after the return", red.metrics["return_draws"], 0)
check("red: none of the view either", red.metrics["return_full_draws"], 0)
check("red: the art rects at R", red.metrics["return_rects_at_r"], 6)
check("red: all new when it left", red.metrics["return_held_at_r"], 0)
check("red: landed while away", red.metrics["return_landed"], 3)
check("red: withdrawn", red.metrics["return_no_answer"], 2)
check("red: none last painted with a cover", red.metrics["return_covers"], 0)
check("red: never shows all its art", "return_art" in red.metrics, False)
check("red: the plans at R and S aren't after the return", red.metrics["return_plans"], 0)
check("red: so nothing asked again", "return_asked_view" in red.metrics, False)
check("red: its flags say which", red.flags, ["3 art rects left on a placeholder with a cover in memory",
                                              "2 art rects left on a placeholder that nothing has asked a cover for",
                                              "no plan after the return, so nothing withdrawn was asked for again"])
red_text = report.make_report(FIXTURES, "retred")[0]
check_true("red: the table", "## Art after a return" in red_text)
check_true("red: its row", "| 10k | 1 | 0 | 0 | 6 | 0 | 1 | 3 | 2 | 3 | 2 | - | - | - | - | FLAG, 1 of 1 |" in red_text)
check_true("red: in the flags too", "10k-deep r1 app, trial 5 (return 10k): 3 art rects left on a placeholder" in red_text)
check_true("how far AppKit had painted past the view",
           "AppKit's prepared content at the first scroll: 100.0 pt above the view and 200.0 pt below it" in red_text)

# Green: the return draws the column, which makes the plan, and what was withdrawn comes.
green_launch, green = return_trial("retgreen")
check("green: draws after the return", green.metrics["return_draws"], 2)
check("green: none of them the whole view", green.metrics["return_full_draws"], 0)
check("green: last painted with covers", green.metrics["return_covers"], 5)
check("green: the one with no art is exempt", green.metrics["return_no_art"], 1)
check("green: asked for what was withdrawn", green.metrics["art_requests"], 2)
check("green: one plan after the return", green.metrics["return_plans"], 1)
check("green: in view, what was withdrawn", green.metrics["return_asked_view"], green.metrics["return_no_answer"])
check("green: and R's overscan", green.metrics["return_asked_over"], 8)
check("green: from the return to all art", green.metrics["return_art"], 1020.0)
check("green: no flags", green.flags, [])
green_text = report.make_report(FIXTURES, "retgreen")[0]
check_true("green: its row", "| 10k | 1 | 2 | 0 | 6 | 5 | 1 | 0 | 0 | 3 | 2 | 2 | 8 | 1020.0 / 1020.0 | 1.0 / 1.0 | all shown |" in green_text)
check_true("green: nothing to flag", "## Flags\n\nNone." in green_text)
check_true("green: its covers in view were withdrawn, so no line on that", "no cover in view was withdrawn" not in green_text)

# What makes a return's reading worthless, or not one at all.
def return_fields(**changes):
    fields = dict(red.end_fields)
    fields.update(changes)
    return fields

def edited_return(events=None, **changes):
    launch = report.Launch("retedit.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
    launch.main_thread = 259
    launch.events = list(red_launch.events if events is None else events)
    edited = report.Trial(5)
    edited.fields = dict(red.fields)
    edited.begin_t, edited.end_t = red.begin_t, red.end_t
    edited.end_fields = return_fields(**changes)
    launch.trials = [edited]
    report.analyse_launch(launch)
    return launch, edited

_, not_new = edited_return(held_at_r="2")
check_true("R wasn't new: in memory", "2 of R's covers were in memory when it left, so R wasn't new" in not_new.flags)
_, away_timeout = edited_return(away_status="timeout")
check_true("what was out never came back", "the loads out while it was away never came back, so it returned with them out" in away_timeout.flags)
_, off_r = edited_return(back_ok="0")
check_true("it didn't land on R", "it didn't land back on R exactly" in off_r.flags)
_, no_rects = edited_return(rects_at_r="0")
check_true("nothing in view at R", "no art rect in view at R, so this says nothing" in no_rects.flags)
store_hit = sorted(red_launch.events + [report.Event(red_launch.events[0].t + 1, "art_store_e", 259, 1, 0, 0)], key=lambda e: e.t)
_, from_store = edited_return(store_hit)
check_true("R wasn't new: in the store", any("came from the store" in f for f in from_store.flags))
rebuilt = sorted(red_launch.events + [report.Event(next(e for e in red_launch.events if e.name == "ret_back").t + 1, "rebuild_b", 259, 0, 0, 0)], key=lambda e: e.t)
_, rebuilt_trial = edited_return(rebuilt)
check_true("a rebuild passes for a return's draw, so it's flagged", rebuilt_trial.perturbed)
back_t = next(e for e in red_launch.events if e.name == "ret_back").t
changed = sorted(red_launch.events + [report.Event(back_t + 1, "h_modified", 259, 0, 0, 0)], key=lambda e: e.t)
_, changed_trial = edited_return(changed)
check_true("so does a change", changed_trial.perturbed)
swept = sorted(red_launch.events + [report.Event(back_t + 1, "orphan_sweep", 259, 29, 0, 1)], key=lambda e: e.t)
_, swept_trial = edited_return(swept)
check("the orphan sweep draws nothing, so it can't", swept_trial.perturbed, False)
check("and leaves the flags as they were", swept_trial.flags, red.flags)
v1_swept_return = sorted(red_launch.events + [report.Event(back_t + 1, "orphan_sweep", 259, 29, 0, 1),
                                              report.Event(back_t + 2, "v1_cache_sweep", 259, 4, 4, 1500)], key=lambda e: e.t)
_, v1_swept_trial = edited_return(v1_swept_return)
check("nor the 1.6.x cache sweep after it (Z8)", v1_swept_trial.perturbed, False)
check("and the flags stay as they were with it", v1_swept_trial.flags, red.flags)
_, cut_short = edited_return([e for e in red_launch.events if e.name != "ret_back"])
check_true("no ret_back", "no ret_b, ret_left or ret_back" in cut_short.flags)
# A return can draw and show every cover, and still not ask for what was withdrawn.
green_back_t = next(e for e in green_launch.events if e.name == "ret_back").t
def is_green_return_plan(e):
    return e.name == "art_plan_e" and e.t >= green_back_t
_, no_plan = edited_return([e for e in green_launch.events if not is_green_return_plan(e)], **green.end_fields)
check_true("a draw with no plan: flagged", "no plan after the return, so nothing withdrawn was asked for again" in no_plan.flags)
check_true("and not all shown in the table", report.return_flagged(no_plan))
_, empty_plan = edited_return([report.Event(e.t, e.name, e.thread, 0, 0, 0) if is_green_return_plan(e) else e for e in green_launch.events],
                              **green.end_fields)
check_true("a plan with nothing to ask for says nothing", any("had nothing to ask for" in f for f in empty_plan.flags))
check_true("which isn't a covers problem", not report.return_flagged(empty_plan))
# Where all R's covers in view got a slot, overscan is all that shows the asking, and the table says so.
all_started_launch, all_started = edited_return(green_launch.events, **dict(green.end_fields, no_answer="0"))
check_true("all started: asked again, so it's fine", not report.return_flagged(all_started))
check_true("all started: and the table says what that leaves",
           "In 1 of 1 samples no cover in view was withdrawn, as each got a load slot. There only overscan shows what a return asks for again."
           in report.return_lines([all_started_launch]))
check("no return trials, no table", report.return_lines([]), [])
check("no note, no line", report.prepared_lines([]), [])

# A flick trial and overscan. Made here, as no fixture launch has them and the golden report shouldn't.
def flick_launch(events, end_fields, after_end=None, cut=False):
    launch = report.Launch("flick.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
    launch.main_thread = 259
    if cut:
        launch.done = {"volume_bookmarks": "0"}
    launch.events = [report.Event(*e) for e in events + (after_end or [])]
    trial = report.Trial(5)
    trial.fields = {"kind": "flick", "label": "10k", "anchor": "deep"}
    trial.begin_t, trial.end_t = 0, 90000000000
    trial.end_fields = end_fields
    launch.trials = [trial]
    report.analyse_launch(launch)
    return launch, trial

def draw_at(t, placeholders, flags=3):
    return [(t - 1000000, "draw_b", 259, 0, 0, 0), (t, "draw_e", 259, 0, 0, 0), (t, "draw_r1", 259, 0, 30, 100),
            (t, "draw_r2", 259, 10, 0, 100), (t, "draw_r3", 259, placeholders, flags, 8192)]

flick_events = [(1000000000, "flick_b", 259, 40, 16, 400)]
flick_events += draw_at(1100000000, 5)
flick_events += [(1200000000, "art_req", 259, 0, 0, 0), (1200000001, "art_req_over", 259, 0, 0, 0),
                 (1300000000, "art_abort", 259, 0, 0, 0), (1400000000, "art_mark_b", 259, 0, 0, 0),
                 (1400004000, "art_mark_e", 259, 2, 0, 0), (1500000000, "art_mark_b", 259, 0, 0, 0),
                 (1500012000, "art_mark_e", 259, 2, 0, 0), (1700000000, "flick_e", 259, 0, 0, 0)]
flick_events += draw_at(1800000000, 2)
flick_events += draw_at(1900000000, 0, flags=2)  # not the whole view, so it doesn't count
flick_events += draw_at(2000000000, 0)
_, flick_trial = flick_launch(flick_events, {"status": "settled", "active_ok": "1", "draws": "40"})
check("the flick's length", flick_trial.metrics["flick_ms"], 700.0)
check("art from the last step, a full draw with none left", flick_trial.metrics["flick_art"], 300.0)
check("requests in view", flick_trial.metrics["art_requests"], 1)
check("overscan apart", flick_trial.metrics["art_requests_over"], 1)
check("aborts", flick_trial.metrics["art_aborts"], 1)
check("the longest draw", flick_trial.metrics["flick_draw_longest"], 1.0)
check("no flags", flick_trial.flags, [])

flick_launch_row, _ = flick_launch(flick_events, {"status": "settled", "active_ok": "1", "draws": "40"})
flick_table = report.flick_lines([flick_launch_row])
check("the flick table's heading", flick_table[0], "## Flick")
check_true("its row, with the draws and what a mark took", "| 10k | 1 | 700.0 / 700.0 | 300.0 / 300.0 | 1.0 / 1.0 | 40 | 1 | 1 | 1 | 8.0 / 12.0 |" in flick_table)
check("no flick trials, no table", report.flick_lines([]), [])


# K3 (unified-search S44): what a label pinned to Rows says of its longest draw, with its set of columns.
def rows_flick(draw, style=1, asked=None, drawn=None):
    launch, trial = flick_launch(flick_events, {"status": "settled", "active_ok": "1", "draws": "40"})
    launch.plan = {"pin_settings": {"display_style": style, "rows_group_headers": 1}}
    if asked is not None:
        launch.plan["rows_columns"] = json.dumps({"columns": [{"name": "c%d" % i} for i in range(asked)]})
    if drawn is not None:
        trial.end_fields["rows_columns"] = str(drawn)
    trial.metrics["flick_draw_longest"] = draw
    return launch


check("a flick in List says nothing of it", report.rows_flick_lines([rows_flick(9.0, style=0, drawn=-1), flick_launch_row]), [])
check("five columns, and the default set, under the bound", report.rows_flick_lines(
    [rows_flick(3.1, asked=5, drawn=5), rows_flick(2.6, drawn=1), rows_flick(4.04, asked=5, drawn=5)]),
      ["- Rows, 10k, 1 column drawn: longest draw 2.6 ms in 1 sample, under 8.3 ms (S44)",
       "- Rows, 10k, 5 columns drawn: longest draw 4.0 ms in 2 samples, under 8.3 ms (S44)", ""])
check("one sample at the bound is enough to say so", report.rows_flick_lines(
    [rows_flick(3.1, asked=5, drawn=5), rows_flick(8.3, asked=5, drawn=5)]),
      ["- Rows, 10k, 5 columns drawn: longest draw 8.3 ms in 2 samples, NOT under 8.3 ms (S44): the number goes to the user", ""])
check("a panel too narrow for the five", report.rows_flick_lines([rows_flick(3.1, asked=5, drawn=3)])[0],
      "- Rows, 10k, 3 columns drawn of 5, so this says nothing of 5: longest draw 3.1 ms in 1 sample, under 8.3 ms (S44)")
check("a probe from before the count", report.rows_flick_lines([rows_flick(2.6)])[0],
      "- Rows, 10k, columns not noted: longest draw 2.6 ms in 1 sample, under 8.3 ms (S44)")
check("under the flick table", report.flick_lines([rows_flick(2.6, drawn=1)])[-2],
      "- Rows, 10k, 1 column drawn: longest draw 2.6 ms in 1 sample, under 8.3 ms (S44)")
settle_launch = report.Launch("flick.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
settle_launch.main_thread = 259
settle_trial = report.Trial(5)
settle_trial.fields = {"kind": "flick", "label": "10k", "anchor": "deep", "visit": "settle"}
settle_trial.begin_t, settle_trial.end_t = 0, 90000000000
settle_trial.end_fields = {"status": "timeout", "active_ok": "0"}
settle_launch.trials = [settle_trial]
report.analyse_launch(settle_launch)
check("a flick that goes nowhere is a return's wait, and isn't read", settle_trial.flags, [])
check("or in the table", report.flick_lines([settle_launch]), [])
_, flick_never = flick_launch(flick_events[:6] + [(1700000000, "flick_e", 259, 0, 0, 0)], {"status": "timeout", "active_ok": "0"})
check("a label from before the mark has none", report.fmt_us(flick_never.mark_us), "-")
check_true("a flick that timed out says so", "timeout" in flick_never.flags)
check_true("and on another playlist", "another playlist was active" in flick_never.flags)
check_true("and with no art", report.NEVER_ALL_ART in flick_never.flags)
_, flick_broken = flick_launch(flick_events[:6], {})
check_true("one that didn't finish", "unfinished" in flick_broken.flags)
check_true("with no end mark", "no flick_b or flick_e" in flick_broken.flags)

# An edits trial (S20). Made here, as no fixture launch has one. 50,000 tracks; times picked to be read by hand.
def edits_launch(events, end_fields):
    launch = report.Launch("edits.50k-deep.r1.app.a1", "50k-deep", 1, "app", 1, FIXTURES)
    launch.main_thread = 259
    launch.events = [report.Event(*e) for e in events]
    trial = report.Trial(6)
    trial.fields = {"kind": "edits", "label": "50k", "anchor": "deep"}
    trial.begin_t, trial.end_t = 0, 90000000000
    trial.end_fields = end_fields
    launch.trials = [trial]
    report.analyse_launch(launch)
    return launch, trial

def edit_step(t, step, count, flush, path, reads, rebuild=False, settled=1):
    """An edit at t, its flush 1 ms on, a delta of 2 ms, a span's query of `reads` tracks, a draw ending 5 ms after the edit."""
    events = [(t, "edit_b", 259, step, 40000, count),
              (t + 1000000, flush, 259, 1, 1, 0),
              (t + 1000000, "delta_b", 259, 0, 0, 0)]
    if rebuild:
        events += [(t + 1100000, "rebuild_b", 259, 0, 0, 0), (t + 1200000, "rebuild_e", 259, 0, 0, 0)]
    events += [(t + 1500000, "query_called", 259, 1, 0, reads), (t + 2000000, "query_returned", 259, 1, 0, reads),
               (t + 3000000, "delta_e", 259, path, reads, count)]
    events += draw_at(t + 5000000, 0)
    events += [(t + 400000000, "edit_e", 259, step, settled, count)]
    return events

edits_events = (edit_step(1000000000, 1, 50000, "h_added", 4, 12) + edit_step(2000000000, 2, 50001, "h_removed", 4, 12) +
                edit_step(3000000000, 3, 50000, "h_added", 4, 14) + edit_step(4000000000, 4, 50001, "h_removed", 4, 14) +
                edit_step(5000000000, 5, 50000, "h_metadb", 6, 9))
edits_row, edits_trial = edits_launch(edits_events, {"status": "settled", "active_ok": "1", "skipped": "0"})
check("five steps", len(edits_trial.edit_steps), 5)
check("the edit to the draw after its flush", edits_trial.edit_steps[0]["to_draw"], 5.0)
check("to the flush", edits_trial.edit_steps[0]["to_flush"], 1.0)
check("on main, the delta", edits_trial.edit_steps[0]["main"], 2.0)
check("what its span read", edits_trial.edit_steps[0]["reads"], 12)
check("not the whole list", edits_trial.edit_steps[0]["whole"], False)
check("what the flush did", edits_trial.edit_steps[0]["path"], "span on main")
check("the tag update's lookup", edits_trial.edit_steps[4]["path"], "span after its lookup")
check("no flags", edits_trial.flags, [])
edits_table = report.edits_lines([edits_row])
check("the edits table's heading", edits_table[0], "## Edits on a large list")
check_true("a step's row", "| 50k | add at the end | 1 | 5.0 / 5.0 | 1.0 / 1.0 | 2.0 / 2.0 | 12 / 12 | 0 of 1 | span on main |" in edits_table)
check("no edits trials, no table", report.edits_lines([]), [])
check_true("a label from before E1 has its split, all of it in Rest with no span_sync to read",
           "| 50k | add at the end | 0.00 | 0.00 | 0 of 0 | 0.00 | 0.00 | 0.00 | 0.00 | 0.00 | 0.00 | 0.00 | 0.00 | 2.00 |"
           in edits_table)

# E1's split of a step on main: a delta of 10 ms with every part marked inside it, times picked to be read by hand.
def e1_step(t, step, count, flush, patched):
    events = [(t, "edit_b", 259, step, 40000, count),
              (t + 1000000, flush, 259, 1, 1, 0),
              (t + 1000000, "delta_b", 259, 0, 0, 0),
              (t + 1100000, "delta_plan_b", 259, 0, 0, 0), (t + 1600000, "delta_plan_e", 259, 3, 0, 0),
              (t + 1600000, "delta_handles_b", 259, 0, 0, 0), (t + 2600000, "delta_handles_e", 259, patched, 0, 0),
              (t + 2600000, "span_sync_b", 259, 0, 0, 0),
              (t + 2600000, "span_compile_b", 259, 0, 0, 0), (t + 2800000, "span_compile_e", 259, 0, 0, 0),
              (t + 2800000, "query_called", 259, 7, 0, 11), (t + 3100000, "query_returned", 259, 7, 0, 11),
              (t + 3600000, "span_print_b", 259, 0, 0, 0), (t + 4000000, "span_print_e", 259, 0, 0, 0),
              (t + 4000000, "span_sync_e", 259, 11, 0, 0),
              (t + 4000000, "apply_b", 259, 0, 0, 0),
              (t + 4500000, "apply_cache_b", 259, 0, 0, 0), (t + 5500000, "apply_cache_e", 259, 0, 0, 0),
              (t + 6000000, "apply_e", 259, 6877, 0, 0),
              (t + 6000000, "delta_store_b", 259, 0, 0, 0), (t + 6700000, "delta_store_e", 259, 0, 0, 0),
              (t + 7000000, "delta_finish_b", 259, 0, 0, 0), (t + 8000000, "delta_finish_e", 259, 0, 0, 0),
              (t + 11000000, "delta_e", 259, 4, 11, count)]
    events += draw_at(t + 12000000, 0)
    events += [(t + 400000000, "edit_e", 259, step, 1, count)]
    return events

e1_row, e1_trial = edits_launch(e1_step(1000000000, 1, 50000, "h_added", 1) + e1_step(2000000000, 2, 50001, "h_removed", 0),
                                {"status": "settled", "active_ok": "1", "skipped": "0"})
e1_parts = e1_trial.edit_steps[0]["parts"]
check("plan", round(e1_parts["plan"], 3), 0.5)
check("the list", round(e1_parts["list"], 3), 1.0)
check("the span's compile", round(e1_parts["compile"], 3), 0.2)
check("its read", round(e1_parts["read"], 3), 0.3)
check("its fingerprint", round(e1_parts["print"], 3), 0.4)
check("the rest of the span", round(e1_parts["splice"], 3), 0.5)
check("the push", round(e1_parts["push"], 3), 2.0)
check("of it, the model", round(e1_parts["model"], 3), 1.0)
check("the store", round(e1_parts["store"], 3), 0.7)
check("the edit's refresh", round(e1_parts["finish"], 3), 1.0)
check("what none of them holds", round(e1_parts["rest"], 3), 3.4)
check("patched", e1_trial.edit_steps[0]["patched"], (1, 1))
check("copied", e1_trial.edit_steps[1]["patched"], (0, 1))
e1_table = report.edits_lines([e1_row])
check_true("the split's row", "| 50k | add at the end | 0.50 | 1.00 | 1 of 1 | 0.20 | 0.30 | 0.50 | 0.40 | 2.00 | 1.00 | 0.70 | 1.00 | 3.40 |"
           in e1_table)
check_true("a copied list says so", any(line.startswith("| 50k | remove it |") and "| 0 of 1 |" in line for line in e1_table))
check("no flag for either", e1_trial.flags, [])
# FX4: a whole copy because the list held didn't match the playlist where the host looked (delta_handles a = 2).
guard_row, guard_trial = edits_launch(e1_step(1000000000, 1, 50000, "h_added", 2), {"status": "settled", "active_ok": "1", "skipped": "0"})
check("a mismatch counted", guard_trial.edit_steps[0]["mismatched"], 1)
check("not as patched", guard_trial.edit_steps[0]["patched"], (0, 1))
check("and flagged", guard_trial.flags,
      ["add at the end: the list held wasn't the playlist's where it was checked, 1 of 1 times: an edit no flush brought"])
check_true("the split's row says so",
           any(line.startswith("| 50k | add at the end |") and "| 0 of 1, FLAG 1 mismatched |" in line
               for line in report.edits_lines([guard_row])))

# Before S20: each edit's refresh opened the list again and read all of it.
old_events = (edit_step(1000000000, 1, 50000, "h_added", 1, 50001, rebuild=True) +
              edit_step(5000000000, 5, 50000, "h_metadb", 1, 50000, rebuild=True, settled=0))
old_row, old_trial = edits_launch(old_events, {"status": "timeout", "active_ok": "1", "skipped": "1"})
check_true("the whole list read is flagged", "add at the end: the whole list was read (50001 tracks, 1 rebuilds)" in old_trial.flags)
check_true("a step that timed out", "tag update, no write: timed out" in old_trial.flags)
check_true("and the trial says so", "a step timed out" in old_trial.flags)
check_true("a skipped step", "1 steps skipped" in old_trial.flags)
check_true("the table flags it", any("FLAG 1 of 1" in line for line in report.edits_lines([old_row])))
# FX4: a tag update's span read on main is a correction, and marks its drift. 0.00 is what's asked; anything else is
# flagged by step, with its correction.
drift_events = (edit_step(1000000000, 1, 50000, "h_added", 4, 12) +
                edit_step(5000000000, 5, 50000, "h_metadb", 6, 9) + [(5004000000, "anchor_drift", 259, 0, 4, 0)])
_, drift_held = edits_launch(drift_events, {"status": "settled", "active_ok": "1", "skipped": "0"})
check("a tag update's drift", drift_held.edit_steps[1].get("drift"), 0.0)
check("from an inline span", drift_held.edit_steps[1].get("drift_kind"), 4)
check("a step with no correction has none", "drift" in drift_held.edit_steps[0], False)
check("0.00 isn't flagged", drift_held.flags, [])
_, drift_moved = edits_launch(drift_events[:-1] + [(5004000000, "anchor_drift", 259, -150, 4, 0)],
                              {"status": "settled", "active_ok": "1", "skipped": "0"})
check("a drift is flagged by step, with its correction", drift_moved.flags,
      ["tag update, no write: the anchor moved -1.50 px at an inline span's correction, where the exit is 0.00"])
_, drift_gone = edits_launch(drift_events[:-1] + [(5004000000, "anchor_drift", 259, -2147483648, 3, 0)],
                             {"status": "settled", "active_ok": "1", "skipped": "0"})
check("and a track with no row after", drift_gone.flags,
      ["tag update, no write: the anchor had no row after it at a span's correction, where the exit is 0.00"])
inline_trial = report.Trial(3)
report.note_anchor_drift(inline_trial, [report.Event(1, "anchor_drift", 259, 250, 4, 1)])
check("a timing trial names the inline span's correction too", inline_trial.flags,
      ["the anchor moved 2.50 px at an inline span's correction, one that waited for the knob, where the exit is 0.00"])

_, no_flush = edits_launch([e for e in edits_events[:13] if e[1] != "h_added"], {"status": "settled", "active_ok": "1"})
check_true("an edit no flush took", "add at the end: no flush took it" in no_flush.flags)
_, unfinished = edits_launch([], {})
check_true("nothing ran", "no edit_b" in unfinished.flags and "unfinished" in unfinished.flags)

# The full replace (X1) and its put back, on 50,000 tracks: the other fixture's 10,000 in, then the 50,000 back. Times in
# ms from the edit, picked to be read by hand: the flush at 1, an open with a window to track 60 at the top, a first draw
# at 8 with an estimated group in view, the first grouped draw at 20, the whole list off main and its groups_complete at
# 300 with a drift of 0.00, one more draw at the same place at 310, and the step settled at 700.
def draw_top(t, top, offset=0, flags=3, detected=60, groups=5):
    return [(t - 1000000, "draw_b", 259, 0, 0, 0), (t, "draw_e", 259, 0, 0, 0), (t, "draw_r1", 259, 0, 30, groups),
            (t, "draw_r2", 259, top, offset, detected), (t, "draw_r3", 259, 0, flags, 8192)]

def replace_step(t, step, before, after, grouped_ms=20, later_top=0, later_offset=0, complete=True, sync=True):
    ms = 1000000
    events = [(t, "edit_b", 259, step, after, before), (t + ms, "h_removed", 259, 1, 0, 0), (t + ms, "h_added", 259, 1, 0, 0),
              (t + ms, "delta_b", 259, 0, 0, 0), (t + 1100000, "delta_plan_b", 259, 0, 0, 0),
              (t + 1200000, "delta_plan_e", 259, 0, 0, 0), (t + 1300000, "rebuild_b", 259, 0, 0, 0)]
    if sync:
        events += [(t + 1400000, "sync_b", 259, 0, 0, 0), (t + 1500000, "query_called", 259, 8, 0, 60),
                   (t + 3 * ms, "query_returned", 259, 8, 0, 60), (t + 3500000, "sync_e", 259, 60, 5, after)]
    else:
        events += [(t + 1400000, "val_handles_b", 259, 0, 0, 0), (t + 1500000, "val_handles_e", 259, 0, 0, 0)]
    events += [(t + 4 * ms, "rebuild_e", 259, 0, 0, 0), (t + 5 * ms, "delta_e", 259, 1, 0, after)]
    events += draw_top(t + 8 * ms, 0, flags=3 | 8)
    events += draw_top(t + grouped_ms * ms, 0)
    events += [(t + 30 * ms, "query_called", 300, 9, 1, after), (t + 290 * ms, "query_returned", 300, 9, 1, after)]
    if complete:
        events += [(t + 300 * ms, "groups_complete", 259, 1, 0, 0), (t + 300 * ms, "anchor_drift", 259, 0, 1, 0)]
    events += draw_top(t + 310 * ms, later_top, later_offset, detected=after)
    events += [(t + 700 * ms, "edit_e", 259, step, 1, after)]
    return events

put_back_fields = {"index": "6", "same": "1", "count": "50000", "focus_same": "1", "top": "40000", "offset": "0.00",
                   "top_before": "40000", "offset_before": "0.00", "at_start": "1", "timed": "1"}

def replace_launch(events, put_back=None, steps="7"):
    launch, trial = edits_launch(events, {"status": "settled", "active_ok": "1", "skipped": "0", "steps": steps})
    trial.put_back = put_back
    trial.flags, trial.edit_steps = [], []
    report.analyse_launch(launch)
    return launch, trial

replace_events = (edits_events + replace_step(6000000000, 6, 50000, 10000) + replace_step(8000000000, 7, 10000, 50000, grouped_ms=45))
replace_row, replace_trial = replace_launch(replace_events, dict(put_back_fields))
check("seven steps", len(replace_trial.edit_steps), 7)
replaced = replace_trial.edit_steps[5]
check("the replace's step", replaced["step"], 6)
check("its draw after the flush, grouped or not", replaced["to_draw"], 8.0)
check("the first grouped draw waits out the estimated group in view", replaced["to_grouped"], 20.0)
check("the whole list's groups_complete", replaced["to_whole"], 300.0)
check("where it landed", replaced["landed"], 0)
check("nothing in view moved after it", (replaced["moved_rows"], replaced["moved_px"]), (0, 0.0))
check("tracks before and after", (replaced["count"], replaced["count_after"]), (50000, 10000))
check("its path", replaced["replace_path"], "Redetect, opened again, a window to track 60 of 10000, at row 0, then the whole list (sync merge)")
check("the whole list read, as it must be, and nothing flagged", (replaced["whole"], replace_trial.flags), (True, []))
replace_table = report.edits_lines([replace_row])
check_true("the main table spares it the whole-list flag",
           any(line.startswith("| 50k | replace the whole list | 1 | 8.0 / 8.0 |") and "| 1 of 1, as it must |" in line for line in replace_table))
check_true("its row in the full replace table",
           "| 50k | replace the whole list | 1 | 50000 to 10000 | 8.0 / 8.0 | 20.0 / 20.0 | 300.0 / 300.0 | 0 | 0 / 0.00 | "
           "Redetect, opened again, a window to track 60 of 10000, at row 0, then the whole list (sync merge) | 1 of 1 |" in replace_table)
check_true("the put back's, shown and not judged",
           "| 50k | put it back | 1 | 10000 to 50000 | 8.0 / 8.0 | 45.0 / 45.0 | 300.0 / 300.0 | 0 | 0 / 0.00 | "
           "Redetect, opened again, a window to track 60 of 50000, at row 0, then the whole list (sync merge) | not judged |" in replace_table)
check_true("and the put back's own line", "Put back as it was, track for track: 1 of 1 trials. The view back where the replace found it: 1 of 1."
           in replace_table)
check_true("no FLAG in the section", not any("FLAG" in line for line in replace_table))

_, slow = replace_launch(edits_events + replace_step(6000000000, 6, 50000, 10000, grouped_ms=50) +
                         replace_step(8000000000, 7, 10000, 50000, grouped_ms=90), dict(put_back_fields))
check("over 50 ms is flagged, and the put back's 90 isn't", slow.flags,
      ["replace the whole list: the rows in view were grouped 50.0 ms after the edit, over D11's 50 ms"])
_, moved = replace_launch(edits_events + replace_step(6000000000, 6, 50000, 10000, later_top=3) +
                          replace_step(8000000000, 7, 10000, 50000), dict(put_back_fields))
check("a row in view moving after the grouped draw", moved.flags,
      ["replace the whole list: rows in view moved after the first grouped draw: 3 rows, 0.00 px"])
_, nudged = replace_launch(edits_events + replace_step(6000000000, 6, 50000, 10000, later_offset=250) +
                           replace_step(8000000000, 7, 10000, 50000), dict(put_back_fields))
check("or by px at the same row", nudged.flags,
      ["replace the whole list: rows in view moved after the first grouped draw: 0 rows, 2.50 px"])
# Every draw with an estimated group in view, and no groups_complete.
never_events = [(t, name, thread, a, (b | 8) if name == "draw_r3" else b, c)
                for t, name, thread, a, b, c in replace_step(6000000000, 6, 50000, 10000, complete=False)]
_, never = replace_launch(edits_events + never_events + replace_step(8000000000, 7, 10000, 50000), dict(put_back_fields))
check("no grouped draw and no groups_complete", never.flags,
      ["replace the whole list: no draw after its flush with the rows in view grouped",
       "replace the whole list: the whole list never signalled grouped"])
_, kept = replace_launch(edits_events + replace_step(6000000000, 6, 50000, 50000, sync=False) +
                         replace_step(8000000000, 7, 50000, 50000), dict(put_back_fields))
check("a replace that kept the count keeps the old layout and checks it", kept.edit_steps[5]["replace_path"],
      "Redetect, opened again, the old layout kept and checked, then the whole list (sync merge)")

check("no put back note", replace_launch(replace_events, None)[1].flags,
      ["no word that the list was put back after the full replace"])
check("a list not put back as it was", replace_launch(replace_events, dict(put_back_fields, same="0"))[1].flags,
      ["the list wasn't put back as it was after the full replace"])
check("put back on the way out", replace_launch(replace_events, dict(put_back_fields, timed="0"))[1].flags,
      ["the list was put back on the way out, not as a step"])
check("the view somewhere else", replace_launch(replace_events, dict(put_back_fields, at_start="0", top="0"))[1].flags,
      ["the view wasn't back where the full replace found it: top 0 at 0.00 px, from 40000 at 0.00"])
check("the focus not put back", replace_launch(replace_events, dict(put_back_fields, focus_same="0"))[1].flags,
      ["the focus wasn't put back after the full replace"])
not_back_row, _ = replace_launch(replace_events, dict(put_back_fields, same="0"))
check_true("and the table's line flags it", any(line.startswith("Put back as it was, track for track: 0 of 1 trials FLAG.")
                                                for line in report.edits_lines([not_back_row])))
old_launch, old_replace = replace_launch(edits_events, None, steps="5")
old_launch.plan = {"trials": [{}] * 6 + [{"kind": "edits", "replace_with": {"name": "probe 10k"}}]}
old_replace.flags = []
report.analyse_launch(old_launch)
check("a probe from before X1, asked for a replace", old_replace.flags,
      ["the plan asked for a full replace, and the probe has no such step: a build from before X1"])
check("and no replace table", report.replace_lines({}, [old_launch]), [])
_, skipped_replace = replace_launch(edits_events, None)
check("a new probe that skipped it says so through its skips, not this", skipped_replace.flags, [])

# BT1: the Finder-open policy's marks in a step. The clear reaches the detector and arms it, the add at the top is a Finder
# open's replace, and the override a hop later ends by its exit. The run copy's mode is append and the trial makes no
# undo point, so it refuses (D125), in the replace and in the put back.
def finder_marks(t, arm=1, detect=1, exit_code=3, mode=1, lock=0):
    marks = [(t + 100000, "finder_arm", 259, arm, 40, 0)]
    if detect is not None:
        marks.append((t + 200000, "finder_detect", 259, detect, 0, 10000))
    if exit_code is not None:
        marks.append((t + 2000000, "finder_exit", 259, exit_code, mode, lock))
    return marks

def finder_launch(replace_marks, put_back_marks):
    events = (edits_events + replace_step(6000000000, 6, 50000, 10000) + replace_marks +
              replace_step(8000000000, 7, 10000, 50000, grouped_ms=45) + put_back_marks)
    return replace_launch(events, dict(put_back_fields))

finder_row, finder_trial = finder_launch(finder_marks(6000000000), finder_marks(8000000000))
check("the replace's marks in words", finder_trial.edit_steps[5].get("finder"), "armed, detected, refused: no undo point (append)")
check("the put back's", finder_trial.edit_steps[6].get("finder"), "armed, detected, refused: no undo point (append)")
check("a step with none has none", "finder" in finder_trial.edit_steps[0], False)
check("a refusal isn't flagged", finder_trial.flags, [])
finder_table = report.edits_lines([finder_row])
check_true("the policy's row for the replace", "| 50k | replace the whole list | armed, detected, refused: no undo point (append) | 1 of 1 |" in finder_table)
check_true("and for the put back", "| 50k | put it back | armed, detected, refused: no undo point (append) | 1 of 1 |" in finder_table)
check_true("only steps with marks", not any(line.startswith("| 50k | add at the end | armed") for line in finder_table))
check_true("no FLAG for a refusal", not any("FLAG" in line for line in finder_table))
check_true("a label from before BT1 says it has none",
           "Finder-open policy (BT1): no marks in any step, so a probe from before BT1." in report.edits_lines([replace_row]))
check_true("no full replace, no Finder line", not any("Finder-open" in line for line in report.edits_lines([edits_row])))
_, acted = finder_launch(finder_marks(6000000000, exit_code=1), finder_marks(8000000000))
check("an override that acted is flagged", acted.flags, ["replace the whole list: the Finder-open override acted on the list under the trial"])
_, cleared = finder_launch(finder_marks(6000000000, exit_code=7, mode=2), finder_marks(8000000000))
check("so is one that cleared it", cleared.flags, ["replace the whole list: the Finder-open override acted on the list under the trial"])
check("in words", cleared.edit_steps[5].get("finder"), "armed, detected, acted: cleared, with no undo point (send to a playlist)")
_, target_locked = finder_launch(finder_marks(6000000000, exit_code=4, mode=2, lock=1), finder_marks(8000000000, exit_code=4, mode=1))
check("the target's lock", target_locked.edit_steps[5].get("finder"), "armed, detected, refused: the target is locked (send to a playlist)")
check("the active playlist's", target_locked.edit_steps[6].get("finder"), "armed, detected, refused: locked (append)")
_, unarmed = finder_launch(finder_marks(6000000000, arm=0, detect=None, exit_code=None),
                           finder_marks(8000000000, detect=0, exit_code=None))
check("a clear that didn't arm it, as with the override off", unarmed.edit_steps[5].get("finder"), "not armed")
check("an add that wasn't a Finder open's, as an undo's", unarmed.edit_steps[6].get("finder"), "armed, not a Finder open")
check("neither flagged", unarmed.flags, [])

# A final screen that's already answered. The last step's draw comes before flick_e, so nothing need come after it.
def r4(t, rects, shown, images):
    return [(t, "draw_r4", 259, rects, shown, images)]

flick_begin = [(1000000000, "flick_b", 259, 40, 16, 400)]
flick_end = [(1700000000, "flick_e", 259, 0, 0, 0)]
flick_done = {"status": "settled", "active_ok": "1", "art_pending": "0"}
_, final_done = flick_launch(flick_begin + draw_at(1100000000, 5, flags=2) + r4(1100000000, 4, 1, 1) +
                             draw_at(1690000000, 0, flags=2) + r4(1690000000, 4, 4, 4) + flick_end, flick_done)
check("the screen was done by the last step", final_done.metrics["flick_art"], 0.0)
check("no flag", final_done.flags, [])
_, final_strip = flick_launch(flick_begin + draw_at(1690000000, 0, flags=2) + r4(1690000000, 4, 3, 3) + flick_end +
                              draw_at(1710000000, 0, flags=2) + r4(1710000000, 4, 4, 4), flick_done)
check("the last step's strip after flick_e", final_strip.metrics["flick_art"], 10.0)
_, final_column = flick_launch(flick_begin + draw_at(1690000000, 1, flags=2) + r4(1690000000, 4, 3, 3) + flick_end +
                               draw_at(1900000000, 0, flags=2) + r4(1900000000, 4, 4, 4), flick_done)
check("a redraw of the art column ends it too", final_column.metrics["flick_art"], 200.0)
_, final_short = flick_launch(flick_begin + draw_at(1690000000, 1, flags=2) + r4(1690000000, 4, 3, 3) + flick_end, flick_done)
check("a rect on the final screen still loading is a flag", final_short.flags, [report.NEVER_ALL_ART])

# It's done by the last step, and a later draw only takes that back by showing less of the same screen.
def draw_elsewhere(t, placeholders=0, flags=2):
    return [(t - 1000000, "draw_b", 259, 0, 0, 0), (t, "draw_e", 259, 0, 0, 0), (t, "draw_r1", 259, 0, 30, 100),
            (t, "draw_r2", 259, 90, 0, 100), (t, "draw_r3", 259, placeholders, flags, 8192)]

screen_done = draw_at(1690000000, 0, flags=2) + r4(1690000000, 4, 4, 4)
past_end_at = 91000000000
_, done_then_draw = flick_launch(flick_begin + screen_done + flick_end + draw_at(1900000000, 0, flags=2) + r4(1900000000, 4, 4, 4), flick_done)
check("a final screen already done plus a later draw of it: still done by the last step", done_then_draw.metrics["flick_art"], 0.0)
check("with no flag", done_then_draw.flags, [])
_, done_then_past = flick_launch(flick_begin + screen_done + flick_end, flick_done,
                                 after_end=draw_at(past_end_at, 0, flags=2) + r4(past_end_at, 4, 4, 4))
check("plus a draw past the trial's end, all shown: still done by the last step", done_then_past.metrics["flick_art"], 0.0)
_, done_then_other = flick_launch(flick_begin + screen_done + flick_end, flick_done,
                                  after_end=draw_elsewhere(past_end_at, 2) + r4(past_end_at, 6, 2, 2))
check("plus a draw past the trial's end somewhere else, with rects loading: done too", done_then_other.metrics["flick_art"], 0.0)
check("and no flag from what the trial never showed", done_then_other.flags, [])
_, moved_after = flick_launch(flick_begin + screen_done + flick_end + draw_elsewhere(1710000000) + r4(1710000000, 4, 4, 4), flick_done)
check("all shown, and then the last step's own strip at another place: that strip's the one", moved_after.metrics["flick_art"], 10.0)
_, moved_loading = flick_launch(flick_begin + screen_done + flick_end + draw_elsewhere(1710000000, 2) + r4(1710000000, 4, 2, 2), flick_done)
check("and if that one's still loading, it isn't done", moved_loading.flags, [report.NEVER_ALL_ART])
_, went_back = flick_launch(flick_begin + screen_done + flick_end + draw_at(1900000000, 1, flags=2) + r4(1900000000, 4, 3, 3), flick_done)
check("a later draw of it that shows less: it isn't done", went_back.flags, [report.NEVER_ALL_ART])
_, went_back_and_on = flick_launch(flick_begin + screen_done + flick_end + draw_at(1800000000, 1, flags=2) + r4(1800000000, 4, 3, 3) +
                                   draw_at(1900000000, 0, flags=2) + r4(1900000000, 4, 4, 4), flick_done)
check("and the number is then the first that shows all of it", went_back_and_on.metrics["flick_art"], 200.0)
_, open_then_past = flick_launch(flick_begin + draw_at(1690000000, 1, flags=2) + r4(1690000000, 4, 3, 3) + flick_end, flick_done,
                                 after_end=draw_at(past_end_at, 0, flags=2) + r4(past_end_at, 4, 4, 4))
check("what the trial leaves open a draw past its end can still finish", open_then_past.metrics["flick_art"], 89300.0)
check("with no flag", open_then_past.flags, [])

# Visible art's rule for a cut label: a cover in view, or there's no number.
_, cut_done = flick_launch(flick_begin + screen_done + flick_end, flick_done, cut=True)
check("cut, with covers on the final screen: the same as uncut", (cut_done.metrics["flick_art"], cut_done.flags), (0.0, []))
_, cut_empty = flick_launch(flick_begin + draw_at(1690000000, 0, flags=2) + r4(1690000000, 4, 4, 0) + flick_end, flick_done, cut=True)
check_true("cut, all answered and no cover on the final screen: no number", "flick_art" not in cut_empty.metrics)
check("and no flag", cut_empty.flags, [])
_, uncut_empty = flick_launch(flick_begin + draw_at(1690000000, 0, flags=2) + r4(1690000000, 4, 4, 0) + flick_end, flick_done)
check("not cut, that's a screen with no art, and done", uncut_empty.metrics["flick_art"], 0.0)
_, cut_earlier = flick_launch(flick_begin + draw_elsewhere(1100000000) + r4(1100000000, 4, 4, 4) +
                              draw_at(1690000000, 0, flags=2) + r4(1690000000, 4, 4, 0) + flick_end, flick_done, cut=True)
check_true("cut, with covers only on a screen it passed: no number", "flick_art" not in cut_earlier.metrics)
check("and no flag", cut_earlier.flags, [])
_, cut_partial = flick_launch(flick_begin + draw_at(1690000000, 1, flags=2) + r4(1690000000, 4, 3, 2) + flick_end, flick_done, cut=True)
check("cut, with a cover in view and a rect still on its placeholder: a flag", cut_partial.flags, [report.NEVER_ALL_ART])
_, cut_later = flick_launch(flick_begin + draw_at(1690000000, 0, flags=2) + r4(1690000000, 4, 4, 0) + flick_end +
                            draw_at(1800000000, 0, flags=2) + r4(1800000000, 4, 4, 1), flick_done, cut=True)
check("cut, and the cover comes after the last step: from when it's there", cut_later.metrics["flick_art"], 100.0)
_, old_cut_none = flick_launch(flick_begin + draw_at(1690000000, 0, flags=2) + flick_end, flick_done, cut=True)
check_true("no draw_r4, cut, and nothing read from the store in view: no number", "flick_art" not in old_cut_none.metrics)
check("and no flag", old_cut_none.flags, [])
_, old_cut_read = flick_launch(flick_begin + [(1650000000, "art_store_e", 400, 1, 0, 0)] + draw_at(1690000000, 0, flags=2) + flick_end, flick_done, cut=True)
check("no draw_r4, cut, and a read in view: as with no cut", (old_cut_read.metrics["flick_art"], old_cut_read.flags), (0.0, []))

_, old_past = flick_launch(flick_begin + draw_at(1690000000, 0, flags=2) + flick_end, flick_done,
                           after_end=draw_elsewhere(past_end_at, 2))
check("no draw_r4 and a draw with placeholders past the trial's end: the trial's own say it's done", (old_past.metrics["flick_art"], old_past.flags), (0.0, []))
_, old_full_past = flick_launch(flick_begin + draw_at(1690000000, 1, flags=2) + flick_end, flick_done,
                                after_end=draw_at(past_end_at, 0))
check("no draw_r4 and a full draw past the trial's end still finishes it", old_full_past.metrics["flick_art"], 89300.0)
_, old_clean_past = flick_launch(flick_begin + draw_at(1690000000, 0, flags=2) + flick_end, flick_done, after_end=draw_at(past_end_at, 0))
check("and it counts ahead of what the trial's own say: the limit is for draw_r4 only", old_clean_past.metrics["flick_art"], 89300.0)

_, old_flick = flick_launch(flick_begin + draw_at(1600000000, 3, flags=2) + draw_at(1690000000, 0, flags=2) + flick_end, flick_done)
check("no draw_r4 and nothing after the last step: s28-flick's false flag is gone", old_flick.flags, [])
check("and the screen was done by it", old_flick.metrics["flick_art"], 0.0)
_, old_strip = flick_launch(flick_begin + draw_at(1690000000, 0, flags=2) + flick_end + draw_at(1710000000, 0, flags=2), flick_done)
check("no draw_r4 and a clean strip after it", old_strip.metrics["flick_art"], 10.0)
_, old_pending = flick_launch(flick_begin + draw_at(1690000000, 0, flags=2) + flick_end, dict(flick_done, art_pending="1"))
check("no draw_r4 and a key left waiting is a flag", old_pending.flags, [report.NEVER_ALL_ART])
_, old_answer = flick_launch(flick_begin + draw_at(1690000000, 1, flags=2) + flick_end + [(1800000000, "art_done", 259, 1, 0, 0)], flick_done)
check("no draw_r4 and an answer with no full draw after it is too", old_answer.flags, [report.NEVER_ALL_ART])
_, old_loading = flick_launch(flick_begin + flick_end + draw_at(1710000000, 1, flags=2), flick_done)
check("no draw_r4 and a placeholder after the last step is too", old_loading.flags, [report.NEVER_ALL_ART])

overscan = report.Trial(0)
overscan.metrics.update({"art_requests": 2, "art_requests_over": 4, "art_aborts": 1, "art_manager_over": 30.0})
overscan_rows = report.table_rows({"first visit": [overscan]})
check_true("an overscan count where there is one", "| Overscan art requests | - | - | 4 | - |" in overscan_rows)
check_true("aborts likewise", "| Art loads aborted | - | - | 1 | - |" in overscan_rows)
check_true("overscan's time apart", "| Overscan art fetched, summed | - | - | 30.0 / 30.0 | - |" in overscan_rows)
check_true("none where there's none, so an old label keeps its table",
           not any("verscan" in l or "aborted" in l for l in report.table_rows({"first visit": [report.Trial(1)]})))
racing = [report.Event(0, "art_mgr_over_b", 7, 0, 0, 0), report.Event(1000000, "art_mgr_over_b", 8, 0, 0, 0),
          report.Event(5000000, "art_mgr_over_e", 7, 1, 0, 0), report.Event(9000000, "art_mgr_over_e", 8, 1, 0, 0)]
check("overscan loads overlap too, each on its own thread", report.span_ms(racing, "art_mgr_over"), 13.0)

# The gap before the first draw: two launches on one screen, one on another, one sampled. On each, in ms from the
# launch: loadView 2000-2010. Frame callbacks 2012-2015, one inside the other. Order 2020-2030 with layout 2025-2028 in
# it. A display pass 2040-2041, asleep to 2060. An art plan 2070-2072. The last pass from 2100, display from 2105, the
# first draw 2108-2110. r1.os has 40 more and r2.app 25 more before that last pass, in one long callout.
gap_launches = {launch.name: launch for launch in report.load_launches(FIXTURES, "gap")[0]}
for launch in gap_launches.values():
    report.analyse_launch(launch)
gap = gap_launches["gap.10k-deep.r1.app.a1"].trials[0]
check("the whole gap is the first paint", (gap.gap["whole"], gap.metrics["first_paint"]), (110.0, 110.0))
check("each instant in the first part that covers it",
      {name: gap.gap[name] for name in ("load_view", "draw", "frame_cb", "ours", "win_display", "win_layout", "win_order",
                                        "display_pass", "asleep", "no_mark")},
      {"load_view": 10.0, "draw": 2.0, "frame_cb": 3.0, "ours": 2.0, "win_display": 3.0, "win_layout": 3.0, "win_order": 7.0,
       "display_pass": 6.0, "asleep": 19.0, "no_mark": 55.0})
check("so the parts add up to the whole", round(sum(gap.gap[metric] for _, metric in report.GAP_ROWS), 6), 110.0)
check("a pass with an AfterWaiting", gap.gap["passes"], 1)
check("the longest stretch awake leaves the sleep out", gap.gap["longest_awake"], 40.0)
check("these marks up to the first draw, from before loadView on", gap.gap["marks"], 17)
check("the window's changes in it", (gap.gap["occlusion_changes"], gap.gap["screen_changes"]), (1, 0))
check("a clean trial has no flags", gap.flags, [])
gap_events = gap_launches["gap.10k-deep.r1.app.a1"].events
check("nested frame callbacks are one span, the outermost", report.span_ms(gap_events, "frame_cb"), 3.0)
check("Unaccounted leaves these spans out: all but the loadView, the art plan and the draw",
      gap.metrics["unaccounted"], 96.0)
without_marks = [e for e in gap_events if e.name not in report.GAP_MARKS]
check("so it's what it would be with none of the new marks, and compares with any label before them",
      report.main_thread_covered_ms(without_marks, 259, 2000.0, float("inf")),
      report.main_thread_covered_ms(gap_events, 259, 2000.0, float("inf")))
check("the longer launch has it all in the long callout",
      (gap_launches["gap.10k-deep.r1.os.a1"].trials[0].gap["whole"], gap_launches["gap.10k-deep.r1.os.a1"].trials[0].gap["no_mark"],
       gap_launches["gap.10k-deep.r1.os.a1"].trials[0].gap["longest_awake"]), (150.0, 95.0, 80.0))
switched_gap = gap_launches["gap.10k-deep.r2.app.a1"].trials[0]
check("a host's switch after the first draw leaves it whole", (switched_gap.host_cut, switched_gap.gap["whole"]), (True, 135.0))
check_true("an old label has no gap", all(t.gap is None for l in launches for t in l.trials))
check_true("and no such table", "loadView to first draw" not in text)

# A launch with no BeforeWaiting yet still has a whole: nothing but no mark and loadView.
bare = report.gap_parts(gap_launches["gap.10k-deep.r1.app.a1"], [report.Event(1, "rl", 259, 1, 0, 0), report.Event(10, "load_view_b", 259, 0, 0, 0),
                                                                 report.Event(4000010, "load_view_e", 259, 0, 0, 0)], 10, {"t": 5000010})
check("a span in its part and the rest in no mark", (bare["whole"], bare["load_view"], bare["no_mark"]), (5.0, 4.0, 1.0))
check("nothing from a label before the marks", report.gap_parts(gap_launches["gap.10k-deep.r1.app.a1"], [], 0, {"t": 1}), None)
check("intervals merge and clip", report.merged_intervals([(5, 9), (1, 3), (2, 4), (20, 30)], 2, 25), [[2, 4], [5, 9], [20, 25]])
check("taking some leaves the rest", report.take_intervals([[0, 10], [20, 30]], [[2, 4], [8, 22]]), (6, [[0, 2], [4, 8], [22, 30]]))
check("taking none leaves it all", report.take_intervals([[0, 10]], []), (0, [[0, 10]]))

# The report: by screen, in the launch kinds it has, with nothing of the sampled launch in any number.
gap_text, gap_count = report.make_report(FIXTURES, "gap")
check("every launch is found, the sampled one too", gap_count, 4)
check_true("the three it used", "Launches used: 3." in gap_text)
check_true("and the one it didn't", "Sampled from loadView on, so perturbed and in no number here: 1 launches." in gap_text)
built_in = section_of(gap_text, "### 1512 x 982 pt, 2x, 120 fps, built-in")
external = section_of(gap_text, "### 2560 x 1440 pt, 1x, 60 fps, external")
check_true("a screen's table", "| loadView to first draw | 150.0 / 150.0 | 110.0 / 110.0 |" in built_in)
check_true("its parts", "| Window order calls | 7.0 / 7.0 | 7.0 / 7.0 |" in built_in)
check_true("what no mark covers", "| No mark | 95.0 / 95.0 | 55.0 / 55.0 |" in built_in)
check_true("the window's changes", "| Screen or backing changes | 0 | 0 |" in built_in and "| Occlusion changes | 1 | 1 |" in built_in)
check_true("another screen's", "| loadView to first draw | - | 135.0 / 135.0 |" in external)
check_true("so the 25 ms a screen adds shows", "| No mark | - | 80.0 / 80.0 |" in external)
check_true("what these marks cost, every time", "These marks: 17 in a launch up to its first draw, about 0.2 us at 10.0 ns a mark. "
           "The first draw's note took 8.0 us, after that draw's end. Installing the watch took 0.2 ms, before loadView." in gap_text)
check_true("a label on two screens at two refresh rates says so", "- this label's launches were at 2 refresh rates (60 fps in 1 "
           "launch, 120 fps in 2 launches): a draw waits for its screen's next refresh" in gap_text)
check_true("a label with no screen recorded doesn't", "refresh rates" not in report.make_report(FIXTURES, "fixture")[0])

# Two launches on one screen. r2 is the gap fixture's r1.app. r1 is that with a screen change at 2036, a backing change at
# 2037, a mode's Exit from 2080 to 2083 with neither a sleep nor a pass's end after it but its own, and all from 2100 on 30 later.
one_screen = {launch.name: launch for launch in report.load_launches(FIXTURES, "onescreen")[0]}
for launch in one_screen.values():
    report.analyse_launch(launch)
changed = one_screen["onescreen.10k-deep.r1.app.a1"].trials[0]
check("both kinds of screen change count, and an occlusion change doesn't", (changed.gap["screen_changes"], changed.gap["occlusion_changes"]), (2, 1))
check("an Exit ends a pass as a BeforeWaiting does: 1, then 3, then 5 to the display calls", changed.gap["display_pass"], 9.0)
check("and starts no sleep", changed.gap["asleep"], 19.0)
check("whatever wakes after it", report.runloop_intervals([report.Event(1, "rl", 259, 128, 1, 0), report.Event(5, "rl", 259, 64, 0, 0)], 9)[1], [])
check("so what follows it is awake", changed.gap["longest_awake"], 47.0)
check("and it wakes nothing", changed.gap["passes"], 1)
check("the marks, with the Exit's two and the two changes", changed.gap["marks"], 21)
check("what no mark covers", changed.gap["no_mark"], 82.0)
check("the parts still add up", round(sum(changed.gap[metric] for _, metric in report.GAP_ROWS), 6), 140.0)
one_text, one_count = report.make_report(FIXTURES, "onescreen")
check("both launches are found", one_count, 2)
check_true("a label on one screen doesn't say so", "refresh rates" not in one_text and "launches were on" not in one_text)
one_table = section_of(one_text, "### 1512 x 982 pt, 2x, 120 fps, built-in")
check_true("and has its table", "| loadView to first draw | - | 125.0 / 110.0 |" in one_table)
check_true("a nonzero count, the median of 2 and 0", "| Screen or backing changes | - | 1 |" in one_table)
check_true("the sampled launch is flagged", "- 10k-deep r3 app: sampled from loadView on, so no timing of it is used" in gap_text)
check("and worked out no numbers", (gap_launches["gap.10k-deep.r3.app.a1"].trials[0].metrics, gap_launches["gap.10k-deep.r3.app.a1"].trials[0].gap), ({}, None))
check_true("so its 1010 ms is nowhere", "1010" not in gap_text)
check_true("the table's samples leave it out", "| Samples | 1 | 2 | - | - |" in gap_text)
check_true("the stack stays out of the report", "SENTINEL" not in gap_text)

def sampled_launch(*lines):
    launch = report.Launch("sampled.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
    launch.sample_lines = list(lines)
    return launch

started = {"status": "started", "attached": "1"}
back = {"status": "back", "exit": "0", "file_bytes": "1000"}
check("a sample that did its job has no problems", report.sample_problems(sampled_launch(started, back)), [])
check("the plan asked and none started", report.sample_problems(sampled_launch()), ["the plan asked for a sample and no sample started"])
check("one that couldn't start", report.sample_problems(sampled_launch({"status": "failed", "error": "2"})), ["the sample couldn't start, error 2"])
check("one that didn't say it had started", report.sample_problems(sampled_launch({"status": "started", "attached": "0"}, back)),
      ["the sample didn't say it had started in time, so the gap may not be in it"])
check("one that outlasted the plan", report.sample_problems(sampled_launch(started, {"status": "timeout"})), ["the sample was still running 30 s after the plan's end"])
check("one that failed", report.sample_problems(sampled_launch(started, {"status": "back", "exit": "1", "file_bytes": "0"})),
      ["the sample exited with 1", "the sample left no file"])
check("a launch's screen", report.screen_label(gap_launches["gap.10k-deep.r2.app.a1"]), "2560 x 1440 pt, 1x, 60 fps, external")
check("no line for it", report.screen_label(sampled_launch()), "Screen not recorded")
off_screen = sampled_launch()
off_screen.first_draw = {"screen": "none"}
check("a window on no screen", report.screen_label(off_screen), "No screen")

with tempfile.TemporaryDirectory() as folder:
    with open(os.path.join(folder, "events-1.tsv"), "w", encoding="utf-8") as f:
        f.write("# gap_watch\t1\tfailed selectors=5/6 install_us=1 not_swizzled=display\n")
    half_watched = report.Launch("half.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, folder)
    report.read_events(half_watched)
    check("a watch that didn't install whole is an error", half_watched.errors,
          ["the watch on the gap before the first draw didn't install whole: failed selectors=5/6 install_us=1 not_swizzled=display"])

# The shadow check.
def label_report(label):
    launches_of_label, _ = report.load_launches(FIXTURES, label)
    for launch in launches_of_label:
        report.analyse_launch(launch)
    return launches_of_label, report.build_report(label, launches_of_label, 0)


shadow_launches, shadow_text = label_report("shadowok")
check("every line of a launch", len(shadow_launches[0].shadow), 4)
check("a line's fields", shadow_launches[0].shadow[2]["no_info"], "17")
check_true("it has its table", "## Shadow check" in shadow_text)
check_true("a row, by its counts", "| 10k | panel | 10016 | 17 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | none |" in shadow_text)
check_true("what's added to each", "16 more the host has no info for" in shadow_text)
check_true("what S18 can do, on the panel's patterns", "Panel's patterns: 60032 tracks compared, 0 mismatches. S18 can read through metadb_v2." in shadow_text)
check_true("nothing to flag", "## Flags\n\nNone." in shadow_text)
check("a clean label has no flags of its own", report.shadow_flags(shadow_launches), [])
check_true("the matrix", "Matrix: shadow." in shadow_text)
check_true("no in-flight table", "## In-flight shutdown" not in shadow_text)

bad_launches, bad_text = label_report("shadowbad")
check_true("mismatches are a FLAG", "FLAG: panel's patterns: 50016 tracks compared, 3 mismatches." in bad_text)
check_true("and name the switch", "kBatchedMetadbReads" in bad_text)
check_true("the wide pattern on its own line", "FLAG: the wide pattern has 5 mismatches" in bad_text)
check_true("first at, by index; a line from before P9-5 has no key, -",
           "| 50k | panel | 50016 | 16 | 3 | 2 | 1 | - | 0 | 0 | 0 | 12,70,4097 |" in bad_text)
check_true("no strings in it", "SENTINEL" not in bad_text)
check("the flags", report.shadow_flags(bad_launches), [
    "shadow check, 50k, panel patterns: 3 mismatches, the first at 12,70,4097",
    "shadow check, 50k, wide patterns: 5 mismatches, the first at 1,2,3,4,5",
    "shadow check, 10k, panel patterns: no tracks compared",
    "shadow check, 10k, panel patterns: no track with no info came through it",
    "shadow check, 10k, wide patterns: no track with no info came through it"])
check_true("the flags are listed", "- shadow check, 10k, panel patterns: no tracks compared" in bad_text)

_, wide_text = label_report("shadowwide")
check_true("the wide pattern alone leaves the panel's verdict", "S18 can read through metadb_v2." in wide_text)
check_true("and is flagged", "FLAG: the wide pattern has 1 mismatches" in wide_text)

no_compare = report.Launch("x", "", 0, "", 0, FIXTURES)
no_compare.shadow = [{"patterns": "panel", "label": "50k", "compared": "0", "no_info": "0", "mismatches": "0"}]
check_true("no tracks compared isn't a pass", any("FLAG: panel's patterns: 0 tracks compared" in line for line in report.shadow_lines([no_compare])))

# The in-flight trial.
inflight_launches, inflight_text = label_report("inflightok")
no_overlap_try = report.inflight_result(inflight_launches[0].events)
check("its query came back first", no_overlap_try["overlap"], False)
overlap_try = report.inflight_result(inflight_launches[1].events)
check("a query from before the trial doesn't count against it", overlap_try["overlap"], True)
check("from the request to the gate", overlap_try["to_gate"], 22.0)
check("one query back on the way", overlap_try["back_on_the_way"], 1)
check("and the next still in", overlap_try["in_query_at_gate"], True)
check("the wait at quit", overlap_try["wait"], 2.5)
check("nothing left", overlap_try["left"], 0)
check_true("the table", "## In-flight shutdown" in inflight_text)
check_true("the first try's row", "| 1 | no | 22.0 | 0 | no | 2.5 | 0 | clean |" in inflight_text)
check_true("the second's", "| 2 | yes | 22.0 | 1 | yes | 2.5 | 0 | clean |" in inflight_text)
check_true("which try passed", "Pass on try 2: the quit overlapped a query, and it exited clean with no crash report." in inflight_text)
check_true("no word on the gate when it was in a query", "isn't shown by this try" not in inflight_text)
check_true("its trial is in no timing table", "| Samples" not in inflight_text)

# No hop found its query out, so the trial's timeout quits in the last hop's query, with every chunk back.
late_try = report.inflight_result([report.Event(t, name, 1, a, 1, 2048) for t, name, a in (
    (1000000, "query_entered", 6), (2000000, "query_returned", 6),
    (3000000, "query_entered", 7), (4000000, "query_returned", 7),
    (60000000000, "quit_requested", 7), (60001000000, "gate_closed", 0))])
check("a try no hop caught its query in is no overlap", late_try["overlap"], False)
check("with nothing back on the way", late_try["back_on_the_way"], 0)
check("and no query at the gate", late_try["in_query_at_gate"], False)

# A query with no answer yet is in the host all the same. A folder from before query_called can't say so.
before_answer = [(1000000, "query_called", 6), (2000000, "query_entered", 6), (3000000, "quit_requested", 6),
                 (4000000, "query_returned", 6), (5000000, "query_called", 7), (6000000, "gate_closed", 0)]
called_try = report.inflight_result([report.Event(t, name, 1, a, 1, 2048) for t, name, a in before_answer])
check("a query at the gate before its first answer is in a query", called_try["in_query_at_gate"], True)
old_folder = report.inflight_result([report.Event(t, name, 1, a, 1, 2048) for t, name, a in before_answer if name != "query_called"])
check("which a folder from before the call's mark can't see", old_folder["in_query_at_gate"], False)
old_folder_in_query = report.inflight_result([report.Event(t, name, 1, a, 1, 2048) for t, name, a in before_answer if name != "query_called"]
                                             + [report.Event(5500000, "query_entered", 1, 7, 1, 2048)])
check("but one with its first answer in, and not back, it can", old_folder_in_query["in_query_at_gate"], True)
back_try = report.inflight_result([report.Event(t, name, 1, a, 1, 2048) for t, name, a in before_answer[:4] + [(6000000, "gate_closed", 0)]])
check("and a query back by the gate isn't one", back_try["in_query_at_gate"], False)
main_try = report.inflight_result([report.Event(t, name, 1, a, 0, 2048) for t, name, a in before_answer])
check("nor is a read on main, as that's no queryMultiParallel", main_try["in_query_at_gate"], False)

_, no_try_text = label_report("inflightno")
check_true("three tries with no overlap is a FLAG", "FLAG: no try showed an overlap and a clean exit." in no_try_text)
check_true("and names what waits", "S18 waits on a pass" in no_try_text)

gate_launches, gate_text = label_report("inflightgate")
check_true("a pass that had left its query by the gate says so", "isn't shown by this try" in gate_text)
check("a task left at the end of the wait is the launch's flag", gate_launches[0].errors,
      ["1 tasks were still in the host when the wait at quit ended, so it quit with them running"])
_, never_text = label_report("inflightnoquit")
check_true("no quit asked for", "| 1 | no quit asked for |" in never_text)

for folder_name, wanted in (("inflightok.inflight.r1.app.a1", "no_overlap"), ("inflightok.inflight.r2.app.a1", "overlap"),
                            ("inflightnoquit.inflight.r1.app.a1", "no_quit")):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--inflight-verdict", os.path.join(FIXTURES, folder_name)],
                          stdout=subprocess.PIPE, universal_newlines=True)
    check("the verdict of " + folder_name, (done.returncode, done.stdout.strip()), (0, wanted))
done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--inflight-verdict", os.path.join(FIXTURES, "nothing-here")],
                      stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
check("no such folder", done.returncode, 1)
done = subprocess.run([sys.executable, "-I", "-B", SCRIPT], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
check("neither a report nor a verdict", done.returncode, 2)

# How far the view moved between its first draw and settled, or a cold trial's cut. Positioned paint can't say, with no anchor.
# cut_after makes it a cold trial the host's switch ends after that many of its draws.
# items, for a Grid trial: each draw's anchor item (its y, its height, the track it followed) for its draw_r5, y None for no
# item, or None for a draw with no draw_r5.
def moved_trial(anchor_index, anchor_offset, tops, cut_after=None, items=None):
    origin = "switch_req" if cut_after is None else "load_view_b"
    events = [report.Event(1000, origin, 259, 0, 0, 0), report.Event(2000, "rebuild_b", 259, 0, 0, 0)]
    for number, (top, offset) in enumerate(tops):
        t = 3000 + number * 1000
        events += [report.Event(t, "draw_b", 259, 0, 0, 0), report.Event(t + 1, "draw_e", 259, 0, 0, 0),
                   report.Event(t + 2, "draw_r1", 259, 0, 40, 9), report.Event(t + 3, "draw_r2", 259, top, round(offset * 100), 50000),
                   report.Event(t + 4, "draw_r3", 259, 0, report.DRAW_WINDOW_VISIBLE, 0)]
        item = items[number] if items else None
        if item is not None:
            y, height, of = item
            events.append(report.Event(t + 5, "draw_r5", 259, report.GRID_NO_ITEM if y is None else round(y * 100),
                                       round(height * 100), of))
    launch = report.Launch("x", "", 0, "", 0, FIXTURES)
    launch.main_thread = 259
    moved = report.Trial(1)
    moved.fields = {"kind": "switch" if cut_after is None else "cold", "label": "50k", "anchor": "none", "visit": "first"}
    moved.end_fields = {"status": "settled", "anchor_index": str(anchor_index), "anchor_offset": str(anchor_offset), "focus_index": "120"}
    if cut_after is not None:
        # In ms from the origin, and half way between that draw and the next.
        moved.end_fields.update({"first_rebuild_ok": "1", "host_switched": "1", "host_switch_ms": str((1500 + cut_after * 1000) / 1e6)})
    report.analyse_trial(launch, moved, events)
    return moved


def moved_flags(trial_):
    return [f for f in trial_.flags if "moved after" in f]


centred = moved_trial(-1, 0, [(100, 0.0), (100, 0.0), (90, 4.5)])
check("no anchor: a move shows", (centred.metrics["moved_rows"], centred.metrics["moved_px"]), (10, 0.0))
check("and isn't flagged", moved_flags(centred), [])
check("what lands_at can't see", centred.first_at_landing, True)
check("positioned paint is the first by definition", centred.metrics["positioned_paint"], centred.metrics["first_paint"])
still = moved_trial(100, 4.0, [(100, 4.0), (100, 4.0)])
check("an anchor that stays", (still.metrics["moved_rows"], still.metrics["moved_px"], moved_flags(still)), (0, 0.0, []))
slid = moved_trial(100, 4.0, [(100, 4.0), (100, 44.0)])
check("a move at the same top, in px", (slid.metrics["moved_rows"], slid.metrics["moved_px"]), (0, 40.0))
check("flagged on a list with an anchor", moved_flags(slid), ["the view moved after its first draw, on a list with an anchor: 0 rows, 40.00 px"])
nudge = moved_trial(100, 4.0, [(100, 4.0), (100, 4.5)])
check("under the anchor's own tolerance it isn't flagged, and shows", (nudge.metrics["moved_px"], moved_flags(nudge)), (0.5, []))
later = moved_trial(100, 4.0, [(90, 4.0), (100, 4.0)])
check("a first draw short of the anchor is flagged in rows", moved_flags(later), ["the view moved after its first draw, on a list with an anchor: 10 rows, 0.00 px"])
check("no position at its first draw is no number", moved_trial(100, 4.0, [(-1, 0.0), (100, 4.0)]).metrics.get("moved_rows"), None)
whole = moved_trial(100, 4.0, [(100, 4.0)])
check("one draw on a trial that ran to its end stayed put", (whole.metrics["moved_rows"], whole.metrics["moved_px"]), (0, 0.0))

# A cold start's second run comes after the host's switch, so the cut leaves one draw and its move is on the far side.
centring = moved_trial(-1, 0, [(100, 0.0), (90, 0.0)], cut_after=1)
check("the cut really is a cut", (centring.host_cut, centring.metrics["first_paint"] > 0), (True, True))
check("one draw before a cut compares nothing, so no number", ("moved_rows" in centring.metrics, "moved_px" in centring.metrics), (False, False))
check("and it reads as where it lands: nothing in the report can see this one", (centring.first_at_landing, centring.flags), (True, []))
short = moved_trial(100, 4.0, [(90, 4.0), (100, 4.0)], cut_after=1)
check("a short first draw before a cut has no number either", "moved_rows" in short.metrics, False)
check("it shows on the row beside it", short.first_at_anchor, False)
check_true("as a flag", "| First paint at the anchor | - | 0 of 1 FLAG | - | - |" in report.table_rows({"cold app": [short]}))
both = moved_trial(-1, 0, [(100, 0.0), (90, 0.0)], cut_after=2)
check("a cut with two draws before it compares them", (both.metrics["moved_rows"], both.metrics["moved_px"]), (10, 0.0))
stayed = moved_trial(100, 4.0, [(100, 4.0), (100, 4.0)], cut_after=2)
check("and a measured 0 stays a 0", (stayed.metrics["moved_rows"], stayed.metrics["moved_px"]), (0, 0.0))


def moved_rows_line(cell):
    return next(l for l in report.table_rows({"cold app": cell}) if l.startswith("| Moved after the first draw, rows"))


# Grid (Y10's fix): a draw's top track is the hint while it holds, then the first track of the top tile row's leftmost tile
# (p6-design 2.4), so the anchor goes by its own item, draw_r5. A tile row 220 pt tall; the anchor 8000, its tile row's
# first track 7978 once real groups replace the window's.
def grid_flags(trial_):
    return [f for f in trial_.flags if "moved after" in f or "never at the anchor" in f]


relaid = moved_trial(8000, 0.0, [(8000, 0.0), (7978, 0.0), (7978, 0.0)],
                     items=[(0.0, 220.0, 8000), (0.0, 220.0, 8000), (0.0, 220.0, 8000)])
check("Grid: a new layout renames the top track, the anchor's item stays: at the anchor from the first paint",
      (relaid.first_at_anchor, relaid.metrics["positioned_paint"] == relaid.metrics["first_paint"]), (True, True))
check("and no shift or move, nor a flag", (relaid.metrics["anchor_shift_rows"], relaid.metrics["anchor_shift_px"],
                                           relaid.metrics["moved_rows"], relaid.metrics["moved_px"], grid_flags(relaid)),
      (0, 0.0, 0, 0.0, []))
check_true("it says it went by the item", relaid.grid_anchor)
by_top = moved_trial(8000, 0.0, [(8000, 0.0), (7978, 0.0), (7978, 0.0)])
check("the same draws with no draw_r5, as a probe from before it: 22 rows by the top track",
      (by_top.metrics["anchor_shift_rows"], by_top.metrics["moved_rows"], by_top.grid_anchor),
      (22, 22, False))
named_other = moved_trial(40000, 0.0, [(39993, 0.0), (39990, 0.0)], items=[(0.0, 220.0, 40000), (0.0, 220.0, 40000)])
check("a first paint whose top tile row starts at another track is at the anchor by its item",
      (named_other.first_at_anchor, grid_flags(named_other)), (True, []))
check_true("which the top track alone never was", moved_trial(40000, 0.0, [(39993, 0.0), (39990, 0.0)]).first_at_anchor is False)
went = moved_trial(8000, 0.0, [(8000, 0.0), (7934, 0.0), (7890, 0.0)],
                   items=[(0.0, 220.0, 8000), (220.0, 220.0, 8000), (440.0, 220.0, 8000)])
check("a real move: the item's points, and whole tile rows of its height",
      (went.metrics["anchor_shift_rows"], went.metrics["anchor_shift_px"], went.metrics["moved_rows"], went.metrics["moved_px"]),
      (2, 440.0, 2, 440.0))
check("flagged in its own words", grid_flags(went), ["the anchor's item moved after the first draw, in Grid: 2 tile rows, 440.00 pt"])
slid_grid = moved_trial(8000, 0.0, [(7978, 0.0), (7978, -30.0)], items=[(0.0, 220.0, 8000), (30.0, 220.0, 8000)])
check("under a tile row: no rows, its points", (slid_grid.metrics["anchor_shift_rows"], slid_grid.metrics["anchor_shift_px"]),
      (0, 30.0))
check("and flagged past 1 pt", grid_flags(slid_grid), ["the anchor's item moved after the first draw, in Grid: 0 tile rows, 30.00 pt"])
nudged = moved_trial(8000, 0.0, [(7978, 0.0), (7978, 0.0)], items=[(0.0, 220.0, 8000), (0.5, 220.0, 8000)])
check("within 1 pt it shows, unflagged", (nudged.metrics["moved_px"], grid_flags(nudged)), (0.5, []))
below = moved_trial(8000, 0.0, [(7978, 0.0), (7978, 0.0)], items=[(3.0, 220.0, 8000), (0.0, 220.0, 8000)])
check("an item 3 pt below the top isn't at the anchor; the next draw is",
      (below.first_at_anchor, below.metrics["positioned_paint"] > below.metrics["first_paint"], grid_flags(below)),
      (False, True, ["the anchor's item moved after the first draw, in Grid: 0 tile rows, 3.00 pt"]))
offset_seed = moved_trial(8000, -28.0, [(7978, -28.0)], items=[(28.0, 220.0, 8000)])
check("an anchor's offset puts its item at minus it", offset_seed.first_at_anchor, True)
other_track = moved_trial(8000, 0.0, [(7978, 0.0), (7978, 0.0)], items=[(0.0, 220.0, 7978), (0.0, 220.0, 7978)])
check("a draw_r5 that followed another track isn't the anchor's: the top track's rule",
      (other_track.first_at_anchor, other_track.grid_anchor, "never at the anchor" in other_track.flags), (False, False, True))
no_item = moved_trial(8000, 0.0, [(8000, 0.0), (8000, 0.0)], items=[(None, 0.0, 8000), (None, 0.0, 8000)])
check("an anchor with no item: the top track's rule", (no_item.first_at_anchor, no_item.grid_anchor), (True, False))
mixed_draws = moved_trial(8000, 0.0, [(8000, 0.0), (7978, 0.0)], items=[None, (0.0, 220.0, 8000)])
check("a first draw without one goes by its top, a later one by its item", (mixed_draws.first_at_anchor,
                                                                              mixed_draws.metrics["anchor_shift_rows"],
                                                                              mixed_draws.metrics["moved_rows"]), (True, 22, 22))
check_true("the table's row", "| First paint at the anchor | - | - | 2 of 2 | - |" in
           report.table_rows({"first visit": [relaid, named_other]}))
check("a note under a table with Grid samples", report.grid_anchor_note({"first visit": [relaid, by_top]}) is not None and
      report.grid_anchor_note({"first visit": [relaid, by_top]}).startswith("In Grid, 1 of 2 samples: First paint at the anchor"),
      True)
check("and none without", report.grid_anchor_note({"first visit": [by_top], "cold app": [still]}), None)


check("a cell the cut left without any says n/a", moved_rows_line([centring, short]), "| Moved after the first draw, rows, most | - | n/a | - | - |")
check("one that has some says how many", moved_rows_line([centring, stayed, short]), "| Moved after the first draw, rows, most | - | 0 (1 of 3) | - | - |")
check("and a cell with nothing missing is as ever", moved_rows_line([stayed, whole]), "| Moved after the first draw, rows, most | - | 0 | - | - |")

# The estimated trial, which the probe only reports and this judges.
estimated_launches, estimated_text = label_report("estimatedok")
estimated_section = section_of(estimated_text, "## Estimated groups, held")
check("every line of the trial", (len(estimated_launches[0].estimated_places), len(estimated_launches[0].estimated_pngs)), (5, 6))
check_true("its section", "## Estimated groups, held" in estimated_text)
check_true("in no timing table", "| Samples" not in estimated_text)
for words in ("An estimated header draws as a blank band with no text, time, badge, line or art",
              "No cover, placeholder or style 3 text in an estimated group",
              "A click, cmd-click or shift-click on a band or an estimated group's art column selects no group",
              "A track row in an estimated group selects that track, in its art column too",
              "With a decorator provider: no group badge on an estimated header, and no prepareGroup for one",
              "Track decorations on its rows still show",
              "The window stayed up: no query off main and no correction until the hold let go",
              "The anchor track held across the correction: shift 0 rows, 0 px",
              "The window's rows didn't move",
              "A click across the correction acts on the track that was under the mouse",
              "A quit with the worker held goes through: the hold ends at the gate",
              "The host's selection is the view's after every click"):
    check_true("passes: " + words, "| %s | pass |" % words in estimated_section)
check_true("no check fails", "| FAIL |" not in estimated_section)
check_true("nothing flagged", "the estimated state" not in estimated_text.split("## Flags")[1])
check_true("what a band rests on", "4 of 4 bands one colour, and 4 of 4 padding rows. 5 of 5 real headers aren't" in estimated_section)
check_true("what art rests on", "8 of 8 art columns one colour, 4 of them in style 3. 0 art look-ups for an estimated group, against 30 for real ones" in estimated_section)
check_true("what the quit rests on", "wait at quit 3.0 ms; exit clean" in estimated_section)
check_true("a row per click and modifier", "| band | plain | 2 | 0 | 0 | 2 of 2 | 2 of 2 |" in estimated_section)
check_true("a shift's selection", "| track | shift | 4 | 2 | 0 | 4 of 4 | 4 of 4 |" in estimated_section)
check_true("the control's", "| control_band | plain | 1 | 12 | 1 | 1 of 1 | 1 of 1 |" in estimated_section)
check_true("what the host's selection rests on", "| 51 of 51 clicks, the one across the correction among them |" in estimated_section)
check_true("where the shots are", "in estimatedok.estimated.r1.app.a1's folder" in estimated_section and "estimated-1-style3-below.png" in estimated_section)
check("the first launch's verdict", report.estimated_verdict(os.path.join(FIXTURES, "estimatedok.estimated.r1.app.a1")), "pass")
check("the second's", report.estimated_verdict(os.path.join(FIXTURES, "estimatedok.estimated.r2.app.a1")), "pass")
check("a launch with no such trial", report.estimated_verdict(os.path.join(FIXTURES, "inflightok.inflight.r2.app.a1")), "fail: no estimated trial in this launch")

bad_launches, bad_text = label_report("estimatedbad")
bad_section = section_of(bad_text, "## Estimated groups, held")
for words in ("An estimated header draws as a blank band with no text, time, badge, line or art",
              "No cover, placeholder or style 3 text in an estimated group",
              "A click, cmd-click or shift-click on a band or an estimated group's art column selects no group",
              "A track row in an estimated group selects that track, in its art column too",
              "A click on a real group's band or art column does select it, which is what says this can see one",
              "The host's selection is the view's after every click",
              "Track decorations on its rows still show",
              "The window stayed up: no query off main and no correction until the hold let go",
              "The anchor track held across the correction: shift 0 rows, 0 px",
              "The window's rows didn't move",
              "A click across the correction acts on the track that was under the mouse",
              "A quit with the worker held goes through: the hold ends at the gate"):
    check_true("fails: " + words, "| %s | FAIL |" % words in bad_section)
check_true("flagged too", "the estimated state, estimated r1 app: The window's rows didn't move" in bad_text.split("## Flags")[1])
check_true("a row that's wrong says so", "| band | plain | 1 | 3 | 1 | 0 of 1 FLAG | 1 of 1 |" in bad_section)
check_true("a host that didn't follow says so", "| control_band | plain | 1 | 0 | 0 | 0 of 1 FLAG | 0 of 1 FLAG |" in bad_section)
check_true("the host check fails", "| The host's selection is the view's after every click | FAIL | 3 of 5 clicks, the one across the correction among them |" in bad_section)
check_true("a label from before host_same fails it, and says why",
           "| The host's selection is the view's after every click | FAIL | not recorded: a probe from before host_same |" in bad_section)
check_true("and its clicks have no host cell", "| band | plain | 2 | 0 | 0 | 2 of 2 | - |" in bad_section)
check_true("a shot that wasn't written", "FLAG: 1 couldn't be written." in bad_section)
check_true("a step that went on at the wait's end", "3 steps went on at the end of the wait" in bad_section)
check_true("a straddle that didn't renumber says it shows nothing", "so this didn't renumber it and shows nothing" in bad_section)
check_true("no provider says so", "no provider in this launch" in bad_section)
check_true("a quit whose worker stayed", "let go at the gate: no; tasks left at the end of the wait: 1" in bad_section)
check_true("the verdict names what failed", report.estimated_verdict(os.path.join(FIXTURES, "estimatedbad.estimated.r2.app.a1")).startswith("fail: A quit with the worker held"))
for arguments, wanted in ((["--estimated-verdict", os.path.join(FIXTURES, "estimatedok.estimated.r1.app.a1")], (0, "pass")),
                          (["--estimated-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    check("the command line: " + arguments[1][-20:], (done.returncode, done.stdout.strip()), wanted)

# The knob trial (S23): a correction held back while the knob is, and taken at the release. The bad launch is what no
# deferral looks like: the correction lands while held, moving the window's rows, and nothing waits for the release.
KNOB_CHECKS = ("The window was up with estimated groups around it when the knob was held",
               "The correction came back while the knob was held, and waited",
               "Nothing committed while it was held",
               "No row moved while it was held",
               "One commit at the release, the answer that waited, with the viewport captured then",
               "Anchor drift at that commit is 0.00",
               "The window's rows didn't move at the release",
               "The whole list's groups are up after it")
knob_launches, knob_text = label_report("knobok")
knob_section = section_of(knob_text, "## Knob held")
check("its notes", (sorted(knob_launches[0].knob_looks), knob_launches[0].knob_landed.get("detected_end"),
                    knob_launches[0].knob_held_t, knob_launches[0].knob_released_t),
      (["held", "released", "settled"], "6290", 2400100000, 2901000100))
check_true("in no timing table", "| Samples" not in knob_text)
for words in KNOB_CHECKS:
    check_true("passes: " + words, "| %s | pass |" % words in knob_section)
check_true("no check fails", "FAIL" not in knob_section)
check_true("nothing flagged", "## Flags\n\nNone." in knob_text)
check_true("what waiting rests on", "a job's answer waiting (knob_wait): 1; still waiting 500 ms on: yes" in knob_section)
check_true("what the release rests on", "1 groups_complete and 1 corrections from the release to the end, 1 a window's that waited" in knob_section)
check_true("the drift", "| Anchor drift at that commit is 0.00 | pass | 0.00 px |" in knob_section)
check("its verdict", report.knob_verdict(os.path.join(FIXTURES, "knobok.knob.r1.app.a1")), "pass")
check("a launch with no such trial", report.knob_verdict(os.path.join(FIXTURES, "estimatedok.estimated.r1.app.a1")), "fail: no knob trial in this launch")
check_true("no such section elsewhere", "## Knob held" not in estimated_text and "## Knob held" not in text)

knob_bad_launches, knob_bad_text = label_report("knobbad")
knob_bad_section = section_of(knob_bad_text, "## Knob held")
for words in KNOB_CHECKS[1:7]:
    check_true("fails: " + words, "| %s | FAIL |" % words in knob_bad_section)
check_true("but not what still holds", "| %s | pass |" % KNOB_CHECKS[0] in knob_bad_section and "| %s | pass |" % KNOB_CHECKS[7] in knob_bad_section)
check_true("what a commit while held rests on", "1 groups_complete and 1 corrections while held; the window's groups still up: no" in knob_bad_section)
check_true("rows that moved", "12 of 254 window tracks moved on screen; top track 40001 at 3.00 px, from 40000 at 0.00" in knob_bad_section)
check_true("no drift to read at the release", "no one drift mark to read" in knob_bad_section)
check_true("a step that went on", "2 steps went on at the end of the wait" in knob_bad_section)
check_true("flagged", "the knob held, knob r1 app: Nothing committed while it was held" in knob_bad_text.split("## Flags")[1])
check_true("the verdict names what failed",
           report.knob_verdict(os.path.join(FIXTURES, "knobbad.knob.r1.app.a1")).startswith("fail: The correction came back while the knob was held, and waited; Nothing committed"))
unfinished = report.Launch("x", "", 0, "", 0, FIXTURES)
unfinished.trials = [report.Trial(1)]
unfinished.trials[0].fields = {"kind": "knob"}
unfinished.trials[0].end_fields = {"status": "no_answer"}
check("a trial that didn't get to its end says how it ended first", report.knob_failures(unfinished)[0], "the trial ended no_answer")
for arguments, wanted in ((["--knob-verdict", os.path.join(FIXTURES, "knobok.knob.r1.app.a1")], (0, "pass")),
                          (["--knob-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    check("the command line: " + arguments[0] + " " + arguments[1][-20:], (done.returncode, done.stdout.strip()), wanted)

# The list-operations trial (BT3): a record of state per step, with no time in it, held label against label. listopsok
# is every step driven and every check passing; listopssame is that record again at other times and load; listopsdiff
# changes a few fields on purpose: an undo not driven, a drag's writers, A's order after the Move, and the copy fallback's
# console line gone. From BT3f C is filled from A again at tabs_same, and each step says how many read-backs ran.
LISTOPS_CHECKS = ("The source changed during the drag, so the Move into it copied, and said so (M5)",
                  "A Move to another playlist took the tracks out of A, into B",
                  "Tabs moved mid-drag with C holding A's tracks: only A lost tracks",
                  "The source removed mid-drag: the Move only copied",
                  "Back as it was: the three gone, the queue empty, the playlist from before active",
                  "Each drag start carried the JL entity list: a track each, in order (W10)")
listops_launches, listops_text = label_report("listopsok")
listops_section = section_of(listops_text, "## List operations")
listops_ok = report.listops_launch_of(listops_launches)
check("every step's record, drag start, entity line and console line is read",
      (len(listops_ok.listops_steps), len(listops_ok.listops_drags), len(listops_ok.listops_entities), len(listops_ok.listops_console)),
      (33, 7, 7, 3))
check("a console line keeps its spaces and its own '='-free words",
      listops_ok.listops_console[0], (16, "[SimPlaylist] source changed during the drag; tracks copied, not moved"))
records = report.listops_records(listops_ok)
check("records by step, with what each drag start built and each line", ([r["name"] for r in records][:3], records[10]["drag"]["tracks"],
      records[31]["console"]), (["setup", "click", "cmd_click"], "4", ["[SimPlaylist] fb2k locations drop: 3 tracks"]))
check_true("in no timing table", "| Samples" not in listops_text)
check("a row per step, each driven", sum(1 for line in listops_section.splitlines() if line.split(" | ")[2:3] == ["yes"]), 33)
check_true("a step's row: A, B and C with hashes cut to 8, the queue and the view",
           "| 19 | cross_move | yes | move | B | 44, 99be0e19, sel 8ec49b91, focus 2, undo 1, redo 0 | 23, 701fa67f, sel cbf29ce4, focus -1, undo 0, redo 0 | "
           "40, 600f5fd3, sel cbf29ce4, focus -1, undo 0, redo 0 | 0 | 23, sel cbf29ce4, focus -1 | 0 |" in listops_section)
check_true("a playlist that's gone", "| 32 | cleanup | yes | - | start | gone | gone | gone | 0 |" in listops_section)
check_true("C filled from A before the tabs step: the two the same",
           "| 23 | tabs_same | yes | - | A | 47, cd48d00b, sel ea0d9dc2, focus 2, undo 1, redo 0 | 20, 1a0b8904, sel cbf29ce4, focus -1, "
           "undo 0, redo 0 | 47, cd48d00b, sel cbf29ce4, focus -1, undo 0, redo 0 |" in listops_section)
check_true("a drag start's row",
           "| 13 | option_copy | 3 | 3 | 0 | 3 | item_promise | yes | indices:array<number>,paths:array<string>,sourcePlaylist:number,sourceRef:string | "
           "yes | yes | yes | yes | 3 |" in listops_section)
check_true("the console lines by step", "- 16 edited_move: [SimPlaylist] source changed during the drag; tracks copied, not moved" in listops_section)
for words in LISTOPS_CHECKS:
    check_true("passes: " + words, "| %s | pass |" % words in listops_section)
check_true("M5's open question answered, by the read-back's mark",
           "| playlist_insert_items gave the first index it inserted at (M5's open question) | yes | the read-back of the insert "
           "(move_readback) found the tracks where it said |" in listops_section)
check_true("what the copy fallback rests on", "| 3 tracks dragged; A +3; the copy line: yes |" in listops_section)
check_true("what only A losing tracks rests on, the case first",
           "| C held A's tracks at the capture: yes; 3 tracks dragged; A -3, B +3, C the same |" in listops_section)
check_true("no check fails", "FAIL" not in listops_section)
check_true("nothing flagged", "## Flags\n\nNone." in listops_text)
check_true("no comparison asked for, none made", "Compared with" not in listops_text)
check_true("what the entity check rests on", "| %s | pass | 7 of 7 drag starts with n the tracks dragged, each the capture's in order |"
           % LISTOPS_CHECKS[5] in listops_section)
check("its summary", report.listops_summary(os.path.join(FIXTURES, "listopsok.listops.r1.app.a1")),
      "33 steps, 33 driven, 0 not driven; checks 6 of 6 pass; playlist_insert_items gave the first index: yes; ended ok")
check("a launch with no such trial", report.listops_summary(os.path.join(FIXTURES, "knobok.knob.r1.app.a1")),
      "no list-operations trial in this launch")

listops_same = report.listops_launch_of(label_report("listopssame")[0])
listops_diff_launches, listops_diff_text = label_report("listopsdiff")
listops_diff = report.listops_launch_of(listops_diff_launches)
check("the same record at other times and load: nothing differs", report.listops_compare(listops_same, listops_ok, "listopsok"), [])
check("every field that differs, this label's first", report.listops_compare(listops_diff, listops_ok, "listopsok"), [
    "step 6 undo: driven 0, 1 in listopsok",
    "step 6 undo: why not_first_responder, - in listopsok",
    "step 10 drag_build: drag promises 0, 4 in listopsok",
    "step 10 drag_build: drag urls 4, 0 in listopsok",
    "step 11 move: a_order 0123456789abcdef, b17e85afdb6c1fd0 in listopsok",
    "step 16 edited_move: console 0, 1 in listopsok",
    "step 16 edited_move: console none, [SimPlaylist] source changed during the drag; tracks copied, not moved in listopsok",
    "the trial's end: driven 32, 33 in listopsok",
    "the trial's end: not_driven 1, 0 in listopsok"])
check("and the other way round", report.listops_compare(listops_ok, listops_diff, "listopsdiff")[0], "step 6 undo: driven 1, 0 in listopsdiff")
shorter = report.Launch("x", "", 0, "", 0, FIXTURES)
shorter.trials, shorter.listops_steps = listops_ok.trials, listops_ok.listops_steps[:-1]
shorter.listops_drags, shorter.listops_console = listops_ok.listops_drags, listops_ok.listops_console
shorter.listops_entities = listops_ok.listops_entities
check("a step only one of them has", report.listops_compare(shorter, listops_ok, "listopsok"), ["step 32 cleanup: only in listopsok"])
check("a step the other hasn't", report.listops_compare(listops_ok, shorter, "shorter"), ["step 32 cleanup: not in shorter"])
diff_section = section_of(listops_diff_text, "## List operations")
check_true("a check that fails", "| %s | FAIL | 3 tracks dragged; A +3; the copy line: no |" % LISTOPS_CHECKS[0] in diff_section)
check_true("a step not driven says why", "| 6 | undo | not driven: not_first_responder |" in diff_section)
diff_flags = listops_diff_text.split("## Flags")[1]
check_true("flagged: the check", "list operations, listops r1 app: %s" % LISTOPS_CHECKS[0] in diff_flags)
check_true("flagged: the step not driven", "list operations, listops r1 app: not driven: undo: not_first_responder" in diff_flags)
check("its summary says what wasn't driven and what failed", report.listops_summary(os.path.join(FIXTURES, "listopsdiff.listops.r1.app.a1")),
      "33 steps, 32 driven, 1 not driven (undo: not_first_responder); checks 5 of 6 pass; playlist_insert_items gave the first index: yes; "
      "ended ok; failed: " + LISTOPS_CHECKS[0])

compared_text, _, compared = report.make_report_compared(FIXTURES, "listopsdiff", "listopsok")
check("the comparison for the report", (compared["base"], len(compared["differences"])), ("listopsok", 9))
compared_section = section_of(compared_text, "### Compared with listopsok")
check_true("its section lists them", "9 fields differ, each with this label's value first:" in compared_section and
           "- step 11 move: a_order 0123456789abcdef, b17e85afdb6c1fd0 in listopsok" in compared_section)
check_true("and a flag points there", "list operations: 9 fields differ from listopsok, under \"Compared with listopsok\"" in compared_text.split("## Flags")[1])
same_text, _, same_compared = report.make_report_compared(FIXTURES, "listopssame", "listopsok")
check_true("the same: said so", same_compared["differences"] == [] and
           "Every field of every step is the same as in listopsok: 33 steps, 7 drag starts, 3 console lines. Times aren't compared." in same_text)
check_true("and nothing flagged", "## Flags\n\nNone." in same_text)
check("a label with no such trial to compare with", report.make_report_compared(FIXTURES, "listopsok", "knobok")[2],
      {"base": "knobok", "differences": None, "why": "no list-operations trial under the label 'knobok'"})
check("nor under this one", report.make_report_compared(FIXTURES, "knobok", "listopsok")[2]["why"], "no list-operations trial under this label")
with tempfile.TemporaryDirectory() as folder:
    target = os.path.join(folder, "out.md")
    for arguments, code, first in (
            (["--label", "listopssame", "--compare", "listopsok"], 0, "List operations: the same as listopsok, field for field."),
            (["--label", "listopsdiff", "--compare", "listopsok"], 2, "List operations: 9 fields differ from listopsok:"),
            (["--label", "listopsok", "--compare", "nothing"], 1, "")):
        done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, FIXTURES, "--output", target] + arguments,
                              stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
        lines = done.stdout.splitlines()
        check("the command line: --compare, " + arguments[1], (done.returncode, lines[1] if len(lines) > 1 else ""), (code, first))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--listops-summary", os.path.join(FIXTURES, "listopsok.listops.r1.app.a1")],
                          stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    check("the command line: --listops-summary", (done.returncode, done.stdout.split(";")[0]), (0, "33 steps, 33 driven, 0 not driven"))

# BT3f. M5's answer rests on the read-back's own mark, never on the Move counting as driven, and the tabs check on C
# holding A's tracks in the records, never on its label. Each variant is listopsok's record with fields changed.
LISTOPS_M5 = "playlist_insert_items gave the first index it inserted at (M5's open question)"


def listops_variant(change):
    variant = report.Launch("x", "", 0, "", 0, FIXTURES)
    variant.trials, variant.listops_drags, variant.listops_console = listops_ok.trials, listops_ok.listops_drags, listops_ok.listops_console
    variant.listops_entities = listops_ok.listops_entities
    variant.listops_steps = [dict(fields) for fields in listops_ok.listops_steps]
    change({fields["name"]: fields for fields in variant.listops_steps})
    return variant


def listops_check(launch, what):
    return next(check[1:] for check in report.listops_checks(launch) if check[0] == what)


def no_readback_fields(steps):
    for fields in steps.values():
        fields.pop("readback_found", None)
        fields.pop("readback_missing", None)


check("the read-back found them: yes", listops_check(listops_ok, LISTOPS_M5),
      ("yes", "the read-back of the insert (move_readback) found the tracks where it said"))
check("it didn't: no", listops_check(listops_variant(lambda steps: steps["cross_move"].update(readback_found="0", readback_missing="1")), LISTOPS_M5),
      ("no", "the read-back of the insert (move_readback) didn't find them there: copied, not moved"))
check("the Move driven and no read-back in it, tabs_move's and removed_move's still there: not shown, not yes",
      listops_check(listops_variant(lambda steps: steps["cross_move"].update(readback_found="0")), LISTOPS_M5),
      ("not shown", "no read-back of the insert ran in cross_move"))
check("a record from before BT3f, no not-found line: not shown, where BT3 said yes",
      listops_check(listops_variant(no_readback_fields), LISTOPS_M5), ("not shown", "no read-back in the record: a build from before BT3f"))
check("the Move not driven: not shown",
      listops_check(listops_variant(lambda steps: steps["cross_move"].update(driven="0", why="drop_not_taken", readback_found="0")), LISTOPS_M5),
      ("not shown", "the cross-playlist Move wasn't driven"))
not_shown = listops_variant(lambda steps: steps["cross_move"].update(readback_found="0"))
check_true("not shown is no failure", not any("open question" in what for what in report.listops_failures(not_shown)))


def c_as_before_bt3f(steps):
    """C as BT3 left it: A's first tracks, not A's as they are by the tabs step."""
    for name in ("tabs_select", "tabs_capture", "tabs_move"):
        steps[name].update(c_count="40", c_order="600f5fd3d4d29d50")


TABS = LISTOPS_CHECKS[2]
check("C not holding A's tracks: the case isn't there, so it fails", listops_check(listops_variant(c_as_before_bt3f), TABS),
      ("FAIL", "C held A's tracks at the capture: no; 3 tracks dragged; A -3, B +3, C the same"))
check("A's order and C's must both match, at the capture",
      listops_check(listops_variant(lambda steps: steps["tabs_select"].update(c_order="0123456789abcdef")), TABS)[0], "FAIL")
check("and still after the tab move",
      listops_check(listops_variant(lambda steps: steps["tabs_capture"].update(c_count="46")), TABS)[0], "FAIL")
check("the case held, C lost tracks instead of A: fails",
      listops_check(listops_variant(lambda steps: steps["tabs_move"].update(a_count="47", a_order="cd48d00bb9851eed", c_count="44")), TABS),
      ("FAIL", "C held A's tracks at the capture: yes; 3 tracks dragged; A +0, B +3, C changed"))

# W10: each drag start's entity list on its own line, n the tracks dragged, each the capture's in order. --compare doesn't
# hold it, so a label from before W10 still compares field for field; its own check fails there.
ENTITIES = LISTOPS_CHECKS[5]


def entities_variant(change):
    """listopsok's record with its entity lines changed, by step: a line updated, or taken out."""
    variant = listops_variant(lambda steps: None)
    by_step = {int(fields["step"]): dict(fields) for fields in listops_ok.listops_entities}
    change(by_step)
    variant.listops_entities = list(by_step.values())
    return variant


before_w10 = entities_variant(lambda by_step: by_step.clear())
check("a label from before W10: no line, so it fails", listops_check(before_w10, ENTITIES),
      ("FAIL", "no drag_entities line: a probe build from before W10"))
check("and compares field for field with one that has them", report.listops_compare(before_w10, listops_ok, "listopsok"), [])
check("n short of the tracks dragged: fails, naming the first",
      listops_check(entities_variant(lambda by_step: by_step[13].update(n="2", same="2", captured="2")), ENTITIES),
      ("FAIL", "6 of 7 drag starts with n the tracks dragged, each the capture's in order; first off: step 13 option_copy, n 2 of 3 "
               "tracks, 2 the same"))
check("one out of place: fails", listops_check(entities_variant(lambda by_step: by_step[10].update(same="3")), ENTITIES)[0], "FAIL")
check("a drag start with no entity line: fails",
      listops_check(entities_variant(lambda by_step: by_step.pop(29)), ENTITIES)[1].split(";")[0],
      "6 of 7 drag starts with n the tracks dragged, each the capture's in order")
check_true("flagged with the rest", ENTITIES in report.listops_failures(before_w10))

# Where detection reads through the service, the rows about it say what they hold. A label from before has no such line.
_, drawn_text = label_report("drawn")
check_true("not on a label from before", "Detection reads through GroupDetectionService" not in drawn_text)
check_true("on one that shows it", "Detection reads through GroupDetectionService" in inflight_text)

# With no anchor, a first paint is held to where a list lands. From S18 on, as a label from before has no focus_index.
landing_launches, landing_text = label_report("landing")
landing = landing_launches[0].trials
check("the focus in view, centered", landing[0].first_at_landing, True)
check("no focus, at the top", landing[1].first_at_landing, True)
check("no focus, elsewhere: the outgoing offset", landing[2].first_at_landing, False)
check("a focus out of view", landing[3].first_at_landing, False)
check("nothing to go by: not judged", landing[4].first_at_landing, None)
check("those two are flagged", [len(t.flags) for t in landing], [0, 0, 1, 1, 0])
check("a label before S18 is judged by nothing, as a trial from before it has no field",
      [t.first_at_landing for l in by_name.values() for t in l.trials if t.first_at_landing is not None], [])
check_true("the row, in a table", "| First paint where it lands | - | - | 1 of 1 | 0 of 1 FLAG |" in landing_text)
check_true("and no such row with nothing to go by", "First paint where it lands" not in text)
check_true("and the flag", "the first paint isn't where that lands" in landing_text)

# What a window read, on main. A parallel query off main isn't one of its.
check("one query", (landing[0].metrics["sync_reads"], landing[0].metrics["sync_queries"]), (248, 1))
check("a step, and it's the sum", (landing[1].metrics["sync_reads"], landing[1].metrics["sync_queries"]), (312, 2))
check_true("the row", "| Sync detection: tracks read | - | - | 312 | 120 |" in landing_text)
check_true("and how many goes", "| Sync detection: queries | - | - | 2 | 1 |" in landing_text)
check_true("a label before query_called has none", "Sync detection: tracks read" not in text)
check("and what's read outside a sync_build isn't one",
      report.sync_reads([report.Event(1, "query_called", 259, 1, 0, 50)], 259), [])
check_true("the line that says what a miss is now", "A miss opens anchor-first here" in landing_text)
check_true("not on a label from before", "A miss opens anchor-first here" not in text)

# A miss against its target. 10k's first visit is under it, 50k's over, with a long group's four queries.
miss_launches, miss_text = label_report("miss")
check("three per fixture", len(miss_launches), 6)
miss_section = section_of(miss_text, "## A miss against its target")
check_true("a first visit under the target isn't judged anything but that",
           "| 50k | first visit | 3 |" in miss_section and "| 248 | 1 | 3 of 3 |" in miss_section)
check_true("one over it is", "| 10k | first visit | 3 |" in miss_section and "| 696 | 4 | 0 of 3 FLAG |" in miss_section)
check_true("a cold trial over it is shown and not judged", "| 10k | cold app | 3 |" in miss_section and "| 0 of 3 |" in miss_section)
check_true("the flag says what's owed", "a miss on 10k, first visit: 3 of 3 samples at or over the 100 ms target, a gap to explain" in miss_text)
check_true("and only that one", "a miss on 50k" not in miss_text)
check_true("with Grouped paint later where an estimated group is in view",
           [t for l in miss_launches for t in l.trials if t.fields.get("label") == "10k" and t.fields.get("visit") == "first"][0].metrics["grouped_paint"] > 300)
check_true("no such section on any other label", "A miss against its target" not in text)
check("a trial with no paint counts as over", report.miss_over_target(report.Trial(0)), True)

# OS-cold hit, N2's condition (X2): each sample's OS-cold launch on a fresh clone of a copy whose first visit saved its
# layout, then its app-cold launch on that clone. 10k's two samples hit, their first paints 90 and 110 against 60 app-cold,
# the layout file read in 10 ms against 2 and the draw in 30 and 50 against 10. The cached playlist's OS-cold launch
# missed, which is flagged and kept out of N2's line.
cold_hit_launches, cold_hit_text = label_report("coldhit")
check("a sample's first visit is in no number", sorted(l.name for l in cold_hit_launches), [
    "coldhit.10k-deep.r1.app.a1", "coldhit.10k-deep.r1.os.a1", "coldhit.10k-deep.r2.app.a1", "coldhit.10k-deep.r2.os.a1",
    "coldhit.cached-saved.r1.app.a1", "coldhit.cached-saved.r1.os.a1"])
check_true("nor an attempt left out", "Matrix: cold-hit. Launches used: 6. Attempts left out: 0." in cold_hit_text)
cold_hit_os = next(t for l in cold_hit_launches if l.name == "coldhit.10k-deep.r1.os.a1" for t in l.trials)
check("where a first paint went: the rebuild, draws outside it, other spans, and what no span covers",
      tuple(cold_hit_os.metrics[m] for m in ("pre_rebuild", "pre_draws", "pre_other", "unaccounted", "first_paint")),
      (19.0, 30.0, 3.0, 38.0, 90.0))
for launch in cold_hit_launches:
    for t in launch.trials:
        check_true("the parts add up to the first paint: " + launch.name,
                   abs(sum(t.metrics[m] for m in ("pre_rebuild", "pre_draws", "pre_other", "unaccounted"))
                       - t.metrics["first_paint"]) < 1e-6)
check("only a cold-hit label's trials have them", [m for l in launches for t in l.trials for m in t.metrics if m.startswith("pre_")], [])
cold_hit_10k = section_of(cold_hit_text, "### Cold hit: 10k, anchor deep")
cold_hit_cached = section_of(cold_hit_text, "### Cold hit: cached, anchor saved")
check_true("the section says what it's for",
           "N2 (V2_PLAN.md) is built only if OS-cold hit paint misses 100 ms" in section_of(cold_hit_text, "## OS-cold hit, N2's condition"))
check_true("a sample's two launches pair", "| Samples | 2 | 2 | 2 paired |" in cold_hit_10k)
check_true("hits, as labelled", "| Cache | hit 2 (label hit) | hit 2 (label hit) |  |" in cold_hit_10k)
check_true("one OS-cold first paint of two under 100 at the anchor", "| First paint at the anchor, under 100 | 1 of 2 | 2 of 2 |  |" in cold_hit_10k)
check_true("first paint, and the median of each sample's difference", "| First paint | 100.0 / 90.0 | 60.0 / 60.0 | +40.0 |" in cold_hit_10k)
check_true("grouped paint", "| Grouped paint | 100.0 / 90.0 | 60.0 / 60.0 | +40.0 |" in cold_hit_10k)
check_true("launch to loadView", "| Launch to loadView (p_starttime) | 410.0 / 400.0 | 300.0 / 300.0 | +110.0 |" in cold_hit_10k)
check_true("unaccounted", "| Unaccounted before first paint | 38.0 / 38.0 | 36.0 / 36.0 | +2.0 |" in cold_hit_10k)
check_true("the rebuild to the first paint", "| Rebuild, to the first paint | 19.0 / 19.0 | 11.0 / 11.0 | +8.0 |" in cold_hit_10k)
check_true("the cache read", "| Cache read | 14.0 / 14.0 | 6.0 / 6.0 | +8.0 |" in cold_hit_10k)
check_true("and its parts", "| Cache: file read | 10.0 / 10.0 | 2.0 / 2.0 | +8.0 |" in cold_hit_10k
           and "| Cache: parse | 2.0 / 2.0 | 2.0 / 2.0 | +0.0 |" in cold_hit_10k)
check_true("no sync read on a hit", "| Sync detection | - | - | - |" in cold_hit_10k)
check_true("draws", "| Draws, to the first paint | 40.0 / 30.0 | 10.0 / 10.0 | +30.0 |" in cold_hit_10k)
check_true("where OS-cold's time went beyond app-cold's, and what of it N2 touches",
           "10k, OS-cold beyond app-cold, the median of each sample's difference: first paint +40.0 ms. Draws +30.0:" in cold_hit_10k
           and "Rebuild +8.0, of which the cache read +8.0" in cold_hit_10k and "Unaccounted +2.0" in cold_hit_10k
           and "Launch to loadView +110.0" in cold_hit_10k)
check_true("a miss under the hit label is flagged", "| Cache | miss 1 (label hit) FLAG | hit 1 (label hit) |  |" in cold_hit_cached)
check_true("with its sync read", "| Sync detection | 60.2 / 60.2 | - | - |" in cold_hit_cached
           and "| Sync detection: tracks read | 254 | - |  |" in cold_hit_cached)
check_true("N2's line counts the hits only",
           "a first paint under 100 ms where the list lands in 1 of 2 OS-cold samples that hit, first paint median 10k 100.0. "
           "1 that didn't hit is left out" in cold_hit_cached)
cold_hit_flag_lines = cold_hit_text.split("## Flags")[1]
check_true("an OS-cold hit over 100 is flagged, as N2's condition",
           "N2's condition on 10k: 1 of 2 OS-cold hits had no first paint under 100 ms" in cold_hit_flag_lines)
check_true("not for the playlist whose OS-cold launch missed", "N2's condition on cached" not in cold_hit_flag_lines)
check_true("the miss is", "cached-saved r1 os, trial 0 (cold cached): cache miss, label hit" in cold_hit_flag_lines)
check_true("no such section on any other label", "OS-cold hit" not in text and "OS-cold hit" not in miss_text)
check("a trial with no paint isn't under", report.cold_hit_under(report.Trial(0)), False)

# D21: each correction's anchor drift, the largest by size in each cell, with the exit's 0.00 on both fixtures. The miss
# label's launches again, with anchor_drift after each correction: 10k's first visit drifted 1.50 px up at a correction
# that waited for the knob, and 50k's revisit had a correction whose track had no row after it.
drift_launches, drift_text = label_report("drift")
drift_10k, drift_50k = section_of(drift_text, "## 10k, anchor deep"), section_of(drift_text, "## 50k, anchor deep")
check_true("a row on each fixture", "| Anchor drift at a correction, px, largest (exit 0.00) | - | 0.00 | -1.50 FLAG | - |" in drift_10k)
check_true("0.00 where it held, and none with no correction", "| Anchor drift at a correction, px, largest (exit 0.00) | - | 0.00 | 0.00 | - |" in drift_50k)
drift_flags = drift_text.split("## Flags")[1]
check_true("a drift is flagged, with its correction and the knob",
           "50k-deep r1 app, trial 1 (switch 10k): the anchor moved -1.50 px at a window's correction, one that waited for the knob, where the exit is 0.00" in drift_flags)
check_true("and a track with no row after", "50k-deep r1 app, trial 2 (switch 50k): a correction's anchor track had no row after it: 1 of 1" in drift_flags)
check_true("one that held isn't", "trial 0 (cold" not in drift_flags)
check("the metric is signed, in px", [t.metrics.get("anchor_drift") for l in drift_launches for t in l.trials],
      [0.0, 0.0, None, 0.0, -1.5, None])
check_true("no row on a label from before", "Anchor drift" not in text and "Anchor drift" not in miss_text)
check("the largest by size keeps its sign", report.fmt_drift([0.0, 2.0, -3.25]), "-3.25 FLAG")
check("nothing is a dash", report.fmt_drift([]), "-")

# S21: a clean switch back says so in Completion, and reads 0 for the list's copy and for the background read, as
# neither ran. The cache span's word for the entry it found has a row of its own. A label from before has none
# of it, which the whole report above already holds to.
def revisit_launch(freshness, completion, extra=None, begin=0):
    launch = report.Launch("clean.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
    launch.main_thread = 259
    launch.done = {"volume_bookmarks": "1"}
    start = [(0, "switch_req", 259, 0, 0, 0), (1000000, "rebuild_b", 259, 0, 0, 0), (1100000, "cache_b", 259, 0, 0, 0),
             (1500000, "cache_e", 259, 1, freshness, 0), (1600000, "groups_complete", 259, completion, 0, 0),
             (1700000, "rebuild_e", 259, 0, 0, 0)]
    launch.events = [report.Event(*e) for e in start + old_draw(10000000, 0) + (extra or [])]
    launch.events.sort(key=lambda e: e.t)
    trial = report.Trial(0)
    trial.fields = {"kind": "switch", "label": "10k", "anchor": "none", "visit": "revisit", "expect": "hit"}
    trial.begin_t, trial.end_t = begin, 5000000000
    trial.end_fields = {"status": "settled", "active_ok": "1", "anchor_index": "-1"}
    launch.trials = [trial]
    report.analyse_launch(launch)
    return trial


def row_of(lines, title):
    return next((line for line in lines if line.startswith("| %s |" % title)), None)


clean = revisit_launch(1, 7)
# FX4: a switch during a build writes trial_begin and then waits for the builder's chunk; what lands in that wait isn't the
# switch's, and what lands after switch_req is.
waited = revisit_launch(1, 7, [(-20000000, "orphan_sweep", 259, 3, 0, 1)], begin=-50000000)
check("a sweep between trial_begin and switch_req doesn't perturb it", waited.perturbed, False)
swept = revisit_launch(1, 7, [(2000000, "orphan_sweep", 259, 3, 0, 1)], begin=-50000000)
check("one after switch_req does", swept.flags, ["perturbed: orphan_sweep 1"])
# Z8 (p8-design L8): the 1.6.x group cache sweep's mark, right after the orphan sweep's, perturbs a trial the same way.
v1_waited = revisit_launch(1, 7, [(-20000000, "v1_cache_sweep", 259, 4, 4, 1500)], begin=-50000000)
check("the 1.6.x cache sweep before switch_req doesn't", v1_waited.perturbed, False)
v1_swept = revisit_launch(1, 7, [(2000000, "v1_cache_sweep", 259, 4, 4, 1500)], begin=-50000000)
check("after it, it does", v1_swept.flags, ["perturbed: v1_cache_sweep 1"])
both_swept = revisit_launch(1, 7, [(2000000, "orphan_sweep", 259, 3, 0, 1), (2000100, "v1_cache_sweep", 259, 4, 4, 1500)],
                            begin=-50000000)
check("the two sweeps, each named", both_swept.flags, ["perturbed: orphan_sweep 1, v1_cache_sweep 1"])
v1_failed = revisit_launch(1, 7, [(2000000, "v1_cache_sweep", 259, -1, 0, 20)], begin=-50000000)
check("a failed list's mark too, as it took the store's time", v1_failed.flags, ["perturbed: v1_cache_sweep 1"])
check("a clean hit's completion", clean.completion, "clean")
check("its entry", clean.freshness, "clean")
check("no list copied", clean.metrics.get("handle_copy"), 0.0)
check("and no background read", clean.metrics.get("background_build"), 0.0)
check("nothing flagged", clean.flags, [])
validated_events = [(1200000, "val_handles_b", 259, 0, 0, 0), (1300000, "val_handles_e", 259, 0, 0, 0),
                    (3000000, "val_build_b", 400, 0, 0, 0), (9000000, "val_build_e", 400, 0, 0, 0)]
validated = revisit_launch(4, 3, validated_events)
check("one put at another epoch validates", validated.completion, "validate")
check("and says why", validated.freshness, "metadb moved")
check("with its copy", validated.metrics.get("handle_copy"), 0.1)
check("and its read", validated.metrics.get("background_build"), 6.0)
check("a word for each", [revisit_launch(b, 3).freshness for b in (2, 3)], ["file", "marked"])
check("and none in a label from before", revisit_launch(0, 3).freshness, None)
check_true("zeros only where it's clean", "handle_copy" not in revisit_launch(3, 3).metrics)
clean_rows = report.table_rows({"revisit": [clean, validated]})
check("the Completion row", row_of(clean_rows, "Completion"), "| Completion | - | - | - | clean 1, validate 1 |")
check("the Cache entry row", row_of(clean_rows, "Cache entry"), "| Cache entry | - | - | - | clean 1, metadb moved 1 |")
check("Handle copy, a clean 0 in the median", row_of(clean_rows, "Handle copy"), "| Handle copy | - | - | - | 0.1 / 0.0 |")
check("Background detection too", row_of(clean_rows, "Background detection"), "| Background detection | - | - | - | 3.0 / 0.0 |")
check("all clean reads 0", row_of(report.table_rows({"revisit": [clean]}), "Background detection"),
      "| Background detection | - | - | - | 0.0 / 0.0 |")
check("no Cache entry row with no word", row_of(report.table_rows({"revisit": [revisit_launch(0, 3)]}), "Cache entry"), None)
check_true("nor in a label from before", "| Cache entry |" not in text)

# The background builder (N1): what a pass came to, an open during a build, and a quit in one of its reads.
builder_launches, builder_text = label_report("builderok")
first_read = report.builder_summary(next(l for l in builder_launches if l.rep == 1))
check("a pass begins after loadView", first_read["start"], 11.5)
check("and ends", round(first_read["length"], 1), 5.5)
check("written, from the store's own marks", (first_read["written"], first_read["bytes"]), (2, 720000))
check("a write a file got to first isn't written", first_read["writes"]["a file there by then"], 1)
check("skipped, by reason", dict(first_read["skips"]), {"the active one": 1, "512 tracks or fewer": 1})
check("builds by outcome, a cancelled one tried again", dict(first_read["outcomes"]), {"queued": 3, "cancelled": 1})
check("tracks read, a cancelled build's part included", first_read["tracks"], 61056)
check("reading summed", round(first_read["read"], 3), 4270.0)
check("the builder thread's CPU summed", round(first_read["cpu"], 3), 1990.0)
check("waits and pauses", (first_read["waits"], first_read["paused"]), (1, 3000.0))
check("main thread: turns and answers", round(first_read["main"], 3), 11.5)
check("the largest", (first_read["largest"]["tracks"], first_read["largest"]["read"]), (50000, 3000.0))
check("bytes by build, matched to queued builds in order",
      [b["bytes"] for b in first_read["builds"]], [120000, 600000, None, 0])
check("why it ended", first_read["stop"], report.BUILD_DONE)
check_true("its section", "## Background builder" in builder_text)
check_true("a column per launch", "| Row | r1 os | r2 app |" in builder_text)
check_true("per track", "| Per track, us: reading / CPU | 69.9 / 32.6 | 21.7 / 15.0 |" in builder_text)
check_true("a row per build, largest first", "| 3 | 50000 | 3000.0 | 1500.0 | 0 | 0 | 7.00 | queued | 600000 |" in builder_text)
check_true("a cancelled build has no write", "| 4 | 800 | 20.0 | 10.0 | 0 | 0 | 1.00 | cancelled | - |" in builder_text)
check_true("nothing to flag", "## Flags\n\nNone." in builder_text)
check_true("in no timing table", "| Samples" not in builder_text)

bad_builder_launches, bad_builder_text = label_report("builderbad")
check("what's flagged", report.builder_flags(bad_builder_launches), [
    "builder r1 os: the builder trial ended timeout",
    "builder r1 os: the builder's pass didn't end",
    "builder r1 os: 1 builds failed, the host threw",
    "builder r1 os: 1 built files failed to write",
    "builder r1 os: 1 built files over the decode cap, not written, so read again at every launch",
    "builder r1 os: 1 built files read, then refused for the budget",
    "builder r2 app: the builder's pass ended early: the folder reached its budget"])
check("a refused write's bytes aren't written bytes", [b["bytes"] for b in report.builder_summary(
    next(l for l in bad_builder_launches if l.rep == 1))["builds"]], [0, None, 0, 0])
check_true("listed", "- builder r2 app: the builder's pass ended early: the folder reached its budget" in bad_builder_text)
check_true("a pass with nothing read has no largest build", "| Largest build: tracks, reading s, CPU s | 10000, 1.20, 0.45 | - |" in bad_builder_text)
check("no pass at all", report.builder_summary(sampled_launch()), None)

switch_launches, switch_text = label_report("bswitch")
sides = report.builder_switch_trials(switch_launches)["50k"]
check("a pair, by its anchor's label", (len(sides["build"]), len(sides["none"])), (1, 1))
check_true("one of the builder's reads begun before the trial counts", report.builder_reads_overlap(*sides["build"][0]))
check_true("it paused after the switch", report.builder_yielded(report.window_of(*sides["build"][0])))
check_true("its section", "## An open during a build" in switch_text)
check_true("a build reading", "| 50k | A build reading at the switch | 1 of 1 | - |" in switch_text)
check_true("a chunk of it out", "| 50k | A chunk of it out at the switch | 1 of 1 | - |" in switch_text)
check_true("a read out during the window's", "| 50k | One of its reads out during the window's read | 1 of 1 | - |" in switch_text)
check_true("first paint side by side", "| 50k | First paint | 12.0 / 12.0 | 11.0 / 11.0 |" in switch_text)
check_true("the verdict, under the tolerance", "50k: first paint 12.0 ms with a build running, 11.0 ms without, +1.0 ms." in switch_text)
check_true("each side in its own timing table", "## 50k, anchor deep-build" in switch_text and "## 50k, anchor deep (" in switch_text)
check("nothing flagged", report.builder_switch_flags(switch_launches), [])

bad_switch_launches, bad_switch_text = label_report("bswitchbad")
check("later by the tolerance or more, no build reading, and no chunk out at the switch", report.builder_switch_flags(bad_switch_launches), [
    "an open during a build, 50k: first paint 14.0 ms with a build running, 11.0 ms without, +3.0 ms",
    "an open during a build, 50k: 1 of 1 opens came with no build reading, so they don't show what this is for",
    "an open during a build, 50k: 1 of 1 opens came with no chunk of the build out at the switch, so they don't show "
    "an open beside a chunk"])
check_true("a read back before the window's isn't out during it", not report.builder_reads_overlap(
    *report.builder_switch_trials(bad_switch_launches)["50k"]["build"][0]))
check_true("no chunk out", "| 50k | A chunk of it out at the switch | 0 of 1 | - |" in bad_switch_text)
check_true("flagged in the section", "FLAG: 50k: first paint 14.0 ms with a build running" in bad_switch_text)
check_true("no read out beside the window's is said, not flagged (N1F)",
           "\n50k: 1 of 1 opens had none of the builder's reads out during the window's read, so they don't show whether the "
           "two wait on each other.\n" in bad_switch_text)

# N1F's 64-track chunk: out at the switch, its read back before the window's begins. That open began beside a chunk,
# which is what the comparison is for, so nothing is flagged, and the count says the two reads didn't meet.
short_launches, _ = label_report("bswitch")
short_launch, short_trial = report.builder_switch_trials(short_launches)["50k"]["build"][0]
window_read = next(e.t for e in report.window_of(short_launch, short_trial) if e.name == "sync_build_b")
for event in short_launch.events:
    if event.name == "query_returned" and event.b == report.QUERY_BUILDER:
        event.t = window_read - 100000
check_true("a chunk's read back before the window's isn't out during it", not report.builder_reads_overlap(short_launch, short_trial))
check("a chunk out at the switch with its read back first flags nothing", report.builder_switch_flags(short_launches), [])
short_text = "\n".join(report.builder_switch_lines(short_launches))
check_true("its chunk out at the switch", "| 50k | A chunk of it out at the switch | 1 of 1 | - |" in short_text)
check_true("and no read out during the window's", "| 50k | One of its reads out during the window's read | 0 of 1 | - |" in short_text)
check_true("said under the table", "\n50k: 1 of 1 opens had none of the builder's reads out during the window's read" in short_text)

builder_quit_launches, builder_quit_text = label_report("inflightbld")
builder_quit = report.inflight_result(builder_quit_launches[0].events)
check("a quit in one of the builder's reads", (builder_quit["overlap"], builder_quit["kind"]), (True, 2))
check("judged by the builder's reads, not a detection query out beside it", builder_quit["in_query_at_gate"], True)
check_true("its own heading", "## In-flight shutdown, the background builder" in builder_quit_text)
check_true("and words", "one of its queries, a queryMulti on its own thread" in builder_quit_text)
check_true("its row", "| 1 | yes | 7.0 | 0 | yes | 1.5 | 0 | clean |" in builder_quit_text)
check_true("its column, by the builder's read", "| In a read at the gate |" in builder_quit_text)
check_true("passed", "Pass on try 1:" in builder_quit_text)
check("a detection try's kind, from a folder with none on the mark", overlap_try["kind"], 1)
done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--inflight-verdict", os.path.join(FIXTURES, "inflightbld.inflight.r1.app.a1")],
                      stdout=subprocess.PIPE, universal_newlines=True)
check("its verdict", (done.returncode, done.stdout.strip()), (0, "overlap"))
# A detection quit doesn't count the builder's reads either.
mixed = report.inflight_result([report.Event(t, name, 1, a, b, 256) for t, name, a, b in (
    (1000000, "query_called", 6, 1), (2000000, "query_entered", 6, 1), (2500000, "query_called", 9, 2),
    (3000000, "quit_requested", 6, 1), (4000000, "query_returned", 6, 1), (5000000, "gate_closed", 0, 0))])
check("a builder read out at the gate isn't a detection query", mixed["in_query_at_gate"], False)
check_true("a detection try's column is still by its queries", "| In a query at the gate |" in inflight_text)
# The builder's query back before the gate closed, and its read still on, in the sleep after that chunk: an in-flight
# run's shape at 4ec0ce1, which the report called not in a query. Its own read marks say it was in a read.
read_quit_launches, read_quit_text = label_report("inflightbldread")
read_quit = report.inflight_result(read_quit_launches[0].events)
check("its query back by the gate, its read not", (read_quit["overlap"], read_quit["kind"], read_quit["in_query_at_gate"]),
      (True, 2, True))
check_true("its row", "| 1 | yes | 4.0 | 1 | yes | 146.7 | 0 | clean |" in read_quit_text)
check_true("passed", "Pass on try 1:" in read_quit_text)
check_true("with no word that the gate found it out of its read", "isn't shown by this try" not in read_quit_text)
# By its read marks alone: a read that ended before the gate isn't one at the gate, and one still on is, whatever its
# queries are doing then.
def builder_read_try(read_end, query_back):
    marks = [(1000000, "bld_read_b", 0, 0, 0), (1100000, "query_called", 4, 2, 64), (2000000, "query_entered", 4, 2, 64),
             (3000000, "quit_requested", 4, 2, 0), (query_back, "query_returned", 4, 2, 64), (read_end, "bld_read_e", 64, 0, 900),
             (5000000, "gate_closed", 0, 0, 0)]
    return report.inflight_result([report.Event(t, name, 400, a, b, c) for t, name, a, b, c in sorted(marks)])
check("a read that ended before the gate", builder_read_try(4000000, 3500000)["in_query_at_gate"], False)
check("a read on at the gate with its query back", builder_read_try(6000000, 3500000)["in_query_at_gate"], True)
check("and one on at the gate with its query out", builder_read_try(8000000, 7000000)["in_query_at_gate"], True)

# The screen per launch (X1). Three launches: two on the built-in screen at 120 fps, the second of them 15 ms later to its
# first draw, and one on an external screen at 60 fps. Each has both "# screen" lines and N3's "# first_draw" beside them.
screen_launches = {launch.name: launch for launch in report.load_launches(FIXTURES, "screens")[0]}
for launch in screen_launches.values():
    report.analyse_launch(launch)
built_in_launch = screen_launches["screens.10k-deep.r1.app.a1"]
check("a launch's screen, by its first draw's note", report.screen_label(built_in_launch),
      "Built-in Display, 1512 x 982 pt, 2x, 120 fps, built-in")
check("the note's fields", (built_in_launch.screen_notes["first_draw"]["occluded"], built_in_launch.screen_notes["start"]["window"]),
      ("0", "none"))
check("its refresh rate", report.screen_fps(screen_launches["screens.10k-deep.r2.app.a1"]), 60)
check("short, for a cell", report.screen_short(screen_launches["screens.10k-deep.r2.app.a1"]), "External Display 60 fps")
check("each trial knows its launch's", screen_launches["screens.10k-deep.r2.app.a1"].trials[0].screen, "External Display 60 fps")
check("the later one", screen_launches["screens.10k-deep.r3.app.a1"].trials[0].metrics["first_paint"], 125.0)
screen_text, screen_count = report.make_report(FIXTURES, "screens")
check("all three", screen_count, 3)
check_true("the refresh rate beside the load average",
           "Load average before a launch: 2.0 median, 2.0 highest. Refresh rate: 60 fps in 1 launch, 120 fps in 2 launches." in screen_text)
check_true("the screens seen, with how many launches each",
           "Screens, at each launch's first draw: Built-in Display, 1512 x 982 pt, 2x, 120 fps, built-in in 2 launches; External "
           "Display, 3008 x 1692 pt, 2x, 60 fps, external in 1 launch." in screen_text)
check_true("a table row says which sample was where", "| Screen | - | Built-in Display 120 fps (2); External Display 60 fps (1) | - | - |"
           in screen_text)
check_true("flagged, with why", "- this label's launches were at 2 refresh rates (60 fps in 1 launch, 120 fps in 2 launches): a draw "
           "waits for its screen's next refresh, so a 60 fps screen adds up to a frame, 16.7 ms, to every first paint" in screen_text)
check_true("the gap's table by screen, named", "### Built-in Display, 1512 x 982 pt, 2x, 120 fps, built-in" in screen_text)
check_true("an old label: not recorded, and no flag or row", "Refresh rate: not recorded." in text and
           "Screens: not recorded in 13 launches" in text and "| Screen |" not in text)
check_true("a label on one screen has no Screen row", "| Screen |" not in one_text)

def screen_launch(notes=None, first_draw=None):
    launch = report.Launch("screen.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
    launch.screen_notes = notes or {}
    launch.first_draw = first_draw or {}
    return launch

start_only = screen_launch({"start": {"when": "start", "window": "none", "name": "Built-in_Display", "builtin": "1",
                                      "scale": "2.00", "fps": "120", "w": "1512", "h": "982"}})
check("a launch with no first draw goes by the menu bar's screen at the start, and says so", report.screen_label(start_only),
      "Built-in Display, 1512 x 982 pt, 2x, 120 fps, built-in, the menu bar's at the plan's start, with no first draw")
check("a window on no screen at its first draw", report.screen_label(screen_launch({"first_draw": {"name": "none"}})), "No screen")
check("and no refresh rate for it", report.screen_fps(screen_launch({"first_draw": {"name": "none"}})), None)
check("the X1 note wins over N3's", report.screen_label(screen_launch(
    {"first_draw": {"name": "External_Display", "builtin": "0", "scale": "1.00", "fps": "60", "w": "2560", "h": "1440"}},
    {"screen": "1512x982", "scale": "2.00", "fps": "120", "builtin": "1"})), "External Display, 2560 x 1440 pt, 1x, 60 fps, external")
check("a name in another language keeps its letters", report.screen_short(screen_launch(
    {"first_draw": {"name": "Vestavěný_displej", "builtin": "1", "fps": "120"}})), "Vestavěný displej 120 fps")
nothing = screen_launch()
check("nothing to go by", (report.screen_label(nothing), report.screen_short(nothing), report.screen_fps(nothing)),
      ("Screen not recorded", "not recorded", None))
check("one recorded and one not: a flag that it isn't known", report.screen_flags([built_in_launch, nothing]),
      ["1 of 2 launches recorded no screen, so whether this label mixed screens isn't known"])
check("and the header says which", (report.refresh_text([built_in_launch, nothing]), report.screen_lines([built_in_launch, nothing])),
      ("Refresh rate: 120 fps in 1 launch, not recorded in 1 launch.",
       ["Screens, at each launch's first draw: Built-in Display, 1512 x 982 pt, 2x, 120 fps, built-in in 1 launch; not recorded in 1 launch."]))
check("none recorded: no flag", report.screen_flags([nothing, nothing]), [])
check("one screen: no flag, not mixed", (report.screen_flags([built_in_launch, screen_launches["screens.10k-deep.r3.app.a1"]]),
                                          report.screens_mixed([built_in_launch, screen_launches["screens.10k-deep.r3.app.a1"]])), ([], False))
other_name = screen_launch({"first_draw": {"name": "Other_Display", "builtin": "0", "scale": "2.00", "fps": "120", "w": "1512", "h": "982"}})
check("two screens at one refresh rate: flagged as screens", report.screen_flags([built_in_launch, other_name]),
      ["this label's launches were on 2 screens, and what comes before the first draw depends on the screen, so the medians mix "
       "them. The tables' Screen row says which samples were where"])
check("and mixed", report.screens_mixed([built_in_launch, other_name]), True)
check("a cell's screens, most first", report.screen_cell(screen_launches["screens.10k-deep.r1.app.a1"].trials +
                                                         screen_launches["screens.10k-deep.r2.app.a1"].trials +
                                                         screen_launches["screens.10k-deep.r3.app.a1"].trials),
      "Built-in Display 120 fps (2); External Display 60 fps (1)")
check("a launch with no first draw, on the same screen, isn't another screen",
      (report.screens_mixed([built_in_launch, start_only]), report.screen_flags([built_in_launch, start_only])), (False, []))
check_true("and the header still says which note it came from", "with no first draw in 1 launch" in
           report.screen_lines([built_in_launch, start_only])[0])

# The miss table has a Screen column on a label that mixed them (X1): the miss label again, its first launch on a 60 fps
# screen and the rest on the built-in one. That launch holds 10k's first cold trial and its first visit of 50k.
mixed_miss = report.load_launches(FIXTURES, "miss")[0]
for launch in mixed_miss:
    launch.screen_notes = {"first_draw": {"name": "Built-in_Display", "builtin": "1", "scale": "2.00", "fps": "120",
                                          "w": "1512", "h": "982"}}
mixed_miss[0].screen_notes = {"first_draw": {"name": "External_Display", "builtin": "0", "scale": "2.00", "fps": "60",
                                             "w": "3008", "h": "1692"}}
for launch in mixed_miss:
    report.analyse_launch(launch)
mixed_miss_lines = report.miss_lines(mixed_miss)


def miss_row(lines, target, column):
    return next((line for line in lines if line.startswith("| %s | %s |" % (target, column))), "")


check_true("a miss table on a label that mixed screens has a Screen column",
           any(line.startswith("| Target | Column |") and line.endswith("| Under 100 | Screen |") for line in mixed_miss_lines))
check_true("the 60 fps launch's cold trial is in its row's cell",
           miss_row(mixed_miss_lines, "10k", "cold app").endswith("| Built-in Display 120 fps (2); External Display 60 fps (1) |"))
check_true("and its first visit of the other",
           miss_row(mixed_miss_lines, "50k", "first visit").endswith("| Built-in Display 120 fps (2); External Display 60 fps (1) |"))
check_true("a row with none of it", miss_row(mixed_miss_lines, "10k", "first visit").endswith("| 0 of 3 FLAG | Built-in Display 120 fps (3) |"))
check_true("one screen, or none recorded: no column",
           not any(line.endswith(" Screen |") for line in report.miss_lines(label_report("miss")[0])))

# Which probe build a label ran, from the driver's --component on (X1). A label from before has no word.
def built_with(component):
    launch = report.Launch("built.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
    if component is not None:
        launch.done = {"component": component}
    return launch

archived = built_with("3d647e3330badf41d16b835cfec653da983bd259.component")
check("an archived build by its file's name", report.build_name(archived), "archived 3d647e3330badf41d16b835cfec653da983bd259.component")
check("the tree's", report.build_name(built_with("build")), "the tree's build/probe")
check("a label from before", (report.build_name(built_with(None)), report.build_lines([built_with(None)])), (None, []))
check("the header line", report.build_lines([archived, archived]),
      ["Probe build: archived 3d647e3330badf41d16b835cfec653da983bd259.component in 2 launches."])
check("one build: no flag", report.build_flags([archived, archived, built_with(None)]), [])
check("two: flagged", report.build_flags([archived, built_with("build")]),
      ["this label ran 2 probe builds, so its medians mix them: rerun it under one --component, or none"])
# A --reuse-run launch records what its copy's last reset noted, and unknown for a copy reset before resets noted it:
# never the tree's by default.
unknown = built_with("unknown")
check("a reused copy with no note", report.build_lines([unknown]),
      ["Probe build: an unknown build (a reused copy whose reset noted none) in 1 launch."])
check("beside a known one: flagged", len(report.build_flags([unknown, built_with("build")])), 1)
check_true("the old label says nothing of it", "Probe build" not in text)

# The panels trial: two panels stacked, a classic one and one with the shell's parameters typed, through its four steps.
# Every step settled; the drag of the shell panel's first column took its stored width 40 pt on, and the classic panel
# took the stored change too, so both bands are 40 pt less.
panels_launches, panels_text = label_report("panelsok")
panels_section = section_of(panels_text, "## Panels")
check("its lines", (len(panels_launches[0].panel_lines), [s.get("step") for s in panels_launches[0].panels_steps],
                    panels_launches[0].panels_resize.get("stored_after"), len(panels_launches[0].panels_pngs)),
      (8, ["glass0", "glass1", "header", "resize"], "160.00", 4))
check("a capture goes with the step before it", panels_launches[0].panels_pngs[1], ("glass1", {"status": "ok", "file": "panels-glass1.png", "w": "4112", "h": "2600"}))
check_true("in no timing table", "| Samples" not in panels_text)
check_true("the matrix", "Matrix: panels." in panels_text)
check_true("the columns, in the record's order",
           "| step | i | host | slot | chrome | bind | hidden | frame_px | fill | blur | header_hidden | header_accent | scroll_top | scroll_h | clip_w | content_w | band_pt | fill_index | stored_fill_w | alpha0_pct | bg_rgb | art_in_view | art_held | art_noart | art_unanswered | art_held_placeholder | draws | style |" in panels_section)
check_true("a row: the shell panel after the drag, from a probe with no style",
           "| resize | 1 | 1 | main | full | active | 0 | 0,1324,4112,1276 | 1 | 0 | 0 | 1 | 34.00 | 604.00 | 2056.00 | 2008.00 | 48.00 | -1 | -1 | 0.0 | 30,30,30 | 4 | 4 | 0 | 0 | 0 | 2 | - |" in panels_section)
# The scroll view under the header: the default header at glass0, the large one from the header step on.
check_true("the scroll view's top and height before the header step",
           "| glass0 | 0 | 0 | - | full | active | 0 | 0,56,4112,1260 | 1 | 0 | 0 | 0 | 28.00 | 602.00 | 2056.00 |" in panels_section)
check_true("the classic panel's own blur at glass1",
           "| glass1 | 0 | 0 | - | full | active | 0 | 0,56,4112,1260 | 0 | 1 |" in panels_section)
rows = [line for line in panels_section.splitlines() if line.startswith("| ") and not line.startswith("| step ")]
check("rows by step, then panel", [tuple(row.split(" | ")[0:2]) for row in rows],
      [("| glass0", "0"), ("| glass0", "1"), ("| glass1", "0"), ("| glass1", "1"), ("| header", "0"), ("| header", "1"),
       ("| resize", "0"), ("| resize", "1")])
check_true("how each step ended",
           "Steps: glass0 settled in 1,300 ms, glass1 settled in 1,450 ms, header settled in 1,720 ms, resize settled in 1,210 ms." in panels_section)
check_true("the drag", "Resize: panel 1, column 0, shown 120.00 to 160.00 pt, stored 120.00 to 160.00 (+40.00)." in panels_section)
check_true("the captures", "Window captures: 4 of 4 steps, panels-glass0.png, panels-glass1.png, panels-header.png, panels-resize.png" in panels_section)
check_true("no hold", "Held" not in panels_section)
check_true("nothing flagged, two panels included", "## Flags\n\nNone." in panels_text)
check("its summary", report.panels_summary(os.path.join(FIXTURES, "panelsok.panels.r1.app.a1")),
      "2 panels (0 host=0, 1 host=1); 4 of 4 steps settled; 4 window captures; resize: panel 1, column 0, shown 120.00 to "
      "160.00 pt, stored 120.00 to 160.00 (+40.00); ended ok")
check("a launch with no such trial", report.panels_summary(os.path.join(FIXTURES, "knobok.knob.r1.app.a1")),
      "no panels trial in this launch")
check_true("no such section elsewhere", "## Panels" not in knob_text and "## Panels" not in text)
two = report.Launch("two.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
two.events = [report.Event(1, "instantiate", 1, 0, 0, 0), report.Event(2, "instantiate", 1, 0, 0, 0)]
check_true("two panels outside the panels trial", "10k-deep r1 app: 2 panels, and draw records assume one" in report.build_report("x", [two], 0))

# What it flags: a step that ran out of time, a step with no lines, a capture that failed, and an end that isn't one.
bad = panels_launches[0]
bad.panels_steps[2] = dict(bad.panels_steps[2], settle="timeout", waited_ms="30000")
bad.panel_lines = [line for line in bad.panel_lines if line.get("step") != "glass1"]
bad.panels_pngs[3] = ("resize", {"status": "failed", "reason": "no_image"})
bad.panels_hold = {"window": "77", "s": "15"}
check("each failure", report.panels_failures(bad),
      ["step glass1 has no panel lines", "step header didn't settle in 30 s",
       "the window capture at step resize failed: no_image"])
bad_text = report.build_report("panelsok", [bad], 0)
check_true("flagged", "the panels trial, panels r1 app: step header didn't settle in 30 s" in bad_text.split("## Flags")[1])
check_true("and said in the steps", "header didn't settle, 30,000 ms" in bad_text)
check_true("the hold", "Held 15 s after the last step, window 77." in bad_text)
check_true("the captures left", "Window captures: 3 of 4 steps" in bad_text)
bad.panels_steps = bad.panels_steps[:3]
panels_trial_of_bad = report.panels_trial_of(bad)
panels_trial_of_bad.end_fields = {}
check("a step missing and no end", report.panels_failures(bad)[:2], ["the trial ended unfinished", "no step resize"])
for arguments, wanted in ((["--panels-summary", os.path.join(FIXTURES, "panelsok.panels.r1.app.a1")], 0),
                          (["--panels-summary", os.path.join(FIXTURES, "nothing-here")], 1)):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    check("the command line: " + arguments[0] + " " + arguments[1][-20:], (done.returncode, done.stdout.startswith("2 panels")), (wanted, wanted == 0))

# The styles trial (phase 6's exit): stylesok is a launch with a layout file whose header-style steps change the layout and
# nothing else; stylesbad's second step detected again, read, and left the view and its pixels elsewhere; stylesfirst is a
# first visit whose one detection job is the switch's.
STYLES_CHECKS = ("The list opened and settled before the first step",
                 "Every step applied its settings and settled",
                 "No step's change is outside kLayout",
                 "Every step after the first changed the layout",
                 "No step opened the list again or started a detection job",
                 "No step read a track",
                 "No step had a job, sync or dur_walk event",
                 "The first and last steps' renders are the same",
                 "The view came back to the same track and offset")
STYLES_FIRST_CHECK = "One detection job in the whole trial, the first visit's"
# The switch's, held to what a switch trial is held to, and what refreshes the list without opening it: every fixture passes
# these, and each fails on its own below.
STYLES_ACTIVE = "The plan's list was the active one at the end"
STYLES_ANCHOR = "The open landed at the seeded anchor"
STYLES_CACHE = "The switch's open was the cache case its plan says"
STYLES_REFRESH = "No edit or span read reached the list from the switch to the end"
STYLES_OPEN_CHECKS = (STYLES_ACTIVE, STYLES_ANCHOR, STYLES_CACHE, STYLES_REFRESH)
# The document's height, first step against last, in the scrollers' place (Y4 fix): a probe from before Y4, as stylesok,
# stylesbad and stylesfirst are, compared every byte and passes it with no doc_h.
STYLES_HEIGHT = "The first and last steps' documents are the same height"
STYLES_BEFORE_Y4 = "no doc_h on the steps' lines: a probe from before Y4, whose round trip compared every byte, the scrollers' too"
styles_launches, styles_text = label_report("stylesok")
styles_section = section_of(styles_text, "## Styles")
check("its lines", (styles_launches[0].styles_open.get("settle"), len(styles_launches[0].styles_steps),
                    [step for step, _ in styles_launches[0].styles_pngs]), ("ok", 3, ["0", "1", "2"]))
check_true("in no timing table", "| Samples" not in styles_text)
check_true("the matrix line", "Matrix: styles." in styles_text)
check_true("its heading", "### styles-10k r1 app: 10k, with a layout file" in styles_text)
for words in STYLES_CHECKS + STYLES_OPEN_CHECKS:
    check_true("passes: " + words, "| %s | pass |" % words in styles_text)
check_true("no first visit's check with a layout file", STYLES_FIRST_CHECK not in styles_text)
check_true("no check fails", "FAIL" not in styles_text)
check_true("nothing flagged", "## Flags\n\nNone." in styles_text)
check_true("what the classes rest on", "classes 0, 2, 2: a step that changes nothing proves nothing about a switch" in styles_text)
check_true("what rebuilds count", "rebuilds 0, 0, 0 (rebuild_b and job_compile_b marks)" in styles_text)
check_true("the open", "| The list opened and settled before the first step | pass | settled in 400 ms; 1 rebuilds, 0 jobs, 0 tracks read |" in styles_text)
check_true("the switch's list", "| %s | pass | active_ok 1 |" % STYLES_ACTIVE in styles_text)
check_true("where it landed", "| %s | pass | track 8000 at 0.00 px once it settled; the anchor track 8000 at 0.00 px, the plan's "
                              "seed: yes; at_anchor allows 1.0 px |" % STYLES_ANCHOR in styles_text)
check_true("its cache case", "| %s | pass | cache hit, label hit: a layout file |" % STYLES_CACHE in styles_text)
check_true("no refresh", "| %s | pass | no delta, delta_handles, span_sync or span_bg mark from the switch to the end |"
           % STYLES_REFRESH in styles_text)
check_true("the checks in order: the switch's after the open's, the refreshes after the steps' events, the height after the renders",
           [line.split(" | ")[0][2:] for line in styles_text.splitlines() if line.startswith("| ") and " | pass | " in line][:14] ==
           [STYLES_CHECKS[0], STYLES_ACTIVE, STYLES_ANCHOR, STYLES_CACHE] + list(STYLES_CHECKS[1:7]) + [STYLES_REFRESH] +
           [STYLES_CHECKS[7], STYLES_HEIGHT, STYLES_CHECKS[8]])
check_true("a probe from before Y4 has no heights, and its renders held them", "| %s | pass | %s |" % (STYLES_HEIGHT, STYLES_BEFORE_Y4)
           in styles_text)
check_true("the anchor", "track 8000 at 0.00 px at the first step, 8000 at 0.00 px at the last" in styles_text)
check_true("the renders", "Renders: 3 of 3 steps, styles-0-header0.png, styles-1-header2.png, styles-2-header0.png." in styles_text)
check_true("the steps' table",
           "| step | name | settle | classes | rebuilds | query_called | jobs | sync | dur_walk | apply ms | post to first draw ms | post to art settled ms | draws | top | offset | art_bucket | style |" in styles_text)
check_true("a step's row", "| 1 | header2 | ok | 2 | 0 | 0 | 0 | 0 | 0 | 0.245 | 4.10 | 212.50 | 3 | 8000 | 0.00 | 296 | 0 |" in styles_text)
check_true("a step that changed nothing has no draw time", "| 0 | header0 | ok | 0 | 0 | 0 | 0 | 0 | 0 | 0.000 | - | - | 0 | 8000 | 0.00 | 308 | 0 |" in styles_text)
check("its verdict", report.styles_verdict(os.path.join(FIXTURES, "stylesok.styles-10k.r1.app.a1")), "pass")
check("a launch with no such trial", report.styles_verdict(os.path.join(FIXTURES, "knobok.knob.r1.app.a1")),
      "fail: no styles trial in this launch")
check_true("no such section elsewhere", "## Styles" not in knob_text and "## Styles" not in text)

styles_bad_launches, styles_bad_text = label_report("stylesbad")
for words in STYLES_CHECKS[:2] + STYLES_OPEN_CHECKS + (STYLES_HEIGHT,):
    check_true("still passes: " + words, "| %s | pass |" % words in styles_bad_text)
for words in STYLES_CHECKS[2:]:
    check_true("fails: " + words, "| %s | FAIL |" % words in styles_bad_text)
check_true("what the fail rests on: kGrouping", "classes 2, 6, 2" in styles_bad_text)
check_true("the redetect's rebuild and job", "rebuilds 0, 2, 0 (rebuild_b and job_compile_b marks)" in styles_bad_text)
check_true("its reads", "query_called 0, 2, 0" in styles_bad_text)
check_true("detection's events", "jobs 0, 1, 0; sync 0, 7, 0; dur_walk 0, 1, 0" in styles_bad_text)
check_true("the pixels, from a probe with no counts", "byte for byte outside the scrollers: no; - px differ outside them, - inside; 3 of 3 steps rendered" in styles_bad_text)
check_true("the view", "track 40000 at 0.00 px at the first step, 40001 at -3.00 px at the last" in styles_bad_text)
check_true("flagged", "the styles trial, styles-50k r1 app: No step opened the list again or started a detection job" in
           styles_bad_text.split("## Flags")[1])
check("the verdict names what failed", report.styles_verdict(os.path.join(FIXTURES, "stylesbad.styles-50k.r1.app.a1")),
      "fail: No step's change is outside kLayout; Every step after the first changed the layout; No step opened the list "
      "again or started a detection job; No step read a track; No step had a job, sync or dur_walk event; The first and last "
      "steps' renders are the same; The view came back to the same track and offset")
check_true("a step's kGrouping opens the list again, which is no edit's refresh",
           "| %s | pass | no delta, delta_handles, span_sync or span_bg mark" % STYLES_REFRESH in styles_bad_text)

styles_first_launches, styles_first_text = label_report("stylesfirst")
check_true("a first visit's heading", "### first-50k r1 app: 50k, first visit" in styles_first_text)
check_true("its one job", "| %s | pass | 1 job_compile marks from the switch to the end |" % STYLES_FIRST_CHECK in styles_first_text)
check_true("its miss", "| %s | pass | cache miss, label miss: a first visit, with no layout file |" % STYLES_CACHE in styles_first_text)
check_true("and its open's reads are the open's, not a step's",
           "settled in 700 ms; 2 rebuilds, 1 jobs, 2 tracks read" in styles_first_text and "FAIL" not in styles_first_text)
check("a first visit's verdict", report.styles_verdict(os.path.join(FIXTURES, "stylesfirst.first-50k.r1.app.a1")), "pass")

# Y4's steps: List's header styles, then Rows with light headers and with none, then List. Rows hides the column header, so
# its scroll view is taller and the track lands 28 pt below the top; in none Rows' capture names the track above. The
# first and last renders differ only in the vertical scroller's rect, where an overlay knob's fade is AppKit's (D187):
# the probe left it out, 711 px there and none outside, and the round trip holds. Each step's line has the document's
# height and the clip's (Y4 fix), List's the same at both ends.
styles_rows_launches, styles_rows_text = label_report("stylesrows")
check("its steps", [step.get("name") for step in styles_rows_launches[0].styles_steps],
      ["list", "header2", "header0", "rows-light", "rows-none", "list"])
for words in STYLES_CHECKS + STYLES_OPEN_CHECKS + (STYLES_HEIGHT,):
    check_true("Rows passes: " + words, "| %s | pass |" % words in styles_rows_text)
check_true("Rows: every step after the first changed the layout", "classes 0, 2, 2, 2, 2, 2" in styles_rows_text)
check_true("Rows: the style each step's view took", "| 3 | rows-light | ok | 2 | 0 | 0 | 0 | 0 | 0 | 0.910 | 5.10 | 5.10 | 1 | 40000 | -28.00 | 308 | 1 |" in styles_rows_text)
check_true("Rows: none names the track above", "| 4 | rows-none | ok | 2 | 0 | 0 | 0 | 0 | 0 | 0.880 | 4.70 | 4.70 | 1 | 39999 | 20.00 | 308 | 1 |" in styles_rows_text)
check_true("only the scroller differs: the same",
           "| The first and last steps' renders are the same | pass | byte for byte outside the scrollers: yes; 0 px differ "
           "outside them, 711 inside; 6 of 6 steps rendered |" in styles_rows_text)
check_true("only the scroller differs and the heights match: the same height",
           "| %s | pass | the view's document 1218344.00 pt tall at the first step, 1218344.00 at the last; the clip 772.00 and "
           "772.00: 0.00 pt apart, 0.5 allowed |" % STYLES_HEIGHT in styles_rows_text)
check_true("the report says what replaced the scrollers", "In the knob's place, the view's document height (doc_h on each "
           "step's line, beside the clip's clip_h) is held from the first step to the last, within 0.5 pt." in styles_rows_text)
check_true("List at both ends, the same track and offset", "track 40000 at 0.00 px at the first step, 40000 at 0.00 px at the last" in styles_rows_text)
check("its verdict", report.styles_verdict(os.path.join(FIXTURES, "stylesrows.styles-50k.r1.app.a1")), "pass")


def styles_failing(name, change):
    """The failures of a fixture's launch after change(launch, its styles trial) has altered what was read."""
    launches_of, _ = report.load_launches(FIXTURES, name.split(".")[0])
    launch = next(l for l in launches_of if l.name == name)
    change(launch, report.styles_trial_of(launch))
    return report.styles_failures(launch)


OK_STYLES = "stylesok.styles-10k.r1.app.a1"
FIRST_STYLES = "stylesfirst.first-50k.r1.app.a1"


def set_step(index, field, value):
    def change(launch, trial):
        launch.styles_steps[index][field] = value
    return change


def set_end(field, value):
    def change(launch, trial):
        trial.end_fields[field] = value
    return change


# The round trip of Y4's Rows steps, against stylesrows: the probe's counts decide it, and a 1 against them isn't taken.
ROWS_STYLES = "stylesrows.styles-50k.r1.app.a1"
check("a content pixel differs: not the same",
      styles_failing(ROWS_STYLES, lambda launch, trial: trial.end_fields.update(round_trip_equal="0", round_trip_diff_px="1")),
      ["The first and last steps' renders are the same"])
check("a 1 against a count outside the scrollers isn't taken",
      styles_failing(ROWS_STYLES, set_end("round_trip_diff_px", "1")), ["The first and last steps' renders are the same"])
check("nor with nothing compared", styles_failing(ROWS_STYLES, set_end("round_trip_diff_px", "-")),
      ["The first and last steps' renders are the same"])
check("the scroller's own count is for the record", styles_failing(ROWS_STYLES, set_end("round_trip_scroller_diff_px", "90000")), [])
check("Rows back in List on another track", styles_failing(ROWS_STYLES, set_end("anchor_back", "0")),
      ["The view came back to the same track and offset"])


def styles_height_evidence(name, change):
    """What the height check of a fixture's launch rests on after change(launch, its styles trial)."""
    launches_of, _ = report.load_launches(FIXTURES, name.split(".")[0])
    launch = next(l for l in launches_of if l.name == name)
    change(launch, report.styles_trial_of(launch))
    return next(evidence for what, _, evidence in report.styles_checks(launch) if what == STYLES_HEIGHT)


# The document's height in the scrollers' place (Y4 fix): the scroller's pixels alone differing is no failure while the
# heights match, and a height off by more than 0.5 pt is one, whatever the pixels.
check("only the scroller's pixels differ, the heights the same: passes",
      styles_failing(ROWS_STYLES, set_end("round_trip_scroller_diff_px", "90000")), [])
check("within 0.5 pt: the same", styles_failing(ROWS_STYLES, set_step(5, "doc_h", "1218344.50")), [])
check("a row taller at the end: not the same", styles_failing(ROWS_STYLES, set_step(5, "doc_h", "1218366.00")), [STYLES_HEIGHT])
check("and says by how much", styles_height_evidence(ROWS_STYLES, set_step(5, "doc_h", "1218366.00")),
      "the view's document 1218344.00 pt tall at the first step, 1218366.00 at the last; the clip 772.00 and 772.00: 22.00 pt "
      "apart, 0.5 allowed")
check("just over 0.5 pt: not the same", styles_failing(ROWS_STYLES, set_step(0, "doc_h", "1218343.49")), [STYLES_HEIGHT])
check("the pixels the same don't stand for the height", styles_failing(ROWS_STYLES, lambda launch, trial: (
    launch.styles_steps[5].update(doc_h="1218322.00"), trial.end_fields.update(round_trip_scroller_diff_px="0"))),
      [STYLES_HEIGHT])
check("a height not recorded", styles_failing(ROWS_STYLES, set_step(5, "doc_h", "-")), [STYLES_HEIGHT])
check("and said so", styles_height_evidence(ROWS_STYLES, set_step(5, "doc_h", "-")).endswith(": a height not recorded"), True)
check("the last step's line without it", styles_failing(ROWS_STYLES, lambda launch, trial: launch.styles_steps[5].pop("doc_h")),
      [STYLES_HEIGHT])
check("the last step missing: nothing to compare", styles_height_evidence(ROWS_STYLES, lambda launch, trial: (
    launch.styles_steps.pop())).endswith(": 5 of 6 steps ran, so the last isn't there to compare"), True)
NO_HEIGHTS = lambda launch, trial: [step.pop("doc_h") for step in launch.styles_steps]
check("a probe from Y4 until its fix, the scrollers left out and no height: nothing held it",
      (styles_failing(ROWS_STYLES, NO_HEIGHTS), styles_height_evidence(ROWS_STYLES, NO_HEIGHTS)),
      ([STYLES_HEIGHT], "no doc_h on the steps' lines, and the round trip left the scrollers out: nothing held the document's "
                        "height"))
with tempfile.TemporaryDirectory() as folder:
    # The driver's verdict on a copy whose last step's document is a row taller.
    copied = os.path.join(folder, ROWS_STYLES)
    shutil.copytree(os.path.join(FIXTURES, ROWS_STYLES), copied)
    events_file = report.events_path(copied)
    with open(events_file, encoding="utf-8") as f:
        event_lines = f.readlines()
    with open(events_file, "w", encoding="utf-8") as f:
        f.writelines(line.replace("doc_h=1218344.00", "doc_h=1218366.00") if "step=5 name=list" in line else line
                     for line in event_lines)
    check("the verdict on a copy a row taller at the end names the height",
          report.styles_verdict(copied), "fail: " + STYLES_HEIGHT)


check("each rule on its own: kGrouping", styles_failing(OK_STYLES, set_step(1, "classes", "4")),
      ["No step's change is outside kLayout", "Every step after the first changed the layout"])
check("kAppearance with kLayout is outside it too", styles_failing(OK_STYLES, set_step(2, "classes", "3")),
      ["No step's change is outside kLayout", "Every step after the first changed the layout"])
check("the first step may find its settings there, as stylesok's does, but may not go outside",
      styles_failing(OK_STYLES, set_step(0, "classes", "1")), ["No step's change is outside kLayout"])
check("a later step that changed nothing", styles_failing(OK_STYLES, set_step(1, "classes", "0")),
      ["Every step after the first changed the layout"])
check("a rebuild", styles_failing(OK_STYLES, set_step(2, "rebuilds", "1")), ["No step opened the list again or started a detection job"])
check("a read", styles_failing(OK_STYLES, set_step(1, "query_called", "254")), ["No step read a track"])
for field in ("jobs", "sync", "dur_walk"):
    check("a %s event" % field, styles_failing(OK_STYLES, set_step(1, field, "1")), ["No step had a job, sync or dur_walk event"])
check("renders that differ", styles_failing(OK_STYLES, set_end("round_trip_equal", "0")),
      ["The first and last steps' renders are the same"])
check("an anchor not back", styles_failing(OK_STYLES, set_end("anchor_back", "0")),
      ["The view came back to the same track and offset"])
check("a step that ran out of time", styles_failing(OK_STYLES, lambda launch, trial: (
    launch.styles_steps[1].update(settle="timeout"), trial.end_fields.update(status="timeout"))),
      ["the trial ended timeout", "Every step applied its settings and settled"])
check("a step missing", styles_failing(OK_STYLES, lambda launch, trial: launch.styles_steps.pop()),
      ["Every step applied its settings and settled"])
check("an open that didn't settle", styles_failing(OK_STYLES, lambda launch, trial: (
    launch.styles_open.update(settle="timeout"), trial.end_fields.update(status="open_timeout"), launch.styles_steps.clear())),
      ["the trial ended open_timeout", "The list opened and settled before the first step",
       "Every step applied its settings and settled", "No step's change is outside kLayout",
       "Every step after the first changed the layout", "No step opened the list again or started a detection job",
       "No step read a track", "No step had a job, sync or dur_walk event"])
check("a first visit with no job", styles_failing(FIRST_STYLES, set_end("jobs", "0")), [STYLES_FIRST_CHECK])
check("or a second one", styles_failing(FIRST_STYLES, set_end("jobs", "2")), [STYLES_FIRST_CHECK])
check("with a layout file, the open's jobs aren't held to one", styles_failing(OK_STYLES, set_end("jobs", "2")), [])

# The switch: active_ok, which the driver's check_trials holds only a switch trial to; the seeded anchor, by the timing
# trials' rule (at_anchor: the same track, within ANCHOR_TOLERANCE_PX); and the cache case the plan says.
check("another list active at the end", styles_failing(OK_STYLES, set_end("active_ok", "0")), [STYLES_ACTIVE])
check("a seed that wasn't the panel's anchor", styles_failing(OK_STYLES, set_end("anchor_ok", "0")), [STYLES_ANCHOR])
check("no anchor known", styles_failing(OK_STYLES, set_end("anchor_index", "-2")), [STYLES_ANCHOR])
check("an open a track off it", styles_failing(OK_STYLES, lambda launch, trial: launch.styles_open.update(top_index="8001")),
      [STYLES_ANCHOR])
check("an open more than a point off its offset", styles_failing(OK_STYLES, lambda launch, trial: launch.styles_open.update(top_offset="-1.50")),
      [STYLES_ANCHOR])
check("and within one, as a timed trial's paint may be", styles_failing(OK_STYLES, lambda launch, trial: launch.styles_open.update(top_offset="0.75")), [])
check("the rule is the timed trials' own", (report.at_anchor(8000, 1.0, 8000, 0.0), report.at_anchor(8000, 1.01, 8000, 0.0),
                                            report.at_anchor(7999, 0.0, 8000, 0.0)), (True, False, False))


def set_switch_cache(a):
    """The switch's cache_e with a in place of its own, or with a None none: the quiet trial's before it stays."""
    def change(launch, trial):
        switch_t = next(e.t for e in launch.events if e.name == "switch_req")
        cache = next(e for e in launch.events if e.name == "cache_e" and e.t > switch_t)
        if a is None:
            launch.events.remove(cache)
        else:
            cache.a = a
    return change


check("a miss where the plan says hit", styles_failing(OK_STYLES, set_switch_cache(0)), [STYLES_CACHE])
check("a hit on a first visit, with its one job: the job rule alone would pass it",
      styles_failing(FIRST_STYLES, set_switch_cache(1)), [STYLES_CACHE])
check("no cache span after the switch: the quiet trial's doesn't count", styles_failing(OK_STYLES, set_switch_cache(None)),
      [STYLES_CACHE])
check("a plan with no hit or miss to hold it to", styles_failing(OK_STYLES, lambda launch, trial: trial.fields.update(expect="any")),
      [STYLES_CACHE])
cache_bad, _ = report.load_launches(FIXTURES, "stylesok")
set_switch_cache(0)(cache_bad[0], None)
check("what the cache check rests on", next(e for w, p, e in report.styles_checks(cache_bad[0]) if w == STYLES_CACHE),
      "cache miss, label hit: a layout file")


def refreshed(marks, before_switch=False):
    """marks, (name, a) each, put in the events between the first and second steps, or in the quiet trial before the switch."""
    def change(launch, trial):
        at = 1000850000 if before_switch else 3500000000
        for offset, (name, a) in enumerate(marks):
            launch.events.append(report.Event(at + offset * 1000, name, 259, a, 0, 0))
        launch.events.sort(key=lambda e: e.t)
    return change


EDIT_INLINE = [("delta_b", 0), ("delta_plan_b", 0), ("delta_plan_e", 3), ("delta_handles_b", 0), ("delta_handles_e", 1),
               ("span_sync_b", 0), ("span_sync_e", 12), ("delta_store_b", 0), ("delta_store_e", 0), ("delta_finish_b", 0),
               ("delta_finish_e", 0), ("delta_e", 4)]
check("an edit's span read on main: no rebuild_b and no job_compile_b, so only the refresh check sees it",
      styles_failing(OK_STYLES, refreshed(EDIT_INLINE)), [STYLES_REFRESH])
for name, path in (("window moved", 3), ("span after its lookup", 6), ("flat rows", 7), ("nothing to do", 2)):
    check("an edit, %s" % name, styles_failing(OK_STYLES, refreshed([("delta_b", 0), ("delta_e", path)])), [STYLES_REFRESH])
check("a lookup's span on main, with no delta", styles_failing(OK_STYLES, refreshed([("span_sync_b", 0), ("span_sync_e", 9)])),
      [STYLES_REFRESH])

# Y10's steps: Grid at medium tiles, the panel 200 pt narrower and back, large tiles, Rows, small tiles, then List. A width
# step posts no settings: Grid's column count changes, the anchor's tile row stays put, nothing applies or derives. Each
# step's view is held to the style its settings asked for, and the Grid steps' art is listed.
GRID_STYLES = "stylesgrid.styles-50k.r1.app.a1"
STYLES_DREW = "Every step drew in the style its settings asked for"
WIDTH_COLUMNS = "Each width step changed Grid's column count"
WIDTH_ANCHOR = "Each width step kept its anchor's tile row where it was"
WIDTH_QUIET = "No width step applied settings, derived the rows or opened the list"
STYLES_SETTLED = "Every step applied its settings and settled"
styles_grid_launches, styles_grid_text = label_report("stylesgrid")
check("its steps", [(step.get("name"), step.get("kind")) for step in styles_grid_launches[0].styles_steps],
      [("list", "settings"), ("header2", "settings"), ("header0", "settings"), ("rows-light", "settings"),
       ("rows-none", "settings"), ("list", "settings"), ("grid-m", "settings"), ("grid-m-narrower", "width"),
       ("grid-m-wider", "width"), ("grid-l", "settings"), ("rows-light", "settings"), ("grid-s", "settings"),
       ("list", "settings")])
for words in STYLES_CHECKS + STYLES_OPEN_CHECKS + (STYLES_HEIGHT, STYLES_DREW, WIDTH_COLUMNS, WIDTH_ANCHOR, WIDTH_QUIET):
    check_true("Grid passes: " + words, "| %s | pass |" % words in styles_grid_text)
check_true("Grid: no check fails, nothing flagged", "FAIL" not in styles_grid_text and "## Flags\n\nNone." in styles_grid_text)
check("Grid: its verdict", report.styles_verdict(os.path.join(FIXTURES, GRID_STYLES)), "pass")
check_true("the width steps post no settings",
           "| %s | pass | 13 of 13 steps settled, 11 with their settings_applied; 2 width steps, which post no settings; the "
           "trial ended ok |" % STYLES_SETTLED in styles_grid_text)
check_true("and change no class, which the layout check leaves to theirs",
           "classes 0, 2, 2, 2, 2, 2, 2, 0, 0, 2, 2, 2, 2: a step that changes nothing proves nothing about a switch; the first "
           "may find its settings already there; a width step changes no setting, and its own check holds it to no class"
           in styles_grid_text)
check_true("what the columns rest on",
           "| %s | pass | grid-m-narrower (-200.00 pt): 5 to 4 columns, the clip 1013.00 to 813.00 pt; grid-m-wider (200.00 pt): "
           "4 to 5 columns, the clip 813.00 to 1013.00 pt: a width across a column threshold is what moves the tile rows |"
           % WIDTH_COLUMNS in styles_grid_text)
check_true("what the anchor rests on",
           "| %s | pass | grid-m-narrower (-200.00 pt): track 40000's item 28.00 pt from the top before, 28.00 after; "
           "grid-m-wider (200.00 pt): track 40000's item 28.00 pt from the top before, 28.00 after; 1.0 pt allowed |"
           % WIDTH_ANCHOR in styles_grid_text)
check_true("what the quiet rests on",
           "| %s | pass | classes 0, 0; settings_applied 0, 0; apply spans 0, 0; rebuilds 0, 0: Grid takes a width inside the "
           "view (D176) |" % WIDTH_QUIET in styles_grid_text)
check_true("what the styles rest on",
           "| %s | pass | asked 0, 0, 0, 1, 1, 0, 2, 2, 2, 2, 1, 2, 0; drew 0, 0, 0, 1, 1, 0, 2, 2, 2, 2, 1, 2, 0 |" % STYLES_DREW
           in styles_grid_text)
check_true("the Grid table", "| step | name | columns | tiles in view | tiles wanted | art px | wanted MiB | post to art settled ms |"
           in styles_grid_text)
check_true("a Grid step's art", "| 6 | grid-m | 5 | 25 | 45 | 320 | 17.6 | 212.40 |" in styles_grid_text)
check_true("large tiles: 32 x 400^2 x 4", "| 9 | grid-l | 4 | 16 | 32 | 400 | 19.5 | 236.10 |" in styles_grid_text)
check_true("small tiles: 63 x 240^2 x 4", "| 11 | grid-s | 7 | 35 | 63 | 240 | 13.8 | 198.60 |" in styles_grid_text)
check_true("no Grid row for List or Rows", "| 10 | rows-light | 0 |" not in styles_grid_text and "| 12 | list | 0 |" not in styles_grid_text)
check_true("the wanted bytes against the cap", "Wanted bytes: at most 19.5 MiB, within the 48.0 MiB cap." in styles_grid_text)
check_true("the covers in view after each switch, width steps aside",
           "Covers in view after a switch to or within Grid: 212.40, 236.10, 198.60 ms, post to art settled." in styles_grid_text)
check_true("the width table",
           "| 7 | grid-m-narrower | -200.00 | 1013.00 to 813.00 | 5 to 4 | 40000 | 28.00 | 28.00 | 0 | 0 | 0 |" in styles_grid_text)
check_true("a launch with no Grid step has no Grid or width lines",
           "Grid (Y10)" not in styles_rows_text and "Width steps (Y10)" not in styles_rows_text and WIDTH_COLUMNS not in styles_rows_text)
check_true("a probe from before Y10 asked for no style, and passes",
           "| %s | pass | no asked_style on the steps' lines: a probe from before Y10 |" % STYLES_DREW in styles_rows_text)


def width_step(field, value, index=7):
    """A change to a width step's line: grid-m-narrower's (7) unless another."""
    return set_step(index, field, value)


check("a width that left the columns as they were", styles_failing(GRID_STYLES, width_step("columns", "5")), [WIDTH_COLUMNS])
check("a width step outside Grid has no columns", styles_failing(GRID_STYLES, lambda launch, trial: (
    launch.styles_steps[8].update(columns_before="0", columns="0"))), [WIDTH_COLUMNS])
check("the other width step alone", styles_failing(GRID_STYLES, width_step("columns", "4", 8)), [WIDTH_COLUMNS])
check("an anchor 1.5 pt off", styles_failing(GRID_STYLES, width_step("anchor_y_after", "29.50")), [WIDTH_ANCHOR])
check("and within 1 pt, held", styles_failing(GRID_STYLES, width_step("anchor_y_after", "27.00")), [])
check("an anchor not recorded", styles_failing(GRID_STYLES, width_step("anchor_y_after", "-")), [WIDTH_ANCHOR])
check("no anchor to hold", styles_failing(GRID_STYLES, width_step("anchor_index", "-1")), [WIDTH_ANCHOR])
check("a width step's settings_applied", styles_failing(GRID_STYLES, width_step("applied", "1")), [WIDTH_QUIET])
check("a width step's derive", styles_failing(GRID_STYLES, width_step("applies", "1")), [WIDTH_QUIET])
check("a width step's class", styles_failing(GRID_STYLES, width_step("classes", "2")), [WIDTH_QUIET])
check("a width step's rebuild, which the step check sees too", styles_failing(GRID_STYLES, width_step("rebuilds", "1")),
      ["No step opened the list again or started a detection job", WIDTH_QUIET])
check("a width step that ran out of time", styles_failing(GRID_STYLES, lambda launch, trial: (
    launch.styles_steps[8].update(settle="timeout"), trial.end_fields.update(status="timeout"))),
      ["the trial ended timeout", STYLES_SETTLED])
check("a settings step with no settings_applied still fails", styles_failing(GRID_STYLES, set_step(9, "applied", "0")),
      [STYLES_SETTLED])
check("a settings step after the first that changed nothing still fails", styles_failing(GRID_STYLES, set_step(9, "classes", "0")),
      ["Every step after the first changed the layout"])
check("a Grid step drawn in List", styles_failing(GRID_STYLES, set_step(9, "style", "0")), [STYLES_DREW])
drawn_in_list, _ = report.load_launches(FIXTURES, "stylesgrid")
set_step(9, "style", "0")(drawn_in_list[0], None)
check("what a style not as asked rests on", next(e for w, p, e in report.styles_checks(drawn_in_list[0]) if w == STYLES_DREW),
      "asked 0, 0, 0, 1, 1, 0, 2, 2, 2, 2, 1, 2, 0; drew 0, 0, 0, 1, 1, 0, 2, 2, 2, 0, 1, 2, 0; not as asked: 9 grid-l")
check("a step before any asked for a style isn't held to one",
      styles_failing(GRID_STYLES, lambda launch, trial: launch.styles_steps[0].update(asked_style="-1", style="1")), [])

# A step's line whole (Y10's fix): until it, the probe built a width or open step's fields and Grid's art window in 64 bytes,
# and each was cut at 63 characters: the anchor's fields gone, grid_wanted_bytes its first digits.
STYLES_WHOLE = "Every step's line has the fields its kind needs"
check_true("Grid's lines are whole", "| %s | pass | 13 lines with a kind, each with its kind's fields, and Grid's wanted bytes at "
           "least its tiles in view x art_bucket^2 x 4 |" % STYLES_WHOLE in styles_grid_text)
check_true("a probe from before Y10 has no kind, and passes",
           "| %s | pass | no kind on the steps' lines: a probe from before Y10 |" % STYLES_WHOLE in styles_rows_text)


def cut_width_step(launch, trial):
    """grid-m-narrower's line as a 64-byte build wrote it: its width fields to 63 characters, its art window too."""
    step = launch.styles_steps[7]
    for field in ("anchor_index", "anchor_y_before", "anchor_y_after"):
        step.pop(field)
    step["grid_wanted_bytes"] = "11"


check("a width step's line cut short: its own anchor check fails with it", styles_failing(GRID_STYLES, cut_width_step),
      [STYLES_WHOLE, WIDTH_ANCHOR])
cut_launches, _ = report.load_launches(FIXTURES, "stylesgrid")
cut_width_step(cut_launches[0], None)
check("what a cut line rests on", next(e for w, p, e in report.styles_checks(cut_launches[0]) if w == STYLES_WHOLE),
      "7 (grid-m-narrower, width): no anchor_index, anchor_y_before, anchor_y_after; grid_wanted_bytes 11, under its 20 tiles "
      "in view x 320 px^2 x 4, 8192000: cut short, as the probe built these fields in 64 bytes until Y10's fix")
check("a Grid settings step's bytes cut to their first digits: only this check sees it",
      styles_failing(GRID_STYLES, set_step(6, "grid_wanted_bytes", "14")), [STYLES_WHOLE])
check("bytes at the least the tiles in view take pass", styles_failing(GRID_STYLES, set_step(6, "grid_wanted_bytes", str(25 * 320 * 320 * 4))),
      [])
check("and a byte under them doesn't", styles_failing(GRID_STYLES, set_step(6, "grid_wanted_bytes", str(25 * 320 * 320 * 4 - 1))),
      [STYLES_WHOLE])
check("a Grid step with nothing in view has no bytes to hold", styles_failing(GRID_STYLES, lambda launch, trial: (
    launch.styles_steps[6].update(grid_tiles_wanted="-", grid_tiles_visible="-", grid_wanted_bytes="-"))), [])
check("a line with no art window at all", styles_failing(GRID_STYLES, lambda launch, trial: launch.styles_steps[6].pop("grid_wanted_bytes")),
      [STYLES_WHOLE])
over_cap, _ = report.load_launches(FIXTURES, "stylesgrid")
for launch in over_cap:
    report.analyse_launch(launch)
over_cap[0].styles_steps[9]["grid_wanted_bytes"] = str(49 * 1024 * 1024)
check_true("wanted bytes over the cap are said to be", "Wanted bytes: at most 49.0 MiB, over the 48.0 MiB cap." in
           report.build_report("stylesgrid", over_cap, 0))
with tempfile.TemporaryDirectory() as folder:
    # The driver's verdict on a copy whose narrower step left the columns as they were.
    copied = os.path.join(folder, GRID_STYLES)
    shutil.copytree(os.path.join(FIXTURES, GRID_STYLES), copied)
    events_file = report.events_path(copied)
    with open(events_file, encoding="utf-8") as f:
        event_lines = f.readlines()
    with open(events_file, "w", encoding="utf-8") as f:
        f.writelines(line.replace("columns=4 grid_tiles_wanted", "columns=5 grid_tiles_wanted") if "name=grid-m-narrower" in line
                     else line for line in event_lines)
    check("the verdict on a copy whose width left the columns names it", report.styles_verdict(copied), "fail: " + WIDTH_COLUMNS)

# Y11's steps: before the last List step, a click on the Grid tile beside the anchor's (an open step, no settings), List,
# and back to Grid. The group opens with the anchor in place and nothing applied, and is still open, at the same anchor
# track, back in Grid. Every step's line has Grid's open group.
OPEN_STYLES = "stylesopen.styles-50k.r1.app.a1"
OPEN_OPENED = "Each open step opened a group in Grid"
OPEN_ANCHOR = "Each open step kept its anchor where it was"
OPEN_QUIET = "No open step applied settings, derived the rows or opened the list"
OPEN_KEPT = "The open group stayed open across another style and back to Grid, at the same anchor track"
styles_open_launches, styles_open_text = label_report("stylesopen")
check("the open steps", [(step.get("name"), step.get("kind"), step.get("grid_open"))
                         for step in styles_open_launches[0].styles_steps[11:]],
      [("grid-s", "settings", "-1"), ("grid-s-open", "open", "40012"), ("list-open", "settings", "40012"),
       ("grid-s-back", "settings", "40012"), ("list", "settings", "40012")])
for words in STYLES_CHECKS + STYLES_OPEN_CHECKS + (STYLES_HEIGHT, STYLES_DREW, WIDTH_COLUMNS, WIDTH_ANCHOR, WIDTH_QUIET,
                                                  OPEN_OPENED, OPEN_ANCHOR, OPEN_QUIET, OPEN_KEPT):
    check_true("open steps pass: " + words, "| %s | pass |" % words in styles_open_text)
check_true("open steps: no check fails, nothing flagged",
           "FAIL" not in styles_open_text and "## Flags\n\nNone." in styles_open_text)
check("open steps: the verdict", report.styles_verdict(os.path.join(FIXTURES, OPEN_STYLES)), "pass")
check_true("an open step posts no settings",
           "| %s | pass | 16 of 16 steps settled, 13 with their settings_applied; 2 width steps, which post no settings; 1 "
           "open step, which posts no settings; the trial ended ok |" % STYLES_SETTLED in styles_open_text)
check_true("and changes no class, which the layout check leaves to its own",
           "a width step changes no setting, and its own check holds it to no class; an open step changes no setting, and "
           "its own check holds it to no class |" in styles_open_text)
check_true("what the open rests on",
           "| %s | pass | 12 (grid-s-open): the group at 40012 clicked, open group -1 to 40012, the document 182822.00 to "
           "183130.00 pt: a tile beside the anchor's, whose block the document grows by |" % OPEN_OPENED in styles_open_text)
check_true("what its anchor rests on",
           "| %s | pass | 12 (grid-s-open): track 40000's item 28.00 pt from the top before, 28.00 after; the top track after "
           "it 40000; 1.0 pt allowed |" % OPEN_ANCHOR in styles_open_text)
check_true("what its quiet rests on",
           "| %s | pass | classes 0; settings_applied 0; apply spans 0; rebuilds 0: Grid opens a group inside the view, with "
           "no push (D176) |" % OPEN_QUIET in styles_open_text)
check_true("what keeping it rests on",
           "| %s | pass | 12 (grid-s-open): open group 40012, top track 40000; back in Grid at 14 (grid-s-back): open group "
           "40012, top track 40000 |" % OPEN_KEPT in styles_open_text)
check_true("the open table",
           "| 12 | grid-s-open | 40012 | -1 to 40012 | 182822.00 to 183130.00 | 40000 | 28.00 | 28.00 | 0 | 0 | 0 |"
           in styles_open_text)
check_true("an open step isn't a switch's covers",
           "Covers in view after a switch to or within Grid: 212.40, 236.10, 198.60, 196.40 ms, post to art settled."
           in styles_open_text)
check_true("a launch with no open step has no open lines or checks",
           "Open steps (Y11)" not in styles_grid_text and OPEN_OPENED not in styles_grid_text)
check("a click the view didn't take", styles_failing(OPEN_STYLES, set_step(12, "toggled", "0")), [OPEN_OPENED])
check("a group already open before it", styles_failing(OPEN_STYLES, set_step(12, "grid_open_before", "40004")), [OPEN_OPENED])
check("another group open after it", styles_failing(OPEN_STYLES, set_step(12, "grid_open", "40020")), [OPEN_OPENED, OPEN_KEPT])
check("a document that didn't grow", styles_failing(OPEN_STYLES, set_step(12, "doc_h", "182822.00")), [OPEN_OPENED])
check("an open step outside Grid", styles_failing(OPEN_STYLES, lambda launch, trial: (
    launch.styles_steps[12].update(style="0", asked_style="0"))), [OPEN_OPENED])
check("an anchor's item 1.5 pt off", styles_failing(OPEN_STYLES, set_step(12, "anchor_y_after", "29.50")), [OPEN_ANCHOR])
check("and within 1 pt, held", styles_failing(OPEN_STYLES, set_step(12, "anchor_y_after", "27.00")), [])
check("another top track after it", styles_failing(OPEN_STYLES, set_step(12, "top_index", "40005")), [OPEN_ANCHOR, OPEN_KEPT])
check("no anchor to hold", styles_failing(OPEN_STYLES, set_step(12, "anchor_index", "-1")), [OPEN_ANCHOR])
check("an open step's settings_applied", styles_failing(OPEN_STYLES, set_step(12, "applied", "1")), [OPEN_QUIET])
check("an open step's derive: a push", styles_failing(OPEN_STYLES, set_step(12, "applies", "1")), [OPEN_QUIET])
check("an open step's class", styles_failing(OPEN_STYLES, set_step(12, "classes", "2")), [OPEN_QUIET])
check("an open step's rebuild, which the step check sees too", styles_failing(OPEN_STYLES, set_step(12, "rebuilds", "1")),
      ["No step opened the list again or started a detection job", OPEN_QUIET])
check("an open step's line cut short", styles_failing(OPEN_STYLES, lambda launch, trial: [
    launch.styles_steps[12].pop(field) for field in ("anchor_index", "anchor_y_before", "anchor_y_after")]),
      [STYLES_WHOLE, OPEN_ANCHOR])
check("closed back in Grid", styles_failing(OPEN_STYLES, set_step(14, "grid_open", "-1")), [OPEN_KEPT])
check("back in Grid at another track", styles_failing(OPEN_STYLES, set_step(14, "top_index", "40001")), [OPEN_KEPT])
check("no step back in Grid from another style", styles_failing(OPEN_STYLES, lambda launch, trial: (
    launch.styles_steps[13].update(style="2", asked_style="2"))), [OPEN_KEPT])
open_kept_failed, _ = report.load_launches(FIXTURES, "stylesopen")
open_kept_failed[0].styles_steps[13].update(style="2", asked_style="2")
check("what no way back rests on", next(e for w, p, e in report.styles_checks(open_kept_failed[0]) if w == OPEN_KEPT),
      "12 (grid-s-open): no later step came back to Grid from another style")
check("an open step that ran out of time", styles_failing(OPEN_STYLES, lambda launch, trial: (
    launch.styles_steps[12].update(settle="timeout"), trial.end_fields.update(status="timeout"))),
      ["the trial ended timeout", STYLES_SETTLED])
check("the open steps' round trip: the last List step where the first was", styles_failing(OPEN_STYLES, set_end("anchor_back", "0")),
      ["The view came back to the same track and offset"])
# Y14's preview steps: stylespreview is stylesok with two preview steps after its first, the live style preview driven
# as the menu drives it. preview shows Rows, Grid and List under the art, then reverts: four style_preview marks, the panel
# as it was, nothing written, no settings_applied. preview-commit shows Grid, then List above tracks is chosen: its two keys
# written once, this panel's own settings_applied with classes 0.
PREVIEW_STYLES = "stylespreview.styles-10k.r1.app.a1"
PREVIEW_BACK = "Each preview step came back as it was, with nothing stored"
PREVIEW_COMMIT = "Each committed preview stored its choice once and applied nothing more"
styles_preview_launches, styles_preview_text = label_report("stylespreview")
check("preview steps: their kinds", [step.get("kind", "settings") for step in styles_preview_launches[0].styles_steps],
      ["settings", "preview", "preview", "settings", "settings"])
for words in STYLES_CHECKS + (PREVIEW_BACK, PREVIEW_COMMIT, STYLES_WHOLE):
    check_true("preview steps pass: " + words, "| %s | pass |" % words in styles_preview_text)
check("preview steps: the verdict", report.styles_verdict(os.path.join(FIXTURES, PREVIEW_STYLES)), "pass")
check_true("preview steps: settled without settings_applied of their own",
           "5 of 5 steps settled, 3 with their settings_applied; 2 preview steps, held by their own check" in styles_preview_text)
check_true("preview steps: the step renders only", "Renders: 5 of 5 steps" in styles_preview_text)
check_true("preview steps: their table",
           "| 1 | preview | 4,7,3 | -1 | 8012 | 4 | 2 | 4 of 4 | 0 | - | 0 | 1 | 0 | 0 | 0 |" in styles_preview_text)
check_true("preview steps: what the commit rests on",
           "keys written display_style,header_display_style (2 writes), display_style, header_display_style expected once "
           "each; settings_applied 1 with classes 0" in styles_preview_text)
check("a revert that left the panel elsewhere", styles_failing(PREVIEW_STYLES, lambda launch, trial: launch.styles_steps[1].update(
    preview_equal="0", preview_diff_px="1200")), [PREVIEW_BACK])
check("a 1 against a count isn't taken", styles_failing(PREVIEW_STYLES, set_step(1, "preview_diff_px", "1")), [PREVIEW_BACK])
check("a revert that wrote the config", styles_failing(PREVIEW_STYLES, lambda launch, trial: launch.styles_steps[1].update(
    config_writes="2", keys_written="display_style,grid_tile_size")), [PREVIEW_BACK])
check("a revert that applied settings", styles_failing(PREVIEW_STYLES, set_step(1, "applied", "1")), [PREVIEW_BACK])
check("a choice that didn't reach the panel", styles_failing(PREVIEW_STYLES, set_step(1, "previews", "3")), [PREVIEW_BACK])
check("a part that didn't settle", styles_failing(PREVIEW_STYLES, set_step(1, "parts_settled", "3")), [PREVIEW_BACK])
check("a session left under way", styles_failing(PREVIEW_STYLES, set_step(1, "previewing_after", "1")), [PREVIEW_BACK])
check("a preview's read, which the step check sees too", styles_failing(PREVIEW_STYLES, set_step(1, "query_called", "40")),
      ["No step read a track", PREVIEW_BACK])
check("a commit that wrote a key twice", styles_failing(PREVIEW_STYLES, lambda launch, trial: launch.styles_steps[2].update(
    config_writes="3", keys_written="display_style,header_display_style,display_style")), [PREVIEW_COMMIT])
check("a commit that wrote another option's key", styles_failing(PREVIEW_STYLES, set_step(2, "keys_written",
                                                                                          "display_style,grid_tile_size")),
      [PREVIEW_COMMIT])
check("a commit whose own SettingsChanged applied a class", styles_failing(PREVIEW_STYLES, set_step(2, "classes", "2")),
      [PREVIEW_COMMIT])
check("a commit with no settings_applied", styles_failing(PREVIEW_STYLES, set_step(2, "applied", "0")), [PREVIEW_COMMIT])
check("a preview step's line cut short", styles_failing(PREVIEW_STYLES, lambda launch, trial: launch.styles_steps[1].pop(
    "preview_equal")), [STYLES_WHOLE, PREVIEW_BACK])

# The panels trial's menu_preview (Y14): menupreview is panelsok with the plan's menu_preview and its line.
MENU_PREVIEW = "menupreview.panels.r1.app.a1"
MENU_CHECKS = ("The menu tracked", "The panel drew while the menu was open",
               "The preview showed in the panel while the menu was open", "The panel came back as it was",
               "The other panels didn't change", "Nothing was stored", "No preview session was left")
menu_launches, menu_text = label_report("menupreview")
for words in MENU_CHECKS:
    check_true("menu preview passes: " + words, "| %s | pass |" % words in menu_text)
check_true("menu preview: in order", "In order: open,highlight:7,apply:7:2,return,revert,apply_revert:-1:2,end:1." in menu_text)
check("menu preview: the verdict", report.menu_preview_verdict(os.path.join(FIXTURES, MENU_PREVIEW)), "pass")
check("menu preview: none asked", report.menu_preview_verdict(os.path.join(FIXTURES, "panelsok.panels.r1.app.a1")),
      "fail: no menu preview in this launch")
check_true("menu preview: in the summary", report.panels_summary(os.path.join(FIXTURES, MENU_PREVIEW)).endswith(
    "; menu preview: pass"))
check_true("menu preview: none in the plain panels report", "Menu preview" not in label_report("panelsok")[1])


def menu_failing(change):
    launches_of, _ = report.load_launches(FIXTURES, "menupreview")
    launch = launches_of[0]
    change(launch.menu_preview)
    return report.menu_preview_failures(launch)


check("no draw while it tracked (C2's fallback)", menu_failing(lambda m: m.update(draws_tracking="0")),
      ["The panel drew while the menu was open"])
check("the menu didn't track", menu_failing(lambda m: m.update(tracking="0")), ["The menu tracked"])
check("the preview not in the render", menu_failing(lambda m: m.update(preview_shown="0")),
      ["The preview showed in the panel while the menu was open"])
check("not back as it was", menu_failing(lambda m: m.update(final_equal="0", final_diff_px="40")),
      ["The panel came back as it was"])
check("back, but didn't settle", menu_failing(lambda m: m.update(settle="timeout")), ["The panel came back as it was"])
check("another panel changed", menu_failing(lambda m: m.update(others_unchanged="0", others_diff_px="12")),
      ["The other panels didn't change"])
check("no other panel: nothing to hold", menu_failing(lambda m: m.update(others="0", others_unchanged="-")), [])
check("a config write", menu_failing(lambda m: m.update(config_writes="2")), ["Nothing was stored"])
check("a session left", menu_failing(lambda m: m.update(active_after="1")), ["No preview session was left"])
check("no line", menu_failing(lambda m: m.clear()), ["The menu preview ran"])
check("no panel", menu_failing(lambda m: (m.clear(), m.update(status="no_panel"))), ["The menu preview ran"])
undrawn = report.load_launches(FIXTURES, "menupreview")[0][0]
undrawn.menu_preview.update(draws_tracking="0")
check_true("flagged", "the menu preview, panels r1 app: The panel drew while the menu was open" in
           report.build_report("menupreview", [undrawn], 0).split("## Flags")[1])
for arguments, wanted in ((["--menu-preview-verdict", os.path.join(FIXTURES, MENU_PREVIEW)], (0, "pass")),
                          (["--menu-preview-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: " + arguments[0], (done.returncode, done.stdout.strip()[:len(wanted[1])]), wanted)

check("a span off main", styles_failing(OK_STYLES, refreshed([("span_bg_b", 0), ("span_bg_e", 0)])), [STYLES_REFRESH])
check("the list taken again for a lookup", styles_failing(OK_STYLES, refreshed([("delta_handles_b", 0), ("delta_handles_e", 0)])),
      [STYLES_REFRESH])
check("an edit before the switch, in the quiet trial, isn't the trial's",
      styles_failing(OK_STYLES, refreshed([("delta_b", 0), ("delta_e", 4)], before_switch=True)), [])
refresh_bad, _ = report.load_launches(FIXTURES, "stylesok")
refreshed(EDIT_INLINE)(refresh_bad[0], None)
check("what the refresh check rests on", next(e for w, p, e in report.styles_checks(refresh_bad[0]) if w == STYLES_REFRESH),
      "delta_b 1, delta_finish_b 1, delta_handles_b 1, delta_plan_b 1, delta_store_b 1, span_sync_b 1; delta's paths: span on main")
check("no switch, no checks of it", styles_failing(OK_STYLES, lambda launch, trial: launch.events.remove(
    next(e for e in launch.events if e.name == "switch_req"))), [STYLES_CACHE, STYLES_REFRESH])
for arguments, wanted in ((["--styles-verdict", os.path.join(FIXTURES, OK_STYLES)], (0, "pass")),
                          (["--styles-verdict", os.path.join(FIXTURES, "stylesbad.styles-50k.r1.app.a1")],
                           (0, "fail: No step's change is outside kLayout")),
                          (["--styles-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    check("the command line: " + arguments[0] + " " + arguments[1][-20:], (done.returncode, done.stdout.strip()[:len(wanted[1])]), wanted)

# The pinned style (W8, D221): pinnedok is styles-pinned.txt's launch, jl_style=grid beside a plain panel, through the four
# panels steps and global_rows, passing every check; a build that ignores jl_style fails on what the panels show.
PINNED_OK = "pinnedok.panels.r1.app.a1"
PINNED_CHECKS = (report.PINNED_CHECK_RAN, report.PINNED_CHECK_LAYOUT, report.PINNED_CHECK_PINNED, report.PINNED_CHECK_PLAIN)
pinned_launches, pinned_text = label_report("pinnedok")
pinned_section = section_of(pinned_text, "## Pinned style")
for words in PINNED_CHECKS:
    check_true("pinned style passes: " + words, "| %s | pass |" % words in pinned_section)
check_true("pinned style: the launch's line", "panels r1 app: pass." in pinned_section)
check("pinned style: the verdict", report.styles_pinned_verdict(os.path.join(FIXTURES, PINNED_OK)), "pass")
check("pinned style: the summary counts the fifth step", report.panels_summary(os.path.join(FIXTURES, PINNED_OK)).split("; ")[1],
      "5 of 5 steps settled")
check_true("pinned style: style_pin in the panels table", "| global_rows | 0 | 0 | - | full | active |" in pinned_text and
           "| 2 | grid |" in pinned_text)
check_true("pinned style: nothing flagged", "## Flags\n\nNone." in pinned_text)
check_true("pinned style: no section in a plain panels report", "## Pinned style" not in label_report("panelsok")[1])
check("pinned style: a plain panels launch", report.styles_pinned_verdict(os.path.join(FIXTURES, "panelsok.panels.r1.app.a1")),
      "fail: " + "; ".join(PINNED_CHECKS))
check("pinned style: no panels trial", report.styles_pinned_verdict(os.path.join(FIXTURES, "knobok.knob.r1.app.a1")),
      "fail: no panels trial in this launch")


def pinned_failing(change):
    launch = report.verdict_launch(os.path.join(FIXTURES, PINNED_OK))
    change(launch)
    return report.styles_pinned_failures(launch)


def pinned_set(step, i, **fields):
    def change(launch):
        for line in launch.panel_lines:
            if line.get("step") == step and line.get("i") == str(i):
                line.update(fields)
    return change


check("pinned: nothing changed", pinned_failing(lambda launch: None), [])
check("pinned: the pinned panel follows the stored style at global_rows",
      pinned_failing(pinned_set("global_rows", 0, style="1")), [report.PINNED_CHECK_PINNED])
check("pinned: its view in Grid with a column header (the controller left behind)",
      pinned_failing(pinned_set("header", 0, header_hidden="0")), [report.PINNED_CHECK_PINNED])
check("pinned: the plain panel stays List at global_rows", pinned_failing(pinned_set("global_rows", 1, style="0", header_hidden="0")),
      [report.PINNED_CHECK_PLAIN])
check("pinned: the plain panel not List before it", pinned_failing(pinned_set("glass0", 1, style="2", header_hidden="1")),
      [report.PINNED_CHECK_PLAIN])


def ignored_style(launch):
    """The negative control's shape: a build that ignores jl_style, both panels plain, the stored style for both."""
    for line in launch.panel_lines:
        line["style_pin"] = "-"
        rows = line.get("step") == "global_rows"
        line.update(style="1" if rows else "0", header_hidden="1" if rows else "0")


check("pinned: a build that ignores jl_style", pinned_failing(ignored_style),
      [report.PINNED_CHECK_LAYOUT, report.PINNED_CHECK_PINNED, report.PINNED_CHECK_PLAIN])
check("pinned: a probe from before W8, with no global_rows step and no style_pin",
      pinned_failing(lambda launch: (launch.panels_steps.pop(), [l.pop("style_pin") for l in launch.panel_lines],
                                     report.panels_trial_of(launch).fields.pop("global_rows"))),
      list(PINNED_CHECKS))
check("pinned: the global_rows step didn't settle", pinned_failing(lambda launch: launch.panels_steps[4].update(settle="timeout")),
      [report.PINNED_CHECK_RAN])
check("pinned: a plan that didn't ask", pinned_failing(lambda launch: launch.plan["trials"][0].pop("global_rows")),
      [report.PINNED_CHECK_RAN])
check("pinned: a third panel", pinned_failing(lambda launch: launch.panel_lines.append(dict(launch.panel_lines[0], i="2",
                                                                                          style_pin="rows"))),
      [report.PINNED_CHECK_LAYOUT])
check("pinned: two with jl_style=grid", pinned_failing(lambda launch: [l.update(style_pin="grid") for l in launch.panel_lines]),
      [report.PINNED_CHECK_LAYOUT, report.PINNED_CHECK_PINNED, report.PINNED_CHECK_PLAIN])
check("pinned: a hidden panel", pinned_failing(pinned_set("glass1", 1, hidden="1")), [report.PINNED_CHECK_LAYOUT])
guarded = report.verdict_launch(os.path.join(FIXTURES, PINNED_OK))
guarded.guard_stops = 1
check("pinned: a guard stop (K2)", report.styles_pinned_failures(guarded), ["the playback guard stopped playback 1 times (K2)"])
followed = report.load_launches(FIXTURES, "pinnedok")[0][0]
report.analyse_launch(followed)
pinned_set("global_rows", 0, style="1")(followed)
check_true("pinned: flagged", "the pinned style, panels r1 app: " + report.PINNED_CHECK_PINNED in
           report.build_report("pinnedok", [followed], 0).split("## Flags")[1])
dropped = report.load_launches(FIXTURES, "pinnedok")[0][0]
dropped.panels_steps = dropped.panels_steps[:4]
check("pinned: the panels flags want the fifth step where the probe noted it", report.panels_failures(dropped)[:1],
      ["no step global_rows"])
for arguments, wanted in ((["--styles-pinned-verdict", os.path.join(FIXTURES, PINNED_OK)], (0, "pass")),
                          (["--styles-pinned-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: " + arguments[0], (done.returncode, done.stdout.strip()[:len(wanted[1])]), wanted)

# A pin the probe refused (Y3, D183: "# pin_error", which leaves that key at List's value) is flagged in the launch it's
# in, whatever its trials: a copy of a launch of each kind with the line put in after its first.
PIN_ERROR_LINE = "# pin_error\t1000000\treason=unknown_key key=display_styel\n"
PIN_FLAG = "the probe refused the plan's pin_settings, reason=unknown_key key=display_styel: that key kept List's value"
PIN_SOURCES = ("fixture.10k-deep.r1.app.a1", "fixture.10k-deep.r1.os.a1", "retgreen.10k-deep.r1.app.a1",
               "shadowok.shadow.r1.app.a1", "inflightok.inflight.r1.app.a1", "estimatedok.estimated.r1.app.a1",
               "knobok.knob.r1.app.a1", "listopsok.listops.r1.app.a1", "panelsok.panels.r1.app.a1",
               "builderok.builder.r2.app.a1", "bswitch.build.r1.app.a1", "stylesok.styles-10k.r1.app.a1")
with tempfile.TemporaryDirectory() as folder:
    for number, source in enumerate(PIN_SOURCES):
        pinned_label = "pinned%d" % number
        copied = os.path.join(folder, pinned_label + "." + source.split(".", 1)[1])
        shutil.copytree(os.path.join(FIXTURES, source), copied)
        events_file = report.events_path(copied)
        with open(events_file, encoding="utf-8") as f:
            event_lines = f.readlines()
        with open(events_file, "w", encoding="utf-8") as f:
            f.writelines(event_lines[:1] + [PIN_ERROR_LINE] + event_lines[1:])
        pinned, _ = report.load_launches(folder, pinned_label)
        for launch in pinned:
            report.analyse_launch(launch)
        pinned_flags = report.build_report(pinned_label, pinned, 0).split("## Flags")[1]
        check_true("a refused pin is flagged: " + source, "- %s: %s" % (pinned[0].describe(), PIN_FLAG) in pinned_flags)
check_true("and nothing else has it", PIN_FLAG not in text and PIN_FLAG not in styles_text and PIN_FLAG not in knob_text)

# The same for a plan's rows_columns (K3), which the probe notes either way.
ROWS_COLUMNS_FLAG = "the probe refused the plan's rows_columns: Rows drew Duration alone"
for status, flagged in (("refused", True), ("pinned columns=5", False)):
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, "rowscolumns.10k-deep.r1.app.a1")
        shutil.copytree(os.path.join(FIXTURES, PIN_SOURCES[0]), copied)
        events_file = report.events_path(copied)
        with open(events_file, encoding="utf-8") as f:
            event_lines = f.readlines()
        with open(events_file, "w", encoding="utf-8") as f:
            f.writelines(event_lines[:1] + ["# rows_columns\t1000000\tstatus=%s\n" % status] + event_lines[1:])
        launches, _ = report.load_launches(folder, "rowscolumns")
        for launch in launches:
            report.analyse_launch(launch)
        flags = report.build_report("rowscolumns", launches, 0).split("## Flags")[1]
        check("a plan's rows_columns, %s: flagged" % status, ROWS_COLUMNS_FLAG in flags, flagged)

# G1: the host's part of a load (art_host, inside its art_mgr or art_mgr_over on the same thread) against the rest, by host
# calls in flight. A on thread 7 and B on 8 overlap; B's second host part is the check of the track; a recheck on 9 has its
# own, which counts in flight for nobody here and is left out; C on 7 later is alone.
# A: host 1-9 ms (8), rest 2; out over it: itself 8, B's 3-7 4, B's 7.5-8.5 1, so 13 / 8 rounds to 2.
# B: host 3-7 and 7.5-8.5 (5), rest 10 - 5 = 5; out over them: A 4 + 1, itself 4 + 1, so 10 / 5 = 2. C: 1 in flight.
MS = 1000000
HOST_EVENTS = sorted([
    report.Event(0, "art_mgr_b", 7, 0, 0, 0), report.Event(1 * MS, "art_host_b", 7, 0, 0, 0),
    report.Event(9 * MS, "art_host_e", 7, 0, 0, 0), report.Event(10 * MS, "art_mgr_e", 7, 1, 0, 0),
    report.Event(2 * MS, "art_mgr_over_b", 8, 0, 0, 0), report.Event(3 * MS, "art_host_b", 8, 0, 0, 0),
    report.Event(7 * MS, "art_host_e", 8, 0, 0, 0), report.Event(int(7.5 * MS), "art_host_b", 8, 0, 0, 0),
    report.Event(int(8.5 * MS), "art_host_e", 8, 1, 0, 0), report.Event(12 * MS, "art_mgr_over_e", 8, 0, 0, 0),
    report.Event(20 * MS, "art_recheck_b", 9, 0, 0, 0), report.Event(21 * MS, "art_host_b", 9, 0, 0, 0),
    report.Event(25 * MS, "art_host_e", 9, 0, 0, 0), report.Event(26 * MS, "art_recheck_e", 9, 1, 1, 0),
    report.Event(30 * MS, "art_mgr_b", 7, 0, 0, 0), report.Event(31 * MS, "art_host_b", 7, 0, 0, 0),
    report.Event(35 * MS, "art_host_e", 7, 0, 0, 0), report.Event(36 * MS, "art_mgr_e", 7, 1, 0, 0)], key=lambda e: e.t)
check("art_host pairs on its own thread", report.span_ms(HOST_EVENTS, "art_host"), 21.0)
check("each load's host part and the rest, by host calls in flight", report.art_host_parts(HOST_EVENTS),
      ([(2, 8.0, 2.0), (1, 4.0, 2.0), (2, 5.0, 5.0)], 1))
check("a load with no art_host inside it has no row: a build from before G1",
      report.art_host_parts([e for e in HOST_EVENTS if not e.name.startswith("art_host")]), ([], 0))
host_launch = report.Launch("host.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
host_launch.events = HOST_EVENTS
check("the line", report.art_host_lines([host_launch]),
      ["Art loads, the host's part (art_host: the cover file and the manager, and after a not-found the check of the track) "
       "against the rest (the hash, the render and encode for the store, the decode), medians in ms by host calls in flight: "
       "1 in flight (n=1): host 4.0, rest 2.0; 2 in flight (n=2): host 6.5, rest 3.5. Rechecks' host parts left out: 1."])
check_true("and none in a report from before G1", "Art loads, the host's part" not in text)

# G1's art_slots, as the probe notes it, and a refusal (the build's own ran); K19's mount census, from measure.done.
SLOTS_LINE = "# art_slots\t1000000\tloads=8 background=4\n"
SLOTS_ERROR_LINE = "# art_slots_error\t1000000\treason=out_of_range loads=4 background=5\n"
with tempfile.TemporaryDirectory() as folder:
    for source, note_line, mounts in (("fixture.10k-deep.r1.app.a1", SLOTS_LINE, "same"),
                                      ("fixture.10k-deep.r2.app.a1", SLOTS_ERROR_LINE, "new:/Volumes/fakemusic-1"),
                                      ("fixture.10k-mid.r1.app.a1", None, "unknown")):
        copied = os.path.join(folder, "slots." + source.split(".", 1)[1])
        shutil.copytree(os.path.join(FIXTURES, source), copied)
        if note_line:
            events_file = report.events_path(copied)
            with open(events_file, encoding="utf-8") as f:
                event_lines = f.readlines()
            with open(events_file, "w", encoding="utf-8") as f:
                f.writelines(event_lines[:1] + [note_line] + event_lines[1:])
        with open(os.path.join(copied, "measure.done"), "a", encoding="utf-8") as f:
            f.write("mounts=%s\n" % mounts)
    slots_launches, _ = report.load_launches(folder, "slots")
    for launch in slots_launches:
        report.analyse_launch(launch)
    slots_text = report.build_report("slots", slots_launches, 0)
check("the note's fields", [l.art_slots for l in slots_launches], [{"loads": "8", "background": "4"}, None, None])
check_true("which slots ran", "Art load slots from the plans (art_slots): 8 at once, 4 background, in 1 of 3 launches; the "
           "rest ran the build's own." in slots_text)
check_true("a refusal is flagged", "- 10k-deep r2 app: the probe refused the plan's art_slots, reason=out_of_range loads=4 "
           "background=5: the build's own slots ran" in slots_text.split("## Flags")[1])
check_true("the mount census's line", "Mount census: the music share's smbfs mounts were the same after as before in 1 of 3 "
           "launches; a new one after 1, unknown for 1." in slots_text)
check_true("a new mount is flagged", "- 10k-deep r2 app: mounts=new:/Volumes/fakemusic-1, a mount of the music share that wasn't "
           "there before the launch" in slots_text.split("## Flags")[1])
check("and only that one", [f for f in report.mount_flags(slots_launches)],
      ["10k-deep r2 app: mounts=new:/Volumes/fakemusic-1, a mount of the music share that wasn't there before the launch"])
# BC-F: an attempt the report leaves out (no measure.done: failed, or rejected by check_trials) still has its new mount
# flagged, from the mounts.status wait wrote in its folder.
with tempfile.TemporaryDirectory() as folder:
    shutil.copytree(os.path.join(FIXTURES, "fixture.10k-deep.r1.app.a1"), os.path.join(folder, "lo.10k-deep.r1.app.a2"))
    for name, status in (("lo.10k-deep.r1.app.a1", "new:/Volumes/fakemusic-2"), ("lo.10k-deep.r2.app.a1", "same")):
        os.makedirs(os.path.join(folder, name))
        with open(os.path.join(folder, name, "mounts.status"), "w", encoding="utf-8") as f:
            f.write(status + "\n")
    lo_launches, lo_left_out = report.load_launches(folder, "lo")
    check("left out: the counted launch alone", ([l.attempt for l in lo_launches], lo_left_out), ([2], 2))
    check("left out: its new mount flagged, the other's not", report.left_out_mount_flags(folder, "lo", lo_launches),
          ["10k-deep r1 app, attempt 1 (left out): mounts=new:/Volumes/fakemusic-2, a mount of the music share that wasn't "
           "there before the launch"])
    lo_text, _ = report.make_report(folder, "lo")
    check_true("left out: and in the report's flags", "- 10k-deep r1 app, attempt 1 (left out): mounts=new:/Volumes/fakemusic-2"
               in lo_text.split("## Flags")[1])
check("left out: none with no folder", report.left_out_mount_flags(None, "lo", []), [])
check_true("no slots line and no mount census in a report from before them",
           "Art load slots" not in text and "Mount census" not in text)

# A style pinned by the plans (Y7, measure_open_path.sh --style): copies of two launches with the plan's pin_settings and the
# probe's "# pin_settings" note as each gives it, None for none.
STYLE_SOURCES = ("fixture.10k-deep.r1.app.a1", "fixture.10k-deep.r2.app.a1")
STYLE_LINE = "Display style, pinned by the plans (--style): "
STYLE_MIX = "this label's launches drew in 2 display styles, so its medians mix them: give each --style its own label"


def styled_report(label, pins, notes):
    with tempfile.TemporaryDirectory() as folder:
        for source, pin, note_line in zip(STYLE_SOURCES, pins, notes):
            copied = os.path.join(folder, label + "." + source.split(".", 1)[1])
            shutil.copytree(os.path.join(FIXTURES, source), copied)
            plan_file = os.path.join(copied, "plan.json")
            with open(plan_file, encoding="utf-8") as f:
                plan = json.load(f)
            if pin is not None:
                plan["pin_settings"] = pin
            with open(plan_file, "w", encoding="utf-8") as f:
                json.dump(plan, f)
            if note_line is not None:
                events_file = report.events_path(copied)
                with open(events_file, encoding="utf-8") as f:
                    event_lines = f.readlines()
                with open(events_file, "w", encoding="utf-8") as f:
                    f.writelines(event_lines[:1] + ["# pin_settings\t1000000\t%s\n" % note_line] + event_lines[1:])
        styled, _ = report.load_launches(folder, label)
        for launch in styled:
            report.analyse_launch(launch)
        return report.build_report(label, styled, 0)


ROWS_PIN = {"display_style": 1, "rows_group_headers": 1}
ROWS_NOTE = "from=plan display_style=1 rows_group_headers=1 grid_tile_size=1"
rows_text = styled_report("rowsok", (ROWS_PIN, ROWS_PIN), (ROWS_NOTE, ROWS_NOTE))
check("the style is named under the matrix line", rows_text.splitlines()[3],
      STYLE_LINE + "rows, light group headers in 2 launches.")
check_true("and nothing about it is flagged", "display style" not in rows_text.split("## Flags")[-1])
check_true("the same numbers as with no pin", rows_text.split("Times in ms")[1] ==
           styled_report("rowsok", (None, None), (None, None)).split("Times in ms")[1])
check_true("a label with no pin_settings names no style", STYLE_LINE not in text and "Display style" not in styled_report(
    "listold", (None, None), (None, None)))
check("rows with no group headers",
      next(line for line in styled_report("rowsnone", ({"display_style": 1, "rows_group_headers": 0},) * 2,
                                          ("from=plan display_style=1 rows_group_headers=0 grid_tile_size=1",) * 2).splitlines()
           if line.startswith(STYLE_LINE)), STYLE_LINE + "rows, no group headers in 2 launches.")
# A pin from before Y10 has no grid_tile_size, which the probe pins to medium; --style grid's from Y10 says so.
grid_text = styled_report("gridok", ({"display_style": 2, "rows_group_headers": 1},) * 2,
                          ("from=plan display_style=2 rows_group_headers=1 grid_tile_size=1",) * 2)
check("grid", next(line for line in grid_text.splitlines() if line.startswith(STYLE_LINE)),
      STYLE_LINE + "grid, medium tiles in 2 launches.")
for size, words in ((0, "small"), (1, "medium"), (2, "large")):
    check("grid, %s tiles" % words,
          next(line for line in styled_report("grid%d" % size, ({"display_style": 2, "rows_group_headers": 1,
                                                                 "grid_tile_size": size},) * 2,
                                              ("from=plan display_style=2 rows_group_headers=1 grid_tile_size=%d" % size,) * 2
                                              ).splitlines() if line.startswith(STYLE_LINE)),
          STYLE_LINE + "grid, %s tiles in 2 launches." % words)
mixed_sizes = styled_report("gridmix", ({"display_style": 2, "grid_tile_size": 0}, {"display_style": 2, "grid_tile_size": 2}),
                            ("from=plan display_style=2 rows_group_headers=1 grid_tile_size=0",
                             "from=plan display_style=2 rows_group_headers=1 grid_tile_size=2"))
check_true("two tile sizes in a label are two styles, and flagged", "- " + STYLE_MIX in mixed_sizes.split("## Flags")[1])
check("--style list is named too",
      next(line for line in styled_report("listpin", ({"display_style": 0, "rows_group_headers": 1},) * 2,
                                          ("from=plan display_style=0 rows_group_headers=1 grid_tile_size=1",) * 2).splitlines()
           if line.startswith(STYLE_LINE)), STYLE_LINE + "list in 2 launches.")
mixed_text = styled_report("mixed", (ROWS_PIN, None), (ROWS_NOTE, "from=default display_style=0 rows_group_headers=1 grid_tile_size=1"))
check("a label of two styles names both",
      next(line for line in mixed_text.splitlines() if line.startswith(STYLE_LINE)),
      STYLE_LINE + "list (no pin_settings) in 1 launch; rows, light group headers in 1 launch.")
check_true("and is flagged", "- " + STYLE_MIX in mixed_text.split("## Flags")[1])
# A plan with no pin_settings draws in List, as the probe pins it with the values --style list writes: a label of the two is
# one style, though the line still says which launch had no pin. List and Rows pinned are two.
LIST_PIN = {"display_style": 0, "rows_group_headers": 1}
LIST_NOTE = "from=plan display_style=0 rows_group_headers=1 grid_tile_size=1"
DEFAULT_NOTE = "from=default display_style=0 rows_group_headers=1 grid_tile_size=1"
list_unpinned_text = styled_report("listmix", (LIST_PIN, None), (LIST_NOTE, DEFAULT_NOTE))
check("--style list beside no pin names both",
      next(line for line in list_unpinned_text.splitlines() if line.startswith(STYLE_LINE)),
      STYLE_LINE + "list in 1 launch; list (no pin_settings) in 1 launch.")
check_true("and is one style: not flagged", "display style" not in list_unpinned_text.split("## Flags")[-1])
check_true("nor any pin", "pinned" not in list_unpinned_text.split("## Flags")[-1])
list_rows_text = styled_report("listrows", (LIST_PIN, ROWS_PIN), (LIST_NOTE, ROWS_NOTE))
check_true("--style list beside --style rows is flagged", "- " + STYLE_MIX in list_rows_text.split("## Flags")[1])
old_build = styled_report("oldbuild", (ROWS_PIN, ROWS_PIN), (None, ROWS_NOTE))
check_true("a plan's pin a build from before Y3 never noted is flagged",
           "- 10k-deep r1 app: the plan pinned the display style and the probe noted no pin: a build from before Y3, which "
           "drew in the run copy's own style" in old_build.split("## Flags")[1])
check_true("only for that launch", "10k-deep r2 app: the plan pinned" not in old_build)
other_pin = styled_report("otherpin", (ROWS_PIN, ROWS_PIN), (ROWS_NOTE, "from=default display_style=0 rows_group_headers=1 grid_tile_size=1"))
check_true("a pin the probe set otherwise is flagged",
           "- 10k-deep r2 app: the plan pinned display_style 1 and the probe pinned 0" in other_pin.split("## Flags")[1])

# The profile census (W1): censusok's census after equals its census before but for one fixture's file written again
# with the same rows; censusbad's has a property added to a user playlist. Each case below is a copy of censusok with one
# thing changed, held against a host deltas file of its own, so what census_host_deltas.txt comes to hold changes none.
CENSUS_OK = "censusok.listops.r1.app.a1"
CENSUS_BAD = "censusbad.listops.r1.app.a1"
check("the repo's host deltas file has no line a control may not allow",
      report.read_host_deltas(report.DEFAULT_HOST_DELTAS)[1], [])
check("the fixture launches have no census", [l.name for l in launches if report.census_taken(l)], [])
check_true("so their report has no census section", "Profile census" not in text)


def census_case(change=None, deltas="", source=CENSUS_OK, spl=""):
    """The census verdict of a copy of a census launch after change(folder), with a host deltas file holding deltas and a
    SimPlaylist allowances file holding spl (Z1), so what the repo's files come to hold changes none."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, source)
        shutil.copytree(os.path.join(FIXTURES, source), copied)
        if change:
            change(copied)
        deltas_file = os.path.join(folder, "deltas.txt")
        with open(deltas_file, "w", encoding="utf-8") as f:
            f.write(deltas)
        spl_file = os.path.join(folder, "spl.txt")
        with open(spl_file, "w", encoding="utf-8") as f:
            f.write(spl)
        return report.census_verdict(copied, deltas_file, spl_file)


def edit_file(name, edit):
    def change(folder):
        path = os.path.join(folder, name)
        with open(path, encoding="utf-8") as f:
            lines = f.read().splitlines()
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(edit(lines)) + "\n")
    return change


def edit_after(edit):
    return edit_file("census-after.txt", edit)


def set_field(lines, start, field, value):
    """The lines with field= set to value on the first that starts with start."""
    out, done = [], False
    for line in lines:
        if not done and line.startswith(start):
            line = " ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
            done = True
        out.append(line)
    return out


USER_2 = "pl i=1 gh=2222222222222222"
FIXTURE_1 = "pl i=2 gh=aaaaaaaaaaaaaaaa"
NEW_PLAYLIST = ("pl i=4 gh=cccccccccccccccc fixture=0 dump=none props=%s keys=%s nkeys=0 markers=%s rest=none size=- mtime=-"
                % (("e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",) * 3))
LOCK_LINE = "i=1 gh=2222222222222222 lock=1 mask=0x40 lockname_hash=5b3ff6d18de242a6"
check("untouched", census_case(), "untouched")
check("a file written again with the same rows isn't a delta", report.census_verdict_of(
    report.load_launches(FIXTURES, "censusok")[0][0], ([], []))["rewritten"], 1)
check("a property added to a user playlist (censusbad)", census_case(source=CENSUS_BAD), "changed: keys:user on 1 playlist")
check("which no control can allow", census_case(source=CENSUS_BAD, deltas="* values:user\n* markers:user\n* rest:user\n"),
      "changed: keys:user on 1 playlist")
check("a new playlist", census_case(edit_after(lambda lines: set_field(lines, "index", "set", "0" * 64)[:6] + [NEW_PLAYLIST] +
                                               lines[6:])), "changed: added: 1 playlist")
check("a playlist removed", census_case(edit_after(lambda lines: [l for l in lines if not l.startswith(USER_2)])),
      "changed: removed: 1 playlist")
check("a lock at the plan's end", census_case(edit_file("events-1.tsv", lambda lines: [
    line.replace("i=1 gh=2222222222222222 lock=0 mask=0x0 lockname_hash=-", LOCK_LINE) for line in lines])),
      "changed: lock:5b3ff6d18de242a6:0x40 on 1 playlist (a user playlist)")
check("a jl.browsing row in config.sqlite", census_case(edit_after(lambda lines: set_field(lines, "config", "jl_browsing", "1"))),
      "changed: jl_browsing (rows in config.sqlite, 0 before, 1 after)")
check("a jl.browsing key in the store at the plan's end", census_case(edit_file("events-1.tsv", lambda lines: [
    line.replace("jl_browsing=0", "jl_browsing=1") for line in lines])),
      "changed: jl_browsing_live (keys in the store at the plan's end 1, rows before 0)")
check("property values, same GUIDs", census_case(edit_after(lambda lines: set_field(lines, USER_2, "props", "0" * 64))),
      "changed: values:user on 1 playlist")
check("a fixture's markers", census_case(edit_after(lambda lines: set_field(lines, FIXTURE_1, "markers", "0" * 64))),
      "changed: markers:fixture on 1 playlist")
check("the rest of a props file", census_case(edit_after(lambda lines: set_field(lines, USER_2, "rest", "0" * 64))),
      "changed: rest:user on 1 playlist")
check("the order", census_case(edit_after(lambda lines: set_field(lines, "index", "order", "0" * 64))), "changed: order")
check("index.txt's other lines", census_case(edit_after(lambda lines: set_field(lines, "index", "bad_lines", "1"))),
      "changed: index (its lines that aren't a GUID and a name, or its GUIDs twice)")
check("files index.txt doesn't name", census_case(edit_after(lambda lines: set_field(lines, "orphans", "count", "3"))),
      "changed: orphans (0 before, 3 after)")

# What a control may allow, by trial kind, and what it may not.
MARKERS = edit_after(lambda lines: set_field(lines, FIXTURE_1, "markers", "0" * 64))
check("a fixture's markers, allowed for listops", census_case(MARKERS, "listops markers:fixture  the focus\n"),
      "untouched (host deltas allowed: markers:fixture on 1 playlist)")
check("and for any kind", census_case(MARKERS, "* markers:fixture\n"), "untouched (host deltas allowed: markers:fixture on 1 playlist)")
check("not for another kind", census_case(MARKERS, "panels markers:fixture\n"), "changed: markers:fixture on 1 playlist")
check("nor for the other class", census_case(MARKERS, "* markers:user\n"), "changed: markers:fixture on 1 playlist")
check("a comment allows nothing", census_case(MARKERS, "# * markers:fixture\n"), "changed: markers:fixture on 1 playlist")
LOCKED = edit_file("events-1.tsv", lambda lines: [
    line.replace("i=1 gh=2222222222222222 lock=0 mask=0x0 lockname_hash=-", LOCK_LINE) for line in lines])
check("a lock allowed by its name and mask", census_case(LOCKED, "* lock:5b3ff6d18de242a6:0x40\n"),
      "untouched (host deltas allowed: lock:5b3ff6d18de242a6:0x40 on 1 playlist (a user playlist))")
check("not with another mask", census_case(LOCKED, "* lock:5b3ff6d18de242a6:0x41\n"),
      "changed: lock:5b3ff6d18de242a6:0x40 on 1 playlist (a user playlist)")
check("one allowed beside one not", census_case(lambda folder: (MARKERS(folder), LOCKED(folder)), "* markers:fixture\n"),
      "changed: lock:5b3ff6d18de242a6:0x40 on 1 playlist (a user playlist) "
      "(host deltas allowed: markers:fixture on 1 playlist)")
for line, why in (("* keys:user\n", "line 1: keys:user isn't a delta a control may allow"),
                  ("listops added\n", "line 1: added isn't a delta a control may allow"),
                  ("* jl_browsing\n", "line 1: jl_browsing isn't a delta a control may allow"),
                  ("* lock:-:0x40\n", "line 1: lock:-:0x40 isn't a delta a control may allow"),
                  ("markers:fixture\n", "line 1 isn't <trial kind or *> <delta>")):
    check("a line no control may write keeps it short of untouched: " + line.strip(), census_case(deltas=line),
          "incomplete: the host deltas file's " + why)
check("and an added playlist stays changed", census_case(edit_after(lambda lines: lines[:6] + [NEW_PLAYLIST] + lines[6:]),
                                                         "* added\n* order\n"),
      "changed: added: 1 playlist; not read: the host deltas file's line 1: added isn't a delta a control may allow")

# What leaves it incomplete.
check("no census after", census_case(lambda folder: os.remove(os.path.join(folder, "census-after.txt"))),
      "incomplete: no census after the launch")
check("no census at all", census_case(lambda folder: [os.remove(os.path.join(folder, n)) for n in ("census-before.txt",
                                                                                                   "census-after.txt")]),
      "incomplete: no census before the launch")
PRE_W1 = edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# census")])
check("a probe build from before W1", census_case(PRE_W1),
      "incomplete: no in-process census: a probe build from before W1, so the locks and the store's jl.browsing keys at the "
      "plan's end weren't read")
check("which still says what changed out of process", census_case(lambda folder: (PRE_W1(folder), MARKERS(folder))),
      "changed: markers:fixture on 1 playlist; not read: no in-process census: a probe build from before W1, so the locks "
      "and the store's jl.browsing keys at the plan's end weren't read")


def as_inflight(folder, quit=True):
    """censusok as an in-flight launch: its plan's second trial in-flight, ended by the quit in its query, or with quit
    False by finding no query, after which the plan goes on to its end (and its census) as any does."""
    plan_path = os.path.join(folder, "plan.json")
    with open(plan_path, encoding="utf-8") as f:
        plan = json.load(f)
    plan["trials"][1] = {"kind": "inflight", "label": "50k", "anchor": "none", "visit": "inflight", "expect": "miss"}
    with open(plan_path, "w", encoding="utf-8") as f:
        json.dump(plan, f)
    end = ("# trial_end\t8000000000\tindex=1 kind=inflight status=quit_requested elapsed_ms=1 query=1" if quit else
           "# trial_error\t8000000000\tindex=1 reason=no_query_in_flight")
    edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith(("# census", "# plan_done"))] + [end] +
              [l for l in lines if l.startswith(("# census", "# plan_done"))])(folder)


INFLIGHT_UNREAD = ("no in-process census: the in-flight trial quits in its query, and a census there would sit in the gap "
                   "it times, so the locks and the store's jl.browsing keys at the quit weren't read")
# A1: the in-flight quit takes no in-process census, so its launch can't pass, nor fail on that alone.
check("an in-flight quit: no in-process census, incomplete", census_case(lambda folder: (as_inflight(folder), PRE_W1(folder))),
      "incomplete: " + INFLIGHT_UNREAD)
check("which still says what changed out of process, too", census_case(lambda folder: (as_inflight(folder), PRE_W1(folder),
                                                                                      MARKERS(folder))),
      "changed: markers:fixture on 1 playlist; not read: " + INFLIGHT_UNREAD)
check("an in-flight trial that found no query goes on to the plan's end and its census",
      census_case(lambda folder: as_inflight(folder, quit=False)), "untouched")
check("a journal beside a props file", census_case(edit_after(lambda lines: set_field(lines, USER_2, "dump", "journal"))),
      "incomplete: a user playlist's props file: read before, journal after")
check("config.sqlite unread", census_case(edit_after(lambda lines: set_field(lines, "config", "jl_browsing", "journal"))),
      "incomplete: config.sqlite's jl.browsing rows: 0 before, journal after")
check("another census version", census_case(edit_after(lambda lines: set_field(lines, "census", "version", "6"))),
      "incomplete: the census after is version 6, not 4 or 5")
check("W1's census, before K11's playlist files", census_case(edit_after(lambda lines: set_field(lines, "census", "version", "1"))),
      "incomplete: the census after is version 1, not 4 or 5")
check("W2's census, before W2d's active line", census_case(edit_after(lambda lines: set_field(lines, "census", "version", "2"))),
      "incomplete: the census after is version 2, not 4 or 5")
check("W2d's census, before Z1's spl and jl lines", census_case(edit_file("census-before.txt", lambda lines: set_field(
    [l for l in lines if not l.startswith(("spl ", "jl "))], "census", "version", "3"))),
      "incomplete: the census before is version 3, not 4 or 5")
check("P9-9's census after Z1's: before and after must be one version",
      census_case(edit_after(lambda lines: set_field(lines, "census", "version", "5"))),
      "incomplete: the census before is version 4 and the census after version 5")
# K11 (W2): each playlist's playlist file, for those the plan doesn't name. censusok's plan names neither a GUID nor a fixture.
check("a user playlist's playlist file changed", census_case(edit_after(lambda lines: set_field(lines, USER_2, "content", "0" * 64))),
      "changed: content:user on 1 playlist")
check("a fixture's, with no fixture in the plan", census_case(edit_after(lambda lines: set_field(lines, FIXTURE_1, "content", "0" * 64))),
      "changed: content:fixture on 1 playlist")
NAMES_FIXTURE = edit_file("plan.json", lambda lines: [lines[0].replace('"label": "10k"}, {"kind": "listops"',
                                                                         '"label": "10k", "name": "probe 10k"}, {"kind": "listops"')])
check("not a fixture's when the plan names one", census_case(lambda folder: (
    NAMES_FIXTURE(folder), edit_after(lambda lines: set_field(lines, FIXTURE_1, "content", "0" * 64))(folder))), "untouched")
check("but a user playlist's still", census_case(lambda folder: (
    NAMES_FIXTURE(folder), edit_after(lambda lines: set_field(lines, USER_2, "content", "0" * 64))(folder))),
      "changed: content:user on 1 playlist")
check("one that can't be read", census_case(edit_after(lambda lines: set_field(lines, USER_2, "content", "error"))),
      "incomplete: a user playlist's playlist file: read before, error after")
check("a control may allow it", census_case(edit_after(lambda lines: set_field(lines, USER_2, "content", "0" * 64)),
                                            "listops content:user  the host writes it at quit\n"),
      "untouched (host deltas allowed: content:user on 1 playlist)")
check("what a plan names: its GUIDs' hashes, and whether a fixture's name",
      report.census_named({"trials": [{"kind": "switch", "guid": "11111111-0000-0000-0000-000000000001", "index": 3},
                                      {"kind": "edits", "replace_with": {"name": "probe 50k"}}]}),
      ({"88892aa2cc21bd66"}, True))
check("a GUID in lower case hashes as the host prints it",
      report.census_named({"trials": [{"guid": "11111111-0000-0000-0000-00000000000a"}]})[0],
      report.census_named({"trials": [{"guid": "11111111-0000-0000-0000-00000000000A"}]})[0])
check("nothing named", report.census_named({"trials": [{"kind": "smoke"}, {"name": "something else"}]}), (set(), False))
census_before = report.read_census(os.path.join(FIXTURES, CENSUS_OK, "census-before.txt"))
census_after = report.read_census(os.path.join(FIXTURES, CENSUS_OK, "census-after.txt"))
census_after["playlists"]["2222222222222222"] = dict(census_after["playlists"]["2222222222222222"], content="0" * 64)
check("a playlist the plan names by GUID isn't held",
      report.census_out_of_process(census_before, census_after, ({"2222222222222222"}, False))[0], [])
check("one it doesn't name is", report.census_out_of_process(census_before, census_after)[0], [("content:user", "")])
check("the probe couldn't read the store", census_case(edit_file("events-1.tsv", lambda lines: [
    line.replace("jl_browsing=0", "jl_browsing=-") for line in lines])),
      "incomplete: the store's jl.browsing keys at the plan's end: -")
check("the probe's census threw", census_case(edit_file("events-1.tsv", lambda lines: lines + [
    "# census_error\t9000000020\treason=playlists_threw"])), "incomplete: the probe's census said: reason=playlists_threw")

# W2d: the playlist active at launch, from the census before's active line. censusok's is its first user playlist, USER_1.
# The host saves that one's focus marker and playlist file at quit in every K1 control, so the repo's host deltas file
# allows those on it alone; on any other playlist they stay what they were, and with it unknown nothing can pass.
USER_1 = "pl i=0 gh=1111111111111111"
ACTIVE_LINE = "active index=0 gh=1111111111111111 from=base base=0 config=0"
ALLOW_ACTIVE = "* markers:active\n* content:active\n* orphans\n"
with open(report.DEFAULT_HOST_DELTAS, encoding="utf-8") as f:
    REPO_DELTAS = f.read()
check("the repo's host deltas file holds K1's three, W6f's two, P9-7's one and nothing else",
      report.read_host_deltas(report.DEFAULT_HOST_DELTAS), ([("*", "markers:active"), ("*", "content:active"), ("*", "orphans"),
                                                            ("estimated", "markers:fixture"),
                                                            ("panels_bound", "markers:fixture"),
                                                            ("sort", "markers:fixture")], []))


def edit_before(edit):
    return edit_file("census-before.txt", edit)


def active_is(line):
    """censusok with the census before's active line replaced, or taken out with None."""
    return edit_before(lambda lines: [l for l in lines if not l.startswith("active ")] + ([line] if line else []))


ACTIVE_CONTENT = edit_after(lambda lines: set_field(lines, USER_1, "content", "0" * 64))
ACTIVE_MARKERS = edit_after(lambda lines: set_field(lines, USER_1, "markers", "0" * 64))
OTHER_CONTENT = edit_after(lambda lines: set_field(lines, USER_2, "content", "0" * 64))
OTHER_MARKERS = edit_after(lambda lines: set_field(lines, USER_2, "markers", "0" * 64))
ORPHANS_GONE = lambda folder: (edit_before(lambda lines: set_field(lines, "orphans", "count", "2"))(folder),
                               edit_before(lambda lines: set_field(lines, "orphans", "set", "1" * 64))(folder))
check("content on the playlist active at launch is its own class", census_case(ACTIVE_CONTENT),
      "changed: content:active on 1 playlist")
check("and allowed by its line", census_case(ACTIVE_CONTENT, "* content:active  the host saves it at quit\n"),
      "untouched (host deltas allowed: content:active on 1 playlist)")
check("its markers", census_case(ACTIVE_MARKERS, "* markers:active\n"), "untouched (host deltas allowed: markers:active on 1 playlist)")
check("not by the user class's line", census_case(ACTIVE_CONTENT, "* content:user\n"), "changed: content:active on 1 playlist")
check("content on another user playlist fails even with the allowance", census_case(OTHER_CONTENT, ALLOW_ACTIVE),
      "changed: content:user on 1 playlist")
check("and its markers", census_case(OTHER_MARKERS, ALLOW_ACTIVE), "changed: markers:user on 1 playlist")
check("one allowed beside one not", census_case(lambda folder: (ACTIVE_CONTENT(folder), OTHER_CONTENT(folder)), ALLOW_ACTIVE),
      "changed: content:user on 1 playlist (host deltas allowed: content:active on 1 playlist)")
check("the rest of its props file stays the user class", census_case(edit_after(lambda lines: set_field(lines, USER_1, "rest", "0" * 64)),
                                                                     ALLOW_ACTIVE), "changed: rest:user on 1 playlist")
check("and its property values", census_case(edit_after(lambda lines: set_field(lines, USER_1, "props", "0" * 64)), ALLOW_ACTIVE),
      "changed: values:user on 1 playlist")
check("orphans allowed", census_case(ORPHANS_GONE, ALLOW_ACTIVE), "untouched (host deltas allowed: orphans (2 before, 0 after))")
check("K1's control with the repo's file: untouched",
      census_case(lambda folder: (ACTIVE_MARKERS(folder), ACTIVE_CONTENT(folder), ORPHANS_GONE(folder)), REPO_DELTAS),
      "untouched (host deltas allowed: markers:active on 1 playlist; content:active on 1 playlist; orphans (2 before, 0 after))")
check("the same on another user playlist with the repo's file: changed",
      census_case(lambda folder: (OTHER_MARKERS(folder), OTHER_CONTENT(folder), ORPHANS_GONE(folder)), REPO_DELTAS),
      "changed: markers:user on 1 playlist; content:user on 1 playlist (host deltas allowed: orphans (2 before, 0 after))")
FIXTURE_ACTIVE = active_is("active index=2 gh=aaaaaaaaaaaaaaaa from=base base=2 config=3")
check("a fixture active at launch is the active class too",
      census_case(lambda folder: (FIXTURE_ACTIVE(folder), MARKERS(folder)), ALLOW_ACTIVE),
      "untouched (host deltas allowed: markers:active on 1 playlist)")
check("and the user playlist that was censusok's active then is the user class",
      census_case(lambda folder: (FIXTURE_ACTIVE(folder), ACTIVE_MARKERS(folder)), ALLOW_ACTIVE), "changed: markers:user on 1 playlist")
check("the census after's active line isn't what's read",
      census_case(lambda folder: (edit_after(lambda lines: [l.replace(ACTIVE_LINE, "active index=1 gh=2222222222222222 from=base base=1 config=1")
                                                            for l in lines])(folder), OTHER_CONTENT(folder)), ALLOW_ACTIVE),
      "changed: content:user on 1 playlist")
UNKNOWN = "incomplete: the playlist active at launch isn't known "
check("active unknown: incomplete", census_case(active_is("active index=- gh=- from=no_row base=- config=-"), ALLOW_ACTIVE),
      UNKNOWN + "(from=no_row)")
for source in ("base_unread", "out_of_range", "bad_index", "not_listed"):
    check("unknown, " + source, census_case(active_is("active index=- gh=- from=%s base=0 config=0" % source)), UNKNOWN + "(from=%s)" % source)
check("no active line", census_case(active_is(None)), UNKNOWN + "(the census before has no active line)")
check("a hash the census before hasn't got", census_case(active_is("active index=0 gh=cccccccccccccccc from=base base=0 config=0")),
      UNKNOWN + "(the census before has no playlist with its hash)")
check("a hash that isn't one", census_case(active_is("active index=0 gh=1111 from=base base=0 config=0")), UNKNOWN + "(from=base)")
check("unknown, its content is the user class and no active line allows it",
      census_case(lambda folder: (active_is("active index=- gh=- from=no_row base=- config=-")(folder), ACTIVE_CONTENT(folder)), REPO_DELTAS),
      "changed: content:user on 1 playlist; not read: the playlist active at launch isn't known (from=no_row)")
check("unknown, with only allowed deltas, still incomplete",
      census_case(lambda folder: (active_is("active index=- gh=- from=no_row base=- config=-")(folder), ORPHANS_GONE(folder)), REPO_DELTAS),
      UNKNOWN + "(from=no_row) (host deltas allowed: orphans (2 before, 0 after))")

# W6f: markers:fixture allowed on the estimated trial and on panels runs with the bound steps (the scope panels_bound),
# whose clicks move a probe fixture's focus, which the host saves at quit. censusok's plan is listops; these copies give it
# another, and hold every case against the repo's file.


def plan_is(trials):
    """censusok with its plan's trials replaced."""
    def change(folder):
        path = os.path.join(folder, "plan.json")
        with open(path, encoding="utf-8") as f:
            plan = json.load(f)
        plan["trials"] = trials
        with open(path, "w", encoding="utf-8") as f:
            json.dump(plan, f)
    return change


ESTIMATED_PLAN = plan_is([{"kind": "quiet", "label": "10k"}, {"kind": "estimated", "label": "50k"}])
BOUND_PLAN = plan_is([{"kind": "panels", "bound_steps": 1, "bound_layout": "pair"}])
PANELS_PLAN = plan_is([{"kind": "panels"}])
ALLOWED_FIXTURE = "untouched (host deltas allowed: markers:fixture on 1 playlist)"
check("the estimated trial: a fixture's markers allowed by the repo's file", census_case(
    lambda folder: (ESTIMATED_PLAN(folder), MARKERS(folder)), REPO_DELTAS), ALLOWED_FIXTURE)
check("but a user playlist's markers still fail there", census_case(
    lambda folder: (ESTIMATED_PLAN(folder), OTHER_MARKERS(folder)), REPO_DELTAS), "changed: markers:user on 1 playlist")
check("and beside an allowed fixture's", census_case(
    lambda folder: (ESTIMATED_PLAN(folder), MARKERS(folder), OTHER_MARKERS(folder)), REPO_DELTAS),
      "changed: markers:user on 1 playlist (host deltas allowed: markers:fixture on 1 playlist)")
check("a panels run with the bound steps: a fixture's markers allowed", census_case(
    lambda folder: (BOUND_PLAN(folder), MARKERS(folder)), REPO_DELTAS), ALLOWED_FIXTURE)
check("but a user playlist's markers still fail there", census_case(
    lambda folder: (BOUND_PLAN(folder), OTHER_MARKERS(folder)), REPO_DELTAS), "changed: markers:user on 1 playlist")
check("nor does it allow a fixture's content", census_case(
    lambda folder: (BOUND_PLAN(folder), edit_after(lambda lines: set_field(lines, FIXTURE_1, "content", "0" * 64))(folder)),
    REPO_DELTAS), "changed: content:fixture on 1 playlist")
check("a panels run without them: a fixture's markers fail", census_case(
    lambda folder: (PANELS_PLAN(folder), MARKERS(folder)), REPO_DELTAS), "changed: markers:fixture on 1 playlist")
check("bound_steps 0 isn't the bound steps", census_case(
    lambda folder: (plan_is([{"kind": "panels", "bound_steps": 0}])(folder), MARKERS(folder)), REPO_DELTAS),
      "changed: markers:fixture on 1 playlist")
check("listops (censusok's own plan): a fixture's markers fail", census_case(MARKERS, REPO_DELTAS),
      "changed: markers:fixture on 1 playlist")
check("a plain panels line would reach every panels run", census_case(
    lambda folder: (PANELS_PLAN(folder), MARKERS(folder)), "panels markers:fixture\n"), ALLOWED_FIXTURE)
check("panels_bound reaches no panels run without the bound steps", census_case(
    lambda folder: (PANELS_PLAN(folder), MARKERS(folder)), "panels_bound markers:fixture\n"),
      "changed: markers:fixture on 1 playlist")
check("what census_kinds gives", [sorted(report.census_kinds(plan)) for plan in (
    {"trials": [{"kind": "panels", "bound_steps": 1}]}, {"trials": [{"kind": "panels"}, {"kind": "smoke"}]},
    {"trials": [{"kind": "listops", "bound_steps": 1}]}, {"trials": "x"}, None)],
      [["panels", "panels_bound"], ["panels", "smoke"], ["listops"], [], []])

check("what census_active reads", report.census_active(report.read_census(os.path.join(FIXTURES, CENSUS_OK, "census-before.txt"))),
      ("1111111111111111", ""))

# Z1: SimPlaylist's own keys and the jl.browsing keys (census version 4). censusok's spl and jl lines are the same before
# and after, with schema there; each case changes the census after's (or before's), and holds it against an allowances file
# of its own, so what census_spl_allow.txt comes to hold changes none.
NEW_HASH = "f" * 64


def report_sha(text):
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def key_is(word, name, table, vh, when="after"):
    """censusok with one fixed name's line in the census after (or before) set to table and vh."""
    return edit_file("census-%s.txt" % when, lambda lines: [
        "%s key=%s table=%s vh=%s" % (word, name, table, vh) if line.startswith("%s key=%s " % (word, name)) else line
        for line in lines])


def family_is(word, family, **fields):
    """censusok with one family's line in the census after changed in fields."""
    def edit(lines):
        for field, value in fields.items():
            lines = set_field(lines, "%s family=%s " % (word, family), field, value)
        return lines
    return edit_after(edit)


STYLE_ADDED = key_is("spl", "display_style", "configInts", NEW_HASH)
check("an unallowed spl:display_style write reads changed", census_case(STYLE_ADDED), "changed: spl:display_style (added)")
check("a key there before, with another value", census_case(key_is("spl", "columns", "configStrings", NEW_HASH)),
      "changed: spl:columns (changed)")
check("one taken away", census_case(key_is("spl", "display_size", "-", "none")), "changed: spl:display_size (removed)")
check("the same value in another table", census_case(key_is("spl", "display_size", "configStrings",
                                                            hashlib.sha256(b"fixture display_size").hexdigest())),
      "changed: spl:display_size (changed)")
check("allowed by SimPlaylist's allowances file", census_case(STYLE_ADDED, spl="* spl:display_style  the trial's own\n"),
      "untouched (SimPlaylist's own writes allowed: spl:display_style (added))")
check("for the plan's trial kind", census_case(STYLE_ADDED, spl="listops spl:display_style\n"),
      "untouched (SimPlaylist's own writes allowed: spl:display_style (added))")
check("not for another kind", census_case(STYLE_ADDED, spl="panels spl:display_style\n"), "changed: spl:display_style (added)")
check("nor by another key's line", census_case(STYLE_ADDED, spl="* spl:display_size\n* spl:anchors\n"),
      "changed: spl:display_style (added)")
check("the host deltas file can't allow one", census_case(STYLE_ADDED, deltas="* spl:display_style\n"),
      "changed: spl:display_style (added); not read: the host deltas file's line 1: spl:display_style isn't a delta a "
      "control may allow")
check("beside a host delta, each named by its file", census_case(lambda folder: (STYLE_ADDED(folder), MARKERS(folder)),
                                                                 "* markers:fixture\n", spl="* spl:display_style\n"),
      "untouched (host deltas allowed: markers:fixture on 1 playlist) (SimPlaylist's own writes allowed: "
      "spl:display_style (added))")
check("a family's count", census_case(family_is("spl", "anchors", count="3", set=NEW_HASH, values=NEW_HASH)),
      "changed: spl:anchors (count 2 before, 3 after)")
check("its names, the same count", census_case(family_is("spl", "anchors", set=NEW_HASH, values=NEW_HASH)),
      "changed: spl:anchors (other names, the same count)")
check("its values, the same names", census_case(family_is("spl", "anchors", values=NEW_HASH)),
      "changed: spl:anchors (the same names, other values)")
check("the anchors at quit, allowed", census_case(family_is("spl", "anchors", values=NEW_HASH), spl="* spl:anchors\n"),
      "untouched (SimPlaylist's own writes allowed: spl:anchors (the same names, other values))")
check("1.6.x's group cache", census_case(family_is("spl", "v1cache", count="0", set=report_sha(""), values=report_sha(""))),
      "changed: spl:v1cache (count 4 before, 0 after)")
check("a key nothing names", census_case(family_is("spl", "other", count="1", set=NEW_HASH, values=NEW_HASH)),
      "changed: spl:other (count 0 before, 1 after)")
JL_MODE = lambda folder: (key_is("jl", "enabled", "configInts", NEW_HASH)(folder),
                          edit_after(lambda lines: set_field(lines, "config", "jl_browsing", "1"))(folder))
check("jl.browsing.enabled written", census_case(JL_MODE),
      "changed: jl_browsing (rows in config.sqlite, 0 before, 1 after); jl:enabled (added)")
check("no file may allow it", census_case(JL_MODE, spl="* jl:enabled\n"),
      "changed: jl_browsing (rows in config.sqlite, 0 before, 1 after); jl:enabled (added); not read: the SimPlaylist "
      "allowances file's line 1: jl:enabled is a jl.browsing key, which nothing may write with Browsing off")
check("nor the host deltas file", census_case(JL_MODE, deltas="* jl:enabled\n"),
      "changed: jl_browsing (rows in config.sqlite, 0 before, 1 after); jl:enabled (added); not read: the host deltas file's "
      "line 1: jl:enabled isn't a delta a control may allow")
check("an owner key", census_case(key_is("jl", "owner.browser", "configStrings", NEW_HASH)), "changed: jl:owner.browser (added)")
check("a jl.browsing key not on the list", census_case(family_is("jl", "other", count="1", set=NEW_HASH, values=NEW_HASH)),
      "changed: jl:other (count 0 before, 1 after)")
for line, why in (("* markers:fixture\n", "line 1: markers:fixture isn't one of SimPlaylist's own keys, spl:<name> or spl:<family>"),
                  ("* spl:\n", "line 1: spl: isn't one of SimPlaylist's own keys, spl:<name> or spl:<family>"),
                  ("* spl:Display_Style\n", "line 1: spl:Display_Style isn't one of SimPlaylist's own keys, spl:<name> or spl:<family>"),
                  ("spl:anchors\n", "line 1 isn't <trial kind or *> <delta>")):
    check("a line the allowances file may not hold keeps it short of untouched: " + line.strip(), census_case(spl=line),
          "incomplete: the SimPlaylist allowances file's " + why)
check("what it reads", report.read_spl_allow(None), ([], []))
# What leaves it incomplete.
check("a census after with no spl lines", census_case(edit_after(lambda lines: [l for l in lines if not l.startswith("spl ")])),
      "incomplete: the census after has no spl lines")
check("one with no jl lines", census_case(edit_after(lambda lines: [l for l in lines if not l.startswith("jl ")])),
      "incomplete: the census after has no jl lines")
check("a fixed name's line in one census only", census_case(edit_after(
    lambda lines: [l for l in lines if not l.startswith("spl key=display_style ")])),
      "incomplete: the census after has no line for spl:display_style")
check("which an unread doesn't hide", census_case(lambda folder: (edit_after(
    lambda lines: [l for l in lines if not l.startswith("spl key=display_style ")])(folder), STYLE_ADDED(folder),
    key_is("spl", "columns", "configStrings", NEW_HASH)(folder))),
      "changed: spl:columns (changed); not read: the census after has no line for spl:display_style")
check("config.sqlite unread: no spl comparison, only that", census_case(lambda folder: (
    edit_after(lambda lines: set_field(lines, "config", "jl_browsing", "error"))(folder), STYLE_ADDED(folder))),
      "incomplete: config.sqlite's jl.browsing rows: 0 before, error after")
# The migrating scope: a launch whose census before has no schema key, 2.0's first on that profile.
FIRST_LAUNCH = key_is("spl", "schema", "-", "none", when="before")
COLUMNS_IDS = key_is("spl", "columns", "configStrings", NEW_HASH)
check("the first launch's migration, unallowed", census_case(lambda folder: (FIRST_LAUNCH(folder), COLUMNS_IDS(folder))),
      "changed: spl:columns (changed); spl:schema (added)")
check("allowed on a first launch", census_case(lambda folder: (FIRST_LAUNCH(folder), COLUMNS_IDS(folder)),
                                               spl="migrating spl:schema\nmigrating spl:columns\n"),
      "untouched (SimPlaylist's own writes allowed: spl:columns (changed); spl:schema (added))")
check("not on a later one, with schema there before", census_case(COLUMNS_IDS, spl="migrating spl:schema\nmigrating spl:columns\n"),
      "changed: spl:columns (changed)")
check("what census_kinds gives with a census before",
      [sorted(report.census_kinds({"trials": [{"kind": "smoke"}]}, before)) for before in (
          None, report.read_census(os.path.join(FIXTURES, CENSUS_OK, "census-before.txt")),
          dict(report.read_census(os.path.join(FIXTURES, CENSUS_OK, "census-before.txt")),
               spl={"spl:schema": {"key": "schema", "table": "-", "vh": "none"}}),
          dict(report.read_census(os.path.join(FIXTURES, CENSUS_OK, "census-before.txt")), spl={}))],
      [["smoke"], ["smoke"], ["migrating", "smoke"], ["smoke"]])
check("SimPlaylist's keys a census saw", [report.census_spl_keys(c) for c in (
    report.read_census(os.path.join(FIXTURES, CENSUS_OK, "census-before.txt")), None,
    dict(report.read_census(os.path.join(FIXTURES, CENSUS_OK, "census-before.txt")), spl={}))], ["14", "-", "-"])
check("the read of a census line by its code", report.read_census(os.path.join(FIXTURES, CENSUS_OK, "census-before.txt"))["spl"]["spl:anchors"]["count"], "2")
# The repo's file: only lines it may hold, every one SimPlaylist's own, none a jl.browsing key.
SPL_ALLOW_ENTRIES, SPL_ALLOW_PROBLEMS = report.read_spl_allow(report.DEFAULT_SPL_ALLOW)
check("the repo's SimPlaylist allowances file has no line it may not hold", SPL_ALLOW_PROBLEMS, [])
check("and every entry is an spl: code", [delta for _, delta in SPL_ALLOW_ENTRIES if not delta.startswith("spl:")], [])
# Z8: the sweep's removal of 1.6.x's group cache rows is SimPlaylist's own write in any launch past 30 s, and the repo's file
# lets it through, and nothing else beside it.
with open(report.DEFAULT_SPL_ALLOW, encoding="utf-8") as f:
    REPO_SPL_ALLOW = f.read()
check_true("the repo's file allows spl:v1cache for any trial kind", ("*", "spl:v1cache") in SPL_ALLOW_ENTRIES)
V1CACHE_SWEPT = family_is("spl", "v1cache", count="0", set=report_sha(""), values=report_sha(""))
check("so the sweep's removal reads untouched under it", census_case(V1CACHE_SWEPT, spl=REPO_SPL_ALLOW),
      "untouched (SimPlaylist's own writes allowed: spl:v1cache (count 4 before, 0 after))")
check("and a display_style write beside it still changed", census_case(lambda folder: (V1CACHE_SWEPT(folder), STYLE_ADDED(folder)),
                                                                       spl=REPO_SPL_ALLOW),
      "changed: spl:display_style (added) (SimPlaylist's own writes allowed: spl:v1cache (count 4 before, 0 after))")
# The census's fixed names (probe_sandbox.sh's SPL_CENSUS_KEYS) are every key ConfigKeys.h names, and the few others it
# says, so a key added there and not here reads as the "other" family, never unseen: this check fails first.
with open(os.path.join(HERE, "..", "Scripts", "probe_sandbox.sh"), encoding="utf-8") as f:
    CENSUS_KEYS = re.search(r'readonly SPL_CENSUS_KEYS="([^"]*)"', f.read()).group(1).split()
with open(os.path.join(HERE, "..", "..", "..", "core", "simplaylist", "ConfigKeys.h"), encoding="utf-8") as f:
    HELPER_KEYS = [value for name, value in re.findall(r'static const char\* const (k\w+) = "([^"]+)";', f.read())
                   if name != "kPrefix"]
# welcome_seen is ConfigKeys.h's since Z5; the census lists it after schema, where Z1 put it, so its lines keep their order.
CENSUS_EXTRAS = {"schema", "subgroup_height", "active_preset_index"}
check_true("ConfigKeys.h names keys", len(HELPER_KEYS) >= 30)
check("every key ConfigKeys.h names is a fixed name of the census", [k for k in HELPER_KEYS if k not in CENSUS_KEYS], [])
check("and the census names no other but its extras", [k for k in CENSUS_KEYS if k not in HELPER_KEYS and k not in CENSUS_EXTRAS], [])
check("each once", len(CENSUS_KEYS), len(set(CENSUS_KEYS)))
check_true("no fixed name falls in a family", not any(k.startswith(("scroll_anchor.", "group_cache.")) for k in CENSUS_KEYS))

# In the report: a section and, for anything but untouched, a flag.
census_ok_launches, census_ok_text = label_report("censusok")
check_true("the census section", "## Profile census" in census_ok_text)
check_true("untouched, in a line", "Profile untouched: 1 of 1 launch." in census_ok_text)
check_true("its row, with SimPlaylist's keys before, at the plan's end and after (Z1)",
           "| listops r1 app | 4 | 4 | 1 | 0 | 14, 14, 14 | untouched |" in census_ok_text)
check_true("the allowances it read", "SimPlaylist's own writes allowed, from census_spl_allow.txt:" in census_ok_text)
check_true("nothing flagged", "## Flags\n\nNone." in census_ok_text)
census_bad_launches, census_bad_text = label_report("censusbad")
check_true("the bad one's row, from a probe build with no spl_keys", "| listops r1 app | 4 | 4 | 0 | 0 | 14, -, 14 | changed: keys:user on 1 playlist |" in census_bad_text)
check_true("and its flag", "- listops r1 app: profile census changed: keys:user on 1 playlist" in census_bad_text.split("## Flags")[1])
check_true("no GUID hash in the report", "2222222222222222" not in census_bad_text and "aaaaaaaaaaaaaaaa" not in census_ok_text)
for arguments, wanted in ((["--census-verdict", os.path.join(FIXTURES, CENSUS_OK)], (0, "untouched")),
                          (["--census-verdict", os.path.join(FIXTURES, CENSUS_BAD)], (0, "changed: keys:user on 1 playlist")),
                          (["--census-verdict", os.path.join(FIXTURES, "nothing-here")], (1, "")),
                          (["--census-verdict", os.path.join(FIXTURES, CENSUS_OK), "--host-deltas",
                            os.path.join(FIXTURES, "no-such-file")], (1, "")),
                          (["--census-verdict", os.path.join(FIXTURES, CENSUS_OK), "--spl-allow",
                            os.path.join(FIXTURES, "no-such-file")], (1, "")),
                          (["--census-verdict", os.path.join(FIXTURES, CENSUS_OK), "--spl-allow",
                            os.path.join(FIXTURES, CENSUS_OK, "plan.json")], (0, "incomplete: the SimPlaylist allowances "
                                                                               "file's line 1 isn't <trial kind or *> <delta>"))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: " + " ".join(a[-24:] for a in arguments), (done.returncode, done.stdout.strip()), wanted)

# The panels trial's bound steps (W2): boundok is bound-pair.txt's launch passing every check of the bound verdict, mixedok
# bound-mixed.txt's passing the mixed verdict's. Each failing case is a copy with one condition broken, as p7-design.md
# lists them (section 4, W2); the negative control's shape, panels that follow the active playlist, fails on what they show.
BOUND_OK = "boundok.panels.r1.app.a1"
MIXED_OK = "mixedok.panels.r1.app.a1"
BOUND_EDITS_OK = "boundedits.bound-10k.r1.app.a1"
B_LAYOUT = "Two visible panels side by side, bound to the 10k and the 50k fixture"
B_RAN = "Every bound step ran and settled"
B_SHOWN = "Each panel shows the playlist its jl_bind names, with text_ok 1, at every bound step"
B_BAND = "Each panel's band names its playlist above the column header: scroll_top is band_h plus header_h (W7)"
B_SWITCH = "The switch and an edit of the active playlist leave both panels as they were"
B_EDIT = "An edit of the 10k fixture reaches only its panel, as an edit"
B_SELECT = "A selection in the active playlist changes neither panel's; one through the 50k fixture's panel only its own"
B_UNDO = "Cmd+Z in the 10k fixture's panel undoes its edit, and not the active playlist's"
B_QUEUE = "Q in the 50k fixture's panel queues its own tracks"
B_K7 = "S differs from each bound panel's rows in view, so text_ok can fail (K7)"
B_DRAG = ("A drag from the 50k fixture's panel, S active, archives no indices but its source and ref; one from the 10k "
          "fixture's, its playlist active, its indices (D220)")
B_PUT_BACK = "Put back: the fixtures as they were, S gone, the window's image kept"
M_LAYOUT = "Two visible panels side by side, one Active and one bound to the 10k fixture"
M_SHOWN = "Each panel shows its own playlist, with text_ok 1, at every bound step"
M_BAND = "The bound panel's band names its playlist above the column header, and the Active panel has none (W7)"
M_REOPEN = "The Active panel never reopens on bound edits"
M_PROPERTIES = "Properties follow first responder (W6)"
M_CLICK = "Properties follow a click in the bound panel, its view first responder (W6)"
M_UNDO_PROPERTIES = "Properties follow the selection Cmd+Z puts back in the bound panel (W6)"
M_EDIT = "Properties follow an edit of the bound panel's own playlist, its view first responder (W6)"
M_KEEP = "Properties keep the bound panel's tracks through a selection in the active playlist, its view first responder (W6)"


def bound_failing(folder, kind, change):
    launch = report.verdict_launch(os.path.join(FIXTURES, folder))
    change(launch)
    return report.bound_failures(launch, kind)


def mixed_failing_all(change):
    """Every mixed check that fails, gated or not: from W6 the same as the verdict's (K6's Properties half is gated)."""
    launch = report.verdict_launch(os.path.join(FIXTURES, MIXED_OK))
    change(launch)
    return [what for what, passed, _ in report.mixed_checks(launch) if not passed]


def panel_set(step, i, **fields):
    def change(launch):
        next(l for l in launch.panel_lines if l.get("step") == step and l.get("i") == str(i)).update(fields)
    return change


def bound_set(step, **fields):
    def change(launch):
        next(r for r in launch.bound_steps if r.get("step") == step).update(fields)
    return change


def both(*changes):
    def change(launch):
        for one in changes:
            one(launch)
    return change


check("bound: the verdict", report.bound_verdict(os.path.join(FIXTURES, BOUND_OK), "bound"), "pass")
check("bound: every check is there", [w for w, _, _ in report.bound_checks(report.verdict_launch(os.path.join(FIXTURES, BOUND_OK)))],
      [B_LAYOUT, B_RAN, B_SHOWN, B_BAND, B_SWITCH, B_EDIT, B_SELECT, B_UNDO, B_QUEUE, B_K7, B_DRAG, B_PUT_BACK])
check("bound: side by side, not stacked", bound_failing(BOUND_OK, "bound", panel_set("bound_start", 1, frame_px="0,1324,2056,1276")),
      [B_LAYOUT])
check("bound: a panel hidden, which plays no part then", bound_failing(BOUND_OK, "bound", panel_set("bound_start", 1, hidden="1")),
      [B_LAYOUT, "Each panel shows the playlist its jl_bind names"])
check("bound: both bound to one fixture", bound_failing(BOUND_OK, "bound", panel_set("bound_start", 1, bind_ref="f10k"))[:2],
      [B_LAYOUT, "Each panel shows the playlist its jl_bind names"])
check("bound: a panel showing S at the switch", bound_failing(BOUND_OK, "bound", panel_set("switch", 0, ref="scratch")),
      [B_SHOWN, B_SWITCH])
check("bound: a panel with no line at a step", bound_failing(BOUND_OK, "bound", lambda launch: launch.panel_lines.remove(
    next(l for l in launch.panel_lines if l.get("step") == "queue_bound" and l.get("i") == "1"))), [B_SHOWN])
check("bound: text_ok 0 at one step", bound_failing(BOUND_OK, "bound", panel_set("focus_bound", 1, text_ok="0")), [B_SHOWN])
check("bound: text_ok - (no compared text, as the Playing column alone gave) at one step",
      bound_failing(BOUND_OK, "bound", panel_set("switch", 0, text_ok="-")), [B_SHOWN])
check("bound: the switch changing a panel's count", bound_failing(BOUND_OK, "bound", panel_set("switch", 1, count="20")), [B_SWITCH])
check("bound: its top", bound_failing(BOUND_OK, "bound", panel_set("switch", 0, top_index="0")), [B_SWITCH])
check("bound: an edit of the active playlist moving a panel's rows", bound_failing(BOUND_OK, "bound",
                                                                                  panel_set("edit_active", 0, rows_hash="ff" * 8)), [B_SWITCH])
check("bound: or opening it again", bound_failing(BOUND_OK, "bound", panel_set("edit_active", 1, opens="2")), [B_SWITCH])
check("bound: S never made active", bound_failing(BOUND_OK, "bound", bound_set("switch", active="other")), [B_SWITCH])
check("bound: the 10k fixture's edit not in its panel", bound_failing(BOUND_OK, "bound", panel_set("edit_bound", 0, count="10000")),
      [B_EDIT])
check("bound: in the other panel too", bound_failing(BOUND_OK, "bound", panel_set("edit_bound", 1, count="50001")), [B_EDIT])
check("bound: as a reopen, not an edit", bound_failing(BOUND_OK, "bound", panel_set("edit_bound", 0, opens="2")), [B_EDIT])
check("bound: with no draw", bound_failing(BOUND_OK, "bound", panel_set("edit_bound", 0, draws="0")), [B_EDIT])
check("bound: a selection in S reaching a panel", bound_failing(BOUND_OK, "bound", panel_set("select_active", 1, sel="3")), [B_SELECT])
check("bound: the 50k fixture's panel selecting 4", bound_failing(BOUND_OK, "bound", panel_set("select_bound", 1, sel="4")), [B_SELECT])
check("bound: and the other panel with it", bound_failing(BOUND_OK, "bound", panel_set("select_bound", 0, sel="5")), [B_SELECT])
check("bound: Cmd+Z leaving the 10k fixture's edit", bound_failing(BOUND_OK, "bound", panel_set("undo_bound", 0, count="10001")),
      [B_UNDO])
check("bound: Cmd+Z reaching S", bound_failing(BOUND_OK, "bound", bound_set("undo_bound", s_count="20")), [B_UNDO])
check("bound: Q queueing S's tracks", bound_failing(BOUND_OK, "bound", bound_set("queue_bound", queue_f50k="0", queue_s="5")), [B_QUEUE])
check("bound: or four", bound_failing(BOUND_OK, "bound", bound_set("queue_bound", queue="4", queue_f50k="4")), [B_QUEUE])
check("bound: S the same as a panel's rows (K7)", bound_failing(BOUND_OK, "bound", panel_set("switch", 0, s_differs="0")), [B_K7])
check("bound: no index S and a panel both have, so nothing compared (K7)",
      bound_failing(BOUND_OK, "bound", panel_set("switch", 1, s_differs="-")), [B_K7])
# K6, D220's writer side: the 50k fixture's panel's drag with S active archives no indices, but its source and ref; the 10k
# fixture's, once its playlist is active, its indices.
check("bound: the drag off the active playlist keeping its indices (D220)",
      bound_failing(BOUND_OK, "bound", bound_set("drag_bound", drag_indices="5")), [B_DRAG])
check("bound: or with no indices array at all", bound_failing(BOUND_OK, "bound", bound_set("drag_bound", drag_indices="none")),
      [B_DRAG])
check("bound: or without its sourceRef", bound_failing(BOUND_OK, "bound", bound_set("drag_bound", drag_ref="none")), [B_DRAG])
check("bound: or naming S as its source (a panel showing the active playlist)",
      bound_failing(BOUND_OK, "bound", bound_set("drag_bound", drag_source="scratch", drag_ref="scratch")), [B_DRAG])
check("bound: or taken with its own playlist active", bound_failing(BOUND_OK, "bound", bound_set("drag_bound", drag_active="f50k")),
      [B_DRAG])
check("bound: or with no paths", bound_failing(BOUND_OK, "bound", bound_set("drag_bound", drag_paths="0")), [B_DRAG])
check("bound: the 10k fixture's drag, its playlist active, with no indices",
      bound_failing(BOUND_OK, "bound", bound_set("drag_bound_active", drag_indices="0")), [B_DRAG])
check("bound: or taken while it wasn't active", bound_failing(BOUND_OK, "bound", bound_set("drag_bound_active", drag_active="scratch")),
      [B_DRAG])
check("bound: a probe from before W5, with no drag_* fields", bound_failing(BOUND_OK, "bound", lambda launch: [
    r.pop(k, None) for r in launch.bound_steps for k in ("drag_indices", "drag_source", "drag_ref", "drag_paths", "drag_active")]),
      [B_DRAG])
check("bound: nor the drag steps", bound_failing(BOUND_OK, "bound", lambda launch: launch.bound_steps.__setitem__(
    slice(None), [r for r in launch.bound_steps if not r.get("step", "").startswith("drag_")]))[:2], [B_RAN, B_DRAG])
check("bound: a fixture not put back", bound_failing(BOUND_OK, "bound", bound_set("put_back", f10k_order="ff" * 8)), [B_PUT_BACK])
check("bound: S left", bound_failing(BOUND_OK, "bound", bound_set("put_back", s_count="21")), [B_PUT_BACK])
check("bound: no window image after put_back", bound_failing(BOUND_OK, "bound", lambda launch: launch.panels_pngs.pop()), [B_PUT_BACK])
check("bound: a step not driven", bound_failing(BOUND_OK, "bound", bound_set("edit_active", driven="0", why="no_scratch")), [B_RAN])
check("bound: one that didn't settle", bound_failing(BOUND_OK, "bound", bound_set("queue_bound", settle="timeout")), [B_RAN])
check("bound: one missing", bound_failing(BOUND_OK, "bound", lambda launch: launch.bound_steps.pop(3))[:1], [B_RAN])
check("bound: focus_active may find no Active panel, and only that", bound_failing(BOUND_OK, "bound",
                                                                                  bound_set("focus_active", why="not_first_responder")),
      [B_RAN])
check("bound: a probe from before W2", bound_failing(BOUND_OK, "bound", lambda launch: launch.bound_steps.clear()),
      ["The bound steps ran"])
# W7's band (D224): each bound panel's names its playlist, and the list starts under band and column header.
check("bound: a panel with no band at one step", bound_failing(BOUND_OK, "bound", panel_set("switch", 1, band="-", band_h="0.00",
                                                                                             scroll_top="28.00")), [B_BAND])
# BC-F: a band -refreshBand never set prints band=- with its height, as the state starts unset (not Name, the zero).
check("bound: a band that was never refreshed (band=-, its height there)", bound_failing(BOUND_OK, "bound",
                                                                                         panel_set("switch", 1, band="-")),
      [B_BAND])
check("mixed: the bound panel's band never refreshed", bound_failing(MIXED_OK, "mixed", panel_set("queue_bound", 1, band="-")),
      [M_BAND])
check("bound: a band with no height", bound_failing(BOUND_OK, "bound", panel_set("edit_bound", 0, band_h="0.00",
                                                                                 scroll_top="28.00")), [B_BAND])
check("bound: the band over the list (scroll_top the header's alone)", bound_failing(BOUND_OK, "bound",
                                                                                     panel_set("bound_start", 0, scroll_top="28.00")),
      [B_BAND])
check("bound: the list a point off", bound_failing(BOUND_OK, "bound", panel_set("put_back", 1, scroll_top="57.00")), [B_BAND])
check("bound: \"Playlist not found\" over a fixture that's there", bound_failing(BOUND_OK, "bound",
                                                                                panel_set("undo_bound", 1, band="not_found")),
      [B_BAND])
check("bound: a probe from before W7 (band=- band_h=-, no header_h)", bound_failing(BOUND_OK, "bound", lambda launch: [
    (line.update(band="-", band_h="-", scroll_top="28.00"), line.pop("header_h", None)) for line in launch.panel_lines]),
      [B_BAND])
check("bound: the header hidden (Rows, Grid): the list under the band alone passes", bound_failing(BOUND_OK, "bound", lambda launch: [
    line.update(header_h="0.00", header_hidden="1", scroll_top="28.00") for line in launch.panel_lines]), [])
check("bound: no line at all for the band to read", report.bound_band_check(
    report.verdict_launch(os.path.join(FIXTURES, BOUND_OK)), (7, 8))[0], False)


def follows_active(launch):
    """The negative control's shape (K1): a build with the bound steps and no binding, whose panels show the active playlist."""
    counts = {"bound_start": "4000", "put_back": "4000"}
    for line in launch.panel_lines:
        if line.get("step") not in report.BOUND_STEPS:
            continue
        record = report.bound_step_record(launch, line["step"])
        line.update(ref=record.get("active", "-"), text_ok="0", count=counts.get(line["step"], record.get("s_count", "-")),
                    rows_hash="dd" * 8)


negative = bound_failing(BOUND_OK, "bound", follows_active)
check_true("bound: the negative control fails on what the panels show", B_SHOWN in negative and B_SWITCH in negative)
check_true("bound: on the switch, and the edit's", B_EDIT in negative and B_UNDO in negative)
check("mixed: the verdict", report.bound_verdict(os.path.join(FIXTURES, MIXED_OK), "mixed"), "pass")
check("mixed: every check is there", [w for w, _, _ in report.mixed_checks(report.verdict_launch(os.path.join(FIXTURES, MIXED_OK)))],
      [M_LAYOUT, B_RAN, M_SHOWN, M_BAND, M_REOPEN, M_PROPERTIES, M_CLICK, M_UNDO_PROPERTIES, M_EDIT, M_KEEP])
check("mixed: both panels bound", bound_failing(MIXED_OK, "mixed", panel_set("bound_start", 0, bind_ref="f10k"))[:1], [M_LAYOUT])
check("mixed: the Active panel not following the switch", bound_failing(MIXED_OK, "mixed", panel_set("switch", 0, ref="other")),
      [M_SHOWN])
check("mixed: the bound panel following it", bound_failing(MIXED_OK, "mixed", panel_set("switch", 1, ref="scratch")), [M_SHOWN])
# W7: the bound panel's band, and none on the Active panel, whose frames are as before.
check("mixed: the bound panel with no band", bound_failing(MIXED_OK, "mixed", panel_set("queue_bound", 1, band="-", band_h="0.00",
                                                                                        scroll_top="28.00")), [M_BAND])
check("mixed: a band on the Active panel", bound_failing(MIXED_OK, "mixed", panel_set("select_active", 0, band="name",
                                                                                     band_h="28.00", scroll_top="56.00")),
      [M_BAND])
check("mixed: the Active panel's list moved down", bound_failing(MIXED_OK, "mixed", panel_set("bound_start", 0, scroll_top="56.00")),
      [M_BAND])
check("mixed: the Active panel reopening on the 10k fixture's edit",
      bound_failing(MIXED_OK, "mixed", both(*[panel_set(step, 0, opens="3") for step in report.BOUND_STEPS[3:10]])), [M_REOPEN])
check("mixed: or on its undo", bound_failing(MIXED_OK, "mixed", both(*[panel_set(step, 0, opens="3")
                                                                        for step in report.BOUND_STEPS[6:10]])), [M_REOPEN])
check("mixed: no edit to reopen on", bound_failing(MIXED_OK, "mixed", bound_set("edit_bound", f10k_count="10000")), [M_REOPEN])
# K6: the Properties half is W6's, and from W6 the verdict gates on it: each case below fails that check and the verdict
# (bound_failing), and nothing is left ungated.
check("mixed: Properties staying with the Active panel", bound_failing(MIXED_OK, "mixed", bound_set("focus_bound",
                                                                                                    selection="3")),
      [M_PROPERTIES])
check("mixed: which the verdict gates on from W6 (K6): no check left ungated", report.UNGATED_CHECKS, ())
check("mixed: Properties staying with the Active panel, every check", mixed_failing_all(bound_set("focus_bound",
                                                                                                 selection="3")),
      [M_PROPERTIES])
check("mixed: two selections of one size tell nothing", bound_failing(MIXED_OK, "mixed", both(
    panel_set("focus_bound", 1, sel="3"), bound_set("focus_bound", selection="3"))), [M_PROPERTIES])
check("mixed: the bound panel setting an empty selection", bound_failing(MIXED_OK, "mixed", bound_set(
    "focus_bound", selection="0")), [M_PROPERTIES])
check("mixed: nothing selected in it and nothing in Properties tells nothing (as undo_bound leaves it)",
      bound_failing(MIXED_OK, "mixed", both(panel_set("focus_bound", 1, sel="0"), bound_set("focus_bound", selection="0"))),
      [M_PROPERTIES])
check("mixed: nor another count than focus_bound's 5", bound_failing(MIXED_OK, "mixed", both(
    panel_set("focus_bound", 1, sel="4"), bound_set("focus_bound", selection="4"))), [M_PROPERTIES])
check("mixed: focus_active must run, and the verdict gates on its running and on Properties",
      bound_failing(MIXED_OK, "mixed", bound_set("focus_active", driven="0", why="no_panel")), [B_RAN, M_PROPERTIES])
# A1: the 5 must have reached the bound panel before the focus change, with Properties not showing them yet, or the check
# can't tell the first responder change from the selection's arrival.
check("mixed: the selection not yet in the bound panel at the focus change", bound_failing(MIXED_OK, "mixed", bound_set(
    "focus_bound", pre_sel="3")), [M_PROPERTIES])
check("mixed: Properties showing the 5 before the focus change (set while not first responder, K10)", bound_failing(
    MIXED_OK, "mixed", bound_set("focus_bound", pre_selection="5")), [M_PROPERTIES])
check("mixed: Properties before the focus change unread", bound_failing(MIXED_OK, "mixed", bound_set(
    "focus_bound", pre_selection="-")), [M_PROPERTIES])
check("mixed: a probe from before the poll, with neither recorded (nor at select_bound or edit_bound)", bound_failing(
    MIXED_OK, "mixed", lambda launch: [r.pop(k, None) for r in launch.bound_steps for k in ("pre_sel", "pre_selection")]),
      [M_PROPERTIES, M_CLICK, M_EDIT, M_KEEP])
# D209's other half (the W6 review): the bound panel's own selection changing while its view is first responder. The
# click: select_bound makes the panel first responder before it, as the app's -[NSWindow sendEvent:] does, so the clicked
# 5 reach Properties only through the selection change (the panel's controller).
check("mixed: Properties left where becoming first responder put them, before the click", bound_failing(
    MIXED_OK, "mixed", bound_set("select_bound", selection="0")), [M_CLICK, M_UNDO_PROPERTIES])
check("mixed: which is every check that fails then", mixed_failing_all(bound_set("select_bound", selection="0")),
      [M_CLICK, M_UNDO_PROPERTIES])
check("mixed: Properties showing 5 before the click tells nothing", bound_failing(MIXED_OK, "mixed", bound_set(
    "select_bound", pre_selection="5")), [M_CLICK])
check("mixed: Properties before the click unread", bound_failing(MIXED_OK, "mixed", bound_set(
    "select_bound", pre_selection="-")), [M_CLICK])
check("mixed: a probe from before the click's first responder, with neither recorded at select_bound", bound_failing(
    MIXED_OK, "mixed", lambda launch: [report.bound_step_record(launch, "select_bound").pop(k, None)
                                       for k in ("pre_sel", "pre_selection")]), [M_CLICK])
check("mixed: a click that didn't give the bound panel the 5 tells nothing, nor does its Cmd+Z", bound_failing(
    MIXED_OK, "mixed", both(panel_set("select_bound", 1, sel="4"), bound_set("select_bound", selection="4"))),
      [M_CLICK, M_UNDO_PROPERTIES])
check("mixed: the click not driven", bound_failing(MIXED_OK, "mixed", bound_set(
    "select_bound", driven="0", why="not_first_responder")), [B_RAN, M_CLICK])
# Cmd+Z, the panel still first responder: the undo point's selection (edit_bound's, from before the click) reaches
# Properties through the list's reopen (PanelController::landed).
check("mixed: Properties keeping the clicked 5 after Cmd+Z", bound_failing(MIXED_OK, "mixed", bound_set(
    "undo_bound", selection="5")), [M_UNDO_PROPERTIES])
check("mixed: Cmd+Z leaving the bound panel's 5 tells nothing", bound_failing(MIXED_OK, "mixed", both(
    panel_set("undo_bound", 1, sel="5"), bound_set("undo_bound", selection="5"))), [M_UNDO_PROPERTIES])
check("mixed: Properties not read at undo_bound", bound_failing(MIXED_OK, "mixed", bound_set(
    "undo_bound", selection="-")), [M_UNDO_PROPERTIES])
check("mixed: Cmd+Z not driven", bound_failing(MIXED_OK, "mixed", bound_set(
    "undo_bound", driven="0", why="key_not_taken")), [B_RAN, M_UNDO_PROPERTIES])
# W6f: edit_bound makes the bound panel first responder, then adds a track at its top, selected: the panel's set after an
# edit the session builds on (PanelSide::editFinished) moves Properties from pre_selection to its selection.
check("mixed: Properties left where becoming first responder put them, after the edit", bound_failing(
    MIXED_OK, "mixed", bound_set("edit_bound", selection="0")), [M_EDIT])
check("mixed: which is every check that fails then", mixed_failing_all(bound_set("edit_bound", selection="0")), [M_EDIT])
check("mixed: Properties showing another count after the edit", bound_failing(
    MIXED_OK, "mixed", bound_set("edit_bound", selection="3")), [M_EDIT])
check("mixed: an edit that didn't grow the bound panel's selection tells nothing", bound_failing(MIXED_OK, "mixed", both(
    panel_set("edit_bound", 1, sel="0"), bound_set("edit_bound", selection="0"))), [M_EDIT])
check("mixed: nor one that grew it by two", bound_failing(MIXED_OK, "mixed", both(
    panel_set("edit_bound", 1, sel="2"), bound_set("edit_bound", selection="2"))), [M_EDIT])
check("mixed: Properties already showing the count after the edit before it tells nothing", bound_failing(
    MIXED_OK, "mixed", bound_set("edit_bound", pre_selection="1")), [M_EDIT])
check("mixed: Properties before the edit unread", bound_failing(MIXED_OK, "mixed", bound_set(
    "edit_bound", pre_selection="-")), [M_EDIT])
check("mixed: a probe from before W6f, with neither recorded at edit_bound (so nothing made the bound panel first "
      "responder before select_active)", bound_failing(
    MIXED_OK, "mixed", lambda launch: [report.bound_step_record(launch, "edit_bound").pop(k, None)
                                       for k in ("pre_sel", "pre_selection")]), [M_EDIT, M_KEEP])
check("mixed: the edit not driven", bound_failing(MIXED_OK, "mixed", bound_set(
    "edit_bound", driven="0", why="not_first_responder")), [B_RAN, M_REOPEN, M_EDIT, M_KEEP])
# The W6f review: the bound panel first responder from edit_bound on, select_active selects S's rows 0-2 through the host.
# The core stores the active playlist's selection again after a change there while any holder tracks, so the Active
# panel lets go of tracking at the bound panel's set (PanelSelection::letGoOfTracking) and Properties keeps the
# bound panel's count.
check("mixed: Properties showing S's 3 after the selection in the active playlist (the core's refresh over the set)",
      bound_failing(MIXED_OK, "mixed", bound_set("select_active", selection="3")), [M_KEEP])
check("mixed: which is every check that fails then", mixed_failing_all(bound_set("select_active", selection="3")), [M_KEEP])
check("mixed: Properties showing another count", bound_failing(MIXED_OK, "mixed", bound_set(
    "select_active", selection="0")), [M_KEEP])
check("mixed: Properties not read at select_active", bound_failing(MIXED_OK, "mixed", bound_set(
    "select_active", selection="-")), [M_KEEP])
check("mixed: S's rows not selected in the Active panel tells nothing", bound_failing(MIXED_OK, "mixed", panel_set(
    "select_active", 0, sel="0")), [M_KEEP])
check("mixed: the bound panel holding as many as S's tells nothing", bound_failing(MIXED_OK, "mixed", both(
    panel_set("select_active", 1, sel="3"), bound_set("select_active", selection="3"))), [M_KEEP])
check("mixed: the bound panel's selection unread", bound_failing(MIXED_OK, "mixed", panel_set(
    "select_active", 1, sel="-")), [M_KEEP])
check("mixed: the selection not driven", bound_failing(MIXED_OK, "mixed", bound_set(
    "select_active", driven="0", why="too_short")), [B_RAN, M_KEEP])
check("mixed: a drag step not driven fails the steps' check", bound_failing(MIXED_OK, "mixed", bound_set(
    "drag_bound_active", driven="0", why="no_window")), [B_RAN])
check("mixed: the negative control fails on what the panels show",
      bound_failing(MIXED_OK, "mixed", follows_active)[:1], [M_SHOWN])
check("the bound verdict on the mixed layout", report.bound_verdict(os.path.join(FIXTURES, MIXED_OK), "bound")[:5], "fail:")
check("no panels trial", report.bound_verdict(os.path.join(FIXTURES, "knobok.knob.r1.app.a1"), "bound"),
      "fail: no panels trial in this launch")
check("a panels launch from before W2", report.bound_verdict(os.path.join(FIXTURES, "panelsok.panels.r1.app.a1"), "bound"),
      "fail: The bound steps ran")
check_true("the summary's binds and bound steps", report.panels_summary(os.path.join(FIXTURES, BOUND_OK)).endswith(
    "; bound steps: 13 of 13 settled; binds: 0 guid/braces/f10k, 1 guid/braces/f50k"))
check("the summary's binds, mixed", report.panels_summary(os.path.join(FIXTURES, MIXED_OK)).split("; binds: ")[1],
      "0 active/-/-, 1 guid/braces/f10k")
check_true("no binds in a classic launch's summary", "binds" not in report.panels_summary(os.path.join(FIXTURES, "panelsok.panels.r1.app.a1")))
old_binds = report.verdict_launch(os.path.join(FIXTURES, "panelsok.panels.r1.app.a1"))
for line in old_binds.panel_lines:
    line["bind"] = "unknown"
check("a 7e6fc44 probe's binds, braces lost: only bind=", report.panels_binds_text(old_binds), "0 unknown, 1 unknown")
bound_launches, bound_text = label_report("boundok")
check_true("bound: the section", "## Bound panels" in bound_text and "### panels r1 app, layout pair" in bound_text)
check_true("bound: its verdict", "The bound verdict: pass." in bound_text)
check_true("bound: a check's row", "| %s | pass | s_differs at switch: panel 0 1, panel 1 1 |" % B_K7 in bound_text)
check_true("bound: the steps table", "| queue_bound | ok | 1 | - | 1 | scratch | 21 | 10000 | 50000 | 1010101010101010 | "
           "5050505050505050 | 0 | 5 | 0 | 5 | 0 | 3 | 0 | - | - | - | - | - | - | - |" in bound_text)
check_true("bound: the steps table has what each drag read back",
           "| drag_bound | ok | 1 | - | 1 | f10k | 21 | 10000 | 50000 | 1010101010101010 | 5050505050505050 | 0 | 5 | 0 | 5 | "
           "0 | 0 | 0 | - | - | 0 | f50k | f50k | 5 | scratch |" in bound_text)
check_true("mixed: the steps table has what the bound panel and Properties held before the focus change",
           "| focus_bound | ok | 1 | - | 1 | scratch | 21 | 10000 | 50000 | 1010101010101010 | 5050505050505050 | 0 | 0 | 0 | 0 | "
           "0 | 5 | 0 | 5 | 3 | - | - | - | - | - |" in label_report("mixedok")[1])
check_true("bound: the panels table", "| edit_bound | 0 | guid | braces | f10k | f10k | 10001 | 8001 | 0 | 1 | -1 | 1 | "
           "a0a0a0a0a0a0a0a0 | 1 | 1 | 1 | name | 28.00 | 28.00 | 56.00 |" in bound_text)
check_true("bound: the band's row", "| %s | pass | at every bound step; at bound_start panel 0 band=name, scroll_top 56.00 = "
           "band_h 28.00 + header_h 28.00, panel 1 band=name, scroll_top 56.00 = band_h 28.00 + header_h 28.00 |" % B_BAND
           in bound_text)
check_true("bound: the panels trial's own flags have none for the bound steps", "## Flags\n\nNone." in bound_text)
broken = bound_launches[0]
panel_set("switch", 0, ref="scratch")(broken)
check_true("bound: a failing check is flagged", "the bound verdict, panels r1 app: %s" % B_SHOWN in
           report.build_report("boundok", [broken], 0).split("## Flags")[1])
check_true("mixed: the section", "The mixed verdict: pass." in label_report("mixedok")[1])
check_true("the legend says where pre_sel and pre_selection are (W6f)", "pre_sel and pre_selection are what a panel and "
           "Properties held before the step acted: at edit_bound (both layouts)" in bound_text and
           "at select_bound (both layouts)" in bound_text)
mixed_broken = label_report("mixedok")[0][0]
bound_set("focus_bound", selection="3")(mixed_broken)
mixed_broken_text = report.build_report("mixedok", [mixed_broken], 0)
check_true("mixed: the Properties half failing (W6 gates it): the verdict fails, and the row says FAIL",
           "The mixed verdict: FAIL." in mixed_broken_text and "| %s | FAIL |" % M_PROPERTIES in mixed_broken_text)
check_true("mixed: and it's flagged", "the mixed verdict, panels r1 app: %s" % M_PROPERTIES in
           mixed_broken_text.split("## Flags")[1])
# The ungated mark itself, for a later step's check: with Properties ungated again, as from W5 to W6, the verdict passes,
# the row says why, and nothing is flagged.
saved_ungated = report.UNGATED_CHECKS
report.UNGATED_CHECKS = (M_PROPERTIES,)
try:
    ungated_text = report.build_report("mixedok", [mixed_broken], 0)
    check_true("an ungated check failing: the verdict passes and says why the row isn't gated",
               "The mixed verdict: pass." in ungated_text and "| %s | fail, not gated yet |" % M_PROPERTIES in ungated_text)
    check_true("and nothing flagged for it", "the mixed verdict, panels r1 app" not in ungated_text.split("## Flags")[1])
finally:
    report.UNGATED_CHECKS = saved_ungated

# --edits --bound (W2): boundedits passes; each failing case breaks one thing.
BE_RAN = "The trial ran to its end, every step settled"
BE_PANEL = "The panel showed the 10k fixture, and all of it, with the 50k fixture active throughout"
BE_X1 = "The full replace held X1's rule (D11)"
BE_BACK = "Each put back left the list as it was"


def bound_edits_failing(change):
    launch = report.verdict_launch(os.path.join(FIXTURES, BOUND_EDITS_OK))
    report.analyse_launch(launch)
    trial = report.bound_edits_trial_of(launch)
    change(trial)
    return [what for what, passed, _ in report.bound_edits_checks(launch, trial) if not passed]


check("bound edits: the verdict", report.bound_edits_verdict(os.path.join(FIXTURES, BOUND_EDITS_OK)), "pass")
check("bound edits: nothing failing", bound_edits_failing(lambda trial: None), [])
check("bound edits: the panel showing the active playlist", bound_edits_failing(
    lambda trial: trial.edits_bound[2].update(panel_ref="f50k", panel_count="50000", target_count="50000")), [BE_PANEL])
check("bound edits: the target made active", bound_edits_failing(lambda trial: trial.edits_bound[0].update(active="f10k")),
      [BE_PANEL])
check("bound edits: the panel behind its playlist", bound_edits_failing(lambda trial: trial.edits_bound[1].update(panel_count="10000")),
      [BE_PANEL])
check("bound edits: a probe from before W2", bound_edits_failing(lambda trial: trial.edits_bound.clear()), [BE_PANEL])
check("bound edits: the replace grouped too late", bound_edits_failing(lambda trial: trial.edit_steps[0].update(to_grouped=60.0)),
      [BE_X1])
check("bound edits: no flush took it", bound_edits_failing(lambda trial: [trial.edit_steps[0].pop(k) for k in
                                                                         ("to_flush", "to_grouped", "to_whole")]), [BE_X1])
check("bound edits: a put back not as it was", bound_edits_failing(lambda trial: trial.put_backs[1].update(same="0")), [BE_BACK])
check("bound edits: one missing", bound_edits_failing(lambda trial: trial.put_backs.pop()), [BE_BACK])
check("bound edits: a step that timed out", bound_edits_failing(lambda trial: trial.end_fields.update(status="timeout")), [BE_RAN])


# W4: a bound edit's flush marks b_edits and no h_* mark (D207). The fixture's flushes are b_edits only, so the step's
# flush, and with it X1's timing, is found by b_edits alone.
def bound_edits_without(name):
    launch = report.verdict_launch(os.path.join(FIXTURES, BOUND_EDITS_OK))
    launch.events = [e for e in launch.events if e.name != name]
    report.analyse_launch(launch)
    return [what for what, passed, _ in report.bound_edits_checks(launch) if not passed]


check("bound edits: the fixture's flushes are b_edits only", sorted({e.name for e in report.verdict_launch(
    os.path.join(FIXTURES, BOUND_EDITS_OK)).events if e.name in report.FLUSH_MARKS}), ["b_edits"])
check("bound edits: with no b_edits no flush took the replace", bound_edits_without("b_edits"), [BE_X1])
check_true("b_edits perturbs a trial and redraws the view as an item mark does",
           "b_edits" in report.PERTURBING and "b_edits" in report.REDRAWS_WHOLE_VIEW)
check("bound edits: none in a launch", report.bound_edits_checks(report.verdict_launch(os.path.join(FIXTURES, BOUND_OK)))[0][:2],
      ("The bound edits ran", False))
bound_edits_launches, bound_edits_text = label_report("boundedits")
check_true("bound edits: the section", "### bound-10k r1 app, the bound edits" in bound_edits_text and
           "The bound edits verdict: pass." in bound_edits_text)
check_true("bound edits: the other replaces shown, not judged", any(
    line.startswith("| bound-10k | replace through playlist_update_content | 1 | 10000 to 50000 |") and line.endswith("| not judged |")
    for line in bound_edits_text.splitlines()))
check_true("bound edits: the same count's", any(
    line.startswith("| bound-10k | replace with as many tracks | 1 | 10000 to 10000 |") and line.endswith("| not judged |")
    for line in bound_edits_text.splitlines()))
check_true("bound edits: three put backs, one trial", "| bound-10k | put it back | 3 |" in bound_edits_text and
           "Put back as it was, track for track: 1 of 1 trials." in bound_edits_text)
check_true("bound edits: the full replace judged", any(
    line.startswith("| bound-10k | replace the whole list | 1 | 10000 to 50000 |") and line.endswith("| 1 of 1 |")
    for line in bound_edits_text.splitlines()))
check_true("bound edits: nothing flagged", "## Flags\n\nNone." in bound_edits_text)
for arguments, wanted in ((["--bound-verdict", os.path.join(FIXTURES, BOUND_OK)], (0, "pass")),
                          (["--mixed-verdict", os.path.join(FIXTURES, MIXED_OK)], (0, "pass")),
                          (["--mixed-verdict", os.path.join(FIXTURES, BOUND_OK)], (0, "fail: " + M_LAYOUT)),
                          (["--bound-edits-verdict", os.path.join(FIXTURES, BOUND_EDITS_OK)], (0, "pass")),
                          (["--bound-verdict", os.path.join(FIXTURES, "nothing-here")], (1, "")),
                          (["--bound-edits-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: %s %s" % (arguments[0], arguments[1][-24:]),
          (done.returncode, done.stdout.strip()[:len(wanted[1])]), wanted)
check("the bound edits' steps' names", (report.EDIT_STEPS[8], report.EDIT_STEPS[9]),
      ("replace through playlist_update_content", "replace with as many tracks"))

# The router trial (W12, measure_open_path.sh --router): routerok passes every check, its Finder step in W13's shape (a
# finder_role_skip in each part, no act). Each failing case is a copy of it with one thing broken, W12's Finder step too.
ROUTER_OK = "routerok.router.r1.app.a1"
ROUTER_FINDER = report.ROUTER_STEP_CHECKS["finder"]


def router_case(change=None):
    """The router verdict of a copy of routerok after change(folder)."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, ROUTER_OK)
        shutil.copytree(os.path.join(FIXTURES, ROUTER_OK), copied)
        if change:
            change(copied)
        return report.router_verdict(copied)


def router_events(edit):
    return edit_file("events-1.tsv", edit)


def router_step_field(step, field, value):
    """routerok with field= set to value on that step's record."""
    def edit(lines):
        return [" ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
                if line.startswith("# router_step") and ("step=%s " % step) in line else line for line in lines]
    return router_events(edit)


router_launch = report.verdict_launch(os.path.join(FIXTURES, ROUTER_OK))
router_results = {what: passed for what, passed, _ in report.router_checks(router_launch)}
check("router: the verdict", router_case(), "pass")
check("router: every step's record read", [r.get("step") for r in router_launch.router_steps], list(report.ROUTER_STEPS))
check("router: the recorders' lines", [(tag, fields.get("playlist"), fields.get("item")) for tag, fields in router_launch.recorded],
      [("router_start", "nowplaying", "37"), ("router_start", "nowplaying", "37"), ("router_start", "nowplaying", "7"),
       ("router_start", "nowplaying", "0"), ("router_start", "nowplaying", "0")])
check("router: the Finder step passes from W13", router_results[ROUTER_FINDER], True)
check("router: nothing left ungated since W13", report.ROUTER_UNGATED, ())
check("router: every check passes", [what for what, passed in router_results.items() if not passed], [])
check("router: the Finder step's marks", report.finder_marks_of(router_launch), (4, 0))
check("router: the forks on main, from router_fork", report.router_forks(router_launch),
      [(12.0, 0, 37), (3.0, 0, 37), (40.0, 0, 7), (12.0, 0, 0), (12.0, 0, 0)])


def router_w12_finder(lines):
    """W12's Finder step, the negative control: the policy acts in each part and nothing skips."""
    out = []
    for line in lines:
        fields = line.split("\t")
        if len(fields) == 6 and fields[1] == "finder_role_skip":
            out.append("\t".join([fields[0], "finder_exit", fields[2], "1", "1", "0"]))
        elif line.startswith("# router_step") and "step=finder " in line:
            out.append(line.split(" ok=")[0] + " ok=0 why=policy_acted playing=0 guard_stops=0 acts_np_append=1 "
                       "acts_browser_append=1 acts_np_send=1 acts_browser_send=1 target_made=1")
        else:
            out.append(line)
    return out


check("router: W12's Finder step, the policy acting on the role playlists, fails it now", router_case(router_events(router_w12_finder)),
      "fail: " + ROUTER_FINDER)
check("router: a Finder record that passes with the policy acting under it fails", router_case(router_events(
    lambda lines: [l.replace("ok=0 why=policy_acted", "ok=1 why=-") if l.startswith("# router_step") and "step=finder " in l
                   else l for l in router_w12_finder(lines)])),
      "fail: " + ROUTER_FINDER)
check("router: a Finder record that passes with a part not skipped fails", router_case(router_events(
    lambda lines: [l for l in lines if not (l.split("\t")[1:2] == ["finder_role_skip"] and l.startswith("6499500000"))])),
      "fail: " + ROUTER_FINDER)
check("router: a Finder record that says no fails, whatever the marks", router_case(router_step_field("finder", "ok", "0")),
      "fail: " + ROUTER_FINDER)
check("router: a step that failed", router_case(router_step_field("fork1", "ok", "0")),
      "fail: " + report.ROUTER_STEP_CHECKS["fork1"])
check("router: a step with no record", router_case(router_events(
    lambda lines: [l for l in lines if not (l.startswith("# router_step") and "step=cleanup " in l)])),
      "fail: The trial ran each of its steps; " + report.ROUTER_STEP_CHECKS["cleanup"])
check("router: a trial that didn't end", router_case(router_events(lambda lines: [l for l in lines if not l.startswith("# trial_end")])),
      "fail: The trial ran each of its steps; Nothing played: no guard stop, nothing playing at any step (K2)")
check("router: a guard stop", router_case(router_events(
    lambda lines: lines + ["# guard\t8000000000\tstop why=starting"])),
      "fail: Nothing played: no guard stop, nothing playing at any step (K2)")
check("router: something playing at a step", router_case(router_step_field("queue", "playing", "1")),
      "fail: Nothing played: no guard stop, nothing playing at any step (K2)")
check("router: a Play recorded at the Browser", router_case(router_events(
    lambda lines: [l.replace("playlist=nowplaying item=7", "playlist=browser item=7") for l in lines])),
      "fail: Every Play the router made was recorded, never started, and at Now Playing")
check("router: a default action of SimPlaylist's own", router_case(router_events(
    lambda lines: lines + ["# default_action\t8000000000\tplaylist=browser item=3"])),
      "fail: No default action or play/pause of SimPlaylist's own reached the host")
check("router: the plan's pin not Browsing on", router_case(router_events(
    lambda lines: [l.replace("jl.browsing.enabled=1", "jl.browsing.enabled=0") for l in lines])),
      "fail: The plan pinned Browsing on (jl.browsing.enabled 1)")
check("router: a probe build from before W12 pins no mode", router_case(router_events(
    lambda lines: [l.replace(" jl.browsing.enabled=1", "") for l in lines])),
      "fail: The plan pinned Browsing on (jl.browsing.enabled 1)")
check("router: a launch with no router trial", report.router_verdict(os.path.join(FIXTURES, BOUND_EDITS_OK)),
      "fail: The router trial ran")
# W16: Option+Return's Show in Browser, launch 1's key_show, after browser_undo; its record also counts the main-menu items
# on Option+Return (K14), which must be none whatever the record says.
ROUTER_KEY_SHOW = report.ROUTER_STEP_CHECKS["key_show"]
check("router: key_show comes after browser_undo, then key_delete (S43), before the Finder step (W16)",
      report.ROUTER_STEPS[report.ROUTER_STEPS.index("browser_undo") + 1:report.ROUTER_STEPS.index("finder")],
      ("key_show", "key_delete"))
check("router: key_show passes in routerok", router_results[ROUTER_KEY_SHOW], True)
check("router: a Show that didn't happen", router_case(router_step_field("key_show", "ok", "0")), "fail: " + ROUTER_KEY_SHOW)
check("router: a main-menu item on Option+Return fails key_show, whatever its record says",
      router_case(router_step_field("key_show", "menu_keys", "1")), "fail: " + ROUTER_KEY_SHOW)
check("router: a key_show record with no menu_keys fails it", router_case(router_events(
    lambda lines: [l.replace(" menu_keys=0", "") if l.startswith("# router_step") and "step=key_show " in l else l
                   for l in lines])),
      "fail: " + ROUTER_KEY_SHOW)
check("router: no key_show record", router_case(router_events(
    lambda lines: [l for l in lines if not (l.startswith("# router_step") and "step=key_show " in l)])),
      "fail: The trial ran each of its steps; " + ROUTER_KEY_SHOW)
# BC-F: K11's marks in mode 1, which the mode-0 census gate rests on; the router launch must show them.
# 12 property writes since S21 (U2-2): launch 1's key_show has no Browser panel in view, so its Show, and that write, is gone.
check("router: the marks counted in routerok", report.router_write_marks_of(router_launch), (1, 12))
check("router: the marks check passes in routerok", router_results[report.ROUTER_MARKS_CHECK], True)
check("router: no router_lock install marked", router_case(router_events(
    lambda lines: [l for l in lines if "\trouter_lock\t" not in l])), "fail: " + report.ROUTER_MARKS_CHECK)
check("router: an uninstall alone isn't an install", router_case(router_events(
    lambda lines: [l.replace("\trouter_lock\t259\t1\t", "\trouter_lock\t259\t2\t") for l in lines])),
    "fail: " + report.ROUTER_MARKS_CHECK)
check("router: no router_prop marked", router_case(router_events(
    lambda lines: [l for l in lines if "\trouter_prop\t" not in l])), "fail: " + report.ROUTER_MARKS_CHECK)
# BC-F: browser_undo as K18 has it: the band plain or the first Show's label after Cmd+Z, never the second's.
ROUTER_UNDO = report.ROUTER_STEP_CHECKS["browser_undo"]
check("router: browser_undo passes with the first Show's label (the host's undo restored the origin too)",
      router_case(router_events(lambda lines: [
          l.replace("label_second=1 holds_after_undo=0 band=plain", "label_second=0 holds_after_undo=1 band=first")
          if l.startswith("# router_step") and "step=browser_undo " in l else l for l in lines])), "pass")
check("router: browser_undo with the second Show's label fails, whatever its record says",
      router_case(router_step_field("browser_undo", "band", "second")), "fail: " + ROUTER_UNDO)
check("router: a browser_undo band from before BC-F (label) fails", router_case(router_step_field("browser_undo", "band", "label")),
      "fail: " + ROUTER_UNDO)
# W18b: launch 1's panel follows the active playlist and has no band, so its browser_undo says "-" for the band shown.
check("router: launch 1's browser_undo with a band shown fails (W18b)",
      router_case(router_step_field("browser_undo", "band_undo_ok", "1")), "fail: " + ROUTER_UNDO)
check("router: a launch 1 browser_undo from before W18b fails", router_case(router_events(lambda lines: [
    l.replace(" band_undo_ok=- band_redo_ok=-", "") if l.startswith("# router_step") and "step=browser_undo " in l else l
    for l in lines])), "fail: " + ROUTER_UNDO)

# BC-F: mode_off's record must say no panel kept its echo when Browsing went off.
ROUTER_MODE_OFF = report.ROUTER_STEP_CHECKS["mode_off"]
check("router: mode_off passes in routerok, its echoes=0 read", router_results[ROUTER_MODE_OFF], True)
check("router: a panel that kept its echo fails mode_off, whatever its record says",
      router_case(router_step_field("mode_off", "echoes", "1")), "fail: " + ROUTER_MODE_OFF)
check("router: a mode_off record with no echoes (a probe from before BC-F) fails it", router_case(router_events(
    lambda lines: [l.replace(" echoes=0", "") if l.startswith("# router_step") and "step=mode_off " in l else l
                   for l in lines])), "fail: " + ROUTER_MODE_OFF)

router_launches, router_text = label_report("routerok")
check_true("router: the report's section", "## Router" in router_text and "The router verdict: pass." in router_text)
check_true("router: the Finder step gated, passing, with its marks",
           "| %s | pass | playing=0 guard_stops=0 acts_np_append=0 " % ROUTER_FINDER in router_text and
           "target_made=0; marks: 4 finder_role_skip, 0 finder_exit acted or cleared |" in router_text)
check_true("router: nothing shown as not gated", "fail, not gated yet" not in router_text)
check_true("router: the forks' times", "Forks on main (router_fork): 12.0 ms (result 0, item 37), 3.0 ms (result 0, item 37), "
           "40.0 ms (result 0, item 7)" in router_text)
check_true("router: no router flag for a passing launch", "the router verdict fails" not in router_text)
check_true("router: its pin of the mode pins no display style", "Display style, pinned" not in router_text and
           report.pinned_style(router_launches[0]) is None)
check("router: a launch with no router trial isn't flagged",
      report.router_flags([report.verdict_launch(os.path.join(FIXTURES, BOUND_EDITS_OK))]), [])
with tempfile.TemporaryDirectory() as folder:
    copied = os.path.join(folder, ROUTER_OK)
    shutil.copytree(os.path.join(FIXTURES, ROUTER_OK), copied)
    router_step_field("fork1", "ok", "0")(copied)
    check("router: a failing launch is flagged", report.router_flags([report.verdict_launch(copied)]),
          [" r0 : the router verdict fails: " + report.ROUTER_STEP_CHECKS["fork1"]])
for arguments, wanted in ((["--router-verdict", os.path.join(FIXTURES, ROUTER_OK)], (0, "pass")),
                          (["--router-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: %s %s" % (arguments[0], arguments[1][-24:]), (done.returncode, done.stdout.strip()), wanted)

# The router trial's second launch (W15, role-trio.txt's panels, trial_begin's panels=1): routerok's r2 passes every check,
# with its own steps. Each failing case is a copy of it with one thing broken.
ROUTER_PANELS_OK = "routerok.router.r2.app.a1"
ROUTER_ALL_PLAYS = ("fail: Every Play the router made was recorded, never started, and at Now Playing; No default action or "
                    "play/pause of SimPlaylist's own reached the host")


def router_panels_case(change=None):
    """The router verdict of a copy of routerok's panels launch after change(folder)."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, ROUTER_PANELS_OK)
        shutil.copytree(os.path.join(FIXTURES, ROUTER_PANELS_OK), copied)
        if change:
            change(copied)
        return report.router_verdict(copied)


panels_launch = report.verdict_launch(os.path.join(FIXTURES, ROUTER_PANELS_OK))
panels_checks = report.router_checks(panels_launch)
check("router panels: the verdict", router_panels_case(), "pass")
check("router panels: read as the panels' launch, launch 1 not",
      (report.router_panels_of(report.router_trial_of(panels_launch)), report.router_panels_of(report.router_trial_of(router_launch))),
      (True, False))
check("router panels: every step's record read", [r.get("step") for r in panels_launch.router_steps], list(report.ROUTER_PANEL_STEPS))
check("router panels: a check for each of its steps, none of launch 1's",
      [what for what, _, _ in panels_checks][2:2 + len(report.ROUTER_PANEL_STEPS)],
      [report.ROUTER_PANEL_STEP_CHECKS[step] for step in report.ROUTER_PANEL_STEPS])
check("router panels: every check passes", [what for what, passed, _ in panels_checks if not passed], [])
check("router panels: the recorders' lines, each key's Play at Now Playing",
      [(tag, fields.get("playlist"), fields.get("item")) for tag, fields in panels_launch.recorded],
      [("router_start", "nowplaying", "3"), ("router_start", "nowplaying", "3"), ("router_start", "nowplaying", "7")])
check("router panels: the Q step's queue_map mark", report.queue_map_marks_of(panels_launch), 1)
check("router panels: the forks on main, from router_fork", report.router_forks(panels_launch),
      [(11.0, 0, 3), (2.0, 0, 3), (38.0, 0, 7)])
check("router panels: Return reaching the Browser's default action", router_panels_case(router_events(
    lambda lines: [l.replace("# router_start\t3010000000\tplaylist=nowplaying item=3",
                             "# default_action\t3010000000\tplaylist=browser item=3") for l in lines])),
      ROUTER_ALL_PLAYS)
check("router panels: Space toggling instead", router_panels_case(router_events(
    lambda lines: lines + ["# play_pause\t8000000000\tplaying=0 paused=0"])),
      "fail: No default action or play/pause of SimPlaylist's own reached the host")
ROUTER_PANEL_UNDO = report.ROUTER_PANEL_STEP_CHECKS["browser_undo"]
for field in ("band_undo_ok", "band_redo_ok"):
    check("router panels: browser_undo with %s=0 fails (W18b)" % field,
          router_panels_case(router_step_field("browser_undo", field, "0")), "fail: " + ROUTER_PANEL_UNDO)
    check("router panels: browser_undo with %s=- fails (W18b)" % field,
          router_panels_case(router_step_field("browser_undo", field, "-")), "fail: " + ROUTER_PANEL_UNDO)
no_fields = report.verdict_launch(os.path.join(FIXTURES, ROUTER_PANELS_OK))
for record in no_fields.router_steps:
    if record.get("step") == "browser_undo":
        record.pop("band_undo_ok")
        record.pop("band_redo_ok")
check_true("router panels: a browser_undo from before W18b fails, and says so", next(
    (not passed and evidence.endswith("; no band_undo_ok or band_redo_ok: a probe build from before W18b"))
    for what, passed, evidence in report.router_checks(no_fields) if what == ROUTER_PANEL_UNDO))
check("router panels: a key step that failed", router_panels_case(router_step_field("key_space", "ok", "0")),
      "fail: " + report.ROUTER_PANEL_STEP_CHECKS["key_space"])
check("router panels: Q's record passing with no queue_map mark under it", router_panels_case(router_events(
    lambda lines: [l for l in lines if l.split("\t")[1:2] != ["queue_map"]])),
      "fail: " + report.ROUTER_PANEL_STEP_CHECKS["key_queue"])
check("router panels: a queue_map mark that found fewer rows than tracks", router_panels_case(router_events(
    lambda lines: [l.replace("queue_map\t259\t5\t5\t6", "queue_map\t259\t5\t3\t6") for l in lines])),
      "fail: " + report.ROUTER_PANEL_STEP_CHECKS["key_queue"])
check("router panels: one of its steps with no record", router_panels_case(router_events(
    lambda lines: [l for l in lines if not (l.startswith("# router_step") and "step=np_undo " in l)])),
      "fail: The trial ran each of its steps; " + report.ROUTER_PANEL_STEP_CHECKS["np_undo"])
check("router panels: something playing at a key step", router_panels_case(router_step_field("key_return", "playing", "1")),
      "fail: Nothing played: no guard stop, nothing playing at any step (K2)")
check_true("router panels: launch 1's records don't pass as the panels' launch", router_case(router_events(
    lambda lines: [l.replace(" mode=1", " mode=1 panels=1") if l.startswith("# trial_begin") else l for l in lines]))
    .startswith("fail: The trial ran each of its steps; " + report.ROUTER_PANEL_STEP_CHECKS["panels"]))
check("router panels: launch 2's records don't pass as launch 1", router_panels_case(router_events(
    lambda lines: [l.replace(" panels=1", "") if l.startswith("# trial_begin") else l for l in lines])).split(";")[0],
      "fail: The trial ran each of its steps")
check_true("router panels: both launches in the label's report, the second named",
           router_text.count("The router verdict: pass.") == 2 and router_text.count("(with role-trio.txt's panels)") == 1)
# S21 (U2-2): key_show in both launches, judged by whether a Browser panel was in view: none in launch 1, one in launch 2.
ROUTER_PANEL_KEY_SHOW = report.ROUTER_PANEL_STEP_CHECKS["key_show"]
check("router panels: key_show after key_queue (S21), then S43's three, before cleanup",
      report.ROUTER_PANEL_STEPS[report.ROUTER_PANEL_STEPS.index("key_queue") + 1:],
      ("key_show", "key_delete", "browser_drop", "no_links", "cleanup"))
check("router: launch 1's key_show with a Browser panel in view fails (S21)",
      router_case(router_step_field("key_show", "browser_panel", "1")), "fail: " + ROUTER_KEY_SHOW)
check("router: a launch 1 key_show record from before S21 fails", router_case(router_events(
    lambda lines: [l.replace(" browser_panel=0", "") if l.startswith("# router_step") and "step=key_show " in l else l
                   for l in lines])), "fail: " + ROUTER_KEY_SHOW)
check("router panels: launch 2's key_show with no Browser panel in view fails (S21)",
      router_panels_case(router_step_field("key_show", "browser_panel", "0")), "fail: " + ROUTER_PANEL_KEY_SHOW)
check("router panels: a Show that didn't happen", router_panels_case(router_step_field("key_show", "ok", "0")),
      "fail: " + ROUTER_PANEL_KEY_SHOW)
check("router panels: a main-menu item on Option+Return fails it too",
      router_panels_case(router_step_field("key_show", "menu_keys", "1")), "fail: " + ROUTER_PANEL_KEY_SHOW)
check_true("router panels: the Q step with its mark", "| %s | pass | " % report.ROUTER_PANEL_STEP_CHECKS["key_queue"] in router_text
           and "; marks: 1 queue_map with the 5 tracks |" in router_text)
# S43's K1: Backspace in a plain playlist's panel, the Browser's tracks kept and the drops, and the host's menus.
ROUTER_KEY_DELETE = report.ROUTER_STEP_CHECKS["key_delete"]
ROUTER_BROWSER_DROP = report.ROUTER_PANEL_STEP_CHECKS["browser_drop"]
check("router: a Backspace that removed nothing fails key_delete", router_case(router_step_field("key_delete", "ok", "0")),
      "fail: " + ROUTER_KEY_DELETE)
check("router: in the panels' launch too", router_panels_case(router_step_field("key_delete", "ok", "0")),
      "fail: " + ROUTER_KEY_DELETE)
check("router: a launch from before S43's K1 has no key_delete", router_case(router_events(
    lambda lines: [l for l in lines if not (l.startswith("# router_step") and "step=key_delete " in l)])),
      "fail: The trial ran each of its steps; " + ROUTER_KEY_DELETE)
check("router panels: a drop that moved fails browser_drop", router_panels_case(router_step_field("browser_drop", "ok", "0")),
      "fail: " + ROUTER_BROWSER_DROP)
check("router panels: no browser_drop record", router_panels_case(router_events(
    lambda lines: [l for l in lines if not (l.startswith("# router_step") and "step=browser_drop " in l)])),
      "fail: The trial ran each of its steps; " + ROUTER_BROWSER_DROP)
# S43's K6: no links in a window without a jl_search.
ROUTER_NO_LINKS = report.ROUTER_PANEL_STEP_CHECKS["no_links"]
check("router panels: a link with no jl_search fails no_links", router_panels_case(router_step_field("no_links", "ok", "0")),
      "fail: " + ROUTER_NO_LINKS)
check("router panels: a launch from before S43's K6 has no no_links", router_panels_case(router_events(
    lambda lines: [l for l in lines if not (l.startswith("# router_step") and "step=no_links " in l)])),
      "fail: The trial ran each of its steps; " + ROUTER_NO_LINKS)
check("router: the host's menus, in words", report.router_menu_line(panels_launch),
      "The host's menus, not gated (menu_keys, S43): main-menu items on Backspace or Forward Delete: Remove:cmd+backspace. With "
      "the Browser active and its panel focused, Remove, Cut and Crop in the main menu (1 enabled): Remove:1, Cut:1, Crop:1; the "
      "host's items in its track menu: Playback_Statistics, Properties.")
check("router: the host's menus in each launch's report", router_text.count("The host's menus, not gated (menu_keys, S43)"), 2)
check("router: an enabled Remove in the main menu is reported, not gated", router_case(router_events(
    lambda lines: [l.replace("edit_enabled=Remove:1", "edit_enabled=Remove:0") for l in lines])), "pass")
no_menus = report.verdict_launch(os.path.join(FIXTURES, ROUTER_PANELS_OK))
no_menus.menu_keys = {"opt_return": "0", "titles": "-"}
check("router: nothing said of the menus for a launch from before S43's K1", report.router_menu_line(no_menus), "")
no_menus.menu_keys = {"opt_return": "0", "titles": "-", "delete_keys": "-", "edit_enabled": "none", "ctx_items": "none"}
check("router: no item on the keys, and no panel that shows the Browser", report.router_menu_line(no_menus),
      "The host's menus, not gated (menu_keys, S43): main-menu items on Backspace or Forward Delete: none. With the Browser active "
      "and its panel focused, Remove, Cut and Crop in the main menu (1 enabled): not read, no panel shows the Browser; the host's "
      "items in its track menu: not read, no panel shows the Browser.")
check_true("router panels: its forks' times", "Forks on main (router_fork): 11.0 ms (result 0, item 3), 2.0 ms (result 0, item 3), "
           "38.0 ms (result 0, item 7)" in router_text)

# The roles trial (W13, measure_open_path.sh --roles): rolesok is a passing pair, part 1 then part 2, with the census
# between them, and from W14 launch 3 (a fresh copy with role-pair.txt and Browsing off, the panels trial). Each failing
# case is a copy of the three with one thing broken in one of them.
ROLES_FIRST, ROLES_SECOND, ROLES_THIRD = "rolesok.roles.r1.app.a1", "rolesok.roles.r2.app.a1", "rolesok.roles.r3.app.a1"


def roles_case(first_change=None, second_change=None, swap=False, third_change=None, third=True):
    """The roles verdict of a copy of rolesok after the changes; third False leaves launch 3 out."""
    with tempfile.TemporaryDirectory() as folder:
        copies = []
        names = ((ROLES_FIRST, first_change), (ROLES_SECOND, second_change)) + (((ROLES_THIRD, third_change),) if third else ())
        for name, change in names:
            copied = os.path.join(folder, name)
            shutil.copytree(os.path.join(FIXTURES, name), copied)
            if change:
                change(copied)
            copies.append(copied)
        if swap:
            copies[0], copies[1] = copies[1], copies[0]
        return report.roles_verdict(*copies)


def roles_step_field(step, field, value):
    """A roles launch with field= set to value on that step's record."""
    def edit(lines):
        return [" ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
                if line.startswith("# roles_step") and ("step=%s " % step) in line else line for line in lines]
    return edit_file("events-1.tsv", edit)


def roles_check_text(part, step):
    return report.ROLES_STEP_CHECKS[(part, step)]


roles_first = report.verdict_launch(os.path.join(FIXTURES, ROLES_FIRST))
roles_second = report.verdict_launch(os.path.join(FIXTURES, ROLES_SECOND))
roles_third = report.verdict_launch(os.path.join(FIXTURES, ROLES_THIRD))
roles_results = report.roles_checks(roles_first, roles_second, roles_third)
check("roles: the verdict", roles_case(), "pass")
check("roles: every check passes", [what for what, passed, _ in roles_results if not passed], [])
check("roles: the checks, both parts' steps, the four across them, the scan's panels and launch 3's five", len(roles_results),
      4 * 2 + len(report.ROLES_STEPS[1]) + len(report.ROLES_STEPS[2]) + 4 + 1 + 5)
check("roles: launch 3's checks are the role panels' with Browsing off", [what for what, _, _ in roles_results][-5:],
      ["Launch 3: " + what for what, _, _ in report.role_panels_checks(roles_third)])
check("roles: with no launch 3 it fails on that alone", roles_case(third=False), "fail: " + report.ROLES_THIRD_RAN)
check("roles: a scan record from before W14, with no panel fields", roles_case(second_change=edit_file(
    "events-1.tsv", lambda lines: [l.split(" role_panels=")[0] if "step=scan " in l else l for l in lines])),
      "fail: " + report.ROLES_SCAN_PANELS)
check("roles: the Browser panel showing another playlist", roles_case(second_change=roles_step_field(
    "scan", "panel_browser", "9" * 16)), "fail: " + report.ROLES_SCAN_PANELS)
check("roles: or no Now Playing panel", roles_case(second_change=roles_step_field("scan", "panel_nowplaying", "-")),
      "fail: " + report.ROLES_SCAN_PANELS)
check("roles: or one role panel", roles_case(second_change=roles_step_field("scan", "role_panels", "1")),
      "fail: " + report.ROLES_SCAN_PANELS)
check("roles: launch 3 with a panel showing a playlist", roles_case(third_change=edit_file(
    "events-1.tsv", lambda lines: [l.replace("band=browsing_off", "band=browser") if "step=header i=0 " in l else l
                                   for l in lines])),
      "fail: Launch 3: At each of the four steps both role panels say Browsing is off over an empty list (D226)")
check("roles: launch 3 whose census changed", roles_case(third_change=edit_after(
    lambda lines: [l.replace("markers=" + "99" * 32, "markers=" + "98" * 32) for l in lines])).startswith(
    "fail: Launch 3: The census: profile untouched"), True)
check("roles: launch 3 with Browsing pinned on", roles_case(third_change=edit_file(
    "events-1.tsv", lambda lines: [l.replace("jl.browsing.enabled=0", "jl.browsing.enabled=1") for l in lines])).startswith(
    "fail: Launch 3: The probe pinned Browsing off at launch (jl.browsing.enabled 0)"), True)
check("roles: each part's records read", ([r.get("step") for r in roles_first.roles_steps],
                                           [r.get("step") for r in roles_second.roles_steps]),
      (list(report.ROLES_STEPS[1]), list(report.ROLES_STEPS[2])))
check("roles: the roles lines", (len(roles_first.roles_lines), roles_second.roles_lines[0].get("copy")), (1, "c" * 16))
check("roles: the first state line", roles_second.first_state, {"playlists": "7", "is_playing": "0"})
check("roles: what it notes, not gated", report.roles_notes(roles_first, roles_second),
      ["The recycler kept the role tag on the restored Browser (p7-design 11 item 7): yes.",
       "Playlists loaded at on_init in part 2 (p7-design 11 item 5): yes, 7 at on_init, 7 at the scan."])
check("roles: a step that failed in part 1, the restore untagged", roles_case(
    first_change=lambda folder: (roles_step_field("restore", "ok", "0")(folder),
                                 roles_step_field("restore", "restored_tag", "0")(folder))),
      "fail: " + roles_check_text(1, "restore"))
check("roles: K3's re-link in part 2", roles_case(second_change=roles_step_field("k3_on", "ok", "0")),
      "fail: " + roles_check_text(2, "k3_on"))
check("roles: a copy_finder record that passes with no detect under it fails", roles_case(second_change=edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if "\tfinder_detect\t" not in l])),
      "fail: " + roles_check_text(2, "copy_finder"))
check("roles: nor with no role skip under it", roles_case(second_change=edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if "\tfinder_role_skip\t" not in l])),
      "fail: " + roles_check_text(2, "copy_finder"))
check("roles: nor with the policy acting", roles_case(second_change=edit_file(
    "events-1.tsv", lambda lines: [l.replace("\tfinder_exit\t259\t3\t", "\tfinder_exit\t259\t1\t") for l in lines])),
      "fail: " + roles_check_text(2, "copy_finder"))
check("roles: a step with no record", roles_case(second_change=edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if not (l.startswith("# roles_step") and "step=k3_show " in l)])),
      "fail: Part 2: the trial ran each of its steps; " + roles_check_text(2, "k3_show"))
check("roles: a part that didn't end", roles_case(first_change=edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# trial_end")])),
      "fail: Part 1: the trial ran each of its steps; Part 1: nothing played: no guard stop, nothing playing at any step (K2)")
check("roles: a guard stop in part 2", roles_case(second_change=edit_file(
    "events-1.tsv", lambda lines: lines + ["# guard\t8000000000\tstop why=starting"])),
      "fail: Part 2: nothing played: no guard stop, nothing playing at any step (K2)")
check("roles: something playing at a step", roles_case(first_change=roles_step_field("show2", "playing", "1")),
      "fail: Part 1: nothing played: no guard stop, nothing playing at any step (K2)")
check("roles: a Play recorded", roles_case(first_change=edit_file(
    "events-1.tsv", lambda lines: lines + ["# router_start\t8000000000\tplaylist=nowplaying item=0"])),
      "fail: Part 1: no Play recorded, and no default action or play/pause of SimPlaylist's own reached the host")
check("roles: part 2's pin not Browsing on", roles_case(second_change=edit_file(
    "events-1.tsv", lambda lines: [l.replace("jl.browsing.enabled=1", "jl.browsing.enabled=0") for l in lines])),
      "fail: Part 2: the plan pinned Browsing on (jl.browsing.enabled 1)")
check("roles: the launches the other way round", roles_case(swap=True).split("; ")[:2],
      ["fail: Part 1: the roles trial ran", "Part 2: the roles trial ran"])
check("roles: a launch with no roles trial", report.roles_verdict(os.path.join(FIXTURES, ROUTER_OK), os.path.join(FIXTURES, ROLES_SECOND),
                                                                    os.path.join(FIXTURES, ROLES_THIRD)).split("; ")[0],
      "fail: Part 1: the roles trial ran")
check("roles: the startup scan found another Browser", roles_case(second_change=edit_file(
    "events-1.tsv", lambda lines: [l.replace("browser=b2b2b2b2b2b2b2b2 nowplaying", "browser=b3b3b3b3b3b3b3b3 nowplaying")
                                   if l.startswith("# roles\t") else l for l in lines])),
      "fail: Part 2's startup scan found what part 1 left: the same Browser, Now Playing and copy, the copy's properties, "
      "the Browser's count and the playlist count")
check("roles: or the copy's properties changed across the restart", roles_case(second_change=edit_file(
    "events-1.tsv", lambda lines: [l.replace("copy_props=0123456789abcdef", "copy_props=fedcba9876543210")
                                   if l.startswith("# roles\t") else l for l in lines])),
      "fail: Part 2's startup scan found what part 1 left: the same Browser, Now Playing and copy, the copy's properties, "
      "the Browser's count and the playlist count")
ROLES_NEW = "Between the launches: index.txt has 3 new GUIDs, the Browser's, Now Playing's and the copy's, each with its props file"
ROLES_KEPT_CHECK = "Between the launches: the copy's props file as part 1 left it"
check("roles: the census after part 1 missing the copy", roles_case(first_change=edit_after(
    lambda lines: [l.replace("guids=7", "guids=6") for l in lines if " gh=" + "c" * 16 + " " not in l])),
      "fail: " + ROLES_NEW + "; " + ROLES_KEPT_CHECK)
check("roles: a new playlist with no props file", roles_case(first_change=edit_after(
    lambda lines: [l.replace("dump=" + "e1" * 32, "dump=none") for l in lines])),
      "fail: " + ROLES_NEW)
check("roles: a new playlist the roles line doesn't name", roles_case(first_change=edit_after(
    lambda lines: [l.replace("gh=" + "d" * 16, "gh=" + "9" * 16) for l in lines])),
      "fail: " + ROLES_NEW)
check("roles: the copy's props file changed between the launches", roles_case(second_change=edit_file(
    "census-before.txt", lambda lines: [l.replace("dump=" + "f1" * 32, "dump=" + "f9" * 32) for l in lines])),
      "fail: " + ROLES_KEPT_CHECK)
check("roles: no census after part 1", roles_case(first_change=lambda folder: os.remove(os.path.join(folder, "census-after.txt"))),
      "fail: " + ROLES_NEW + "; " + ROLES_KEPT_CHECK)
check("roles: cleanup left another count", roles_case(second_change=roles_step_field("cleanup", "count", "5")),
      "fail: Part 2's cleanup left the playlist count part 1 started with")
with tempfile.TemporaryDirectory() as folder:
    copied = os.path.join(folder, ROLES_FIRST)
    shutil.copytree(os.path.join(FIXTURES, ROLES_FIRST), copied)
    roles_step_field("restore", "restored_tag", "0")(copied)
    check("roles: and says no when it didn't", report.roles_notes(report.verdict_launch(copied), roles_second)[0],
          "The recycler kept the role tag on the restored Browser (p7-design 11 item 7): no.")
roles_launches, roles_text = label_report("rolesok")
check_true("roles: the report's section", "## Roles" in roles_text and "The roles verdict: pass." in roles_text)
check_true("roles: its notes", "Playlists loaded at on_init in part 2 (p7-design 11 item 5): yes" in roles_text)
check_true("roles: no flag for a passing pair", "the roles verdict fails" not in roles_text)
check("roles: the pair from the label's launches", [l.name for l in report.roles_pair(roles_launches)], [ROLES_FIRST, ROLES_SECOND])
check("roles: and launch 3", report.roles_third(roles_launches).name, ROLES_THIRD)
check_true("roles: launch 3 in the section", "Launch 3: The census: profile untouched" in roles_text)
check("roles: launch 3 isn't a role panels section of its own", report.role_panels_lines(roles_launches), [])
check("roles: a label with none has no section", report.roles_lines(router_launches), [])
check("roles: nor a flag", report.roles_flags(router_launches), [])
check("roles: only part 1 has no verdict", report.roles_lines([roles_first])[-2], "Only part 1 ran, so there's no verdict.")
check("roles: and is flagged", report.roles_flags([roles_first]), ["the roles verdict fails: The roles trial ran in both launches"])
with tempfile.TemporaryDirectory() as folder:
    for name in (ROLES_FIRST, ROLES_SECOND, ROLES_THIRD):
        shutil.copytree(os.path.join(FIXTURES, name), os.path.join(folder, name))
    roles_step_field("k3_show", "ok", "0")(os.path.join(folder, ROLES_SECOND))
    failing = report.load_launches(folder, "rolesok")[0]
    check("roles: a failing set is flagged", report.roles_flags(failing),
          ["the roles verdict fails: " + roles_check_text(2, "k3_show")])
for arguments, wanted in ((["--roles-verdict", os.path.join(FIXTURES, ROLES_FIRST), os.path.join(FIXTURES, ROLES_SECOND),
                            os.path.join(FIXTURES, ROLES_THIRD)], (0, "pass")),
                          (["--roles-verdict", os.path.join(FIXTURES, ROLES_FIRST), os.path.join(FIXTURES, ROLES_SECOND)],
                           (0, "fail: " + report.ROLES_THIRD_RAN)),
                          (["--roles-verdict", os.path.join(FIXTURES, ROLES_FIRST), os.path.join(FIXTURES, ROLES_SECOND),
                            os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: %s %s" % (arguments[0], arguments[-1][-24:]), (done.returncode, done.stdout.strip()), wanted)

# Role panels (W14, measure_open_path.sh --panels --layout role-pair.txt [--role-steps]): roleoff passes with Browsing off,
# roleon with the role steps (mode 1, 0, 1). Each failing case is a copy with one thing broken.
ROLE_OFF, ROLE_ON = "roleoff.panels.r1.app.a1", "roleon.panels.r1.app.a1"


def role_case(name, change=None):
    """The role panels verdict of a copy of the fixture name after the change."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, name)
        shutil.copytree(os.path.join(FIXTURES, name), copied)
        if change:
            change(copied)
        return report.role_panels_verdict(copied)


def role_step_field(step, field, value):
    """A role steps launch with field= set to value on that step's record."""
    def edit(lines):
        return [" ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
                if line.startswith("# role_step") and ("step=%s " % step) in line else line for line in lines]
    return edit_file("events-1.tsv", edit)


def role_panel_field(step, i, old, new):
    """A role panel's "# panel" line at a step with old replaced by new."""
    return edit_file("events-1.tsv", lambda lines: [l.replace(old, new) if l.startswith("# panel\t") and
                                                    ("step=%s i=%d " % (step, i)) in l else l for l in lines])


role_off_launch = report.verdict_launch(os.path.join(FIXTURES, ROLE_OFF))
role_on_launch = report.verdict_launch(os.path.join(FIXTURES, ROLE_ON))
ROLE_FOUR = "At each of the four steps both role panels say Browsing is off over an empty list (D226)"
ROLE_CENSUS_OFF = "The census: profile untouched, so nothing made, no property, no lock, no jl.browsing key (3.12)"
ROLE_CENSUS_ON = "The census: exactly 2 new GUIDs, the Browser and Now Playing role_on made, none gone"
ROLE_LOCK = "At the plan's end exactly 1 lock, ours, on the Browser"
check("role panels: Browsing off passes", role_case(ROLE_OFF), "pass")
check("role panels: its checks", [what for what, _, _ in report.role_panels_checks(role_off_launch)],
      ["The probe pinned Browsing off at launch (jl.browsing.enabled 0)", "The trial ran to its end, every step settled", ROLE_FOUR,
       ROLE_CENSUS_OFF, "Nothing played: no guard stop, nothing playing at a role step (K2)"])
check("role panels: the role steps pass", role_case(ROLE_ON), "pass")
check("role panels: their checks", [what for what, _, _ in report.role_panels_checks(role_on_launch)][3:-1],
      [report.ROLE_STEP_CHECKS[step] for step in report.ROLE_STEPS] + [ROLE_CENSUS_ON, ROLE_LOCK])
check("role panels: each role step read", [r.get("step") for r in role_on_launch.role_steps], list(report.ROLE_STEPS))
check("role panels: a panel with a band of another state", role_case(ROLE_OFF, role_panel_field(
    "glass1", 1, "band=browsing_off", "band=waiting")), "fail: " + ROLE_FOUR)
check("role panels: a panel showing a playlist with Browsing off", role_case(ROLE_OFF, role_panel_field(
    "resize", 0, "ref=none count=0", "ref=other count=20")), "fail: " + ROLE_FOUR)
check("role panels: one role panel missing", role_case(ROLE_OFF, edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if not (l.startswith("# panel\t") and "step=header i=1 " in l)])),
      "fail: " + ROLE_FOUR)
check("role panels: the census changed with Browsing off", role_case(ROLE_OFF, edit_after(
    lambda lines: [l.replace("markers=" + "99" * 32, "markers=" + "98" * 32) for l in lines])).startswith(
    "fail: " + ROLE_CENSUS_OFF), True)
check("role panels: a router write with Browsing off changes the census (K11)", role_case(ROLE_OFF, edit_file(
    "events-1.tsv", lambda lines: lines + ["3000000000\trouter_prop\t259\t0\t4\t0"])).startswith("fail: " + ROLE_CENSUS_OFF),
      True)
check("role panels: Browsing pinned on at launch", role_case(ROLE_OFF, edit_file(
    "events-1.tsv", lambda lines: [l.replace("jl.browsing.enabled=0", "jl.browsing.enabled=1") for l in lines])),
      "fail: The probe pinned Browsing off at launch (jl.browsing.enabled 0)")
check("role panels: a step that didn't settle", role_case(ROLE_OFF, edit_file(
    "events-1.tsv", lambda lines: [l.replace("step=glass0 settle=ok", "step=glass0 settle=timeout") for l in lines])),
      "fail: The trial ran to its end, every step settled")
check("role panels: a guard stop, through its own check as the router's (K2)", role_case(ROLE_OFF, edit_file(
    "events-1.tsv", lambda lines: lines + ["# guard\t8000000000\tstop why=starting"])),
      "fail: Nothing played: no guard stop, nothing playing at a role step (K2)")
check("role panels: role_on made a third playlist", role_case(ROLE_ON, role_step_field("role_on", "added", "3")),
      "fail: " + report.ROLE_STEP_CHECKS["role_on"])
check("role panels: role_on with the lock on Now Playing too", role_case(ROLE_ON, role_step_field("role_on", "lock_np", "1")),
      "fail: " + report.ROLE_STEP_CHECKS["role_on"])
check("role panels: role_on's Browser panel showing another playlist", role_case(ROLE_ON, role_step_field(
    "role_on", "panel_browser", "9" * 16)), "fail: " + report.ROLE_STEP_CHECKS["role_on"])
check("role panels: role_on's line for the Now Playing panel naming another class", role_case(ROLE_ON, role_panel_field(
    "role_on", 1, "ref=nowplaying", "ref=other")), "fail: " + report.ROLE_STEP_CHECKS["role_on"])
check("role panels: role_off with the lock still on", role_case(ROLE_ON, role_step_field("role_off", "lock", "1")),
      "fail: " + report.ROLE_STEP_CHECKS["role_off"])
check("role panels: role_off with a panel still showing its playlist", role_case(ROLE_ON, role_panel_field(
    "role_off", 0, "band=browsing_off", "band=browser")), "fail: " + report.ROLE_STEP_CHECKS["role_off"])
check("role panels: role_off with no event", role_case(ROLE_ON, role_step_field("role_off", "event", "0")),
      "fail: " + report.ROLE_STEP_CHECKS["role_off"])
check("role panels: role_on_again made another Browser", role_case(ROLE_ON, edit_file(
    "events-1.tsv", lambda lines: [l.replace("browser=e1e1e1e1e1e1e1e1 nowplaying", "browser=e9e9e9e9e9e9e9e9 nowplaying")
                                   .replace("panel_browser=e1e1e1e1e1e1e1e1", "panel_browser=e9e9e9e9e9e9e9e9")
                                   if l.startswith("# role_step") and "step=role_on_again " in l else l for l in lines])),
      "fail: " + report.ROLE_STEP_CHECKS["role_on_again"])
check("role panels: a role step that didn't settle", role_case(ROLE_ON, edit_file(
    "events-1.tsv", lambda lines: [l.replace("step=role_off settle=ok", "step=role_off settle=timeout") for l in lines])),
      "fail: The trial ran to its end, every step settled; " + report.ROLE_STEP_CHECKS["role_off"])
check("role panels: a role step with no record", role_case(ROLE_ON, edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if not (l.startswith("# role_step") and "step=role_on_again " in l)])),
      "fail: " + report.ROLE_STEP_CHECKS["role_on_again"])
check("role panels: something playing at a role step", role_case(ROLE_ON, role_step_field("role_on", "playing", "1")),
      "fail: " + report.ROLE_STEP_CHECKS["role_on"] + "; Nothing played: no guard stop, nothing playing at a role step (K2)")
check("role panels: a third new GUID in the census", role_case(ROLE_ON, edit_after(
    lambda lines: [l.replace("guids=6", "guids=7") for l in lines])), "fail: " + ROLE_CENSUS_ON)
check("role panels: a new GUID role_on didn't name", role_case(ROLE_ON, edit_after(
    lambda lines: [l.replace("gh=e2e2e2e2e2e2e2e2", "gh=9999999999999999") for l in lines])), "fail: " + ROLE_CENSUS_ON)
check("role panels: no census after", role_case(ROLE_ON, lambda folder: os.remove(os.path.join(folder, "census-after.txt"))),
      "fail: " + ROLE_CENSUS_ON)
check("role panels: two locks at the plan's end", role_case(ROLE_ON, edit_file(
    "events-1.tsv", lambda lines: [l.replace("gh=e2e2e2e2e2e2e2e2 lock=0 mask=0x0", "gh=e2e2e2e2e2e2e2e2 lock=1 mask=0x40")
                                   for l in lines])), "fail: " + ROLE_LOCK)
check("role panels: the lock on Now Playing instead", role_case(ROLE_ON, edit_file(
    "events-1.tsv", lambda lines: [l.replace("gh=e1e1e1e1e1e1e1e1 lock=1 mask=0x40", "gh=e1e1e1e1e1e1e1e1 lock=0 mask=0x0")
                                   .replace("gh=e2e2e2e2e2e2e2e2 lock=0 mask=0x0", "gh=e2e2e2e2e2e2e2e2 lock=1 mask=0x40")
                                   for l in lines])), "fail: " + ROLE_LOCK)
check("role panels: no panels trial", report.role_panels_verdict(os.path.join(FIXTURES, ROUTER_OK)),
      "fail: no panels trial in this launch")
roleoff_launches, roleoff_text = label_report("roleoff")
check_true("role panels: the report's section", "## Role panels" in roleoff_text and "Browsing off: pass." in roleoff_text)
check("role panels: no flag for a passing launch", report.role_panels_flags(roleoff_launches), [])
roleon_launches, roleon_text = label_report("roleon")
check_true("role panels: the role steps' section", "with the role steps: pass." in roleon_text)
check_true("role panels: the role steps' census is the trial's own, and flagged", "## Profile census" in roleon_text)
with tempfile.TemporaryDirectory() as folder:
    shutil.copytree(os.path.join(FIXTURES, ROLE_ON), os.path.join(folder, ROLE_ON))
    role_step_field("role_off", "lock", "1")(os.path.join(folder, ROLE_ON))
    failing = report.load_launches(folder, "roleon")[0]
    check("role panels: a failing launch is flagged", report.role_panels_flags(failing),
          ["the role panels, panels r1 app: " + report.ROLE_STEP_CHECKS["role_off"]])
check("role panels: a label with none has no section", report.role_panels_lines(router_launches), [])
for arguments, wanted in ((["--role-panels-verdict", os.path.join(FIXTURES, ROLE_OFF)], (0, "pass")),
                          (["--role-panels-verdict", os.path.join(FIXTURES, ROLE_ON)], (0, "pass")),
                          (["--role-panels-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: %s %s" % (arguments[0], arguments[-1][-24:]), (done.returncode, done.stdout.strip()), wanted)
for marker in ("SENTINEL", "/Users/", "playlist-", "probe 10k"):
    check_true("role panels: the report doesn't hold '%s'" % marker, marker not in roleoff_text and marker not in roleon_text)
for marker in ("SENTINEL", "/Users/", "playlist-", "probe 10k"):
    check_true("roles: the report doesn't hold '%s'" % marker, marker not in roles_text)

# K2 (D233): every pass-or-fail verdict fails a launch with a "# guard" line, whatever its own checks say, as the router's
# does through its own check. Copies of each verdict's passing fixture with one added: a stop at arming, or a later start.
GUARD_FAILED = "fail: the playback guard stopped playback %d times (K2)"


def guarded(name, verdict, lines):
    """The verdict of a copy of the fixture name with lines added to its events."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, name)
        shutil.copytree(os.path.join(FIXTURES, name), copied)
        edit_file("events-1.tsv", lambda events: events + lines)(copied)
        return verdict(copied)


for name, verdict in (("estimatedok.estimated.r1.app.a1", report.estimated_verdict),
                      ("knobok.knob.r1.app.a1", report.knob_verdict),
                      (MENU_PREVIEW, report.menu_preview_verdict),
                      (BOUND_OK, lambda folder: report.bound_verdict(folder, "bound")),
                      (MIXED_OK, lambda folder: report.bound_verdict(folder, "mixed")),
                      (BOUND_EDITS_OK, report.bound_edits_verdict),
                      (OK_STYLES, report.styles_verdict)):
    check("K2: %s passes with no guard line" % name, guarded(name, verdict, []), "pass")
    check("K2: %s fails on a stop at arming" % name, guarded(name, verdict, ["# guard\t100\tstop why=arm"]), GUARD_FAILED % 1)
    check("K2: %s fails on two later stops" % name, guarded(name, verdict, [
        "# guard\t8000000000\tstop why=starting", "# guard\t8000000001\tstop why=new_track"]), GUARD_FAILED % 2)
check("K2: a failing verdict names its own checks first", guarded("knobbad.knob.r1.app.a1", report.knob_verdict, [
    "# guard\t100\tstop why=arm"]).endswith("; the playback guard stopped playback 1 times (K2)"), True)
check("K2: the router's own check, not this one", guarded(ROUTER_OK, report.router_verdict, ["# guard\t100\tstop why=arm"]),
      "fail: Nothing played: no guard stop, nothing playing at any step (K2)")

# K11 (W12):a launch the probe ran in mode 0 is changed by any router_lock or router_prop mark, whatever its files say;
# one in mode 1 (the router trial's) or from before W12 isn't held to it. Copies of censusok, whose plan pins nothing.
MODE_0 = "# pin_settings\t500000000\tfrom=default display_style=0 rows_group_headers=1 grid_tile_size=1 jl.browsing.enabled=%s"


def census_pinned(mode, marks=()):
    def change(folder):
        def edit(lines):
            out = [lines[0], MODE_0 % mode] + lines[1:] if mode is not None else list(lines)
            at = next(i for i, l in enumerate(out) if l.startswith("1000000000"))
            return out[:at + 1] + ["%d\t%s\t259\t1\t1\t3" % (2000000000 + i, name) for i, name in enumerate(marks)] + out[at + 1:]
        edit_file("events-1.tsv", edit)(folder)
    return change


check("census: mode 0 and no router mark", census_case(census_pinned("0")), "untouched")
check("census: mode 0 and a lock installed", census_case(census_pinned("0", ("router_lock",))),
      "changed: router_marks (1 router_lock, 0 router_prop with Browsing off)")
check("census: mode 0 and a property written", census_case(census_pinned("0", ("router_prop", "router_prop"))),
      "changed: router_marks (0 router_lock, 2 router_prop with Browsing off)")
check("census: which no control can allow", census_case(census_pinned("0", ("router_lock",)), "* router_marks\n"),
      "changed: router_marks (1 router_lock, 0 router_prop with Browsing off); not read: the host deltas file's line 1: "
      "router_marks isn't a delta a control may allow")
check("census: mode 1 isn't held to it", census_case(census_pinned("1", ("router_lock", "router_prop"))), "untouched")
check("census: nor a build from before W12", census_case(census_pinned(None, ("router_lock",))), "untouched")
ROLE_LINES = router_events(lambda lines: [l.replace("i=4 gh=3333333333333333 lock=0 mask=0x0 lockname_hash=- role=0 origin=0",
                                                    "i=4 gh=3333333333333333 lock=1 mask=0x40 lockname_hash=5b3ff6d18de242a6 role=1 origin=1")
                                          for l in lines])
with tempfile.TemporaryDirectory() as folder:
    copied = os.path.join(folder, ROUTER_OK)
    shutil.copytree(os.path.join(FIXTURES, ROUTER_OK), copied)
    ROLE_LINES(copied)
    roles_launch = report.verdict_launch(copied)
    check("census: role tags and origins at the plan's end", report.census_roles(roles_launch), (1, 1))
    check("census: they go beside the locks", report.census_verdict_of(roles_launch, ([], []))["locks"], "1 (role tags 1, origins 1)")
check("census: none, nothing beside the locks", report.census_verdict_of(router_launch, ([], []))["locks"], "0")
check("census: a census from before W12 says nothing of roles", report.census_roles(
    report.verdict_launch(os.path.join(FIXTURES, CENSUS_OK))), None)

# The Browser's replace and the 200k Browser (W18, measure_open_path.sh --browser): browserok passes every check, its numbers
# made up so each can be worked out by hand. Each failing case breaks one thing in a copy of it or in its analysed launch.
BROWSER_OK = "browserok.browser.r1.app.a1"
B_SHOWS = "Each Show put its list in the Browser: Done, the count and order shown, its origin holding it, an undo point (K18)"
B_PANEL = ("The role:browser panel showed the Browser, all of it, at every step, the playlist active at the start still active "
           "and the Browser never (K12)")
B_X1_10K = "Show 50k to 10k held X1's rule (D11)"
B_X1_50K = "Show 10k to 50k held X1's rule (D11)"
B_SCRATCH = "The scratch 200k Browser: the 50k fixture's tracks four times over, duplicates stated"
B_MAIN = "200k: each block of the panel's work on main under 16 ms (p7-design section 6 item 3)"
B_FLICK = "The flick on the 200k Browser: settled on it, longest draw under 16.7 ms (section 6 item 4)"
B_FORK = "The fork at 200k: the lock forked once, recorded at Now Playing, which holds the Browser's list"
B_CLEANUP = "Cleanup removed the Browser and Now Playing and made the playlist active at the start active again"
B_PLAYED = "Nothing played: no guard stop, nothing playing (K2)"
B_PLAY = "The one Play, the fork's, recorded at Now Playing; no default action or play/pause reached the host"
B_RAN = "The Shows ran to their end, every step settled"
B_BAND_OK = report.B_BAND_OK_TEXT
B_NO_HASH = report.B_NO_HASH_TEXT
B_UNDO = report.B_UNDO_TEXT


def browser_launch():
    launch = report.verdict_launch(os.path.join(FIXTURES, BROWSER_OK))
    report.analyse_launch(launch)
    return launch


def browser_failing(change):
    """The checks that fail once change(launch) has run on browserok, analysed."""
    launch = browser_launch()
    change(launch)
    return [what for what, passed, _ in report.browser_checks(launch) if not passed]


def browser_case(change):
    """The browser verdict of a copy of browserok after change(folder)."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, BROWSER_OK)
        shutil.copytree(os.path.join(FIXTURES, BROWSER_OK), copied)
        change(copied)
        return report.browser_verdict(copied)


def browser_show_field(step, field, value):
    """browserok with field= set to value on that step's "# browser_show"."""
    def edit(lines):
        return [" ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
                if line.startswith("# browser_show") and (" step=%d " % step) in line else line for line in lines]
    return edit_file("events-1.tsv", edit)


def browser_step_of(launch, number):
    return report.browser_step(report.browser_trial_of(launch), number)


check("browser: the verdict", report.browser_verdict(os.path.join(FIXTURES, BROWSER_OK)), "pass")
check("browser: nothing failing", browser_failing(lambda launch: None), [])
check("browser: the Shows' step names", [report.EDIT_STEPS[n] for n in report.BROWSER_SHOWS],
      ["show, cold tags", "show the 10k over the 50k", "show as many tracks", "show the 50k over a 10k", "show the 200k"])
check_true("browser: two Shows judged as X1, the rest shown", report.JUDGED_REPLACES == (6, 11, 13) and
           all(n in report.FULL_REPLACE_STEPS for n in report.BROWSER_SHOWS) and not set(report.BROWSER_SHOWS) & set(report.REPLACES))
ok_launch = browser_launch()
check("browser: the 200k Show's blocks on main, the delta and the continuation's hop",
      (round(browser_step_of(ok_launch, 14)["main_longest"], 1), browser_step_of(ok_launch, 14)["main_blocks"],
       round(browser_step_of(ok_launch, 14)["main_sum"], 1)), (11.9, 3, 17.9))
# W18b: the band's reads, one nested in the delta and one after the draw, which is a block of its own; and the 200k flush in
# parts, the nested read counted once (in the delta), the draw and the later read outside it.
check("browser: the band's reads at each Show, none hashed",
      [(browser_step_of(ok_launch, n)["band_checks"], browser_step_of(ok_launch, n)["band_hashes"]) for n in report.BROWSER_SHOWS],
      [(2, 0)] * 5)
check("browser: the 200k flush in parts", {k: round(v, 1) for k, v in browser_step_of(ok_launch, 14)["flush_parts"].items()},
      {"flush": 16.4, "delta": 11.9, "draws": 2.0, "band": 0.1, "rest": 2.4})
check("browser: no flush span, no parts", "flush_parts" in browser_step_of(ok_launch, 13), False)
check("browser: the same-count Show kept the old groups until validation", report.browser_stale_ms(browser_step_of(ok_launch, 12)),
      141.0)
check("browser: a Show that put up a window kept none", report.browser_stale_ms(browser_step_of(ok_launch, 11)), 0.0)
check("browser: the fork's time from its span", report.browser_fork_ms(ok_launch), 31.0)
check("browser: the 10k Show grouped too late", browser_failing(lambda l: browser_step_of(l, 11).update(to_grouped=60.0)), [B_X1_10K])
check("browser: the 50k Show with a row moving after", browser_failing(lambda l: browser_step_of(l, 13).update(moved_rows=3)),
      [B_X1_50K])
check("browser: no flush took the 50k Show", browser_failing(lambda l: [browser_step_of(l, 13).pop(k) for k in
                                                                      ("to_flush", "to_grouped", "to_whole")]), [B_X1_50K])
check("browser: the cold Show grouped late isn't judged", browser_failing(lambda l: browser_step_of(l, 10).update(to_grouped=900.0)),
      [])
check("browser: a 200k block over 16 ms", browser_failing(lambda l: browser_step_of(l, 14).update(main_longest=16.0)), [B_MAIN])
check("browser: no span on main after the 200k Show", browser_failing(lambda l: [browser_step_of(l, 14).pop(k) for k in
                                                                               ("main_longest", "main_blocks", "main_sum")]),
      [B_MAIN])
check("browser: the flick's longest draw over 16.7 ms", browser_failing(
    lambda l: report.browser_flick_of(l).metrics.update(flick_draw_longest=16.7)), [B_FLICK])
check("browser: the flick off the Browser", browser_failing(lambda l: report.browser_flick_of(l).end_fields.update(active_ok="0")),
      [B_FLICK])
check("browser: no flick", browser_failing(lambda l: l.trials.remove(report.browser_flick_of(l))), [B_FLICK])
check("browser: a step that timed out", browser_failing(lambda l: report.browser_trial_of(l).end_fields.update(status="timeout")),
      [B_RAN])
check("browser: a Show the router refused", browser_case(browser_show_field(12, "result", "1")), "fail: " + B_SHOWS)
check("browser: a Browser not holding what was shown", browser_case(browser_show_field(13, "same", "0")), "fail: " + B_SHOWS)
check("browser: a Show with no undo point (K18)", browser_case(browser_show_field(11, "undo", "0")), "fail: " + B_SHOWS)
check("browser: the panel showing another playlist", browser_case(browser_show_field(11, "panel_ref", "f10k")), "fail: " + B_PANEL)
check("browser: the panel behind the Browser", browser_case(browser_show_field(13, "panel_count", "10000")), "fail: " + B_PANEL)
check("browser: the Browser made active (K12)", browser_case(browser_show_field(0, "browser_active", "1")), "fail: " + B_PANEL)
check("browser: the active playlist moved", browser_case(browser_show_field(14, "active_same", "0")), "fail: " + B_PANEL)
check("browser: the 200k list not four times the 50k", browser_case(browser_show_field(14, "distinct", "60000")),
      "fail: " + B_SCRATCH)
check("browser: the 200k list's repeats unsaid", browser_case(browser_show_field(14, "repeats", "1")), "fail: " + B_SCRATCH)
# The real 50k fixture holds a few tracks twice (a source listing them in two ranges): its distinct is under its count, and
# the 200k list's is the same, so the 200k is four times the 50k Show's count, not four times its own distinct.
B_DUPLICATED = tuple(browser_show_field(step, "distinct", "49996") for step in (10, 13, 14))
check("browser: the 50k fixture holding four tracks twice, the 200k four times it", browser_case(both(*B_DUPLICATED)), "pass")
dup_launch = browser_launch()
for record in dup_launch.browser_shows:
    if record.get("step") in ("10", "13", "14"):
        record["distinct"] = "49996"
check("browser: the 200k's duplicates stated against the 50k Show",
      next(evidence for what, _, evidence in report.browser_checks(dup_launch) if what == B_SCRATCH),
      "count=200000 distinct=49996 repeats=4; the 50k Show's expected=50000 distinct=49996: 150004 duplicates")
check("browser: a 200k list four times its own distinct but not four times the 50k Show", browser_case(both(
    *B_DUPLICATED, *(browser_show_field(14, field, "199984") for field in ("count", "expected", "panel_count")))),
    "fail: " + B_SCRATCH)
check("browser: the 200k's distinct not the 50k Show's", browser_case(browser_show_field(13, "distinct", "49996")),
      "fail: " + B_SCRATCH)
check("browser: no 50k Show record, the cold Show's taken", browser_case(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not (l.startswith("# browser_show") and " step=13 " in l)])), "fail: " + "; ".join((B_SHOWS, B_BAND_OK)))
check("browser: neither 50k Show recorded", browser_case(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not (l.startswith("# browser_show") and (" step=13 " in l or " step=10 " in l))])),
    "fail: " + "; ".join((B_SHOWS, B_SCRATCH, B_BAND_OK)))
check("browser: a probe from before W18", browser_case(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not l.startswith("# browser_show")])),
    "fail: " + "; ".join((B_SHOWS, B_PANEL, B_SCRATCH, B_BAND_OK)))
# W18b: the band at each Show, its order hashes, and the undo and redo after the same-count Show. A probe build from before
# W18b writes none of them, and fails each.
check("browser: a Show whose band didn't show what the probe reads", browser_case(browser_show_field(13, "band_ok", "0")),
      "fail: " + B_BAND_OK)
check("browser: a Show record with no band_ok", browser_case(edit_file("events-1.tsv", lambda lines: [
    l.replace(" band_ok=1", "") if l.startswith("# browser_show") and " step=11 " in l else l for l in lines])),
    "fail: " + B_BAND_OK)
no_field = browser_launch()
for record in no_field.browser_shows:
    if record.get("step") == "11":
        record.pop("band_ok")
check("browser: no band_ok says before W18b",
      next(evidence for what, _, evidence in report.browser_checks(no_field) if what == B_BAND_OK),
      "show the 10k over the 50k: no band_ok, a probe build from before W18b")
check("browser: a band read that hashed the list", browser_case(edit_file("events-1.tsv", lambda lines: [
    l for line in lines for l in ([line, "8372960000\tband_hash_b\t259\t0\t0\t0", "8372980000\tband_hash_e\t259\t200000\t0\t0"]
                                  if line.startswith("8372950000\tband_b") else [line])])), "fail: " + B_NO_HASH)
check("browser: a Show with no band read", browser_case(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not (l.split("\t")[1:2] in (["band_b"], ["band_e"]) and l.startswith("50"))])), "fail: " + B_NO_HASH)
check("browser: a probe from before W18b, no band span at all", browser_case(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if l.split("\t")[1:2] not in (["band_b"], ["band_e"])])), "fail: " + B_NO_HASH)
check("browser: the flush's band read over 16 ms", browser_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("8377200000\tband_e", "8394200000\tband_e") for l in lines])), "fail: " + B_MAIN)
for field, value in (("undo_band_ok", "0"), ("undo_holds", "1"), ("undo_changed", "0"), ("undo_settled", "0"),
                     ("redo_band_ok", "0"), ("redo_same", "0"), ("undo", "0")):
    check("browser: browser_band with %s=%s" % (field, value), browser_case(edit_file("events-1.tsv", lambda lines, f=field, v=value: [
        " ".join(f + "=" + v if w.startswith(f + "=") else w for w in l.split(" ")) if l.startswith("# browser_band") else l
        for l in lines])), "fail: " + B_UNDO)
check("browser: no browser_band line", browser_case(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not l.startswith("# browser_band")])), "fail: " + B_UNDO)
no_band = browser_launch()
no_band.browser_band = None
check("browser: no browser_band line says before W18b",
      next(evidence for what, _, evidence in report.browser_checks(no_band) if what == B_UNDO),
      "no browser_band line: a probe build from before W18b")
check("browser: the undo check's evidence",
      next(evidence for what, _, evidence in report.browser_checks(ok_launch) if what == B_UNDO),
      "undo: plain, 2 hashes; redo: the label, 1 hashes")
check("browser: a fork that didn't", browser_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("ok=1 why=- took=1", "ok=0 why=lock_said_no took=0") for l in lines])), "fail: " + B_FORK)
check("browser: Now Playing short of the Browser", browser_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("np_count=200000", "np_count=50000") for l in lines])), "fail: " + B_FORK)
check("browser: a cleanup that left one", browser_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("ok=1 why=- removed=2", "ok=0 why=not_both_found removed=1") for l in lines])), "fail: " + B_CLEANUP)
check("browser: playing at the fork", browser_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("fork_us=31000 playing=0", "fork_us=31000 playing=1") for l in lines])), "fail: " + B_PLAYED)
check("browser: a guard stop", browser_case(edit_file("events-1.tsv", lambda lines: lines + ["# guard\t9900000000\tstopped=1"])),
      "fail: %s; the playback guard stopped playback 1 times (K2)" % B_PLAYED)
check("browser: a default action reaching the host", browser_case(edit_file("events-1.tsv", lambda lines: lines + [
    "# default_action\t9900000000\tplaylist=browser item=37"])), "fail: " + B_PLAY)
check("browser: a second Play", browser_case(edit_file("events-1.tsv", lambda lines: lines + [
    "# router_start\t9900000000\tplaylist=nowplaying item=3"])), "fail: " + B_PLAY)
check("browser: Browsing not pinned on", browser_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("jl.browsing.enabled=1", "jl.browsing.enabled=0") for l in lines])), "fail: The plan pinned Browsing on (jl.browsing.enabled 1)")
check("browser: none in a launch", report.browser_checks(report.verdict_launch(os.path.join(FIXTURES, ROUTER_OK)))[0][:2],
      ("The browser trial ran", False))
browser_launches, browser_text = label_report("browserok")
check_true("browser: the section and its verdict", "## Browser replace and the 200k Browser" in browser_text and
           "The browser verdict: pass." in browser_text)
for row in ("| 1 | Show 50k to 10k: edit to grouped draw, nothing moving after, the whole list grouped | 11.0 / 11.0; 1 of 1 held "
            "X1's rule | under 50 ms in each launch | met |",
            "| 1 | Show 10k to 50k: edit to grouped draw, nothing moving after, the whole list grouped | 15.0 / 15.0; 1 of 1 held "
            "X1's rule | under 50 ms in each launch | met |",
            "| 2 | Same-count Show: the old groups up until validation | 141.0 / 141.0 | under 50 ms (reported) | over: section 6 "
            "item 2 |",
            "| 3 | 200k Show: the longest block of the panel's work on main | 11.9 / 11.9 | under 16 ms | met |",
            "| 4 | 200k flick: the longest draw | 6.2 / 6.2 | under 16.7 ms | met |",
            "| 5 | Fork at 200k on main (router_fork) | 31.0 / 31.0 | under 50 ms (reported) | met |",
            "| - | Cold-tags Show: edit to grouped draw; to the whole list grouped | 36.0 / 36.0; 1100.0 / 1100.0 | reported | - |",
            "| - | 200k: the router's order hash of the list alone (hash_us, W18b), a part of that call | 16.0 / 16.0 | reported "
            "| - |"):
    check_true("browser: the targets' row %s" % row[:40], row in browser_text)
check_true("browser: the judged Shows in X1's table", any(
    line.startswith("| browser | show the 10k over the 50k | 1 | 50000 to 10000 |") and line.endswith("| 1 of 1 |")
    for line in browser_text.splitlines()) and any(
    line.startswith("| browser | show the 50k over a 10k | 1 | 10000 to 50000 |") and line.endswith("| 1 of 1 |")
    for line in browser_text.splitlines()))
check_true("browser: the same-count Show shown, its old layout kept", any(
    line.startswith("| browser | show as many tracks | 1 | 10000 to 10000 |") and "the old layout kept and checked" in line
    and line.endswith("| not judged |") for line in browser_text.splitlines()))
check_true("browser: the flick on the Browser in Flick's table", "| browser-200k | 1 | " in browser_text)
check_true("browser: no Finder-open note, as the Browser is never active", "Finder-open policy" not in browser_text)
check_true("browser: nothing flagged", "## Flags\n\nNone." in browser_text)
check_true("browser: the band's reads, the flush's parts and the undo's record in the launch's section",
           "The band's reads on main (W18b): show, cold tags 2 (0 hashed, 0.1 ms);" in browser_text and
           "The 200k Show's flush on main (cb_flush): 16.4 ms; its delta 11.9, draws outside it 2.0, band reads outside it "
           "0.1, the rest 2.4." in browser_text and
           "The undo and redo after the same-count Show (browser_band): step=12 undo=1 " in browser_text)
check_true("browser: band_ok and hash_us in the records' table", "| distinct | repeats | band_ok | hash_us |" in browser_text and
           "| 50000 | 4 | 1 | 16000 |" in browser_text)
over = browser_launch()
browser_step_of(over, 14)["main_longest"] = 20.0
over_text = report.build_report("browserok", [over], 0)
check_true("browser: a 200k miss says W18b", "| 3 | 200k Show: the longest block of the panel's work on main | 20.0 / 20.0 | under 16 ms | "
           "MISSED: section 6 item 3 (W18b) |" in over_text and "the browser verdict fails: " + B_MAIN in over_text)
for arguments, wanted in ((["--browser-verdict", os.path.join(FIXTURES, BROWSER_OK)], (0, "pass")),
                          (["--browser-verdict", os.path.join(FIXTURES, ROUTER_OK)], (0, "fail: The browser trial ran")),
                          (["--browser-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: %s %s" % (arguments[0], arguments[1][-24:]),
          (done.returncode, done.stdout.strip()[:len(wanted[1])]), wanted)

# The welcome trial (Z6, measure_open_path.sh --welcome; P9-2, the look only): five runs of three launches, welcomeok
# (skip), welcomestyle (style), welcomequit (quit), welcomemode (mode-one: the switch seeded at 1 and unpinned, another
# style) and welcomedone (done), each passing. From D310 the panels preview each change live: skip, style, quit and
# mode-one choose another look, previewed before the answer with nothing written (# welcome_preview, style_preview look
# steps); skip's Escape reverts it, style's and mode-one's Done keep it with nothing drawn again, quit's quit reverts it
# before the sheet closes; done changes nothing and previews nothing. Each failing case is a copy with one thing broken, as the negative controls the orchestrator runs
# (p8-design L5): the default pin (no sheet), the probe's welcome_fault extra_write, and a plan with a wrong expect.writes;
# then a same-value rewrite only the hooks can see, and the switch changed or turned on. Done by Return (style, mode-one)
# has the probe's # welcome_return (D292): in each the window wasn't key and AppKit's key step gave Done's Return back
# (D303); style's then ended by the probe's click on Done, mode-one's by the key event.
W_OK, W_STYLE, W_QUIT, W_MODE = "welcomeok", "welcomestyle", "welcomequit", "welcomemode"
W_PRIMED = "Launch 0 primed the copy with the sheet pinned answered: no sheet (L3)"
W_REAL = "Launch 1 read the real store for welcome_seen, on a copy with none (L4)"
W_RAN = "The welcome trial ran to its end"
W_ONE = "Exactly one sheet, kind auto"
W_PRE = "The controls preselected what the plan expects"
W_STORE = "The real store after the answer holds what it wrote and nothing else changed"
W_CENSUS = "Launch 1's census: exactly those writes' deltas, with no migration allowance (L3)"
W_SWITCH = "Browsing's switch as the store held it, and no jl: census delta (P9-2)"
W_MARKS = ("Browsing off (pinned to 0, or unpinned and read as off), and none of the router's lock or property marks (K11, "
           "L2)")
W_SEED = "The store held jl.browsing.enabled=1 at the trial's start (the run's seed)"
W_SEEN = "The writes the hooks saw from the show to the end are the same (L5)"
W_BACK = "Launch 2 read the answer from the store: no sheet"
W_BACK_CENSUS = "Launch 2's census: profile untouched"
W_PLAYED = "Nothing played: no guard stop, no Play recorded (K2)"
W_APPLIED = "The panel drew the chosen style, its settings applied, with no detection job or open"
W_AGAIN = "Launch 2 showed the sheet again, and its quit closed it with nothing written"
W_RETURN = "Return reached Done: the sheet ended (D292)"
W_PREVIEW = "The panels previewed the choice before the answer, with nothing written (D310)"
W_NO_PREVIEW = "Nothing changed, nothing previewed (D310)"
W_KEPT = "The panels kept the preview after Done's writes: nothing applied or drawn again, no revert, no detection job (D310)"
W_REVERTED = ("The panels drew what the sheet preselected again: the preview reverted, nothing applied as settings, no "
              "detection job (D310)")
W_QUIT_REVERT = "The quit reverted the preview before the sheet closed (D310)"
W_DONE = "welcomedone"


def welcome_folders(label):
    return [os.path.join(FIXTURES, "%s.welcome.r%d.app.a1" % (label, rep)) for rep in (0, 1, 2)]


def welcome_case(label, rep=1, *changes):
    """The welcome verdict of copies of the label's three launches, with each change made to launch rep's."""
    with tempfile.TemporaryDirectory() as folder:
        copied = []
        for number, source in enumerate(welcome_folders(label)):
            target = os.path.join(folder, os.path.basename(source))
            shutil.copytree(source, target)
            if number == rep:
                for change in changes:
                    change(target)
            copied.append(target)
        return report.welcome_verdict(*copied)


def welcome_evidence(label, what, *changes):
    """What check what rests on, in copies of the label's three launches with each change made to launch 1's."""
    with tempfile.TemporaryDirectory() as folder:
        copied = []
        for number, source in enumerate(welcome_folders(label)):
            target = os.path.join(folder, os.path.basename(source))
            shutil.copytree(source, target)
            if number == 1:
                for change in changes:
                    change(target)
            copied.append(target)
        checks = report.welcome_checks(*(report.verdict_launch(f) for f in copied))
        return next((evidence for check_what, _, evidence in checks if check_what == what), None)


def welcome_plan(edit):
    """Launch 1's plan with its welcome trial's spec changed in place."""
    def change(folder):
        path = os.path.join(folder, "plan.json")
        with open(path, encoding="utf-8") as f:
            plan = json.load(f)
        edit(plan["trials"][0])
        with open(path, "w", encoding="utf-8") as f:
            json.dump(plan, f)
    return change


def welcome_line(tag, old, new):
    """A launch's "# <tag>" lines with old replaced by new."""
    return edit_file("events-1.tsv", lambda lines: [l.replace(old, new) if l.startswith("# %s\t" % tag) else l for l in lines])


def welcome_fail(*whats):
    return "fail: " + "; ".join(whats)


for label in (W_OK, W_STYLE, W_QUIT, W_MODE):
    check("welcome: %s passes" % label, report.welcome_verdict(*welcome_folders(label)), "pass")
ok_launches = [report.verdict_launch(folder) for folder in welcome_folders(W_OK)]
check("welcome: skip's checks", [what for what, _, _ in report.welcome_checks(*ok_launches)],
      [W_PRIMED, W_REAL, W_RAN, W_ONE, W_PRE, "It ended skip via key", W_PREVIEW,
       "Its writes, as the coordinator names them, are welcome_seen", W_SEEN, W_STORE, W_CENSUS, W_SWITCH, W_MARKS,
       W_REVERTED, W_BACK, W_BACK_CENSUS, W_PLAYED])
check("welcome: the coordinator's lines read by time, not by their place in the file",
      [tag for tag, _, _ in sorted(ok_launches[1].welcome_lines, key=lambda line: line[1])],
      ["welcome_check", "welcome_shown", "welcome_png", "welcome_choice", "welcome_preview", "welcome_answer", "welcome_end",
       "welcome_writes", "welcome_keys", "welcome_applied"])
mode_launches = [report.verdict_launch(folder) for folder in welcome_folders(W_MODE)]
check("welcome: mode-one's checks add Return's after the end, the preview, the seed, Browsing off unpinned and the keep",
      [what for what, _, _ in report.welcome_checks(*mode_launches)][5:],
      ["It ended done via key", W_RETURN, W_PREVIEW, "Its writes, as the coordinator names them, are display_style, welcome_seen",
       W_SEEN, W_STORE, W_CENSUS, W_SWITCH, W_SEED, W_MARKS, W_KEPT, W_BACK, W_BACK_CENSUS, W_PLAYED])
check("welcome: done's checks: Return's, and nothing previewed",
      [what for what, _, _ in report.welcome_checks(*(report.verdict_launch(f) for f in welcome_folders(W_DONE)))][5:8],
      ["It ended done via key", W_RETURN, W_NO_PREVIEW])
check_true("welcome: mode-one's switch held at 1, the router off",
           "jl.browsing.enabled 1 at the start, 1 after the answer; jl deltas: none" in next(
               e for w, _, e in report.welcome_checks(*mode_launches) if w == W_SWITCH) and
           "pinned jl.browsing.enabled=real; router_on=0" in next(
               e for w, _, e in report.welcome_checks(*mode_launches) if w == W_MARKS))

# Done by Return (D292): the check passes when the probe's one # welcome_return says the sheet ended, by the key event or
# by the probe's click on Done, and what it rests on says which; the note's fields as written, so the orchestrator's sandbox
# run can tell whether Return also fails for users. In a window that isn't key, AppKit parks Done's Return, and the probe's
# key step gives it back as the window becoming key does (D303): the note says whether it did.
W_RETURN_UNPARKED = "the window wasn't key, and AppKit's key step gave back Done's Return, parked while it isn't (D303); "
W_RETURN_SEEN = ("unparked=1 event=0 default_before=done default_after=done key_before=return key_after=return enabled=1 "
                 "pressed=1 ended=1")
check("welcome: style's Return, ended by the probe's click on Done", welcome_evidence(W_STYLE, W_RETURN),
      "key_window=0 " + W_RETURN_SEEN + ": " + W_RETURN_UNPARKED + "the key event didn't end it; the probe clicked Done")
check("welcome: mode-one's Return, ended by the key event", welcome_evidence(W_MODE, W_RETURN),
      "key_window=0 unparked=1 event=1 default_before=done default_after=done key_before=return key_after=return enabled=1 "
      "pressed=0 ended=1: " + W_RETURN_UNPARKED + "the key event ended it")
check("welcome: Return's click that didn't end the sheet", welcome_case(
    W_STYLE, 1, welcome_line("welcome_return", "pressed=1 ended=1", "pressed=1 ended=0")), welcome_fail(W_RETURN))
check("welcome: and what it rests on says so", welcome_evidence(
    W_STYLE, W_RETURN, welcome_line("welcome_return", "pressed=1 ended=1", "pressed=1 ended=0")),
      "key_window=0 unparked=1 event=0 default_before=done default_after=done key_before=return key_after=return enabled=1 "
      "pressed=1 ended=0: " + W_RETURN_UNPARKED + "the key event didn't end it; the probe clicked Done, and that didn't end "
      "it either")
# Done's key equivalent cleared before the event (AppKit then names no default button either, and its key step has nothing
# to give back): the probe doesn't click, the sheet stays up, and the note is what the orchestrator reads for a product fix.
W_RETURN_CLEARED = ("unparked=0 event=0 default_before=none default_after=none key_before=none key_after=none enabled=1 "
                    "pressed=0 ended=0")
check("welcome: Done's key equivalent cleared before Return", welcome_case(
    W_STYLE, 1, welcome_line("welcome_return", W_RETURN_SEEN, W_RETURN_CLEARED)), welcome_fail(W_RETURN))
check("welcome: and the note says Done wasn't what Return presses", welcome_evidence(
    W_STYLE, W_RETURN, welcome_line("welcome_return", W_RETURN_SEEN, W_RETURN_CLEARED)),
      "key_window=0 " + W_RETURN_CLEARED + ": the key event didn't end it, and before it Done wasn't what Return presses "
      "(key equivalent none, default button none; the window not key, and AppKit's key step gave nothing back), so the "
      "probe didn't click it")
# The sandbox's note at d3f3505a (D303), before the key step: Done the default button with its Return parked, the window
# not key. Were it to come again, AppKit's key step gave nothing back, and the note says so.
W_RETURN_PARKED = ("unparked=0 event=0 default_before=done default_after=done key_before=none key_after=none enabled=1 "
                   "pressed=0 ended=0")
check("welcome: Done's Return parked and not given back", welcome_case(
    W_STYLE, 1, welcome_line("welcome_return", W_RETURN_SEEN, W_RETURN_PARKED)), welcome_fail(W_RETURN))
check("welcome: and the note says why the probe didn't click", welcome_evidence(
    W_STYLE, W_RETURN, welcome_line("welcome_return", W_RETURN_SEEN, W_RETURN_PARKED)),
      "key_window=0 " + W_RETURN_PARKED + ": the key event didn't end it, and before it Done wasn't what Return presses "
      "(key equivalent none, default button done; the window not key, and AppKit's key step gave nothing back), so the "
      "probe didn't click it")
check("welcome: Done disabled at Return", welcome_evidence(W_STYLE, W_RETURN, welcome_line(
    "welcome_return", "enabled=1 pressed=1 ended=1", "enabled=0 pressed=0 ended=0")),
      "key_window=0 unparked=1 event=0 default_before=done default_after=done key_before=return key_after=return enabled=0 "
      "pressed=0 ended=0: " + W_RETURN_UNPARKED + "the key event didn't end it, and Done was disabled, so the probe didn't "
      "click it")
check("welcome: no welcome_return line for Done by Return", welcome_case(W_STYLE, 1, edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# welcome_return\t")])), welcome_fail(W_RETURN))
check("welcome: and what it rests on says so", welcome_evidence(W_STYLE, W_RETURN, edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# welcome_return\t")])), "0 welcome_return lines")
check("welcome: two welcome_return lines", welcome_case(W_MODE, 1, edit_file(
    "events-1.tsv", lambda lines: lines + [next(l for l in lines if l.startswith("# welcome_return\t"))])),
      welcome_fail(W_RETURN))
check("welcome: Escape has no Return check", welcome_evidence(W_OK, W_RETURN), None)

# The negative controls (L5). The default pin: launch 1 never sees a sheet, and writes nothing.
check("welcome: the default pin fails it (L5)", welcome_case(
    W_OK, 1, welcome_line("pin_settings", "welcome_seen=real", "welcome_seen=1"),
    welcome_line("welcome_check", "reason=scheduled", "reason=answered"),
    edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith(
        ("# welcome_shown", "# welcome_end", "# welcome_writes", "# welcome_png", "# welcome_choice", "# welcome_keys",
         "# welcome_preview", "# welcome_answer", "# welcome_applied")) and "\tstyle_preview\t" not in l]),
    welcome_line("trial_end", "status=ok", "status=no_sheet"),
    edit_after(lambda lines: [l.replace("vh=" + "51" * 32, "vh=none").replace("key=welcome_seen table=configInts",
                                                                                "key=welcome_seen table=-") for l in lines])),
    welcome_fail(W_REAL, W_RAN, W_ONE, W_PRE, "It ended skip via key", W_PREVIEW,
                 "Its writes, as the coordinator names them, are welcome_seen", W_SEEN, W_STORE, W_CENSUS, W_SWITCH,
                 W_REVERTED))
# welcome_fault extra_write: Skip writes display_size too.
check("welcome: the probe's welcome_fault extra_write fails it (L5)", welcome_case(
    W_OK, 1, welcome_line("welcome_end", "writes=welcome_seen", "writes=display_size,welcome_seen"),
    welcome_line("welcome_writes", "keys=welcome_seen", "keys=display_size,welcome_seen"),
    welcome_line("welcome_keys", "display_size=1", "display_size=2"),
    edit_after(lambda lines: set_field(lines, "spl key=display_size ", "vh", "62" * 32))),
    welcome_fail("Its writes, as the coordinator names them, are welcome_seen", W_SEEN, W_STORE, W_CENSUS))
with tempfile.TemporaryDirectory() as folder:
    faulted = []
    for number, source in enumerate(welcome_folders(W_OK)):
        faulted.append(os.path.join(folder, os.path.basename(source)))
        shutil.copytree(source, faulted[-1])
    edit_file("events-1.tsv", lambda lines: lines[:7] + ["# welcome_fault\t500000001\textra_write"] + lines[7:])(faulted[1])
    fault_checks = report.welcome_checks(*(report.verdict_launch(f) for f in faulted))
    check_true("welcome: the fault's line is shown beside the store's start",
               "the probe's welcome_fault extra_write" in next(e for w, _, e in fault_checks if w == W_REAL))
# A plan with a wrong expect.writes.
check("welcome: a wrong expect.writes fails it (L5)", welcome_case(
    W_OK, 1, welcome_plan(lambda spec: spec["expect"].update(writes=["display_size", "welcome_seen"]))),
    welcome_fail("Its writes, as the coordinator names them, are display_size, welcome_seen", W_SEEN, W_STORE, W_CENSUS))
check("welcome: an expect.writes out of order fails it", welcome_case(
    W_STYLE, 1, welcome_plan(lambda spec: spec["expect"].update(writes=["display_size", "display_style", "welcome_seen"]))),
    welcome_fail("Its writes, as the coordinator names them, are display_size, display_style, welcome_seen", W_SEEN))
# A write of the value already stored: the census can't see it, the hooks can (L5).
check("welcome: a same-value rewrite only the hooks saw fails it", welcome_case(
    W_OK, 1, welcome_line("welcome_writes", "keys=welcome_seen", "keys=display_size,welcome_seen")), welcome_fail(W_SEEN))
check("welcome: a write's family name, never the key", welcome_case(
    W_OK, 1, welcome_line("welcome_writes", "keys=welcome_seen", "keys=welcome_seen,anchors")), welcome_fail(W_SEEN))

# The rest, one thing broken at a time.
check("welcome: launch 0 saw the sheet", welcome_case(W_OK, 0, edit_file("events-1.tsv", lambda lines: lines + [
    "# welcome_shown\t3000000000\tkind=auto host=classic panels=1 chosen=0 pre_style=0 pre_size=1 size_key=display_size"])),
    welcome_fail(W_PRIMED))
check("welcome: launch 0 unpinned", welcome_case(W_OK, 0, welcome_line("pin_settings", "welcome_seen=1", "welcome_seen=real")),
      welcome_fail(W_PRIMED))
check("welcome: a copy that held welcome_seen at the start", welcome_case(
    W_OK, 1, welcome_line("trial_begin", "real_seen=-", "real_seen=1")), welcome_fail(W_REAL))
check("welcome: two sheets", welcome_case(W_OK, 1, edit_file("events-1.tsv", lambda lines: lines + [
    "# welcome_shown\t3100000000\tkind=auto host=classic panels=1 chosen=0 pre_style=0 pre_size=1 size_key=display_size"])),
    welcome_fail(W_ONE))
check("welcome: another kind", welcome_case(W_OK, 1, welcome_line("welcome_shown", "kind=auto", "kind=prefs")), welcome_fail(W_ONE))
check("welcome: another style preselected", welcome_case(
    W_OK, 1, welcome_line("welcome_shown", "pre_style=0", "pre_style=1")), welcome_fail(W_PRE))
check("welcome: real preselection read from the trial's start", welcome_case(
    W_STYLE, 1, welcome_line("trial_begin", "real_style=-", "real_style=2")), welcome_fail(W_PRE))
check("welcome: the answer came by button, not the key", welcome_case(
    W_OK, 1, welcome_line("welcome_end", "via=key", "via=button")), welcome_fail("It ended skip via key"))
check("welcome: a write that didn't read back", welcome_case(
    W_OK, 1, welcome_line("welcome_end", "readback=ok", "readback=welcome_seen")), welcome_fail("It ended skip via key"))
check("welcome: the store not holding the answer", welcome_case(
    W_OK, 1, welcome_line("welcome_keys", "welcome_seen=1", "welcome_seen=-")), welcome_fail(W_STORE))
check("welcome: a migration in the welcome launch (L3)", welcome_case(
    W_OK, 1, edit_file("census-before.txt", lambda lines: set_field(lines, "spl key=schema ", "vh", "none")))[:len(
        "fail: " + W_CENSUS)], "fail: " + W_CENSUS)
check("welcome: another key changed", welcome_case(
    W_OK, 1, edit_after(lambda lines: set_field(lines, "spl key=columns ", "vh", "77" * 32))), welcome_fail(W_CENSUS))
W_NEW_PL = ("pl i=9 gh=9999999999999999 fixture=0 dump=%s props=%s keys=%s nkeys=0 markers=%s rest=%s size=20480 "
            "mtime=1794800000000000009 content=%s" % tuple(c * 64 for c in "abcdef"))


def welcome_added(lines):
    """A census with one playlist more, before its orphans line."""
    at = next(i for i, l in enumerate(lines) if l.startswith("orphans "))
    return lines[:at] + [W_NEW_PL] + lines[at:]


check("welcome: a playlist made", welcome_case(W_OK, 1, edit_after(welcome_added)), welcome_fail(W_CENSUS))
check("welcome: a router mark with Browsing off (L2)", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: lines + ["3660000000\trouter_prop\t259\t0\t4\t0"])), welcome_fail(W_MARKS))
# P9-2: the switch. A write of it, seen in the store after the answer and in the census; the hooks' list and the
# coordinator's name it too in a real fault, but each check stands on its own here.
JL_ENABLED_AFTER = "jl key=enabled table=configInts vh=" + "71" * 32
check("welcome: the switch written by the answer (P9-2)", welcome_case(
    W_OK, 1, welcome_line("welcome_keys", "jl_browsing_mode=-", "jl_browsing_mode=1"),
    edit_after(lambda lines: [JL_ENABLED_AFTER if l.startswith("jl key=enabled ") else l for l in lines]),
    edit_after(lambda lines: set_field(lines, "config", "jl_browsing", "1"))),
    welcome_fail(W_STORE, W_CENSUS, W_SWITCH))
check("welcome: mode-one's switch rewritten to 0 (P9-2)", welcome_case(
    W_MODE, 1, welcome_line("welcome_keys", "jl_browsing_mode=1", "jl_browsing_mode=0"),
    edit_after(lambda lines: [l.replace("vh=" + "71" * 32, "vh=" + "70" * 32) if l.startswith("jl key=enabled ") else l
                              for l in lines])),
    welcome_fail(W_STORE, W_CENSUS, W_SWITCH))
check("welcome: mode-one's switch taken out in launch 2 (P9-2)", welcome_case(
    W_MODE, 2, edit_after(lambda lines: ["jl key=enabled table=- vh=none" if l.startswith("jl key=enabled ") else l
                                         for l in lines])),
    welcome_fail(W_SWITCH, W_BACK_CENSUS))
check("welcome: mode-one with the router on (P9-2)", welcome_case(
    W_MODE, 1, welcome_line("welcome_keys", "router_on=0", "router_on=1")), welcome_fail(W_MARKS))
check("welcome: mode-one's seed missing", welcome_case(
    W_MODE, 1, welcome_line("trial_begin", "real_mode=1", "real_mode=-"),
    welcome_line("welcome_keys", "jl_browsing_mode=1", "jl_browsing_mode=-")), welcome_fail(W_SEED))
check("welcome: unpinned with no router_on to say it's off", welcome_case(
    W_MODE, 1, welcome_line("welcome_keys", " router_on=0", "")), welcome_fail(W_MARKS))
check("welcome: launch 2 saw the sheet", welcome_case(W_OK, 2, welcome_line("welcome_check", "reason=answered", "reason=scheduled"),
                                                     edit_file("events-1.tsv", lambda lines: lines + [
    "# welcome_shown\t3000000000\tkind=auto host=classic panels=1 chosen=0 pre_style=0 pre_size=1 size_key=display_size"])),
    welcome_fail(W_BACK))
check("welcome: launch 2's census changed", welcome_case(
    W_OK, 2, edit_after(lambda lines: set_field(lines, "spl key=display_size ", "vh", "62" * 32))), welcome_fail(W_BACK_CENSUS))
check("welcome: a guard line in any launch (K2)", welcome_case(
    W_OK, 2, edit_file("events-1.tsv", lambda lines: lines + ["# guard\t8000000000\tstop why=starting"])), welcome_fail(W_PLAYED))
check("welcome: a Play recorded (K2)", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: lines + ["# router_start\t8000000000\tplaylist=nowplaying item=3"])),
    welcome_fail(W_PLAYED))
# D306, on the style fixture as a build from before D310 writes it (no preview: no # welcome_preview, no style_preview step,
# and the plan with no expect.preview): the coordinator posts SettingsChanged inside its writes, so the panel's
# settings_applied comes before welcome_end (27 us before it in the sandbox at 16410813, classes 3), and the window opens at
# the answer (# welcome_answer; # welcome_choice before it). One mark must hold the classes the writes bring: kLayout for
# the style, kAppearance and kLayout for the row size.
W_APPLIED_MARK = "3649973000\tsettings_applied\t259\t3\t0\t0"
W_PRE_D310 = (
    welcome_plan(lambda spec: spec["expect"].pop("preview", None)),
    edit_file("events-1.tsv", lambda lines: [
        W_APPLIED_MARK if l.startswith("3649973000\tsettings_applied\t") else l for l in lines
        if "\tstyle_preview\t" not in l and not l.startswith("# welcome_preview\t")]),
)


def welcome_mark(*marks):
    """Launch 1's settings_applied lines replaced by marks, each a (t_ns, classes)."""
    return edit_file("events-1.tsv", lambda lines: [l for l in lines if "\tsettings_applied\t" not in l] + [
        "%d\tsettings_applied\t259\t%d\t0\t0" % mark for mark in marks])


check("welcome: style as a build from before D310 writes it passes", welcome_case(W_STYLE, 1, *W_PRE_D310), "pass")
check("welcome: style's detection job after the answer", welcome_case(
    W_STYLE, 1, *W_PRE_D310, edit_file("events-1.tsv", lambda lines: lines + ["3800000000\tjob_compile_b\t259\t0\t0\t0"])),
    welcome_fail(W_APPLIED))
check("welcome: style not drawn", welcome_case(
    W_STYLE, 1, *W_PRE_D310,
    welcome_line("welcome_applied", "settle=ok waited_ms=340 style=1", "settle=timeout waited_ms=10000 style=0")),
    welcome_fail(W_APPLIED))
check("welcome: style's settings never applied", welcome_case(
    W_STYLE, 1, *W_PRE_D310, edit_file("events-1.tsv", lambda lines: [l for l in lines if "\tsettings_applied\t" not in l])),
    welcome_fail(W_APPLIED))
check("welcome: style's settings applied inside the answer, and what it rests on",
      welcome_evidence(W_STYLE, W_APPLIED, *W_PRE_D310),
      "settle=ok style=1 want_style=1; from the answer: 1 settings_applied, classes 3, the writes want 3; 0 job_compile_b, "
      "0 rebuild_b")
check("welcome: a settings_applied after welcome_end counts too", welcome_case(
    W_STYLE, 1, *W_PRE_D310, welcome_mark((3660000000, 3))), "pass")
check("welcome: one before the answer isn't the answer's", welcome_case(
    W_STYLE, 1, *W_PRE_D310, welcome_mark((2950000000, 3))), welcome_fail(W_APPLIED))
check("welcome: and what it rests on says none came from the answer", welcome_evidence(
    W_STYLE, W_APPLIED, *W_PRE_D310, welcome_mark((2950000000, 3))),
    "settle=ok style=1 want_style=1; from the answer: 0 settings_applied, classes -, the writes want 3; 0 job_compile_b, "
    "0 rebuild_b")
check("welcome: the size never applied, kLayout alone (D306)", welcome_case(
    W_STYLE, 1, *W_PRE_D310, welcome_mark((3649973000, 2))), welcome_fail(W_APPLIED))
check("welcome: and what it rests on says the classes", welcome_evidence(
    W_STYLE, W_APPLIED, *W_PRE_D310, welcome_mark((3649973000, 2))),
    "settle=ok style=1 want_style=1; from the answer: 1 settings_applied, classes 2, the writes want 3; 0 job_compile_b, "
    "0 rebuild_b")
check("welcome: the style never applied, kAppearance alone", welcome_case(
    W_STYLE, 1, *W_PRE_D310, welcome_mark((3649973000, 1))), welcome_fail(W_APPLIED))
check("welcome: two marks that hold the style and the size only between them", welcome_case(
    W_STYLE, 1, *W_PRE_D310, welcome_mark((3649973000, 2), (3649980000, 1))), welcome_fail(W_APPLIED))
check("welcome: a second panel's mark beside one that holds both", welcome_case(
    W_STYLE, 1, *W_PRE_D310, welcome_mark((3649973000, 3), (3649980000, 2))), "pass")
check("welcome: a detection job inside the answer, before welcome_end", welcome_case(
    W_STYLE, 1, *W_PRE_D310, edit_file("events-1.tsv", lambda lines: lines + ["3649990000\trebuild_b\t259\t0\t0\t0"])),
    welcome_fail(W_APPLIED))
check("welcome: no welcome_answer: the window opens at welcome_choice, as before D310", welcome_case(
    W_STYLE, 1, *W_PRE_D310, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# welcome_answer\t")])),
    "pass")
check("welcome: neither welcome_answer nor welcome_choice to open the window", welcome_case(
    W_STYLE, 1, *W_PRE_D310, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith(
        ("# welcome_choice\t", "# welcome_answer\t"))])),
    welcome_fail(W_STORE, W_APPLIED))

# The live preview (D310). Before the answer: one # welcome_preview that settled with every shown panel previewing and
# drawing the choice, nothing written since the sheet showed, and from the sheet's image to it the look's steps holding the
# classes the change brings (skip and style: Rows and Large, 2 then 3; mode-one and quit: Rows, 2), no settings applied and
# no detection job.
check("welcome: skip's preview, and what it rests on", welcome_evidence(W_OK, W_PREVIEW),
      "settle=ok style=1 want_style=1 size=2 want_size=2 panels=1 previewing=1 matching=1 writes=-; from the choice: 2 look "
      "steps, classes 2,3, the change wants 3; 0 settings_applied with classes; 0 job_compile_b, 0 rebuild_b")
check("welcome: a write before the answer fails the preview", welcome_case(
    W_OK, 1, welcome_line("welcome_preview", "writes=-", "writes=display_size")), welcome_fail(W_PREVIEW))
check("welcome: a shown panel not previewing", welcome_case(
    W_OK, 1, welcome_line("welcome_preview", "panels=1 previewing=1", "panels=2 previewing=1")), welcome_fail(W_PREVIEW))
check("welcome: a shown panel not drawing the look", welcome_case(
    W_OK, 1, welcome_line("welcome_preview", "panels=1 previewing=1 matching=1", "panels=2 previewing=2 matching=1")),
    welcome_fail(W_PREVIEW))
check("welcome: the preview not drawn in time", welcome_case(
    W_OK, 1, welcome_line("welcome_preview", "settle=ok waited_ms=350 style=1", "settle=timeout waited_ms=10000 style=0")),
    welcome_fail(W_PREVIEW))
check("welcome: no look step", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.endswith("\tstyle_preview\t259\t2\t-1\t4") and
                                                       not l.endswith("\tstyle_preview\t259\t3\t-1\t4")])),
    welcome_fail(W_PREVIEW))
check("welcome: the style previewed, the row size not", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.endswith("\tstyle_preview\t259\t3\t-1\t4")])),
    welcome_fail(W_PREVIEW))
check("welcome: and what it rests on says the classes", welcome_evidence(
    W_OK, W_PREVIEW, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.endswith("\tstyle_preview\t259\t3\t-1\t4")])),
    "settle=ok style=1 want_style=1 size=2 want_size=2 panels=1 previewing=1 matching=1 writes=-; from the choice: 1 look "
    "steps, classes 2, the change wants 3; 0 settings_applied with classes; 0 job_compile_b, 0 rebuild_b")
check("welcome: a look step before the sheet's image isn't the choice's", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: [l.replace("3000200000\tstyle_preview", "2950000000\tstyle_preview")
                                                       for l in lines])), welcome_fail(W_PREVIEW))
check("welcome: settings applied while the sheet is up", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: lines + ["3000250000\tsettings_applied\t259\t2\t0\t0"])),
    welcome_fail(W_PREVIEW))
check("welcome: a detection job during the preview", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: lines + ["3000250000\tjob_compile_b\t259\t0\t0\t0"])),
    welcome_fail(W_PREVIEW))
check("welcome: no welcome_preview where the plan expects one", welcome_case(
    W_MODE, 1, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# welcome_preview\t")])),
    welcome_fail(W_PREVIEW))
check("welcome: two welcome_preview lines", welcome_case(
    W_MODE, 1, edit_file("events-1.tsv", lambda lines: lines + [next(l for l in lines if l.startswith("# welcome_preview\t"))])),
    welcome_fail(W_PREVIEW))
check("welcome: a plan that says nothing of the preview has no preview check", welcome_evidence(
    W_OK, W_PREVIEW, welcome_plan(lambda spec: spec["expect"].pop("preview"))), None)
# A run that changes nothing previews nothing.
check("welcome: done passes", report.welcome_verdict(*welcome_folders(W_DONE)), "pass")
check("welcome: done's nothing previewed, and what it rests on", welcome_evidence(W_DONE, W_NO_PREVIEW),
      "0 welcome_preview lines; 0 style_preview from the show to the end")
check("welcome: a preview step with nothing changed", welcome_case(
    W_DONE, 1, edit_file("events-1.tsv", lambda lines: lines + ["3000000001\tstyle_preview\t259\t0\t-1\t4"])),
    welcome_fail(W_NO_PREVIEW))
check("welcome: a welcome_preview line with nothing changed", welcome_case(
    W_DONE, 1, edit_file("events-1.tsv", lambda lines: lines + [
        "# welcome_preview\t3000000001\tindex=0 settle=ok waited_ms=300 style=0 want_style=0 size=1 want_size=1 panels=1 "
        "previewing=1 matching=1 writes=- draws=0"])), welcome_fail(W_NO_PREVIEW))
# After the answer. Skip: every shown panel back on what the sheet preselected, no session left, a revert step with the
# classes the change brought, no settings applied, no detection job.
check("welcome: skip's revert, and what it rests on", welcome_evidence(W_OK, W_REVERTED),
      "settle=ok style=0 want_style=0 size=1 want_size=1 panels=1 previewing=0 matching=1; from the answer: 0 keep steps, 1 "
      "revert steps with classes 3 (the change brought 3), 0 other steps with classes, 0 settings_applied with classes; 0 "
      "job_compile_b, 0 rebuild_b")
check("welcome: Skip with no revert", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.endswith("\tstyle_preview\t259\t3\t-1\t2")])),
    welcome_fail(W_REVERTED))
check("welcome: Skip's revert of the style alone, the row size left previewed", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: [l.replace("\tstyle_preview\t259\t3\t-1\t2", "\tstyle_preview\t259\t2\t-1\t2")
                                                       for l in lines])), welcome_fail(W_REVERTED))
check("welcome: the panel not back after Skip", welcome_case(
    W_OK, 1, welcome_line("welcome_applied", "settle=ok waited_ms=340 style=0", "settle=timeout waited_ms=10000 style=1")),
    welcome_fail(W_REVERTED))
check("welcome: a preview still under way after Skip", welcome_case(
    W_OK, 1, welcome_line("welcome_applied", "previewing=0", "previewing=1")), welcome_fail(W_REVERTED))
check("welcome: settings applied after Skip", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: lines + ["3649500000\tsettings_applied\t259\t3\t0\t0"])),
    welcome_fail(W_REVERTED))
check("welcome: no welcome_applied after Skip", welcome_case(
    W_OK, 1, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# welcome_applied\t")])),
    welcome_fail(W_REVERTED))
# Done: kept, with nothing applied or drawn again (Done's SettingsChanged finds nothing, classes 0) and the keep's step.
check("welcome: style's keep, and what it rests on", welcome_evidence(W_STYLE, W_KEPT),
      "settle=ok style=1 want_style=1 size=2 want_size=2 panels=1 previewing=0 matching=1; from the answer: 1 keep steps, 0 "
      "revert steps with classes - (the change brought 3), 0 other steps with classes, 0 settings_applied with classes; 0 "
      "job_compile_b, 0 rebuild_b")
check_true("welcome: style's fixture has Done's settings_applied with nothing to apply, and the keep, inside the answer",
           {"3649973000\tsettings_applied\t259\t0\t0\t0", "3649980000\tstyle_preview\t259\t0\t-1\t3"} <= set(open(
               os.path.join(welcome_folders(W_STYLE)[1], "events-1.tsv"), encoding="utf-8").read().splitlines()))
check("welcome: Done drawing the old style again (a revert)", welcome_case(
    W_STYLE, 1, edit_file("events-1.tsv", lambda lines: lines + ["3649990000\tstyle_preview\t259\t3\t-1\t2"])),
    welcome_fail(W_KEPT))
check("welcome: Done's writes applied as settings, drawn again", welcome_case(
    W_STYLE, 1, welcome_mark((3649973000, 3))), welcome_fail(W_KEPT))
check("welcome: a keep that applied something", welcome_case(
    W_STYLE, 1, edit_file("events-1.tsv", lambda lines: [l.replace("\tstyle_preview\t259\t0\t-1\t3", "\tstyle_preview\t259\t1\t-1\t3")
                                                         for l in lines])), welcome_fail(W_KEPT))
check("welcome: no keep step", welcome_case(
    W_STYLE, 1, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.endswith("\tstyle_preview\t259\t0\t-1\t3")])),
    welcome_fail(W_KEPT))
check("welcome: a detection job after Done", welcome_case(
    W_STYLE, 1, edit_file("events-1.tsv", lambda lines: lines + ["3800000000\tjob_compile_b\t259\t0\t0\t0"])),
    welcome_fail(W_KEPT))
check("welcome: the chosen style not drawn after Done", welcome_case(
    W_STYLE, 1, welcome_line("welcome_applied", "settle=ok waited_ms=340 style=1", "settle=timeout waited_ms=10000 style=0")),
    welcome_fail(W_KEPT))
# The quit: the preview reverted before the sheet closed.
check("welcome: quit's revert, and what it rests on", welcome_evidence(W_QUIT, W_QUIT_REVERT),
      "1 revert steps with classes 2 between the preview and the end")
check("welcome: no revert at the quit", welcome_case(
    W_QUIT, 1, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith("9490000000\tstyle_preview")])),
    welcome_fail(W_QUIT_REVERT))
check("welcome: a revert after the sheet closed isn't the quit's", welcome_case(
    W_QUIT, 1, edit_file("events-1.tsv", lambda lines: [l.replace("9490000000\tstyle_preview", "9600000000\tstyle_preview")
                                                         for l in lines])), welcome_fail(W_QUIT_REVERT))
check("welcome: quit wrote at the quit", welcome_case(
    W_QUIT, 1, welcome_line("welcome_end", "writes=-", "writes=welcome_seen"), welcome_line("welcome_writes", "keys=-",
                                                                                           "keys=welcome_seen")),
    welcome_fail("Its writes, as the coordinator names them, are none", W_SEEN))
check("welcome: quit's launch 2 with no sheet", welcome_case(
    W_QUIT, 2, edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith(("# welcome_shown", "# welcome_end"))])),
    welcome_fail(W_AGAIN))
check("welcome: no welcome trial in launch 1", report.welcome_verdict(
    welcome_folders(W_OK)[0], welcome_folders(W_OK)[0], welcome_folders(W_OK)[2]), "fail: no welcome trial in launch 1")

# The report: the section, and the flags of every other launch (the classic set's "no welcome_shown", P8-B tip).
welcome_launches, welcome_text = label_report(W_OK)
check_true("welcome: the report's section", "## Welcome sheet" in welcome_text and "Run skip: pass." in welcome_text)
check("welcome: no flag for a passing run", report.welcome_flags(welcome_launches), [])
role_flag_launches, role_flag_text = label_report(W_STYLE)
check_true("welcome: no style mix flag for a welcome run, which times nothing", "medians mix them" not in role_flag_text)
stray = report.verdict_launch(os.path.join(FIXTURES, ROLE_OFF))
stray.welcome_lines = [("welcome_check", 1500000000, {"reason": "scheduled"}),
                       ("welcome_shown", 2500000000, {"kind": "auto"})]
check("welcome: a sheet in a launch with no welcome trial is flagged", report.welcome_flags([stray]), [
    stray.describe() + ": the welcome sheet showed 1 times in a launch with no welcome trial",
    stray.describe() + ": a welcome check found the sheet not answered: scheduled"])
stray.welcome_lines = [("welcome_check", 1500000000, {"reason": "answered"})]
check("welcome: one answered check in another launch flags nothing", report.welcome_flags([stray]), [])
for arguments, wanted in ((["--welcome-verdict"] + welcome_folders(W_OK), (0, "pass")),
                          (["--welcome-verdict"] + welcome_folders(W_OK)[:2], (2, "")),
                          (["--welcome-verdict"] + welcome_folders(W_OK)[:2] + [os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: --welcome-verdict with %d folders" % (len(arguments) - 1),
          (done.returncode, done.stdout.strip()[:len(wanted[1])]), wanted)

# Browsing hidden (P9-1, N11, N16; measure_open_path.sh --browsing-hidden): bhnew (the switch at 1) and bhlegacy (only the
# old key at 1) pass; bhcontrol (browsing_offered with the switch at 1), the negative control, reads 1 and must fail. Each
# other failing case is a copy of bhnew or bhlegacy with one thing broken.
BH_NEW, BH_LEGACY, BH_CONTROL = ("%s.browsing_hidden.r1.app.a1" % label for label in ("bhnew", "bhlegacy", "bhcontrol"))
BH_SETTLED = "The trial ran to its end and settled"
BH_PIN = "No pin held the switch (pin_settings jl.browsing.enabled=real)"
BH_SEED_NEW = "The store held the plan's seed (the switch at 1)"
BH_SEED_LEGACY = "The store held the plan's seed (the old key at 1)"
BH_OFF = "Browsing reads off: read 0, the router off, its start hop run (D250)"
BH_BANDS = "Both role panels say Browsing isn't available, with no button (P9-D4)"
BH_SHOW = "The track menu has no Show in Browser"
BH_RETURN = "Option+Return played the focus, recorded (K2), and showed nothing"
BH_MADE = "Nothing made, locked or marked: the playlist count kept, no lock, no router lock or property write"
BH_CENSUS = "The census: profile untouched, so no playlist, property, lock or jl.browsing key (3.12)"
BH_PLAYED = "Nothing played: no guard stop, nothing playing, no router start (K2)"


def bh_case(name, change=None):
    """The browsing_hidden verdict of a copy of the fixture name after the change."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, name)
        shutil.copytree(os.path.join(FIXTURES, name), copied)
        if change:
            change(copied)
        return report.browsing_hidden_verdict(copied)


def bh_field(field, value):
    """The # browsing_hidden line with field= set to value."""
    return edit_file("events-1.tsv", lambda lines: [
        " ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
        if line.startswith("# browsing_hidden\t") else line for line in lines])


check("browsing hidden: the switch at 1 passes", bh_case(BH_NEW), "pass")
check("browsing hidden: only the old key at 1 passes", bh_case(BH_LEGACY), "pass")
check("browsing hidden: its checks", [what for what, _, _ in report.browsing_hidden_checks(
    report.verdict_launch(os.path.join(FIXTURES, BH_NEW)))],
      [BH_SETTLED, BH_PIN, BH_SEED_NEW, BH_OFF, BH_BANDS, BH_SHOW, BH_RETURN, BH_MADE, BH_CENSUS, BH_PLAYED])
check("browsing hidden: the old key's seed check", [what for what, _, _ in report.browsing_hidden_checks(
    report.verdict_launch(os.path.join(FIXTURES, BH_LEGACY)))][2], BH_SEED_LEGACY)
check("browsing hidden: the negative control fails for what it turned on", bh_case(BH_CONTROL),
      "fail: " + "; ".join([BH_OFF, BH_BANDS, BH_SHOW, BH_RETURN, BH_MADE, BH_CENSUS]))
check("browsing hidden: read 1 alone", bh_case(BH_NEW, bh_field("read", "1")), "fail: " + BH_OFF)
check("browsing hidden: the router on alone", bh_case(BH_NEW, bh_field("on", "1")), "fail: " + BH_OFF)
check("browsing hidden: no start hop", bh_case(BH_NEW, bh_field("applied", "0")), "fail: " + BH_OFF)
check("browsing hidden: a band with a button", bh_case(BH_NEW, bh_field("band_buttons", "1")), "fail: " + BH_BANDS)
BH_BANDS_OFFERED = "Both role panels say Browsing is off, with [Turn On…] (U2-2)"


def bh_offered(buttons):
    """The fixture as a build that offers Browsing (U2-2) writes it: build_offered=1, the bands' buttons as given."""
    def change(lines):
        out = []
        for line in lines:
            if line.startswith("# trial_begin\t") and "kind=browsing_hidden" in line:
                line = line.replace(" offered=0 ", " offered=0 build_offered=1 ")
            if line.startswith("# browsing_hidden\t"):
                line = line.replace(" band_buttons=0 ", " band_buttons=%d " % buttons)
            out.append(line)
        return out
    return edit_file("events-1.tsv", change)


def bh_check_names(name, change):
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, name)
        shutil.copytree(os.path.join(FIXTURES, name), copied)
        change(copied)
        return [what for what, _, _ in report.browsing_hidden_checks(report.verdict_launch(copied))]


check("browsing hidden: an offered build's old key passes, the bands with [Turn On…]", bh_case(BH_LEGACY, bh_offered(2)),
      "pass")
check("browsing hidden: there, the bands' check is U2-2's", bh_check_names(BH_LEGACY, bh_offered(2))[4], BH_BANDS_OFFERED)
check("browsing hidden: there, bands with no button fail", bh_case(BH_LEGACY, bh_offered(0)), "fail: " + BH_BANDS_OFFERED)
check("browsing hidden: a band still waiting", bh_case(BH_NEW, bh_field("bands", "browsing_off,waiting")),
      "fail: " + BH_BANDS)
check("browsing hidden: one role panel", bh_case(BH_NEW, bh_field("role_panels", "1")), "fail: " + BH_BANDS)
check("browsing hidden: Show in Browser offered", bh_case(BH_NEW, bh_field("show_item", "1")), "fail: " + BH_SHOW)
check("browsing hidden: Option+Return showed", bh_case(BH_NEW, bh_field("opt_return", "shown")), "fail: " + BH_RETURN)
check("browsing hidden: no default action recorded", bh_case(BH_NEW, edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# default_action")])), "fail: " + BH_RETURN)
check("browsing hidden: a router property write", bh_case(BH_NEW, edit_file(
    "events-1.tsv", lambda lines: lines + ["2550000000\trouter_prop\t259\t0\t4\t0"])), "fail: " + BH_MADE)
check("browsing hidden: a playlist added", bh_case(BH_NEW, bh_field("playlists_after", "5")), "fail: " + BH_MADE)
check("browsing hidden: the switch pinned", bh_case(BH_NEW, edit_file("events-1.tsv", lambda lines: [
    l.replace("jl.browsing.enabled=real", "jl.browsing.enabled=0") for l in lines])), "fail: " + BH_PIN)
check("browsing hidden: the switch not where the seed put it", bh_case(BH_NEW, bh_field("stored", "-")),
      "fail: " + BH_SEED_NEW)
check("browsing hidden: the switch beside the old key", bh_case(BH_LEGACY, bh_field("stored", "1")),
      "fail: " + BH_SEED_LEGACY)
check("browsing hidden: the old key not where the seed put it", bh_case(BH_LEGACY, bh_field("legacy", "-")),
      "fail: " + BH_SEED_LEGACY)
check("browsing hidden: a timeout", bh_case(BH_NEW, bh_field("settle", "timeout")), "fail: " + BH_SETTLED)
check("browsing hidden: the census changed", bh_case(BH_NEW, edit_after(
    lambda lines: [l.replace("markers=" + "99" * 32, "markers=" + "98" * 32) for l in lines])).startswith(
    "fail: " + BH_CENSUS), True)
check("browsing hidden: a jl key written", bh_case(BH_NEW, edit_after(lambda lines: [
    l.replace("jl key=owner.browser table=- vh=none", "jl key=owner.browser table=configStrings vh=" + NEW_HASH)
    for l in lines])).startswith("fail: " + BH_CENSUS), True)
check("browsing hidden: something played", bh_case(BH_NEW, bh_field("playing", "1")), "fail: " + BH_PLAYED)
check("browsing hidden: a launch without the trial", report.browsing_hidden_verdict(os.path.join(FIXTURES, ROLE_OFF)),
      "fail: no browsing_hidden trial in this launch")
bh_launches, bh_text = label_report("bhnew")
check_true("browsing hidden: the report's section", "## Browsing hidden" in bh_text and "run new: pass." in bh_text)
check("browsing hidden: no flag for a passing launch", report.browsing_hidden_flags(bh_launches), [])
bh_control_launches, bh_control_text = label_report("bhcontrol")
check_true("browsing hidden: the control's section says it failed",
           "run offered-new, browsing_offered: FAIL." in bh_control_text)
check("browsing hidden: no flag for the control, whose failure is the point",
      report.browsing_hidden_flags(bh_control_launches), [])
for arguments, wanted in ((["--browsing-hidden-verdict", os.path.join(FIXTURES, BH_NEW)], (0, "pass")),
                          (["--browsing-hidden-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: %s %s" % (arguments[0], arguments[-1][-24:]), (done.returncode, done.stdout.strip()), wanted)

# Preferences (P9-4; measure_open_path.sh --prefs): prefsok passes; each failing case is a copy of it with one thing broken.
PREFS_OK = "prefsok.prefs.r1.app.a1"
PF_RAN = "The trial ran to its end"
PF_SETTLE = ("The launch settled before the count began: no panel's work out, no host note waiting, the panel quiet; "
             "nothing is left out of the count after it (D309)")
PF_OPEN = ("Opening the four pages writes nothing, the header field's and the library sort field's end of editing included "
           "(P9-D8)")
PF_CENSUS = "The census: profile untouched"
PF_MAIN = ("SimPlaylist's page: 660 wide, no overlap, nothing outside a card or the page, no text cut, every (?) with its "
           "text")
PF_BEHAVIOR = ("Behavior: 660 wide, two cards, no overlap, nothing outside a card or the page, no text cut, every (?) with "
               "its text (S47)")
PF_COLUMNS = "Custom Columns: the same frame, one card, no overlap, nothing outside, no text cut"
PF_COLUMNS_PAGE = "Columns: the same frame, three cards, no overlap, nothing outside, no text cut (K3)"
PF_PNGS = ("The renders: prefs-main-light.png, prefs-main-dark.png, prefs-behavior-light.png, prefs-behavior-dark.png, "
           "prefs-columns-light.png, prefs-columns-page-light.png, prefs-columns-page-dark.png")
PF_SHELL_OPEN = ("Try JL Shell on the page as it opens: its row's lines, texts and buttons and the gate as its inputs give "
                 "(P9-10)")
PF_SHELL_MODES = ("Try JL Shell in every mode and after each of the page's own actions: no overlap, nothing outside, no text "
                  "cut, its row and gate as its inputs give, rendered light and dark (P9-10)")
PF_SHELL_BACK = "Try JL Shell back on its own inputs after the cases, as it opened (P9-10)"
PF_COLS = ("SimPlaylist's page in 3 and 4 columns as the pane widens, and back to 2: the columns its width gives, as wide as "
           "they are, no overlap, nothing outside its own card or the page, no text cut, every (?) with its text; the same "
           "views moved, never rebuilt, back where they were; the field being edited keeps its editor; a page shorter than "
           "the window shows from its top; rendered (P10-2)")
PF_DEP = ("Opening writes or changes no jl_dependency key, by name and value, and makes or changes no install folder, by "
          "its entries' names and sizes, which the hooks and the census don't see (P9-D8)")
PF_DRIVE = "Each control driven wrote exactly its key, through the overlay (P9-D7)"
PF_GROUP = ("Use different pattern for the group: ticked, stored on with a pattern and the panels detect again; unticked, "
            "stored off with the pattern kept (P9-6)")
PF_RULE = "Inline enables Album spacing and a separate heading enables both spacing controls"
PF_SEARCH = ("The search mode and Local's split: under the engine's pop-up, shown as it is, and following their keys while the "
             "page is open (S43)")
PF_PLAYED = "Nothing played: no guard stop (K2)"


def pf_case(change=None):
    """The prefs verdict of a copy of prefsok after the change."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, PREFS_OK)
        shutil.copytree(os.path.join(FIXTURES, PREFS_OK), copied)
        if change:
            change(copied)
        return report.prefs_verdict(copied)


def pf_evidence(change, what):
    """What the check named what rests on, in a copy of prefsok after the change."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, PREFS_OK)
        shutil.copytree(os.path.join(FIXTURES, PREFS_OK), copied)
        change(copied)
        return [evidence for name, _, evidence in report.prefs_checks(report.verdict_launch(copied)) if name == what]


def pf_field(tag, field, value, holding=""):
    """The first "# <tag>" line holding that text with field= set to value."""
    def edit(lines):
        out, done = [], False
        for line in lines:
            if not done and line.startswith("# %s\t" % tag) and holding in line:
                line = " ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
                done = True
            out.append(line)
        return out
    return edit_file("events-1.tsv", edit)


def pf_drop(holding):
    return edit_file("events-1.tsv", lambda lines: [l for l in lines if holding not in l])


check("preferences: prefsok passes", pf_case(), "pass")
check("preferences: its checks", [what for what, _, _ in report.prefs_checks(
    report.verdict_launch(os.path.join(FIXTURES, PREFS_OK)))],
      [PF_RAN, PF_SETTLE, PF_OPEN, PF_CENSUS, PF_MAIN, PF_BEHAVIOR, PF_COLUMNS, PF_COLUMNS_PAGE, PF_PNGS, PF_SHELL_OPEN,
       PF_SHELL_MODES, PF_SHELL_BACK, PF_COLS, PF_DEP, PF_DRIVE, PF_GROUP, PF_RULE, PF_SEARCH, PF_PLAYED])
check("preferences: the open wrote the presets", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("writes=0 keys=-", "writes=1 keys=group_presets") for l in lines])), "fail: " + PF_OPEN)
check("preferences: the field's editor never took first responder", pf_case(pf_field("prefs_open", "editor", "0")),
      "fail: " + PF_OPEN)
check("preferences: its end of editing never came", pf_case(pf_field("prefs_open", "ended", "0")), "fail: " + PF_OPEN)
check("preferences: no field", pf_case(pf_field("prefs_open", "field", "0")), "fail: " + PF_OPEN)
check("preferences: no Custom Columns page", pf_case(pf_field("prefs_open", "columns", "0")), "fail: " + PF_OPEN)
check("preferences: no open line", pf_case(pf_drop("# prefs_open")), "fail: " + PF_OPEN)
# D309 (P9-PQ): the trial counts only once the launch has settled (prefs_settle), and nothing is left out of the count after
# it: the launch's anchor save written inside the window, as 0014d62a's was, still fails the open whatever the settle says.
PF_ANCHOR = edit_file("events-1.tsv", lambda lines: [
    l.replace("writes=0 keys=-", "writes=1 keys=scroll_anchor.g.SENTINEL") for l in lines])
check("preferences: the settle's evidence", pf_evidence(lambda folder: None, PF_SETTLE),
      ["status=ok waited_ms=420 panels=1 work=0 changes=0 quiet=1"])
check("preferences: an anchor write inside the window fails, the launch settled", pf_case(PF_ANCHOR), "fail: " + PF_OPEN)
check("preferences: and the open's evidence names its key", pf_evidence(PF_ANCHOR, PF_OPEN),
      ["writes=1 keys=scroll_anchor.g.SENTINEL field=1 editor=1 ended=1 behavior=1 sort_ended=1 columns=1 columns_page=1"])
check("preferences: an anchor write among the page's own fails too", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("writes=0 keys=-", "writes=2 keys=group_presets,scroll_anchor.g.SENTINEL") for l in lines])),
      "fail: " + PF_OPEN)
PF_UNSETTLED = both(pf_field("prefs_settle", "status", "timeout"), pf_field("prefs_settle", "work", "1"),
                    pf_field("prefs_settle", "quiet", "0"), pf_field("prefs_settle", "waited_ms", "60000"))
check("preferences: the launch never settled", pf_case(PF_UNSETTLED), "fail: " + PF_SETTLE)
check("preferences: and its evidence says what was out", pf_evidence(PF_UNSETTLED, PF_SETTLE),
      ["status=timeout waited_ms=60000 panels=1 work=1 changes=0 quiet=0"])
check("preferences: unsettled with the anchor written in the window, both fail", pf_case(both(PF_UNSETTLED, PF_ANCHOR)),
      "fail: " + PF_SETTLE + "; " + PF_OPEN)
check("preferences: a host note still waiting", pf_case(both(pf_field("prefs_settle", "status", "timeout"),
                                                             pf_field("prefs_settle", "changes", "1"))), "fail: " + PF_SETTLE)
check("preferences: the wait threw", pf_case(edit_file("events-1.tsv", lambda lines: [
    "# prefs_settle\t1999999999\tindex=0 status=error waited_ms=0" if l.startswith("# prefs_settle\t") else l
    for l in lines])), "fail: " + PF_SETTLE)
check("preferences: no settle line, a build from before P9-PQ", pf_case(pf_drop("# prefs_settle")), "fail: " + PF_SETTLE)
check("preferences: and its evidence says so", pf_evidence(pf_drop("# prefs_settle"), PF_SETTLE),
      ["no prefs_settle line: a build from before P9-PQ"])
check("preferences: the census changed", pf_case(edit_after(
    lambda lines: [l.replace("markers=" + "99" * 32, "markers=" + "98" * 32) for l in lines])).startswith(
    "fail: " + PF_CENSUS), True)
check("preferences: two controls overlap", pf_case(pf_field("prefs_layout", "overlaps", "1", "page=main")),
      "fail: " + PF_MAIN)
check("preferences: a control outside its card", pf_case(pf_field("prefs_layout", "outside", "2", "page=main")),
      "fail: " + PF_MAIN)
check("preferences: a text cut", pf_case(pf_field("prefs_layout", "cut", "1", "page=main")), "fail: " + PF_MAIN)
# P9-Q: before it the cut check skipped a label limited to its lines, and passed the library sort note cut at its second
# line with cut=0. A layout line with no preview_cut is from such a build; a preview longer than its line is cut on purpose.
check("preferences: a layout line from before P9-Q", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace(" preview_cut=0", "") if "page=main" in l else l for l in lines])), "fail: " + PF_MAIN)
check("preferences: Custom Columns' line from before P9-Q", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace(" preview_cut=0", "") if "page=columns page_w" in l else l for l in lines])), "fail: " + PF_COLUMNS)
check("preferences: a preview longer than its line", pf_case(pf_field("prefs_layout", "preview_cut", "1", "page=main")),
      "pass")
check("preferences: the page's evidence shows preview_cut", [evidence for what, _, evidence in report.prefs_checks(
    report.verdict_launch(os.path.join(FIXTURES, PREFS_OK))) if what == PF_MAIN], ["page_h=1316 cards=6 help=4 preview_cut=0"])
check("preferences: a (?) with no text", pf_case(pf_field("prefs_layout", "help_texts", "2", "page=main")),
      "fail: " + PF_MAIN)
check("preferences: the old page's width", pf_case(pf_field("prefs_layout", "page_w", "820", "page=main")),
      "fail: " + PF_MAIN)
check("preferences: no layout line for the page", pf_case(pf_drop("page=main")), "fail: " + PF_MAIN)
# S47: the Behavior page beside the other three.
check("preferences: the Behavior page's evidence", pf_evidence(lambda folder: None, PF_BEHAVIOR), ["page_h=667 cards=2 help=2"])
check("preferences: no Behavior page", pf_case(pf_field("prefs_open", "behavior", "0")), "fail: " + PF_OPEN)
check("preferences: its library sort field's end of editing never came", pf_case(pf_field("prefs_open", "sort_ended", "0")),
      "fail: " + PF_OPEN)
check("preferences: no layout line for Behavior, a build from before S47", pf_case(pf_drop("page=behavior")),
      "fail: " + PF_BEHAVIOR)
for what, field, value in (("a card less", "cards", "1"), ("a text cut", "cut", "1"), ("an overlap", "overlaps", "1"),
                           ("a control outside its card", "outside", "1"), ("three columns", "columns", "3"),
                           ("another width", "page_w", "978"), ("a (?) with no text", "help_texts", "1")):
    check("preferences: Behavior with " + what, pf_case(pf_field("prefs_layout", field, value, "page=behavior")),
          "fail: " + PF_BEHAVIOR)
check("preferences: Behavior not rendered dark", pf_case(pf_drop("file=prefs-behavior-dark.png")), "fail: " + PF_PNGS)
check("preferences: Custom Columns with two cards", pf_case(pf_field("prefs_layout", "cards", "2", "page=columns page_w")),
      "fail: " + PF_COLUMNS)
check("preferences: no Columns page", pf_case(pf_field("prefs_open", "columns_page", "0")), "fail: " + PF_OPEN)
check("preferences: Columns with two cards", pf_case(pf_field("prefs_layout", "cards", "2", "page=columns_page")),
      "fail: " + PF_COLUMNS_PAGE)
check("preferences: Columns with a text cut", pf_case(pf_field("prefs_layout", "cut", "1", "page=columns_page")),
      "fail: " + PF_COLUMNS_PAGE)
check("preferences: no layout line for Columns, a build from before K3", pf_case(pf_drop("page=columns_page")),
      "fail: " + PF_COLUMNS_PAGE)
check("preferences: Columns not rendered dark", pf_case(pf_drop("file=prefs-columns-page-dark.png")), "fail: " + PF_PNGS)
check("preferences: Custom Columns overlapping", pf_case(pf_field("prefs_layout", "overlaps", "1", "page=columns page_w")),
      "fail: " + PF_COLUMNS)
check("preferences: a render missing", pf_case(pf_drop("file=prefs-main-dark.png")), "fail: " + PF_PNGS)
check("preferences: a render failed", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("status=ok file=prefs-columns-light.png", "status=failed reason=no_render file=prefs-columns-light.png")
    for l in lines])), "fail: " + PF_PNGS)
# P9-10: Try JL Shell. prefsok's card opens as the copy gives it (no jl_shell, so the gate and no row), is laid out in each of
# the probe's 15 cases, each with its layout line, its row and gate as its inputs give and two renders, and goes back as it
# opened; jl_dependency's keys and folder stay as they were.
def pf_shell_drop(*cases):
    """prefsok without these cases' lines: their prefs_shell, layout line and renders."""
    words = ["case=%s mode" % case for case in cases] + ["page=shell_%s page_w" % case for case in cases] + [
        "prefs-shell-%s-" % case for case in cases]
    return edit_file("events-1.tsv", lambda lines: [l for l in lines if not any(word in l for word in words)])


check("preferences: the card's evidence", [evidence for what, _, evidence in report.prefs_checks(
    report.verdict_launch(os.path.join(FIXTURES, PREFS_OK))) if what in (PF_SHELL_OPEN, PF_SHELL_MODES, PF_SHELL_BACK, PF_DEP)],
      ["mode=ready resolves=0 gate=1 lines=0 buttons=-",
       "17 cases, 34 renders: modes already_shell backup_damaged error in_shell in_shell_edited layout_changed own_layout "
       "ready; notes record_not_removed restored_restart_failed switched_restart_failed",
       "mode=ready gate=1 buttons=- card_h=150",
       "keys_before=0 keys_after=0 folder_before=none folder_after=none; values and entries the same"])
check("preferences: a build from before P9-10b", pf_case(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not any(word in l for word in ("# prefs_shell\t", "page=shell_", "prefs-shell-", "# prefs_dep\t"))])),
      "fail: " + "; ".join((PF_SHELL_OPEN, PF_SHELL_MODES, PF_SHELL_BACK, PF_DEP)))
check("preferences: the card not on the page as it opens", pf_case(pf_field("prefs_shell", "card", "0", "case=open mode")),
      "fail: " + PF_SHELL_OPEN)
check("preferences: the card's row has a button its inputs don't give", pf_case(pf_field("prefs_shell", "buttons", "switch",
                                                                                         "case=open mode")),
      "fail: " + PF_SHELL_OPEN + "; " + PF_SHELL_BACK)
check("preferences: the gate missing as the card opens", pf_case(pf_field("prefs_shell", "gate", "0", "case=open mode")),
      "fail: " + PF_SHELL_OPEN + "; " + PF_SHELL_BACK)
check("preferences: a line of the card not its row's text", pf_case(pf_field("prefs_shell", "texts", "0", "case=open mode")),
      "fail: " + PF_SHELL_OPEN + "; " + PF_SHELL_BACK)
for what, change in (
        ("LayoutChanged's card cuts a text", pf_field("prefs_layout", "cut", "1", "page=shell_layout_changed page_w")),
        ("the card overlaps with its gate", pf_field("prefs_layout", "overlaps", "1", "page=shell_in_shell_not_loaded page_w")),
        ("RecordNotRemoved's button outside the card", pf_field("prefs_layout", "outside", "1",
                                                                 "page=shell_record_not_removed page_w")),
        ("a case's layout line from before P9-Q", edit_file("events-1.tsv", lambda lines: [
            l.replace(" preview_cut=0", "") if "page=shell_error page_w" in l else l for l in lines])),
        ("a case with a card less", pf_field("prefs_layout", "cards", "5", "page=shell_error page_w")),
        ("a case's (?) with no text", pf_field("prefs_layout", "help_texts", "3", "page=shell_ready page_w")),
        ("a case with no layout line", pf_drop("page=shell_backup_damaged page_w")),
        ("LayoutChanged without its Switch", pf_field("prefs_shell", "buttons", "back,show_saved", "case=layout_changed mode")),
        ("a case's line not its row's text", pf_field("prefs_shell", "texts", "0", "case=in_shell_edited mode")),
        ("the not-loaded warning missing", pf_field("prefs_shell", "lines", "2", "case=in_shell_not_loaded mode")),
        ("no gate where its case asks for one", pf_field("prefs_shell", "gate", "0", "case=ready_no_shell mode")),
        ("a case's card not on the page", pf_field("prefs_shell", "card", "0", "case=already_shell mode")),
        ("a case's dark render missing", pf_drop("file=prefs-shell-error-dark.png")),
        ("a case's render failed", edit_file("events-1.tsv", lambda lines: [
            l.replace("status=ok file=prefs-shell-ready-light.png", "status=failed reason=no_part file=prefs-shell-ready-light.png")
            for l in lines])),
        ("no case in LayoutChanged", pf_shell_drop("layout_changed", "layout_changed_no_shell")),
        ("no case with RecordNotRemoved", pf_shell_drop("record_not_removed")),
        ("no case after a switch whose restart failed", pf_shell_drop("switched_restart_failed"))):
    check("preferences: " + what, pf_case(change), "fail: " + PF_SHELL_MODES)
check("preferences: says which mode no case shows",
      pf_evidence(pf_shell_drop("layout_changed", "layout_changed_no_shell"), PF_SHELL_MODES),
      ["no case in mode layout_changed"])
check("preferences: and which note", pf_evidence(pf_shell_drop("record_not_removed"), PF_SHELL_MODES),
      ["no case with the note record_not_removed"])
check("preferences: says which case and why",
      pf_evidence(pf_field("prefs_shell", "buttons", "back,show_saved", "case=layout_changed mode"), PF_SHELL_MODES),
      ["layout_changed: buttons=back,show_saved, not switch,back,show_saved"])
check("preferences: and a render missing", pf_evidence(pf_drop("file=prefs-shell-error-dark.png"), PF_SHELL_MODES),
      ["error: no dark render"])
check("preferences: and a cut text", pf_evidence(pf_field("prefs_layout", "cut", "1", "page=shell_layout_changed page_w"),
                                                 PF_SHELL_MODES), ["layout_changed: cut=1"])
check("preferences: the card back at another height", pf_case(pf_field("prefs_shell", "card_h", "170", "case=back mode")),
      "fail: " + PF_SHELL_BACK)
check("preferences: the card back in another mode", pf_case(pf_field("prefs_shell", "mode", "in_shell", "case=back mode")),
      "fail: " + PF_SHELL_BACK)
check("preferences: the card never went back", pf_case(pf_drop("case=back mode")), "fail: " + PF_SHELL_BACK)
# P10-2: the page at 2 columns as it opens and in every Try JL Shell case; 1c widens it to 3 and 4 and back with the header
# pattern field being edited. prefsok's steps pass; each case below breaks one thing.
check("preferences: the columns' evidence", pf_evidence(lambda folder: None, PF_COLS)[0].split("; ")[0],
      "3: window_w=1011 columns=3 page_w=978 page_h=1050")
check("preferences: the page opened at 3 columns", pf_case(pf_field("prefs_layout", "columns", "3", "page=main")),
      "fail: " + PF_MAIN)
check("preferences: a Try JL Shell case at 3 columns", pf_case(pf_field("prefs_layout", "columns", "3",
                                                                        "page=shell_error page_w")), "fail: " + PF_SHELL_MODES)
check("preferences: layout lines from before P10-2 pass the 660 checks", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace(" columns=2 ", " ") if "# prefs_layout\t" in l and "page=cols_" not in l else l for l in lines])), "pass")
check("preferences: no prefs_columns line, a build from before P10-2", pf_case(pf_drop("# prefs_columns")),
      "fail: " + PF_COLS)
check("preferences: says so", pf_evidence(pf_drop("# prefs_columns"), PF_COLS),
      ["no prefs_columns line: a build from before P10-2"])
for what, change, evidence in (
        ("4 columns asked, 3 shown", pf_field("prefs_columns", "columns", "3", "at=4 want"), "at=4: columns=3, not 4"),
        ("3 columns asked, 4 shown though the line wants 4", both(pf_field("prefs_columns", "columns", "4", "at=3 want"),
                                                                 pf_field("prefs_columns", "want", "4", "at=3 want")),
         "at=3: columns=4, not 3"),
        ("3 columns at the old width", pf_field("prefs_layout", "page_w", "660", "page=cols_3 page_w"),
         "at=3: page_w=660"),
        ("the step's page not as wide as its columns", pf_field("prefs_columns", "page_w", "660", "at=4 want"),
         "at=4: page_w=660, not 1296"),
        ("an overlap at 4 columns", pf_field("prefs_layout", "overlaps", "1", "page=cols_4 page_w"), "at=4: overlaps=1"),
        ("a view outside its own card at 3down", pf_field("prefs_layout", "outside", "1", "page=cols_3down page_w"),
         "at=3down: outside=1"),
        ("a text cut at 2", pf_field("prefs_layout", "cut", "1", "page=cols_2 page_w"), "at=2: cut=1"),
        ("a step's layout line at other columns", pf_field("prefs_layout", "columns", "2", "page=cols_4 page_w"),
         "at=4: columns=2, not 4"),
        ("a step's layout line missing", pf_drop("page=cols_3 page_w"), "at=3: no layout line"),
        ("the page rebuilt", pf_field("prefs_columns", "views", "0", "at=3 want"), "at=3: views=0"),
        ("the field's editor lost", pf_field("prefs_columns", "editor", "0", "at=4 want"), "at=4: editor=0"),
        ("an end of editing while it moves", pf_field("prefs_columns", "ended", "1", "at=3down want"), "at=3down: ended=1"),
        ("a shorter page not shown from its top", pf_field("prefs_columns", "top", "0", "at=3 want"), "at=3: top=0"),
        ("a shorter page's top unread", pf_field("prefs_columns", "top", "-", "at=4 want"), "at=4: top=-"),
        ("back at 2, a view elsewhere", pf_field("prefs_columns", "back", "0", "at=2 want"), "at=2: back=0"),
        ("a step missing", pf_drop("at=3down want"), "at=3down: no line"),
        ("no 4-column render", pf_drop("file=prefs-cols4-light.png"), "at=4: no prefs-cols4-light.png"),
        ("the 3-column render failed", edit_file("events-1.tsv", lambda lines: [
            l.replace("status=ok file=prefs-cols3-light.png", "status=failed reason=no_image file=prefs-cols3-light.png")
            for l in lines]), "at=3: no prefs-cols3-light.png"),
        ("no end of editing once let go", pf_field("prefs_columns", "ended", "0", "at=end"),
         "at=end: field=1 took=1 ended=0"),
        ("the field never took first responder", pf_field("prefs_columns", "took", "0", "at=end"),
         "at=end: field=1 took=0 ended=1"),
        ("no field", pf_field("prefs_columns", "field", "0", "at=end"), "at=end: field=0 took=1 ended=1"),
        ("no end line", pf_drop("at=end field"), "at=end: no line")):
    check("preferences: " + what, pf_case(change), "fail: " + PF_COLS)
    check("preferences: and its evidence, " + what, pf_evidence(change, PF_COLS), [evidence])
check("preferences: 2 at the end needs no top", pf_case(pf_field("prefs_columns", "top", "1", "at=2 want")), "pass")
check("preferences: the open wrote jl_dependency's resume note", pf_case(pf_field("prefs_dep", "keys_after", "1")),
      "fail: " + PF_DEP)
check("preferences: the open made the install folder", pf_case(pf_field("prefs_dep", "folder_after", "present:1")),
      "fail: " + PF_DEP)
check("preferences: the open changed the install folder", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("folder_before=none folder_after=none", "folder_before=present:1 folder_after=present:2") for l in lines])),
      "fail: " + PF_DEP)
check("preferences: a folder there before and after passes", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("folder_before=none folder_after=none folder_h_before=- folder_h_after=-",
              "folder_before=present:1 folder_after=present:1 folder_h_before=0123456789abcdef "
              "folder_h_after=0123456789abcdef") for l in lines])),
      "pass")
# P9-L: a count that stays can hide a change. Before it the check compared only counts, so these passed.
check("preferences: the open changed a jl_dependency value, the count the same", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("keys_h_after=a8c7f832281a39c5", "keys_h_after=837cf35bde661709") for l in lines])), "fail: " + PF_DEP)
check("preferences: says which", pf_evidence(edit_file("events-1.tsv", lambda lines: [
    l.replace("keys_h_after=a8c7f832281a39c5", "keys_h_after=837cf35bde661709") for l in lines]), PF_DEP),
      ["jl_dependency's values changed: keys_h_before=a8c7f832281a39c5 keys_h_after=837cf35bde661709"])
check("preferences: the open changed a file's size in the install folder, the count the same",
      pf_case(edit_file("events-1.tsv", lambda lines: [
          l.replace("folder_before=none folder_after=none folder_h_before=- folder_h_after=-",
                    "folder_before=present:1 folder_after=present:1 folder_h_before=0123456789abcdef "
                    "folder_h_after=fedcba9876543210") for l in lines])), "fail: " + PF_DEP)
check("preferences: a folder there with no entries' hash", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("folder_before=none folder_after=none", "folder_before=present:1 folder_after=present:1") for l in lines])),
      "fail: " + PF_DEP)
check("preferences: a count-only line from before P9-L", pf_case(edit_file("events-1.tsv", lambda lines: [
    re.sub(r" (keys|folder)_h_(before|after)=\S+", "", l) if "# prefs_dep\t" in l else l for l in lines])), "fail: " + PF_DEP)
check("preferences: says so", pf_evidence(edit_file("events-1.tsv", lambda lines: [
    re.sub(r" (keys|folder)_h_(before|after)=\S+", "", l) if "# prefs_dep\t" in l else l for l in lines]), PF_DEP),
      ["no keys_h_before: a count-only line from a build before P9-L, which can't show a value that changed"])
check("preferences: the folder unread", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("folder_before=none folder_after=none", "folder_before=error folder_after=error") for l in lines])),
      "fail: " + PF_DEP)
check("preferences: the store unread", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("keys_before=0 keys_after=0", "keys_before=- keys_after=-") for l in lines])), "fail: " + PF_DEP)
with open(os.path.join(HERE, "..", "src", "Core", "OpenPathProbeCore.h"), encoding="utf-8") as f:
    PF_SOURCE_NOTICES = re.findall(r'case simplaylist::ShellCardNotice::\w+: return "([a-z_]+)";', f.read())
check("preferences: the report's notes are the probe's", sorted(report.PREFS_SHELL_NOTICES + ("none",)),
      sorted(PF_SOURCE_NOTICES))
check("preferences: a control wrote another key too", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("id=display_size kind=popup found=1 keys=display_size expect=display_size ok=1",
              "id=display_size kind=popup found=1 keys=display_size,columns expect=display_size ok=0") for l in lines])),
      "fail: " + PF_DRIVE)
check("preferences: the drive's count says so too", pf_case(pf_field("prefs_drive", "ok", "21")), "fail: " + PF_DRIVE)
check("preferences: a control not found", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("id=glass_background kind=checkbox found=1", "id=glass_background kind=checkbox found=0") for l in lines])),
      "fail: " + PF_DRIVE)
check("preferences: another control skipped", pf_case(edit_file("events-1.tsv", lambda lines: [
    "# prefs_control\t3300000000\tindex=0 id=glass_background kind=checkbox skipped=acts_beyond_config"
    if "id=glass_background" in l else l for l in lines])), "fail: " + PF_DRIVE)
check("preferences: a control line missing", pf_case(pf_drop("id=dim_parentheses")), "fail: " + PF_DRIVE)
check("preferences: no drive line", pf_case(pf_drop("# prefs_drive")), "fail: " + PF_DRIVE)
# P9-6: the group pattern's box. prefsok ticks (PR #26's pattern filled in) then unticks; a profile that stores the option
# on unticks first, and passes too.
def pf_untick_first(lines):
    """The two click lines swapped, the untick (its pattern there before) first, with their times."""
    clicks = [i for i, l in enumerate(lines) if l.startswith("# prefs_click\t")]
    out = list(lines)
    tick, untick = out[clicks[0]], out[clicks[1]]
    out[clicks[0]] = untick.replace("4380000000", "4360000000")
    out[clicks[1]] = tick.replace("4360000000", "4380000000").replace("prefilled=1", "prefilled=0")
    return out
check("preferences: the box unticked first, then ticked", pf_case(edit_file("events-1.tsv", pf_untick_first)), "pass")
check("preferences: a tick that found a pattern there passes", pf_case(pf_field("prefs_click", "prefilled", "0", "on=1")),
      "pass")
check("preferences: the tick stored the flag false", pf_case(pf_field("prefs_click", "flag", "0", "on=1")),
      "fail: " + PF_GROUP)
check("preferences: the tick stored no flag", pf_case(pf_field("prefs_click", "flag", "-", "on=1")), "fail: " + PF_GROUP)
check("preferences: the tick stored no pattern", pf_case(pf_field("prefs_click", "pattern_set", "0", "on=1")),
      "fail: " + PF_GROUP)
check("preferences: the tick's field shows another pattern", pf_case(pf_field("prefs_click", "field_same", "0", "on=1")),
      "fail: " + PF_GROUP)
check("preferences: the field disabled after the tick", pf_case(pf_field("prefs_click", "field_enabled", "0", "on=1")),
      "fail: " + PF_GROUP)
check("preferences: no detection after the tick", pf_case(pf_field("prefs_click", "completions", "0", "on=1")),
      "fail: " + PF_GROUP)
check("preferences: the tick's detection timed out", pf_case(pf_field("prefs_click", "settle", "timeout", "on=1")),
      "fail: " + PF_GROUP)
check("preferences: the tick wrote another key too", pf_case(pf_field("prefs_click", "keys", "group_presets,columns",
                                                                      "on=1")), "fail: " + PF_GROUP)
check("preferences: the tick wrote nothing", pf_case(pf_field("prefs_click", "keys", "-", "on=1")), "fail: " + PF_GROUP)
check("preferences: the tick's presets not in the overlay", pf_case(pf_field("prefs_click", "in_overlay", "0", "on=1")),
      "fail: " + PF_GROUP)
check("preferences: the untick stored the flag true", pf_case(pf_field("prefs_click", "flag", "1", "on=0")),
      "fail: " + PF_GROUP)
check("preferences: the untick lost the pattern", pf_case(pf_field("prefs_click", "pattern_set", "0", "on=0")),
      "fail: " + PF_GROUP)
check("preferences: the untick stored another pattern", pf_case(pf_field("prefs_click", "kept", "0", "on=0")),
      "fail: " + PF_GROUP)
check("preferences: the field takes input after the untick", pf_case(pf_field("prefs_click", "field_enabled", "1",
                                                                             "on=0")), "fail: " + PF_GROUP)
check("preferences: the untick wrote nothing", pf_case(pf_field("prefs_click", "keys", "-", "on=0")), "fail: " + PF_GROUP)
check("preferences: two ticks", pf_case(pf_field("prefs_click", "on", "1", "on=0")), "fail: " + PF_GROUP)
check("preferences: a click line missing", pf_case(pf_drop("on=0 field_enabled")), "fail: " + PF_GROUP)
check("preferences: no click lines", pf_case(pf_drop("# prefs_click")), "fail: " + PF_GROUP)
check("preferences: the box not found", pf_case(edit_file("events-1.tsv", lambda lines: [
    "# prefs_click\t4360000000\tindex=0 control=group_pattern found=0" if "# prefs_click" in l else l for l in lines])),
      "fail: " + PF_GROUP)
check("preferences: the box disabled", pf_case(edit_file("events-1.tsv", lambda lines: [
    "# prefs_click\t4360000000\tindex=0 control=group_pattern found=1 enabled=0" if "# prefs_click" in l and "on=1" in l
    else l for l in lines if not ("# prefs_click" in l and "on=0" in l)])), "fail: " + PF_GROUP)
check("preferences: both spacings shown for Inline", pf_case(pf_field("prefs_rule", "spacing", "both", "header_display=2")),
      "fail: " + PF_RULE)
check("preferences: the slot not back", pf_case(pf_field("prefs_rule", "spacing", "album", "header_display=0")),
      "fail: " + PF_RULE)
check("preferences: no rule lines", pf_case(pf_drop("# prefs_rule")), "fail: " + PF_RULE)
for field in ("found", "order", "shown", "follows", "back"):
    check("preferences: the search rows' %s" % field, pf_case(pf_field("prefs_search_rows", field, "0")), "fail: " + PF_SEARCH)
check("preferences: no search rows line", pf_case(pf_drop("# prefs_search_rows")), "fail: " + PF_SEARCH)
# A profile that stores Inline: the trial sets back the first other item (prefsok's lines); the one before this fix set
# Inline again and showed Album spacing twice. Back must be another item than Inline, whichever it is.
check("preferences: back at another item than the first", pf_case(pf_field("prefs_rule", "header_display", "1",
                                                                           "spacing=both")), "pass")
check("preferences: back at Inline again, from a profile that stores it", pf_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("header_display=0 spacing=both", "header_display=2 spacing=album") for l in lines])), "fail: " + PF_RULE)
check("preferences: back at Inline showing Group header spacing", pf_case(pf_field("prefs_rule", "header_display", "2",
                                                                                   "spacing=both")), "fail: " + PF_RULE)
check("preferences: back with no item", pf_case(pf_field("prefs_rule", "header_display", "-", "spacing=both")),
      "fail: " + PF_RULE)
check("preferences: an error", pf_case(pf_field("trial_end", "status", "error")), "fail: " + PF_RAN)
check("preferences: a guard stop", pf_case(pf_field("trial_end", "guard_stops", "1")), "fail: " + PF_PLAYED)
check("preferences: a plan that doesn't drive", pf_case(edit_file("plan.json", lambda lines: [
    l.replace('"drive": true', '"drive": false') for l in lines])), "fail: the plan's prefs trial doesn't drive the controls")
check("preferences: a launch without the trial", report.prefs_verdict(os.path.join(FIXTURES, BH_NEW)),
      "fail: no prefs trial in this launch")
pf_launches, pf_text = label_report("prefsok")
check_true("preferences: the report's section", "## Preferences" in pf_text and "prefs r1 app: pass." in pf_text)
check("preferences: no flag for a passing launch", report.prefs_flags(pf_launches), [])
for arguments, wanted in ((["--prefs-verdict", os.path.join(FIXTURES, PREFS_OK)], (0, "pass")),
                          (["--prefs-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: %s %s" % (arguments[0], arguments[-1][-24:]), (done.returncode, done.stdout.strip()), wanted)

# A group pattern (P9-5; measure_open_path.sh --group-pattern): gpok's pair passes; each failing case is a copy of it with
# one thing broken in launch 1 or launch 2.
GP_FIRST = "gpok.group_pattern.r1.app.a1"
GP_SECOND = "gpok.group_pattern.r2.app.a1"
GP_RAN = "The trial ran to its end"
GP_FIXTURE = "The fixture's self-check ran: ok, or unsupported and said so (N6)"
GP_OFF_LIST = "Option off, list: split and next start at 0,2,4,6, group 0 named by track 0 (N6)"
GP_OFF_GRID = "Option off, grid: split and next start at 0,2,4,6, group 0 named by track 0 (N6)"
GP_ON_ROWS = "Option on, rows: split and next start at 0,6, group 0 named by track 0 (N6)"
GP_SPEC = "The spec key differs with the option on (one hash each way)"
GP_INV_10K = ("The invariant on 10k: B's starts are A's, after the window and in full, each sampled B header its first "
              "track's, B off has at least A's groups")
GP_INV_50K = GP_INV_10K.replace("10k", "50k")
GP_B = "B opened on 10k and 50k until quiet, under one spec key, so their files are written under it"
GP_PLAYED = "Nothing played: no guard stop (K2)"
GP_PINNED = "The plan's group_preset pinned the invariant's B, the spec launch 1 opened under"
GP_COLD = "The cold open of 10k under B hits the file launch 1 wrote under B's key"
GP_SWITCH = "The switch open of 50k under B hits the file launch 1 wrote under B's key"
GP_EDITS = ("The edits trial under B: settled with no timeout and no flag (no step skipped, no span that read the whole list, "
            "each flush drawn, D11's full replace), and its list put back as it was")
GP_SHADOW_10K = "The shadow check on 10k under B: tracks compared, 0 mismatches, keys equal"
GP_SHADOW_50K = GP_SHADOW_10K.replace("10k", "50k")
GP_UNSUPPORTED = ("pass: the fixture is unsupported (tags), so the gate rests on the invariant alone and hands-on item 4 is "
                  "required before 2.0")


def gp_case(first=None, second=None):
    """The group pattern verdict of a copy of gpok's pair after the changes, one for each launch."""
    with tempfile.TemporaryDirectory() as folder:
        copies = []
        for name, change in ((GP_FIRST, first), (GP_SECOND, second)):
            copied = os.path.join(folder, name)
            shutil.copytree(os.path.join(FIXTURES, name), copied)
            if change:
                change(copied)
            copies.append(copied)
        return report.group_verdict(*copies)


def gp_replace(old, new):
    return edit_file("events-1.tsv", lambda lines: [l.replace(old, new) for l in lines])


def gp_drop(holding):
    return edit_file("events-1.tsv", lambda lines: [l for l in lines if holding not in l])


check("group pattern: gpok passes", gp_case(), "pass")
check("group pattern: launch 1's checks", [what for what, _, _ in report.group_first_checks(
    report.verdict_launch(os.path.join(FIXTURES, GP_FIRST)))],
      [GP_RAN, GP_FIXTURE, GP_OFF_LIST, "Option off, rows: split and next start at 0,2,4,6, group 0 named by track 0 (N6)",
       GP_OFF_GRID, "Option on, list: split and next start at 0,6, group 0 named by track 0 (N6)", GP_ON_ROWS,
       "Option on, grid: split and next start at 0,6, group 0 named by track 0 (N6)", GP_SPEC, GP_INV_10K, GP_INV_50K, GP_B,
       GP_PLAYED])
check("group pattern: tagged per artist past the gate is logged only", gp_case(gp_replace(
    "starts=0,2,4,6,9 groups=5", "starts=0,2,4,6,9,11,13 groups=7")), "pass")
check("group pattern: tagged joined to next with the option on is logged only", gp_case(gp_replace(
    "starts=0,6,9 groups=3", "starts=0,6 groups=2")), "pass")
check("group pattern: the split album as one group with the option off", gp_case(gp_replace(
    "style=list settle=ok shown=1 starts=0,2,4,6,9", "style=list settle=ok shown=1 starts=0,6,9")), "fail: " + GP_OFF_LIST)
check("group pattern: the gate read again from the starts, not the line's gate=", gp_case(gp_replace(
    "style=grid settle=ok shown=1 starts=0,2,4,6,9 groups=5 header0_ok=1 spec_hash=1234567890abcdef gate=1",
    "style=grid settle=ok shown=1 starts=0,2,4,9 groups=4 header0_ok=1 spec_hash=1234567890abcdef gate=1")), "fail: " + GP_OFF_GRID)
check("group pattern: the split album still split with the option on", gp_case(gp_replace(
    "on=1 style=rows settle=ok shown=1 starts=0,6,9", "on=1 style=rows settle=ok shown=1 starts=0,2,4,6,9")), "fail: " + GP_ON_ROWS)
check("group pattern: next joined to split", gp_case(gp_replace(
    "on=1 style=rows settle=ok shown=1 starts=0,6,9", "on=1 style=rows settle=ok shown=1 starts=0,9")), "fail: " + GP_ON_ROWS)
check("group pattern: group 0 not named by track 0", gp_case(gp_replace(
    "style=list settle=ok shown=1 starts=0,2,4,6,9 groups=5 header0_ok=1", "style=list settle=ok shown=1 starts=0,2,4,6,9 groups=5 header0_ok=0")),
      "fail: " + GP_OFF_LIST)
check("group pattern: a step that didn't settle", gp_case(gp_replace(
    "on=1 style=rows settle=ok", "on=1 style=rows settle=timeout")), "fail: " + GP_ON_ROWS)
check("group pattern: the panel showing another playlist", gp_case(gp_replace(
    "on=1 style=rows settle=ok shown=1", "on=1 style=rows settle=ok shown=0")), "fail: " + GP_ON_ROWS)
check("group pattern: a style's line missing", gp_case(gp_drop("on=0 style=grid")), "fail: " + GP_OFF_GRID)
check("group pattern: the same spec key on and off", gp_case(gp_replace("spec_hash=fedcba0987654321", "spec_hash=1234567890abcdef")),
      "fail: " + GP_SPEC)
check("group pattern: an unsupported fixture rests on the invariant", gp_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("split_artists=3", "split_artists=1").replace("fixture=ok reason=-", "fixture=unsupported reason=tags")
    for l in lines if "# group_pattern\t" not in l])), GP_UNSUPPORTED)
check("group pattern: unsupported, the invariant still gates", gp_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("fixture=ok reason=-", "fixture=unsupported reason=tags").replace("target=50k status=ok", "target=50k status=failed")
    for l in lines if "# group_pattern\t" not in l])), "fail: " + GP_INV_50K)
check("group pattern: no fixture line", gp_case(gp_drop("# group_fixture")), "fail: " + GP_FIXTURE)
check("group pattern: the invariant's window differs", gp_case(gp_replace("window_b=14 window_same=1", "window_b=15 window_same=0")),
      "fail: " + GP_INV_10K)
check("group pattern: the invariant's full layouts differ", gp_case(gp_replace("full_b=4021 full_same=1", "full_b=4020 full_same=0")),
      "fail: " + GP_INV_50K)
check("group pattern: a sampled header not its first track's", gp_case(gp_replace("sampled=200 headers_ok=200 off_groups=9874",
                                                                                  "sampled=200 headers_ok=199 off_groups=9874")),
      "fail: " + GP_INV_10K)
check("group pattern: B off with fewer groups than A", gp_case(gp_replace("off_groups=9874 off_ge=1", "off_groups=800 off_ge=0")),
      "fail: " + GP_INV_10K)
check("group pattern: no fixture of 50k", gp_case(gp_replace("target=50k status=ok items=50000", "target=50k status=not_found items=0")),
      "fail: " + GP_INV_50K)
check("group pattern: B not quiet on 50k", gp_case(gp_replace("target=50k settle=ok", "target=50k settle=timeout")), "fail: " + GP_B)
check("group pattern: B under two spec keys", gp_case(gp_replace("groups=4021 spec_hash=bbbbbbbbbbbbbbb2",
                                                                 "groups=4021 spec_hash=bbbbbbbbbbbbbbb3")), "fail: " + GP_B + "; " + GP_PINNED)
check("group pattern: an error", gp_case(gp_replace("kind=group_pattern status=ok", "kind=group_pattern status=error")),
      "fail: " + GP_RAN)
check("group pattern: a guard stop", gp_case(gp_replace("fixture=ok elapsed_ms=40000 guard_stops=0",
                                                         "fixture=ok elapsed_ms=40000 guard_stops=1")), "fail: " + GP_PLAYED)
check("group pattern: launch 2 not pinned", gp_case(second=gp_drop("# group_preset")), "fail: " + GP_PINNED)
check("group pattern: launch 2 pinned under another spec", gp_case(second=gp_replace(
    "status=pinned spec_hash=bbbbbbbbbbbbbbb2", "status=pinned spec_hash=bbbbbbbbbbbbbbb1")), "fail: " + GP_PINNED)
check("group pattern: the cold open missed", gp_case(second=edit_file("events-1.tsv", lambda lines: [
    l.replace("cache_e\t259\t1", "cache_e\t259\t0") if l.startswith("1000308000000") else l for l in lines])), "fail: " + GP_COLD)
check("group pattern: the switch to 50k missed", gp_case(second=edit_file("events-1.tsv", lambda lines: [
    l.replace("cache_e\t259\t1", "cache_e\t259\t0") if l.startswith("1002000300000") else l for l in lines])), "fail: " + GP_SWITCH)
check("group pattern: the edits not put back", gp_case(second=gp_replace("index=3 same=1", "index=3 same=0")), "fail: " + GP_EDITS)
check("group pattern: an edits step timed out", gp_case(second=gp_replace("steps=7 timeouts=0", "steps=7 timeouts=1")),
      "fail: " + GP_EDITS)
# The classic edits verdict under B: any flag analyse_edits sets on the trial fails it, though it ended settled and put back.
check("group pattern: an edits step skipped, the trial still settled", gp_case(second=gp_replace(
    "steps=7 timeouts=0 skipped=0", "steps=7 timeouts=0 skipped=1")), "fail: " + GP_EDITS)
check("group pattern: an edit's span read the whole list under B's key", gp_case(second=edit_file("events-1.tsv", lambda lines: [
    l.replace("query_called\t259\t1\t0\t14", "query_called\t259\t1\t0\t10000") if l.startswith("10051") else l
    for l in lines])), "fail: " + GP_EDITS)
check("group pattern: an edit with no draw after its flush", gp_case(second=edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not (l.startswith("100410") and "\tdraw_" in l)])), "fail: " + GP_EDITS)
check("group pattern: the full replace past D11's 50 ms", gp_case(second=edit_file("events-1.tsv", lambda lines: [
    l.replace("1006620000000", "1006660000000") for l in lines])), "fail: " + GP_EDITS)
check("group pattern: the view not back where the replace found it", gp_case(second=gp_replace(
    "top=0 offset=0.00 top_before=0 offset_before=0.00 at_start=1", "top=12 offset=0.00 top_before=0 offset_before=0.00 at_start=0")),
      "fail: " + GP_EDITS)
check("group pattern: an edits trial with no step, from a probe before X1", gp_case(second=edit_file("events-1.tsv", lambda lines: [
    l.replace("steps=7", "steps=5") for l in lines if not (l[:1].isdigit() and 1004000000000 < int(l.split("\t")[0]) < 1009000000000)])),
      "fail: " + GP_EDITS)
gp_second = report.verdict_launch(os.path.join(FIXTURES, GP_SECOND))
gp_second.sampled = True
report.analyse_launch(gp_second)
check("group pattern: an edits trial left unanalysed doesn't pass on no flags",
      [passed for what, passed, _ in report.group_second_checks(gp_second, report.verdict_launch(os.path.join(FIXTURES, GP_FIRST)))
       if what == GP_EDITS], [False])
check("group pattern: a key mismatch in the shadow check", gp_case(second=gp_replace(
    "label=50k patterns=panel compared=50016 no_info=16 added_no_info=16 mismatches=0 header=0 subgroup=0 key=0",
    "label=50k patterns=panel compared=50016 no_info=16 added_no_info=16 mismatches=2 header=0 subgroup=0 key=2")),
      "fail: " + GP_SHADOW_50K)
check("group pattern: a shadow check from a probe with no key", gp_case(second=gp_replace(
    "label=10k patterns=panel compared=10016 no_info=16 added_no_info=16 mismatches=0 header=0 subgroup=0 key=0 ",
    "label=10k patterns=panel compared=10016 no_info=16 added_no_info=16 mismatches=0 header=0 subgroup=0 ")),
      "fail: " + GP_SHADOW_10K)
check("group pattern: launch 2 played", gp_case(second=edit_file("events-1.tsv", lambda lines: lines + [
    "# guard\t1012000000001\twhen=start stopped=1"])), "fail: " + GP_PLAYED)
check("group pattern: a launch without the trial", report.group_verdict(os.path.join(FIXTURES, PREFS_OK),
                                                                        os.path.join(FIXTURES, GP_SECOND)),
      "fail: no group_pattern trial in launch 1")
gp_launches, gp_text = label_report("gpok")
check_true("group pattern: the report's section", "## Group pattern" in gp_text and "group_pattern r1 app: pass." in gp_text)
check_true("group pattern: tagged.cue logged", "tagged.cue, logged only: album artist read from the disc PERFORMER=1" in gp_text)
check("group pattern: no flag for a passing launch", report.group_flags(gp_launches), [])
check_true("group pattern: the shadow table's Key column", "| 10k | panel | 10016 | 16 | 0 | 0 | 0 | 0 | 0 | 0 | 0 | none |" in gp_text)
check_true("group pattern: no strings in it", "SENTINEL" not in gp_text)
for arguments, wanted in ((["--group-pattern-verdict", os.path.join(FIXTURES, GP_FIRST), os.path.join(FIXTURES, GP_SECOND)],
                           (0, "pass")),
                          (["--group-pattern-verdict", os.path.join(FIXTURES, GP_FIRST), os.path.join(FIXTURES, "nothing-here")],
                           (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: %s %s" % (arguments[0], arguments[-1][-24:]), (done.returncode, done.stdout.strip()), wanted)

# A column header's sort (P9-7; measure_open_path.sh --sort): sortok (main), sortbound (bound) and sortquit's pair (quit)
# pass; each failing case is a copy with one thing broken.
SORT_OK = "sortok.sort.r1.app.a1"
SORT_BOUND = "sortbound.sort_bound.r1.app.a1"
SORT_QUIT_1 = "sortquit.sort_quit.r1.app.a1"
SORT_QUIT_2 = "sortquit.sort_quit.r2.app.a1"
SO_RAN = "The trial ran to its end"
SO_CLICK = "10k: a click sorts ascending, verified by the host's own sort; the mark and the chevron on its column"
SO_AGAIN = "10k: a second click sorts descending"
SO_UNDO = "10k: Cmd+Z gives the first sort's order back, the mark gone"
SO_UNDO_AGAIN = "50k: Cmd+Z again gives the starting order back"
SO_MENU = "10k: the menu showed both sort items enabled, and Sort Descending sorts descending"
SO_UNDO_SORT = "50k: Undo Sort, shown with the mark live (N4), gives the starting order back"
SO_PUT_BACK = "10k: the list ends in its starting order, with nothing to put back"
SO_PLAYING = "10k: a click on a column that can't sort (Playing) does nothing"
SO_DOUBLE = "10k: a double click sorts once"
SO_200K = "200k (repeated items): a click sorts ascending, verified"
SO_LOCK = ("200k: under a probe lock against reordering a click sorts nothing, with both items disabled and the undo history "
           "as it was")
SO_DROPPED = "200k: one track added right after a click: the sort dropped, no undo point, nothing reordered"
SO_REMOVED = "The scratch playlist removed, and none left"
SO_DRIVEN = "Every step driven"
SO_CENSUS = "The census: profile untouched but the fixtures' content (P9-7)"
SO_FINDER = "The Finder-open policy never acted"
SO_PLAYED = "Nothing played: no guard stop (K2)"


def so_case(name, verdict, change=None, second=None, second_change=None):
    """A sort verdict of a copy of the fixture (and of a second one) after the change."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, name)
        shutil.copytree(os.path.join(FIXTURES, name), copied)
        if change:
            change(copied)
        if second is None:
            return verdict(copied)
        other = os.path.join(folder, second)
        shutil.copytree(os.path.join(FIXTURES, second), other)
        if second_change:
            second_change(other)
        return verdict(copied, other)


def so_step(name, field, value):
    """The sort_step line of that name with field= set to value."""
    def edit(lines):
        out = []
        for line in lines:
            if line.startswith("# sort_step\t") and " name=%s " % name in line:
                line = " ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
            out.append(line)
        return out
    return edit_file("events-1.tsv", edit)


def so_main(change=None):
    return so_case(SORT_OK, report.sort_verdict, change)


def so_fails(what):
    return "fail: " + what


check("sort: sortok passes", so_main(), "pass")
so_checks = [what for what, _, _ in report.sort_checks(report.verdict_launch(os.path.join(FIXTURES, SORT_OK)))]
check("sort: its checks, each fixture's eight, the extras, the 200k ones and the common ones", len(so_checks), 1 + 8 * 2 + 3 + 6 + 1 + 3)
check_true("sort: the click check is there", SO_CLICK in so_checks and SO_LOCK in so_checks and SO_CENSUS in so_checks)
check("sort: the click not verified", so_main(so_step("10k_click", "verified", "0")), so_fails(SO_CLICK))
check("sort: the click's mark on another column", so_main(so_step("10k_click", "mark_col", "other")), so_fails(SO_CLICK))
check("sort: the click's chevron missing", so_main(so_step("10k_click", "ind_col", "-")), so_fails(SO_CLICK))
check("sort: the click's mark with no undo point though it sorted", so_main(so_step("10k_click", "mark_undo", "0")),
      so_fails(SO_CLICK))
check("sort: the click asked for no sort", so_main(so_step("10k_click", "snapshots", "0")), so_fails(SO_CLICK))
check("sort: the click refused", so_main(so_step("10k_click", "result", "2")), so_fails(SO_CLICK))
check("sort: the click didn't settle", so_main(so_step("10k_click", "settle", "timeout")), so_fails(SO_CLICK))
check("sort: a click in order already passes, its mark with no undo point", so_main(lambda folder: [
    so_step("10k_click", "result", "1")(folder), so_step("10k_click", "mark_undo", "0")(folder)]), "pass")
check("sort: the second click's chevron still up", so_main(so_step("10k_click_again", "ind_desc", "0")), so_fails(SO_AGAIN))
check("sort: the second click sorted ascending", so_main(so_step("10k_click_again", "mark_desc", "0")), so_fails(SO_AGAIN))
check("sort: Cmd+Z not back to the first sort", so_main(so_step("10k_undo", "order", "dddddddddddddddd")),
      so_fails(SO_UNDO))
check("sort: Cmd+Z left the mark", so_main(so_step("10k_undo", "mark_col", "same")), so_fails(SO_UNDO))
check("sort: the second Cmd+Z not back to the start", so_main(so_step("50k_undo_again", "order", "dddddddddddddddd")),
      so_fails(SO_UNDO_AGAIN))
check("sort: the menu's items disabled", so_main(so_step("10k_menu_descending", "menu", "A-_D-")), so_fails(SO_MENU))
check("sort: Sort Descending sorted ascending", so_main(so_step("10k_menu_descending", "descending", "0")),
      so_fails(SO_MENU))
check("sort: Undo Sort missing from the menu", so_main(so_step("50k_undo_sort", "menu", "A+_D+*")), so_fails(SO_UNDO_SORT))
check("sort: Undo Sort not back to the start", so_main(so_step("50k_undo_sort", "order", "dddddddddddddddd")),
      so_fails(SO_UNDO_SORT))
check("sort: the list put back by the trial", so_main(so_step("10k_put_back", "put_back", "restored")),
      so_fails(SO_PUT_BACK))
check("sort: Playing sorted", so_main(so_step("10k_playing", "snapshots", "1")), so_fails(SO_PLAYING))
check("sort: Playing set a mark", so_main(so_step("10k_playing", "mark_col", "other")), so_fails(SO_PLAYING))
check("sort: a double click sorted twice", so_main(so_step("10k_double_click", "snapshots", "2")), so_fails(SO_DOUBLE))
check("sort: the 200k click not verified", so_main(so_step("200k_click", "verified", "0")), so_fails(SO_200K))
check("sort: the lock let a sort through", so_main(so_step("200k_locked_click", "snapshots", "1")), so_fails(SO_LOCK))
check("sort: the lock's click made an undo point", so_main(so_step("200k_locked_click", "undo", "1")), so_fails(SO_LOCK))
check("sort: the menu enabled under the lock", so_main(so_step("200k_locked_click", "menu", "A+_D+")), so_fails(SO_LOCK))
check("sort: the change mid-sort not dropped", so_main(so_step("200k_dropped", "result", "0")), so_fails(SO_DROPPED))
check("sort: the dropped sort made an undo point", so_main(so_step("200k_dropped", "undo", "1")), so_fails(SO_DROPPED))
check("sort: the dropped sort set a mark", so_main(so_step("200k_dropped", "mark_col", "same")), so_fails(SO_DROPPED))
check("sort: the scratch playlist left", so_main(pf_field("trial_end", "left", "1")), so_fails(SO_REMOVED))
check("sort: a step not driven", so_main(so_step("10k_playing", "driven", "0")),
      so_fails(SO_PLAYING) + "; " + SO_DRIVEN)
check("sort: the Finder policy acted", so_main(pf_field("trial_end", "finder_acts", "1")), so_fails(SO_FINDER))
check("sort: a guard stop", so_main(pf_field("trial_end", "guard_stops", "1")), so_fails(SO_PLAYED))
check("sort: an error", so_main(pf_field("trial_end", "status", "error")), so_fails(SO_RAN))
check("sort: the census changed", so_main(edit_after(
    lambda lines: [l.replace("markers=" + "99" * 32, "markers=" + "98" * 32) for l in lines])).startswith(
    so_fails(SO_CENSUS)), True)
check("sort: a fixture's focus marker moved is allowed on a sort trial (census_host_deltas.txt)", so_main(edit_after(
    lambda lines: [l.replace("markers=" + "bb" * 32, "markers=" + "ba" * 32) for l in lines])), "pass")
check("sort: a fixture's markers on another trial kind aren't", pf_case(edit_after(
    lambda lines: [l.replace("markers=" + "bb" * 32, "markers=" + "ba" * 32) for l in lines])).startswith(
    "fail: " + PF_CENSUS), True)
check("sort: a launch without the trial", report.sort_verdict(os.path.join(FIXTURES, PREFS_OK)),
      "fail: no sort trial in this launch")
check("sort: the bound launch isn't main", report.sort_verdict(os.path.join(FIXTURES, SORT_BOUND)),
      "fail: the sort trial's variant is bound, not main")

SB_CLICK = "A click on its header sorts the 50k fixture, verified, with 10k still active"
SB_UNTOUCHED = "The 10k fixture untouched throughout"
SB_UNDO = "Its Cmd+Z gives 50k's starting order back"


def sb_case(change=None):
    return so_case(SORT_BOUND, report.sort_bound_verdict, change)


check("sort bound: sortbound passes", sb_case(), "pass")
check("sort bound: the 10k fixture sorted too", sb_case(so_step("bound_click", "a_order", "a10a10a10a10a10a")),
      so_fails(SB_UNTOUCHED))
check("sort bound: 50k made active", sb_case(so_step("bound_click", "active", "50k")), so_fails(SB_CLICK))
check("sort bound: not verified", sb_case(so_step("bound_click", "verified", "0")), so_fails(SB_CLICK))
check("sort bound: Cmd+Z undid something else", sb_case(so_step("bound_undo", "order", "a50a50a50a50a50a")),
      so_fails(SB_UNDO))
check("sort bound: the main launch isn't bound", report.sort_bound_verdict(os.path.join(FIXTURES, SORT_OK)),
      "fail: the sort trial's variant is main, not bound")

SQ_FIRST = "Launch 1: the 200k scratch playlist sorted by a click, its work in the host when the plan quit (N3)"
SQ_ART = "Launch 1: no art load or recheck out at the click, so the quit's wait is the sort's (F2)"
SQ_CLEAN = "Launch 1 quit clean: on_quit reached, its wait ended, no crash (quit-check)"
SQ_END = "The sort's work ended at the quit's abort within half the gate's 1000 ms, or came back first (N3)"
SQ_WAIT = "The quit's wait for workers: none left, well under the gate's 1000 ms (N3)"
SQ_SMOKE = "Launch 2: smoke ran: the playlists read, nothing playing, a draw"
SQ_SAME = "Launch 2: the scratch playlist found, in the order launch 1 left it before the click, then removed"


def sq_case(first_change=None, second_change=None):
    return so_case(SORT_QUIT_1, report.sort_quit_verdict, first_change, SORT_QUIT_2, second_change)


check("sort quit: the pair passes, the sort aborted by the quit", sq_case(), "pass: the sort's work aborted by the quit")
check("sort quit: a sort that came back first passes too, and says so", sq_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("\tsort_order_e\t300\t200000\t2\t0", "\tsort_order_e\t300\t200000\t1\t0") for l in lines])),
      "pass: the sort's work came back first")
check("sort quit: a sort that came back late, after half the gate's wait, fails its end and the wait", sq_case(edit_file(
    "events-1.tsv", lambda lines: [l.replace("6024000000\tsort_order_e\t300\t200000\t2\t0",
                                             "6620000000\tsort_order_e\t300\t200000\t1\t0")
                                   .replace("6026000000\tquit_wait_e", "6630000000\tquit_wait_e") for l in lines])),
      so_fails(SQ_END + "; " + SQ_WAIT))
check("sort quit: a sort that came back first, before the gate closed, passes", sq_case(edit_file(
    "events-1.tsv", lambda lines: [l.replace("6024000000\tsort_order_e\t300\t200000\t2\t0",
                                             "6019000000\tsort_order_e\t300\t200000\t1\t0") for l in lines])),
      "pass: the sort's work came back first")
check("sort quit: a worker still in at quit", sq_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("\tquit_wait_e\t259\t0\t0\t0", "\tquit_wait_e\t259\t1\t0\t0") for l in lines])), so_fails(SQ_WAIT))
check("sort quit: the wait at the gate's timeout", sq_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("6026000000\tquit_wait_e", "7021000000\tquit_wait_e") for l in lines])), so_fails(SQ_WAIT))
check("sort quit: no wait at quit", sq_case(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if "quit_wait" not in l])), so_fails(SQ_WAIT))
check("sort quit: the sort's work never reached the host", sq_case(pf_field("sort_quit", "order_begun", "0")),
      so_fails(SQ_FIRST))
check("sort quit: the quit-check didn't pass", sq_case(edit_file("measure.done", lambda lines: [
    l for l in lines if not l.startswith("quit=")])), so_fails(SQ_CLEAN))
check("sort quit: the playlist sorted after all", sq_case(None, pf_field("sort_quit_check", "order", "a200a200a200a200")),
      so_fails(SQ_SAME))
check("sort quit: the playlist not found", sq_case(None, pf_field("sort_quit_check", "found", "0")), so_fails(SQ_SAME))
check("sort quit: no smoke", sq_case(None, pf_drop("# smoke")), so_fails(SQ_SMOKE))
check("sort quit: smoke saw playback", sq_case(None, edit_file("events-1.tsv", lambda lines: [
    l.replace("is_playing=0", "is_playing=1") for l in lines])), so_fails(SQ_SMOKE))
# F2 (D303): the quit's wait held by art loads in the host, not the sort. The trial waits them out before its click and
# says what was still out; the sort's own end is checked from its sort_order_e; a failed wait names who was in.
check("sort quit: an art load out at the click", sq_case(pf_field("sort_quit", "loads_out", "3")), so_fails(SQ_ART))
check("sort quit: a recheck out at the click", sq_case(pf_field("sort_quit", "rechecks_out", "1")), so_fails(SQ_ART))
check("sort quit: a launch from before F2, with no art wait noted", sq_case(edit_file("events-1.tsv", lambda lines: [
    l.replace(" loads_out=0 rechecks_out=0 art_waited_ms=120", "") for l in lines])), so_fails(SQ_ART))
check("sort quit: the sort aborted before the quit", sq_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("6024000000\tsort_order_e", "6010000000\tsort_order_e") for l in lines])), so_fails(SQ_END))
check("sort quit: the sort's work failed", sq_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("\tsort_order_e\t300\t200000\t2\t0", "\tsort_order_e\t300\t200000\t3\t0") for l in lines])), so_fails(SQ_END))
check("sort quit: the abort ended the sort late", sq_case(edit_file("events-1.tsv", lambda lines: [
    l.replace("6024000000\tsort_order_e", "6620000000\tsort_order_e").replace("6026000000\tquit_wait_e", "6622000000\tquit_wait_e")
    for l in lines])), so_fails(SQ_END + "; " + SQ_WAIT))
SQ_STILL_IN = edit_file("events-1.tsv", lambda lines: [
    l.replace("6024000000\tsort_order_e", "7030000000\tsort_order_e").replace("6026000000\tquit_wait_e\t259\t0",
                                                                             "7021000000\tquit_wait_e\t259\t1")
    for l in lines])
check("sort quit: the sort's work still in at the wait's end", sq_case(SQ_STILL_IN), so_fails(SQ_END + "; " + SQ_WAIT))
SQ_ART_IN = edit_file("events-1.tsv", lambda lines: [l for l in lines if "quit_wait_e" not in l] + [
    "6000500000\tart_host_b\t401\t0\t0\t0", "6000600000\tart_host_b\t402\t0\t0\t0", "6000700000\tart_host_b\t403\t0\t0\t0",
    "6000800000\tart_host_e\t403\t0\t0\t0", "7021000000\tquit_wait_e\t259\t2\t0\t0"])
check("sort quit: art loads in the host at quit fail the wait", sq_case(SQ_ART_IN), so_fails(SQ_WAIT))


def sq_evidence(what, change):
    """A check's evidence on a copy of launch 1 after the change."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, SORT_QUIT_1)
        shutil.copytree(os.path.join(FIXTURES, SORT_QUIT_1), copied)
        if change:
            change(copied)
        launch = report.verdict_launch(copied)
        launch.done = report.read_done(copied)
        checks, _ = report.sort_quit_checks(launch, report.verdict_launch(os.path.join(FIXTURES, SORT_QUIT_2)))
        return next(evidence for name, _, evidence in checks if name == what)


check("sort quit: the wait's evidence names the art loads in the host, the one that came back left out",
      sq_evidence(SQ_WAIT, SQ_ART_IN), "still_in=2 wait=1000.0 ms; in the host then: art=2 sort=0")
check("sort quit: the wait's evidence names the sort still in", sq_evidence(SQ_WAIT, SQ_STILL_IN),
      "still_in=1 wait=1000.0 ms; in the host then: art=0 sort=1")
check("sort quit: the passing pair's wait evidence", sq_evidence(SQ_WAIT, None),
      "still_in=0 wait=5.0 ms; in the host then: art=0 sort=0")
check("sort quit: the sort's end, from the gate", sq_evidence(SQ_END, None), "outcome=aborted after_gate=4.0 ms before_wait_end=1")
check("sort quit: the sort's end, none", sq_evidence(SQ_END, pf_drop("\tsort_order_e\t")), "no sort_order_e after its sort_order_b")
check("sort quit: the art wait's evidence", sq_evidence(SQ_ART, None), "loads_out=0 rechecks_out=0 art_waited_ms=120")
check("sort quit: launch 1 not the quit variant",
      report.sort_quit_verdict(os.path.join(FIXTURES, SORT_OK), os.path.join(FIXTURES, SORT_QUIT_2)),
      "fail: no sort trial of variant quit in launch 1")

so_launches, so_text = label_report("sortok")
check_true("sort: the report's section", "## Header sort" in so_text and "sort r1 app, main: pass." in so_text)
check_true("sort: the numbers' table, the 200k row labelled",
           "| 200k_click (repeated items) | 1.5 | 5.5 | 4.0 | 10.0 | 130 | 11.5 | 3248 → 36400 | 12.0 | 2 / 130.0 | - |" in so_text)
check_true("sort: a 10k click's numbers", "| 10k_click | 1.5 | 5.5 | 4.0 | 10.0 | 130 | 3.2 | 812 → 9100 | 12.0 | 2 / 130.0 | - |"
           in so_text)
check_true("sort: an undo step's row (P9-8), with no spans of the sort's", "| 10k_undo | - | - | - | - | - | 0.0 | 9100 → 9100 | "
           "-1.0 | 0 / -1.0 | - |" in so_text)
check_true("sort: no arm named for a plan without own_window", "sort r1 app, main: pass." in so_text)
check("sort: no flag for a passing launch", report.sort_flags(so_launches), [])
check_true("sort: no strings in it", "SENTINEL" not in so_text)
sq_launches, sq_text = label_report("sortquit")
check_true("sort quit: the report's section", "sort_quit r1 app, quit: pass." in sq_text and "aborted by the quit" in sq_text)
for arguments, wanted in ((["--sort-verdict", os.path.join(FIXTURES, SORT_OK)], (0, "pass")),
                          (["--sort-bound-verdict", os.path.join(FIXTURES, SORT_BOUND)], (0, "pass")),
                          (["--sort-quit-verdict", os.path.join(FIXTURES, SORT_QUIT_1), os.path.join(FIXTURES, SORT_QUIT_2)],
                           (0, "pass: the sort's work aborted by the quit")),
                          (["--sort-verdict", os.path.join(FIXTURES, "nothing-here")], (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: %s %s" % (arguments[0], arguments[-1][-24:]), (done.returncode, done.stdout.strip()), wanted)

# P9-8's A/B (N15): --sort --own-window off and on launches held by step and arm. Each arm is a copy of sortok with the plan's
# own_window; the on copy's sort and undo steps drew no stale header and opened their own window.
SORT_AB_ON_STEPS = ("10k_click", "10k_click_again", "10k_undo", "10k_menu_descending", "10k_undo_sort", "50k_click",
                    "50k_click_again", "50k_undo", "50k_menu_descending", "50k_undo_sort", "200k_click", "200k_undo",
                    "10k_double_click", "10k_double_undo")


def ab_plan(value):
    def change(folder):
        path = os.path.join(folder, "plan.json")
        with open(path, encoding="utf-8") as f:
            plan = json.load(f)
        if value is None:
            plan.pop("own_window", None)
        else:
            plan["own_window"] = value
        with open(path, "w", encoding="utf-8") as f:
            json.dump(plan, f)
    return change


def ab_steps(fields, names=SORT_AB_ON_STEPS):
    """Those sort_step lines with each field= set, added at the end where the line has none."""
    def edit(lines):
        out = []
        for line in lines:
            if line.startswith("# sort_step\t") and any(" name=%s " % name in line for name in names):
                for field, value in fields.items():
                    if " %s=" % field in line:
                        line = " ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
                    else:
                        line += " %s=%s" % (field, value)
            out.append(line)
        return out
    return edit_file("events-1.tsv", edit)


AB_ON = {"stale_draws": "0", "stale_ms": "0.0", "own_windows": "1", "first_grouped_ms": "14.0"}


def ab_case(off_changes=(), on_changes=(), arms=("off", "on")):
    """sort_ab over an off copy and an on copy of sortok (or the arms given), each with its changes after the arm's own."""
    with tempfile.TemporaryDirectory() as folder:
        folders = []
        for i, arm in enumerate(arms):
            copied = os.path.join(folder, "sortab%s.sort.r%d.app.a1" % (arm, i + 1))
            shutil.copytree(os.path.join(FIXTURES, SORT_OK), copied)
            ab_plan({"off": False, "on": True}.get(arm))(copied)
            if arm == "on":
                ab_steps(AB_ON)(copied)
            for change in (off_changes if arm == "off" else on_changes):
                change(copied)
            folders.append(copied)
        return report.sort_ab(folders)


ab_lines = ab_case()
check("sort ab: the on arm drew no stale header and kept every row on top: a gain", ab_lines[-1], "result: gain")
check_true("sort ab: the launches by arm", ab_lines[0] == "Header sort A/B (P9-8): own_window off 1 launch, on 1.")
check_true("sort ab: a click's row by arm", "| 10k_click | 2 / 0 | 130.0 / 0.0 | 130.0 / 14.0 | 12.0 / 14.0 | 1/1 / 1/1 | - / 1 |"
           in ab_lines)
check_true("sort ab: an undo's row: no draw watched in the off copy", "| 10k_undo | 0 / 0 | - / 0.0 | - / 14.0 | - / 14.0 | 1/1 / "
           "1/1 | - / 1 |" in ab_lines)
check_true("sort ab: the 200k rows labelled", any(line.startswith("| 200k_click (repeated items) |") for line in ab_lines))
check_true("sort ab: the totals", any(line.startswith("Stale header time over these steps, a launch's sum, median: off ") and
                                      "on 0.0 ms" in line and "D11 measured 12.3-14.1 ms" in line for line in ab_lines))
ab_stale = ab_case(on_changes=[ab_steps({"stale_draws": "2", "stale_ms": "5000.0"}, ("10k_click",))])[-1]
check_true("sort ab: the stale time didn't drop", ab_stale.startswith("result: no gain: the stale header time didn't drop (off ")
           and ab_stale.endswith(", on 5000.0 ms)"))
check("sort ab: the row on top moved in the on arm", ab_case(on_changes=[ab_steps({"top_after": "7400"}, ("50k_undo",))])[-1],
      "result: no gain: the row on top moved with own_window on in 50k_undo")
check("sort ab: an own window in the off arm", ab_case(off_changes=[ab_steps({"own_windows": "1"}, ("10k_click",))])[-1],
      "result: no gain: an own window with own_window off: the flag didn't take")
check("sort ab: no own window in the on arm", ab_case(on_changes=[ab_steps({"own_windows": "0"})])[-1],
      "result: no gain: no own window in an own_window on launch: the flag didn't take")
check("sort ab: one arm only", ab_case(arms=("on",))[-1], "result: no gain: no launch with own_window off")
check("sort ab: the off arm only: no row on top lost in an arm with no launch", ab_case(arms=("off",))[-1],
      "result: no gain: no launch with own_window on")
check("sort ab: a plan without own_window", ab_case(arms=("off", "on", "none"))[-1],
      "result: no gain: sortabnone.sort.r3.app.a1 has no own_window in its plan")
check("sort ab: a launch whose sort verdict fails", ab_case(on_changes=[so_step("10k_click", "verified", "0")])[-1],
      "result: no gain: sortabon.sort.r2.app.a1 (own_window on) fail: " + SO_CLICK)
with tempfile.TemporaryDirectory() as folder:
    copied = os.path.join(folder, "sortabon.sort.r1.app.a1")
    shutil.copytree(os.path.join(FIXTURES, SORT_OK), copied)
    ab_plan(True)(copied)
    ab_launches, _ = report.load_launches(folder, "sortabon")
    for launch in ab_launches:
        report.analyse_launch(launch)
    ab_text = report.build_report("sortabon", ab_launches, 0)
    check_true("sort ab: the report names the arm", "sort r1 app, main, own_window on: pass." in ab_text)
    edit_file("events-1.tsv", lambda lines: lines + ["# own_window_error\t9000000000\treason=not_a_bool"])(copied)
    check_true("sort ab: a refused own_window is an error of the launch",
               any("refused the plan's own_window" in e for e in report.verdict_launch(copied).errors))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--sort-ab", copied], stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, universal_newlines=True)
    check("the command line: --sort-ab", (done.returncode, done.stdout.strip().splitlines()[-1]),
          (0, "result: no gain: no launch with own_window off; no own window in an own_window on launch: the flag didn't take"))

# The shell trial (P9-9; measure_open_path.sh --shell-trial): stmain is the main run's three launches, stfault after_layout's
# two. Each failing case is a copy of the run with one thing broken; the skip_restore control is built from stmain.
ST_MAIN = ["stmain.shell_trial.r%d.app.a1" % n for n in (1, 2, 3)]
ST_FAULT = ["stfault.shell_trial.r%d.app.a1" % n for n in (1, 2)]
ST_PRE, ST_WRITTEN = "1a" * 32, "2b" * 32


def st_case(names, changes=None, judge=None):
    """The shell trial verdict of copies of the fixtures names, after changes: {launch number: [change(folder), ...]}. judge,
    given, takes the copies' folders instead of the verdict."""
    with tempfile.TemporaryDirectory() as folder:
        copies = []
        for name in names:
            copied = os.path.join(folder, name)
            shutil.copytree(os.path.join(FIXTURES, name), copied)
            copies.append(copied)
        for number, edits in (changes or {}).items():
            for edit in edits:
                edit(copies[number - 1])
        return (judge or report.shell_trial_verdict)(copies)


def st_r2(folders):
    """What a run's launches say of R2, by its state alone."""
    return report.shell_trial_r2([report.shell_verdict_launch(folder) for folder in folders])[0]


def st_checks(folders):
    """The names of a run's checks, in order."""
    return [what for what, _, _ in report.shell_trial_checks([report.shell_verdict_launch(folder) for folder in folders])]


def st_line(tag, **fields):
    """The first "# <tag>" line of the events with each field= set."""
    def edit(lines):
        out, done = [], False
        for line in lines:
            if not done and line.startswith("# %s\t" % tag):
                done = True
                for field, value in fields.items():
                    line = " ".join(field + "=" + value if word.startswith(field + "=") else word for word in line.split(" "))
            out.append(line)
        return out
    return edit_file("events-1.tsv", edit)


def st_census(when, start, field, value):
    """census-<when>.txt with field= set on its first line that starts with start."""
    return edit_file("census-%s.txt" % when, lambda lines: set_field(lines, start, field, value))


def st_plan_run(run, fault=None):
    def change(folder):
        path = os.path.join(folder, "plan.json")
        with open(path, encoding="utf-8") as f:
            plan = json.load(f)
        plan["trials"][0]["run"] = run
        if fault:
            plan["trials"][0]["fault"] = fault
        with open(path, "w", encoding="utf-8") as f:
            json.dump(plan, f)
    return change


st_main_launches = [report.shell_verdict_launch(os.path.join(FIXTURES, name)) for name in ST_MAIN]
check("shell trial: the main run passes", st_case(ST_MAIN), "pass")
check("shell trial: the main run's checks", [what for what, _, _ in report.shell_trial_checks(st_main_launches)], [
    report.ST_SWITCH, report.ST_SAVED, report.ST_R2, report.ST_RESTART % 1, report.ST_HOSTED, report.ST_BACK % "in_shell",
    report.ST_RESTART % 2, report.ST_AFTER_BACK, report.ST_L3_LAYOUT, report.ST_L3_MODE, report.ST_L3_PANELS,
    report.ST_L3_SMOKE, report.ST_L3_CENSUS, report.ST_WORDS, report.ST_PREFS, report.ST_MANIFEST, report.ST_PLAYED])
# R2 (the stop condition) is judged only where launch 1's switch is shown to have written the line: its line read the line
# back and the census after launch 1 holds its saved copy and state.txt; and rewritten only when the layout launch 2 found
# isn't the line either. Anything else is "not measured", which fails the run on ST_R2_MEASURED, never on ST_R2.
st_rewritten = [st_census(when, "layout", field, value) for when in ("after",) for field, value in (("vh", ST_PRE),
                                                                                                   ("bytes", "993"))]
st_rewritten_2 = [st_census("before", "layout", "vh", ST_PRE), st_census("before", "layout", "bytes", "993")]
check("shell trial: R2 not holding, the host's layout back at quit", st_case(ST_MAIN, {1: st_rewritten, 2: st_rewritten_2}),
      "fail: " + report.ST_R2)
check("shell trial: R2 not holding reads rewritten", st_case(ST_MAIN, {1: st_rewritten, 2: st_rewritten_2}, st_r2),
      "rewritten")
check("shell trial: R2 holding reads held", st_case(ST_MAIN, judge=st_r2), "held")
check("shell trial: a switch stopped at its fault doesn't take R2", st_case(ST_FAULT, judge=st_r2), "not taken")
check("shell trial: R2 with the censuses after launch 1 and before launch 2 disagreeing: not measured",
      st_case(ST_MAIN, {1: st_rewritten}), "fail: " + report.ST_R2_MEASURED)
check("shell trial: R2 where launch 1's switch failed: not measured", st_case(ST_MAIN, {
    1: [st_line("shell_trial", result="failed"), st_census("after", "layout", "vh", ST_PRE),
        st_census("after", "layout", "bytes", "993")], 2: st_rewritten_2}), "fail: " + "; ".join([
            report.ST_SWITCH, report.ST_R2_MEASURED]))
check("shell trial: R2 where launch 1's line never read the written line back: not measured", st_case(ST_MAIN, {
    1: [st_line("shell_trial", layout_sha=ST_PRE)] + st_rewritten, 2: st_rewritten_2}), "fail: " + report.ST_R2_MEASURED)
check("shell trial: R2 where the census after launch 1 has no state.txt: not measured", st_case(ST_MAIN, {
    1: [st_census("after", "shell_trial file=state", "vh", "none"), st_census("after", "shell_trial file=state", "bytes", "-")]
    + st_rewritten, 2: st_rewritten_2}), "fail: " + report.ST_R2_MEASURED)
check("shell trial: R2 where the census after launch 1 can't read the layout: not measured", st_case(ST_MAIN, {
    1: [st_census("after", "layout", "vh", "error")]}), "fail: " + report.ST_R2_MEASURED)
check("shell trial: a saved copy that isn't the layout before", st_case(ST_MAIN, {1: [
    st_census("after", "shell_trial file=saved", "vh", "5e" * 32)]}), "fail: " + report.ST_SAVED)
check("shell trial: a saved copy one byte short", st_case(ST_MAIN, {1: [
    st_census("after", "shell_trial file=saved", "bytes", "992")]}), "fail: " + report.ST_SAVED)
check("shell trial: a switch from another mode", st_case(ST_MAIN, {1: [st_line("shell_trial", mode_before="own_layout")]}),
      "fail: " + report.ST_SWITCH)
check("shell trial: a restart that ran, or none", st_case(ST_MAIN, {1: [st_line("shell_trial", restart="none")]}),
      "fail: " + report.ST_RESTART % 1)
check("shell trial: launch 2's Back with no restart recorded", st_case(ST_MAIN, {2: [
    st_line("shell_trial", restart="none", restarts="0")]}), "fail: " + report.ST_RESTART % 2)
check("shell trial: the shell not hosting SimPlaylist", st_case(ST_MAIN, {2: [
    st_line("shell_trial_panel", host="0", slot="-")]}), "fail: " + report.ST_HOSTED)
check("shell trial: hosted in another slot", st_case(ST_MAIN, {2: [st_line("shell_trial_panel", slot="main")]}),
      "fail: " + report.ST_HOSTED)
check("shell trial: a Back that put other bytes back", st_case(ST_MAIN, {2: [st_line("shell_trial", layout_sha=ST_WRITTEN)]}),
      "fail: " + report.ST_BACK % "in_shell")
check("shell trial: a Back that kept an edit no one made", st_case(ST_MAIN, {2: [st_line("shell_trial", kept_edited="1")]}),
      "fail: " + report.ST_BACK % "in_shell")
check("shell trial: state.txt left after the Back", st_case(ST_MAIN, {2: [
    st_census("after", "shell_trial file=state", "vh", "3c" * 32)]}), "fail: " + report.ST_AFTER_BACK)
check("shell trial: launch 3 finds another layout", st_case(ST_MAIN, {3: [
    st_census("before", "layout", "vh", ST_WRITTEN), st_census("after", "layout", "vh", ST_WRITTEN)]}),
      "fail: " + report.ST_L3_LAYOUT)
check("shell trial: launch 3 writes a trial file", st_case(ST_MAIN, {3: [
    st_census("after", "shell_trial file=edited", "vh", "6f" * 32)]}), "fail: " + report.ST_L3_MODE)
check("shell trial: launch 3 reads another mode", st_case(ST_MAIN, {3: [st_line("shell_trial", mode="own_layout")]}),
      "fail: " + report.ST_L3_MODE)
# N17 (D297): a line can carry layout_changed and record_not_removed, words the report knows; a word it doesn't know fails
# ST_WORDS as well.
check("shell trial: launch 3 reads layout_changed", st_case(ST_MAIN, {3: [st_line("shell_trial", mode="layout_changed")]}),
      "fail: " + report.ST_L3_MODE)
check("shell trial: launch 3 reads a mode the probe doesn't have", st_case(ST_MAIN, {3: [
    st_line("shell_trial", mode="in_shell_changed")]}), "fail: " + report.ST_L3_MODE + "; " + report.ST_WORDS)
check("shell trial: a Back that couldn't remove state.txt", st_case(ST_MAIN, {2: [
    st_line("shell_trial", result="record_not_removed")]}), "fail: " + report.ST_BACK % "in_shell")
check("shell trial: a result the probe doesn't have", st_case(ST_MAIN, {2: [st_line("shell_trial", result="restored")]}),
      "fail: " + report.ST_BACK % "in_shell" + "; " + report.ST_WORDS)
# The words are the sources': ShellTrial.h's mode names, and the results the probe's shell trial writes.
with open(os.path.join(HERE, "..", "src", "Core", "ShellTrial.h"), encoding="utf-8") as f:
    ST_SOURCE_MODES = re.findall(r'case ShellTrialMode::\w+: return "([a-z_]+)";', f.read())
with open(os.path.join(HERE, "..", "src", "Integration", "OpenPathProbe.mm"), encoding="utf-8") as f:
    ST_PROBE = f.read()
ST_PROBE_ALL = ST_PROBE
ST_PROBE = ST_PROBE[ST_PROBE.index('// --- Trial kind "shell_trial"'):ST_PROBE.index("void runShellTrialTrial(")]
ST_SOURCE_RESULTS = set(re.findall(r'\bresult = "([a-z_]+)"', ST_PROBE))
check("shell trial: the report's modes are ShellTrial.h's", sorted(report.SHELL_TRIAL_MODES), sorted(ST_SOURCE_MODES))
check_true("with layout_changed among them (N17)", "layout_changed" in report.SHELL_TRIAL_MODES)
check("shell trial: the report's results are the probe's", sorted(report.SHELL_TRIAL_RESULTS), sorted(ST_SOURCE_RESULTS))
check_true("with record_not_removed among them (N17)", "record_not_removed" in report.SHELL_TRIAL_RESULTS)
check("shell trial: launch 3's panels not a plain launch's", st_case(ST_MAIN, {3: [
    st_line("shell_trial_panel", host="1", slot="page")]}), "fail: " + report.ST_L3_PANELS)
check("shell trial: listops failed in launch 3", st_case(ST_MAIN, {3: [edit_file("events-1.tsv", lambda lines: [
    l.replace("kind=listops status=ok", "kind=listops status=error") for l in lines])]}), "fail: " + report.ST_L3_SMOKE)
check("shell trial: launch 3's census changed", st_case(ST_MAIN, {3: [
    st_census("after", "pl i=1", "markers", "98" * 32)]}), "fail: " + report.ST_L3_CENSUS)
check("shell trial: a prefs stop in a launch", st_case(ST_MAIN, {2: [edit_file("measure.done", lambda lines: [
    "prefs=stop" if l.startswith("prefs=") else l for l in lines])]}), "fail: " + report.ST_PREFS)
check("shell trial: the daily files changed", st_case(ST_MAIN, {1: [edit_file("measure.done", lambda lines: [
    "manifest=changed" if l.startswith("manifest=") else l for l in lines])]}), "fail: " + report.ST_MANIFEST)
check("shell trial: a guard stop", st_case(ST_MAIN, {2: [edit_file("events-1.tsv", lambda lines: lines + [
    "# guard\t9000000000\tstop why=starting"])]}), "fail: " + report.ST_PLAYED)
check("shell trial: the launches out of order", st_case([ST_MAIN[1], ST_MAIN[0], ST_MAIN[2]]),
      "fail: The run's launches, one action each: switch, back, mode")
check("shell trial: a launch short", st_case(ST_MAIN[:2]), "fail: The run's launches, one action each: switch, back, mode")
check("shell trial: a run it doesn't know", st_case(ST_MAIN, {1: [st_plan_run("restart")]}),
      "fail: The plan names a shell trial run")
check("shell trial: version 4 censuses, with no layout line", st_case(ST_MAIN, {1: [
    edit_file("census-before.txt", lambda lines: [l for l in lines if not l.startswith(("layout ", "shell_trial "))])]}),
      "fail: " + "; ".join([report.ST_SAVED, report.ST_BACK % "in_shell", report.ST_AFTER_BACK, report.ST_L3_LAYOUT]))
# The negative control, skip_restore: a Back that wrote nothing and said done. It must fail, on the files and the modes.
st_skip = {
    2: [st_plan_run("skip_restore", "skip_restore"), st_line("shell_trial", fault="skip_restore", mode="in_shell",
                                                             layout_sha=ST_WRITTEN),
        edit_file("census-after.txt", lambda lines: [l for l in open(os.path.join(FIXTURES, ST_MAIN[1], "census-before.txt"),
                                                                     encoding="utf-8").read().splitlines()])],
    3: [st_plan_run("skip_restore"),
        st_line("shell_trial", mode_before="in_shell", mode="in_shell", layout_sha=ST_WRITTEN),
        st_line("shell_trial_panel", host="1", slot="page"),
        edit_file("census-before.txt", lambda lines: [l for l in open(os.path.join(FIXTURES, ST_MAIN[1], "census-before.txt"),
                                                                      encoding="utf-8").read().splitlines()]),
        edit_file("census-after.txt", lambda lines: [l for l in open(os.path.join(FIXTURES, ST_MAIN[1], "census-before.txt"),
                                                                     encoding="utf-8").read().splitlines()])],
}
st_skip[1] = [st_plan_run("skip_restore")]
check("shell trial: the negative control skip_restore fails for what it skipped", st_case(ST_MAIN, st_skip),
      "fail: " + "; ".join([report.ST_BACK % "in_shell", report.ST_AFTER_BACK, report.ST_L3_LAYOUT, report.ST_L3_MODE,
                            report.ST_L3_PANELS]))
# edited: the edit between launches 1 and 2, kept by the Back.
st_edit, st_edit_vh = {}, "7a" * 32
st_edit[1] = [st_plan_run("edited")]
st_edit[2] = [st_plan_run("edited"), st_census("before", "layout", "vh", st_edit_vh), st_census("before", "layout", "bytes", "37"),
              st_line("shell_trial", mode_before="in_shell_edited", kept_edited="1"),
              st_census("after", "shell_trial file=edited", "vh", st_edit_vh),
              st_census("after", "shell_trial file=edited", "bytes", "37"),
              st_census("after", "shell_trial folder", "entries", "2")]
st_edit[3] = [st_plan_run("edited")] + [st_census(when, "shell_trial file=edited", field, value) for when in ("before", "after")
                                        for field, value in (("vh", st_edit_vh), ("bytes", "37"))] + [
    st_census(when, "shell_trial folder", "entries", "2") for when in ("before", "after")]
check("shell trial: edited passes with the edit kept", st_case(ST_MAIN, st_edit), "pass")
st_edit_lost = dict(st_edit)
st_edit_lost[2] = st_edit[2][:-3] + [st_census("after", "shell_trial folder", "entries", "2")]
check("shell trial: edited with the edit lost", st_case(ST_MAIN, st_edit_lost), "fail: " + report.ST_KEPT)
st_edit_none = dict(st_edit)
st_edit_none[2] = [st_plan_run("edited"), st_line("shell_trial", mode_before="in_shell_edited", kept_edited="1")]
check("shell trial: edited where no edit took", st_case(ST_MAIN, st_edit_none),
      "fail: " + "; ".join([report.ST_EDIT, report.ST_KEPT]))
# The fault runs.
check("shell trial: after_layout passes", st_case(ST_FAULT), "pass")
check("shell trial: no fault exit noted", st_case(ST_FAULT, {1: [edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not l.startswith("# fault_exit")])]}), "fail: " + report.ST_FAULT % (1, "after_layout"))
check("shell trial: a fault launch that ended its trial", st_case(ST_FAULT, {1: [edit_file("events-1.tsv", lambda lines: lines + [
    "# trial_end\t2200000002\tindex=0 kind=shell_trial status=ok elapsed_ms=1 guard_stops=0"])]}),
      "fail: " + report.ST_FAULT % (1, "after_layout"))
check("shell trial: the line not written at the fault", st_case(ST_FAULT, {1: [st_line("shell_trial", step="end")]}),
      "fail: " + report.ST_FAULT % (1, "after_layout"))
check("shell trial: the layout not written at after_layout", st_case(ST_FAULT, {
    1: [st_census("after", "layout", "vh", ST_PRE)]}),
      "fail: " + report.ST_FAULT_FILES % ("after_layout", "there", "the written line"))
check("shell trial: the mode launch reads another mode", st_case(ST_FAULT, {2: [st_line("shell_trial", mode="ready")]}),
      "fail: " + report.ST_MODE % (2, "in_shell", "the written line"))
check("shell trial: the mode launch writes", st_case(ST_FAULT, {2: [st_census("after", "layout", "vh", ST_PRE)]}),
      "fail: " + report.ST_MODE % (2, "in_shell", "the written line"))
check("shell trial: the shell not showing after after_layout", st_case(ST_FAULT, {2: [
    st_line("shell_trial_panel", host="0", slot="-")]}), "fail: " + report.ST_SHOWN % 2)
st_state = {1: [st_plan_run("after_state", "after_state"), st_line("shell_trial", fault="after_state", step="after_state"),
                st_line("fault_exit", point="after_state"), st_census("after", "layout", "vh", ST_PRE),
                st_census("after", "layout", "bytes", "993")],
            2: [st_plan_run("after_state"), st_line("shell_trial", mode="own_layout"),
                st_line("shell_trial_panel", host="0", slot="-")] + [
                st_census(when, "layout", field, value) for when in ("before", "after")
                for field, value in (("vh", ST_PRE), ("bytes", "993"))]}
check("shell trial: after_state passes: own_layout, the layout as before", st_case(ST_FAULT, st_state), "pass")
st_saved = dict(st_state)
st_saved[1] = [st_plan_run("after_saved", "after_saved"), st_line("shell_trial", fault="after_saved", step="after_saved"),
               st_line("fault_exit", point="after_saved")] + st_state[1][3:]
st_saved[2] = [st_plan_run("after_saved")] + st_state[2][1:]
check("shell trial: after_saved with state.txt there fails: it comes after the saved copy",
      st_case(ST_FAULT, st_saved), "fail: " + "; ".join([
          report.ST_FAULT_FILES % ("after_saved", "not there", "as before the run"),
          report.ST_MODE % (2, "ready", "as before the run")]))
# corrupt_saved, back_after_restore and back_after_edited_copy, built from stmain's launches and stfault's (a launch that
# stopped at its fault, and a mode launch). Each file in a census is (vh, bytes).
ST_PRE_F, ST_WRITTEN_F, ST_STATE_F, ST_NONE_F = (ST_PRE, "993"), (ST_WRITTEN, "124"), ("3c" * 32, "200"), ("none", "-")
ST_EDIT_F, ST_FLIPPED_F = ("7a" * 32, "37"), ("5f" * 32, "993")


def st_files(when, layout=None, saved=None, state=None, edited=None):
    """census-<when>.txt with UI-Layout.txt and the trial's files set, None leaving one as it is, and a present folder's
    entries counted again."""
    def edit(lines):
        for start, found in (("layout ", layout), ("shell_trial file=saved ", saved), ("shell_trial file=state ", state),
                             ("shell_trial file=edited ", edited)):
            if found is not None:
                lines = set_field(set_field(lines, start, "vh", found[0]), start, "bytes", found[1])
        entries = sum(1 for l in lines if l.startswith("shell_trial file=") and " vh=none " not in l)
        return set_field(lines, "shell_trial folder=present", "entries", str(entries))
    return edit_file("census-%s.txt" % when, edit)


def st_plan(**fields):
    """plan.json with fields set on its shell_trial, a None one removed."""
    def change(folder):
        path = os.path.join(folder, "plan.json")
        with open(path, encoding="utf-8") as f:
            plan = json.load(f)
        for field, value in fields.items():
            if value is None:
                plan["trials"][0].pop(field, None)
            else:
                plan["trials"][0][field] = value
        with open(path, "w", encoding="utf-8") as f:
            json.dump(plan, f)
    return change


def st_with(case, number, *edits):
    """A copy of case with edits after launch number's own."""
    out = dict(case)
    out[number] = case[number] + list(edits)
    return out


ST_IN_SHELL_FILES = dict(layout=ST_WRITTEN_F, saved=ST_PRE_F, state=ST_STATE_F, edited=ST_NONE_F)

# corrupt_saved: launch 2's Back with a byte of the saved copy flipped refuses it; launch 3 reads backup_damaged.
ST_CORRUPT_RUN = [ST_MAIN[0], ST_MAIN[1], ST_FAULT[1]]
st_corrupt = {
    1: [st_plan_run("corrupt_saved")],
    2: [st_plan(run="corrupt_saved", fault="corrupt_saved"),
        st_line("shell_trial", fault="corrupt_saved", result="backup_damaged", mode="backup_damaged", layout_sha=ST_WRITTEN,
                layout_changed="0", restart="none", restarts="0"),
        st_files("after", layout=ST_WRITTEN_F, saved=ST_FLIPPED_F, state=ST_STATE_F, edited=ST_NONE_F)],
    3: [st_plan_run("corrupt_saved"),
        st_line("shell_trial", mode_before="backup_damaged", mode="backup_damaged", layout_sha=ST_WRITTEN)] + [
        st_files(when, layout=ST_WRITTEN_F, saved=ST_FLIPPED_F, state=ST_STATE_F, edited=ST_NONE_F)
        for when in ("before", "after")],
}
check("shell trial: corrupt_saved passes: Back refused, launch 3 reads backup_damaged", st_case(ST_CORRUPT_RUN, st_corrupt),
      "pass")
check("shell trial: corrupt_saved's checks", st_case(ST_CORRUPT_RUN, st_corrupt, st_checks)[4:6],
      [report.ST_CORRUPT, report.ST_MODE % (3, "backup_damaged", "the written line")])
check("shell trial: corrupt_saved's Back that didn't refuse", st_case(ST_CORRUPT_RUN, st_with(st_corrupt, 2, st_line(
    "shell_trial", result="done"))), "fail: " + report.ST_CORRUPT)
check("shell trial: corrupt_saved's Back that wrote the layout anyway", st_case(ST_CORRUPT_RUN, st_with(st_corrupt, 2, st_files(
    "after", layout=ST_PRE_F))), "fail: " + report.ST_CORRUPT)
check("shell trial: corrupt_saved's flip that didn't take", st_case(ST_CORRUPT_RUN, st_with(st_corrupt, 2, st_files(
    "after", saved=ST_PRE_F))), "fail: " + report.ST_CORRUPT)
check("shell trial: corrupt_saved's Back that removed state.txt", st_case(ST_CORRUPT_RUN, st_with(st_corrupt, 2, st_files(
    "after", state=ST_NONE_F))), "fail: " + report.ST_CORRUPT)
check("shell trial: corrupt_saved's launch 3 reads in_shell", st_case(ST_CORRUPT_RUN, st_with(st_corrupt, 3, st_line(
    "shell_trial", mode="in_shell"))), "fail: " + report.ST_MODE % (3, "backup_damaged", "the written line"))

# back_after_restore: launch 2's Back stops once the layout is restored, state.txt still there; launch 3 reads own_layout.
ST_BACK_RUN = [ST_MAIN[0], ST_FAULT[0], ST_FAULT[1]]
st_back_restore = {
    1: [st_plan_run("back_after_restore")],
    2: [st_plan(run="back_after_restore", action="back", fault="back_after_restore"),
        st_line("trial_begin", action="back", fault="back_after_restore", mode="in_shell", layout_sha=ST_WRITTEN),
        st_line("shell_trial_panel", host="1", slot="page"),
        st_line("shell_trial", action="back", fault="back_after_restore", step="back_after_restore", mode_before="in_shell",
                mode="own_layout", layout_sha=ST_PRE),
        st_line("fault_exit", point="back_after_restore"),
        st_files("before", **ST_IN_SHELL_FILES),
        st_files("after", layout=ST_PRE_F, saved=ST_PRE_F, state=ST_STATE_F, edited=ST_NONE_F)],
    3: [st_plan_run("back_after_restore"),
        st_line("trial_begin", mode="own_layout", layout_sha=ST_PRE),
        st_line("shell_trial_panel", host="0", slot="-"),
        st_line("shell_trial", mode_before="own_layout", mode="own_layout", layout_sha=ST_PRE)] + [
        st_files(when, layout=ST_PRE_F, saved=ST_PRE_F, state=ST_STATE_F, edited=ST_NONE_F) for when in ("before", "after")],
}
check("shell trial: back_after_restore passes: stopped with the layout back, launch 3 reads own_layout",
      st_case(ST_BACK_RUN, st_back_restore), "pass")
check("shell trial: back_after_restore's checks", st_case(ST_BACK_RUN, st_back_restore, st_checks)[4:7], [
    report.ST_FAULT % (2, "back_after_restore"), report.ST_FAULT_FILES % ("back_after_restore", "there", "as before the run"),
    report.ST_MODE % (3, "own_layout", "as before the run")])
check("shell trial: back_after_restore with no fault exit", st_case(ST_BACK_RUN, st_with(st_back_restore, 2, edit_file(
    "events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# fault_exit")]))),
      "fail: " + report.ST_FAULT % (2, "back_after_restore"))
check("shell trial: back_after_restore stopped before the layout was restored", st_case(ST_BACK_RUN, st_with(
    st_back_restore, 2, st_files("after", layout=ST_WRITTEN_F))),
      "fail: " + report.ST_FAULT_FILES % ("back_after_restore", "there", "as before the run"))
check("shell trial: back_after_restore with state.txt gone at the fault", st_case(ST_BACK_RUN, st_with(
    st_back_restore, 2, st_files("after", state=ST_NONE_F))),
      "fail: " + report.ST_FAULT_FILES % ("back_after_restore", "there", "as before the run"))
check("shell trial: back_after_restore's launch 3 reads ready", st_case(ST_BACK_RUN, st_with(st_back_restore, 3, st_line(
    "shell_trial", mode="ready"))), "fail: " + report.ST_MODE % (3, "own_layout", "as before the run"))
check("shell trial: back_after_restore's launch 3 writes", st_case(ST_BACK_RUN, st_with(st_back_restore, 3, st_files(
    "after", state=ST_NONE_F))), "fail: " + report.ST_MODE % (3, "own_layout", "as before the run"))

# back_after_edited_copy (N7): the driver's edit between launches 1 and 2; launch 2's Back writes the edit's copy and stops
# there, the layout not yet restored; launch 3 reads in_shell_edited (ShellTrialTests' row for that crash point) with the edit
# in place and its copy kept, and its Back runs to its end.
ST_EDITED_COPY_RUN = [ST_MAIN[0], ST_FAULT[0], ST_MAIN[1]]
ST_EDITED_FILES = dict(layout=ST_EDIT_F, saved=ST_PRE_F, state=ST_STATE_F, edited=ST_EDIT_F)
st_edited_copy = {
    1: [st_plan_run("back_after_edited_copy")],
    2: [st_plan(run="back_after_edited_copy", action="back", fault="back_after_edited_copy"),
        st_line("trial_begin", action="back", fault="back_after_edited_copy", mode="in_shell_edited", layout_sha=ST_EDIT_F[0]),
        st_line("shell_trial_panel", host="1", slot="page"),
        st_line("shell_trial", action="back", fault="back_after_edited_copy", step="back_after_edited_copy",
                mode_before="in_shell_edited", mode="in_shell_edited", layout_sha=ST_EDIT_F[0], layout_changed="0",
                kept_edited="1"),
        st_line("fault_exit", point="back_after_edited_copy"),
        st_files("before", layout=ST_EDIT_F, saved=ST_PRE_F, state=ST_STATE_F, edited=ST_NONE_F),
        st_files("after", **ST_EDITED_FILES)],
    3: [st_plan_run("back_after_edited_copy"),
        st_line("trial_begin", mode="in_shell_edited", layout_sha=ST_EDIT_F[0]),
        st_line("shell_trial", mode_before="in_shell_edited", kept_edited="1"),
        st_files("before", **ST_EDITED_FILES),
        st_files("after", layout=ST_PRE_F, saved=ST_PRE_F, state=ST_NONE_F, edited=ST_EDIT_F)],
}
check("shell trial: back_after_edited_copy passes: the edit's copy written at the fault, launch 3's Back ends",
      st_case(ST_EDITED_COPY_RUN, st_edited_copy), "pass")
check("shell trial: back_after_edited_copy's checks", st_case(ST_EDITED_COPY_RUN, st_edited_copy, st_checks)[4:10], [
    report.ST_EDIT, report.ST_FAULT % (2, "back_after_edited_copy"),
    report.ST_FAULT_FILES % ("back_after_edited_copy", "there", "the edit, its copy kept"),
    report.ST_RESUME_MODE % (3, "in_shell_edited"), report.ST_RESUME_BACK % 3, report.ST_RESTART % 3])
ST_EDITED_COPY_FILES = report.ST_FAULT_FILES % ("back_after_edited_copy", "there", "the edit, its copy kept")
check("shell trial: back_after_edited_copy as P9-9b ran it, with no edit, fails", st_case(ST_EDITED_COPY_RUN, {
    1: st_edited_copy[1],
    2: [st_plan(run="back_after_edited_copy", action="back", fault="back_after_edited_copy"),
        st_line("shell_trial", action="back", fault="back_after_edited_copy", step="back_after_edited_copy",
                mode_before="in_shell", mode="in_shell", layout_sha=ST_WRITTEN, layout_changed="0"),
        st_line("fault_exit", point="back_after_edited_copy"),
        st_files("before", **ST_IN_SHELL_FILES), st_files("after", **ST_IN_SHELL_FILES)],
    3: [st_plan_run("back_after_edited_copy"), st_files("before", **ST_IN_SHELL_FILES),
        st_files("after", layout=ST_PRE_F, saved=ST_PRE_F, state=ST_NONE_F, edited=ST_NONE_F)]}), "fail: " + "; ".join([
            report.ST_EDIT, ST_EDITED_COPY_FILES, report.ST_RESUME_MODE % (3, "in_shell_edited"),
            report.ST_RESUME_BACK % 3]))
check("shell trial: back_after_edited_copy stopped before the edit's copy was written", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 2, st_files("after", edited=ST_NONE_F))), "fail: " + ST_EDITED_COPY_FILES)
check("shell trial: back_after_edited_copy with another copy than the edit", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 2, st_files("after", edited=ST_WRITTEN_F))), "fail: " + ST_EDITED_COPY_FILES)
check("shell trial: back_after_edited_copy stopped after the layout was restored", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 2, st_files("after", layout=ST_PRE_F))), "fail: " + ST_EDITED_COPY_FILES)
check("shell trial: back_after_edited_copy's launch 2 that ended its trial", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 2, st_line("shell_trial", step="end"))), "fail: " + report.ST_FAULT % (2, "back_after_edited_copy"))
check("shell trial: back_after_edited_copy's launch 3 reads another mode", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 3, st_line("shell_trial", mode_before="layout_changed"))),
      "fail: " + report.ST_RESUME_MODE % (3, "in_shell_edited"))
check("shell trial: back_after_edited_copy's launch 3 finds no copy of the edit", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 3, st_files("before", edited=ST_NONE_F))), "fail: " + report.ST_RESUME_MODE % (3, "in_shell_edited"))
check("shell trial: back_after_edited_copy's launch 3 finds the layout restored", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 3, st_files("before", layout=ST_PRE_F))), "fail: " + report.ST_RESUME_MODE % (3, "in_shell_edited"))
check("shell trial: back_after_edited_copy's launch 3 Back that left state.txt", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 3, st_files("after", state=ST_STATE_F))), "fail: " + report.ST_RESUME_BACK % 3)
check("shell trial: back_after_edited_copy's launch 3 Back that lost the edit's copy", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 3, st_files("after", edited=ST_NONE_F))), "fail: " + report.ST_RESUME_BACK % 3)
check("shell trial: back_after_edited_copy's launch 3 Back that kept no edit", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 3, st_line("shell_trial", kept_edited="0"))), "fail: " + report.ST_RESUME_BACK % 3)
check("shell trial: back_after_edited_copy's launch 3 Back with no restart recorded", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 3, st_line("shell_trial", restart="none", restarts="0"))), "fail: " + report.ST_RESTART % 3)
check("shell trial: back_after_edited_copy's launch 3 reading mode, as before P9-9d", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 3, st_plan(action="mode"))), "fail: The run's launches, one action each: switch, back, back")
# R2 in a run with the driver's edit: the census before launch 2 holds the edit, which isn't the line either.
check("shell trial: R2 not holding in back_after_edited_copy reads rewritten", st_case(ST_EDITED_COPY_RUN, st_with(
    st_edited_copy, 1, *st_rewritten), st_r2), "rewritten")
check("shell trial: and fails on R2", st_case(ST_EDITED_COPY_RUN, st_with(st_edited_copy, 1, *st_rewritten)),
      "fail: " + report.ST_R2)

st_lines, st_text = label_report("stmain")
check_true("shell trial: the report's section", "## Shell trial" in st_text and "Run main: pass." in st_text)
check_true("shell trial: the window after the outside write, noted",
           "Launch 1's window a second after the outside write: the same panels" in st_text)
check("shell trial: no flag for a passing run", report.shell_trial_flags(st_lines), [])
st_fault_lines, st_fault_text = label_report("stfault")
check_true("shell trial: a fault launch's census says why it has no in-process part",
           "the launch exited at its shell trial fault" in st_fault_text)
check_true("shell trial: the launch counts once wait took its fault exit",
           [l.rep for l in st_fault_lines] == [1, 2] and st_fault_lines[0].fault_exit.get("point") == "after_layout")
for arguments, wanted in ((["--shell-trial-verdict"] + [os.path.join(FIXTURES, n) for n in ST_MAIN], (0, "pass")),
                          (["--shell-trial-verdict"] + [os.path.join(FIXTURES, n) for n in ST_FAULT], (0, "pass")),
                          (["--shell-trial-verdict", os.path.join(FIXTURES, ST_MAIN[0])], (2, "")),
                          (["--shell-trial-verdict", os.path.join(FIXTURES, ST_MAIN[0]), os.path.join(FIXTURES, "nothing-here")],
                           (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: --shell-trial-verdict with %d folders, %s" % (len(arguments) - 1, arguments[-1][-28:]),
          (done.returncode, done.stdout.strip()), wanted)
for arguments, wanted in ((["--shell-trial-r2"] + [os.path.join(FIXTURES, n) for n in ST_MAIN], (0, "held: UI-Layout.txt")),
                          (["--shell-trial-r2"] + [os.path.join(FIXTURES, n) for n in ST_FAULT],
                           (0, "not taken: launch 1 of after_layout stops at its fault")),
                          (["--shell-trial-r2", os.path.join(FIXTURES, ST_MAIN[0])], (2, "")),
                          (["--shell-trial-r2", os.path.join(FIXTURES, ST_MAIN[0]), os.path.join(FIXTURES, "nothing-here")],
                           (1, ""))):
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT] + arguments, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          universal_newlines=True)
    check("the command line: --shell-trial-r2 with %d folders, %s" % (len(arguments) - 1, arguments[-1][-28:]),
          (done.returncode, done.stdout.strip()[:len(wanted[1])]), wanted)


# P9-9's census lines (version 5) on a launch that isn't a shell trial's: censusok as version 5, with the layout as before.
def as_version_5(lines, layout=("1a" * 32, "993"), folder="none"):
    out = [l.replace("census version=4", "census version=5") for l in lines]
    out.append("layout vh=%s bytes=%s" % layout)
    out.append("shell_trial folder=%s entries=%s" % (folder, "1" if folder == "present" else "-"))
    for word in ("saved", "state", "edited"):
        out.append("shell_trial file=%s vh=%s bytes=-" % (word, "4e" * 32 if folder == "present" and word == "saved" else "none"))
    return out


V5 = edit_file("census-before.txt", as_version_5)
check("version 5: the same layout and no trial folder is untouched", census_case(lambda folder: (
    V5(folder), edit_after(as_version_5)(folder))), "untouched")
check("version 5: a layout changed in a launch that isn't a shell trial's", census_case(lambda folder: (
    V5(folder), edit_after(lambda lines: as_version_5(lines, ("2b" * 32, "124")))(folder))),
      "changed: layout (UI-Layout.txt changed)")
check("version 5: a trial folder made there", census_case(lambda folder: (
    V5(folder), edit_after(lambda lines: as_version_5(lines, folder="present"))(folder))),
      "changed: shell_trial (the folder made; saved added)")
check("version 5: a layout the census couldn't read", census_case(lambda folder: (
    V5(folder), edit_after(lambda lines: as_version_5(lines, ("error", "-")))(folder))),
      "incomplete: UI-Layout.txt: read before, unread after")
check("version 5: a census with no layout line", census_case(lambda folder: (
    V5(folder), edit_after(lambda lines: [l for l in as_version_5(lines) if not l.startswith("layout ")])(folder))),
      "incomplete: the census after has no layout line")
check("version 5: no control file may allow the layout", census_case(lambda folder: (
    V5(folder), edit_after(lambda lines: as_version_5(lines, ("2b" * 32, "124")))(folder)), deltas="* layout\n"),
      "changed: layout (UI-Layout.txt changed); not read: the host deltas file's line 1: layout isn't a delta a control may allow")

# The status line host (p9s-design S6, with C4, C5 and C8; measure_open_path.sh --status): statusok (one plain panel),
# statusrule (status-panels.txt), statusmixed (bound-mixed.txt) and statusnone (no provider) pass; each failing case is a
# copy of one with one thing broken.
ST_OK = "statusok.status.r1.app.a1"
ST_RULE = "statusrule.status.r1.app.a1"
ST_MIXED = "statusmixed.status.r1.app.a1"
ST_NONE = "statusnone.status.r1.app.a1"


def st_case(change=None, name=ST_OK):
    """The status verdict of a copy of the fixture after the change."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, name)
        shutil.copytree(os.path.join(FIXTURES, name), copied)
        if change:
            change(copied)
        return report.status_verdict(copied)


def st_field(tag, field, value, holding=""):
    """The first "# <tag>" line holding that text with field= set to value."""
    return pf_field(tag, field, value, holding)


def st_fail(*whats):
    return "fail: " + "; ".join(whats)


def st_events(edit):
    return edit_file("events-1.tsv", edit)


check("status: statusok passes", st_case(), "pass")
check("status: statusrule passes", st_case(name=ST_RULE), "pass")
check("status: statusmixed passes", st_case(name=ST_MIXED), "pass")
check("status: statusnone passes", st_case(name=ST_NONE), "pass")
check("status: statusok's checks", [what for what, _, _ in report.status_checks(report.verdict_launch(
    os.path.join(FIXTURES, ST_OK)))], [
    "The trial ran to its end", "The trial as the plan asked: a provider, rule none", report.STATUS_ENUM,
    report.STATUS_BEFORE_DRAW, report.STATUS_SETTLE, report.STATUS_SHOW, report.STATUS_STORM, report.STATUS_HIT,
    report.STATUS_POPOVER, report.STATUS_HIDE, report.STATUS_IMAGES, report.STATUS_HOOKS, report.STATUS_QUIT,
    report.STATUS_EXIT, report.STATUS_REAL_QUIT, report.STATUS_QUIT_CLEAN, report.STATUS_PLAYED])
check("status: statusnone's checks", [what for what, _, _ in report.status_checks(report.verdict_launch(
    os.path.join(FIXTURES, ST_NONE)))], [
    "The trial ran to its end", "The trial as the plan asked: no provider, rule none", report.STATUS_ENUM, report.STATUS_BEFORE_DRAW,
    report.STATUS_SETTLE, report.STATUS_NONE, report.STATUS_EXIT, report.STATUS_REAL_QUIT, report.STATUS_QUIT_CLEAN,
    report.STATUS_PLAYED])

# D4: one read at the storm's start and one per 250 ms after it.
check("status: the storm's bound at 3000 ms", report.status_storm_bound(3000), 13)
check("status: at 2981 ms", report.status_storm_bound(2981), 13)
check("status: at 3001 ms", report.status_storm_bound(3001), 14)
check("status: at 0 ms", report.status_storm_bound(0), 1)
check("status: one read too many", st_case(st_field("status_storm", "reads", "14")), st_fail(report.STATUS_STORM))
check("status: the nocoalesce control's storm, a read a fire", st_case(st_events(lambda lines: [
    l.replace("reads=13 line_calls=13 draws=13", "reads=150 line_calls=150 draws=150") for l in lines])),
      st_fail(report.STATUS_STORM))
check("status: and its evidence says so", [evidence for what, _, evidence in report.status_checks(report.verdict_launch(
    os.path.join(FIXTURES, ST_OK))) if what == report.STATUS_STORM], ["fires=150 ms=2981 reads=13 draws=13 list_draws=0 off_main=0"])
check("status: no read in the storm", st_case(st_field("status_storm", "reads", "0")), st_fail(report.STATUS_STORM))
check("status: more pill draws than reads and one", st_case(st_field("status_storm", "draws", "15")),
      st_fail(report.STATUS_STORM))
check("status: reads and one is the most draws", st_case(st_field("status_storm", "draws", "14")), "pass")
check("status: a list draw under the pill (C8)", st_case(st_field("status_storm", "list_draws", "1")),
      st_fail(report.STATUS_STORM))
check("status: list draws elsewhere don't count", st_case(st_field("status_storm", "list_draws_all", "4")), "pass")
check("status: a provider call off main", st_case(st_field("status_storm", "off_main", "1")), st_fail(report.STATUS_STORM))
check("status: fewer fires than the storm's", st_case(st_field("status_storm", "fires", "149")), st_fail(report.STATUS_STORM))
check("status: no storm line", st_case(pf_drop("# status_storm")), st_fail(report.STATUS_STORM))

# D2: once, after the first draw, nothing asked before it.
check("status: a provider call before the first draw", st_case(st_field("status_query", "calls_before_first_draw", "1")),
      st_fail(report.STATUS_BEFORE_DRAW))
check("status: two status_enum marks", st_case(st_events(lambda lines: lines + ["3000000000\tstatus_enum\t259\t1\t0\t0"])),
      st_fail(report.STATUS_ENUM))
check("status: status_enum before the first draw", st_case(st_events(lambda lines: [
    l.replace("1200000000\tstatus_enum", "1050000000\tstatus_enum") for l in lines])), st_fail(report.STATUS_ENUM))
check("status: no provider found", st_case(st_events(lambda lines: [
    l.replace("status_enum\t259\t1", "status_enum\t259\t0").replace("enumerated=1 providers=1", "enumerated=1 providers=0")
    for l in lines])), st_fail(report.STATUS_ENUM))
check("status: the plan asked for a provider and the launch had none", st_case(st_field("trial_begin", "provider", "0")),
      st_fail("The trial as the plan asked: a provider, rule none"))
check("status: never enumerated", st_case(st_field("status_query", "enumerated", "0")), st_fail(report.STATUS_ENUM))
check("status: a settle that timed out (C8)", st_case(st_field("status_settle", "status", "timeout")),
      st_fail(report.STATUS_SETTLE))
check("status: no settle line", st_case(pf_drop("# status_settle")), st_fail(report.STATUS_SETTLE))

# D3, D6, D11: the pill, and nothing under it moved.
check("status: the scroll view moved", st_case(st_field("status_show", "scroll_same", "0")), st_fail(report.STATUS_SHOW))
check("status: the clip scrolled", st_case(st_field("status_show", "clip_same", "0")), st_fail(report.STATUS_SHOW))
check("status: the document resized", st_case(st_field("status_show", "doc_same", "0")), st_fail(report.STATUS_SHOW))
check("status: a pill of another height", st_case(st_field("status_show", "pill_h", "22")), st_fail(report.STATUS_SHOW))
check("status: closer than 6 pt to the clip's edge", st_case(st_field("status_show", "right_margin", "2")),
      st_fail(report.STATUS_SHOW))
check("status: under the scroll view", st_case(st_field("status_show", "above", "0")), st_fail(report.STATUS_SHOW))
check("status: two pill views", st_case(st_field("status_show", "pill_views", "2")), st_fail(report.STATUS_SHOW))
check("status: no pill", st_case(st_field("status_show", "shown", "0")), st_fail(report.STATUS_SHOW))
check("status: the rule's panel there is the plain one", st_case(st_field("status_show", "panel", "f10k")),
      st_fail(report.STATUS_SHOW))

# D11's hit tests, D9's popover, the hide and the images.
check("status: the frame's corner takes the click", st_case(st_field("status_hit", "corner", "pill")),
      st_fail(report.STATUS_HIT))
check("status: the pill misses its own click", st_case(st_field("status_hit", "inside", "list")),
      st_fail(report.STATUS_HIT))
check("status: the list didn't scroll, the display on", st_case(st_field("status_hit", "scroll_moved", "0")),
      st_fail(report.STATUS_HIT))
check("status: other drag types", st_case(st_field("status_hit", "drag_types_same", "0")), st_fail(report.STATUS_HIT))

# P9S-G: the wheel's reaching the list's own scroll handling (the view's count) is judged always; the scroll, which is
# display-linked, only with the display on. With it off the images are drawn again from the root.
check("status: the wheel didn't reach the list's scroll handling", st_case(st_field("status_hit", "wheel_reached", "0")),
      st_fail(report.STATUS_HIT))
check("status: no wheel_reached, as from a build before P9S-G", st_case(st_events(lambda lines: [
    l.replace(" wheel_reached=1", "") for l in lines])), st_fail(report.STATUS_HIT))
ST_DISPLAY_OFF_HIT = both(st_field("status_hit", "display", "off"), st_field("status_hit", "scroll_moved", "0"))
check("status: the display off, the list not scrolled: not judged", st_case(ST_DISPLAY_OFF_HIT), "pass")


def st_evidence(change, what):
    """What a check of a copy of statusok after the change rests on."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, ST_OK)
        shutil.copytree(os.path.join(FIXTURES, ST_OK), copied)
        change(copied)
        return [evidence for name, _, evidence in report.status_checks(report.verdict_launch(copied)) if name == what]


check("status: and its evidence says so", st_evidence(ST_DISPLAY_OFF_HIT, report.STATUS_HIT),
      ["inside=pill corner=list wheel_reached=1; display off: scroll not judged (scroll_moved=0)"])
check("status: the display on, the scroll is in its evidence", st_evidence(lambda folder: None, report.STATUS_HIT),
      ["inside=pill corner=list wheel_reached=1 scroll_moved=1"])
check("status: the display off, the wheel not reaching the list still fails", st_case(both(
    ST_DISPLAY_OFF_HIT, st_field("status_hit", "wheel_reached", "0"))), st_fail(report.STATUS_HIT))
check("status: the display off, the corner taking the click still fails", st_case(both(
    ST_DISPLAY_OFF_HIT, st_field("status_hit", "corner", "pill"))), st_fail(report.STATUS_HIT))
ST_DISPLAY_OFF_PNGS = st_events(lambda lines: [out for l in lines for out in (
    ["# status_capture\t%s\tstatus=failed reason=display_off file=%s" % (l.split("\t")[1], l.split("file=")[1].split(" ")[0]),
     l.replace("display=on", "display=off").replace("capture=window", "capture=root")]
    if l.startswith("# status_png\t") and "capture=window" in l else
    [l.replace("display=on", "display=off") if l.startswith("# status_png\t") else l])])
check("status: the display off, the images drawn again from the root", st_case(ST_DISPLAY_OFF_PNGS), "pass")
check("status: and their evidence says so", st_evidence(ST_DISPLAY_OFF_PNGS, report.STATUS_IMAGES),
      ["4 written; drawn again from the root, display off: status-aqua.png, status-dark.png, status-glass.png"])
check("status: the display on, the images from the window", st_evidence(lambda folder: None, report.STATUS_IMAGES),
      ["4 written"])
check("status: the press didn't open it", st_case(st_field("status_popover", "open", "0")), st_fail(report.STATUS_POPOVER))
check("status: its rows not read again", st_case(st_field("status_popover", "refreshed", "0")),
      st_fail(report.STATUS_POPOVER))
check("status: another number of rows", st_case(st_field("status_popover", "rows", "4")), st_fail(report.STATUS_POPOVER))
check("status: a hide while open drops the line", st_case(st_field("status_popover_hide", "shown", "0")),
      st_fail(report.STATUS_POPOVER))
check("status: a hide while open not stale", st_case(st_field("status_popover_hide", "stale", "0")),
      st_fail(report.STATUS_POPOVER))
check("status: the pill stays after the close", st_case(st_field("status_popover_close", "shown", "1")),
      st_fail(report.STATUS_POPOVER))
check("status: a hidden line leaves the pill", st_case(st_field("status_hide", "shown", "1")), st_fail(report.STATUS_HIDE))
check("status: an image missing", st_case(pf_drop("file=status-glass.png")), st_fail(report.STATUS_IMAGES))
check("status: an image that failed", st_case(st_events(lambda lines: [
    l.replace("status=ok file=status-dark.png", "status=failed reason=no_part file=status-dark.png") for l in lines])),
      st_fail(report.STATUS_IMAGES))
check("status: a switch that queued no hop", st_case(st_field("status_hooks", "panel_hops", "0")),
      st_fail(report.STATUS_HOOKS))

# C4: the stop with the run loop running, and the real quit's at exit.
check("status: the noguard control's late callbacks reach the provider", st_case(st_events(lambda lines: [
    l.replace("unregistered=1 calls_after_stop=0 late_fires=20 pill_draws=0 reads=0",
              "unregistered=1 calls_after_stop=1 late_fires=20 pill_draws=1 reads=1") for l in lines])),
      st_fail(report.STATUS_QUIT))
check("status: a pill draw after the stop", st_case(st_field("status_quit", "pill_draws", "1")), st_fail(report.STATUS_QUIT))
check("status: a read after the stop", st_case(st_field("status_quit", "reads", "1")), st_fail(report.STATUS_QUIT))
check("status: not unregistered by the stop", st_case(st_field("status_quit", "unregistered", "0")),
      st_fail(report.STATUS_QUIT))
check("status: fewer late fires", st_case(st_field("status_quit", "late_fires", "3")), st_fail(report.STATUS_QUIT))
check("status: unregistered twice at exit", st_case(st_field("status_exit", "unregistered", "2")),
      st_fail(report.STATUS_EXIT))
check("status: a call after the real quit's stop", st_case(st_field("status_exit", "calls_after_stop", "1")),
      st_fail(report.STATUS_EXIT))
check("status: no exit line", st_case(pf_drop("# status_exit")), st_fail(report.STATUS_EXIT, report.STATUS_REAL_QUIT))

# C4: the real quit's own stop. After the trial's guarded stop it has nothing left to unregister, so the host's stop count
# shows it ran: one more at exit than in status_quit.
check("status: the real quit's stop never ran", st_case(st_field("status_exit", "stops", "1")),
      st_fail(report.STATUS_REAL_QUIT))
check("status: nor with no provider", st_case(st_field("status_exit", "stops", "1"), ST_NONE),
      st_fail(report.STATUS_REAL_QUIT))
check("status: two stops after the trial's", st_case(st_field("status_exit", "stops", "3")),
      st_fail(report.STATUS_REAL_QUIT))
check("status: no stop count, as from an older build", st_case(st_events(lambda lines: [
    l.replace(" stops=1", "").replace(" stops=2", "") for l in lines])), st_fail(report.STATUS_REAL_QUIT))
check("status: the real quit's evidence", [evidence for what, _, evidence in report.status_checks(report.verdict_launch(
    os.path.join(FIXTURES, ST_OK))) if what == report.STATUS_REAL_QUIT], ["stops=1, then 2 at exit"])


def st_noguard(exit_unregistered="2", exit_stops="1"):
    """statusok as the noguard control writes it: the trial's stop unregisters but keeps the providers and doesn't call the
    host's stop, the late callbacks reach the provider, and the real quit's stop is the first, with its own unregister."""
    def edit(lines):
        return [l.replace("stop=guarded provider=1 unregistered=1 calls_after_stop=0 late_fires=20 pill_draws=0 reads=0 "
                          "shown=1 stops=1",
                          "stop=noguard provider=1 unregistered=1 calls_after_stop=1 late_fires=20 pill_draws=1 reads=1 "
                          "shown=1 stops=0")
                 .replace("provider=1 unregistered=1 calls=40 calls_after_stop=0 off_main=0 registers=1 stops=2",
                          "provider=1 unregistered=%s calls=42 calls_after_stop=1 off_main=0 registers=1 stops=%s"
                          % (exit_unregistered, exit_stops)) for l in lines]
    return st_events(edit)


def st_fault(fault, ran=None):
    """A --status-fault launch: the plan's status_fault as measure_open_path.sh writes it, and what the probe ran (ran, the
    fault asked for unless given; "none" for none): its "# status_fault" line and the trial's fault= as it began."""
    ran = fault if ran is None else ran

    def plan(folder):
        path = os.path.join(folder, "plan.json")
        with open(path, encoding="utf-8") as f:
            loaded = json.load(f)
        loaded["status_fault"] = fault
        with open(path, "w", encoding="utf-8") as f:
            json.dump(loaded, f)

    def events(lines):
        out = [l.replace(" fault=none ", " fault=%s " % ran) if l.startswith("# trial_begin\t") else l for l in lines]
        return out + (["# status_fault\t400000000\t%s" % ran] if ran != "none" else [])
    return both(plan, st_events(events))


def st_ok(*whats):
    return "control ok, failed as expected: " + "; ".join(whats)


def st_wrong(extra=(), missing=()):
    return "fail: control wrong: " + " | ".join((["also failed: " + "; ".join(extra)] if extra else []) +
                                                (["expected to fail but passed: " + "; ".join(missing)] if missing else []))


ST_NOCOALESCE_STORM = st_events(lambda lines: [
    l.replace("reads=13 line_calls=13 draws=13", "reads=150 line_calls=150 draws=150") for l in lines])

# Each control's exact set (D324): noguard fails the stop and the exit, never the real quit's stop; nocoalesce the storm.
check("status: the controls' sets", report.STATUS_FAULT_FAILS,
      {"nocoalesce": (report.STATUS_STORM,), "noguard": (report.STATUS_QUIT, report.STATUS_EXIT)})
check("status: noguard's lines without the plan's fault, a plain run: the stop and the exit fail", st_case(st_noguard()),
      st_fail(report.STATUS_QUIT, report.STATUS_EXIT))
check("status: the noguard control fails its set: control ok", st_case(both(st_noguard(), st_fault("noguard"))),
      st_ok(report.STATUS_QUIT, report.STATUS_EXIT))
check("status: a noguard control whose real quit didn't unregister also fails the real quit's stop",
      st_case(both(st_noguard(exit_unregistered="1"), st_fault("noguard"))), st_wrong(extra=[report.STATUS_REAL_QUIT]))
check("status: a noguard control whose real quit never stopped", st_case(both(st_noguard(exit_unregistered="1", exit_stops="0"),
                                                                              st_fault("noguard"))),
      st_wrong(extra=[report.STATUS_REAL_QUIT]))
check("status: a noguard control whose stop held the late callbacks", st_case(both(st_noguard(), st_fault("noguard"),
                                                                                   st_events(lambda lines: [
    l.replace("calls_after_stop=1 late_fires=20 pill_draws=1 reads=1", "calls_after_stop=0 late_fires=20 pill_draws=0 reads=0")
    for l in lines]))), st_wrong(missing=[report.STATUS_QUIT]))
check("status: a noguard control that also missed the popover", st_case(both(st_noguard(), st_fault("noguard"),
                                                                             st_field("status_popover", "open", "0"))),
      st_wrong(extra=[report.STATUS_POPOVER]))
check("status: the nocoalesce control fails its set: control ok", st_case(both(ST_NOCOALESCE_STORM, st_fault("nocoalesce"))),
      st_ok(report.STATUS_STORM))
check("status: a nocoalesce control that also fails another check", st_case(both(
    ST_NOCOALESCE_STORM, st_fault("nocoalesce"), st_field("status_hit", "corner", "pill"))), st_wrong(extra=[report.STATUS_HIT]))
check("status: a nocoalesce control whose storm kept its bound", st_case(st_fault("nocoalesce")),
      st_wrong(missing=[report.STATUS_STORM]))
check("status: a nocoalesce control the probe didn't run", st_case(both(ST_NOCOALESCE_STORM, st_fault("nocoalesce", "none"))),
      st_wrong(extra=["The trial as the plan asked: a provider, rule none, fault nocoalesce"]))
check("status: one the probe ran with no plan's fault is a control too", st_case(both(ST_NOCOALESCE_STORM, st_events(
    lambda lines: [l.replace(" fault=none ", " fault=nocoalesce ") for l in lines] + ["# status_fault\t400000000\tnocoalesce"]))),
      st_ok(report.STATUS_STORM))
check("status: a fault the report doesn't know", st_case(st_fault("other")),
      "fail: status_fault other is no negative control this report knows (nocoalesce, noguard)")
check("status: a control ok passes", report.status_passed(st_ok(report.STATUS_STORM)), True)
check("status: a wrong one doesn't", report.status_passed(st_wrong(missing=[report.STATUS_STORM])), False)
check("status: nor a plain fail", report.status_passed(st_fail(report.STATUS_STORM)), False)
check("status: a crash at the quit", st_case(edit_file("measure.done", lambda lines: [
    l for l in lines if not l.startswith("quit=")])), st_fail(report.STATUS_QUIT_CLEAN))
check("status: a guard stop", st_case(st_events(lambda lines: lines + ["# guard\t9000000000\tstop why=starting"])),
      st_fail(report.STATUS_PLAYED))
check("status: an unfinished trial", st_case(pf_drop("# trial_end")),
      st_fail("The trial ran to its end", report.STATUS_PLAYED))

# D6 on status-panels.txt and bound-mixed.txt (C3).
check("status: the pill on the chrome-none panel", st_case(st_events(lambda lines: [
    l.replace("step=scratch active=scratch pill_on=f10k pills=1 chrome_none_pill=0",
              "step=scratch active=scratch pill_on=chrome_none pills=1 chrome_none_pill=1") for l in lines]), ST_RULE),
      st_fail(report.STATUS_RULE))
check("status: S's pill on the other bound panel passes", st_case(st_events(lambda lines: [
    l.replace("step=scratch active=scratch pill_on=f10k", "step=scratch active=scratch pill_on=f50k") for l in lines]),
    ST_RULE), "pass")
check("status: two pills at once", st_case(st_field("status_rule", "pills", "2", "step=f50k"), ST_RULE),
      st_fail(report.STATUS_RULE))
check("status: the 10k fixture's pill on the 50k panel", st_case(st_field("status_rule", "pill_on", "f50k", "step=f10k"),
                                                                  ST_RULE), st_fail(report.STATUS_RULE))
check("status: a scroll frame moved by a step", st_case(st_field("status_rule", "scroll_same", "0", "step=f50k"), ST_RULE),
      st_fail(report.STATUS_RULE))
check("status: a step that never settled", st_case(st_field("status_rule", "settle", "timeout", "step=scratch"), ST_RULE),
      st_fail(report.STATUS_RULE))
check("status: S left behind", st_case(st_field("status_rule", "scratch_gone", "0", "step=back"), ST_RULE),
      st_fail(report.STATUS_RULE))
check("status: another playlist left active", st_case(st_field("status_rule", "active", "f50k", "step=back"), ST_RULE),
      st_fail(report.STATUS_RULE))
check("status: a rule step missing", st_case(pf_drop("step=f50k"), ST_RULE), st_fail(report.STATUS_RULE))
check("status: the bound panel takes it from the plain one", st_case(st_field("status_rule", "pill_on", "f10k",
                                                                              "step=mixed_f10k"), ST_MIXED),
      st_fail(report.STATUS_MIXED))
check("status: the popover stays open on a hidden panel (C3)", st_case(st_field("status_rule", "popover", "1", "step=gone"),
                                                                       ST_MIXED), st_fail(report.STATUS_MIXED))
check("status: the pill stays on the hidden panel (C3)", st_case(st_field("status_rule", "pill_on", "-", "step=gone"),
                                                                 ST_MIXED), st_fail(report.STATUS_MIXED))
check("status: a popover that never opened proves nothing", st_case(st_field("status_rule", "opened", "0", "step=gone"),
                                                                    ST_MIXED), st_fail(report.STATUS_MIXED))
check("status: not back on the plain panel", st_case(st_field("status_rule", "pill_on", "f10k", "step=unhidden"), ST_MIXED),
      st_fail(report.STATUS_MIXED))

# D3, C7: no provider.
check("status: a panel hop queued with no provider", st_case(st_field("status_hooks", "panel_hops", "1"), ST_NONE),
      st_fail(report.STATUS_NONE))
check("status: a first draw hop more", st_case(st_field("status_hooks", "first_draw_hops", "2"), ST_NONE),
      st_fail(report.STATUS_NONE))
check("status: a pill view with no provider", st_case(st_field("status_show", "pill_views", "1"), ST_NONE),
      st_fail(report.STATUS_NONE))
check("status: a read with no provider", st_case(st_events(lambda lines: lines + ["3000000000\tstatus_read\t259\t0\t0\t0"]),
                                                 ST_NONE), st_fail(report.STATUS_NONE))
check("status: the plan asked for none and the launch had one", st_case(st_events(lambda lines: [
    l.replace("status_enum\t259\t0", "status_enum\t259\t1") for l in lines]), ST_NONE), st_fail(report.STATUS_ENUM))
check("status: an unregister at exit with none", st_case(st_field("status_exit", "unregistered", "1"), ST_NONE),
      st_fail(report.STATUS_EXIT))

# The report: a section, a flag for a failing launch, none for a negative control that failed as expected, one for a control
# whose set is wrong.
with tempfile.TemporaryDirectory() as folder:
    for name, label in ((ST_OK, "stpass"), (ST_OK, "stbad"), (ST_OK, "stfault"), (ST_OK, "stwrong")):
        target = os.path.join(folder, name.replace("statusok", label))
        shutil.copytree(os.path.join(FIXTURES, name), target)
    st_field("status_storm", "list_draws", "2")(os.path.join(folder, "stbad.status.r1.app.a1"))
    fault_folder = os.path.join(folder, "stfault.status.r1.app.a1")
    both(st_fault("nocoalesce"), st_field("status_storm", "reads", "150"))(fault_folder)
    both(st_fault("nocoalesce"), st_field("status_storm", "reads", "150"),
         st_field("status_hit", "corner", "pill"))(os.path.join(folder, "stwrong.status.r1.app.a1"))
    st_pass_text = report.make_report(folder, "stpass")[0]
    st_bad_text = report.make_report(folder, "stbad")[0]
    st_fault_text = report.make_report(folder, "stfault")[0]
    st_wrong_text = report.make_report(folder, "stwrong")[0]
check_true("status: the report has its section", "## Status line" in st_pass_text and "status r1 app: pass." in st_pass_text)
check_true("status: a failing launch is flagged", "- status line, status r1 app: " + report.STATUS_STORM in st_bad_text)
check_true("status: the negative control says so", "status_fault nocoalesce (a negative control: it must fail exactly the "
           "checks marked expected): " + st_ok(report.STATUS_STORM) + "." in st_fault_text)
check_true("status: its storm row reads as expected", "| " + report.STATUS_STORM + " | FAIL, expected | " in st_fault_text)
check_true("status: and isn't flagged", "- status line, " not in st_fault_text)
check_true("status: a wrong control says why", st_wrong(extra=[report.STATUS_HIT]) + "." in st_wrong_text)
check_true("status: and is flagged", "- status line, status r1 app: the nocoalesce control, control wrong: also failed: " +
           report.STATUS_HIT in st_wrong_text)

# The command line: exit 2 on a fail.
with tempfile.TemporaryDirectory() as folder:
    shutil.copytree(os.path.join(FIXTURES, ST_OK), os.path.join(folder, ST_OK))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--status-verdict", os.path.join(folder, ST_OK)],
                          stdout=subprocess.PIPE, text=True)
    check("status: the verdict's exit on a pass", (done.returncode, done.stdout.strip()), (0, "pass"))
    st_field("status_quit", "calls_after_stop", "2")(os.path.join(folder, ST_OK))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--status-verdict", os.path.join(folder, ST_OK)],
                          stdout=subprocess.PIPE, text=True)
    check("status: the verdict's exit on a fail", (done.returncode, done.stdout.strip()), (2, st_fail(report.STATUS_QUIT)))
    control = os.path.join(folder, "control", ST_OK)
    shutil.copytree(os.path.join(FIXTURES, ST_OK), control)
    both(st_noguard(), st_fault("noguard"))(control)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--status-verdict", control], stdout=subprocess.PIPE, text=True)
    check("status: the verdict's exit on a control ok", (done.returncode, done.stdout.strip()),
          (0, st_ok(report.STATUS_QUIT, report.STATUS_EXIT)))
    st_field("status_exit", "unregistered", "1")(control)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--status-verdict", control], stdout=subprocess.PIPE, text=True)
    check("status: and on a wrong control", (done.returncode, done.stdout.strip()),
          (2, st_wrong(extra=[report.STATUS_REAL_QUIT])))

# Decorated rows (p9s-design S7 G1, S8 G2, C9; measure_open_path.sh --decorated): decoratedok (List, then Rows, then List
# with header style 3, every track row in view with its icon, and in the last exactly the groups in reach asked for, each in
# view with its badge) passes; each failing case is a copy of it with one thing broken.
DC_OK = "decoratedok.decorated.r1.app.a1"
DC_LIST = report.DECORATED_STEP_WHAT["list"]
DC_ROWS = report.DECORATED_STEP_WHAT["rows"]
DC_LIST3 = report.DECORATED_STEP_WHAT["list3"]
DC_GROUPS = report.DECORATED_GROUPS_WHAT["list3"]


def dc_case(change=None):
    """The decorated verdict of a copy of decoratedok after the change."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, DC_OK)
        shutil.copytree(os.path.join(FIXTURES, DC_OK), copied)
        if change:
            change(copied)
        return report.decorated_verdict(copied)


def dc_step(step, field, value):
    """The "# decorated_step" line of that step with field= set to value."""
    return pf_field("decorated_step", field, value, " step=%s " % step)


def dc_fail(*whats):
    return "fail: " + "; ".join(whats)


def dc_plan(edit):
    def change(folder):
        path = os.path.join(folder, "plan.json")
        with open(path, encoding="utf-8") as f:
            plan = json.load(f)
        edit(plan)
        with open(path, "w", encoding="utf-8") as f:
            json.dump(plan, f)
    return change


check("decorated: decoratedok passes", dc_case(), "pass")
check("decorated: its checks", [what for what, _, _ in report.decorated_checks(report.verdict_launch(
    os.path.join(FIXTURES, DC_OK)))], [
    "The trial ran to its end", report.DECORATED_PROVIDER, report.DECORATED_SETTLE, report.DECORATED_STEPS, DC_LIST, DC_ROWS,
    DC_LIST3, DC_GROUPS, report.DECORATED_QUIT_CLEAN, report.DECORATED_PLAYED])
check("decorated: the pass line the gate greps", "groups asked for only where visible" in DC_GROUPS, True)
check("decorated: Rows drew no icon (the build before G1)", dc_case(dc_step("rows", "inked", "0")),
      dc_fail(DC_ROWS))
check("decorated: and says so", [evidence for what, _, evidence in report.decorated_checks(report.verdict_launch(
    os.path.join(FIXTURES, DC_OK))) if what == DC_ROWS], ["rows=14 inked=14 stray=0"])
check("decorated: one Rows row without its icon", dc_case(dc_step("rows", "inked", "13")), dc_fail(DC_ROWS))
check("decorated: one Rows row with no slot in view", dc_case(dc_step("rows", "slots", "13")), dc_fail(DC_ROWS))
check("decorated: one Rows row with no decoration", dc_case(dc_step("rows", "decorated", "13")), dc_fail(DC_ROWS))
check("decorated: ink where no icon is", dc_case(dc_step("rows", "stray", "1")), dc_fail(DC_ROWS))
check("decorated: no track row in view", dc_case(lambda folder: [dc_step("rows", key, "0")(folder) for key in (
    "rows", "slots", "decorated", "inked")]), dc_fail(DC_ROWS))
check("decorated: List's control fails too", dc_case(dc_step("list", "inked", "0")), dc_fail(DC_LIST))
check("decorated: no provider", dc_case(lambda folder: (pf_field("trial_begin", "provider", "0")(folder),
                                                        dc_step("list", "gutter", "0")(folder),
                                                        dc_step("rows", "gutter", "0")(folder),
                                                        dc_step("list3", "gutter", "0")(folder))),
      dc_fail(report.DECORATED_PROVIDER))
check("decorated: header style 3's groups, and says so", [evidence for what, _, evidence in report.decorated_checks(
    report.verdict_launch(os.path.join(FIXTURES, DC_OK))) if what == DC_GROUPS],
      ["groups=4 reach=10 group_asks=10 asks_outside=0 asks_missing=0 badged=4"])
check("decorated: style 3 asked for no group (the build before G2)", dc_case(lambda folder: [
    dc_step("list3", key, value)(folder) for key, value in (("group_asks", "0"), ("asks_missing", "10"), ("badged", "0"))]),
      dc_fail(DC_GROUPS))
check("decorated: a group asked for out of reach", dc_case(lambda folder: [
    dc_step("list3", key, value)(folder) for key, value in (("group_asks", "11"), ("asks_outside", "1"))]),
      dc_fail(DC_GROUPS))
check("decorated: an ask outside even at the reach's count", dc_case(dc_step("list3", "asks_outside", "1")),
      dc_fail(DC_GROUPS))
check("decorated: a group in reach not asked for", dc_case(dc_step("list3", "asks_missing", "1")), dc_fail(DC_GROUPS))
check("decorated: fewer asks than the reach", dc_case(dc_step("list3", "group_asks", "9")), dc_fail(DC_GROUPS))
check("decorated: a group in view with no badge", dc_case(dc_step("list3", "badged", "3")), dc_fail(DC_GROUPS))
check("decorated: no group in view", dc_case(lambda folder: [
    dc_step("list3", key, "0")(folder) for key in ("groups", "badged")]), dc_fail(DC_GROUPS))
check("decorated: nothing in reach", dc_case(lambda folder: [
    dc_step("list3", key, "0")(folder) for key in ("reach", "group_asks")]), dc_fail(DC_GROUPS))
check("decorated: a line with no group counts", dc_case(edit_file("events-1.tsv", lambda lines: [
    " ".join(w for w in l.split(" ") if not w.startswith("group_asks=")) if " step=list3 " in l else l for l in lines])),
      dc_fail(DC_GROUPS))
check("decorated: header style 3 never taken", dc_case(dc_step("list3", "header", "0")), dc_fail(report.DECORATED_STEPS))
check("decorated: the group counts of a step not marked groups go unchecked", dc_case(dc_step("list", "asks_missing", "9")),
      "pass")
check("decorated: and unmarked, list3's are too", dc_case(lambda folder: (
    dc_plan(lambda plan: plan["trials"][0]["steps"][2].pop("groups"))(folder),
    dc_step("list3", "group_asks", "0")(folder))), "pass")
check("decorated: the list3 step missing", dc_case(pf_drop(" step=list3 ")),
      dc_fail(report.DECORATED_STEPS, DC_LIST3, DC_GROUPS))
check("decorated: decorations off in a step", dc_case(dc_step("rows", "decorations", "0")), dc_fail(report.DECORATED_PROVIDER))
check("decorated: Rows never taken", dc_case(dc_step("rows", "style", "0")), dc_fail(report.DECORATED_STEPS))
check("decorated: a step that timed out", dc_case(dc_step("rows", "settle", "timeout")), dc_fail(report.DECORATED_STEPS))
check("decorated: the Rows step missing", dc_case(pf_drop(" step=rows ")), dc_fail(report.DECORATED_STEPS, DC_ROWS))
check("decorated: a plan with no steps", dc_case(dc_plan(lambda plan: plan["trials"][0].pop("steps"))),
      dc_fail(report.DECORATED_STEPS))
check("decorated: the launch not settled", dc_case(pf_field("decorated_settle", "status", "timeout")),
      dc_fail(report.DECORATED_SETTLE))
check("decorated: the trial cut short", dc_case(pf_field("trial_end", "status", "no_panel")),
      dc_fail("The trial ran to its end"))
check("decorated: a quit that crashed", dc_case(edit_file("measure.done", lambda lines: [
    "quit=crashed" if l == "quit=clean" else l for l in lines])), dc_fail(report.DECORATED_QUIT_CLEAN))
check("decorated: a guard stop", dc_case(edit_file("events-1.tsv", lambda lines: lines + [
    "# guard\t5000000000\tstopped playback"])), dc_fail(report.DECORATED_PLAYED))
check("decorated: not a decorated launch", dc_case(pf_drop("kind=decorated")), "fail: no decorated trial in this launch")
with tempfile.TemporaryDirectory() as folder:
    failing = os.path.join(folder, DC_OK)
    shutil.copytree(os.path.join(FIXTURES, DC_OK), failing)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--decorated-verdict", failing], stdout=subprocess.PIPE, text=True)
    check("decorated: the verdict's exit on a pass", (done.returncode, done.stdout.strip()), (0, "pass"))
    dc_step("rows", "inked", "0")(failing)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--decorated-verdict", failing], stdout=subprocess.PIPE, text=True)
    check("decorated: and on a fail", (done.returncode, done.stdout.strip()), (2, dc_fail(DC_ROWS)))
    launches_here, _ = report.load_launches(folder, "decoratedok")
    for launch in launches_here:
        report.analyse_launch(launch)
    check("decorated: the report flags it", report.decorated_flags(launches_here),
          ["decorated rows, decorated r1 app: " + DC_ROWS])
    check("decorated: and has its section", report.decorated_lines(launches_here)[0], "## Decorated rows")

# Fields refresh (P9S-F; measure_open_path.sh --fields): fieldsok (10 rounds and a storm of 10, every one's headers showing
# its value, C10's switch back validated and showing it, nothing off main) passes; each failing case is a copy of it with one
# thing broken. The verdict judges correctness only: numbers alone never fail it.
FL_OK = "fieldsok.fields.r1.app.a1"


def fl_case(change=None):
    """The fields verdict of a copy of fieldsok after the change."""
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, FL_OK)
        shutil.copytree(os.path.join(FIXTURES, FL_OK), copied)
        if change:
            change(copied)
        return report.fields_verdict(copied)


def fl_round(phase, number, field, value):
    """The "# fields_round" line of that round with field= set to value."""
    return pf_field("fields_round", field, value, " round=%d phase=%s " % (number, phase))


def fl_fail(*whats):
    return "fail: " + "; ".join(whats)


def fl_checks(change=None):
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, FL_OK)
        shutil.copytree(os.path.join(FIXTURES, FL_OK), copied)
        if change:
            change(copied)
        launch = report.verdict_launch(copied)
        launch.done = report.read_done(copied)
        return report.fields_checks(launch)


def fl_evidence(what, change=None):
    return [evidence for check_what, _, evidence in fl_checks(change) if check_what == what]


check("fields: fieldsok passes", fl_case(), "pass")
check("fields: its checks", [what for what, _, _ in fl_checks()], [
    report.FIELDS_RAN, report.FIELDS_PROVIDER, report.FIELDS_PLANNED, report.FIELDS_ROUNDS, report.FIELDS_STORM,
    report.FIELDS_C10, report.FIELDS_MAIN, report.FIELDS_QUIT_CLEAN, report.FIELDS_PLAYED])
check("fields: a round that didn't update fails", fl_case(fl_round("round", 4, "updated", "0")), fl_fail(report.FIELDS_ROUNDS))
check("fields: and says which", fl_evidence(report.FIELDS_ROUNDS, fl_round("round", 4, "updated", "0")),
      ["round 4 (k=256 contiguous): updated=0 quiet=ok"])
check("fields: the one-row round too", fl_case(fl_round("round", 1, "updated", "0")), fl_fail(report.FIELDS_ROUNDS))
check("fields: the all round too", fl_case(fl_round("round", 10, "updated", "0")), fl_fail(report.FIELDS_ROUNDS))
check("fields: a storm round that didn't update fails", fl_case(fl_round("storm", 7, "updated", "0")),
      fl_fail(report.FIELDS_STORM))
check("fields: a C10 switch back that didn't update fails", fl_case(pf_field("fields_c10", "updated", "0", " step=back ")),
      fl_fail(report.FIELDS_C10))
check("fields: and says so", fl_evidence(report.FIELDS_C10, pf_field("fields_c10", "updated", "0", " step=back ")),
      ["updated=0 latency_ms=205.30 freshness=epoch completion=validate validated=1 quiet=ok"])
check("fields: a clean hit that still showed the value is no fail: correctness only",
      fl_case(lambda folder: [pf_field("fields_c10", key, value, " step=back ")(folder)
                              for key, value in (("freshness", "clean"), ("completion", "clean"), ("validated", "0"))]),
      "pass")
check("fields: a clean hit that didn't show it fails (C10)",
      fl_case(lambda folder: [pf_field("fields_c10", key, value, " step=back ")(folder)
                              for key, value in (("freshness", "clean"), ("completion", "clean"), ("validated", "0"),
                                                 ("updated", "0"), ("latency_ms", "-"))]),
      fl_fail(report.FIELDS_C10))
check("fields: no switch back fails C10", fl_case(pf_drop(" step=back ")), fl_fail(report.FIELDS_C10))
check("fields: C10 skipped fails it and says why", fl_evidence(report.FIELDS_C10, lambda folder: (
    pf_drop(" step=back ")(folder), pf_drop(" step=refresh ")(folder),
    edit_file("events-1.tsv", lambda lines: [l.replace("step=away shown=f50k rows=16 shared=16", "step=away skipped=no_rows")
                                             for l in lines])(folder))),
      ["no switch back: skipped=no_rows"])
check("fields: a main piece marked off main fails", fl_case(fl_round("round", 3, "off_main", "1")), fl_fail(report.FIELDS_MAIN))
check("fields: in a storm round too", fl_case(fl_round("storm", 2, "off_main", "2")), fl_fail(report.FIELDS_MAIN))
check("fields: and in C10's switch back", fl_case(pf_field("fields_c10", "off_main", "1", " step=back ")),
      fl_fail(report.FIELDS_MAIN))
check("fields: and says where", fl_evidence(report.FIELDS_MAIN, fl_round("round", 3, "off_main", "1")),
      ["round 3 (k=50 scattered): off_main=1"])
check("fields: numbers alone never fail it", fl_case(lambda folder: [
    fl_round("round", 10, key, value)(folder) for key, value in (
        ("main_ms", "950.00"), ("latency_ms", "2999.00"), ("lookup_ms", "400.00"), ("reread_ms", "2500.00"),
        ("refresh_ms", "300.00"), ("quiet", "timeout"), ("up", "window"), ("reread", "window+validation"))]), "pass")
check("fields: nor a storm round's", fl_case(lambda folder: [
    fl_round("storm", 5, key, value)(folder) for key, value in (("main_ms", "120.00"), ("gap_ms", "1800"))]), "pass")
check("fields: nor a launch that didn't settle first", fl_case(pf_field("fields_settle", "status", "timeout")), "pass")
check("fields: a round missing", fl_case(pf_drop(" round=6 phase=round ")), fl_fail(report.FIELDS_PLANNED))
check("fields: a storm round missing", fl_case(pf_drop(" round=10 phase=storm ")), fl_fail(report.FIELDS_PLANNED))
check("fields: a round the probe couldn't read", fl_evidence(report.FIELDS_PLANNED, lambda folder: (
    pf_drop(" round=6 phase=round ")(folder),
    edit_file("events-1.tsv", lambda lines: lines[:-4] + ["# fields_error\t9000000000\tindex=0 reason=bad_round round=6"] +
              lines[-4:])(folder))), ["9 of 10 rounds; the probe left out: index=0 reason=bad_round round=6"])
check("fields: no rounds at all", fl_case(lambda folder: (pf_drop("phase=round ")(folder))),
      fl_fail(report.FIELDS_PLANNED, report.FIELDS_ROUNDS))
check("fields: no provider", fl_case(pf_field("trial_begin", "provider", "0")), fl_fail(report.FIELDS_PROVIDER))
check("fields: the trial cut short", fl_case(pf_field("trial_end", "status", "lost_fixture")), fl_fail(report.FIELDS_RAN))
check("fields: a quit that crashed", fl_case(edit_file("measure.done", lambda lines: [
    "quit=crashed" if l == "quit=clean" else l for l in lines])), fl_fail(report.FIELDS_QUIT_CLEAN))
check("fields: a guard stop", fl_case(edit_file("events-1.tsv", lambda lines: lines + [
    "# guard\t95000000000\tstopped playback"])), fl_fail(report.FIELDS_PLAYED))
check("fields: not a fields launch", fl_case(pf_drop("kind=fields")), "fail: no fields trial in this launch")
with tempfile.TemporaryDirectory() as folder:
    failing = os.path.join(folder, FL_OK)
    shutil.copytree(os.path.join(FIXTURES, FL_OK), failing)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--fields-verdict", failing], stdout=subprocess.PIPE, text=True)
    check("fields: the verdict's exit on a pass", (done.returncode, done.stdout.strip()), (0, "pass"))
    launches_here, _ = report.load_launches(folder, "fieldsok")
    for launch in launches_here:
        report.analyse_launch(launch)
    fl_text = "\n".join(report.fields_lines(launches_here))
    check("fields: the section", report.fields_lines(launches_here)[0], "## Fields refresh")
    check_true("fields: a row per round, its numbers as the probe gave them",
               "| 3 | 50 | scattered | full | 3.70 | 0.12 | 0.20 | 0.50 | 2.40 | 0.90 (50) | bg | 9990 off main | 140.20 | 0.80 | "
               "146.00 | yes |" in fl_text)
    check_true("fields: an inline round's re-read time is the span's on main",
               "| 1 | 1 | contiguous | full | 1.52 | 0.12 | 0.20 | 1.20 | 0.00 | 0.90 (1) | inline | 18 | 0.70 | 0.80 | 4.10 | yes |"
               in fl_text)
    check_true("fields: the storm's p50 and max",
               "Storm over 10 rounds: main ms p50 3.15, max 3.60; lookup ms p50 0.90, max 0.90; re-read ms p50 122.50, max "
               "135.00; latency ms p50 131.50, max 144.00; updated 10 of 10." in fl_text)
    check_true("fields: C10's line", "then the 10k fixture again: cache hit 1, entry epoch, completed by validate, a validation "
               "ran; headers showed the new value after 205.30 ms" in fl_text)
    check_true("fields: C10's rows, and those the 50k fixture holds too",
               "C10: 16 rows of the 10k fixture, 16 of them in the 50k fixture too; refreshed with the 50k fixture on screen "
               "(lookups 1, found 16, main ms 0.30)" in fl_text)
    check_true("fields: no strings in it", "SENTINEL" not in fl_text and "/Users/" not in fl_text)
    check("fields: nothing flagged on a pass", report.fields_flags(launches_here), [])
    fl_round("round", 4, "updated", "0")(failing)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--fields-verdict", failing], stdout=subprocess.PIPE, text=True)
    check("fields: and on a fail", (done.returncode, done.stdout.strip()), (2, fl_fail(report.FIELDS_ROUNDS)))
    launches_here, _ = report.load_launches(folder, "fieldsok")
    for launch in launches_here:
        report.analyse_launch(launch)
    check("fields: the report flags it", report.fields_flags(launches_here), ["fields refresh, fields r1 app: " + report.FIELDS_ROUNDS])
    check_true("fields: the round's row says FAIL", "| 4 | 256 | contiguous |" in "\n".join(report.fields_lines(launches_here)) and
               "| FAIL |" in "\n".join(report.fields_lines(launches_here)))

# Search (U1-0; measure_open_path.sh --search): searchok's OS-cold and app-cold launches and its off-main one, the probe's
# lines as it writes them. The report states the 100k figure as a fit and the exit's verdicts by the design's rules; each case
# is a copy with one thing changed. Every custom index is built on main, and Shape U needs a main-safe build path.
SR_LAUNCHES = ("searchok.search.r1.os.a1", "searchok.search.r1.app.a1")
SR_OFFMAIN = "searchok.search.r1.offmain.a1"


def sr_case(*changes, offmain=None):
    """The search report over copies of searchok's launches, each change (index, change) applied to that launch's copy;
    offmain None for no off-main launch, else a change for a copy of it (or True, unchanged): (its text, whether every
    search launch settled and its trial ended ok, its exit table's rows as {what: (verdict, evidence)})."""
    with tempfile.TemporaryDirectory() as folder:
        copies = []
        for name in SR_LAUNCHES:
            copied = os.path.join(folder, name)
            shutil.copytree(os.path.join(FIXTURES, name), copied)
            copies.append(copied)
        for index, change in changes:
            change(copies[index])
        offmain_copy = None
        if offmain is not None:
            offmain_copy = os.path.join(folder, SR_OFFMAIN)
            shutil.copytree(os.path.join(FIXTURES, SR_OFFMAIN), offmain_copy)
            if offmain is not True:
                offmain(offmain_copy)
        text, ok = report.search_report(copies, offmain_copy)
        launches = []
        for copied in copies:
            launch = report.verdict_launch(copied)
            launch.done = report.read_done(copied)
            launches.append(launch)
        return text, ok, {what: (verdict, evidence) for what, verdict, evidence in report.search_exit(launches, offmain_copy)}


def sr_crashed(holding, report_path="/x/foobar2000-2026-12-14-190848.ips"):
    """An off-main launch that crashed in the step whose begin line holds that text: its events cut after that line, and
    crashed.txt as wait --crash-ok writes it."""
    def change(folder):
        def cut(lines):
            at = next(i for i, l in enumerate(lines) if l.startswith("# search_offmain\t") and " phase=begin" in l and
                      holding in l)
            return lines[:at + 1]
        edit_file("events-1.tsv", cut)(folder)
        with open(os.path.join(folder, "crashed.txt"), "w") as f:
            f.write("pid=1\nreport=%s\n" % report_path)
    return change


def sr_both(change):
    return [(0, change), (1, change)]


def sr_keys(holding, edit):
    """Every search_key line holding each of the texts in holding, edited."""
    return edit_file("events-1.tsv", lambda lines: [
        edit(l) if l.startswith("# search_key\t") and all(h in l for h in holding) else l for l in lines])


def sr_slower(times):
    return lambda line: re.sub(r"search_us=(\d+)", lambda m: "search_us=%d" % (int(m.group(1)) * times), line)


def sr_aborted(line):
    return line.replace(" aborted=0 ", " aborted=1 ")


SR_INF = float("inf")
sr_text, sr_ok, sr_exit = sr_case()
check("search: searchok's launches settled and their trials ended ok", sr_ok, True)
check("search: the exit's rows", list(sr_exit), [
    "Settled before the trial", "Q1: does the Mac core have the index?", "Shape U's one-shot build on main",
    "Shape U's sliced build on main", "add_tracks off main", "Corpus shape", "Shape U's snapshot on main",
    "flag_sort's cost", "flag_sort's order", "flag_sort", "Narrowing (union)", "Debounce", "Local's snapshot in slices",
    "Engine own", "Engine core", "Default engine (search_engine)", "Bare words (single words only)",
    "Quoting through an album query", "Tag edit", "Abort latency", "Census"])
check("search: settled", sr_exit["Settled before the trial"][0], "yes")
check("search: Q1", sr_exit["Q1: does the Mac core have the index?"][0], "yes")
check("search: the one-shot build on main, cold and per 10k, over a frame", sr_exit["Shape U's one-shot build on main"],
      ("over", "cold os 420.00 ms, app 380.00 ms at n=60115, 69.87 ms per 10k tracks at the longest; warm 300.00 ms, "
               "300.00 ms (gate 16 ms)"))
check("search: the sliced build's longest slice within a frame", sr_exit["Shape U's sliced build on main"],
      ("within", "os: the longest slice 9.50 ms, chunk p95 9.10 ms over 15 chunks at n=60115, the empty create 0.05 ms; wall "
                 "410.00 ms and its first search 3.00 ms; app: the longest slice 8.00 ms, chunk p95 7.70 ms over 15 chunks at "
                 "n=60115, the empty create 0.05 ms; wall 395.00 ms and its first search 3.00 ms (gate: the longest slice "
                 "<= 16 ms)"))
check("search: no off-main launch given", sr_exit["add_tracks off main"],
      ("not run", "no off-main launch given (--search-offmain)"))
check("search: the shape, main-safe by the sliced build, judged at the larger of N's p95 and the fit's, its wall time with "
      "the first search", sr_exit["Corpus shape"],
      ("Shape U", "main-safe by the sliced build on main: its wall time and the first search 413 ms at N=60115 (<= 1000 ms); "
                  "p95 4.92 ms, the larger of 3.10 ms measured at N and 4.92 ms at 100k by the fit (< 30 ms)"))
check_true("search: every custom index built on main, and why; only the own engine's on the worker",
           "Every custom index is built on main (where=main)" in sr_text and
           "on the Mac core 2.26 create_index bugchecks off main" in sr_text and
           [l.split(" | ")[1] for l in sr_text.splitlines() if "| worker |" in l] == ["own", "own"])
check("search: Local's snapshot in slices, the longest of the launches'", sr_exit["Local's snapshot in slices"],
      ("within", "the longest slice 9.80 ms over 2 launches, 9 turns of up to 8192 tracks for 60200 tracks, p95 9.80 ms; the "
                 "library's get_all_items 0.30 ms for 15 tracks, in its own turn (gate 16 ms a slice)"))
check("search: the own engine at N and scaled to 100k", sr_exit["Engine own"],
      ("meets", "p95 2.04 ms at N=60115 and 3.40 ms at 100k, scaled by N as a scan is (target < 30 ms at both); built on "
                "the worker: os: 850.00 ms, 6011500 bytes; app: 850.00 ms, 6011500 bytes"))
check("search: the core by each pick's last key, with the debounce", sr_exit["Engine core"],
      ("meets", "the last key's p95 3.10 ms on union at N=60115 over 6 picks, with the 150 ms debounce 153.10 ms (target "
                "within 600 ms)"))
check("search: both meet, so the user decides", sr_exit["Default engine (search_engine)"],
      ("the user decides", "both engines meet their targets"))
check_true("search: the own corpus in the keystroke table", "| all | " in sr_text and " | own |" in sr_text)
check_true("search: the sliced build's line in the table", "| union_sliced | 60115 | 120.05 | after_union | main | ok=1 chunk=4096 "
           "chunks=15 chunk_max_ms=9.50 chunk_p95_ms=9.10 create_ms=0.05 total_ms=120.05 wall_ms=410.00 |" in sr_text)
check_true("search: the first search on each build", "| searchok.search.r1.os.a1 (os-cold) | union_sliced | 0 | 0 | 3.00 | 200 "
           "| 2800 | 21000 |" in sr_text and "| searchok.search.r1.os.a1 (os-cold) | union | 1 | 1 | 12.50 |" in sr_text)
check_true("search: the off-main section says none was given", "The off-main launch: none given." in sr_text and
           "Outcome: not run." in sr_text)
check("search: the snapshot on main, timed whole, per 10k tracks", sr_exit["Shape U's snapshot on main"],
      ("within", "the longest 5.10 ms over 2 launches for 60115 tracks, 0.85 ms per 10k tracks; of it the playlists' union "
                 "4.20 ms for 60100 tracks, 0.70 ms per 10k (gate 16 ms)"))
check("search: flag_sort's cost at 7.75 ms by the fit", sr_exit["flag_sort's cost"],
      ("over", "7.75 ms over the plain search at 100k by the fit, each point a median of 3 after a warm-up search"))
check("search: flag_sort's order, its own line", sr_exit["flag_sort's order"],
      ("the pattern's", "same keys in 4 of 4 records, track for track in 2"))
check("search: so flag_sort off", sr_exit["flag_sort"][0], "off")
check("search: no narrowing under 30 ms", sr_exit["Narrowing (union)"][0], "off")
check("search: no debounce", sr_exit["Debounce"][0], "0")
check("search: a bare word that finds more", sr_exit["Bare words (single words only)"],
      ("not the three fields' HAS", "6 words: the same tracks in 4, more in 2, fewer in 0, unparsed in 0"))
check("search: the doubled quote passes", sr_exit["Quoting through an album query"][0], "doubled")
check_true("search: artistQuery named as untested", "artistQuery takes the same rule, untested" in
           sr_exit["Quoting through an album query"][1])
check("search: the tag edit", sr_exit["Tag edit"][0], "a custom index sees a tag edit")
check("search: the aborts", sr_exit["Abort latency"], ("within", "p95 0.83 ms over 40 aborted searches (target < 10 ms)"))
check("search: the census", sr_exit["Census"][0], "untouched")
check("search: a fit through two points", round(report.search_fit_at([(10000, 1.0), (50000, 4.0)]), 6), 7.75)
check("search: no fit through one size", report.search_fit([(10000, 1.0), (10000, 2.0)]), None)
check("search: an infinite point: no fit, and infinite at 100k",
      (report.search_fit([(10000, 1.0), (50000, SR_INF)]), report.search_fit_at([(10000, 1.0), (50000, SR_INF)])),
      (None, SR_INF))
check("search: nearest rank", [report.search_percentile(list(range(1, 21)), share) for share in (0.5, 0.95)], [10, 19])
check("search: one aborted key in 20 leaves the p95, two make it infinite",
      [report.search_percentile([1.0] * (20 - k) + [SR_INF] * k, 0.95) for k in (1, 2)], [1.0, SR_INF])
check("search: an aborted key is infinite, one in error isn't counted",
      [report.search_key_ms({"aborted": "1", "err": "0", "parse_us": "1", "search_us": "1"}),
       report.search_key_ms({"aborted": "0", "err": "1", "parse_us": "1", "search_us": "1"}),
       report.search_key_ms({"aborted": "0", "err": "0", "parse_us": "500", "search_us": "1500"})], [SR_INF, None, 2.0])
check_true("search: the keystroke table by length, launches pooled, the aborted counted in",
           "| 2 | 2.98 / 2.98 / 2.98 | 2.88 / 2.88 / 2.88 | 0.58 / 0.58 / 0.58 | 2.38 / 2.38 / 2.38 | 0.68 / 0.68 / 0.68 | 2.48 / 2.48 / 2.48 | "
           "0.05 / 0.05 / 0.05 | 6.20 / 6.20 / 6.20 | inf / inf / inf (6 aborted) |" in sr_text)
check_true("search: aborted keys make plan B's p95 infinite, started or not",
           "| planb | 60115 | 24 | 18 | 2 | 4 | 0 | inf | 45.30 | 60.08 |" in sr_text)
check_true("search: narrowed counts held against the full pass, in each order",
           "| union | full_first | 3.10 | 1.65 | 9 | 9 | 0 |" in sr_text and
           "| union | narrow_first | 3.10 | 1.65 | 9 | 9 | 0 |" in sr_text)
check_true("search: the fit stated as one, over the custom indexes only",
           "A linear fit, not a measurement, and no synthetic metadb top-up, over the custom indexes only" in sr_text and
           "u10k (n=10000, 0.70 ms), u50k (n=50000, 2.50 ms), union (n=60115, 3.10 ms). At 100k: 4.92 ms." in sr_text)
check_true("search: the sandbox library can't speak for scale", "it can't speak for scale (S28)" in sr_text)
check_true("search: the warm fixture stated", "The active 10k fixture is warm before even the cold build" in sr_text)
check_true("search: the abort's offsets", "| union | 20 | 20 | 0 | 20 | 3050 / 5050 | 900 / 4900 |" in sr_text)
check_true("search: no strings in it", "SENTINEL" not in sr_text and "/Users/" not in sr_text and "zqsplprobe" not in sr_text and
           "qhash" not in sr_text)

sr_text_slow, _, sr_exit_slow = sr_case(*sr_both(sr_keys((" corpus=union ", " pass=full "), sr_slower(12))))
check("search: Shape U slow at N and at the fit is P", sr_exit_slow["Corpus shape"][0], "Shape P")
check_true("search: with no cold figure for P", "no cold figure, as they ran after the union's" in
           sr_exit_slow["Corpus shape"][1])
check("search: and a top-up note past 25 ms", "a top-up trial is designed now" in sr_text_slow, True)
_, _, sr_exit_build = sr_case(*sr_both(pf_field("search_build", "wall_ms", "1500.00", " corpus=union_sliced ")))
check("search: the only main-safe path's wall time over 1 s is P", sr_exit_build["Corpus shape"],
      ("Shape P", "Shape U's best main-safe path, the sliced build on main: its wall time and the first search 1503 ms at "
                  "N=60115, and p95 4.92 ms (3.10 ms at N, 4.92 ms at 100k by the fit): not both within 1000 ms and 30 ms; "
                  "Shape P meets both: its p95 6.50 ms at its N and its builds 11.00 ms, with no cold figure, as they ran "
                  "after the union's"))
# S30: the rule ended "else P" without checking P. P slow too is undecided, never P.
_, _, sr_exit_build_p = sr_case(*sr_both(pf_field("search_build", "wall_ms", "1500.00", " corpus=union_sliced ")),
                                *sr_both(sr_keys((" corpus=perpl ",), sr_slower(12))))
check("search: U and P both missing a target is undecided",
      (sr_exit_build_p["Corpus shape"][0], "; nor does Shape P: its p95 " in sr_exit_build_p["Corpus shape"][1]),
      ("undecided", True))
_, _, sr_exit_build_pb = sr_case(*sr_both(pf_field("search_build", "wall_ms", "1500.00", " corpus=union_sliced ")),
                                 *sr_both(pf_field("search_build", "build_ms", "1200.00", " corpus=perpl ")))
check("search: and P's builds over 1 s too", (sr_exit_build_pb["Corpus shape"][0],
                                               "its builds 1200.00 ms" in sr_exit_build_pb["Corpus shape"][1]),
      ("undecided", True))
_, _, sr_exit_own_slow = sr_case(*sr_both(sr_keys((" corpus=own ",), sr_slower(12))))
check("search: the own engine over 30 ms scaled to 100k", sr_exit_own_slow["Engine own"][0], "over")
check("search: so the core is the default", sr_exit_own_slow["Default engine (search_engine)"],
      ("core", "only the core meets its target"))
_, _, sr_exit_own_none = sr_case(*sr_both(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if " corpus=own " not in l])))
check("search: no own corpus: no verdict, and the core stays", (sr_exit_own_none["Engine own"][0],
                                                              sr_exit_own_none["Default engine (search_engine)"]),
      ("-", ("core", "the own engine wasn't measured")))
_, _, sr_exit_core_slow = sr_case(*sr_both(sr_keys((" corpus=union ", " pass=full ", " qlen=5 "), sr_slower(160))))
check("search: the core's last key past 0.6 s with the debounce", (sr_exit_core_slow["Engine core"][0],
                                                                   sr_exit_core_slow["Default engine (search_engine)"]),
      ("over", ("own", "only the own engine meets its target")))
_, _, sr_exit_slices = sr_case((0, pf_field("search_snapslice", "snap_slice_ms", "16.50")))
check("search: a slice over a frame", sr_exit_slices["Local's snapshot in slices"][0], "over")
_, _, sr_exit_first = sr_case((0, pf_field("search_build", "wall_ms", "998.00", " corpus=union_sliced ")))
check("search: its wall time and the first search over 1 s together is P", sr_exit_first["Corpus shape"][0], "Shape P")
_, _, sr_exit_oneshot = sr_case(*sr_both(pf_field("search_build", "build_ms", "11.20", " corpus=union ")))
check("search: a one-shot build within a frame is main-safe, and the faster path judged",
      (sr_exit_oneshot["Shape U's one-shot build on main"][0], sr_exit_oneshot["Corpus shape"][1].split(" (<=")[0]),
      ("within", "main-safe by the one-shot build on main: its wall time and the first search 24 ms at N=60115"))
_, _, sr_exit_slice = sr_case((1, pf_field("search_build", "chunk_max_ms", "16.50", " corpus=union_sliced ")))
check("search: a slice over a frame, with the one-shot build over and no off-main launch, is no main-safe path",
      (sr_exit_slice["Shape U's sliced build on main"][0], sr_exit_slice["Corpus shape"]),
      ("over", ("Shape U not main-safe", "no main-safe build path: the one-shot build on main 420.00 ms, the sliced build's "
                                         "longest slice 16.50 ms (gate 16 ms each), add_tracks off main not run; Shape P's "
                                         "p95 6.50 ms at its N")))
check("search: and no debounce picked for it", sr_exit_slice["Debounce"], ("-", "no shape picked: Shape U isn't main-safe"))
_, _, sr_exit_create = sr_case((0, pf_field("search_build", "create_ms", "17.00", " corpus=union_sliced ")))
check("search: the empty create is a slice too", (sr_exit_create["Shape U's sliced build on main"][0],
                                                 sr_exit_create["Corpus shape"][0]), ("over", "Shape U not main-safe"))
_, _, sr_exit_nofirst = sr_case(*sr_both(pf_drop(" corpus=union_sliced app_cold=")))
check("search: a main-safe path with no first search after it", sr_exit_nofirst["Corpus shape"],
      ("undecided", "a main-safe build path (the sliced build on main), but no first search after it"))
sr_text_om, sr_ok_om, sr_exit_om = sr_case(offmain=True)
check("search: the off-main launch ok", sr_exit_om["add_tracks off main"],
      ("ok", "15 chunks of 4096 tracks at n=60115 added off main: chunk max 9.50 ms, p95 9.40 ms; the empty create on main "
             "0.04 ms; the search off main 2.40 ms; wall 150.00 ms from the create to the last chunk"))
check("search: is a main-safe path, the fastest here", sr_exit_om["Corpus shape"][1].split(" (<=")[0],
      "main-safe by add_tracks off main: its wall time and the first search 152 ms at N=60115")
check_true("search: its steps in the report", "The off-main launch: searchok.search.r1.offmain.a1." in sr_text_om and
           "| add_tracks | end | 15 of 15 | 2771 | 9.50 |" in sr_text_om and "| release | end | - | - | 1.20 |" in sr_text_om)
check("search: and no say in the report's exit", sr_ok_om, True)
check_true("search: no strings with the off-main launch in", "SENTINEL" not in sr_text_om and "/Users/" not in sr_text_om)
_, _, sr_exit_om_slice = sr_case((1, pf_field("search_build", "chunk_max_ms", "16.50", " corpus=union_sliced ")),
                                 offmain=True)
check("search: off main ok keeps Shape U with the slices over", sr_exit_om_slice["Corpus shape"][0], "Shape U")
sr_text_crash, sr_ok_crash, sr_exit_crash = sr_case(
    (1, pf_field("search_build", "chunk_max_ms", "16.50", " corpus=union_sliced ")),
    offmain=sr_crashed(" chunk=1 "))
check("search: an off-main launch that crashed in its first add_tracks", sr_exit_crash["add_tracks off main"],
      ("crashed", "crashed in step add_tracks, chunk 1 of 15, begun and never ended; crash report: "
                  "/x/foobar2000-2026-12-14-190848.ips. A bugcheck spells its message in the crashing frames "
                  "(knowledge_base/07_DEBUGGING.md, 4.5)"))
check("search: so with the slices over, no main-safe path", sr_exit_crash["Corpus shape"][0], "Shape U not main-safe")
check_true("search: the crash said in its section, and no failure of the report", "Outcome: crashed." in sr_text_crash and
           sr_ok_crash)
_, _, sr_exit_crash_ok = sr_case(offmain=sr_crashed(" chunk=1 "))
check("search: a crash off main leaves the sliced build's verdict", sr_exit_crash_ok["Corpus shape"][1].split(":")[0],
      "main-safe by the sliced build on main")
_, _, sr_exit_create_crash = sr_case(offmain=sr_crashed(" step=create "))
check("search: one that crashed in the create on main says so", sr_exit_create_crash["add_tracks off main"][1].split(";")[0],
      "crashed in step create, begun and never ended")


def sr_hung(folder):
    edit_file("events-1.tsv", lambda lines: lines[:next(i for i, l in enumerate(lines) if " chunk=3 " in l) + 1])(folder)


_, _, sr_exit_hung = sr_case(offmain=sr_hung)
check("search: one that ended with no crash report noted is unfinished", sr_exit_hung["add_tracks off main"],
      ("unfinished", "ended unfinished, last step add_tracks, chunk 3 of 15, begun and never ended"))
_, _, sr_exit_threw = sr_case(offmain=lambda folder: (
    edit_file("events-1.tsv", lambda lines: [
        l.replace("step=add_tracks phase=end chunk=2 ", "step=add_tracks phase=threw chunk=2 ") for l in lines
        if " chunk=3 " not in l and " chunk=4 " not in l])(folder),
    pf_field("trial_end", "status", "threw")(folder)))
check("search: one whose add_tracks threw", sr_exit_threw["add_tracks off main"][0], "threw")
_, _, sr_exit_om_search = sr_case(offmain=pf_field("search_offmain", "search_ok", "0", " step=all "))
check("search: one whose search off main failed is no main-safe path", (sr_exit_om_search["add_tracks off main"][0],
                                                                        sr_exit_om_search["Corpus shape"][1].split(":")[0]),
      ("search failed", "main-safe by the sliced build on main"))
sr_text_steep, _, sr_exit_steep = sr_case(*sr_both(lambda folder: (
    sr_keys((" corpus=u10k ", " pass=full "), sr_slower(100))(folder),
    sr_keys((" corpus=union ", " pass=full "), sr_slower(11))(folder))))
check("search: a p95 over 30 ms at N is P though the fit is under", sr_exit_steep["Corpus shape"][0], "Shape P")
check_true("search: judged at N's, the fit's under it", "At 100k: -20.25 ms." in sr_text_steep and
           "p95 33.65 ms (33.65 ms at N, -20.25 ms at 100k by the fit)" in sr_exit_steep["Corpus shape"][1])
_, _, sr_exit_failed = sr_case(*sr_both(pf_field("search_build", "ok", "0", " corpus=union ")))
check("search: a one-shot build that failed leaves the sliced one", (sr_exit_failed["Shape U's one-shot build on main"],
                                                                    sr_exit_failed["Corpus shape"][0]),
      (("-", "no cold build that made an index (ok=1)"), "Shape U"))
_, _, sr_exit_nokeys = sr_case(*sr_both(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not (l.startswith("# search_key\t") and (" corpus=union " in l or " corpus=union_sliced " in l) and
                             " kind=typed " in l)])))
check("search: no keystrokes on either of Shape U's builds is no Shape U",
      (sr_exit_nokeys["Corpus shape"][0], sr_exit_nokeys["Corpus shape"][1].startswith("no Shape U measured")),
      ("undecided", True))
check("search: and no debounce for an undecided shape", sr_exit_nokeys["Debounce"], ("-", "the shape is undecided"))
_, _, sr_exit_sliced_keys = sr_case(*sr_both(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not (l.startswith("# search_key\t") and " corpus=union " in l and " kind=typed " in l)])))
check("search: with none on the one-shot build, the sliced build's keystrokes judge Shape U",
      sr_exit_sliced_keys["Corpus shape"][0], "Shape U")
sr_text_cens, _, sr_exit_cens = sr_case(*sr_both(sr_keys((" corpus=u50k ", " pass=full ", " qlen=1 "), sr_aborted)))
check("search: a custom index with keys aborted past 5% has no fit, so P", sr_exit_cens["Corpus shape"][0], "Shape P")
check_true("search: said so", "No fit: a point's p95 is inf" in sr_text_cens)
_, _, sr_exit_nosim = sr_case(*sr_both(pf_field("search_census", "sim", "0")))
check("search: no index manager is plan B", (sr_exit_nosim["Q1: does the Mac core have the index?"][0],
                                             sr_exit_nosim["Corpus shape"][0]), ("no", "plan B"))
check("search: plan B's narrowing gains in both orders", sr_exit_nosim["Narrowing (planb)"][0], "on")
_, _, sr_exit_one_order = sr_case(*(sr_both(pf_field("search_census", "sim", "0")) +
                                    [(1, pf_field("trial_begin", "order", "full_first"))]))
check("search: a gain in one order only isn't one", (sr_exit_one_order["Narrowing (planb)"][0],
                                                     "both typing orders" in sr_exit_one_order["Narrowing (planb)"][1]),
      ("off", True))
_, _, sr_exit_disagree = sr_case(*(sr_both(pf_field("search_census", "sim", "0")) +
                                   [(1, sr_keys((" corpus=planb ", " pass=narrow ", " qlen=3 "), sr_aborted))]))
check("search: orders that disagree", sr_exit_disagree["Narrowing (planb)"][0], "off")
_, _, sr_exit_snap = sr_case((1, pf_field("search_census", "snap_ms", "16.50")))
check("search: the snapshot over 16 ms on main", sr_exit_snap["Shape U's snapshot on main"][0].split(":")[0], "over")
sr_cheap = lambda folder: edit_file("events-1.tsv", lambda lines: [
    l.replace("flagsort_ms=9.00", "flagsort_ms=6.00") for l in lines])(folder)
_, _, sr_exit_cheap = sr_case(*sr_both(sr_cheap))
check("search: flag_sort on when it's cheap at the fit", (sr_exit_cheap["flag_sort's cost"][0], sr_exit_cheap["flag_sort"][0]),
      ("under 5 ms", "on"))
_, _, sr_exit_keys = sr_case(*sr_both(lambda folder: (sr_cheap(folder), pf_field("search_sort", "same_keys", "0")(folder))))
check("search: but not in another order", (sr_exit_keys["flag_sort's order"][0], sr_exit_keys["flag_sort"][0]),
      ("not the pattern's", "off"))
_, _, sr_exit_control = sr_case((0, pf_field("search_quote", "ok", "0", " rule=control ")))
check("search: an unquoted control that missed leaves quoting unanswered", sr_exit_control["Quoting through an album query"][0],
      "unanswered")
_, _, sr_exit_quoted = sr_case((0, pf_field("search_quote", "ok", "0", " rule=quoted_plain ")))
check("search: a plain album in quotes that missed: no quoted value taken", sr_exit_quoted["Quoting through an album query"][0],
      "none")
_, _, sr_exit_stale = sr_case((1, pf_field("search_tagedit", "seen", "0")))
check("search: an index that missed the edit", sr_exit_stale["Tag edit"][0], "a custom index keeps the old info")
_, _, sr_exit_census = sr_case((1, edit_file("measure.done", lambda lines: [
    "census=changed" if l == "census=untouched" else l for l in lines])))
check("search: a changed census", sr_exit_census["Census"][0], "see the launches")
_, sr_ok_error, _ = sr_case((1, pf_field("trial_end", "status", "error")))
check("search: a trial that didn't end ok", sr_ok_error, False)
_, sr_ok_settle, sr_exit_settle = sr_case((1, pf_field("search_settle", "status", "timeout")))
check("search: a launch that didn't settle", (sr_ok_settle, sr_exit_settle["Settled before the trial"][0].split(":")[0]),
      (False, "no"))
with tempfile.TemporaryDirectory() as folder:
    copies = []
    for name in SR_LAUNCHES:
        copies.append(os.path.join(folder, name))
        shutil.copytree(os.path.join(FIXTURES, name), copies[-1])
    offmain_copy = os.path.join(folder, SR_OFFMAIN)
    shutil.copytree(os.path.join(FIXTURES, SR_OFFMAIN), offmain_copy)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-report"] + copies, stdout=subprocess.PIPE, text=True)
    check("search: the report's exit on ok", (done.returncode, done.stdout.splitlines()[0]),
          (0, "# Search census and keystroke cost (U1-0)"))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-report"] + copies + ["--search-offmain", offmain_copy],
                          stdout=subprocess.PIPE, text=True)
    check("search: and with the off-main launch", (done.returncode, "| add_tracks off main | ok |" in done.stdout), (0, True))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-offmain", offmain_copy], stdout=subprocess.PIPE,
                          stderr=subprocess.PIPE, text=True)
    check("search: --search-offmain alone refused", (done.returncode, done.stderr.strip()),
          (1, "--search-offmain goes with --search-report"))
    launches_here, _ = report.load_launches(folder, "searchok")
    check("search: the label report's section, the off-main launch on its own line", [
        l for l in report.search_lines(launches_here) if l.startswith("## ") or "off-main launch:" in l],
          ["## Search", "- search r1 offmain, the off-main launch: ok, last step release, end."])
    check("search: nothing flagged on ok", report.search_flags(launches_here), [])
    sr_crashed(" chunk=1 ")(offmain_copy)
    edit_file("measure.done", lambda lines: lines + ["crashed=1"])(offmain_copy)
    launches_here, _ = report.load_launches(folder, "searchok")
    check("search: the label report says where the off-main launch crashed, and flags nothing for it", (
        [l for l in report.search_lines(launches_here) if "off-main launch:" in l], report.search_flags(launches_here)),
          (["- search r1 offmain, the off-main launch: crashed, last step add_tracks, chunk 1 of 15, begun and never ended."],
           []))
    pf_field("trial_end", "status", "error")(copies[1])
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-report"] + copies, stdout=subprocess.PIPE, text=True)
    check("search: and 2 when a trial didn't end ok", done.returncode, 2)
    launches_here, _ = report.load_launches(folder, "searchok")
    check("search: the label report flags it", report.search_flags(launches_here), ["search, search r1 app: the trial error"])
    pf_field("search_settle", "status", "timeout")(copies[0])
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-report"] + copies, stdout=subprocess.PIPE, text=True)
    check("search: and 2 when a launch didn't settle", done.returncode, 2)
    launches_here, _ = report.load_launches(folder, "searchok")
    check_true("search: the label report flags that too",
               "search, search r1 os: the settle timeout" in report.search_flags(launches_here))

# The search host trial (U1-4): hostok passes; each failing case is a copy of it with one thing broken. hostok's lines are
# from before U3-1 P0 (no engine_pinned, no started or track_ms), so its checks also show an old launch read as before.
SH_OK = "hostok.search_host.r1.app.a1"
SH_RAN = "The trial ran: Local first, three fakes, the pinned engine"
SH_STORM = "Cancel storm: 0 late pages, one on_done per task"
SH_HANG = "Hang: \"isn't answering\" at 15 s, no main pass over 16 ms"
SH_THROW = "Throw: isolated, logged once"
SH_FLOOD = "Flood: capped at the limit"
SH_LOCAL = "Local through the host: p95 < 30 ms at N and at 100k (own)"
SH_LOCAL_CORE = "Local through the host: each pick's last key p95 < 600 ms at N (core)"
check("search host: the check names the report holds", (report.SEARCH_HOST_RAN, report.SEARCH_HOST_LOCAL_OWN,
                                                        report.SEARCH_HOST_LOCAL_CORE), (SH_RAN, SH_LOCAL, SH_LOCAL_CORE))


def sh_copy(folder, change=None, fixture=SH_OK):
    copied = os.path.join(folder, fixture)
    shutil.copytree(os.path.join(FIXTURES, fixture), copied)
    if change:
        change(copied)
    return copied


def sh_case(change=None, fixture=SH_OK):
    with tempfile.TemporaryDirectory() as folder:
        return report.search_host_verdict(sh_copy(folder, change, fixture))


def sh_evidence(what, change=None, fixture=SH_OK):
    with tempfile.TemporaryDirectory() as folder:
        launch = report.verdict_launch(sh_copy(folder, change, fixture))
        return [evidence for check_what, _, evidence in report.search_host_checks(launch) if check_what == what]


def sh_edit(old, new):
    return edit_file("events-1.tsv", lambda lines: [l.replace(old, new) for l in lines])


check("search host: hostok passes", sh_case(), "pass")
with tempfile.TemporaryDirectory() as folder:
    checked = report.search_host_checks(report.verdict_launch(sh_copy(folder)))
check("search host: its checks", [what for what, _, _ in checked], [SH_RAN, SH_STORM, SH_HANG, SH_THROW, SH_FLOOD, SH_LOCAL])
check("search host: the storm's evidence", sh_evidence(SH_STORM),
      ["1200 tasks; each ended once; Fake B sent 299 late pages, none taken"])
check("search host: the hang's evidence", sh_evidence(SH_HANG),
      ["at 15004 ms (deadline 15000), cancelled at 15003.90 ms; longest main pass 3.10 ms"])
check("search host: Local's evidence", sh_evidence(SH_LOCAL),
      ["p95 7.10 ms over 6 keys (0 aborted, 0 debounced) at 80240 tracks, 8.85 ms scaled to 100k; last keys' p95 4.30 ms"])
check("search host: an old launch, no engine pinned, reads as own", sh_evidence(SH_RAN),
      ["ended ok; sources Local,Fake_A,Fake_B,Fake_C; engine own"])
check("search host: a trial that ended in an error fails", sh_case(pf_field("trial_end", "status", "error")),
      "fail: " + SH_RAN)
check("search host: no fake sources fails", sh_case(pf_field("trial_begin", "fake", "0")), "fail: " + SH_RAN)
check("search host: an old launch on the core engine, nothing pinned, fails", sh_case(pf_field("trial_begin", "engine", "0")),
      "fail: " + SH_RAN)
check("search host: and says so", sh_evidence(SH_RAN, pf_field("trial_begin", "engine", "0")), ["engine 0, not own as pinned"])
check("search host: Local not first fails", sh_case(pf_field("search_host_enum", "local_first", "0")), "fail: " + SH_RAN)
check("search host: a late page taken fails", sh_case(pf_field("search_host_storm", "late_taken", "1", "source=Local ")),
      "fail: " + SH_STORM)
check("search host: and says whose", sh_evidence(SH_STORM, pf_field("search_host_storm", "late_taken", "1", "source=Local ")),
      ["Local took 1 late pages"])
check("search host: a task with no on_done fails", sh_case(pf_field("search_host_storm", "done_missing", "2", "source=Fake_A ")),
      "fail: " + SH_STORM)
check("search host: a task with two fails", sh_case(pf_field("search_host_storm", "done_extra", "1", "source=Fake_C ")),
      "fail: " + SH_STORM)
check("search host: a racy page from Local is a broken rule",
      sh_case(pf_field("search_host_storm", "violations", "page_after_cancel:1", "source=Local ")), "fail: " + SH_STORM)
check("search host: Fake B's racy pages are on purpose", sh_evidence(SH_STORM)[0].startswith("1200 tasks"), True)
check("search host: Fake B sending no late page leaves the drop untested",
      sh_evidence(SH_STORM, pf_field("search_host_storm", "late_offered", "0", "source=Fake_B ")),
      ["Fake B sent no late page, so the drop wasn't exercised"])
check("search host: a missing source fails", sh_case(edit_file("events-1.tsv", lambda lines: [
    l for l in lines if not ("search_host_storm" in l and "source=Fake_C " in l)])), "fail: " + SH_STORM)
check("search host: a late answer fails", sh_case(pf_field("search_host_hang", "answering_ms", "15600.00")), "fail: " + SH_HANG)
check("search host: an early one too", sh_case(pf_field("search_host_hang", "answering_ms", "14990.00")), "fail: " + SH_HANG)
# U3-1 P2's own run (u31p2-host-own) read 14999.77 ms: the host expired its search at the deadline on a floored
# millisecond clock. It now expires past it, so an answer under 15000.00 ms is still the host's and still fails.
check("search host: 0.23 ms early fails", sh_case(pf_field("search_host_hang", "answering_ms", "14999.77")),
      "fail: " + SH_HANG)
check("search host: and says by how much", sh_evidence(SH_HANG, pf_field("search_host_hang", "answering_ms", "14999.77")),
      ["at 14999.77 ms, before the 15000 ms deadline"])
check("search host: at the deadline passes", sh_case(pf_field("search_host_hang", "answering_ms", "15000.00")), "pass")
check("search host: a late one says so", sh_evidence(SH_HANG, pf_field("search_host_hang", "answering_ms", "15600.00")),
      ["at 15600.00 ms, over 500 ms past the deadline"])
check("search host: never answering fails", sh_evidence(SH_HANG, pf_field("search_host_hang", "answering_ms", "-1.00")),
      ["the line never read \"isn't answering\""])
# U3-2 P1: the host's busy lines carry the attribution, reported; the Hang step keeps its wall rule (D561).
SH_P1 = (" busy_cpu_ms=2.00 busy_probe_ms=0.00 busy_blocked_ms=0.00 busy_probe_blocked_ms=0.00 busy_samples=3 "
         "busy_lock_calls=0 busy_lock_ms=0.00 busy_lock_wait_ms=0.00 busy_gate_waits=0 busy_host_ms=0.10 busy_local_ms=0.00 "
         "busy_cover_ms=0.00 busy_pageins=0 busy_ref=0 judged_max_ms=2.00 judged_wall_ms=3.10 judged_at_ms=10.0 "
         "judged_cpu_ms=2.00 judged_probe_ms=0.00 judged_wait_ms=0.00 draw_max_ms=0.80 load1=2.00 sampler=1")
SH_P1_LINES = edit_file("events-1.tsv", lambda lines: [l + SH_P1 if l.startswith("# search_host_busy\t") else l
                                                       for l in lines])
check("search host: P1's fields on the busy lines pass", sh_case(SH_P1_LINES), "pass")
check("search host: the Hang step's 16 ms by the clock fails with them, its CPU 2 ms", sh_case(lambda f: (
    SH_P1_LINES(f), pf_field("search_host_busy", "busy_max_ms", "16.00", "step=hang ")(f))), "fail: " + SH_HANG)
with tempfile.TemporaryDirectory() as folder:
    copied = os.path.join(folder, SH_OK)
    shutil.copytree(os.path.join(FIXTURES, SH_OK), copied)
    SH_P1_LINES(copied)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-host-report", copied], stdout=subprocess.PIPE,
                          text=True)
    check_true("search host: the report's P1 table, a row a step",
               "| Step | CPU ms | Blocked ms |" in done.stdout and
               "| hang | 2.00 | 0.00 | 3 | 0 | 0.00 | 0 | 0.10 | 0.00 | 0 | 2.00 | 0.80 | 1 |" in done.stdout)
check("search host: a long main pass in the hang fails", sh_case(pf_field("search_host_busy", "busy_max_ms", "16.00", "step=hang ")),
      "fail: " + SH_HANG)
check("search host: a long pass elsewhere is reported, not judged",
      sh_case(pf_field("search_host_busy", "busy_max_ms", "40.00", "step=warm ")), "pass")
check("search host: the hung fake's on_done taken fails", sh_case(pf_field("search_host_hang", "done_taken", "1")),
      "fail: " + SH_HANG)
check("search host: a throw logged twice fails", sh_case(pf_field("search_host_throw", "logs", "2", "kind=objc ")),
      "fail: " + SH_THROW)
check("search host: a thrower asked again fails", sh_case(pf_field("search_host_throw", "searches", "2", "kind=cpp ")),
      "fail: " + SH_THROW)
check("search host: a thrower's line still shown fails", sh_case(pf_field("search_host_throw", "line_visible", "1", "kind=cpp ")),
      "fail: " + SH_THROW)
check("search host: Local silent after the throws fails", sh_case(pf_field("search_host_isolated", "local", "0")),
      "fail: " + SH_THROW)
check("search host: a second session listing a thrower fails", sh_case(pf_field("search_host_isolated", "second_fakes", "2")),
      "fail: " + SH_THROW)
check("search host: a flood that redrew per page fails", sh_case(pf_field("search_host_flood", "changed", "500")),
      "fail: " + SH_FLOOD)
check("search host: a flood whose line isn't capped fails", sh_case(pf_field("search_host_flood", "line_ok", "0")),
      "fail: " + SH_FLOOD)
check("search host: a flood the contract didn't catch fails", sh_case(pf_field("search_host_flood", "violations", "none")),
      "fail: " + SH_FLOOD)
check("search host: an aborted key counts as infinite", sh_case(pf_field("search_host_key", "aborted", "1", " pick=1 qlen=1 ")),
      "fail: " + SH_LOCAL)
check("search host: a slow key fails", sh_case(pf_field("search_host_key", "ms", "31.00", " pick=0 qlen=2 ")), "fail: " + SH_LOCAL)
# A key that left the normalized query as it was (u14host2: 12 of 121 keys, each a space after a word) starts no search:
# same=1 takes it out of the keys, aborted or not.
SH_SAME = sh_edit(" qlen=2 engine=1 ms=4.20 hits=700 status=0 aborted=0",
                  " qlen=2 engine=1 ms=-1.00 hits=- status=0 aborted=1 same=1")
check("search host: a same-query key isn't a key", sh_case(SH_SAME), "pass")
check("search host: and isn't counted", sh_evidence(SH_LOCAL, SH_SAME),
      ["p95 7.10 ms over 5 keys (0 aborted, 0 debounced) at 80240 tracks, 8.85 ms scaled to 100k; last keys' p95 4.30 ms"])
# U3-1 P0: a key whose search hadn't started when the next came (started=0, the debounce swallowed it) has no time either,
# and isn't aborted, even with an old aborted=1 beside it; an old line with no started (all of hostok's) reads as before.
SH_UNSTARTED = sh_edit(" qlen=2 engine=1 ms=4.20 hits=700 status=0 aborted=0",
                       " qlen=2 engine=1 ms=-1.00 track_ms=-1.00 hits=- status=0 aborted=1 started=0 same=0")
check("search host: a debounced key isn't aborted", sh_case(SH_UNSTARTED), "pass")
check("search host: nor a key, but counted as debounced", sh_evidence(SH_LOCAL, SH_UNSTARTED),
      ["p95 7.10 ms over 5 keys (0 aborted, 1 debounced) at 80240 tracks, 8.85 ms scaled to 100k; last keys' p95 4.30 ms"])
check("search host: a pick's last key never started is infinite, not debounced",
      sh_evidence(SH_LOCAL, sh_edit(" qlen=3 engine=1 ms=4.30 hits=600 status=0 aborted=0",
                                    " qlen=3 engine=1 ms=-1.00 track_ms=-1.00 hits=- status=0 aborted=0 started=0 same=0")),
      ["p95 inf ms over 6 keys (1 aborted, 0 debounced) at 80240 tracks, inf ms scaled to 100k; last keys' p95 inf ms"])
check("search host: a key's time is its first track page when the line has one",
      sh_case(sh_edit(" qlen=2 engine=1 ms=4.20 hits=700", " qlen=2 engine=1 ms=40.00 track_ms=4.20 hits=700")), "pass")
check("search host: and its on_done with none", sh_case(sh_edit(" qlen=2 engine=1 ms=4.20 hits=700",
                                                                " qlen=2 engine=1 ms=40.00 track_ms=-1.00 hits=700")),
      "fail: " + SH_LOCAL)
check("search host: and the fit at 100k (7.10 ms x 5)", sh_case(sh_edit("tracks=80240", "tracks=20000")),
      "fail: " + SH_LOCAL)
check("search host: two failures, in order", sh_case(lambda f: (pf_field("search_host_flood", "changed", "2")(f),
                                                                 pf_field("search_host_hang", "done_taken", "1")(f))),
      "fail: %s; %s" % (SH_HANG, SH_FLOOD))
check("search host: abort latency within the proposed 10 ms",
      report.search_host_abort_text(report.verdict_launch(os.path.join(FIXTURES, SH_OK))),
      "299 cancelled searches: p50 0.40, p95 3.20, max 8.90 ms, within the proposed 10 ms")
with tempfile.TemporaryDirectory() as folder:
    slow = sh_copy(folder, pf_field("search_host_abort", "p95_ms", "12.50"))
    check("search host: over it is reported, not judged", report.search_host_verdict(slow), "pass")
    check_true("search host: and says over", "over the proposed 10 ms" in
               report.search_host_abort_text(report.verdict_launch(slow)))
# U3-1 P0: hostcore, a launch with the core engine pinned (engine_pinned=0), passes by the core's rule: each pick's last
# key, at its first track page, the debounce included, under 600 ms at p95. The keys before it are reported, not judged:
# three swallowed by the debounce (started=0) and one that started and was cancelled by the next key. Local's one storm
# task is the storm's last key's (the debounce swallowed the other 299), so no cancelled search to time.
SH_CORE = "hostcore.search_host.r1.app.a1"


def sh_core(change=None):
    return sh_case(change, SH_CORE)


def sh_core_evidence(what, change=None):
    return sh_evidence(what, change, SH_CORE)


check("search host core: hostcore passes", sh_core(), "pass")
with tempfile.TemporaryDirectory() as folder:
    checked = report.search_host_checks(report.verdict_launch(sh_copy(folder, None, SH_CORE)))
check("search host core: its checks", [what for what, _, _ in checked],
      [SH_RAN, SH_STORM, SH_HANG, SH_THROW, SH_FLOOD, SH_LOCAL_CORE])
check("search host core: the engine pinned", sh_core_evidence(SH_RAN),
      ["ended ok; sources Local,Fake_A,Fake_B,Fake_C; engine core"])
check("search host core: Local's evidence", sh_core_evidence(SH_LOCAL_CORE),
      ["last keys' p95 590.00 ms over 2 picks at 80240 tracks, the debounce included; every key's p95 inf ms over 3 keys "
       "(1 aborted, 3 debounced)"])
SH_CORE_LAST = " pick=1 qlen=3 engine=0 source=0 ms=640.00 track_ms=590.00 "
check("search host core: passes at 590 ms", sh_core(sh_edit(SH_CORE_LAST, SH_CORE_LAST.replace("track_ms=590.00",
                                                                                              "track_ms=599.90"))), "pass")
check("search host core: fails at 610 ms", sh_core(sh_edit(SH_CORE_LAST, SH_CORE_LAST.replace("track_ms=590.00",
                                                                                             "track_ms=610.00"))),
      "fail: " + SH_LOCAL_CORE)
check("search host core: at the first track page, not the on_done (640 ms)", sh_core(), "pass")
check("search host core: the on_done when there is no track page", sh_core(sh_edit(SH_CORE_LAST, SH_CORE_LAST.replace(
    "track_ms=590.00", "track_ms=-1.00"))), "fail: " + SH_LOCAL_CORE)
check("search host core: a last key never started fails", sh_core(sh_edit(
    " pick=1 qlen=3 engine=0 source=0 ms=640.00 track_ms=590.00 hits=600 status=0 aborted=0 started=1",
    " pick=1 qlen=3 engine=0 source=0 ms=-1.00 track_ms=-1.00 hits=- status=0 aborted=0 started=0")), "fail: " + SH_LOCAL_CORE)
check("search host core: a last key aborted fails", sh_core(pf_field("search_host_key", "aborted", "1", " pick=0 qlen=3 ")),
      "fail: " + SH_LOCAL_CORE)
check("search host core: the keys before it aren't judged", sh_core(sh_edit(
    " pick=1 qlen=2 engine=0 source=0 ms=-1.00 track_ms=-1.00 hits=- status=1 aborted=1",
    " pick=1 qlen=2 engine=0 source=0 ms=901.00 track_ms=900.00 hits=700 status=0 aborted=0")), "pass")
check("search host core: a launch whose setting isn't the pinned engine fails", sh_core(pf_field("trial_begin", "engine", "1")),
      "fail: " + SH_RAN)
check("search host core: and says so", sh_core_evidence(SH_RAN, pf_field("trial_begin", "engine", "1")),
      ["engine 1, not core as pinned"])
check("search host core: an own launch pinned own, on the core's lines, is held to 30 ms",
      sh_core(lambda f: (pf_field("trial_begin", "engine_pinned", "1")(f), pf_field("trial_begin", "engine", "1")(f))),
      "fail: " + SH_LOCAL)
check("search host core: an engine pinned that is neither fails, Local judged as own",
      sh_core(pf_field("trial_begin", "engine_pinned", "2")), "fail: %s; %s" % (SH_RAN, SH_LOCAL))
check("search host core: Local's one storm task is a run", sh_core_evidence(SH_STORM),
      ["901 tasks; each ended once; Fake B sent 299 late pages, none taken"])
check("search host core: Local running none in the storm fails", sh_core_evidence(SH_STORM, pf_field(
    "search_host_storm", "tasks", "0", "source=Local ")), ["Local ran no search"])
check("search host core: no cancelled search to time", report.search_host_abort_text(
    report.verdict_launch(os.path.join(FIXTURES, SH_CORE))), "no cancelled Local search ended in the storm")
with tempfile.TemporaryDirectory() as folder:
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-host-report", sh_copy(folder, None, SH_CORE)],
                          stdout=subprocess.PIPE, text=True)
    check("search host core: the report exits 0", done.returncode, 0)
    check_true("search host core: and names the engine", "The engine pinned: core." in done.stdout)
    check_true("search host core: and the core's row", "| %s | pass |" % SH_LOCAL_CORE in done.stdout)
    check_true("search host core: and Local's grouping", "Local's albums and artists: grouped in p50 1800" in done.stdout)
    check_true("search host core: the local step's longest pass located, Local's longest delivery beside it",
               "| local | 6.80 | 812.4 | 120 | 950 | 812.6 | 2 |" in done.stdout)
    check_true("search host core: a line from before U3-1 P2 has dashes", "| warm | " in done.stdout and
               any(line.startswith("| warm |") and line.count("| - |") >= 1 for line in done.stdout.splitlines()))
# U3-1 P2: Local's albums and artists, grouped between its track page and its on_done, reported, not judged.
check("search host core: Local's grouping", report.search_host_group_text(
    report.verdict_launch(os.path.join(FIXTURES, SH_CORE))),
      "grouped in p50 1800, p95 2400, max 2400 us over 2 keys; on_done p95 640.00 ms against the track page's 590.00 ms "
      "(reported, not judged)")
check("search host: none from before U3-1 P2", report.search_host_group_text(
    report.verdict_launch(os.path.join(FIXTURES, SH_OK))),
      "no grouping recorded (a probe from before U3-1 P2, or no key with hits)")
check("search host core: a slow grouping doesn't fail", sh_core(pf_field("search_host_key", "group_us", "900000",
                                                                         " pick=1 qlen=3 ")), "pass")

# U1's exit row "# search_idle enumerated=0 on every classic launch": a launch with no search_host trial is flagged when its
# quit says unified search ran; the search_host launch itself never is.
with tempfile.TemporaryDirectory() as folder:
    copied = os.path.join(folder, FL_OK)
    shutil.copytree(os.path.join(FIXTURES, FL_OK), copied)
    idle = lambda text: edit_file("events-1.tsv", lambda lines: lines + ["# search_idle\t31700000000\t" + text])
    check("search idle: no line says nothing", report.search_idle_flags([report.verdict_launch(copied)]), [])
    idle("enumerated=0 providers=0 builds=0 engine=0")(copied)
    check("search idle: classic quiet", report.search_idle_flags([report.verdict_launch(copied)]), [])
    idle("enumerated=1 providers=1 builds=0 engine=0")(copied)
    check("search idle: the host listed providers in a classic launch",
          report.search_idle_flags(report.load_launches(folder, "fieldsok")[0]),
          ["unified search ran in fields r1 app with no jl_search: enumerated=1 builds=0"])
    idle("enumerated=0 providers=0 builds=2 engine=1")(copied)
    check("search idle: or Local built a corpus", report.search_idle_flags([report.verdict_launch(copied)])[-1].endswith(
        "enumerated=0 builds=2"), True)
host = report.verdict_launch(os.path.join(FIXTURES, SH_OK))
check("search idle: the search host launch ran it on purpose", report.search_idle_flags([host]), [])

with tempfile.TemporaryDirectory() as folder:
    copied = sh_copy(folder)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-host-verdict", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search host: the command prints pass", (done.returncode, done.stdout), (0, "pass\n"))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-host-report", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search host: the report exits 0", done.returncode, 0)
    check_true("search host: its table has every check", all("| %s | pass |" % what in done.stdout for what in
                                                              (SH_RAN, SH_STORM, SH_HANG, SH_THROW, SH_FLOOD, SH_LOCAL)))
    check_true("search host: and every step's main pass", all("| %s |" % step in done.stdout
                                                              for step in report.SEARCH_HOST_STEPS))
    pf_field("search_host_flood", "changed", "3")(copied)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-host-verdict", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search host: a fail exits 2", (done.returncode, done.stdout), (2, "fail: " + SH_FLOOD + "\n"))
    launches_here, _ = report.load_launches(folder, "hostok")
    check("search host: the label report says so", report.search_host_lines(launches_here)[-2],
          "- search_host r1 app: FAIL: " + SH_FLOOD + ".")

# U3-1 P6: a launch with Local's split pinned (--split-local): hostok as the split writes it, Local two sources, Library
# (source 0) and Elsewhere (source 1), each key's line for each. Each source's keys are judged alone.
SH_LOCAL_LIBRARY = SH_LOCAL + ", Library (source 0)"
SH_LOCAL_ELSEWHERE = SH_LOCAL + ", Elsewhere (source 1)"


def sh_split(lines):
    out = []
    for line in lines:
        if line.startswith("# trial_begin\t"):
            line = line.replace(" playlists=", " split=1 split_pinned=1 playlists=")
        elif line.startswith("# search_host_enum\t"):
            line = line.replace("sources=4 order=Local,Fake_A", "sources=5 order=Local,Local,Fake_A") + " locals=2"
        elif line.startswith("# search_host_key\t"):
            out.append(line + " source=0")
            line += " source=1"
        out.append(line)
    return out


SH_SPLIT = edit_file("events-1.tsv", sh_split)
check("search host split: passes", sh_case(SH_SPLIT), "pass")
with tempfile.TemporaryDirectory() as folder:
    checked = report.search_host_checks(report.verdict_launch(sh_copy(folder, SH_SPLIT)))
check("search host split: a Local check a source", [what for what, _, _ in checked],
      [SH_RAN, SH_STORM, SH_HANG, SH_THROW, SH_FLOOD, SH_LOCAL_LIBRARY, SH_LOCAL_ELSEWHERE])
check("search host split: the run says so", sh_evidence(SH_RAN, SH_SPLIT),
      ["ended ok; sources Local,Local,Fake_A,Fake_B,Fake_C; engine own; Local split into Library and Elsewhere"])
check("search host split: each source's keys alone", sh_evidence(SH_LOCAL_ELSEWHERE, SH_SPLIT),
      ["p95 7.10 ms over 6 keys (0 aborted, 0 debounced) at 80240 tracks, 8.85 ms scaled to 100k; last keys' p95 4.30 ms"])
SH_SPLIT_SLOW = lambda f: (SH_SPLIT(f), sh_edit(" qlen=2 engine=1 ms=5.20 hits=700 status=0 aborted=0 source=1",
                                                " qlen=2 engine=1 ms=45.00 hits=700 status=0 aborted=0 source=1")(f))
check("search host split: a slow Elsewhere fails it alone", sh_case(SH_SPLIT_SLOW), "fail: " + SH_LOCAL_ELSEWHERE)
check("search host split: Library's keys pass", sh_evidence(SH_LOCAL_LIBRARY, SH_SPLIT_SLOW),
      ["p95 7.10 ms over 6 keys (0 aborted, 0 debounced) at 80240 tracks, 8.85 ms scaled to 100k; last keys' p95 4.30 ms"])
check("search host split: no Elsewhere lines fail it", sh_case(lambda f: (SH_SPLIT(f), pf_drop(" source=1")(f))),
      "fail: " + SH_LOCAL_ELSEWHERE)
check("search host split: read as 0 fails the run", sh_case(lambda f: (SH_SPLIT(f), pf_field("trial_begin", "split", "0")(f))),
      "fail: " + SH_RAN)
check("search host split: and says so", sh_evidence(SH_RAN, lambda f: (SH_SPLIT(f), pf_field("trial_begin", "split", "0")(f))),
      ["split pinned, but read 0 with 2 Local sources"])
check("search host split: one Local source fails the run",
      sh_case(lambda f: (SH_SPLIT(f), pf_field("search_host_enum", "locals", "1")(f))), "fail: " + SH_RAN)
check("search host: a launch not split that read 1 fails",
      sh_case(pf_field("trial_begin", "f10k", "1 split=1")), "fail: " + SH_RAN)
# U3-1 P6 review: the plan pins the split and the probe can't (a build from before P6 refuses the key and runs Local as
# one source, echoing nothing): the plan's word holds, so the launch fails rather than passing as an unsplit one, as
# run20's u31p6-flowp5ab split launch did on the P5 build. The flow's cases below use these too.
def split_plan(folder):
    path = os.path.join(folder, "plan.json")
    with open(path, encoding="utf-8") as f:
        plan = json.load(f)
    plan["trials"][0]["split_local"] = 1
    plan.setdefault("pin_settings", {})["search_split_local"] = 1
    with open(path, "w", encoding="utf-8") as f:
        json.dump(plan, f)


def split_refused(lines):
    out = []
    for line in lines:
        if line.startswith("# trial_begin\t") and not any(l.startswith("# pin_error\t") for l in out):
            out.append("# pin_error\t2005000000\treason=unknown_key key=search_split_local")
        out.append(line)
    return out


SH_SPLIT_REFUSED = lambda f: (split_plan(f), edit_file("events-1.tsv", split_refused)(f))
check("search host split: a split plan on a probe that refused the pin fails", sh_case(SH_SPLIT_REFUSED),
      "fail: %s; %s; %s" % (SH_RAN, SH_LOCAL_LIBRARY, SH_LOCAL_ELSEWHERE))
check("search host split: and says why", sh_evidence(SH_RAN, SH_SPLIT_REFUSED),
      ["the probe refused the split's pin; split pinned, but read - with - Local sources"])
check("search host: one with split=0 locals=1 passes",
      sh_case(lambda f: (pf_field("trial_begin", "f10k", "1 split=0 split_pinned=-")(f),
                         edit_file("events-1.tsv", lambda lines: [l + " locals=1" if l.startswith("# search_host_enum\t")
                                                                  else l for l in lines])(f))), "pass")

# The search flow trial (U2-1): flowok (mode 1) and flowoff (mode 0) pass; each failing case is a copy with one thing broken.
SF_OK = "flowok.search_flow.r1.app.a1"
SF_OFF = "flowoff.search_flow.r1.app.a1"
SF_RAN = "The trial ran: the element, its Browser panel, the plan's mode"
SF_TYPING = "Typed keys: the strip's count is the index's hits, nothing written"
SF_GROUPS = "Album and artist counts: the index's within Local's 2,000-hit window, \"+\" past it"
SF_PROMPT = "Return with Browsing off shows the prompt and writes nothing"
SF_TURN_ON = "Turn On Browsing writes the switch alone; the Browser appears and the Return shows"
SF_FIRST_PLAY = "The first Play makes Now Playing (recorded, nothing plays)"
SF_SHOW = "Return shows the hits in the Browser and focuses it"
SF_UNDO = "Cmd+Z goes back one Show, Cmd+Shift+Z forward"
SF_EMPTY = "Empty Return leaves the Browser as it was"
SF_FORK = "Return in the Browser forks into Now Playing (recorded, nothing plays)"
SF_DRAG = "A drag from the Browser carries its rows' entities in order"
SF_FIND = "Cmd+F finds in the Browser panel, Esc selects the match; Cmd+Shift+F goes to the field"
SF_DRAW = "Return to the first grouped draw: p95 < 100 ms near 10k hits, warm"
SF_SECTIONS = ("Sections while typing: shown at every settled pick, over an embedded Browser, rows as the index's, none "
               "waiting, each pass's CPU and waits < 16 ms and wall < 33 ms (S41), the pill's facts kept")
SF_FOCUS = "Cover follows focus: Down, Up and Esc keep it; the Browser's focus uncovers"
SF_UNCOVER = "Return uncovers: every Show and a no-match Return"
SF_GLASS = "Glass shot: Glass off for the light and dark shots, on for the Glass shot, which differs from the dark one"
SF_VERBS = ("Row verbs: Return and Shift+Return play a track's rows from it, Option+Return shows them, an album's and an "
            "artist's Return shows its tracks, Q queues, Show all shows every hit")
SF_VERB_OFF = "Row verb with Browsing off shows the prompt and writes nothing"
SF_STRIP = "Field and strip drawn in every shot: the typed text in the field, the strip's line, nothing over them"
SF_ROW_DRAG = "A result-row drag: a track row's one item, Local's entity and its file, Copy; no album drag"
SF_BACK = ("Back to the results: Backspace in the Browser brings a held Show's results back, the Browser as it was, and the same "
           "Return then writes nothing")
SF_LINKS = ("Album and artist links in the Browser: a hover only over the text and not under the results, a click's one Show past "
            "the double-click interval, and none after a double-click, a key, an edit, a Cmd-click or a drag")
SF_PLAIN_LINKS = ("Album and artist links in a plain panel: an artist's or an album's Show into the Browser with the panel's "
                  "playlist kept, no link in a heading, a drag and a double-click as on the row's other text, in List and Rows")
SF_SHELL_LINKS = ("A link from the shell's Playlist page brings up the Browser page with its Show, also when the Browser holds it, "
                  "and nothing when no track has the key")
SF_SPLIT_LINK = "With Local split a navigation shows the album's or artist's tracks from both Library and Elsewhere"


def sf_copy(folder, change=None, name=SF_OK):
    copied = os.path.join(folder, name)
    shutil.copytree(os.path.join(FIXTURES, name), copied)
    if change:
        change(copied)
    return copied


def sf_case(change=None, name=SF_OK):
    with tempfile.TemporaryDirectory() as folder:
        return report.search_flow_verdict(sf_copy(folder, change, name))


def sf_evidence(what, change=None, name=SF_OK):
    with tempfile.TemporaryDirectory() as folder:
        launch = report.verdict_launch(sf_copy(folder, change, name))
        return [evidence for check_what, _, evidence in report.search_flow_checks(launch) if check_what == what]


def sf_events(edit):
    return edit_file("events-1.tsv", edit)


check("search flow: flowok passes", sf_case(), "pass")
check("search flow: flowoff passes", sf_case(name=SF_OFF), "pass")
with tempfile.TemporaryDirectory() as folder:
    checked = report.search_flow_checks(report.verdict_launch(sf_copy(folder)))
    checked_off = report.search_flow_checks(report.verdict_launch(sf_copy(folder, name=SF_OFF)))
check("search flow: mode 1's checks", [what for what, _, _ in checked],
      [SF_RAN, SF_TYPING, SF_GROUPS, SF_SECTIONS, SF_GLASS, SF_STRIP, SF_FOCUS, SF_SHOW, SF_UNCOVER, SF_UNDO, SF_VERBS,
       SF_ROW_DRAG, SF_BACK, SF_LINKS, SF_EMPTY, SF_FORK, SF_DRAG, SF_FIND, SF_DRAW])
check("search flow: mode 0's checks", [what for what, _, _ in checked_off],
      [SF_RAN, SF_TYPING, SF_GROUPS, SF_VERB_OFF, SF_PROMPT, SF_TURN_ON, SF_FIRST_PLAY])
check("search flow: the turn-on's evidence", sf_evidence(SF_TURN_ON, name=SF_OFF),
      ["writes 4: the switch 1, the router's owner keys 2, view state 1, others 0 (the switch alone: yes); the switch - -> 1, the old key "
       "1 -> 1; the Browser made at the click, 40 tracks; Now Playing not yet; playlists 4 -> 5"])
check("search flow: the first Play's", sf_evidence(SF_FIRST_PLAY, name=SF_OFF),
      ["Now Playing made by it, 40 tracks, start nowplaying:3, playing 0"])
check("search flow: another write at the click fails",
      sf_case(pf_field("search_flow_step", "ok", "0", "step=turn_on"), SF_OFF), "fail: " + SF_TURN_ON)
check("search flow: and says so",
      sf_evidence(SF_TURN_ON, pf_field("search_flow_step", "only_switch", "0", "step=turn_on"), SF_OFF),
      ["writes 4: the switch 1, the router's owner keys 2, view state 1, others 0 (the switch alone: NO); the switch - -> 1, the old key "
       "1 -> 1; the Browser made at the click, 40 tracks; Now Playing not yet; playlists 4 -> 5"])
check("search flow: no turn-on step fails",
      sf_case(sf_events(lambda lines: [l for l in lines if "step=turn_on" not in l]), SF_OFF), "fail: " + SF_TURN_ON)
check("search flow: a Now Playing there before the first Play fails",
      sf_case(pf_field("search_flow_step", "np_made", "0", "step=fork"), SF_OFF), "fail: " + SF_FIRST_PLAY)
check("search flow: and says so",
      sf_evidence(SF_FIRST_PLAY, pf_field("search_flow_step", "np_made", "0", "step=fork"), SF_OFF),
      ["Now Playing NOT made by it, 40 tracks, start nowplaying:3, playing 0"])
check("search flow: the run's evidence", sf_evidence(SF_RAN), ["ended ok; embedded Browser; mode 1, engine own"])
check("search flow: the draw's evidence: the old list's draw before the flush isn't the Show's", sf_evidence(SF_DRAW),
      ["p95 60.0 ms over 10 Shows at 9,800 and 10,200 hits"])
check("search flow: a trial that ended in an error fails", sf_case(pf_field("trial_end", "status", "error")),
      "fail: " + SF_RAN)
check("search flow: no element fails", sf_case(pf_field("trial_begin", "element", "0")), "fail: " + SF_RAN)
check("search flow: no Browser panel fails", sf_case(pf_field("trial_begin", "browser_panel", "0")), "fail: " + SF_RAN)
check("search flow: the split layout says so", sf_evidence(SF_RAN, pf_field("trial_begin", "embedded", "0")),
      ["ended ok; jl_browser=none beside a Browser panel; mode 1, engine own"])


def sf_key_off(folder):
    pf_field("search_flow_key", "match", "0", "pick=2 ")(folder)
    pf_field("search_flow_key", "strip", "499", "pick=2 ")(folder)
    pf_field("search_flow_step", "ok", "0", "step=typing")(folder)
    pf_field("search_flow_step", "keys_matched", "7", "step=typing")(folder)


check("search flow: a strip count off the index's fails", sf_case(sf_key_off), "fail: " + SF_TYPING)
check("search flow: and names the first", sf_evidence(SF_TYPING, sf_key_off),
      ["7 of 8 picks the same as the index; playlists kept, Browser kept, undo kept, active kept; first off: pick 2 strip "
       "499, index 502"])
check("search flow: typing that wrote fails", sf_case(pf_field("search_flow_step", "ok", "0", "step=typing")),
      "fail: " + SF_TYPING)
check("search flow: the typing leaves out the window pick", sf_evidence(SF_TYPING, lambda f: (
    pf_field("search_flow_key", "match", "0", "pick=-1 ")(f), pf_field("search_flow_key", "strip", "59999", "pick=-1 ")(f))),
      ["8 of 8 picks the same as the index; playlists kept, Browser kept, undo kept, active kept"])

# U3-1 P2 (M8): the album and artist counts. flowok's picks are within the window with the index's counts; its window pick
# is past it, both counts with "+".
check("search flow: the album and artist counts' evidence", sf_evidence(SF_GROUPS),
      ["8 keys within the window the index's, 1 past it with \"+\" (60,000 hits: strip 10+ albums, 10+ artists; the "
       "index's 5200 and 2100 over every hit)"])
check("search flow: and mode 0's", sf_evidence(SF_GROUPS, name=SF_OFF),
      ["8 keys within the window the index's, 1 past it with \"+\" (60,000 hits: strip 10+ albums, 10+ artists; the "
       "index's 5200 and 2100 over every hit)"])
check("search flow: an album count off the index's fails", sf_case(pf_field("search_flow_key", "albums", "4", "pick=2 ")),
      "fail: " + SF_GROUPS)
check("search flow: and names the first", sf_evidence(SF_GROUPS, pf_field("search_flow_key", "albums", "4", "pick=2 ")),
      ["1 of 9 keys off; first: pick 2, 502 hits: strip 4 albums, 2 artists; index 3, 2"])
check("search flow: a \"+\" within the window fails", sf_case(pf_field("search_flow_key", "artists_plus", "1", "pick=5 ")),
      "fail: " + SF_GROUPS)
check("search flow: a \"+\" missing past it fails", sf_case(pf_field("search_flow_key", "albums_plus", "0", "pick=-1 ")),
      "fail: " + SF_GROUPS)
check("search flow: and says it's the window pick's", sf_evidence(SF_GROUPS, pf_field("search_flow_key", "albums_plus", "0",
                                                                                      "pick=-1 ")),
      ["1 of 9 keys off; first: the window pick, 60,000 hits: strip 10 albums, 10+ artists; index 5200, 2100"])
check("search flow: no \"+\" needed on a zero count past it", sf_case(lambda f: (
    pf_field("search_flow_key", "artists", "0", "pick=-1 ")(f), pf_field("search_flow_key", "artists_plus", "0", "pick=-1 ")(f))),
      "pass")
def sf_no_counts(lines):
    out = []
    for line in lines:
        if line.startswith("# search_flow_key\t"):
            for field in ("albums", "artists", "ref_albums", "ref_artists"):
                line = " ".join(field + "=0" if word.startswith(field + "=") else word for word in line.split(" "))
            line = line.replace("albums_plus=1", "albums_plus=0").replace("artists_plus=1", "artists_plus=0")
        out.append(line)
    return out


check("search flow: zero albums and artists everywhere fails: the script read nothing", sf_evidence(SF_GROUPS, sf_events(
    sf_no_counts)), ["no key counted an album and an artist (Local's script read nothing?)"])

check("search flow: no key past the window fails", sf_evidence(SF_GROUPS, sf_events(
    lambda lines: [l for l in lines if "pick=-1 " not in l])), ["no key over the window"])
check("search flow: a count the strip didn't show fails", sf_case(pf_field("search_flow_key", "albums", "-", "pick=0 ")),
      "fail: " + SF_GROUPS)
check("search flow: an unsettled key isn't judged here", sf_evidence(SF_GROUPS, lambda f: (
    pf_field("search_flow_key", "settled", "0", "pick=2 ")(f), pf_field("search_flow_key", "albums", "4", "pick=2 ")(f))),
      ["7 keys within the window the index's, 1 past it with \"+\" (60,000 hits: strip 10+ albums, 10+ artists; the "
       "index's 5200 and 2100 over every hit)"])
check("search flow: a key the reference can't count isn't either", sf_evidence(SF_GROUPS, lambda f: (
    pf_field("search_flow_key", "ref", "-", "pick=2 ")(f), pf_field("search_flow_key", "albums", "4", "pick=2 ")(f))),
      ["7 keys within the window the index's, 1 past it with \"+\" (60,000 hits: strip 10+ albums, 10+ artists; the "
       "index's 5200 and 2100 over every hit)"])


def sf_before_p2(lines):
    out = []
    for line in lines:
        if line.startswith("# search_flow_key\t"):
            line = line.split(" window=")[0]
        out.append(line)
    return out


check("search flow: a launch from before U3-1 P2 fails the counts", sf_evidence(SF_GROUPS, sf_events(sf_before_p2)),
      ["no album and artist counts (a probe from before U3-1 P2)"])


def sf_show_off(folder):
    pf_field("search_flow_show", "ok", "0", "show=5 ")(folder)
    pf_field("search_flow_show", "label_ok", "0", "show=5 ")(folder)
    pf_field("search_flow_step", "ok", "0", "step=show")(folder)
    pf_field("search_flow_step", "shows_ok", "13", "step=show")(folder)


check("search flow: a Show with the wrong label fails", sf_case(sf_show_off), "fail: " + SF_SHOW)
check("search flow: and says which", sf_evidence(SF_SHOW, sf_show_off),
      ["13 of 14 Shows: the Browser holds the hits as a search with its label; show 5: label_ok (hits 9800, count 9800)"])


def sf_show_split(folder):
    pf_field("search_flow_show", "ok", "0", "show=5 ")(folder)
    pf_field("search_flow_show", "embedded", "0", "show=5 ")(folder)
    pf_field("search_flow_show", "focus", "0", "show=5 ")(folder)
    pf_field("search_flow_show", "count_ok", "0", "show=5 ")(folder)
    pf_field("search_flow_step", "ok", "0", "step=show")(folder)


check("search flow: with no embedded Browser, focus isn't a reason", sf_evidence(SF_SHOW, sf_show_split)[0].endswith(
    "show 5: count_ok (hits 9800, count 9800)"), True)
check("search flow: Cmd+Z that doesn't go back fails", sf_case(pf_field("search_flow_step", "ok", "0", "step=undo")),
      "fail: " + SF_UNDO)
check("search flow: an empty Return that wrote fails", sf_case(pf_field("search_flow_step", "ok", "0", "step=empty")),
      "fail: " + SF_EMPTY)
check("search flow: a fork not recorded fails", sf_case(pf_field("search_flow_step", "ok", "0", "step=fork")),
      "fail: " + SF_FORK)
check("search flow: a drag out of order fails", sf_case(pf_field("search_flow_step", "ok", "0", "step=drag")),
      "fail: " + SF_DRAG)
check("search flow: a missing step fails", sf_case(pf_drop("step=drag")), "fail: " + SF_DRAG)
# H4 (design S37): the find step.
check("search flow: the find's evidence", sf_evidence(SF_FIND),
      ["61000 of 61000 Browser tracks found (every one expected: own engine, plain words); steps, Esc and Cmd+Shift+F as "
       "expected"])
SF_FIND_OFF = edit_file("events-1.tsv", lambda lines: [
    l.replace("step=find ok=1", "step=find ok=0").replace("count_ok=1", "count_ok=0").replace("host_focus=1", "host_focus=0")
    if "step=find" in l else l for l in lines])
check("search flow: a find that missed tracks fails", sf_case(SF_FIND_OFF), "fail: " + SF_FIND)
check("search flow: and says what", sf_evidence(SF_FIND, SF_FIND_OFF),
      ["61000 of 61000 Browser tracks found (every one expected: own engine, plain words); failed: count, host focus"])
check("search flow: a missing find step fails", sf_case(pf_drop("step=find")), "fail: " + SF_FIND)
check("search flow: a find with no Browser says why",
      sf_evidence(SF_FIND, pf_field("search_flow_step", "ok", "0 why=no_browser", "step=find")), ["no_browser"])
check("search flow: no flush after a Return: no grouped draw, so it fails", sf_case(pf_drop("\th_added\t")),
      "fail: " + SF_DRAW)
check("search flow: and says so", sf_evidence(SF_DRAW, pf_drop("\th_added\t")),
      ["p95 - ms over 10 Shows at 9,800 and 10,200 hits; 10 with no grouped draw"])


def sf_slow(folder):
    # The warm pair's grouped draws 60 ms after the Return become 160 ms: every draw_e/r1..r3 at t+60 ms moves 100 ms on.
    def edit(lines):
        returns = [int(l.split("\t")[1]) for l in lines if l.startswith("# search_flow_return\t") and " pair=1 warm=1 " in l]
        targets = {t + 60000000 for t in returns}
        out = []
        for line in lines:
            parts = line.split("\t")
            if not line.startswith("#") and len(parts) == 6 and parts[0].isdigit():
                t = int(parts[0])
                if t in targets or t + 2000000 in targets:
                    parts[0] = str(t + 100000000)
                    line = "\t".join(parts)
            out.append(line)
        return out
    edit_file("events-1.tsv", edit)(folder)


check("search flow: a slow grouped draw fails", sf_case(sf_slow), "fail: " + SF_DRAW)
check("search flow: Browsing off with no prompt fails",
      sf_case(pf_field("search_flow_step", "ok", "0", "step=prompt"), SF_OFF), "fail: " + SF_PROMPT)
check("search flow: and says what was missing",
      sf_evidence(SF_PROMPT, pf_field("search_flow_step", "notice", "0", "step=prompt"), SF_OFF),
      ["prompt MISSING, its buttons shown, resolving no; playlists kept, Browser kept"])
check("search flow: and so with no buttons",
      sf_evidence(SF_PROMPT, pf_field("search_flow_step", "buttons", "0", "step=prompt"), SF_OFF),
      ["prompt shown, its buttons MISSING, resolving no; playlists kept, Browser kept"])
# U3-1 P3: the result sections at each settled pick, the focus step, and Return uncovering.
check("search flow: the sections' evidence", sf_evidence(SF_SECTIONS),
      ["9 picks shown, covering (alpha 0), 9 with rows the index's; longest pass 9.40 ms; last pick: 4 tracks, 3 albums, 2 "
       "artists, Show all shown"])
check("search flow: a settled pick with nothing shown fails",
      sf_case(pf_field("search_flow_sections", "shown", "0", "pick=3 ")), "fail: " + SF_SECTIONS)
check("search flow: and names it", sf_evidence(SF_SECTIONS, pf_field("search_flow_sections", "shown", "0", "pick=3 ")),
      ["not shown at 1 of 9 (first: pick 3)"])
check("search flow: the Browser drawn under the sections fails",
      sf_evidence(SF_SECTIONS, pf_field("search_flow_sections", "browser_alpha", "1.00", "pick=-1 ")),
      ["not covering at 1 of 9 (first: the window pick)"])
check("search flow: so does the cover not over the Browser",
      sf_case(pf_field("search_flow_sections", "covers", "0", "pick=0 ")), "fail: " + SF_SECTIONS)
check("search flow: with jl_browser=none nothing covers, and passes", sf_evidence(SF_SECTIONS, lambda f: (
    pf_field("trial_begin", "embedded", "0")(f),
    sf_events(lambda lines: [l.replace("covers=1 browser_alpha=0.00", "covers=0 browser_alpha=-1.00") for l in lines])(f))),
      ["9 picks shown, nothing covered, 9 with rows the index's; longest pass 9.40 ms; last pick: 4 tracks, 3 albums, 2 "
       "artists, Show all shown"])
check("search flow: and a cover there fails",
      sf_evidence(SF_SECTIONS, lambda f: (pf_field("trial_begin", "embedded", "0")(f),
                                          sf_events(lambda lines: [l.replace("covers=1 browser_alpha=0.00",
                                                                             "covers=0 browser_alpha=-1.00") for l in lines])(f),
                                          pf_field("search_flow_sections", "covers", "1", "pick=5 ")(f))),
      ["covering with no embedded Browser at 1 of 9 (first: pick 5)"])
check("search flow: rows off the index's fail",
      sf_evidence(SF_SECTIONS, pf_field("search_flow_sections", "rows_ok", "0", "pick=6 ")), ["rows off at 1 of 9 (first: pick 6)"])
check("search flow: placeholders left after the settle fail",
      sf_evidence(SF_SECTIONS, pf_field("search_flow_sections", "placeholders", "3", "pick=7 ")),
      ["placeholders left at 1 of 9 (first: pick 7)"])
check("search flow: the pill's facts changed under the cover fail",
      sf_evidence(SF_SECTIONS, pf_field("search_flow_sections", "pill_same", "0", "pick=1 ")),
      ["the pill's facts changed at 1 of 9 (first: pick 1)"])
check("search flow: a pass of 16 ms or more fails",
      sf_evidence(SF_SECTIONS, pf_field("search_flow_sections", "busy_max_ms", "16.00", "pick=4 ")),
      ["a pass of 16.00 ms (pick 4)"])
# U3-1 P6 review: a sections line with the longest pass's attribution (CPU time, the element's refreshes, Local's
# deliveries, the typing): the evidence names it, pass or fail, and the report has a table of it.
SF_BUSY = (" busy_at_ms=640.0 busy_key=5 busy_keys=1 busy_cpu_ms=12.10 busy_refreshes=2 busy_refresh_ms=3.20 "
           "busy_deliver_ms=1.10 busy_type_ms=2.40 cpu_max_ms=12.30")
SF_BUSY_LINE = edit_file("events-1.tsv", lambda lines: [
    l.replace("busy_max_ms=6.50 passes=", "busy_max_ms=20.98 passes=") + SF_BUSY
    if l.startswith("# search_flow_sections\t") and "pick=4 " in l else l for l in lines])
check("search flow: a long pass's attribution in the evidence", sf_evidence(SF_SECTIONS, SF_BUSY_LINE),
      ["a pass of 20.98 ms (pick 4: at 640.0 ms after 5 keys, CPU 12.10 ms, 2 refreshes 3.20 ms, Local's deliveries 1.10 "
       "ms, 1 keys typed 2.40 ms; the pick's most CPU in a pass 12.30 ms)"])
check("search flow: and in a pass's", sf_evidence(SF_SECTIONS, edit_file("events-1.tsv", lambda lines: [
    l + SF_BUSY if l.startswith("# search_flow_sections\t") and "pick=-1 " in l else l for l in lines])),
      ["9 picks shown, covering (alpha 0), 9 with rows the index's; longest pass 9.40 ms: at 640.0 ms after 5 keys, CPU "
       "12.10 ms, 2 refreshes 3.20 ms, Local's deliveries 1.10 ms, 1 keys typed 2.40 ms; the pick's most CPU in a pass "
       "12.30 ms; last pick: 4 tracks, 3 albums, 2 artists, Show all shown"])
with tempfile.TemporaryDirectory() as folder:
    copied = sf_copy(folder, SF_BUSY_LINE)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-report", copied], stdout=subprocess.PIPE,
                          text=True)
    check_true("search flow: the report's attribution table, a row a pick",
               "| 4 | 20.98 | 640.0 | 5 | 12.10 | 2 | 3.20 | 1.10 | 1 | 2.40 | 12.30 |" in done.stdout and
               "| 3 | 6.40 | - | - | - | - | - | - | - | - | - |" in done.stdout)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-report", sf_copy(folder + "/old")],
                          stdout=subprocess.PIPE, text=True)
    check_true("search flow: none for lines from before", "| Pick | Longest pass ms | At ms |" not in done.stdout)
# U3-2 P1 (design S41): sections lines with the judged pass's fields. Each pick's longest pass gets its CPU off ms under
# its wall time, the probe's own 0.20 ms and no waits, so its judged time is the CPU less 0.20; sf_p1 then sets fields
# on one pick's line. From P1b the judged pass's blocked time, lock calls, gate waits and page-ins, and the pick's most
# judged time without page-in stalls (here the judged time: no page-ins); p1b=False gives a line from P1's build.
def sf_p1_fields(wall, off=1.5, p1b=True):
    cpu = max(0.0, wall - off)
    judged = max(0.0, cpu - 0.2)
    p1b_fields = ("judged_blocked_ms=0.00 judged_lock_calls=3 judged_gate_waits=0 judged_pageins=0 unpaged_max_ms=%.2f "
                  % judged) if p1b else ""
    return (" busy_at_ms=100.0 busy_key=2 busy_keys=1 busy_cpu_ms=%.2f busy_refreshes=1 busy_refresh_ms=1.00 "
            "busy_deliver_ms=0.05 busy_type_ms=2.00 cpu_max_ms=%.2f busy_probe_ms=0.20 busy_blocked_ms=0.00 "
            "busy_probe_blocked_ms=0.00 busy_samples=6 busy_lock_calls=3 busy_lock_ms=0.02 busy_lock_wait_ms=0.00 "
            "busy_gate_waits=0 busy_host_ms=0.30 busy_local_ms=0.40 busy_cover_ms=0.00 busy_pageins=0 busy_ref=0 "
            "judged_max_ms=%.2f judged_wall_ms=%.2f judged_at_ms=100.0 judged_cpu_ms=%.2f judged_probe_ms=0.20 "
            "judged_wait_ms=0.00 %sdraw_max_ms=1.50 load1=2.10 sampler=1" % (cpu, cpu, judged, wall, cpu, p1b_fields))


def sf_p1_lines(lines, off=1.5, p1b=True):
    return [line + sf_p1_fields(float(re.search(r"busy_max_ms=([0-9.]+)", line).group(1)), off, p1b)
            if line.startswith("# search_flow_sections\t") else line for line in lines]


SF_P1 = sf_events(sf_p1_lines)
SF_P1_ONLY = sf_events(lambda lines: sf_p1_lines(lines, p1b=False))  # a line from P1's build, before P1b


def sf_p1(pick, base=SF_P1, **fields):
    """base (SF_P1), then on pick's line (-1: the window pick) each field set. A judged time set alone sets the time
    without page-in stalls to it too, as a pass with no page-ins has."""
    if "judged_max_ms" in fields and "unpaged_max_ms" not in fields and base is SF_P1:
        fields["unpaged_max_ms"] = fields["judged_max_ms"]

    def change(folder):
        base(folder)
        for field, value in fields.items():
            pf_field("search_flow_sections", field, value, "pick=%d " % pick)(folder)
    return change


# run22's two failures under the rule: pick 3's 16.12 ms with 12.48 of CPU and no waits; the window pick's 17.07 ms with
# 3.81 of CPU, preempted (passes) or 13 ms of it blocked (fails).
SF_RUN22_PICK3 = sf_p1(3, busy_max_ms="16.12", busy_cpu_ms="12.48", cpu_max_ms="12.48", judged_max_ms="12.28",
                       judged_wall_ms="16.12", judged_cpu_ms="12.48")
SF_RUN22_WINDOW = dict(busy_max_ms="17.07", busy_cpu_ms="3.81", judged_max_ms="3.61", judged_wall_ms="17.07",
                       judged_cpu_ms="3.81")
SF_P1_BUSY = ("at 100.0 ms after 2 keys, CPU 7.90 ms, 1 refreshes 1.00 ms, Local's deliveries 0.05 ms, 1 keys typed 2.00 "
              "ms; the pick's most CPU in a pass 7.90 ms, the probe's own 0.20 ms, blocked 0.00 ms (the probe's 0.00, 6 "
              "samples), 3 lock calls 0.02 ms with 0.00 off the CPU (0 gate waits), host 0.30 ms, Local 0.40 ms, cover 0.00 "
              "ms, 0 page-ins, a trial worker idle; draw after a pass at most 1.50 ms; load 2.10")
check("search flow: P1's lines pass, the evidence names the judged pass and the median", sf_evidence(SF_SECTIONS, SF_P1),
      ["9 picks shown, covering (alpha 0), 9 with rows the index's; longest pass 9.40 ms: " + SF_P1_BUSY + "; most CPU and "
       "waits in a pass 7.70 ms (the window pick: wall 9.40 ms at 100.0 ms, CPU 7.90 ms, the probe's own 0.20 ms, waits "
       "0.00 ms); median off the CPU 1.50 ms; last pick: 4 tracks, 3 albums, 2 artists, Show all shown"])
check("search flow: run22's pick 3, 16.12 ms by the clock with 12.48 of CPU and no waits, passes", sf_case(SF_RUN22_PICK3),
      "pass")
check_true("search flow: and is named as forgiven", "; forgiven, waiting to be scheduled: pick 3 16.12 ms by the clock, "
           "3.64 off the CPU (blocked 0.00, lock waits 0.00, page-ins 0); last pick" in sf_evidence(SF_SECTIONS,
                                                                                                  SF_RUN22_PICK3)[0])
check("search flow: run22's window pick, 17.07 ms with 3.81 of CPU, not blocked, passes",
      sf_case(sf_p1(-1, **SF_RUN22_WINDOW)), "pass")
check("search flow: with 13 ms of it blocked, and no page-ins, it fails",
      sf_evidence(SF_SECTIONS, sf_p1(-1, **dict(SF_RUN22_WINDOW, busy_blocked_ms="13.00", judged_max_ms="16.61",
                                                judged_wait_ms="13.00"))),
      ["a pass of 16.61 ms of CPU and waits (the window pick: wall 17.07 ms at 100.0 ms, CPU 3.81 ms, the probe's own 0.20 "
       "ms, waits 13.00 ms)"])
check("search flow: judged 16.20 fails", sf_case(sf_p1(4, judged_max_ms="16.20")), "fail: " + SF_SECTIONS)
check("search flow: CPU 12 and lock waits 5 (judged 16.80) fail",
      sf_evidence(SF_SECTIONS, sf_p1(5, busy_lock_wait_ms="5.00", judged_max_ms="16.80", judged_wall_ms="17.00",
                                     judged_cpu_ms="12.00", judged_wait_ms="5.00")),
      ["a pass of 16.80 ms of CPU and waits (pick 5: wall 17.00 ms at 100.0 ms, CPU 12.00 ms, the probe's own 0.20 ms, "
       "waits 5.00 ms)"])
check("search flow: CPU 17 of which the probe's own 2 (judged 15) passes",
      sf_case(sf_p1(6, busy_max_ms="18.00", busy_cpu_ms="17.00", busy_probe_ms="2.00", judged_max_ms="15.00",
                    judged_wall_ms="18.00", judged_cpu_ms="17.00", judged_probe_ms="2.00")), "pass")
check("search flow: 33.50 ms by the clock with judged 10 fails the ceiling",
      sf_evidence(SF_SECTIONS, sf_p1(4, busy_max_ms="33.50", busy_cpu_ms="10.20", judged_max_ms="10.00")),
      ["a pass of 33.50 ms by the clock, over 33 (pick 4: at 100.0 ms after 2 keys, CPU 10.20 ms, 1 refreshes 1.00 ms, "
       "Local's deliveries 0.05 ms, 1 keys typed 2.00 ms; the pick's most CPU in a pass 5.00 ms, the probe's own 0.20 ms, "
       "blocked 0.00 ms (the probe's 0.00, 6 samples), 3 lock calls 0.02 ms with 0.00 off the CPU (0 gate waits), host "
       "0.30 ms, Local 0.40 ms, cover 0.00 ms, 0 page-ins, a trial worker idle; draw after a pass at most 1.50 ms; load "
       "2.10)", ])
check("search flow: a median of 4.10 ms off the CPU fails",
      sf_evidence(SF_SECTIONS, sf_events(lambda lines: sf_p1_lines(lines, 4.1))),
      ["the picks' longest passes a median 4.10 ms off the CPU, over 4"])
check("search flow: 3.90 passes", sf_case(sf_events(lambda lines: sf_p1_lines(lines, 3.9))), "pass")
check("search flow: a pick whose sampler missed a read is judged by the clock",
      sf_evidence(SF_SECTIONS, sf_p1(4, sampler="0", busy_max_ms="16.50", busy_cpu_ms="10.00", judged_max_ms="9.80")),
      ["a pass of 16.50 ms with no sampled waits, by the clock (pick 4: at 100.0 ms after 2 keys, CPU 10.00 ms, 1 "
       "refreshes 1.00 ms, Local's deliveries 0.05 ms, 1 keys typed 2.00 ms; the pick's most CPU in a pass 5.00 ms, the "
       "probe's own 0.20 ms, blocked 0.00 ms (the probe's 0.00, 6 samples), 3 lock calls 0.02 ms with 0.00 off the CPU (0 "
       "gate waits), host 0.30 ms, Local 0.40 ms, cover 0.00 ms, 0 page-ins, a trial worker idle; draw after a pass at "
       "most 1.50 ms; load 2.10)"])
check_true("search flow: and passes under 16 ms by the clock, named as such", "; 1 pick judged by the clock (no sampler)" in
           sf_evidence(SF_SECTIONS, sf_p1(4, sampler="0"))[0])
# U3-2 P1b (S41): run23's window pick, the first key after the launch: 20.19 ms by the clock, 3.81 of CPU, 16.61 blocked
# with 4 page-ins, no lock call and no gate wait. Its blocked time is a page-in stall, forgiven on the window pick only.
SF_RUN23_WINDOW = dict(busy_max_ms="20.19", busy_cpu_ms="3.81", cpu_max_ms="3.81", busy_blocked_ms="16.61",
                       busy_lock_calls="0", busy_lock_ms="0.00", busy_pageins="4", judged_max_ms="20.22",
                       judged_wall_ms="20.19", judged_cpu_ms="3.81", judged_wait_ms="16.61", judged_blocked_ms="16.61",
                       judged_lock_calls="0", judged_gate_waits="0", judged_pageins="4", unpaged_max_ms="3.61")
SF_RUN23_STALL = ("; page-in stall forgiven (S41, the window pick): the window pick: a pass of 20.19 ms by the clock, CPU "
                  "3.81 ms, blocked 16.61 ms with 4 page-ins, no lock call or gate wait; the pick's most CPU and waits in a "
                  "pass without it 3.61 ms")
check("search flow P1b: run23's window pick, a page-in stall, passes", sf_case(sf_p1(-1, **SF_RUN23_WINDOW)), "pass")
SF_RUN23_EVIDENCE = sf_evidence(SF_SECTIONS, sf_p1(-1, **SF_RUN23_WINDOW))[0]
check_true("search flow P1b: and is named on its own, not as waiting to be scheduled",
           SF_RUN23_STALL in SF_RUN23_EVIDENCE and "forgiven, waiting to be scheduled" not in SF_RUN23_EVIDENCE)
check("search flow P1b: the same on another pick fails, as before",
      sf_evidence(SF_SECTIONS, sf_p1(3, **SF_RUN23_WINDOW)),
      ["a pass of 20.22 ms of CPU and waits (pick 3: wall 20.19 ms at 100.0 ms, CPU 3.81 ms, the probe's own 0.20 ms, "
       "waits 16.61 ms)"])
SF_RUN23_FAIL = ["a pass of 20.22 ms of CPU and waits (the window pick: wall 20.19 ms at 100.0 ms, CPU 3.81 ms, the "
                 "probe's own 0.20 ms, waits 16.61 ms)"]
check("search flow P1b: with a lock call in the pass it fails",
      sf_evidence(SF_SECTIONS, sf_p1(-1, **dict(SF_RUN23_WINDOW, judged_lock_calls="1"))), SF_RUN23_FAIL)
check("search flow P1b: with a gate wait it fails",
      sf_evidence(SF_SECTIONS, sf_p1(-1, **dict(SF_RUN23_WINDOW, judged_gate_waits="1"))), SF_RUN23_FAIL)
check("search flow P1b: with no page-ins it fails",
      sf_evidence(SF_SECTIONS, sf_p1(-1, **dict(SF_RUN23_WINDOW, judged_pageins="0"))), SF_RUN23_FAIL)
check("search flow P1b: another pass of 16.40 ms without the stall fails",
      sf_evidence(SF_SECTIONS, sf_p1(-1, **dict(SF_RUN23_WINDOW, unpaged_max_ms="16.40"))), SF_RUN23_FAIL)
check("search flow P1b: 15.90 without it passes",
      sf_case(sf_p1(-1, **dict(SF_RUN23_WINDOW, unpaged_max_ms="15.90"))), "pass")
check("search flow P1b: over the ceiling it isn't forgiven",
      sf_case(sf_p1(-1, **dict(SF_RUN23_WINDOW, busy_max_ms="33.20", judged_wall_ms="33.20"))), "fail: " + SF_SECTIONS)
check("search flow P1b: a line from P1's build, with no time without stalls, fails as before",
      sf_evidence(SF_SECTIONS, sf_p1(-1, base=SF_P1_ONLY, **{k: v for k, v in SF_RUN23_WINDOW.items()
                                                              if not k.startswith(("judged_blocked", "judged_lock",
                                                                                   "judged_gate", "judged_pageins",
                                                                                   "unpaged"))})),
      SF_RUN23_FAIL)
check("search flow P1b: a pick with no sampler isn't a stall: judged by the clock",
      sf_evidence(SF_SECTIONS, sf_p1(-1, **dict(SF_RUN23_WINDOW, sampler="0")))[0].startswith(
          "a pass of 20.19 ms with no sampled waits, by the clock (the window pick:"), True)


def sf_recur(change_a, change_b):
    with tempfile.TemporaryDirectory() as folder:
        return report.search_flow_recur(sf_copy(folder + "/a", change_a), sf_copy(folder + "/b", change_b))


check("search flow recur: the same pick forgiven in both runs fails", sf_recur(SF_RUN22_PICK3, SF_RUN22_PICK3),
      "fail: pick 3 forgiven in both runs (16.12 and 16.12 ms by the clock)")
check("search flow recur: different picks pass", sf_recur(SF_RUN22_PICK3, sf_p1(-1, **SF_RUN22_WINDOW)), "pass")
check("search flow recur: one run's alone passes", sf_recur(SF_RUN22_PICK3, SF_P1), "pass")
check("search flow recur P1b: the window pick's page-in stall forgiven in both runs fails",
      sf_recur(sf_p1(-1, **SF_RUN23_WINDOW), sf_p1(-1, **SF_RUN23_WINDOW)),
      "fail: the window pick forgiven in both runs (20.19 ms by the clock, a page-in stall and 20.19 ms by the clock, a "
      "page-in stall)")
check("search flow recur P1b: a stall in one run and the window pick waiting to be scheduled in the other fails",
      sf_recur(sf_p1(-1, **SF_RUN23_WINDOW), sf_p1(-1, **SF_RUN22_WINDOW)),
      "fail: the window pick forgiven in both runs (20.19 ms by the clock, a page-in stall and 17.07 ms by the clock)")
check("search flow recur P1b: a stall in one run alone passes", sf_recur(sf_p1(-1, **SF_RUN23_WINDOW), SF_P1), "pass")
check("search flow recur: a launch from before P1 can't be compared, and fails", sf_recur(SF_P1, None),
      "fail: no sections line with U3-2 P1's judged fields in flowok.search_flow.r1.app.a1")
with tempfile.TemporaryDirectory() as folder:
    a = sf_copy(folder + "/a", SF_RUN22_PICK3)
    b = sf_copy(folder + "/b", SF_RUN22_PICK3)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-recur", a, b], stdout=subprocess.PIPE,
                          text=True)
    check_true("search flow recur: the command line prints it and exits 2",
               done.returncode == 2 and done.stdout.startswith("fail: pick 3 forgiven in both runs"))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-report", a], stdout=subprocess.PIPE,
                          text=True)
    check_true("search flow: the report's P1 table, a row a pick",
               "| Pick | Probe's own ms | Blocked ms |" in done.stdout and
               "| 3 | 0.20 | 0.00 | 0.00 | 6 | 3 | 0.02 | 0.00 | 0 | 0.30 | 0.40 | 0.00 | 0 | 0 | 12.28 | 16.12 | 100.0 | 12.48 "
               "| 0.20 | 0.00 | 0.00 | 3 | 0 | 0 | 12.28 | 1.50 | 2.10 | 1 |" in done.stdout and
               "Page-in stall forgiven" not in done.stdout)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-report",
                           sf_copy(folder + "/stall", sf_p1(-1, **SF_RUN23_WINDOW))], stdout=subprocess.PIPE, text=True)
    check_true("search flow P1b: the report says the stall on its own line",
               "\nPage-in stall forgiven (S41, the window pick only): the window pick: a pass of 20.19 ms by the clock, "
               "CPU 3.81 ms, blocked 16.61 ms with 4 page-ins, no lock call or gate wait; the pick's most CPU and waits in "
               "a pass without it 3.61 ms.\n" in done.stdout and
               "| 16.61 | 0 | 0 | 4 | 3.61 |" in done.stdout)
check("search flow: no pick's rows comparable fails", sf_evidence(SF_SECTIONS, sf_events(
    lambda lines: [l.replace("rows_ok=1", "rows_ok=-1") for l in lines])), ["no pick's rows comparable with the index's"])
check("search flow: an unsettled pick isn't judged", sf_case(lambda f: (
    pf_field("search_flow_sections", "settled", "0", "pick=2 ")(f),
    pf_field("search_flow_sections", "placeholders", "3", "pick=2 ")(f))), "pass")
check("search flow: nor a pick with no hits", sf_case(lambda f: (
    pf_field("search_flow_sections", "ref", "0", "pick=2 ")(f),
    pf_field("search_flow_sections", "shown", "0", "pick=2 ")(f))), "pass")
check("search flow: a launch from before U3-1 P3 fails the sections", sf_evidence(SF_SECTIONS, pf_drop(
    "# search_flow_sections\t")), ["no settled sections line (a probe from before U3-1 P3?)"])
# U3-1 P4's row verbs (mode 1) and a row verb with Browsing off (mode 0).
def sf_verb(verb, *edits):
    """flowok with these field=value edits on one verb's line, its ok 0."""
    def change(folder):
        for field, value in (("ok", "0"),) + edits:
            pf_field("search_flow_verb", field, value, "verb=%s " % verb)(folder)
    return change


check("search flow: the verbs' evidence", sf_evidence(SF_VERBS),
      ["Return on the second track: Now Playing 10 tracks from row 1 (fork 0.52 ms), Shift+Return the same; Option+Return on "
       "the first track: the Browser 10 tracks; the first album: 14 tracks in 33.1 ms (Local's pass 12.0 ms), Option+Return "
       "14; the first artist: 52 tracks in 40.2 ms; Q: 1 queued; Show all: 61,000. Each Show uncovered, with one undo point"])
check("search flow: a container Show's count off fails", sf_case(sf_verb("return_album", ("count", "13"), ("count_ok", "0"))),
      "fail: " + SF_VERBS)
check("search flow: and says which", sf_evidence(SF_VERBS, sf_verb("return_album", ("count", "13"), ("count_ok", "0"))),
      ["Return on the first album: count 13, want 14"])
check("search flow: a Play from another row", sf_evidence(SF_VERBS, sf_verb(
    "shift_return_track", ("start", "nowplaying:0"), ("start_ok", "0"), ("item_ok", "0"))),
      ["Shift+Return on the second track: not the row's track, start nowplaying:0"])
check("search flow: a Play that plays", sf_evidence(SF_VERBS, sf_verb("return_track", ("playing", "1"))),
      ["Return on the second track: playing"])
check("search flow: a Play the router refused", sf_evidence(SF_VERBS, sf_verb(
    "return_track", ("result", "3"), ("starts_delta", "0"), ("count_ok", "0"), ("count", "0"))),
      ["Return on the second track: count 0, want 10, starts 0, the router's result 3"])
check("search flow: a Show left covered", sf_evidence(SF_VERBS, sf_verb("option_return_track", ("uncovered", "0"))),
      ["Option+Return on the first track: still covered"])
check("search flow: a container Show Local didn't resolve", sf_evidence(SF_VERBS, sf_verb(
    "return_artist", ("container_resolves", "0"), ("entity_ok", "0"))),
      ["Return on the first artist: entity, Local's container resolves 0"])
check("search flow: a Show with no undo point", sf_evidence(SF_VERBS, sf_verb("option_return_album", ("undo", "0"))),
      ["Option+Return on the first album: undo"])
check("search flow: a queue of two", sf_evidence(SF_VERBS, sf_verb("q_track", ("queued", "2"), ("item_ok", "0"))),
      ["Q on the first track: not the row's track"])
check("search flow: a Play that took the cover away", sf_evidence(SF_VERBS, sf_verb("return_track", ("cover_kept", "0"))),
      ["Return on the second track: uncovered"])
check("search flow: a row not found", sf_evidence(SF_VERBS, sf_events(lambda lines: [
    re.sub(r"(verb=return_artist ok=)1 item=13 (settled=1 playing=0 guard_stops=0) .*", r"\g<1>0 item=-1 \2 why=no_row", l)
    for l in lines])), ["Return on the first artist: no_row"])
check("search flow: a missing verb fails", sf_case(pf_drop("verb=q_track ")), "fail: " + SF_VERBS)
check("search flow: and names it", sf_evidence(SF_VERBS, pf_drop("verb=q_track ")), ["no q_track line"])
check("search flow: no verbs step", sf_evidence(SF_VERBS, pf_drop("step=verbs ")), ["no verbs step"])
check("search flow: a probe from before U3-1 P4 fails the verbs", sf_evidence(SF_VERBS, pf_drop("# search_flow_verb\t")),
      ["no verb lines (a probe from before U3-1 P4)"])
# U3-1 P5's row drag.
check("search flow: the row drag's evidence", sf_evidence(SF_ROW_DRAG),
      ["track row 0: item_url, text -, the host's stats known, through a link; 1 entity, Local's src, the row's location "
       "and subsong, the track's file URL, Copy, the same file from a file-URL read; album row 0 drags nothing"])
SF_ROW_DRAG_BAD = lambda f: (pf_field("search_flow_step", "ok", "0", "step=row_drag")(f),
                             pf_field("search_flow_step", "file_same", "0", "step=row_drag")(f),
                             pf_field("search_flow_step", "mask_copy", "0", "step=row_drag")(f))
check("search flow: a row drag with another file and a move fails", sf_case(SF_ROW_DRAG_BAD), "fail: " + SF_ROW_DRAG)
check("search flow: and says which", sf_evidence(SF_ROW_DRAG, SF_ROW_DRAG_BAD),
      ["track row 0: item_url, text -, the host's stats known, through a link; failed: the track's file, Copy"])
check("search flow: an album row that drags", sf_evidence(SF_ROW_DRAG, lambda f: (
    pf_field("search_flow_step", "ok", "0", "step=row_drag")(f),
    pf_field("search_flow_step", "album_drag", "1", "step=row_drag")(f))),
      ["track row 0: item_url, text -, the host's stats known, through a link; failed: an album row drags"])
check("search flow: no entity read and other text", sf_evidence(SF_ROW_DRAG, lambda f: (
    pf_field("search_flow_step", "read", "0", "step=row_drag")(f),
    pf_field("search_flow_step", "text", "other", "step=row_drag")(f))),
      ["track row 0: item_url, text other, the host's stats known, through a link; failed: 0 entities read, plain text not the location"])
check("search flow: a promise passes", sf_case(pf_field("search_flow_step", "kind", "item_promise", "step=row_drag")),
      "pass")
# K4: the file-URL read, as a drop that takes files alone makes it.
def sf_row_drag(*edits):
    """flowok with these field=value edits on the row drag's line."""
    def change(folder):
        for field, value in edits:
            pf_field("search_flow_step", field, value, "step=row_drag")(folder)
    return change


check("search flow K4: no public.file-url among the types fails", sf_case(sf_row_drag(
    ("ok", "0"), ("types_file_url", "0"), ("urls_only", "0"), ("url_same", "0"))), "fail: " + SF_ROW_DRAG)
check("search flow K4: and says so", sf_evidence(SF_ROW_DRAG, sf_row_drag(
    ("ok", "0"), ("types_file_url", "0"), ("urls_only", "0"), ("url_same", "0"), ("stats_known", "0"), ("via_link", "0"))),
      ["track row 0: item_url, text -, the host's stats unknown, no link; failed: no public.file-url among the types, "
       "0 files from a file-URL read"])
check("search flow K4: another file from the read", sf_evidence(SF_ROW_DRAG, sf_row_drag(("ok", "0"), ("url_same", "0"))),
      ["track row 0: item_url, text -, the host's stats known, through a link; failed: a file-URL read gives another file"])
check("search flow K4: unknown stats and no link alone pass", sf_case(sf_row_drag(
    ("stats_known", "0"), ("via_link", "0"))), "pass")
check("search flow K4: a launch from before it is judged as it was", sf_evidence(SF_ROW_DRAG, sf_events(lambda lines: [
    re.sub(r" types_file_url=.*", "", l) for l in lines])),
      ["track row 0: item_url, text -; 1 entity, Local's src, the row's location and subsong, the track's file URL, Copy; "
       "album row 0 drags nothing"])
check("search flow: a probe from before U3-1 P5 fails the row drag", sf_evidence(SF_ROW_DRAG, pf_drop("step=row_drag ")),
      ["no row_drag step"])
# S43's Back to the results.
def sf_back(case, *edits):
    """flowok with one case of browser_back failing: its line ok=0, these field=value edits on it."""
    def change(folder):
        for field, value in (("ok", "0"),) + edits:
            pf_field("search_flow_back", field, value, "case=%s " % case)(folder)
    return change


check("search flow: the Back's evidence", sf_evidence(SF_BACK),
      ["to the field after Return's Show, to its row after a row's, by Cmd+Backspace, after a sort (by the header, no hash) and "
       "after a track was taken out (nothing then) and put back (1 hash), to the field after an edit; 0 removed, a repeat swallowed "
       "and the text whole, each same Return wrote 0 Shows; the same text typed again wrote 1, and so did the same Return after "
       "Local's index was rebuilt; nothing after another Show; no Remove in the track menu"])
SF_BACK_REMOVED = sf_back("field", ("cover", "0"), ("focus", "browser"), ("removed", "1"), ("kept", "0"))
check("search flow: a Backspace that removed a track fails", sf_case(SF_BACK_REMOVED), "fail: " + SF_BACK)
for named, case, edits, why in (
        ("and says so", "field", (("cover", "0"), ("focus", "browser"), ("removed", "1"), ("kept", "0")),
         "after Return's Show: the Browser changed, 1 removed, the results don't cover, the focus in browser, not field"),
        ("a repeat that deleted in the field", "field", (("text_whole", "0"),),
         "after Return's Show: the field's text not whole after a repeat"),
        ("a repeat nothing swallowed", "field", (("swallowed", "0"),), "after Return's Show: a repeat not swallowed"),
        ("a second Return that wrote", "field", (("again_shows", "1"), ("again_kept", "0")),
         "after Return's Show: the Browser changed by the second Return, the second Return wrote 1 Shows"),
        ("a row's Show back to the field", "row", (("focus", "field"), ("row_ok", "0")),
         "after a row's Show: another row, the focus in field, not row"),
        ("Cmd+Backspace not taken", "command", (("taken", "0"), ("cover", "0"), ("focus", "browser")),
         "Cmd+Backspace: the key not taken, the results don't cover, the focus in browser, not field"),
        ("Remove in the Browser's track menu", "command", (("remove_item", "1"),), "Cmd+Backspace: Remove in the track menu"),
        ("a hash after a sort", "sorted", (("hashes", "1"),), "after a sort of the Browser: 1 set hashes, not 0"),
        ("a Back with a track out", "put_back", (("gone", "0"), ("gone_cover", "1")),
         "a track taken out and put back: not nothing with a track out"),
        ("no hash after a track was put back", "put_back", (("hashes", "0"),),
         "a track taken out and put back: 0 set hashes, not 1"),
        ("an edit that went back to the row", "edited", (("focus", "row"),), "after an edit: the focus in row, not field"),
        ("the repeats' way not reaching the field", "typed_again", (("control", "0"),),
         "the same text typed again: a fresh Backspace didn't delete one character in the field"),
        ("the caret elsewhere after a Back", "typed_again", (("control", "0"), ("caret_end", "0")),
         "the same text typed again: a fresh Backspace didn't delete one character in the field, the caret not at the text's "
         "end"),
        ("a new search's Return that wrote nothing", "typed_again", (("new_shows", "0"), ("new_shown", "0")),
         "the same text typed again: the new Show didn't come, that Return wrote 0 Shows"),
        ("a Return refused after the index was rebuilt", "rebuilt", (("new_shows", "0"), ("new_shown", "0")),
         "Local's index rebuilt: the new Show didn't come, that Return wrote 0 Shows"),
        ("an index that wasn't rebuilt", "rebuilt", (("rebuilt", "0"),), "Local's index rebuilt: the index didn't change"),
        ("a Back over another Show", "other_show", (("cover", "1"), ("focus", "field")),
         "another Show in the Browser: the results cover, the focus in field, not browser"),
        ("a guard stop", "row", (("guard_stops", "1"),), "after a row's Show: guard stops 1")):
    check("search flow Back: " + named, sf_evidence(SF_BACK, sf_back(case, *edits)), [why])
check("search flow: a missing Back case fails", sf_evidence(SF_BACK, pf_drop("case=put_back ")), ["no put_back line"])
check("search flow: the last Show not put back", sf_evidence(SF_BACK, lambda f: (
    pf_field("search_flow_step", "ok", "0", "step=browser_back")(f),
    pf_field("search_flow_step", "last_show", "0", "step=browser_back")(f))), ["the last Show wasn't put back"])
check("search flow: the Back lines without their step", sf_evidence(SF_BACK, pf_drop("step=browser_back ")),
      ["no browser_back step"])
check("search flow: a probe from before S43's K1 fails the Back", sf_evidence(SF_BACK, sf_events(lambda lines: [
    l for l in lines if "# search_flow_back\t" not in l and "step=browser_back " not in l])), ["no browser_back step"])
check("search flow: the verb with Browsing off's evidence", sf_evidence(SF_VERB_OFF, name=SF_OFF),
      ["Return on the first track: prompt shown, its buttons shown, resolving no, played, queued or shown nothing, Now "
       "Playing none; playlists kept, Browser kept; [Not Now] cleared it: yes"])
SF_VERB_PLAYED = lambda f: (pf_field("search_flow_step", "ok", "0", "step=verb_off")(f),
                            pf_field("search_flow_step", "nothing", "0", "step=verb_off")(f),
                            pf_field("search_flow_step", "no_np", "0", "step=verb_off")(f))
check("search flow: a row verb with Browsing off that played fails", sf_case(SF_VERB_PLAYED, SF_OFF), "fail: " + SF_VERB_OFF)
check("search flow: and says so", sf_evidence(SF_VERB_OFF, SF_VERB_PLAYED, SF_OFF),
      ["Return on the first track: prompt shown, its buttons shown, resolving no, played, queued or shown SOMETHING, Now "
       "Playing MADE; playlists kept, Browser kept; [Not Now] cleared it: yes"])
check("search flow: no row to press", sf_evidence(SF_VERB_OFF, lambda f: (
    pf_field("search_flow_step", "ok", "0", "step=verb_off")(f), pf_field("search_flow_step", "pressed", "0", "step=verb_off")(f),
    pf_field("search_flow_step", "notice", "0", "step=verb_off")(f)), SF_OFF),
      ["Return on the first track: prompt MISSING (no row pressed), its buttons shown, resolving no, played, queued or "
       "shown nothing, Now Playing none; playlists kept, Browser kept; [Not Now] cleared it: yes"])
check("search flow: a launch from before U3-1 P4 fails it", sf_case(pf_drop("step=verb_off "), SF_OFF), "fail: " + SF_VERB_OFF)


# run18's Glass-off shots: the results' fill, unclipped, painted over the field and the strip.
check("search flow: the field and strip's evidence", sf_evidence(SF_STRIP),
      ["3 shots: the field (spread 183 at the least) and the strip (170) drawn, the field's text the typed text"])
SF_PAINTED_OVER = lambda f: (pf_field("search_flow_png", "bar_drawn", "0", "search-sections-light.png")(f),
                             pf_field("search_flow_png", "bar_spread", "0", "search-sections-light.png")(f),
                             pf_field("search_flow_png", "strip_drawn", "0", "search-sections-light.png")(f),
                             pf_field("search_flow_png", "strip_spread", "0", "search-sections-light.png")(f),
                             pf_field("search_flow_png", "results_clips", "0", "search-sections-light.png")(f))
check("search flow: a field and strip painted over fail", sf_case(SF_PAINTED_OVER), "fail: " + SF_STRIP)
check("search flow: and say how", sf_evidence(SF_STRIP, SF_PAINTED_OVER),
      ["search-sections-light.png: the field not drawn (spread 0), the strip not drawn (spread 0); the results don't clip"])
check("search flow: another text in the field fails", sf_evidence(SF_STRIP, pf_field(
    "search_flow_png", "field_text_ok", "0", "search-sections-dark.png")),
      ["search-sections-dark.png: the field's text isn't the typed text"])
check("search flow: a hidden strip fails", sf_evidence(SF_STRIP, pf_field(
    "search_flow_png", "strip_view", "0", "search-sections-glass.png")),
      ["search-sections-glass.png: the strip's view hidden or out of place"])
check("search flow: shots from before the strip check fail", sf_evidence(SF_STRIP, sf_events(lambda lines: [
    re.sub(r" bar_view=.* results_clips=\S+", "", l) for l in lines])),
      ["search-sections-light.png: no strip facts (a probe from before the strip check); search-sections-dark.png: no strip "
       "facts (a probe from before the strip check); search-sections-glass.png: no strip facts (a probe from before the strip "
       "check)"])
check("search flow: no PNG fails it", sf_evidence(SF_STRIP, pf_drop("# search_flow_png\t")), ["no PNG"])


# The U3-1 P3 review's Glass shot (run17: every shot was Glass, the Glass one the dark one's bytes).
check("search flow: the Glass shot's evidence", sf_evidence(SF_GLASS),
      ["light and dark with Glass off, the Glass shot with it on (the results view's own glass); the Glass PNG differs "
       "from the dark one"])


def sf_glass_same(folder):
    shutil.copyfile(os.path.join(folder, "search-sections-dark.png"), os.path.join(folder, "search-sections-glass.png"))


check("search flow: a Glass PNG the dark one's bytes fails", sf_case(sf_glass_same), "fail: " + SF_GLASS)
check("search flow: and says so", sf_evidence(SF_GLASS, sf_glass_same), ["the Glass PNG is the dark one, byte for byte"])
check("search flow: Glass off at the Glass shot fails", sf_evidence(SF_GLASS, pf_field(
    "search_flow_png", "own_blur", "0", "search-sections-glass.png")),
      ["search-sections-glass.png with glass=1 own_blur=0 (want 1)"])
check("search flow: so does Glass on for the light shot", sf_evidence(SF_GLASS, pf_field(
    "search_flow_png", "glass", "1", "search-sections-light.png")),
      ["search-sections-light.png with glass=1 own_blur=0 (want 0)"])
check("search flow: and Reduce Transparency", sf_evidence(SF_GLASS, pf_field(
    "search_flow_png", "reduce", "1", "search-sections-dark.png")),
      ["search-sections-dark.png with Reduce Transparency on: no Glass to see"])
check("search flow: a missing Glass PNG file fails", sf_evidence(SF_GLASS, lambda f: os.remove(
    os.path.join(f, "search-sections-glass.png"))), ["a PNG couldn't be read (No such file or directory)"])
check("search flow: a probe from before the Glass fix fails", sf_evidence(SF_GLASS, sf_events(lambda lines: [
    re.sub(r" glass=\S+ fill=\S+ own_blur=\S+ reduce=\S+ appearance=\S+", "", l) for l in lines])),
      ["search-sections-light.png has no glass= field (a probe from before the Glass fix); search-sections-dark.png has no "
       "glass= field (a probe from before the Glass fix); search-sections-glass.png has no glass= field (a probe from before "
       "the Glass fix)"])
check("search flow: a failed Glass capture fails", sf_evidence(SF_GLASS, sf_events(lambda lines: [
    l.replace("status=ok file=search-sections-glass.png", "status=failed reason=no_render file=search-sections-glass.png")
    for l in lines])), ["search-sections-glass.png FAILED (no_render)"])
check("search flow: the focus step's evidence", sf_evidence(SF_FOCUS),
      ["first usable item 1; Down, Up, Esc, the Browser's focus and back, as expected"])
SF_FOCUS_OFF = edit_file("events-1.tsv", lambda lines: [
    l.replace("step=focus ok=1", "step=focus ok=0").replace("cover_kept=1", "cover_kept=0").replace("uncovered=1", "uncovered=0")
    if "step=focus" in l else l for l in lines])
check("search flow: a cover that dropped on Down fails", sf_case(SF_FOCUS_OFF), "fail: " + SF_FOCUS)
check("search flow: and says what", sf_evidence(SF_FOCUS, SF_FOCUS_OFF),
      ["first usable item 1; Down, Up, Esc, the Browser's focus and back; failed: cover kept, the Browser uncovers"])
check("search flow: with jl_browser=none no empty Down", sf_evidence(SF_FOCUS, pf_field("search_flow_step", "empty_down", "-1",
                                                                                      "step=focus")),
      ["first usable item 1; Down, Up, Esc, the Browser's focus and back (no embedded Browser: no empty Down), as expected"])
check("search flow: a missing focus step fails", sf_case(pf_drop("step=focus")), "fail: " + SF_FOCUS)
check("search flow: the uncover's evidence", sf_evidence(SF_UNCOVER),
      ["14 Shows uncovered; the no-match Return showed its notice and uncovered"])
check("search flow: a Show that left the cover fails", sf_case(pf_field("search_flow_show", "uncovered", "0", "show=4 ")),
      "fail: " + SF_UNCOVER)
check("search flow: and says which", sf_evidence(SF_UNCOVER, pf_field("search_flow_show", "uncovered", "0", "show=4 ")),
      ["1 of 14 Shows left it covered (first: show 4)"])
check("search flow: a no-match Return that kept it fails", sf_evidence(SF_UNCOVER, lambda f: (
    pf_field("search_flow_step", "ok", "0", "step=nomatch")(f),
    pf_field("search_flow_step", "uncovered", "0", "step=nomatch")(f))),
      ["the no-match Return: failed: uncovered"])
check("search flow: so does one with no notice", sf_case(lambda f: (
    pf_field("search_flow_step", "ok", "0", "step=nomatch")(f), pf_field("search_flow_step", "notice", "0", "step=nomatch")(f))),
      "fail: " + SF_UNCOVER)
check("search flow: a missing no-match step fails", sf_evidence(SF_UNCOVER, pf_drop("step=nomatch")), ["no nomatch step"])
check("search flow: Shows from before U3-1 P3 fail it", sf_evidence(SF_UNCOVER, sf_events(
    lambda lines: [l.replace(" uncovered=1", "") if l.startswith("# search_flow_show\t") else l for l in lines])),
      ["no uncovered field on the Shows (a probe from before U3-1 P3)"])


# S43 (K6): the link steps of the launches that flowok isn't: their cases' fields, and the lines they come in.
SF_LINK_SHOWN = ("came=1 up_shows=0 shows=1 waited_ms=%s dbl_interval=500.0 count=52 want=52 count_ok=1 origin_ok=1 query_ok=1 "
                 "focus_ok=1 text_same=1 responder=browser")
SF_PLAIN_LINK_CASES = [(style + case, fields) for style in ("list_", "rows_") for case, fields in (
    ("artist", SF_LINK_SHOWN % "571.2" + " list_same=1 active_same=1 selected_ok=1"),
    ("header", "header=none header_row=1 group_selected=1 shows=0 kept=1"),
    ("drag", "pressed=1 began=1 none_pending=1 shows=0 kept=1"),
    ("double", "other_plays=1 link_plays=1 same_item=1 shows=0 kept=1"))]
SF_PLAIN_LINK_CASES[4:4] = [("list_key", "shows=0 kept=1 ran=1 dropped=1 focus=field from=1 to=1")]
SF_PLAIN_LINK_CASES[6:6] = [("rows_album", SF_LINK_SHOWN % "566.0" + " list_same=1 active_same=1 selected_ok=1")]
SF_PLAIN_LINK_CASES += [
    ("list_added", "hinted=1 tagged=1 stale=1 link=1 taken_out=1 " + (SF_LINK_SHOWN % "640.0").replace("=52", "=53"))]
SF_SHELL_LINK_CASES = [
    ("page", "reach=page hover=artist hand=1 menu=1 items=2"),
    ("cold", SF_LINK_SHOWN % "812.5" + " page=1 active_same=1 nav_cold_ms=312.5 link_pass_max_ms=11.20"),
    ("held", "shows=0 kept=1 page=1 focus_ok=1 responder=browser"),
    ("unknown", "began=1 shows=0 kept=1 page_stays=1")]
SF_SPLIT_LINK_CASES = [("container", "kind=album spans=1 " + (SF_LINK_SHOWN % "60.0").replace("=500.0", "=0.0"))]


def sf_link_lines(step, cases):
    return ["# search_flow_link\t2230000000\tindex=0 step=%s case=%s ok=1 playing=0 guard_stops=0 %s" % (step, case, fields)
            for case, fields in cases] + [
        "# search_flow_step\t2230000000\tindex=0 step=%s ok=1 playing=0 guard_stops=0 cases=%d cases_ok=%d dbl_interval=500.0"
        % (step, len(cases), len(cases))]


# The shell launch (plan "shell": 1): one pick, its sections and a PNG, then the links from the shell's Playlist page; its
# checks are the trial, the typing, the sections and the links.
def sf_shell(lines):
    out, typed = [], False
    for line in lines:
        if line.startswith("# trial_begin\t"):
            line = line.replace(" shell=0", " shell=1")
        if line.startswith("# search_flow_key\t") or line.startswith("# search_flow_sections\t"):
            if "pick=0 " not in line:
                continue
        if line.startswith("# search_flow_step\t") and "step=typing" in line:
            line = line.replace("keys_checked=8 keys_matched=8", "keys_checked=1 keys_matched=1")
            typed = True
            out.append(line)
            out.append("# search_flow_png\t2181000000\tstatus=ok file=search-shell.png w=1200 h=1400 display=on locked=0 "
                       "shown=1 glass=1 fill=0 own_blur=0 reduce=0 appearance=light bar_view=1 strip_view=1 strip_lines=1 "
                       "field_text_ok=1 bar_spread=218 strip_spread=222 bar_drawn=1 strip_drawn=1 results_clips=1 "
                       "capture=window")
            out.extend(sf_link_lines("shell_link", SF_SHELL_LINK_CASES))
            continue
        if typed and line.startswith("# ") and not line.startswith("# trial_end\t") and not line.startswith("# trial\t") \
                and not line.startswith("# search_idle\t"):
            continue
        if typed and not line.startswith("#"):
            continue
        out.append(line)
    return out


with tempfile.TemporaryDirectory() as folder:
    shell_launch = report.verdict_launch(sf_copy(folder, sf_events(sf_shell)))
    shell_checks = report.search_flow_checks(shell_launch)
    check("search flow: the shell launch's checks", [what for what, _, _ in shell_checks],
          [SF_RAN, SF_TYPING, SF_SECTIONS, SF_STRIP, SF_SHELL_LINKS])
    check("search flow: and they pass", [passed for _, passed, _ in shell_checks], [True] * 5)
    check("search flow: its sections' evidence", [evidence for what, _, evidence in shell_checks if what == SF_SECTIONS],
          ["1 pick shown, covering (alpha 0), 1 with rows the index's; longest pass 6.10 ms; last pick: 4 tracks, 3 albums, "
           "2 artists, Show all shown"])
check("search flow: the shell launch with no sections fails", sf_case(lambda f: (
    sf_events(sf_shell)(f), pf_drop("# search_flow_sections\t")(f))), "fail: " + SF_SECTIONS)
# U3-2 P1: the median guard needs 5 picks; the shell launch has one.
check("search flow: the shell launch's one pick 9.45 ms off the CPU (u31x-flow's) passes: one pick makes no median",
      sf_case(sf_p1(0, sf_events(lambda lines: sf_p1_lines(sf_shell(lines))), busy_max_ms="13.16", busy_cpu_ms="3.71")),
      "pass")
# U3-1 P6: the split launch (plan "split_local": 1): flowok's picks as the split writes them, each pick's two lines in
# place of its key and sections lines (Library holds 12 of pick 3's hits, none of the others'), then each source's Show
# all and the strip's menu. Its checks are the trial, the typing, the lines, the Show alls and the menu.
SF_SPLIT_LINES = ("Split lines: Library and Elsewhere at every settled pick, each the index's part by Local's rule, "
                  "together its hits; the mark on Library, no Local line, two headers")
SF_SPLIT_SHOW = "Show all under Library and Elsewhere: the Browser holds that source's count"
SF_SPLIT_MENU = ("The strip's menu: the two search modes, Preview checked, Split Local Results (Test), checked, its "
                 "tooltip, and Preferences; anywhere on the strip, none outside it")
SF_SPLIT_KEYS = ("Right in the field, Left and Right in the Browser and a click on a source's line show that source's "
                 "tracks; a new search starts at the first source")
check("search flow: the split check names the report holds", (report.SEARCH_FLOW_SPLIT_LINES, report.SEARCH_FLOW_SPLIT_SHOW,
                                                              report.SEARCH_FLOW_SPLIT_MENU,
                                                              report.SEARCH_FLOW_SPLIT_KEYS),
      (SF_SPLIT_LINES, SF_SPLIT_SHOW, SF_SPLIT_MENU, SF_SPLIT_KEYS))


def sf_splitlocal(lines):
    out, typed = [], False
    for line in lines:
        if line.startswith("# trial_begin\t"):
            line = line.replace(" shell=0", " shell=0 split_plan=1 split_local=1")
        if line.startswith("# search_flow_sections\t") or (line.startswith("# search_flow_key\t") and "window=1" in line):
            continue
        if line.startswith("# search_flow_key\t"):
            fields = dict(word.split("=", 1) for word in line.split("\t")[2].split(" "))
            ref = int(fields["ref"])
            lib = 12 if fields["pick"] == "3" else 0
            out.append("# search_flow_split_lines\t%s\tindex=0 pick=%s qlen=6 settled=1 lib=%d else=%d ref=%d ref_lib=%d "
                       "ref_else=%d sum_ok=1 match=1 marked_lib=1 marked_else=0 local_line=0 headers=Library,Elsewhere "
                       "headers_ok=1 lib_show_all=%d else_show_all=1" % (line.split("\t")[1], fields["pick"], lib, ref - lib,
                                                                       ref, lib, ref - lib, 1 if lib else 0))
            continue
        if line.startswith("# search_flow_step\t") and "step=typing" in line:
            typed = True
            out.append(line)
            out.append("# search_flow_split_show\t2190000000\tindex=0 source=Library settled=1 item=9 want=12 pressed=1 "
                       "came=1 count=12 count_ok=1 entity_ok=1 gen_ok=1 ok=1")
            out.append("# search_flow_split_show\t2200000000\tindex=0 source=Elsewhere settled=1 item=21 want=491 pressed=1 "
                       "came=1 count=491 count_ok=1 entity_ok=1 gen_ok=1 ok=1")
            out.append("# search_flow_step\t2210000000\tindex=0 step=split_show ok=1 playing=0 guard_stops=0 shows=2 "
                       "shows_ok=2 best_pick=3 best_lib=12")
            out.append("# search_flow_step\t2215000000\tindex=0 step=split_keys ok=1 playing=0 guard_stops=0 tested=1 lib=12 "
                       "else=491 right=1 return=1 browser_left=1 browser_right=1 click=1 fresh=1")
            out.append("# search_flow_step\t2220000000\tindex=0 step=split_menu ok=1 playing=0 guard_stops=0 menu=1 items=6 "
                       "title_ok=1 on=1 tooltip_ok=1 modes_ok=1 off_lines=1 outside_none=1")
            out.extend(sf_link_lines("split_link", SF_SPLIT_LINK_CASES))
            continue
        if typed and line.startswith("# ") and not line.startswith("# trial_end\t") and not line.startswith("# trial\t") \
                and not line.startswith("# search_idle\t"):
            continue
        if typed and not line.startswith("#"):
            continue
        out.append(line)
    return out


SF_SPLITLOCAL = sf_events(sf_splitlocal)
with tempfile.TemporaryDirectory() as folder:
    split_checks = report.search_flow_checks(report.verdict_launch(sf_copy(folder, SF_SPLITLOCAL)))
    check("search flow: the split launch's checks", [what for what, _, _ in split_checks],
          [SF_RAN, SF_TYPING, SF_SPLIT_LINES, SF_SPLIT_SHOW, SF_SPLIT_KEYS, SF_SPLIT_MENU, SF_SPLIT_LINK])
    check("search flow: and they pass", [passed for _, passed, _ in split_checks], [True] * 7)
check("search flow: the split launch passes", sf_case(SF_SPLITLOCAL), "pass")
check("search flow: its run says so", sf_evidence(SF_RAN, SF_SPLITLOCAL),
      ["ended ok; embedded Browser; mode 1, engine own; Local split"])
check("search flow: its lines' evidence", sf_evidence(SF_SPLIT_LINES, SF_SPLITLOCAL),
      ["8 picks: each part the index's, summing to its hits; the mark on Library; headers Library, Elsewhere; Library hits "
       "in 1 of them"])
check("search flow: its Show alls' evidence", sf_evidence(SF_SPLIT_SHOW, SF_SPLITLOCAL),
      ["Library 12 of 12; Elsewhere 491 of 491"])
check("search flow: its menu's evidence", sf_evidence(SF_SPLIT_MENU, SF_SPLITLOCAL),
      ["menu 1, 6 items; modes 1; the split's title 1, checked 1, tooltip 1; off the lines 1; outside none 1"])


def sf_split(*edits):
    return lambda f: (SF_SPLITLOCAL(f), [edit(f) for edit in edits])


check("search flow: a part off the index's fails the lines", sf_case(sf_split(
    pf_field("search_flow_split_lines", "match", "0", "pick=3 "), pf_field("search_flow_split_lines", "lib", "11", "pick=3 "))),
      "fail: " + SF_SPLIT_LINES)
check("search flow: and says which", sf_evidence(SF_SPLIT_LINES, sf_split(
    pf_field("search_flow_split_lines", "match", "0", "pick=3 "), pf_field("search_flow_split_lines", "lib", "11", "pick=3 "))),
      ["pick 3: counts 11 and 491 against the index's 12 and 491"])
check("search flow: parts not summing to the hits fail", sf_case(sf_split(
    pf_field("search_flow_split_lines", "sum_ok", "0", "pick=5 "))), "fail: " + SF_SPLIT_LINES)
check("search flow: the mark on Elsewhere fails", sf_evidence(SF_SPLIT_LINES, sf_split(
    pf_field("search_flow_split_lines", "marked_lib", "0", "pick=0 "),
    pf_field("search_flow_split_lines", "marked_else", "1", "pick=0 "))), ["pick 0: the mark not on Library"])
check("search flow: a Local line beside them fails", sf_case(sf_split(
    pf_field("search_flow_split_lines", "local_line", "1", "pick=1 "))), "fail: " + SF_SPLIT_LINES)
check("search flow: one header fails", sf_evidence(SF_SPLIT_LINES, sf_split(
    pf_field("search_flow_split_lines", "headers", "Library", "pick=2 "),
    pf_field("search_flow_split_lines", "headers_ok", "0", "pick=2 "))), ["pick 2: headers Library"])
check("search flow: a pick the index can't say is counted, not failed", sf_evidence(SF_SPLIT_LINES, sf_split(
    pf_field("search_flow_split_lines", "match", "-1", "pick=4 "), pf_field("search_flow_split_lines", "sum_ok", "0", "pick=4 "))),
      ["8 picks: each part the index's, summing to its hits (1 not comparable); the mark on Library; headers Library, "
       "Elsewhere; Library hits in 1 of them"])
check("search flow: no split lines fail", sf_case(sf_split(pf_drop("# search_flow_split_lines\t"))), "fail: " + SF_SPLIT_LINES)
check("search flow: a Show all short of its count fails", sf_case(sf_split(
    pf_field("search_flow_split_show", "count", "480", "source=Elsewhere"),
    pf_field("search_flow_split_show", "ok", "0", "source=Elsewhere"),
    pf_field("search_flow_step", "ok", "0", "step=split_show"))), "fail: " + SF_SPLIT_SHOW)
check("search flow: and says which", sf_evidence(SF_SPLIT_SHOW, sf_split(
    pf_field("search_flow_split_show", "count", "480", "source=Elsewhere"),
    pf_field("search_flow_split_show", "count_ok", "0", "source=Elsewhere"),
    pf_field("search_flow_split_show", "ok", "0", "source=Elsewhere"),
    pf_field("search_flow_step", "ok", "0", "step=split_show"))),
      ["Library 12 of 12; Elsewhere 480 of 491 (NOT ok: came 1, entity 1, gen 1)"])
SF_SPLIT_NO_LIBRARY = edit_file("events-1.tsv", lambda lines: [
    l.replace("source=Library settled=1 item=9 want=12 pressed=1 came=1 count=12 count_ok=1",
              "source=Library settled=1 item=-1 want=0 pressed=0 came=0 count=491 count_ok=0") for l in lines])
check("search flow: a Library with no hits has no Show all, which passes", sf_evidence(SF_SPLIT_SHOW, sf_split(
    SF_SPLIT_NO_LIBRARY)), ["Library no Show all (0 hits); Elsewhere 491 of 491"])
check("search flow: one Show all missing fails", sf_case(sf_split(pf_drop("source=Elsewhere settled="))),
      "fail: " + SF_SPLIT_SHOW)
check("search flow: no split_show step fails", sf_case(sf_split(pf_drop("step=split_show "))), "fail: " + SF_SPLIT_SHOW)
check("search flow: a source key that showed nothing fails", sf_case(sf_split(
    pf_field("search_flow_step", "ok", "0", "step=split_keys"), pf_field("search_flow_step", "browser_left", "0", "step=split_keys"))),
      "fail: " + SF_SPLIT_KEYS)
check("search flow: no source keys step fails", sf_case(sf_split(pf_drop("step=split_keys "))), "fail: " + SF_SPLIT_KEYS)
check("search flow: source keys with no hits in one say so", sf_evidence(SF_SPLIT_KEYS, sf_split(
    pf_field("search_flow_step", "tested", "0", "step=split_keys"), pf_field("search_flow_step", "lib", "0", "step=split_keys"))),
      ["NOT TESTED: Library 0 hits, Elsewhere 491"])
check("search flow: the menu unchecked fails", sf_case(sf_split(pf_field("search_flow_step", "ok", "0", "step=split_menu"),
                                                               pf_field("search_flow_step", "on", "0", "step=split_menu"))),
      "fail: " + SF_SPLIT_MENU)
check("search flow: the split read as 0 fails the run", sf_evidence(SF_RAN, sf_split(
    pf_field("trial_begin", "split_local", "0"))), ["search_split_local 0, not 1 as pinned"])
check("search flow: a launch not split that read 1 fails the run", sf_evidence(SF_RAN, pf_field("trial_begin", "shell", "0 split_plan=0 split_local=1")),
      ["search_split_local 1, not 0 as pinned"])
check("search flow: one that read 0 passes", sf_case(pf_field("trial_begin", "shell", "0 split_plan=0 split_local=0")), "pass")
with tempfile.TemporaryDirectory() as folder:
    copied = sf_copy(folder, SF_SPLITLOCAL)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-report", copied], stdout=subprocess.PIPE,
                          text=True)
    check_true("search flow: the split launch's table, a row a pick",
               "| 3 | 1 | 12 | 491 | 503 | 12 | 491 | 1 | 1 | 1 | Library,Elsewhere |" in done.stdout)


# U3-1 P6 review: the split launch's plan on a probe that refused the pin (split_plan and split_refused, above).
SF_SPLIT_REFUSED = lambda f: (split_plan(f), edit_file("events-1.tsv", split_refused)(f))
check("search flow: a split plan on a probe that refused the pin fails", sf_case(SF_SPLIT_REFUSED),
      "fail: %s; %s; %s; %s; %s; %s" % (SF_RAN, SF_SPLIT_LINES, SF_SPLIT_SHOW, SF_SPLIT_KEYS, SF_SPLIT_MENU, SF_SPLIT_LINK))
check("search flow: and says why", sf_evidence(SF_RAN, SF_SPLIT_REFUSED),
      ["the probe refused the split's pin; search_split_local -, not 1 as pinned"])
check("search flow: its split checks, from the plan", sf_evidence(SF_SPLIT_LINES, SF_SPLIT_REFUSED), ["no split lines"])
check("search flow: a split plan with the pin taken but Local not split fails", sf_case(lambda f: (
    split_plan(f), pf_field("trial_begin", "shell", "0 split_plan=1 split_local=0")(f))),
      "fail: %s; %s; %s; %s; %s; %s" % (SF_RAN, SF_SPLIT_LINES, SF_SPLIT_SHOW, SF_SPLIT_KEYS, SF_SPLIT_MENU, SF_SPLIT_LINK))
# S43's links to the album and the artist (K6): in the Browser's panel (flowok), then the other launches' own steps.
check("search flow: the link check names the report holds", [report.FLOW_LINKS[step][0] for step in (
    "browser_link", "plain_link", "shell_link", "split_link")], [SF_LINKS, SF_PLAIN_LINKS, SF_SHELL_LINKS, SF_SPLIT_LINK])


def sf_link(case, *edits):
    """One link case failing: its line ok=0, these field=value edits on it."""
    def change(folder):
        for field, value in (("ok", "0"),) + edits:
            pf_field("search_flow_link", field, value, "case=%s " % case)(folder)
    return change


def sf_plain(lines):
    out = []
    for line in lines:
        if line.startswith("# trial_begin\t"):
            out.append(line.replace(" shell=0", " shell=0 split_plan=0 split_local=0 instant_plan=0 search_mode=0 plain_plan=1"))
            out.extend(sf_link_lines("plain_link", SF_PLAIN_LINK_CASES))
        elif any(l.startswith("# trial_begin\t") for l in out) and not line.startswith(
                ("# trial_end\t", "# trial\t", "# search_idle\t")):
            continue
        else:
            out.append(line)
    return out


def sf_then(first, second):
    return lambda f: (first(f), second(f))


SF_PLAIN = sf_events(sf_plain)
SF_SHELL_EVENTS = sf_events(sf_shell)
check("search flow: the links' evidence", sf_evidence(SF_LINKS),
      ["13 cases; 3 Shows by a click, 560 to 602 ms after it, the double-click interval 500 ms; longest pass with the mouse over "
       "a heading of the new list 7.40 ms"])
check("search flow: a Show after a double-click fails", sf_case(sf_link("list_double", ("shows", "1"), ("kept", "0"))),
      "fail: " + SF_LINKS)
for named, case, edits, why in (
        ("and says so", "list_double", (("shows", "1"), ("kept", "0")), "a double-click: 1 Shows, not 0, the Browser changed"),
        ("a double-click that plays nothing", "list_double", (("starts_delta", "0"), ("start", "-"), ("np_same", "0")),
         "a double-click: Now Playing not the Browser's tracks, not one Play (-)"),
        ("a hover beside the text", "list_hover", (("beside", "artist"), ("beside_hand", "1")),
         "the hover: beside artist, not none, beside_hand 1, not 0"),
        ("a hover under the results", "list_covered", (("hover", "artist"), ("hand", "1")),
         "the hover under the results: hover artist, not none, hand 1, not 0"),
        ("none where nothing covers", "list_covered", (("embedded", "0"), ("covers", "0")),
         "the hover under the results: hover none, not artist, hand 0, not 1"),
        ("no Show", "list_album", (("came", "0"), ("shows", "0"), ("origin_ok", "0")),
         "a click on an album: the Show didn't come, the Show not that album's or artist's, 0 Shows, not 1"),
        ("a Show too soon", "list_album", (("up_shows", "1"), ("waited_ms", "12.0")),
         "a click on an album: a Show at the mouse-up, the Show 12 ms after the click, within the double-click interval"),
        ("another count", "list_album", (("count", "13"), ("count_ok", "0")), "a click on an album: 13 tracks, not the index's 14"),
        ("a focus left in the field", "rows_artist", (("responder", "field"),),
         "a click on an artist in Rows: the focus in field, not browser"),
        ("a held album shown again", "list_held", (("shows", "1"), ("kept", "0")),
         "the same album again: 1 Shows, not 0, the Browser changed"),
        ("a Back that did nothing", "list_back", (("cover", "0"), ("focus", "browser"), ("swallowed", "0")),
         "Backspace after it: the results don't cover, the focus in browser, not field, a repeat not swallowed"),
        ("a wait a key didn't drop", "list_key", (("cancelled", "0"), ("shows", "1")),
         "a key in the wait: the wait not dropped, 1 Shows, not 0"),
        ("a key that came twice", "list_key", (("to", "3"), ("moved", "0")),
         "a key in the wait: the focus not one further, the panel's focus from 1 to 3"),
        ("an edit's own change isn't one", "list_edit", (("cancelled", "0"),), "an edit in the wait: the wait not dropped"),
        ("a drag that went", "list_drag", (("none_pending", "0"),), "a drag: a click waits"),
        ("no items in the menu", "list_menu", (("items", "0"),), "the track menu's Go to Album: items 0, not 2"),
        ("a heading with no link after the Show", "list_header", (("header", "none"),),
         "a click on a heading: header none, not album"),
        ("no link to click", "list_album", (("came", "1 why=no_album_link"),), "a click on an album: no link on the album"),
        ("a guard stop", "list_command", (("guard_stops", "1"),), "a Cmd-click: guard stops 1")):
    check("search flow links: " + named, sf_evidence(SF_LINKS, sf_link(case, *edits)), [why])
check("search flow links: a missing case fails", sf_evidence(SF_LINKS, pf_drop("case=list_key ")), ["no list_key line"])
check("search flow links: the lines without their step", sf_evidence(SF_LINKS, pf_drop("step=browser_link ok=")),
      ["no browser_link step"])
check("search flow links: a probe from before S43's K6 fails", sf_evidence(SF_LINKS, pf_drop("step=browser_link ")),
      ["no browser_link step"])
with tempfile.TemporaryDirectory() as folder:
    plain_checks = report.search_flow_checks(report.verdict_launch(sf_copy(folder, SF_PLAIN)))
    check("search flow: the plain launch's checks", [what for what, _, _ in plain_checks], [SF_RAN, SF_PLAIN_LINKS])
check("search flow: the plain launch passes", sf_case(SF_PLAIN), "pass")
check("search flow: its run says so", sf_evidence(SF_RAN, SF_PLAIN),
      ["ended ok; embedded Browser; mode 1, engine own; a plain panel beside it"])
check("search flow: its links' evidence", sf_evidence(SF_PLAIN_LINKS, SF_PLAIN),
      ["11 cases; 4 Shows by a click, 566 to 640 ms after it, the double-click interval 500 ms; the track just added in a Show of "
       "53 (Local's corpus old at the click)"])
for named, case, edits, why in (
        ("a heading with a link", "list_header", (("header", "album"),), "a click on a heading: header album, not none"),
        ("a heading that doesn't select", "rows_header", (("group_selected", "0"),),
         "a click on a heading in Rows: the group not selected"),
        ("another track played", "rows_double", (("same_item", "0"),),
         "a double-click in Rows: not what a double-click on the row's other text plays"),
        ("the panel's playlist changed", "list_artist", (("list_same", "0"), ("active_same", "0")),
         "a click on an artist: the panel's playlist changed, another playlist active"),
        ("a key that didn't drop the resolve", "list_key", (("dropped", "0"), ("shows", "1"), ("focus", "browser")),
         "a key during the resolve: the resolve not dropped, focus browser, not field, 1 Shows, not 0"),
        ("a key that moved the panel's focus", "list_key", (("to", "2"),),
         "a key during the resolve: the panel's focus from 1 to 2"),
        ("no panel on the fixture", "list_artist", (("came", "1 why=no_panel"),),
         "a click on an artist: no panel shows the playlist"),
        ("an album's column in Rows with no link (K3)", "rows_album", (("came", "1 why=no_album_link"),),
         "a click on Rows' Album column: no link on the album"),
        ("a Show without the new track", "list_added", (("count", "52"), ("count_ok", "0"), ("focus_ok", "0")),
         "a track just added: the focus not on the track alone, 52 tracks, not the index's 53")):
    check("search flow plain links: " + named, sf_evidence(SF_PLAIN_LINKS, sf_then(SF_PLAIN, sf_link(case, *edits))), [why])
check("search flow plain links: a build from before K3 fails",
      sf_evidence(SF_PLAIN_LINKS, sf_then(SF_PLAIN, pf_drop("case=rows_album "))), ["no rows_album line"])
check("search flow: the shell's links' evidence", sf_evidence(SF_SHELL_LINKS, SF_SHELL_EVENTS),
      ["4 cases; 1 Show by a click, 812 ms after it, the double-click interval 500 ms; the Show 312.5 ms after the wait "
       "with Local's corpus let go, longest pass 11.20 ms"])
for named, case, edits, why in (
        ("a shell that never shows its Playlist page", "page", (("reach", "page why=no_playlist_page"),),
         "the Playlist page: the shell didn't show its Playlist page (a JL Shell from before its Browser page's follow rule?)"),
        ("the Browser page left behind", "held", (("page", "0"), ("responder", "other")),
         "the same artist again: the Browser page not up, the focus in other, not browser"),
        ("a page taken for nothing", "unknown", (("page_stays", "0"),), "a key no track has: the Playlist page gone")):
    check("search flow shell links: " + named, sf_evidence(SF_SHELL_LINKS, sf_then(SF_SHELL_EVENTS, sf_link(case, *edits))), [why])
check("search flow: the split link's evidence", sf_evidence(SF_SPLIT_LINK, SF_SPLITLOCAL),
      ["an album in both Library and Elsewhere, 52 of 52 tracks"])
check("search flow: an artist's, with no album in both", sf_evidence(SF_SPLIT_LINK, sf_then(SF_SPLITLOCAL, pf_field(
    "search_flow_link", "kind", "artist", "case=container "))), ["an artist in both Library and Elsewhere, 52 of 52 tracks"])
check("search flow: one source's tracks alone fail it", sf_evidence(SF_SPLIT_LINK, sf_then(SF_SPLITLOCAL, sf_link(
    "container", ("count", "12"), ("count_ok", "0")))), ["a navigation to an album or an artist: 12 tracks, not the index's 52"])
SF_SPLIT_NONE = sf_then(SF_SPLITLOCAL, pf_field("search_flow_link", "spans", "0", "case=container "))
check("search flow: nothing in both says so", sf_evidence(SF_SPLIT_LINK, SF_SPLIT_NONE),
      ["NOT TESTED: no album and no artist of the corpus has tracks in both Library and Elsewhere; an album in one of them "
       "came with 52 of 52 tracks"])
check("search flow: and isn't called a pass", sf_case(SF_SPLIT_NONE), "pass; not tested: " + SF_SPLIT_LINK)
check("search flow: a failure beside it is one", sf_case(sf_then(SF_SPLIT_NONE, sf_link("container", ("came", "0")))),
      "fail: " + SF_SPLIT_LINK)
with tempfile.TemporaryDirectory() as folder:
    none_there = sf_copy(folder, SF_SPLIT_NONE)
    check_true("search flow: nor in the report's table",
               "| %s | not tested | NOT TESTED: no album" % SF_SPLIT_LINK in report.search_flow_report(none_there))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-verdict", none_there], stdout=subprocess.PIPE,
                          text=True)
    check("search flow: the command says it and exits 0", (done.returncode, done.stdout),
          (0, "pass; not tested: %s\n" % SF_SPLIT_LINK))
    check("search flow: so does the label report", report.search_flow_lines(report.load_launches(folder, "flowok")[0])[-2],
          "- search_flow r1 app: pass; not tested: %s." % SF_SPLIT_LINK)
with tempfile.TemporaryDirectory() as folder:
    links_report = report.search_flow_report(sf_copy(folder))
check_true("search flow: the report's links, a row a case",
           "| a click on an album | 1 | 1 | 560.4 | 14 | 14 | browser | - |" in links_report and
           "| a click on a heading | 1 | 1 | 571.9 | 14 | 14 | browser | 7.40 |" in links_report)
# S43 (K2): the Instant launch (plan "instant": 1): flowok's begin and end with the Instant steps between them, and each
# settle's line with the panel's flush on main after its Show.
SF_INSTANT_FILL = ("Instant: a text fills the Browser 300 ms after its last key, in Local's order, once, with the results "
                   "never covering; an edit and back fills it again")
SF_INSTANT_KEYS = ("Instant: Return and Backspace write nothing, Down shows what is pending at once and goes to the first row, "
                   "unless the focus left the field, Esc drops it")
SF_INSTANT_OVER = ("Instant: over 15,000 hits nothing is written, the results cover, the line ends in \"to show\" and Return "
                   "shows them")
SF_INSTANT_HELD = ("Instant: nothing is written while an input method composes, nor once the user clicked in the Browser or "
                   "moved the focus there")
SF_INSTANT_PASSES = ("Instant: the passes of the settles near the ceiling: CPU and waits < 16 ms, wall < 33 ms "
                     "(S41)")
SF_INSTANT_COST = "Instant: at 15,000 hits a Show and the panel's refresh take under 8 ms, from the texts near it"
SF_INSTANT_ALL = [SF_RAN, SF_INSTANT_FILL, SF_INSTANT_KEYS, SF_INSTANT_OVER, SF_INSTANT_HELD, SF_INSTANT_PASSES,
                  SF_INSTANT_COST]
check("search flow: the Instant check names the report holds",
      ([what for what, _ in report.FLOW_INSTANTS], report.SEARCH_INSTANT_PASSES, report.SEARCH_INSTANT_COST),
      ([SF_INSTANT_FILL, SF_INSTANT_KEYS, SF_INSTANT_OVER, SF_INSTANT_HELD], SF_INSTANT_PASSES, SF_INSTANT_COST))


def sf_instant(lines):
    out = []
    now = [2100000000]

    def step(name, fields):
        now[0] += 10000000
        out.append("# search_flow_step\t%d\tindex=0 step=%s ok=1 playing=0 guard_stops=0 %s" % (now[0], name, fields))

    def settle(case, hits, show_ms, wait=301.0):
        now[0] += 400000000
        out.append("# search_flow_settle\t%d\tindex=0 case=%s ok=1 hits=%d count=%d shows=1 order_ok=1 origin_ok=1 wait_ms=%.1f "
                   "resolve_ms=20.0 hash_us=150.0 hash_tracks=%d show_ms=%.3f busy_max_ms=6.20 passes=40 judged_max_ms=5.20 "
                   "unpaged_max_ms=5.20 busy_cpu_ms=5.00 sampler=1" % (now[0], case, hits, hits, wait, hits, show_ms))
        flush = now[0] + int(show_ms * 1000000)
        out.append("%d\tcb_flush_b\t259\t0\t0\t0" % flush)
        out.append("%d\tdelta_e\t259\t1\t0\t%d" % (flush + 1000000, hits))
        out.append("%d\tcb_flush_e\t259\t0\t0\t0" % (flush + 3000000))
        return "came=1 shows=1 count_ok=1 origin_ok=1 order_ok=1 wait_ms=%.1f" % wait

    for line in lines:
        if line.startswith("# trial_begin\t"):
            out.append(line.replace(" shell=0", " shell=0 split_plan=0 split_local=0 instant_plan=1 search_mode=1"))
            out.append("# search_flow_instant_texts\t2090000000\tindex=0 candidates=40 ceiling=15000 fill_hits=9000 "
                       "other_hits=8000 near_hits=14000 over_hits=52000")
            step("instant_fill", settle("fill", 9000, 2.0) + " waited=1 covers=0 uncovered=1 field=1")
            step("instant_again", "shows=0 kept=1")
            step("instant_edit_back", settle("edit_back", 9000, 2.0) + " back=1 same_tracks=1 waited=1")
            step("instant_return", "returned=1 shows=0 kept=1 first_row=1")
            step("instant_back", "focused=1 shows=0 kept=1 field=1 covers=0")
            step("instant_keys", settle("keys", 8000, 2.0) + " waited=1 covers=0 field=1")
            settle("down", 9000, 2.0, 61.0)
            step("instant_down", "pending=1 down=1 at_once=1 shows=1 count_ok=1 first_row=1")
            step("instant_left", "down=1 left=1 shows=1 count_ok=1 away=1")
            step("instant_esc", "pending=1 shows=0 kept=1 empty=1")
            step("instant_over", "hits=52000 settled=1 shows=0 kept=1 covers=1 to_show=1 return_shown=1 return_shows=1 "
                 "count_ok=1 uncovered=1 first_row=1")
            for turn, show_ms in enumerate((4.6, 2.0, 5.0, 2.0, 4.8)):
                settle("near_between" if turn % 2 else "near", 9000 if turn % 2 else 14000, show_ms)
            step("instant_near", "turns=5 turns_ok=5 hits=14000")
            step("instant_ime", "pending=1 marked=1 marked_shows=0 none_pending=1 still_marked=1 committed=1 waited=1 " +
                 settle("ime", 9000, 2.0))
            step("instant_mouse", "settled=1 ran=1 counted=1 shows=0 kept=1 focus=browser")
            step("instant_focus", "settled=1 ran=1 shows=0 kept=1 focused=1")
        elif out and any(l.startswith("# trial_begin\t") for l in out) and not line.startswith(
                ("# trial_end\t", "# trial\t", "# search_idle\t")):
            continue
        else:
            out.append(line)
    return out


SF_INSTANT = sf_events(sf_instant)


def sf_in(*edits):
    return lambda f: (SF_INSTANT(f), [edit(f) for edit in edits])


def sf_step_wrong(step, **fields):
    """A step that failed, with those fields."""
    return [pf_field("search_flow_step", key, value, "step=%s " % step) for key, value in dict(ok="0", **fields).items()]


with tempfile.TemporaryDirectory() as folder:
    instant_checks = report.search_flow_checks(report.verdict_launch(sf_copy(folder, SF_INSTANT)))
    check("search flow: the Instant launch's checks", [what for what, _, _ in instant_checks], SF_INSTANT_ALL)
    check("search flow: and they all pass", [(what, passed) for what, passed, _ in instant_checks if not passed], [])
check("search flow: the Instant launch passes", sf_case(SF_INSTANT), "pass")
check("search flow: its run names the mode", sf_evidence(SF_RAN, SF_INSTANT),
      ["ended ok; embedded Browser; mode 1, engine own; Instant"])
check("search flow: the fills' evidence", sf_evidence(SF_INSTANT_FILL, SF_INSTANT),
      ["a text at once (301 ms after the last key); no second Show; an edit and back (301 ms after the last key); a key every "
       "80 ms (301 ms after the last key); near the ceiling (14,000 hits)"])
check("search flow: a Show too soon fails", sf_evidence(SF_INSTANT_FILL, sf_in(*sf_step_wrong("instant_fill", waited="0"))),
      ["a text at once: not shown 300 ms after the last key"])
check("search flow: and fails the launch", sf_case(sf_in(*sf_step_wrong("instant_fill", waited="0"))),
      "fail: " + SF_INSTANT_FILL)
check("search flow: a text that covered fails", sf_evidence(SF_INSTANT_FILL, sf_in(
    *sf_step_wrong("instant_fill", covers="2"))), ["a text at once: covers 2, not 0"])
check("search flow: two Shows for one text fail", sf_evidence(SF_INSTANT_FILL, sf_in(
    *sf_step_wrong("instant_edit_back", shows="2"))), ["an edit and back: shows 2, not 1"])
check("search flow: a Return that wrote fails", sf_evidence(SF_INSTANT_KEYS, sf_in(
    *sf_step_wrong("instant_return", shows="1", kept="0"))), ["Return: the Browser changed, shows 1, not 0"])
check("search flow: Down with no settle pending fails", sf_evidence(SF_INSTANT_KEYS, sf_in(
    *sf_step_wrong("instant_down", pending="0", shows="0"))), ["Down: no settle pending at the key, shows 0, not 1"])
check("search flow: Down that only waited for the timer fails", sf_evidence(SF_INSTANT_KEYS, sf_in(
    *sf_step_wrong("instant_down", at_once="0"))), ["Down: not shown at the key"])
check("search flow: Down that took the focus back fails", sf_evidence(SF_INSTANT_KEYS, sf_in(
    *sf_step_wrong("instant_left", away="0"))), ["Down, then the focus elsewhere: the focus taken to the Browser"])
check("search flow: results that came up between two keys fail", sf_evidence(SF_INSTANT_FILL, sf_in(
    *sf_step_wrong("instant_keys", covers="1"))), ["a key every 80 ms: covers 1, not 0"])
check("search flow: a Show under the focus fails", sf_evidence(SF_INSTANT_HELD, sf_in(
    *sf_step_wrong("instant_focus", shows="1", kept="0"))), ["the focus in the Browser: the Browser changed, shows 1, not 0"])
check("search flow: Esc that let it write fails", sf_case(sf_in(*sf_step_wrong("instant_esc", shows="1"))),
      "fail: " + SF_INSTANT_KEYS)
check("search flow: a text over the ceiling that filled fails", sf_evidence(SF_INSTANT_OVER, sf_in(
    *sf_step_wrong("instant_over", shows="1", covers="0"))), ["over the ceiling: the results don't cover, shows 1, not 0"])
check("search flow: no text over the ceiling fails", sf_evidence(SF_INSTANT_OVER, sf_in(edit_file(
    "events-1.tsv", lambda lines: [l if "step=instant_over " not in l else
                                   l.split(" ok=1")[0] + " ok=0 playing=0 guard_stops=0 why=no_text" for l in lines]))),
      ["over the ceiling: no text for it"])
check("search flow: a Show while composing fails", sf_evidence(SF_INSTANT_HELD, sf_in(
    *sf_step_wrong("instant_ime", marked_shows="1"))), ["an input method's text: marked_shows 1, not 0"])
check("search flow: a Show under the user's click fails", sf_evidence(SF_INSTANT_HELD, sf_in(
    *sf_step_wrong("instant_mouse", shows="1", kept="0"))), ["a click in the Browser: the Browser changed, shows 1, not 0"])
check("search flow: an Instant step missing fails", sf_evidence(SF_INSTANT_HELD, sf_in(pf_drop("step=instant_mouse "))),
      ["a click in the Browser: no instant_mouse step"])
for sf_near in ("near", "near_between"):
    check("search flow: a %s settle's pass of 17 ms of CPU and waits fails" % sf_near, sf_case(sf_in(
        pf_field("search_flow_settle", "judged_max_ms", "17.00", "case=%s " % sf_near))), "fail: " + SF_INSTANT_PASSES)
    check_true("search flow: and names the %s settle" % sf_near, "a pass of 17.00 ms of CPU and waits (settle %s:" % sf_near in
               sf_evidence(SF_INSTANT_PASSES, sf_in(
                   pf_field("search_flow_settle", "judged_max_ms", "17.00", "case=%s " % sf_near)))[0])
def sf_settle_passes(blocked):
    """Every settle's longest pass 11 ms by the clock with 6 ms of CPU, so much of the rest blocked."""
    fields = {"busy_max_ms": "11.00", "busy_cpu_ms": "6.00 busy_blocked_ms=" + blocked, "judged_max_ms": "11.00"}
    return sf_in(edit_file("events-1.tsv", lambda lines: [" ".join(
        "%s=%s" % (w.split("=")[0], fields[w.split("=")[0]]) if w.split("=")[0] in fields else w for w in l.split(" "))
        if l.startswith("# search_flow_settle\t") else l for l in lines]))


check("search flow: settles that wait for the window server pass, the wait counted", sf_case(sf_settle_passes("4.60")), "pass")
check("search flow: time off the CPU that no wait counts fails", sf_evidence(SF_INSTANT_PASSES, sf_settle_passes("0.00"))[0]
      .split(";")[0], "the settles' longest passes a median 5.00 ms off the CPU and not in a counted wait, over 4")
check_true("search flow: another settle's pass is said, not judged", "; not judged, longest pass: " in sf_evidence(
    SF_INSTANT_PASSES, sf_in(pf_field("search_flow_settle", "judged_max_ms", "17.00", "case=keys ")))[0] and
    sf_case(sf_in(pf_field("search_flow_settle", "judged_max_ms", "17.00", "case=keys "))) == "pass")
def sf_settle_saves(*saves):
    """Every settle with no state save of macOS's, then the first judged ones with these (count, longest in ms)."""
    left = list(saves)

    def lines_of(lines):
        out = []
        for l in lines:
            if l.startswith("# search_flow_settle\t"):
                count, longest = left.pop(0) if "case=near" in l and left else (0, 0)
                l += " state_saves=%d state_save_max_ms=%.2f" % (count, longest)
            out.append(l)
        return out
    return sf_in(edit_file("events-1.tsv", lines_of))


check_true("search flow: a state save of macOS's is said", "; macOS saved its windows' state once, 21.02 ms at most, left out; "
           "not judged" in sf_evidence(SF_INSTANT_PASSES, sf_settle_saves((1, 21.02)))[0])
check_true("search flow: and two are counted", "macOS saved its windows' state 3 times, 25.90 ms at most" in sf_evidence(
    SF_INSTANT_PASSES, sf_settle_saves((1, 21.02), (2, 25.9)))[0])
check_true("search flow: with none nothing is said of it", "macOS saved" not in sf_evidence(
    SF_INSTANT_PASSES, sf_settle_saves())[0])
check("search flow: no settle lines fail", sf_case(sf_in(pf_drop("# search_flow_settle\t"))),
      "fail: %s; %s" % (SF_INSTANT_PASSES, SF_INSTANT_COST))
check("search flow: the ceiling's cost, in proportion", sf_evidence(SF_INSTANT_COST, SF_INSTANT),
      ["14,000 hits: Show 4.60 ms, refresh 1.00 ms (draw and commit 2.00 ms); 14,000 hits: Show 5.00 ms, refresh 1.00 ms (draw "
       "and commit 2.00 ms); 14,000 hits: Show 4.80 ms, refresh 1.00 ms (draw and commit 2.00 ms): a median 6.21 ms at 15,000"])
check("search flow: a flush that refreshed nothing says nothing of it", sf_evidence(SF_INSTANT_COST, sf_in(
    pf_drop("\tdelta_e\t259\t1\t0\t14000"))), ["; ".join(["a Show with no refresh after it"] * 3)])
SF_INSTANT_SLOW = sf_in(edit_file("events-1.tsv", lambda lines: [
    " ".join("show_ms=9.000" if w.startswith("show_ms=") else w for w in l.split(" ")) if " case=near " in l else l
    for l in lines]))
check("search flow: a Show of 9 ms near the ceiling fails", sf_case(SF_INSTANT_SLOW), "fail: " + SF_INSTANT_COST)
check_true("search flow: and says the ceiling that fits", sf_evidence(SF_INSTANT_COST, SF_INSTANT_SLOW)[0].endswith(
    "a median 10.71 ms at 15,000; the ceiling that fits is about 11,000"))
check("search flow: a text far from the ceiling says nothing of it", sf_evidence(SF_INSTANT_COST, sf_in(edit_file(
    "events-1.tsv", lambda lines: [l.replace("case=near ok=1 hits=14000", "case=near ok=1 hits=7000") for l in lines]))),
      ["the text nearest the ceiling has 7,000 hits, under 7,500"])
check("search flow: Instant read as Preview fails the run", sf_evidence(SF_RAN, sf_in(
    pf_field("trial_begin", "search_mode", "0"))), ["search_mode 0, not 1 as pinned"])
check("search flow: a Preview launch that read Instant fails the run", sf_evidence(SF_RAN, pf_field(
    "trial_begin", "shell", "0 instant_plan=0 search_mode=1")), ["search_mode 1, not 0 as pinned"])
check("search flow: one that read Preview passes", sf_case(pf_field("trial_begin", "shell", "0 instant_plan=0 search_mode=0")),
      "pass")


def instant_plan(folder):
    path = os.path.join(folder, "plan.json")
    with open(path, encoding="utf-8") as f:
        plan = json.load(f)
    plan["trials"][0]["instant"] = 1
    plan.setdefault("pin_settings", {})["search_mode"] = 1
    with open(path, "w", encoding="utf-8") as f:
        json.dump(plan, f)


check("search flow: an Instant plan on a probe from before it fails", sf_case(instant_plan),
      "fail: " + "; ".join(SF_INSTANT_ALL))
with tempfile.TemporaryDirectory() as folder:
    copied = sf_copy(folder, SF_INSTANT)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-report", copied], stdout=subprocess.PIPE,
                          text=True)
    check_true("search flow: the Instant launch's table, a row a settle",
               "| near | 1 | 14000 | 301.0 | 20.0 | 150.0 | 4.600 | 1.000 | 3.000 | 6.20 | 5.20 |" in done.stdout)
    check_true("search flow: and its texts", "hits 9000 and 8000, near the ceiling 14000, over it 52000." in done.stdout)
check("search idle: a search flow launch ran it on purpose",
      report.search_idle_flags([report.verdict_launch(os.path.join(FIXTURES, SF_OK))]), [])

with tempfile.TemporaryDirectory() as folder:
    copied = sf_copy(folder)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-verdict", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search flow: the command prints pass", (done.returncode, done.stdout), (0, "pass\n"))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-report", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search flow: the report exits 0", done.returncode, 0)
    check_true("search flow: its table has every check", all("| %s | pass |" % what in done.stdout for what in
                                                              (SF_RAN, SF_TYPING, SF_GROUPS, SF_SECTIONS, SF_GLASS, SF_STRIP,
                                                               SF_FOCUS, SF_SHOW, SF_UNCOVER, SF_UNDO, SF_VERBS, SF_ROW_DRAG,
                                                               SF_EMPTY, SF_FORK, SF_DRAG, SF_FIND, SF_DRAW)))
    check_true("search flow: a row per verb", "| Return on the first album | 1 | 9 | 14 | 14 | 33.10 | 12.00 | 1, 1 |" in
               done.stdout and "| Q on the first track | 1 | 3 | 1 | 1 | 0.70 | - | - |" in done.stdout)
    check_true("search flow: and a row per Show", done.stdout.count("\n| 1") >= 5 and "| 13 | 61,000 |" in done.stdout)
    check_true("search flow: a row per pick's sections", "| window | 1 | 60000 | 1 | 1 | 0.00 | 4 | 3 | 3 | 0 | 0 | 1 | 1 "
               "| 9.40 | 1 |" in done.stdout and "| 7 | 1 | 507 | 1 | 1 | 0.00 | 4 | 3 | 2 | 0 | 0 | 1 | 1 | 6.80 | 1 |"
               in done.stdout)
    check_true("search flow: and the PNGs", "PNGs: search-sections-light.png 1200x1400, window, Glass off; "
               "search-sections-dark.png 1200x1400, window, Glass off; search-sections-glass.png 1200x1400, window, Glass on."
               in done.stdout)
    pf_field("search_flow_step", "ok", "0", "step=fork")(copied)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-flow-verdict", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search flow: a fail exits 2", (done.returncode, done.stdout), (2, "fail: " + SF_FORK + "\n"))
    launches_here, _ = report.load_launches(folder, "flowok")
    check("search flow: the label report says so", report.search_flow_lines(launches_here)[-2],
          "- search_flow r1 app: FAIL: " + SF_FORK + ".")


# The search stream trial (U3-2): streamok passes; each failing case is a copy with one thing broken.
SS_OK = "streamok.search_stream.r1.app.a1"
SS_RAN = "The stream trial ran: Local and the three stream fakes, every step"
SS_PAGES = "Pages at 50, 200 and 1000 ms: every row of the last text drawn"
SS_FRAMES = "No filled row moves"
SS_CANCEL = "A cancelled stream delivers nothing more"
SS_ONCE = "Each search ends once"
SS_ERROR = "An error stays on its source"
SS_PARTIAL = "An ended source keeps or collapses its slots as S40 says"
SS_ENTER = "Enter-only waits for Return"
SS_SINGLE = "A Single source plays one track"
SS_ALBUM = "A fake's album shows its tracks"
SS_LIST = "A fake's track row plays its section"
SS_SOURCE = "A source's own radio, album and artist"
SS_SECTIONS = "Sections while streaming: each pass's CPU and waits < 16 ms and wall < 33 ms (S41)"
SS_ALL = [SS_RAN, SS_PAGES, SS_FRAMES, SS_CANCEL, SS_ONCE, SS_ERROR, SS_PARTIAL, SS_ENTER, SS_SINGLE, SS_ALBUM, SS_LIST,
          SS_SOURCE, SS_SECTIONS]


def ss_case(*changes):
    with tempfile.TemporaryDirectory() as folder:
        copied = sf_copy(folder, name=SS_OK)
        for change in changes:
            change(copied)
        return report.search_stream_verdict(copied)


def ss_evidence(what, *changes):
    with tempfile.TemporaryDirectory() as folder:
        copied = sf_copy(folder, name=SS_OK)
        for change in changes:
            change(copied)
        return [evidence for check_what, _, evidence in report.search_stream_checks(report.verdict_launch(copied))
                if check_what == what][0]


def ss_step(step, *fields):
    """A step's line with each (field, value) set."""
    def change(folder):
        for field, value in fields:
            pf_field("search_stream_step", field, value, "step=%s " % step)(folder)
    return change


def ss_frames(step, *fields, try_=1):
    """A step's frames line with each (field, value) set."""
    def change(folder):
        for field, value in fields:
            pf_field("search_stream_frames", field, value, "step=%s try=%s " % (step, try_))(folder)
    return change


def ss_twice(step, *fields, frames=(), drop=""):
    """The step typed twice: its lines once more as try 2, and the first try's step line with fields set, its frames line
    with frames. drop: a kind of line the first try lacks."""
    def again(lines):
        out = []
        for l in lines:
            if l.startswith("# search_stream_") and " step=%s try=1 " % step in l or " step=%s part=" % step in l:
                if not (drop and l.startswith("# search_stream_%s\t" % drop)):
                    out.append(l)
                out.append(l.replace(" try=1 ", " try=2 "))
            else:
                out.append(l)
        return out

    def change(folder):
        edit_file("events-1.tsv", again)(folder)
        for field, value in fields:
            pf_field("search_stream_step", field, value, "step=%s try=1 " % step)(folder)
        ss_frames(step, *frames)(folder)
    return change


def ss_drop_step(step):
    return edit_file("events-1.tsv", lambda lines: [
        l for l in lines if not (l.startswith("# search_stream_step\t") and "step=%s " % step in l)])


def ss_pass(step, part, **fields):
    """A part's line with each field set."""
    def change(folder):
        for field, value in fields.items():
            pf_field("search_stream_sections", field, value, "step=%s part=%s " % (step, part))(folder)
    return change


check("search stream: streamok passes", ss_case(), "pass")
with tempfile.TemporaryDirectory() as folder:
    check("search stream: its checks", [what for what, _, _ in report.search_stream_checks(
        report.verdict_launch(sf_copy(folder, name=SS_OK)))], SS_ALL)

# The trial ran.
for what, change, words in (
        ("an unfinished trial", pf_field("trial_end", "status", "not_warm"), "ended not_warm"),
        ("a probe from before it", pf_field("trial_begin", "stream_plan", "0"), "the probe didn't read the plan's stream"),
        ("the search host trial's fakes", pf_field("trial_begin", "fake", "plain"), "the fake sources plain, not stream"),
        ("Browsing off", pf_field("trial_begin", "mode", "0"), "Browsing not on"),
        ("the core engine", pf_field("trial_begin", "engine", "0"), "not the own engine"),
        ("Instant", pf_field("trial_begin", "search_mode", "1"), "not Preview"),
        ("no element", pf_field("trial_begin", "element", "0"), "no jl_search element"),
        ("another order of the sources", pf_field("search_stream_sources", "order", "Fake_A,Local,Fake_B,Fake_C"),
         "the sources Fake_A,Local,Fake_B,Fake_C"),
        ("a cold start", pf_field("search_stream_sources", "warm", "0"), "Local not warm")):
    check("search stream: %s fails the run" % what, (ss_case(change), ss_evidence(SS_RAN, change)), ("fail: " + SS_RAN, words))
# Who the host read the fakes to be: u32stream1, whose fakes were built over what the spec had set at dlopen, read the
# defaults.
for field, value, words in (
        ("a_kinds", "track", "the host read Fake A with kinds track, not track,album"),
        ("a_resolve", "0", "the host read Fake A with resolve 0, not 1"),
        ("b_enter", "0", "the host read Fake B with enter 0, not 1"),
        ("b_kinds", "track,album", "the host read Fake B with kinds track,album, not track"),
        ("c_single", "0", "the host read Fake C with single 0, not 1"),
        ("c_debounce", "0", "the host read Fake C with debounce 0, not 400")):
    change = pf_field("search_stream_sources", field, value)
    check("search stream: the host read another %s" % field, (ss_case(change), ss_evidence(SS_RAN, change)),
          ("fail: " + SS_RAN, words))
SS_UNREAD = edit_file("events-1.tsv", lambda lines: [re.sub(r" a_kinds=.*", "", l) if l.startswith(
    "# search_stream_sources\t") else l for l in lines])
check("search stream: a probe that doesn't say what the host read", ss_case(SS_UNREAD), "fail: " + SS_RAN)
check("search stream: each of its 15 fields missed", ss_evidence(SS_RAN, SS_UNREAD).count("the host read Fake "), 15)
check("search stream: a missing step fails the run and its own check", ss_case(ss_drop_step("stream_list")),
      "fail: %s; %s; %s" % (SS_RAN, SS_ONCE, SS_LIST))
check("search stream: a launch with no stream in its plan", ss_case(pf_field("trial_begin", "stream_plan", "0"), edit_file(
    "plan.json", lambda lines: [l.replace(', "stream": 1', "") for l in lines])), "fail: " + SS_RAN)

# Pages.
check("search stream: a row of the last page not drawn", ss_case(ss_step("stream_pages_200", ("a_filled", "6"), ("ok", "0"))),
      "fail: " + SS_PAGES)
check("search stream: and which", ss_evidence(SS_PAGES, ss_step("stream_pages_200", ("a_filled", "6"), ("ok", "0"))),
      "stream_pages_200: a_filled 6, not 7")
check("search stream: the probe's own word counts", ss_evidence(SS_PAGES, ss_step("stream_pages_50", ("ok", "0"))),
      "stream_pages_50: the probe's word is not ok")
check("search stream: playing fails a step", ss_case(ss_step("stream_pages_50", ("playing", "1"))), "fail: " + SS_PAGES)

# No filled row moves: each judged count alone, the soft ones never.
SS_FRAMES_LINE = "search_stream_frames"
for field, words in (("moved", "1 moved"), ("id_changed", "1 changed their row"), ("gone", "1 went"),
                     ("source_moved", "1 moved or went as a source came, went or grew")):
    change = lambda folder, field=field: (pf_field(SS_FRAMES_LINE, field, "1", "step=stream_error ")(folder),
                                          pf_field(SS_FRAMES_LINE, "first_move", "Fake_C/tracks/0/502.0/480.0",
                                                   "step=stream_error ")(folder))
    check("search stream: a filled row that %s" % field, ss_case(change), "fail: " + SS_FRAMES)
    check_true("search stream: and where (%s)" % field, ss_evidence(SS_FRAMES, change).startswith(
        "stream_error: %s (first: Fake C/tracks/0/502.0/480.0); moved, not judged: " % words))
check_true("search stream: a list that grew over a later source's filled rows", ss_evidence(SS_FRAMES, ss_frames(
    "stream_pages_200", ("source_moved", "4"), ("first_move", "Fake_C/tracks/0/480.0/458.0"))).startswith(
        "stream_pages_200: 4 moved or went as a source came, went or grew (first: Fake C/tracks/0/480.0/458.0); "))
check("search stream: and at the Return's own line", ss_case(ss_frames("stream_enter_return", ("source_moved", "1"))),
      "fail: " + SS_FRAMES)
for what, step, fields, words in (
        ("its own source's end in another step", "stream_album", (("own_moved", "2"), ("own_by", "Fake_A:2")),
         "stream_album: 2 moved up at their own source's end (Fake A)"),
        ("Local's own end in the step for Fake A's", "stream_collapse", (("own_moved", "5"), ("own_by", "Local:1,Fake_A:4")),
         "stream_collapse: 1 moved up at their own source's end (Local)"),
        ("one whose source isn't said", "stream_pages_50", (("own_moved", "1"),),
         "stream_pages_50: 1 moved up at their own source's end (-)")):
    change = ss_frames(step, *fields)
    check("search stream: %s moved a filled row" % what, ss_case(change), "fail: " + SS_FRAMES)
    check_true("search stream: and says so (%s)" % what, ss_evidence(SS_FRAMES, change).startswith(words + " (first: "))
check("search stream: a probe with no such count isn't a pass", ss_case(edit_file("events-1.tsv", lambda lines: [
    l.replace(" source_moved=0", "") for l in lines])), "fail: " + SS_FRAMES)
check("search stream: no redraw seen isn't a pass", ss_case(pf_field(SS_FRAMES_LINE, "refreshes", "0", "step=stream_keep ")),
      "fail: " + SS_FRAMES)
check("search stream: nor no filled row", ss_case(pf_field(SS_FRAMES_LINE, "filled", "0", "step=stream_keep ")),
      "fail: " + SS_FRAMES)
for step in ("stream_enter", "stream_enter_return"):
    check("search stream: nor no frames line (%s)" % step, ss_case(edit_file("events-1.tsv", lambda lines, step=step: [
        l for l in lines if not (l.startswith("# search_stream_frames\t") and "step=%s " % step in l)])), "fail: " + SS_FRAMES)
SS_SOFT = (pf_field("search_stream_soft", "stale_moved", "9", "step=stream_pages_50 "),
           pf_field("search_stream_soft", "cause", "other:9", "step=stream_pages_50 "))
check("search stream: a stale row that moved isn't judged", ss_case(*SS_SOFT), "pass")
check_true("search stream: but said, with its cause", "9 placeholders, 9 stale rows (collapse 9, other 9; collapsed: Fake A "
           "9), 2 Show all at their own source's end" in ss_evidence(SS_FRAMES, *SS_SOFT))
check_true("search stream: and what the Return moved", ss_evidence(SS_FRAMES).endswith(
    "; at the Return 6 lines moved, 132.0 pt at most"))

# Cancel.
for what, fields, words in (
        ("a late page taken", (("late_taken", "1"), ("ok", "0")), "late_taken 1, not 0"),
        ("late pages while typing alone", (("late_after_key", "0"), ("ok", "0")),
         "no late page offered after the key, so none was refused"),
        ("a stale row out of its place", (("stale_kept", "0"), ("ok", "0")), "stale_kept 0, not 1"),
        ("the new text's rows elsewhere", (("filled_in", "0"), ("ok", "0")), "filled_in 0, not 1"),
        ("no stale row seen", (("stale_refreshes", "0"),), "no stale row seen"),
        ("a key before the second page", (("second_page", "0"), ("ok", "0")), "second_page 0, not 1"),
        ("a contract blind to the late page", (("violations", "none"),), "the contract didn't see the late page")):
    change = ss_step("stream_cancel", *fields)
    check("search stream: %s" % what, ss_evidence(SS_CANCEL, change), words)
    check_true("search stream: %s fails" % what, SS_CANCEL in ss_case(change))

# A source's own radio, album and artist (S50, S51).
for what, step, field, value, words in (
        ("the provider's id in the origin", "source_radio", "id_absent", "0", "source_radio: id_absent 0, not 1"),
        ("the radio in the search view's style", "source_radio", "kinds_ok", "0", "source_radio: kinds_ok 0, not 1"),
        ("the style left after an undo", "source_radio", "undo_kind", "radio", "source_radio: undo_kind radio, not search"),
        ("a radio item grey while signed in", "source_menu", "enabled", "0", "source_menu: enabled 0, not 1"),
        ("a sorted radio in the search view's style", "source_sorted", "sort_kind", "search",
         "source_sorted: sort_kind search, not radio"),
        ("a radio with a track removed still one", "source_sorted", "less_kind", "radio",
         "source_sorted: less_kind radio, not search"),
        ("a late radio over a newer Show", "source_late", "kept", "0", "source_late: kept 0, not 1"),
        ("a failure with no word", "source_failed", "line_ok", "0", "source_failed: line_ok 0, not 1"),
        ("a failure that wrote the Browser", "source_failed", "kept", "0", "source_failed: kept 0, not 1"),
        ("an album link to another list", "source_album", "list_ok", "0", "source_album: list_ok 0, not 1"),
        ("a link to an offline source that stopped there", "source_offline", "to_local", "0",
         "source_offline: to_local 0, not 1"),
        ("a saved radio with no mark", "source_save", "marked", "0", "source_save: marked 0, not 1"),
        ("a link to a source signed out", "source_signed_out", "to_local", "0", "source_signed_out: to_local 0, not 1"),
        ("the probe's own no", "source_artist", "ok", "0", "source_artist: the probe's word is not ok")):
    change = pf_field("search_stream_source", field, value, "step=%s " % step)
    check("search stream: %s" % what, ss_evidence(SS_SOURCE, change), words)
    check("search stream: %s fails" % what, ss_case(change), "fail: " + SS_SOURCE)
check("search stream: a source step missing", ss_evidence(SS_SOURCE, edit_file("events-1.tsv", lambda lines: [
    l for l in lines if "step=source_artist " not in l])), "no source_artist step")

# Each search ends once.
for what, step, fields, words in (
        ("a search with two ends or none", "stream_pages_50", (("done_once", "0"),), "stream_pages_50: done_once 0, not 1"),
        ("one that never ended", "stream_list", (("settled", "0"),), "stream_list: settled 0, not 1"),
        ("a late page taken anywhere", "stream_error", (("late_taken", "2"),), "stream_error: late_taken 2, not 0"),
        ("a page after a cancel from a source that isn't racy", "stream_pages_50",
         (("violations", "Fake_C.page_after_cancel:1"),), "stream_pages_50: Fake C.page after cancel 1"),
        ("another rule broken in the cancel step", "stream_cancel",
         (("violations", "Fake_A.page_after_cancel:2,Fake_A.extra_completion:1"),), "stream_cancel: Fake A.extra completion 1"),
        ("Fake A's late page outside the cancel step", "stream_keep", (("violations", "Fake_A.page_after_cancel:1"),),
         "stream_keep: Fake A.page after cancel 1"),
        ("the Return's search with no end", "stream_enter", (("done_once", "0"),), "stream_enter: done_once 0, not 1"),
        ("a rule Fake B broke after the Return", "stream_enter", (("violations", "Fake_B.extra_completion:1"),),
         "stream_enter: Fake B.extra completion 1"),
        ("no search at all", "stream_album", (("tasks", "0"),), "stream_album: no search")):
    change = ss_step(step, *fields)
    check("search stream: %s" % what, ss_evidence(SS_ONCE, change), words)
    check_true("search stream: %s fails" % what, SS_ONCE in ss_case(change))

# An error, a source ended part-filled, Enter-only.
for what, step, where, fields, words in (
        ("no error line", "stream_error", SS_ERROR, (("line_ok", "0"), ("ok", "0")), "stream_error: line_ok 0, not 1"),
        ("the failed source's row gone", "stream_error", SS_ERROR, (("a_filled", "0"), ("ok", "0")),
         "stream_error: a_filled 0, not 2"),
        ("a failure before any later row", "stream_error", SS_ERROR, (("later_first", "0"), ("ok", "0")),
         "stream_error: later_first 0, not 1"),
        ("another source's rows missing", "stream_error", SS_ERROR, (("c_filled", "1"), ("ok", "0")),
         "stream_error: c_filled 1, not 2"),
        ("slots not as S40 after the error", "stream_error", SS_ERROR, (("rule_ok", "0"), ("ok", "0")),
         "stream_error: rule_ok 0, not 1"),
        ("slots gone though a later source had rows", "stream_keep", SS_PARTIAL, (("rule_ok", "0"), ("ok", "0")),
         "stream_keep: rule_ok 0, not 1"),
        ("a collapse in the keep step", "stream_keep", SS_PARTIAL, (("collapse_moved", "3"), ("ok", "0")),
         "stream_keep: collapse_moved 3, not 0"),
        ("the ends in the wrong order", "stream_keep", SS_PARTIAL, (("order_ok", "0"), ("later_first", "0"), ("ok", "0")),
         "stream_keep: order_ok 0, not 1, later_first 0, not 1"),
        ("blanks left with no later row", "stream_collapse", SS_PARTIAL, (("a_blank", "6"), ("ok", "0")),
         "stream_collapse: a_blank 6, not 0"),
        ("no line of it", "stream_enter", SS_ENTER, (("line_ok", "0"), ("ok", "0")), "stream_enter: line_ok 0, not 1"),
        ("searched twice", "stream_enter", SS_ENTER, (("searches_after", "2"), ("ok", "0")),
         "stream_enter: searches_after 2, not 1"),
        ("not searched by the Return", "stream_enter", SS_ENTER, (("searches_after", "0"), ("ok", "0")),
         "stream_enter: searches_after 0, not 1"),
        ("the mark elsewhere", "stream_enter", SS_ENTER, (("marked_local", "0"), ("ok", "0")),
         "stream_enter: marked_local 0, not 1"),
        ("searched by typing, in another step", "stream_pages_1000", SS_ENTER, (("searches_b", "2"),),
         "stream_pages_1000: Fake B searched 2 times by typing")):
    change = ss_step(step, *fields)
    check("search stream: %s" % what, (ss_case(change), ss_evidence(where, change)), ("fail: " + where, words))
SS_NO_COLLAPSE = ss_step("stream_collapse", ("collapse_moved", "0"))
check("search stream: a collapse that moved nothing wasn't one", (ss_case(SS_NO_COLLAPSE), ss_evidence(SS_PARTIAL, SS_NO_COLLAPSE)),
      ("fail: " + SS_PARTIAL, "stream_collapse: nothing moved up"))
SS_NO_OWN = ss_frames("stream_collapse", ("own_moved", "0"), ("own_by", "none"))
check("search stream: nor one that left its own album row", (ss_case(SS_NO_OWN), ss_evidence(SS_PARTIAL, SS_NO_OWN)),
      ("fail: " + SS_PARTIAL, "stream_collapse: no filled row of Fake A's own moved up at its end"))
check_true("search stream: else says how long it had stood there", ss_evidence(SS_PARTIAL).endswith(
    "; 4 filled rows of its own moved up too, 3.1 ms at most after they were drawn"))

# A step typed twice, its first try's events in the other order: the last try says how the step went, every try is judged.
SS_LATE = (("ok", "0"), ("order_ok", "0"), ("later_first", "1"), ("a_blank", "5"), ("collapse_moved", "0"))
SS_AGAIN = ss_twice("stream_collapse", *SS_LATE)
check("search stream: a second try for the order alone passes", ss_case(SS_AGAIN), "pass")
check_true("search stream: and says there were two", "; stream_collapse (2 tries): Fake A ended 440.0 ms before" in ss_evidence(
    SS_PARTIAL, SS_AGAIN))
check_true("search stream: one says one", ss_evidence(SS_PARTIAL).startswith("stream_keep (1 try): "))
for what, where, change, words in (
        ("a filled row that moved in the first try", SS_FRAMES, ss_twice("stream_collapse", *SS_LATE, frames=(("moved", "1"),)),
         "stream_collapse: 1 moved (first: -)"),
        ("a first try with no frames line", SS_FRAMES, ss_twice("stream_collapse", *SS_LATE, drop="frames"),
         "stream_collapse: no frames line"),
        ("a rule broken in the first try", SS_ONCE, ss_twice("stream_collapse", *SS_LATE, (
            "violations", "Fake_C.extra_completion:1")), "stream_collapse: Fake C.extra completion 1"),
        ("a second try after slots not as S40", SS_PARTIAL, ss_twice("stream_collapse", *SS_LATE, ("rule_ok", "0")),
         "stream_collapse: typed again after a try that failed (rule_ok 0, not 1)"),
        ("a second try after one in order", SS_PARTIAL, ss_twice("stream_keep"),
         "stream_keep: typed again after a try that failed (order_ok 1, not 0)"),
        ("the last try out of order too", SS_PARTIAL, lambda folder: (SS_AGAIN(folder), pf_field(
            "search_stream_step", "order_ok", "0", "step=stream_collapse try=2 ")(folder)),
         "stream_collapse: order_ok 0, not 1"),
        ("Fake B typed to in the first try", SS_ENTER, ss_twice("stream_keep", ("order_ok", "0"), ("searches_b", "3")),
         "stream_keep: Fake B searched 3 times by typing"),
        ("a first try with no passes' line", SS_SECTIONS, ss_twice("stream_collapse", *SS_LATE, drop="sections"),
         "no line for stream_collapse typing, stream_collapse after")):
    check("search stream: %s" % what, ss_case(change), "fail: " + where)
    check_true("search stream: and says so: %s" % what, ss_evidence(where, change).startswith(words))
check_true("search stream: a second try that never settled fails", SS_PARTIAL in ss_case(ss_twice(
    "stream_collapse", *SS_LATE, ("settled", "0"))))
check_true("search stream: the second try's line is named", ss_evidence(SS_FRAMES, SS_AGAIN, ss_frames(
    "stream_collapse", ("gone", "1"), try_=2)).startswith("stream_collapse try 2: 1 went (first: -); "))

# The verbs.
for what, step, where, fields, words in (
        ("two tracks from a Single source", "stream_single", SS_SINGLE, (("np_count", "2"), ("list_ok", "0"), ("ok", "0")),
         "stream_single: np_count 2, not 1, list_ok 0, not 1"),
        ("another track", "stream_single", SS_SINGLE, (("item_ok", "0"), ("ok", "0")), "stream_single: item_ok 0, not 1"),
        ("a start the guard had to stop", "stream_single", SS_SINGLE, (("lock_reached", "1"), ("ok", "0")),
         "stream_single: lock_reached 1, not 0"),
        ("more refs than the row", "stream_single", SS_SINGLE, (("refs_ok", "0"), ("ok", "0")),
         "stream_single: refs_ok 0, not 1"),
        ("no row to press", "stream_single", SS_SINGLE, (("gap_ms", "0"), ("pressed", "1 why=no_row"), ("ok", "0")),
         "stream_single: no row for it"),
        ("another album's tracks", "stream_album", SS_ALBUM, (("list_ok", "0"), ("ok", "0")), "stream_album: list_ok 0, not 1"),
        ("an origin with no album", "stream_album", SS_ALBUM, (("entity_ok", "0"), ("ok", "0")),
         "stream_album: entity_ok 0, not 1"),
        ("a Show in two undo points", "stream_album", SS_ALBUM, (("undo", "0"), ("ok", "0")), "stream_album: undo 0, not 1"),
        ("not the row's title", "stream_album", SS_ALBUM, (("label_ok", "0"), ("ok", "0")), "stream_album: label_ok 0, not 1"),
        ("the row alone played from a list", "stream_list", SS_LIST, (("np_count", "1"), ("list_ok", "0"), ("ok", "0")),
         "stream_list: np_count 1, not 8, list_ok 0, not 1"),
        ("a start at another row", "stream_list", SS_LIST, (("start_ok", "0"), ("ok", "0")), "stream_list: start_ok 0, not 1"),
        ("no Play", "stream_list", SS_LIST, (("came", "0"), ("ok", "0")), "stream_list: came 0, not 1")):
    change = ss_step(step, *fields)
    check("search stream: %s" % what, (ss_case(change), ss_evidence(where, change)), ("fail: " + where, words))

# The passes: over S41's CPU rule noted (D561), at the ceiling a fail.
SS_OVER = ss_pass("stream_cancel", "after", busy_max_ms="19.00", busy_cpu_ms="18.20", judged_wall_ms="19.00",
                  judged_cpu_ms="18.20", judged_probe_ms="0.80", judged_max_ms="17.40", unpaged_max_ms="17.40")
check("search stream: a pass over 16 ms of CPU is noted, not failed", ss_case(SS_OVER), "pass; noted: " + SS_SECTIONS)
check("search stream: with the probe's share", ss_evidence(SS_SECTIONS, SS_OVER),
      "a pass of 17.40 ms of CPU and waits (stream_cancel after: wall 19.00 ms at 100.0 ms, CPU 18.20 ms, the probe's own 0.80 "
      "ms, waits 0.00 ms); over it: stream_cancel after 17.40 ms (the probe's own 0.80 left out)")
SS_WALL = ss_pass("stream_cancel", "typing", busy_max_ms="34.10")
check("search stream: a pass at the ceiling fails", ss_case(SS_WALL), "fail: " + SS_SECTIONS)
check_true("search stream: and says so", "a pass of 34.10 ms by the clock, over 33 (stream_cancel typing" in ss_evidence(
    SS_SECTIONS, SS_WALL))
check("search stream: both at once fail", ss_case(SS_OVER, SS_WALL), "fail: " + SS_SECTIONS)
check("search stream: noted beside another check's fail", ss_case(SS_OVER, ss_step("stream_album", ("undo", "0"))),
      "fail: %s; noted: %s" % (SS_ALBUM, SS_SECTIONS))
SS_OFF = edit_file("events-1.tsv", lambda lines: [re.sub(r"busy_cpu_ms=[0-9.]+", "busy_cpu_ms=1.00", l)
                                                  if l.startswith("# search_stream_sections\t") else l for l in lines])
check("search stream: a median off the CPU over 4 ms is noted", ss_case(SS_OFF), "pass; noted: " + SS_SECTIONS)
check("search stream: no sampler on any line fails", (ss_case(edit_file("events-1.tsv", lambda lines: [
    l.replace(" sampler=1", " sampler=0") for l in lines])), ss_evidence(SS_SECTIONS, edit_file("events-1.tsv", lambda lines: [
        l.replace(" sampler=1", " sampler=0") for l in lines]))), ("fail: " + SS_SECTIONS, "no line with sampled waits"))
SS_NO_PART = edit_file("events-1.tsv", lambda lines: [l for l in lines if "step=stream_keep part=typing " not in l])
check("search stream: a part with no line fails", (ss_case(SS_NO_PART), ss_evidence(SS_SECTIONS, SS_NO_PART)),
      ("fail: " + SS_SECTIONS, "no line for stream_keep typing"))

with tempfile.TemporaryDirectory() as folder:
    copied = sf_copy(folder, name=SS_OK)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-stream-verdict", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search stream: the command prints pass", (done.returncode, done.stdout), (0, "pass\n"))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-stream-report", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search stream: the report exits 0", done.returncode, 0)
    check_true("search stream: its table has every check", all("| %s | pass |" % what in done.stdout for what in SS_ALL))
    check_true("search stream: the refresh's parts by step, longest and judged", done.stdout.count(
        "\n| stream cancel | typing | 1 | 25 | 9.30 | 100.0 | 7.80 | 0.20 | 0.00 | 1 | 3.10 | 0.05 | 1 | 4.00 | 0.30 | 0.40 | 0.00 | "
        "7.60 | 1.50 | 2.10 |") == 2)
    check_true("search stream: what a refresh costs by its lines", "\n| 28 | 96 | 3600.2 | 5100.0 |" in done.stdout)
    check_true("search stream: no path or playlist in it", not any(
        marker in done.stdout for marker in ("SENTINEL", "/Users/", "probe 10k")))
    SS_OVER(copied)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-stream-verdict", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search stream: noted exits 0", (done.returncode, done.stdout), (0, "pass; noted: " + SS_SECTIONS + "\n"))
    launches_here, _ = report.load_launches(folder, "streamok")
    check("search stream: the label report says so", report.search_stream_lines(launches_here)[-2],
          "- search_stream r1 app: pass; noted: " + SS_SECTIONS + ".")
    check("search stream: and not as a search flow launch", report.search_flow_lines(launches_here), [])
    ss_step("stream_single", ("np_count", "2"))(copied)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--search-stream-verdict", copied], stdout=subprocess.PIPE,
                          text=True)
    check("search stream: a fail exits 2", (done.returncode, done.stdout),
          (2, "fail: %s; noted: %s\n" % (SS_SINGLE, SS_SECTIONS)))
with tempfile.TemporaryDirectory() as folder:
    check("search stream: a search flow launch isn't one", report.search_stream_lines(
        report.load_launches(os.path.dirname(sf_copy(folder)), "flowok")[0]), [])


# The configStore notify check (A0): notifyok finished clean, every write notified on main within two hops; each case is a
# copy of it with something changed.
NC_OK = "notifyok.notify_check.r1.app.a1"
NC_ENOUGH = ("A.6's change signal: the notify is enough, every set fired one within two main-queue hops; "
             "kKindsChangedNotification isn't needed.")


def nc_report(*changes):
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, NC_OK)
        shutil.copytree(os.path.join(FIXTURES, NC_OK), copied)
        for change in changes:
            change(copied)
        return report.notify_check_report(copied)


def nc_lines(start, *changes):
    """The report's lines that start with start, after the changes."""
    return [line for line in nc_report(*changes)[0].splitlines() if line.startswith(start)]


def nc_rows(*changes):
    return [line for line in nc_lines("| ", *changes) if not line.startswith("| Write")]


def nc_ok(*changes):
    return nc_report(*changes)[1]


def nc_field(field, value):
    return pf_field("notify_check", field, value)


check("notify check: notifyok finished clean", nc_ok(), True)
check("notify check: a row per write, in the probe's order", nc_rows(), [
    '| set "a", the first set | yes | 1 | 0 | 0 |', '| set "b", a changed value | yes | 1 | 0 | 0 |',
    '| set "", the empty string | yes | 1 | 0 | 0 |', '| set "c" after the empty string | yes | 1 | 0 | 0 |',
    '| delete | yes | 1 | 0 | 0 |'])
check("notify check: the four answers and the thread", nc_lines("- "), [
    "- A first set notifies: yes.", "- A changed value notifies: yes.", "- An empty-string set notifies: yes.",
    "- A delete notifies: yes.", "- The callback's thread: the main thread."])
check("notify check: what set \"\" read back as, and the counts", nc_lines("set \"\""), [
    "set \"\" read back as missing. Callbacks in all: 5 (main 5, other 0); in the 2 s after the last write's window: 0."])
check("notify check: what it means for A.6", nc_lines("A.6"), [NC_ENOUGH])
check("notify check: an empty set with no notify needs the notification", nc_lines("A.6", nc_field("empty", "0")), [
    "A.6's change signal: kKindsChangedNotification is needed, as a set fired no notify (empty)."])
check("notify check: and says so in its answer", nc_lines("- An empty", nc_field("empty", "0")),
      ["- An empty-string set notifies: no."])
check("notify check: a silent first set and changed value, both named",
      nc_lines("A.6", nc_field("set", "0"), nc_field("change", "0")),
      ["A.6's change signal: kKindsChangedNotification is needed, as a set fired no notify (set, change)."])
check("notify check: a silent delete is an answer, not a need: a writer never deletes",
      (nc_lines("- A delete", nc_field("delete", "0")), nc_lines("A.6", nc_field("delete", "0"))),
      (["- A delete notifies: no."], [NC_ENOUGH]))
check("notify check: a notify only after the two hops is late",
      (nc_lines("- A first", nc_field("set", "0"), nc_field("late", "1,0,0,0,0")),
       nc_rows(nc_field("set", "0"), nc_field("late", "1,0,0,0,0"))[0],
       nc_lines("A.6", nc_field("set", "0"), nc_field("late", "1,0,0,0,0"))),
      (["- A first set notifies: late."], '| set "a", the first set | late | 0 | 0 | 1 |',
       ["A.6's change signal: the notify is enough, every set fired one, but set only after two main-queue hops."]))
check("notify check: callbacks inside the call", nc_rows(nc_field("sync", "1,1,1,1,1"))[2],
      '| set "", the empty string | yes | 1 | 1 | 0 |')
check("notify check: another thread", nc_lines("- The callback's", nc_field("thread", "other")),
      ["- The callback's thread: another thread, never main."])
check("notify check: both", nc_lines("- The callback's", nc_field("thread", "mixed")),
      ["- The callback's thread: the main thread for some, another thread for others."])
silent = [nc_field(field, "0") for field in ("set", "change", "empty", "after_empty", "delete")] + [nc_field("thread", "none")]
check("notify check: no callback at all", (nc_lines("- The callback's", *silent), nc_lines("A.6", *silent), nc_ok(*silent)),
      (["- The callback's thread: none, no callback came."],
       ["A.6's change signal: kKindsChangedNotification is needed, as a set fired no notify (set, change, empty, after_empty)."],
       True))
check("notify check: a callback in the tail says a no may be late", nc_lines("A callback", nc_field("tail", "1")),
      ["A callback came later than 250 ms after its write, so a \"no\" above may be a late one."])
check("notify check: a key from an earlier launch is said, and fails nothing",
      (nc_lines("The key was", nc_field("pre", "1")), nc_ok(nc_field("pre", "1"))),
      (["The key was there from an earlier launch, and was deleted before the notify went on."], True))
cut = (nc_field("status", "error"), nc_field("where", "change"), nc_field("change", "-"), nc_field("empty", "-"),
       nc_field("after_empty", "-"), nc_field("delete", "-"), nc_field("sync", "0,-,-,-,-"), nc_field("late", "0,-,-,-,-"))
check("notify check: an error at a write isn't clean", nc_ok(*cut), False)
check("notify check: the writes after it didn't run", nc_rows(*cut)[1:3], [
    '| set "b", a changed value | not run | - | - | - |', '| set "", the empty string | not run | - | - | - |'])
check("notify check: and A.6 has no answer", nc_lines("A.6", *cut) + nc_lines("- the", *cut), [
    "A.6's change signal: no answer, as the check didn't finish clean:", "- the check ended error at change."])
for what, change, problem in (
        ("writes off main", pf_field("trial_begin", "on_main", "0"), "the writes weren't made on the main thread"),
        ("a read back other than written", nc_field("readback", "empty"), "a write didn't read back as written: empty"),
        ("the key left after its delete", nc_field("left", "1"),
         "the key was still there after its delete; the clean-up deleted it"),
        ("the key not gone", nc_field("gone", "0"), "the key jl.probe.notify_check is still in the run copy's store"),
        ("the notify kept", nc_field("released", "0"), "the notify wasn't released"),
        ("a guard stop", edit_file("events-1.tsv", lambda lines: lines + ["# guard\t1300000000\tstopped at=arm"]),
         "the playback guard stopped playback in the sandbox (K2)")):
    check("notify check: %s isn't clean" % what, (nc_ok(change), nc_lines("- " + problem[:6], change)),
          (False, ["- %s." % problem]))
no_line = edit_file("events-1.tsv", lambda lines: [l for l in lines if not l.startswith("# notify_check\t")])
check("notify check: no line, no answer", (nc_ok(no_line), nc_lines("No answer", no_line)),
      (False, ["No answer: no \"# notify_check\" line: the trial didn't run, or the probe build is older than it."]))

with tempfile.TemporaryDirectory() as folder:
    copied = os.path.join(folder, NC_OK)
    shutil.copytree(os.path.join(FIXTURES, NC_OK), copied)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--notify-check", copied], stdout=subprocess.PIPE, text=True)
    check("notify check: the command exits 0 and prints the report", (done.returncode, done.stdout),
          (0, report.notify_check_report(copied)[0]))
    nc_field("gone", "0")(copied)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--notify-check", copied], stdout=subprocess.PIPE, text=True)
    check("notify check: and 2 when it didn't finish clean", done.returncode, 2)


# The kinds trial (A2a, A2b's K5): kindsok's pair passes; each case is a copy of it with something changed.
KD_MAIN = "kindsok.kinds.r1.app.a1"
KD_SEARCH = "kindsok.kinds_search.r1.app.a1"
KD_K1 = "K1: an unmarked playlist is Main, in List, with no kind key or owner key read"
KD_K23 = ("K2, K3: a mark switches the shown playlist to Rows and its removal back to List, through the settings path")
KD_D177 = "K2, K3: each switch kept its anchor track where it was on screen (D177)"
KD_BACK = "K3: the round trip came back to K1's top"
KD_K4 = ("K4: every switch between marked B and unmarked A and C drew only the target's style, with one derive in its "
         "open")
KD_K6 = ("K6: the menu's preview of List on linked B, closed with no choice, came back to Rows with nothing written (C1)")
KD_K5 = ("K5: the menu on linked B stored Medium Tiles in linked_display_style and grid_tile_size, not display_style, and "
         "Same as Playlists -1 alone, B following Main")
KD_K7 = "K7: a track added and C marked in one turn: no adopt, one style change, no post inside the open (I1)"
KD_K8 = ("K8: with the welcome sheet's look up, B showed Rows from the switch on, and the Main panel kept the look for Done "
         "and reverted it for Skip (I2)")
KD_RAN = "The trial ran every step and left no scratch playlist"
KD_STYLES = "Every step settled with each panel in the style it should show"
KD_INSIDE = "No notification was posted from inside an open (I1)"
KD_WRITES = "No step wrote a style, kind style or suite key to the store"
KD_K11 = "K11: launched with Browsing on and the Browser active, each panel's first draw was in its style"
KD_K9 = ("K9: the classic panel switched away from the Browser and back is in List, then Rows, the jl_style=list one in "
         "List, the embedded Browser in Rows; one derive in each switching panel's open")
KD_K10 = "K10: Browsing off showed the Browser in Main's style, on again in the search view's (I7)"
KD_K12 = ("K12: a radio in the active Browser was undone and redone with its kind and style in the panel that follows it "
          "(S50, D303)")
KD_IDLE = "The quit's count saw Browsing on and owner reads"


def kd_verdict(main_changes=(), search_changes=()):
    with tempfile.TemporaryDirectory() as folder:
        main = os.path.join(folder, KD_MAIN)
        search = os.path.join(folder, KD_SEARCH)
        shutil.copytree(os.path.join(FIXTURES, KD_MAIN), main)
        shutil.copytree(os.path.join(FIXTURES, KD_SEARCH), search)
        for change in main_changes:
            change(main)
        for change in search_changes:
            change(search)
        return report.kinds_verdict(main, search)


def kd_step(name, field, value):
    return pf_field("kinds_step", field, value, "name=%s " % name)


def kd_fails(*names, variant="main"):
    return "fail: " + "; ".join("%s: %s" % (variant, name) for name in names)


check("kinds: kindsok's pair passes", kd_verdict(), "pass")
check("kinds: the main launch's checks", [what for what, _, _ in report.kinds_checks(
    report.verdict_launch(os.path.join(FIXTURES, KD_MAIN)))],
      [KD_RAN, KD_STYLES, KD_INSIDE, KD_WRITES, KD_K1, KD_K23, KD_D177, KD_BACK, KD_K4, KD_K6, KD_K5, KD_K7, KD_K8])
check("kinds: the search launch's checks", [what for what, _, _ in report.kinds_checks(
    report.verdict_launch(os.path.join(FIXTURES, KD_SEARCH)))],
      [KD_RAN, KD_STYLES, KD_INSIDE, KD_WRITES, KD_K11, KD_K9, KD_K10, KD_K12, KD_IDLE])
check("kinds: K1 with a style key read", kd_verdict([kd_step("k1", "style_reads", "1")]), kd_fails(KD_K1))
check("kinds: K2 through an adopt", kd_verdict([kd_step("k2", "adopts", "1")]), kd_fails(KD_K23))
check("kinds: K2's anchor moved", kd_verdict([kd_step("k2", "anchor_y_after", "430.00")]), kd_fails(KD_D177))
check("kinds: K2 with no anchor", kd_verdict([kd_step("k2", "anchor_index", "-1")]), kd_fails(KD_D177))
check("kinds: K3 back elsewhere", kd_verdict([kd_step("k3", "top_index", "1001")]), kd_fails(KD_BACK))
check("kinds: a switch drew its target in the old style", kd_verdict([kd_step("k4_ab", "wrong_target", "1")]),
      kd_fails(KD_K4))
check("kinds: a switch drew the outgoing rows in the new style", kd_verdict([kd_step("k4_cb", "wrong_old", "2")]),
      kd_fails(KD_K4))
check("kinds: a switch derived twice outside its open and any landing", kd_verdict([kd_step("k4_bc", "applies", "2")]),
      kd_fails(KD_K4))
check("kinds: a switch derived twice in its open",
      kd_verdict([kd_step("k4_bc", "applies", "2"), kd_step("k4_bc", "open_applies", "2")]), kd_fails(KD_K4))
check("kinds: a switch whose derive was a landing's, none in the open",
      kd_verdict([kd_step("k4_bc", "open_applies", "0"), kd_step("k4_bc", "land_applies", "1")]), kd_fails(KD_K4))
check("kinds: a switch with no open", kd_verdict([kd_step("k4_ab", "opens", "0")]), kd_fails(KD_K4))
check("kinds: a switch with a landing's derive after its open passes",
      kd_verdict([kd_step("k4_ab", "applies", "2"), kd_step("k4_ab", "land_applies", "1")]), "pass")
check("kinds: a line with no opens count", kd_verdict([pf_field("kinds_step", "opens", "-", "name=k4_ba ")]),
      kd_fails(KD_K4))
check("kinds: the same-style switch adopted", kd_verdict([kd_step("k4_ac", "adopts_applied", "1")]), kd_fails(KD_K4))
check("kinds: K6's revert landed in List", kd_verdict([kd_step("k6_revert", "style", "list")]),
      kd_fails(KD_STYLES, KD_K6))
check("kinds: K6 wrote a key", kd_verdict([kd_step("k6_revert", "config_writes", "1")]), kd_fails(KD_K6))
check("kinds: a switch wrote display_style",
      kd_verdict([kd_step("k4_ab", "keys_written", "anchors:1,display_style:1")]), kd_fails(KD_WRITES))
check("kinds: a step wrote a kind style key",
      kd_verdict([kd_step("k2", "keys_written", "linked_display_style:1")]), kd_fails(KD_WRITES))
check("kinds: a step wrote the marks key",
      kd_verdict(search_changes=[kd_step("k10_on", "keys_written", "jl.playlist.kinds:1")]),
      kd_fails(KD_WRITES, variant="search"))
check("kinds: or an unknown suite key",
      kd_verdict(search_changes=[kd_step("k9_back", "keys_written", "anchors:4,jl_other:1")]),
      kd_fails(KD_WRITES, variant="search"))
check("kinds: anchors and other SimPlaylist keys are allowed",
      kd_verdict([kd_step("k1", "keys_written", "anchors:2,columns:1,group_presets:1")]), "pass")
check("kinds: a line with no keys_written", kd_verdict([edit_file("events-1.tsv", lambda lines: [
    " ".join(w for w in l.split(" ") if not w.startswith("keys_written=")) if "name=k1 " in l and
    l.startswith("# kinds_step\t") else l for l in lines])]), kd_fails(KD_WRITES))
check("kinds: K5's choice also wrote display_style",
      kd_verdict([kd_step("k5_grid", "keys_written", "linked_display_style:1,grid_tile_size:1,display_style:1")]),
      kd_fails(KD_WRITES, KD_K5))
check("kinds: K5's choice without its option",
      kd_verdict([kd_step("k5_grid", "keys_written", "linked_display_style:1")]), kd_fails(KD_K5))
check("kinds: K5's choice wrote the search view's key",
      kd_verdict([kd_step("k5_grid", "keys_written", "search_display_style:1,grid_tile_size:1")]),
      kd_fails(KD_WRITES, KD_K5))
check("kinds: K5's anchors are allowed",
      kd_verdict([kd_step("k5_grid", "keys_written", "anchors:1,linked_display_style:1,grid_tile_size:1")]), "pass")
check("kinds: K5's preview wrote", kd_verdict([kd_step("k5_same_preview", "keys_written", "linked_display_style:1")]),
      kd_fails(KD_WRITES, KD_K5))
check("kinds: K5's Same as Playlists left B pinned", kd_verdict([kd_step("k5_same", "pin", "kind")]), kd_fails(KD_K5))
check("kinds: K5's choice moved the Main panel",
      kd_verdict([kd_step("k5_grid", "other_style", "grid")]), kd_fails(KD_STYLES, KD_K5))
check("kinds: K5's restore left B in Grid", kd_verdict([kd_step("k5_restore", "style", "grid")]),
      kd_fails(KD_STYLES, KD_K5))
check("kinds: a K5 step missing", kd_verdict([pf_drop("name=k5_same ")]),
      kd_fails(KD_RAN, KD_STYLES, KD_INSIDE, KD_WRITES, KD_K5))
check("kinds: K7's refresh open adopted", kd_verdict([kd_step("k7", "adopts", "1")]), kd_fails(KD_K7))
check("kinds: K7 changed style twice", kd_verdict([kd_step("k7", "transitions", "2")]), kd_fails(KD_K7))
check("kinds: a post inside an open", kd_verdict([kd_step("k7", "posts_in_open", "1")]), kd_fails(KD_INSIDE, KD_K7))
check("kinds: K8's Main panel lost Done's look", kd_verdict([kd_step("k8_done_end", "other_style", "list")]),
      kd_fails(KD_STYLES, KD_K8))
check("kinds: K8's switch kept the welcome session", kd_verdict([kd_step("k8_skip_switch", "welcome", "1")]),
      kd_fails(KD_K8))
check("kinds: a step that timed out", kd_verdict([kd_step("visit_b", "settle", "timeout")]), kd_fails(KD_STYLES))
check("kinds: an error at a step", kd_verdict([pf_field("trial_end", "status", "error")]), kd_fails(KD_RAN))
check("kinds: a scratch playlist left", kd_verdict([pf_field("trial_end", "left", "1")]), kd_fails(KD_RAN))
check("kinds: a step missing", kd_verdict([pf_drop("name=k3 ")]),
      kd_fails(KD_RAN, KD_STYLES, KD_INSIDE, KD_WRITES, KD_K23, KD_D177, KD_BACK))
check("kinds: K11's classic panel drew List first",
      kd_verdict(search_changes=[pf_field("kinds_first_draw", "style", "list", "panel=follow ")]),
      kd_fails(KD_K11, variant="search"))
check("kinds: K11's classic panel drew another playlist first",
      kd_verdict(search_changes=[pf_field("kinds_first_draw", "playlist", "other", "panel=follow ")]),
      kd_fails(KD_K11, variant="search"))
check("kinds: K11's embedded Browser showed a playlist",
      kd_verdict(search_changes=[pf_field("kinds_first_draw", "playlist", "browser", "panel=browser ")]),
      kd_fails(KD_K11, variant="search"))
check("kinds: K11 with no first draw line",
      kd_verdict(search_changes=[pf_drop("panel=browser playlist=none")]), kd_fails(KD_K11, variant="search"))
check("kinds: K9's Browser in Main's style",
      kd_verdict(search_changes=[kd_step("k9_back", "kind", "main")]), kd_fails(KD_K9, variant="search"))
check("kinds: K9's way back derived twice in an open",
      kd_verdict(search_changes=[kd_step("k9_back", "open_applies", "3"), kd_step("k9_back", "applies", "5")]),
      kd_fails(KD_K9, variant="search"))
check("kinds: K9's way back with one panel's open",
      kd_verdict(search_changes=[kd_step("k9_back", "opens", "1")]), kd_fails(KD_K9, variant="search"))
check("kinds: K9's way away kept Rows",
      kd_verdict(search_changes=[kd_step("k9_away", "adopts_applied", "0")]), kd_fails(KD_K9, variant="search"))
check("kinds: K9 away to another playlist",
      kd_verdict(search_changes=[kd_step("k9_away", "playlist", "f10k")]), kd_fails(KD_K9, variant="search"))
check("kinds: K9's embedded Browser in List",
      kd_verdict(search_changes=[kd_step("k10_off", "browser_style", "list")]), kd_fails(KD_K9, variant="search"))
check("kinds: K10 off kept the search view's style",
      kd_verdict(search_changes=[kd_step("k10_off", "style", "rows")]), kd_fails(KD_STYLES, KD_K10, variant="search"))
check("kinds: K12's undo left the radio's style",
      kd_verdict(search_changes=[kd_step("k12_undo", "style", "grid"), kd_step("k12_undo", "kind", "radio")]),
      kd_fails(KD_STYLES, KD_K12, variant="search"))
check("kinds: K12's redo left the kind", kd_verdict(search_changes=[kd_step("k12_redo", "kind", "search")]),
      kd_fails(KD_K12, variant="search"))
check("kinds: two launches of the same variant", kd_verdict(search_changes=[
    edit_file("events-1.tsv", lambda lines: [l.replace("variant=search", "variant=main") for l in lines])]),
      "fail: %s: no kinds trial of the search variant" % KD_SEARCH)
with tempfile.TemporaryDirectory() as folder:
    for name in (KD_MAIN, KD_SEARCH):
        shutil.copytree(os.path.join(FIXTURES, name), os.path.join(folder, name))
    pair = [os.path.join(folder, KD_MAIN), os.path.join(folder, KD_SEARCH)]
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--kinds-verdict"] + pair, stdout=subprocess.PIPE, text=True)
    check("kinds: the command exits 0 on a pass", (done.returncode, done.stdout), (0, "pass\n"))
    kd_step("k7", "adopts", "1")(pair[0])
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--kinds-verdict"] + pair, stdout=subprocess.PIPE, text=True)
    check("kinds: and 2 on a fail", (done.returncode, done.stdout), (2, kd_fails(KD_K7) + "\n"))
    lines = report.kinds_lines([report.verdict_launch(path) for path in pair])
    check("kinds: the label report's section, K7's row failed", (lines[0], [l.split(" | ")[0] for l in lines if " | FAIL | " in l]),
          ("## Kinds", ["| " + KD_K7]))


def kd_idle(fields, trials=()):
    launch = report.Launch("idle.cold-10k.r1.app.a1", "cold-10k", 1, "app", 1, FIXTURES)
    launch.kinds_idle = report.key_values(fields) if fields is not None else None
    for kind in trials:
        trial = report.Trial(0)
        trial.fields = {"kind": kind}
        launch.trials.append(trial)
    return report.kinds_idle_flags([launch])


KD_CLASSIC = ("key_reads=12 style_reads=0 owner_reads=0 posts=0 linked_most=0 browsing_seen=0 search_resolved=0 "
              "linked_resolved=0 adopts=0 adopts_applied=0")
check("kinds idle: a classic launch that read the marks key only says nothing", kd_idle(KD_CLASSIC), [])
check("kinds idle: one that read a style key is flagged", kd_idle(KD_CLASSIC.replace("style_reads=0", "style_reads=2")),
      ["cold-10k r1 app: a classic launch read kind keys: style_reads=2 owner_reads=0 (A.8 wants 0 and 0)"])
check("kinds idle: or an owner key", kd_idle(KD_CLASSIC.replace("owner_reads=0", "owner_reads=1")),
      ["cold-10k r1 app: a classic launch read kind keys: style_reads=0 owner_reads=1 (A.8 wants 0 and 0)"])
check("kinds idle: a launch that read a mark isn't classic",
      kd_idle(KD_CLASSIC.replace("linked_most=0", "linked_most=1").replace("style_reads=0", "style_reads=2")), [])
check("kinds idle: nor one with Browsing on",
      kd_idle(KD_CLASSIC.replace("browsing_seen=0", "browsing_seen=1").replace("owner_reads=0", "owner_reads=3")), [])
check("kinds idle: nor one that resolved a search view",
      kd_idle(KD_CLASSIC.replace("search_resolved=0", "search_resolved=1").replace("style_reads=0", "style_reads=1")), [])
check("kinds idle: a kinds launch is the trial's to judge",
      kd_idle(KD_CLASSIC.replace("style_reads=0", "style_reads=2"), ["kinds"]), [])
check("kinds idle: no line says nothing", kd_idle(None), [])


# The File Info trial (B1): fileinfook passes; each case is a copy of it with something changed.
FI_OK = "fileinfook.fileinfo.r1.app.a1"
FI_RAN = "The trial found the File Info panel, ran every step and put the fixture back"
FI_SHOWN = ("Every step showed the track B.2 picks: the focus when selected, else the first selected, else the playing "
            "track, else none")
FI_DATA = "Each track's tags, technical info and location match what the metadb holds for it"
FI_SEL = "The panel left the selection and the focus as each step set them"
FI_RENDERS = "One render per change, none for the same track or a display hook's refresh, one for all 10,000 (B.5)"


def fi_verdict(*changes):
    with tempfile.TemporaryDirectory() as folder:
        copied = os.path.join(folder, FI_OK)
        shutil.copytree(os.path.join(FIXTURES, FI_OK), copied)
        for change in changes:
            change(copied)
        return report.fileinfo_verdict(copied)


def fi_step(name, field, value):
    return pf_field("fileinfo_step", field, value, "name=%s " % name)


def fi_fails(*names):
    return "fail: " + "; ".join(names)


check("file info: fileinfook passes", fi_verdict(), "pass")
check("file info: its checks", [what for what, _, _ in report.fileinfo_checks(
    report.verdict_launch(os.path.join(FIXTURES, FI_OK)))], [FI_RAN, FI_SHOWN, FI_DATA, FI_SEL, FI_RENDERS])
check("file info: a launch with no fileinfo trial", report.fileinfo_verdict(os.path.join(FIXTURES, KD_MAIN)),
      "fail: A File Info trial ran")
check("file info: no element in the layout", fi_verdict(pf_field("trial_begin", "element", "0")), fi_fails(FI_RAN))
check("file info: two watches for one panel", fi_verdict(pf_field("trial_begin", "watches", "2")), fi_fails(FI_RAN))
check("file info: the panel's callbacks gone", fi_verdict(pf_field("trial_begin", "attached", "0")), fi_fails(FI_RAN))
check("file info: the fixture not put back", fi_verdict(pf_field("trial_end", "restored", "0")), fi_fails(FI_RAN))
check("file info: the trial timed out", fi_verdict(pf_field("trial_end", "status", "timeout")), fi_fails(FI_RAN))
check("file info: the guard stopped playback", fi_verdict(pf_field("trial_end", "guard_stops", "1")), fi_fails(FI_RAN))
check("file info: a step missing fails every check", fi_verdict(pf_drop("name=refresh ")),
      fi_fails(FI_RAN, FI_SHOWN, FI_DATA, FI_SEL, FI_RENDERS))
check("file info: a step that didn't settle", fi_verdict(fi_step("one", "settle", "timeout")), fi_fails(FI_SHOWN))
check("file info: the panel hidden", fi_verdict(fi_step("one", "showing", "0")), fi_fails(FI_SHOWN))
check("file info: another track than the playlist's", fi_verdict(fi_step("three_focus_in", "same_track", "0")),
      fi_fails(FI_SHOWN))
check("file info: the first selected for a selected focus", fi_verdict(fi_step("three_focus_in", "shown_index", "0")),
      fi_fails(FI_SHOWN))
check("file info: the playing track shown with a selection", fi_verdict(fi_step("one", "source", "playing")),
      fi_fails(FI_SHOWN))
check("file info: a track shown with nothing selected or playing", fi_verdict(fi_step("none", "source", "selection")),
      fi_fails(FI_SHOWN))
check("file info: a count other than the selection's", fi_verdict(fi_step("all", "count", "9999")), fi_fails(FI_SHOWN))
check("file info: a caption other than the place's", fi_verdict(fi_step("same_track", "caption", "Selected:_1_of_3")),
      fi_fails(FI_SHOWN))
check("file info: fewer tags than the metadb's", fi_verdict(fi_step("one", "meta_fields", "11")), fi_fails(FI_DATA))
check("file info: a tag without its row", fi_verdict(fi_step("one", "meta", "11")), fi_fails(FI_DATA))
check("file info: info fields other than the metadb's", fi_verdict(fi_step("one", "info_fields", "9")),
      fi_fails(FI_DATA))
check("file info: an info field without its row", fi_verdict(fi_step("one", "info", "9")), fi_fails(FI_DATA))
check("file info: not loaded when the metadb has it", fi_verdict(fi_step("one", "loaded", "0")), fi_fails(FI_DATA))
check("file info: Show in Finder off for a file", fi_verdict(fi_step("one", "path_ok", "0")), fi_fails(FI_DATA))
check("file info: a file with its path alone", fi_verdict(fi_step("one", "loc", "1")), fi_fails(FI_DATA))
check("file info: nothing shown is no data to check", fi_verdict(fi_step("none", "want_meta", "3")), "pass")
check("file info: the selection changed", fi_verdict(fi_step("all", "sel_kept", "0")), fi_fails(FI_SEL))
check("file info: two renders for one change", fi_verdict(fi_step("one", "renders", "2")), fi_fails(FI_RENDERS))
check("file info: a render for the same track", fi_verdict(fi_step("same_track", "renders", "1")), fi_fails(FI_RENDERS))
check("file info: no render for the 10,000", fi_verdict(fi_step("all", "renders", "0")), fi_fails(FI_RENDERS))
check("file info: a render for a display hook's refresh", fi_verdict(fi_step("refresh", "renders", "1")),
      fi_fails(FI_RENDERS))
check("file info: an event for a display hook's refresh", fi_verdict(fi_step("refresh", "events", "1")),
      fi_fails(FI_RENDERS))
check("file info: a step with no renders count", fi_verdict(fi_step("one", "renders", "-")), fi_fails(FI_RENDERS))
FI_TRIAL = ST_PROBE_ALL[ST_PROBE_ALL.index('// --- Trial kind "fileinfo"'):ST_PROBE_ALL.index("void runFileInfoTrial(")]
FI_TABLE = FI_TRIAL[FI_TRIAL.index("&fileInfoSteps()"):FI_TRIAL.index("return steps;")]
check("file info: the probe's steps are the report's, in order", tuple(re.findall(r'\{"([a-z_]+)"', FI_TABLE)),
      report.FILEINFO_STEPS)
check_true("file info: the probe dispatches the kind", '[name isEqualToString:@"fileinfo"]' in ST_PROBE_ALL)
fi_launch = report.verdict_launch(os.path.join(FIXTURES, FI_OK))
fi_report = report.fileinfo_lines([fi_launch])
check("file info: the label report's section", (fi_report[0], sum(1 for line in fi_report if "| pass |" in line)),
      ("## File Info", 5))
check("file info: no section without the trial", report.fileinfo_lines(
    [report.verdict_launch(os.path.join(FIXTURES, KD_MAIN))]), [])
with tempfile.TemporaryDirectory() as folder:
    copied = os.path.join(folder, FI_OK)
    shutil.copytree(os.path.join(FIXTURES, FI_OK), copied)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--fileinfo-verdict", copied], stdout=subprocess.PIPE,
                          text=True)
    check("file info: the command exits 0 and prints pass", (done.returncode, done.stdout), (0, "pass\n"))
    fi_step("same_track", "renders", "1")(copied)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--fileinfo-verdict", copied], stdout=subprocess.PIPE,
                          text=True)
    check("file info: and 2 on a fail", (done.returncode, done.stdout), (2, fi_fails(FI_RENDERS) + "\n"))

# The tag editing trial (S47). Tests/fake_tag_edit.py makes a launch's folder from the generator's own fixture and copies, with
# the edits in the files and the probe's lines; each case is that launch with something changed.
te_spec = importlib.util.spec_from_file_location("fake_tag_edit", os.path.join(HERE, "fake_tag_edit.py"))
te_fake = importlib.util.module_from_spec(te_spec)
te_spec.loader.exec_module(te_fake)
te_make = te_fake.fixture
TE_NAME = "teok.tag_edit.r1.app.a1"
TE_FILES = te_make.fixture_files()


def te_launch(root, losing=None):
    folder, fixture = os.path.join(root, "out", TE_NAME), os.path.join(root, "fixtures", "tag-edit")
    os.makedirs(folder)
    te_make.make_fixture(fixture, TE_FILES)
    trial = te_make.make_copies(root, fixture, TE_FILES, folder)
    with open(os.path.join(folder, "plan.json"), "w", encoding="utf-8") as f:
        json.dump({"trials": [trial]}, f)
    lines = ["# spl_probe\t1", "# main_thread\t1", "t_ns\tevent\tthread\ta\tb\tc"] + te_fake.run(trial, 0, 2000000, losing)
    with open(os.path.join(folder, "events-1.tsv"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    with open(os.path.join(folder, "measure.done"), "w", encoding="utf-8") as f:
        f.write("manifest=clean\nvolume_bookmarks=0\ncensus=untouched\n")
    return folder


def te_verdict(*changes, losing=None):
    with tempfile.TemporaryDirectory() as root:
        folder = te_launch(os.path.realpath(root), losing)
        for change in changes:
            change(folder)
        return report.tag_edit_verdict(folder)


def te_line(case, field, value):
    return pf_field("tag_edit", field, value, "case=%s " % case)


def te_bytes(name, edit):
    def change(folder):
        path = os.path.join(folder, name)
        with open(path, "rb") as f:
            data = f.read()
        with open(path, "wb") as f:
            f.write(edit(data))
    return change


def te_plan(edit):
    def change(folder):
        path = os.path.join(folder, "plan.json")
        with open(path, encoding="utf-8") as f:
            plan = json.load(f)
        edit(plan["trials"][0]["cases"])
        with open(path, "w", encoding="utf-8") as f:
            json.dump(plan, f)
    return change


def te_touch(folder):
    os.utime(os.path.join(folder, "tags", "list_unchanged", "full.flac"), ns=(1, 1))


def te_new_file(folder):
    with open(os.path.join(folder, "tags", "list_title", "full.flac.tmp"), "wb") as f:
        f.write(b"x")


def te_fixture_changed(folder):
    te_bytes(os.path.join("..", "..", "fixtures", "tag-edit", "bare.mp3"), lambda d: d + b"x")(folder)


def te_fails(*names):
    return "fail: " + "; ".join(names)


check("tag editing: the fake launch passes", te_verdict(), "pass")
with tempfile.TemporaryDirectory() as root:
    te_ok = te_launch(os.path.realpath(root))
    te_checks, te_notes = report.tag_edit_checks(report.verdict_launch(te_ok))
    check("tag editing: its checks", [what for what, _, _ in te_checks],
          [report.TE_RAN, report.TE_PLAN, report.TE_OPENED, report.TE_ENDED, report.TE_WRITER, report.TE_WRITTEN,
           report.TE_UNTOUCHED, report.TE_STRAY, report.TE_LAUNCH])
    check("tag editing: a case a file, all accounted for", len(te_notes),
          len(te_make.trial_cases()) - sum(c.get("direct") == "link" for c in te_make.trial_cases()))
    check("tag editing: the evidence names the MP3's frame", te_notes["list_bpm_mp3"], "as asked, in TBPM")
    check("tag editing: a key under both names, both", te_notes["rows_key_both_mp3"], "as asked, in TKEY+TXXX:INITIALKEY")
    te_taken = report.verdict_launch(te_ok)
    te_taken.done = {"manifest": "clean", "volume_bookmarks": "0"}
    te_report = report.tag_edit_lines([te_taken])
    check("tag editing: the label report's section", (te_report[0], sum(1 for line in te_report if "| pass |" in line)),
          ("## Tag editing", 9))
    check("tag editing: with every case in it", sum(1 for line in te_report if re.match(r"\| (list|rows|direct)_", line)),
          len(te_make.trial_cases()))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--tag-edit-verdict", te_ok], stdout=subprocess.PIPE, text=True)
    check("tag editing: the command exits 0 and prints pass", (done.returncode, done.stdout), (0, "pass\n"))
    te_line("list_title", "popup", "1")(te_ok)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--tag-edit-verdict", te_ok], stdout=subprocess.PIPE, text=True)
    check("tag editing: and 2 on a fail", (done.returncode, done.stdout), (2, te_fails(report.TE_ENDED) + "\n"))
check("tag editing: a launch with no such trial", report.tag_edit_verdict(os.path.join(FIXTURES, FI_OK)), te_fails(report.TE_RAN))
check("tag editing: no section without the trial", report.tag_edit_lines([fi_launch]), [])

# The files: what the lines can't say.
for te_case in ("list_title", "rows_bpm_mp3", "direct_write"):
    check("tag editing: another field lost, " + te_case, te_verdict(losing=te_case), te_fails(report.TE_WRITTEN))
te_flac, te_mp3 = "tags/list_title/full.flac", "tags/list_bpm_mp3/full.mp3"
for te_what, te_name, te_edit in (
        ("the second of two values lost", te_flac, lambda d: d.replace(b"GENRE=Genre Two", b"XENRE=Genre Two")),
        ("a character of the long field changed", te_flac, lambda d: d.replace(b"line 02000", b"line 02O00")),
        ("the audio changed", te_flac, lambda d: d[:-1] + b"\x01"),
        ("the picture changed", te_flac, lambda d: d.replace(b"IHDR", b"IHDX")),
        ("cut short", te_flac, lambda d: d[:500]),
        ("the edited field with another value", te_flac, lambda d: d.replace(b"New Title", b"Nev Title")),
        ("an ID3v1 tag put after an MP3's audio", te_mp3, lambda d: d + b"TAG" + b"\0" * 125),
        ("an MP3's custom field renamed", te_mp3, lambda d: d.replace(b"FIXTURE MARK", b"FIXTURE MARX")),
        ("an MP3's key left in TKEY and added under the FLAC name", "tags/list_key_mp3/full.mp3",
         lambda d: te_make.mp3_bytes(te_make.MP3_TAGS + [("INITIALKEY", ["9A"])], True)),
        ("an MP3's key written under the FLAC name alone", "tags/rows_key_new_mp3/bare.mp3",
         lambda d: te_make.mp3_bytes(te_make.BARE_TAGS + [("INITIALKEY", ["9A"])], False)),
        ("one of a key's two names left behind", "tags/list_key_both_mp3/keys.mp3",
         lambda d: te_make.mp3_bytes([(n, ["9A"] if n == "INITIAL KEY" else v) for n, v in te_make.TAGS["keys.mp3"]], True)),
        ("an MP3's track total lost", te_mp3, lambda d: d.replace(b"3/12", b"3/13"))):
    check("tag editing: " + te_what, te_verdict(te_bytes(te_name, te_edit)), te_fails(report.TE_WRITTEN))
check("tag editing: another program's title under an edit",
      te_verdict(te_bytes("tags/list_changed/full.flac", lambda d: d.replace(b"Altered Title", b"My Own Title!"))),
      te_fails(report.TE_UNTOUCHED))
check("tag editing: Return with nothing typed wrote the same bytes again", te_verdict(te_touch), te_fails(report.TE_UNTOUCHED))
check("tag editing: a refused write that came", te_verdict(te_bytes("outside/full.flac", lambda d: d + b"x")),
      te_fails(report.TE_UNTOUCHED))
check("tag editing: a file left beside another", te_verdict(te_new_file), te_fails(report.TE_STRAY))
check("tag editing: the fixture written", te_verdict(te_fixture_changed), te_fails(report.TE_STRAY))
check("tag editing: no record from before", te_verdict(lambda f: os.unlink(os.path.join(f, "tags-before.json"))),
      te_fails(report.TE_WRITTEN, report.TE_UNTOUCHED, report.TE_STRAY))

# The lines.
for te_what, te_change, te_failed in (
        ("a case with no line", pf_drop("case=rows_date "), (report.TE_RAN, report.TE_OPENED, report.TE_ENDED, report.TE_WRITER)),
        ("the folder refused", pf_field("trial_begin", "folder", "refused"), (report.TE_RAN,)),
        ("a guard's stop", pf_field("trial_end", "guard_stops", "1"), (report.TE_RAN,)),
        ("a cloned playlist active at the end", pf_field("trial_end", "active", "other"), (report.TE_RAN,)),
        ("a click that wasn't one", te_line("list_title", "waited", "0"), (report.TE_OPENED,)),
        ("a cue track that opened", te_line("list_cue", "opened", "1"), (report.TE_OPENED,)),
        ("a provider's field that opened", te_line("rows_provider", "opened", "1"), (report.TE_OPENED,)),
        ("the row's 03 as the start", te_line("list_track", "start", '"03"'), (report.TE_OPENED,)),
        ("a file's name as the start", te_line("list_bare_title", "start", '"bare"'), (report.TE_OPENED,)),
        ("no grey fallback", te_line("list_bare_title", "placeholder", "-"), (report.TE_OPENED,)),
        ("a field left open", te_line("list_switch", "closed", "0"), (report.TE_ENDED,)),
        ("4/12 taken", te_line("list_track_total", "kept", "0"), (report.TE_ENDED,)),
        ("no message for a changed file", te_line("list_changed", "popup", "0"), (report.TE_ENDED,)),
        ("a message for one already right", te_line("list_already", "popup", "1"), (report.TE_ENDED,)),
        ("a row not brought up to date", te_line("list_already", "shown_after", '"Fixture%20Title"'), (report.TE_ENDED,)),
        ("the metadb without the new value", te_line("rows_key", "after", '"8A"'), (report.TE_ENDED,)),
        ("a console line", te_line("rows_key", "console", '"BPM%20not%20saved"'), (report.TE_ENDED,)),
        ("a write outside not refused", te_line("direct_outside", "refused", "0"), (report.TE_WRITER,)),
        ("a stale edit written", te_line("direct_stale", "step", "write"), (report.TE_WRITER,)),
        ("a write the host failed", te_line("direct_write", "code", "2"), (report.TE_WRITER,)),
        ("volume bookmarks in the copy", edit_file("measure.done", lambda lines: [l.replace("bookmarks=0", "bookmarks=2") for l in lines]),
         (report.TE_LAUNCH,))):
    check("tag editing: " + te_what, te_verdict(te_change), te_fails(*te_failed))

# The plan: a case lost, or one whose expectation turned round, isn't a pass.
check_true("tag editing: a case the plan lost", report.TE_PLAN in te_verdict(te_plan(lambda cases: cases.pop(0))))
check_true("tag editing: a write no longer wanted", report.TE_PLAN in te_verdict(te_plan(lambda cases: cases[0].update(want=None))))
check("tag editing: the plan's fifteen cases, and the later ones", sorted({c["number"] for c in te_make.trial_cases()}),
      list(range(1, 24)))

te_catalogue = json.loads(te_make.make_trial("/x", "/y", "/z")["custom_columns"])["columns"]
check("tag editing: each custom column laid out is in the catalogue, or it counts as deleted",
      sorted({c["id"] for case in te_make.trial_cases() for c in json.loads(case["rows_columns"])["columns"]
              if c["id"].startswith("custom.")} - {c["id"] for c in te_catalogue}), [])
with open(os.path.join(HERE, "..", "..", "..", "core", "simplaylist", "TagEditRules.h"), encoding="utf-8") as f:
    check_true("tag editing: the trial's Key column has the built-in pattern",
               'kKeyPattern[] = "%s"' % te_make.COLUMNS["INITIAL KEY"][2] in f.read())

# The readers, on what a writer may do that the fixture doesn't.
te_v23 = b"ID3\x03\x00\x00" + te_make.syncsafe(61) + b"".join(
    kind + struct.pack(">I", len(data)) + b"\0\0" + data for kind, data in (
        (b"TIT2", b"\x01\xff\xfeN\0e\0w\0"), (b"TYER", b"\x002004"), (b"TDAT", b"\x000605"))) + b"\0" * 12 + b"audio"
te_read = report.read_mp3_tags(te_v23)
check("tag editing: ID3v2.3, UTF-16, a date in two frames, padding", (te_read.fields, te_read.audio),
      ({"TITLE": ["New"], "DATE": ["2004-05-06"]}, b"audio"))
check("tag editing: UTF-16 values, each with its mark", report.id3_text(1, b"\xff\xfeA\0\0\0\xff\xfeB\0"), ["A", "B"])
for te_name, te_data in TE_FILES.items():
    if te_name in te_make.TAGS:
        check("tag editing: the fixture's %s reads back as made" % te_name, report.read_tags(te_name, te_data).fields,
              dict(te_make.TAGS[te_name]))

TE_TRIAL = ST_PROBE_ALL[ST_PROBE_ALL.index('// --- Trial kind "tag_edit"'):ST_PROBE_ALL.index("void runTagEditTrial(")]
check_true("tag editing: the probe dispatches the kind", '[name isEqualToString:@"tag_edit"]' in ST_PROBE_ALL)
check("tag editing: the probe knows each way a case ends", [end for end in sorted({c["end"] for c in te_make.trial_cases()} - {"none"})
                                                           if '"%s"' % end not in TE_TRIAL], [])
check("tag editing: and each write asked of the writer", [c["direct"] for c in te_make.DIRECT_CASES
                                                         if '"%s"' % c["direct"] not in TE_TRIAL], [])
TE_LINE = "".join(re.findall(r'"([^"]*)"', TE_TRIAL[TE_TRIAL.index('note("tag_edit",') + 16:TE_TRIAL.index("(unsigned long)run->index, one.name")]))
check("tag editing: the fake's line has the probe's fields, in order", re.findall(r"(\w+)=", TE_LINE),
      [part.split("=")[0] for part in te_fake.run(dict(te_make.make_trial("/x", "/y", "/z"), cases=[
          dict(te_make.trial_cases()[0], want=None)]), 0, 1)[2].split("\t")[2].split(" ")])

# The tag links trial (S48), as the tag editing one: Tests/fake_tag_links.py makes a passing launch.
tl_spec = importlib.util.spec_from_file_location("fake_tag_links", os.path.join(HERE, "fake_tag_links.py"))
tl_fake = importlib.util.module_from_spec(tl_spec)
tl_spec.loader.exec_module(tl_fake)
TL_NAME = "tlok.tag_links.r1.app.a1"


def tl_launch(root, differs=False):
    folder = os.path.join(root, "out", TL_NAME)
    os.makedirs(folder)
    trial = json.loads(json.dumps(tl_fake.fixture.make_files(root, folder)))
    with open(os.path.join(folder, "plan.json"), "w", encoding="utf-8") as f:
        json.dump({"trials": [trial]}, f)
    lines = ["# spl_probe\t1", "# main_thread\t1", "t_ns\tevent\tthread\ta\tb\tc"] + tl_fake.run(trial, 0, 2000000, differs)
    with open(os.path.join(folder, "events-1.tsv"), "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    with open(os.path.join(folder, "measure.done"), "w", encoding="utf-8") as f:
        f.write("manifest=clean\nvolume_bookmarks=0\ncensus=changed\n")
    return folder


def tl_verdict(*changes, differs=False):
    with tempfile.TemporaryDirectory() as root:
        folder = tl_launch(os.path.realpath(root), differs)
        for change in changes:
            change(folder)
        return report.tag_links_verdict(folder)


check("tag links: the fake launch passes", tl_verdict(), "pass")
check("tag links: engines that differ", tl_verdict(differs=True), te_fails(report.TL_SETS))
for tl_what, tl_change, tl_failed in (
        ("a case that failed", pf_field("tag_links_case", "ok", "0", "case=menu "), (report.TL_CASES,)),
        ("a case with no line", pf_drop("case=edited_bpm "), (report.TL_RAN,)),
        ("a case the plan lost", te_plan(lambda cases: cases.pop(0)), (report.TL_RAN,)),
        ("a cloned playlist active at the end", pf_field("trial_end", "active", "other"), (report.TL_RAN,)),
        ("a guard's stop", pf_field("trial_end", "guard_stops", "1"), (report.TL_RAN,)),
        ("Browsing off", pf_field("trial_begin", "mode", "0"), (report.TL_RAN,)),
        ("no results for the typing", pf_field("tag_links_typing", "ok", "0", "state=launch "), (report.TL_TYPED,)),
        ("other tracks once there is a table", pf_field("tag_links_typing", "hits", "599", "state=table "), (report.TL_TYPED,)),
        ("a reference cut short", pf_field("tag_links_ref", "ok", "0"), (report.TL_REF,)),
        ("a set not asked for", pf_drop("engine=core what=year "), (report.TL_SETS,)),
        ("a page at the limit", pf_field("tag_links_rebuilt", "page_ms", "30.00"), ()),
        ("a page past it", pf_field("tag_links_rebuilt", "page_ms", "30.01"), (report.TL_FAST,)),
        ("no page", pf_field("tag_links_rebuilt", "page_ms", "-1.00"), (report.TL_FAST,)),
        ("a search that made the table", pf_field("tag_links_rebuilt", "ok", "0"), (report.TL_FAST,)),
        ("an edit not in its file", te_bytes("tags/bpm_edit.flac", lambda d: d.replace(b"BPM=702", b"BPM=706")), (report.TL_FILES,)),
        ("another field lost with it", te_bytes("tags/genre_edit.flac", lambda d: d.replace(b"COMMENT=", b"COMMENX=")), (report.TL_FILES,)),
        ("a file not to be written", te_bytes("tags/both.mp3", lambda d: d + b"x"), (report.TL_FILES,)),
        ("a file gone", lambda f: os.unlink(os.path.join(f, "tags", "none.flac")), (report.TL_FILES,)),
        ("no record from before", lambda f: os.unlink(os.path.join(f, "tags-before.json")), (report.TL_FILES,)),
        ("volume bookmarks in the copy", edit_file("measure.done", lambda lines: [l.replace("bookmarks=0", "bookmarks=2") for l in lines]),
         (report.TL_LAUNCH,))):
    check("tag links: " + tl_what, tl_verdict(tl_change), te_fails(*tl_failed) if tl_failed else "pass")
check("tag links: a launch with no such trial", report.tag_links_verdict(os.path.join(FIXTURES, FI_OK)), te_fails(report.TL_RAN))
check("tag links: no section without the trial", report.tag_links_lines([fi_launch]), [])
with tempfile.TemporaryDirectory() as root:
    tl_ok = tl_launch(os.path.realpath(root))
    tl_report = report.tag_links_lines([report.tag_launch(tl_ok)])
    check("tag links: the label report's section", (tl_report[0], sum(1 for line in tl_report if "| pass |" in line)),
          ("## Tag links", 8))
    check_true("tag links: the wait right after the launch, in words",
               any("those of the whole text 900.0 ms after its last key; 2 of 7" in line for line in tl_report))
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--tag-links-verdict", tl_ok], stdout=subprocess.PIPE, text=True)
    check("tag links: the command exits 0 and prints pass", (done.returncode, done.stdout), (0, "pass\n"))
    pf_field("tag_links_case", "ok", "0")(tl_ok)
    done = subprocess.run([sys.executable, "-I", "-B", SCRIPT, "--tag-links-verdict", tl_ok], stdout=subprocess.PIPE, text=True)
    check("tag links: and 2 on a fail", (done.returncode, done.stdout), (2, te_fails(report.TL_CASES) + "\n"))
check("tag links: the generator's cases are the report's", {c["case"]: c["action"] == "edit" for c in tl_fake.fixture.CASES},
      {name: field is not None for name, field in report.TAG_LINKS_CASES.items()})
for tl_name, tl_tags in tl_fake.fixture.FILES.items():
    check("tag links: %s reads back as made" % tl_name, report.read_tags(tl_name, tl_fake.fixture.file_bytes(tl_name)).fields,
          dict(tl_tags))


# The notes trial's pair, each step passed.
def nt_verdict(*changes, second=()):
    with tempfile.TemporaryDirectory() as root:
        folders = [os.path.join(root, "nt.notes.r%s.app.a1" % part) for part in "12"]
        for part, folder in zip("12", folders):
            os.makedirs(folder)
            lines = ["# spl_probe\t1", "# main_thread\t1", "t_ns\tevent\tthread\ta\tb\tc",
                     "# trial_begin\t1\tindex=0 kind=notes part=%s props=%d" % (part, int(part) - 1)]
            lines += ["# notes_check\t2\tindex=0 name=%s ok=1 why=- ms=1.00 at=0,10,40" % name for name in report.NOTES_STEPS[part]]
            lines += ["# trial_end\t3\tindex=0 kind=notes part=%s status=ok props=%d guard_stops=0" % (part, 2 - int(part))]
            with open(os.path.join(folder, "events-1.tsv"), "w", encoding="utf-8") as f:
                f.write("\n".join(lines) + "\n")
        for change in changes:
            change(folders[0])
        for change in second:
            change(folders[1])
        return report.notes_verdict(*folders)


check("notes: a pair with every step passes", nt_verdict(), "pass")
check("notes: a misplaced note", nt_verdict(pf_field("notes_check", "ok", "0", "name=shown_sort_undo ")),
      "fail: shown_sort_undo: why=- at=0,10,40")
check("notes: a step that never ran", nt_verdict(second=[pf_drop("name=found_shown ")]), "fail: launch 2 ran 2 of its 3 steps, status ok")
check("notes: another playlist has the property", nt_verdict(second=[pf_field("trial_begin", "props", "2")]),
      "fail: the notes property isn't on as many playlists in launch 2 as launch 1 left it on")
NT_TRIAL = ST_PROBE_ALL[ST_PROBE_ALL.index('// --- Trial kind "notes"'):ST_PROBE_ALL.index("void runNotesTrial(")]
check("notes: the probe has each step, by its name or its edit's", [name for names in report.NOTES_STEPS.values() for name in names
      if '"%s"' % name not in NT_TRIAL and not (name.startswith(("shown_", "hidden_", "repeat_")) and
                                               any('{"%s", ' % edit in NT_TRIAL for edit in name.split("_")))], [])
TL_TRIAL = ST_PROBE_ALL[ST_PROBE_ALL.index('// --- Trial kind "tag_links"'):ST_PROBE_ALL.index("void runTagLinksTrial(")]
check_true("tag links: the probe dispatches the kind", '[name isEqualToString:@"tag_links"]' in ST_PROBE_ALL)
check("tag links: the probe knows each action", [action for action in sorted({c["action"] for c in tl_fake.fixture.CASES})
                                                if 'action == "%s"' % action not in TL_TRIAL], [])
check("tag links: and asks for each set", [what for what in report.TAG_LINKS_SETS[3:] if 'add("%s"' % what not in TL_TRIAL], [])
with tempfile.TemporaryDirectory() as root:
    os.makedirs(os.path.join(root, "out", "x"))
    tl_trial = tl_fake.fixture.make_files(os.path.realpath(root), os.path.join(os.path.realpath(root), "out", "x"))
    tl_lines = [line.split("\t") for line in tl_fake.run(tl_trial, 0, 1)]
for tl_tag in ("trial_begin", "tag_links_files", "tag_links_typing", "tag_links_ref", "tag_links_memory", "tag_links_set",
               "tag_links_rebuilt", "trial_end"):
    tl_at = TL_TRIAL.index('note("%s",' % tl_tag) + len('note("%s",' % tl_tag)
    tl_text = "".join(re.findall(r'"([^"]*)"', TL_TRIAL[tl_at:TL_TRIAL.index("(unsigned long)", tl_at)]))
    check("tag links: the fake's %s has the probe's fields, in order" % tl_tag,
          re.findall(r"(\w+)=", next(line[2] for line in tl_lines if line[0] == "# " + tl_tag)), re.findall(r"(\w+)=", tl_text))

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
