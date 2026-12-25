//
//  IntakeReplyDumps.h
//  foo_jl_intake_mac
//
//  ReplyDumps.h for the parsers of the Mac component.
//

#pragma once

#include "../src/Core/IntakeAutoScanResult.h"
#include "../src/Core/IntakeExecuteTracker.h"
#include "../src/Core/IntakeSetupModel.h"
#include "../src/Core/IntakeTagReview.h"
#include "../src/Core/IntakeNames.h"
#include "intake/tests/ReplyDumps.h"

namespace reply_dumps {

using namespace intake;

inline Lines init(std::string_view text) {
    Dump d;
    InitData r;
    std::string why;
    d.put("ok", parseInitData(parseJsonValue(text), r, why));
    d.put("why", why);
    d.put("rulesDir", r.rulesDir);
    d.put("dryRun", r.dryRun);
    d.put("files", r.files);
    d.put("found", r.found);
    return d.lines;
}

inline Lines bootstrap(std::string_view text) {
    Dump d;
    BootstrapData r;
    std::string why;
    d.put("ok", parseBootstrapData(parseJsonValue(text), r, why));
    d.put("why", why);
    d.put("out", r.out);
    d.put("collections", r.collections);
    d.put("artists", r.artists);
    d.put("labels", r.labels);
    d.put("releases", r.releases);
    d.put("unparsed", r.unparsed);
    d.put("readErrors", r.readErrors);
    d.put("readErrorPaths", r.readErrorPaths);
    d.put("report", r.report);
    return d.lines;
}

inline Lines scan(std::string_view text) {
    Dump d;
    const ScanReply r = readScanReply(parseJsonValue(text));
    d.put("counted", r.counted);
    d.put("writtenCount", r.writtenCount);
    d.put("keptCount", r.keptCount);
    d.each("written", r.written, [&](const ScanWrittenRoot &root) {
        d.put("id", root.id);
        d.put("rootPath", root.rootPath);
        d.put("status", root.status);
        d.put("tierEligible", root.tierEligible);
    });
    d.put("deferred", r.deferred);
    return d.lines;
}

inline void tagRow(Dump &d, const TagFieldRow &row) {
    d.put("field", row.field);
    d.put("alias", row.alias);
    d.put("path", row.path);
    d.put("writable", row.writable);
    d.each("current", row.current, [&](const TagCurrentGroup &g) {
        d.put("value", g.value);
        d.put("paths", g.paths);
    });
    d.each("candidates", row.candidates, [&](const TagCandidate &c) {
        d.put("source", c.source);
        d.put("sourceKey", c.sourceKey);
        d.put("value", c.value);
        d.put("hint", c.hint);
        d.put("hintRaw", c.hintRaw);
        d.put("reasons", c.reasons);
        std::vector<std::string> agree;
        for (const TagSource source : c.agree) agree.push_back(tagSourceKey(source));
        d.put("agree", agree);
    });
}

inline void tagSource(Dump &d, const TagSourceRelease &s) {
    d.put("present", s.present);
    d.put("releaseId", s.releaseId);
    d.put("hasDistance", s.hasDistance);
    d.put("distance", s.distance);
    d.put("search", s.search);
    d.each("alternatives", s.alternatives, [&](const TagAlternative &a) {
        d.put("releaseId", a.releaseId);
        d.put("title", a.title);
        d.put("date", a.date);
        d.put("country", a.country);
        d.put("format", a.format);
        d.put("catno", a.catno);
        d.put("hasDistance", a.hasDistance);
        d.put("distance", a.distance);
        d.put("trackCount", a.trackCount);
    });
}

inline Lines tags(std::string_view text) {
    Dump d;
    const TagsParseResult r = parseTagsReply(parseJsonValue(text), {"itk_00000001", ""});
    d.put("ok", r.ok);
    d.put("error", r.error);
    d.put("skipped", r.skipped);
    const TagRelease &x = r.release;
    d.put("id", x.id);
    d.put("rootPath", x.rootPath);
    d.put("releaseDir", x.releaseDir);
    d.put("status", x.status);
    d.put("filesFrom", x.filesFrom);
    d.put("filesFromRaw", x.filesFromRaw);
    d.put("tidal", x.tidal);
    d.in("mb", [&] { tagSource(d, x.mb); });
    d.in("discogs", [&] { tagSource(d, x.discogs); });
    d.put("canonical", x.canonical);
    d.put("mbAlignment", x.mbAlignment);
    d.put("discogsAlignment", x.discogsAlignment);
    d.each("album", x.album, [&](const TagFieldRow &row) { tagRow(d, row); });
    d.each("tracks", x.tracks, [&](const TagTrack &t) {
        d.put("path", t.path);
        d.put("disc", t.disc);
        d.put("track", t.track);
        d.put("writable", t.writable);
        d.put("notWritableReason", t.notWritableReason);
        d.each("fields", t.fields, [&](const TagFieldRow &row) { tagRow(d, row); });
    });
    d.each("notWritable", x.notWritable, [&](const auto &entry) {
        d.put("path", entry.first);
        d.put("reason", entry.second);
    });
    d.in("choices", [&] {
        const TagStoredChoices &c = x.choices;
        d.put("present", c.present);
        d.put("stale", c.stale);
        d.put("written", c.written);
        d.put("by", c.by);
        d.put("madeAt", c.madeAt);
        d.put("appliedAt", c.appliedAt);
        d.put("releaseMb", c.releaseMb);
        d.put("releaseDiscogs", c.releaseDiscogs);
        d.each("changes", c.changes, [&](const TagStoredChange &change) {
            d.put("path", change.path);
            d.put("field", change.field);
            d.put("source", change.source);
            d.put("value", change.value);
        });
    });
    d.each("undo", x.undo, [&](const TagUndoRecord &u) {
        d.put("undoId", u.undoId);
        d.put("ts", u.ts);
        d.put("state", u.state);
        d.put("tagChanges", u.tagChanges);
    });
    d.put("issues", x.issues);
    d.put("recoveryPending", x.recoveryPending);
    d.put("writeInProgress", x.writeInProgress);
    return d.lines;
}

inline Lines tagApply(std::string_view text) {
    Dump d;
    const TagApplyReply r = parseTagApplyReply(parseJsonValue(text));
    d.put("ok", r.ok);
    d.put("error", r.error);
    d.put("id", r.id);
    d.put("rootPath", r.rootPath);
    d.put("releaseDir", r.releaseDir);
    d.put("mode", r.mode);
    d.put("recovered", r.recovered);
    d.put("undoId", r.undoId);
    const auto row = [&](const TagApplyRow &x) {
        d.put("path", x.path);
        d.put("pathNull", x.pathNull);
        d.put("field", x.field);
        d.put("scope", x.scope);
        d.put("source", x.source);
        d.put("reason", x.reason);
        d.put("before", x.before);
        d.put("after", x.after);
    };
    d.each("applied", r.applied, row);
    d.each("skipped", r.skipped, row);
    d.put("hasTargetPath", r.hasTargetPath);
    d.put("targetBefore", r.targetBefore);
    d.put("targetAfter", r.targetAfter);
    d.put("replacedSpellings", r.replacedSpellings);
    d.put("issues", r.issues);
    return d.lines;
}

inline Lines runFile(std::string_view text) {
    Dump d;
    RunFile r;
    std::string error;
    const bool ok = parseRunFile(text, r, error);
    d.put("ok", ok);
    d.put("error", error);
    d.put("command", cliCommandName(r.command));
    d.put("provisional", r.provisional);
    d.put("pid", r.pid);
    d.put("start.seconds", r.start.seconds);
    d.put("start.micros", r.start.micros);
    d.put("ids", r.ids);
    d.put("rootPaths", r.rootPaths);
    d.put("output", r.output);
    d.put("recorded", r.followUps.recorded);
    d.put("swap", r.followUps.swap);
    d.put("deleteLocal", r.followUps.deleteLocal);
    d.put("form", tagWriteFormWord(r.tagForm));
    d.put("releaseDir", r.releaseDir);
    d.put("undoId", r.undoId);
    d.put("label", r.label);
    // What is written back: the file's own form.
    if (ok) d.put("written", formatRunFile(r));
    return d.lines;
}

} // namespace reply_dumps
