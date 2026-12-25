//
//  IntakeReplyDumps.h
//  foo_jl_intake_mac
//
//  ReplyDumps.h for the parsers of the Mac component.
//

#pragma once

#include "../src/Core/IntakeAutoScanResult.h"
#include "../src/Core/IntakeExecuteTracker.h"
#include "../src/Core/IntakeNames.h"
#include "intake/tests/ReplyDumps.h"

namespace reply_dumps {

using namespace intake;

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
