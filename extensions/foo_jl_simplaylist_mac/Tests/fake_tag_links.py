"""fake_tag_links.py - what a tag_links trial leaves (S48), without foobar2000: the probe's lines, and the edits in the files.

Tests/probe_report_check.py builds launches with it for the verdict's cases, and probe_sandbox_selftest.sh's fake app runs the
trial with it. Only what a passing launch would have, and for differs=True a typed range the core engine finds one track fewer
for: the fault the comparison is there to find.
"""

import importlib.util
import os

HERE = os.path.dirname(os.path.abspath(__file__))

_spec = importlib.util.spec_from_file_location(
    "make_link_fixture", os.path.join(HERE, "..", "Scripts", "fixtures", "make_link_fixture.py"))
fixture = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(fixture)

SETS = [("year", "library", 900), ("genre", "library", 4000), ("bpm", "library", 700), ("typed_bpm", "library", 700),
        ("typed_range", "library", 1500), ("typed_word", "fixture", 2), ("typed_clause", "fixture", 2)]


def write_edit(folder, case):
    name = case["file"]
    field = {"genre": "GENRE", "bpm": "BPM"}[case["kind"]]
    tags = [(key, case["want"] if key == field else values) for key, values in fixture.FILES[name]]
    with open(os.path.join(folder, name), "wb") as f:
        f.write(fixture.base.flac_bytes(tags, True, 4096))


def run(trial, index, now, differs=False):
    """Makes the edits and returns the trial's lines, now being the time on them."""
    lines = []

    def line(tag, text):
        lines.append("# %s\t%d\tindex=%d %s" % (tag, now, index, text))

    line("trial_begin", "kind=tag_links cases=%d element=1 mode=1 engine=1 folder=ok" % len(trial["cases"]))
    line("tag_links_files", "files=%d status=ok" % len(trial["files"]))
    for state, waits, first, last, passes, facets, own, snap in (
            ("launch", "-,-,900.0", 1100.0, 900.0, 1, 400.0, 350.0, 90.0), ("index", "-,-,410.0", 610.0, 410.0, 1, 400.0, -1, -1),
            ("table", "9.0,9.0,9.0", 9.0, 9.0, 0, -1, -1, -1)):
        line("tag_links_typing", "state=%s ok=1 gap_ms=100 keys=7 searches=7 ended=%d waits=%s first_ms=%.1f last_ms=%.1f hits=600 "
             "passes=%d facets_ms=%.2f own_ms=%.2f snap_ms=%.2f" % (state, waits.count("-"), waits, first, last, passes, facets, own, snap))
    line("tag_links_ref", "n=100000 library=99000 second_forms=0 ok=1 ms=2000.00 years=90000 bpms=50000 genres=95000 several=8000")
    line("tag_links_memory", "n=100000 ok=1 rows_bytes=800000 table_bytes=1500000 map_bytes=4000000 make_ms=400.00")
    for engine in ("own", "core"):
        for what, of, want in SETS:
            count = want - (1 if differs and engine == "core" and what == "typed_range" else 0)
            same = count == want
            line("tag_links_set", "engine=%s what=%s of=%s ok=%d count=%d want=%d same=%d same_as_own=%s ms=5.00 tag_ms=%.2f "
                 "facets_ms=-1.00" % (engine, what, of, same, count, want, same, "-" if engine == "own" else str(int(same)),
                                      -1 if what.startswith("typed") else 2))
        if engine == "own":
            line("tag_links_rebuilt", "ok=1 taken=1 rebuild_ms=900.0 passes_before=2 passes_at=3 passes_after=3 page_ms=8.00 "
                 "done_ms=9.00 hits=1500 want=1500 facets_ms=400.00")
    for case in trial["cases"]:
        if case["action"] == "edit":
            write_edit(trial["folder"], case)
        line("tag_links_case", "case=%s ok=1 why=- playing=0 guard_stops=0 " % case["case"])
    line("trial_end", "kind=tag_links status=ok active=scratch cases=%d passed=%d elapsed_ms=60000 guard_stops=0" % (
        len(trial["cases"]), len(trial["cases"])))
    return lines
