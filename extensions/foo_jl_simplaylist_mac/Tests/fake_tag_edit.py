"""fake_tag_edit.py - what a tag_edit trial leaves (S47), without foobar2000: the probe's lines, and the edits in the files.

Tests/probe_report_check.py builds launches with it for the verdict's cases, and probe_sandbox_selftest.sh's fake app runs the
trial with it. Only what a passing launch would have, and for losing=<case> a file whose COMMENT the edit lost: the fault the
trial is there to find.
"""

import importlib.util
import os
from urllib.parse import quote

HERE = os.path.dirname(os.path.abspath(__file__))

_spec = importlib.util.spec_from_file_location(
    "make_tag_fixture", os.path.join(HERE, "..", "Scripts", "fixtures", "make_tag_fixture.py"))
fixture = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(fixture)


def word(text):
    return "-" if text is None else '"%s"' % quote(text, safe="-_./;")


def words(values):
    return ",".join(word(v) for v in values) or "none"


def shown_text(case, values):
    if case["field"] == "TRACKNUMBER":
        return values[0].zfill(2)
    if case["source"] == "sheet.cue":
        return "Sheet One"
    if case.get("shown") == "fallback":
        return {"TITLE": "bare", "ARTIST": "Fixture Various"}[case["field"]]
    # Rows leaves a built-in column's missing value blank.
    return ", ".join(values) or ("" if case["style"] == "rows" and case["column"].startswith("builtin.") else "?")


def write_edit(folder, case, losing):
    """The case's file as the edit leaves it: written where a write is wanted, or with the probe's own change."""
    path = os.path.join(folder, case["file"])
    if case["want"] is not None:
        tags = [(name, values) for name, values in fixture.TAGS[case["source"]]
                if name not in (case["field"], case.get("also")) and not (losing and name == "COMMENT")]
        if case["want"]:
            tags += [(name, case["want"]) for name in (case["field"], case.get("also")) if name]
        with open(path, "wb") as f:
            f.write(fixture.tagged_bytes(case["source"], tags))
    elif case.get("disk"):
        with open(path, "rb") as f:
            data = f.read()
        with open(path, "wb") as f:
            f.write(data.replace(case["disk"][0].encode(), case["disk"][1].encode(), 1))


def run(trial, index, now, losing=None):
    """Makes the edits and returns the trial's lines, now being the time on them."""
    lines = ["# trial_begin\t%d\tindex=%d kind=tag_edit cases=%d folder=ok" % (now, index, len(trial["cases"])),
             "# tag_fixture\t%d\tindex=%d files=%d status=ok" % (now, index, sum(c["end"] != "direct" for c in trial["cases"]))]
    for case in trial["cases"]:
        write_edit(trial["folder"], case, losing == case["case"])
        disk = case.get("disk")
        after = case["want"] if case["want"] is not None else [disk[1]] if disk else case["from"]
        direct = case.get("direct")
        shown = None if direct else shown_text(case, case["from"])
        opened = case["opens"]
        told = case["case"].endswith("_changed") or direct == "stale"
        step = {"write": "write", "same": "already", "stale": "changed"}.get(direct, "none" if direct else "-")
        code = {"write": "0", "same": "0", "stale": "0"}.get(direct, "-")
        lines.append(
            "# tag_edit\t%d\tindex=%d case=%s n=%d file=%s field=%s style=%s why=- row=%d hit=%d waited=%d opened=%d start=%s "
            "placeholder=%s shown=%s kept=%s closed=1 before=%s after=%s shown_after=%s settled=1 step=%s code=%s refused=%s "
            "popup=%d popup_title=%s popup_text=%s console=none ms=1" % (
                now, index, case["case"], case["number"], word(case["file"]), word(case["field"]), case["style"],
                -1 if direct else 0, not direct, not direct, opened, word("; ".join(case["from"])) if opened else "-",
                word(shown) if opened and case.get("shown") == "fallback" else word("") if opened else "-", word(shown),
                "1" if case["end"] == "refused" else "-", words(case["from"]), words(after),
                "-" if direct or case["end"] == "remove" else word(shown_text(case, after)), step, code,
                "-" if not direct else str(int(step == "none")), told, word("SimPlaylist") if told else "-",
                word("The file has changed.") if told else "-"))
    lines.append("# trial_end\t%d\tindex=%d kind=tag_edit status=ok active=scratch cases=%d elapsed_ms=1 guard_stops=0"
                 % (now, index, len(trial["cases"])))
    return lines
