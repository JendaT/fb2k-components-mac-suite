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
def section(title):
    start = text.index("## " + title)
    end = text.find("\n## ", start + 1)
    return text[start:end]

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
check("no art flag for what a cut always does", no_draw_after.flags, [])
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

# A flick trial and overscan. Made here, as no fixture launch has them and the golden report shouldn't.
def flick_launch(events, end_fields):
    launch = report.Launch("flick.10k-deep.r1.app.a1", "10k-deep", 1, "app", 1, FIXTURES)
    launch.main_thread = 259
    launch.events = [report.Event(*e) for e in events]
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
                 (1300000000, "art_abort", 259, 0, 0, 0), (1700000000, "flick_e", 259, 0, 0, 0)]
flick_events += draw_at(1800000000, 2)
flick_events += draw_at(1900000000, 0, flags=2)  # not the whole view, so it doesn't count
flick_events += draw_at(2000000000, 0)
_, flick_trial = flick_launch(flick_events, {"status": "settled", "active_ok": "1"})
check("the flick's length", flick_trial.metrics["flick_ms"], 700.0)
check("art from the last step, a full draw with none left", flick_trial.metrics["flick_art"], 300.0)
check("requests in view", flick_trial.metrics["art_requests"], 1)
check("overscan apart", flick_trial.metrics["art_requests_over"], 1)
check("aborts", flick_trial.metrics["art_aborts"], 1)
check("the longest draw", flick_trial.metrics["flick_draw_longest"], 1.0)
check("no flags", flick_trial.flags, [])

flick_launch_row, _ = flick_launch(flick_events, {"status": "settled", "active_ok": "1"})
flick_table = report.flick_lines([flick_launch_row])
check("the flick table's heading", flick_table[0], "## Flick")
check_true("its row", "| 10k | 1 | 700.0 / 700.0 | 300.0 / 300.0 | 1.0 / 1.0 | 1 | 1 | 1 |" in flick_table)
check("no flick trials, no table", report.flick_lines([]), [])
_, flick_never = flick_launch(flick_events[:6] + [(1700000000, "flick_e", 259, 0, 0, 0)], {"status": "timeout", "active_ok": "0"})
check_true("a flick that timed out says so", "timeout" in flick_never.flags)
check_true("and on another playlist", "another playlist was active" in flick_never.flags)
check_true("and with no art", report.NEVER_ALL_ART in flick_never.flags)
_, flick_broken = flick_launch(flick_events[:6], {})
check_true("one that didn't finish", "unfinished" in flick_broken.flags)
check_true("with no end mark", "no flick_b or flick_e" in flick_broken.flags)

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
