//
//  IntakeRunFile.cpp
//  foo_jl_intake
//

#include "intake/IntakeRunFile.h"

#include <algorithm>
#include <chrono>
#include <unordered_set>
#include <utility>

#include "common/Text.h"
#include "intake/IntakeCommandArgs.h"  // isSidecarId
#include "intake/IntakeJson.h"

JL_COMPONENT_BEGIN(intake)

namespace {

constexpr size_t kMaxTokenLength = 64;

bool tokenChar(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-';
}

bool isStemWithPrefix(std::string_view stem, std::string_view prefix) {
    if (stem.size() <= prefix.size() || stem.compare(0, prefix.size(), prefix) != 0) return false;
    const std::string_view token = stem.substr(prefix.size());
    if (token.empty() || token.size() > kMaxTokenLength) return false;
    return std::all_of(token.begin(), token.end(), tokenChar);
}

std::string padded(std::int64_t value, size_t width) {
    const std::string digits = std::to_string(value);
    return digits.size() < width ? std::string(width - digits.size(), '0') + digits : digits;
}

// Empty when it is not UTF-8.
Json textValue(const std::string &s) {
    return Json::string(text::decodeLikeNSString(s).value_or(std::string()));
}

// An integral JSON number (not a boolean, not a fraction) in [low, high].
bool integerIn(const Json *value, std::int64_t low, std::int64_t high, std::int64_t &out) {
    const std::optional<std::int64_t> v = value != nullptr ? value->asInt() : std::nullopt;
    if (!v || *v < low || *v > high) return false;
    out = *v;
    return true;
}

} // anonymous namespace

bool isRunStem(std::string_view stem) {
    return isStemWithPrefix(stem, kRunFilePrefix) || isStemWithPrefix(stem, kTagWriteRunPrefix);
}

bool isTagWriteStem(std::string_view stem) {
    return isStemWithPrefix(stem, kTagWriteRunPrefix);
}

bool parseRunFileName(std::string_view name, std::string &stem, RunFileKind &kind) {
    static const struct {
        std::string_view ext;
        RunFileKind kind;
    } kExts[] = {{".run", RunFileKind::Run}, {".json", RunFileKind::Output}, {".tmp", RunFileKind::Temp}};
    for (const auto &e : kExts) {
        if (!name.ends_with(e.ext)) continue;
        const std::string_view s = name.substr(0, name.size() - e.ext.size());
        if (!isRunStem(s)) return false;
        stem = std::string(s);
        kind = e.kind;
        return true;
    }
    return false;
}

std::string runFileName(const std::string &stem) {
    return stem + ".run";
}

std::string runOutputName(const std::string &stem) {
    return stem + ".json";
}

std::string runTempName(const std::string &stem) {
    return stem + ".tmp";
}

std::string newRunStem(WallTime now, const LocalCalendar &calendar, const char *prefix) {
    const CivilTime t = calendar.local(now);
    const auto ms = std::chrono::duration_cast<std::chrono::milliseconds>(now.time_since_epoch()).count() % 1000;
    return prefix + padded(t.date.year, 4) + padded(t.date.month, 2) + padded(t.date.day, 2) + "-" + padded(t.hour, 2) +
           padded(t.minute, 2) + padded(t.second, 2) + "-" + padded(ms, 3);
}

std::string formatRunFile(const RunFile &file) {
    const bool tag = file.command == CliCommand::TagApply;
    Json::Object o;
    const auto put = [&o](const char *key, Json value) { o.push_back({key, std::move(value)}); };
    put("format", Json::integer(1));
    put("command", Json::string(tag ? "tag-apply" : file.command == CliCommand::Resume ? "resume" : "execute"));
    if (tag) {
        put("form", Json::string(tagWriteFormWord(file.tagForm)));
        if (!file.releaseDir.empty()) put("release_dir", textValue(file.releaseDir));
        if (file.tagForm == TagWriteForm::Undo && !file.undoId.empty()) put("undo_id", textValue(file.undoId));
        if (!file.label.empty()) put("label", textValue(file.label));
    }
    if (!file.provisional) {
        put("pid", Json::integer(file.pid));
        put("start_sec", Json::integer(static_cast<std::int64_t>(file.start.seconds)));
        put("start_usec", Json::integer(file.start.micros));
    }
    Json::Array ids;
    for (const std::string &id : file.ids) ids.push_back(textValue(id));
    put("ids", Json::array(std::move(ids)));
    if (!file.rootPaths.empty() && file.rootPaths.size() == file.ids.size()) {
        Json::Array paths;
        for (const std::string &p : file.rootPaths) paths.push_back(textValue(p));
        put("root_paths", Json::array(std::move(paths)));
    }
    put("output", textValue(file.output));
    if (file.followUps.recorded) {
        put("swap_after", Json::boolean(file.followUps.swap));
        put("delete_after", Json::boolean(file.followUps.swap && file.followUps.deleteLocal));
    }
    return writeJson(Json::object(std::move(o)), {.keys = JsonWriteOptions::Keys::Apple, .escapeSlashes = false}) + "\n";
}

bool parseRunFile(std::string_view text, RunFile &out, std::string &error, path::Style style) {
    const Json d = parseJsonValue(text);
    if (d.asObject() == nullptr) {
        error = "not a JSON object";
        return false;
    }
    std::int64_t format = 0;
    if (!integerIn(d.find("format"), 1, 1, format)) {
        error = "format is not 1";
        return false;
    }
    RunFile f;
    const std::string *command = stringOf(d.find("command"));
    if (command != nullptr && *command == "execute") {
        f.command = CliCommand::Execute;
    } else if (command != nullptr && *command == "resume") {
        f.command = CliCommand::Resume;
    } else if (command != nullptr && *command == "tag-apply") {
        f.command = CliCommand::TagApply;
    } else {
        error = "command is not execute, resume or tag-apply";
        return false;
    }
    const bool tag = f.command == CliCommand::TagApply;
    if (tag) {
        if (!parseTagWriteFormWord(textOrEmpty(d.find("form")), f.tagForm)) {
            error = "form is not store, write, undo, clear or recover";
            return false;
        }
        const Json *dir = d.find("release_dir");
        if (dir != nullptr && dir->asString() == nullptr) {
            error = "release_dir is not a string";
            return false;
        }
        f.releaseDir = textOrEmpty(dir);
        if (!f.releaseDir.empty() && !path::isAbsolute(f.releaseDir, style)) {
            error = "release_dir is not an absolute path";
            return false;
        }
        f.undoId = textOrEmpty(d.find("undo_id"));
        f.label = textOrEmpty(d.find("label"));
    }
    const Json *pid = d.find("pid"), *seconds = d.find("start_sec"), *micros = d.find("start_usec");
    std::int64_t sec = 0, usec = 0;
    if (pid == nullptr && seconds == nullptr && micros == nullptr) {
        f.provisional = true;  // written before the spawn
    } else if (!integerIn(pid, 2, INT32_MAX, f.pid)) {
        error = "pid is not an integer of 2 or more";
        return false;
    } else if (!integerIn(seconds, 1, INT64_MAX, sec)) {
        error = "start_sec is not a positive integer";
        return false;
    } else if (!integerIn(micros, 0, 999999, usec)) {
        error = "start_usec is not an integer from 0 to 999999";
        return false;
    }
    f.start.seconds = static_cast<std::uint64_t>(sec);
    f.start.micros = static_cast<std::uint32_t>(usec);
    const Json *idsValue = d.find("ids");
    const Json::Array *ids = idsValue != nullptr ? idsValue->asArray() : nullptr;
    if (tag) {
        // One release: at most one id, the folder when there is none.
        if (ids == nullptr || ids->size() > 1 || (ids->empty() && f.releaseDir.empty())) {
            error = "ids is not an array of one id (or none, with release_dir)";
            return false;
        }
    } else if (ids == nullptr || ids->empty()) {
        error = "ids is not a non-empty array";
        return false;
    }
    const Json *pathsValue = d.find("root_paths");
    const Json::Array *paths = pathsValue != nullptr ? pathsValue->asArray() : nullptr;
    const bool usePaths = paths != nullptr && paths->size() == ids->size();
    std::unordered_set<std::string> seen;
    for (size_t i = 0; i < ids->size(); i++) {
        const std::string sid = textOrEmpty(&(*ids)[i]);
        if (!isSidecarId(sid)) {
            error = "ids holds something that is not a sidecar id";
            return false;
        }
        if (!seen.insert(sid).second) continue;
        f.ids.push_back(sid);
        if (usePaths) f.rootPaths.push_back(textOrEmpty(&(*paths)[i]));
    }
    f.output = textOrEmpty(d.find("output"));
    std::string stem;
    RunFileKind kind;
    if (!parseRunFileName(f.output, stem, kind) || kind != RunFileKind::Output) {
        error = "output is not an execute-<token>.json file name";
        return false;
    }
    if (isTagWriteStem(stem) != tag) {
        error = tag ? "a tag-apply run names an execute- output" : "an execute run names a tagwrite- output";
        return false;
    }
    // Optional: both booleans, or no follow-ups (an older build's file).
    const Json *swap = d.find("swap_after"), *deleteLocal = d.find("delete_after");
    if (swap != nullptr && swap->asBool() && deleteLocal != nullptr && deleteLocal->asBool()) {
        f.followUps.recorded = true;
        f.followUps.swap = isTrue(swap);
        f.followUps.deleteLocal = isTrue(swap) && isTrue(deleteLocal);
    }
    out = std::move(f);
    return true;
}

JL_COMPONENT_END
