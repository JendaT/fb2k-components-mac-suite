//
//  MirrorCases.h
//
//  What tests/fixtures/mirror.txt was recorded from: seeded sequences of disks, settings, scans and time around the
//  mirror SSD, with the published state after each step. A MirrorSubject takes and gives plain values.
//

#pragma once

#include "plorg/tests/TreeCases.h"

#include <cstddef>
#include <cstdint>
#include <map>
#include <string>
#include <vector>

namespace mirror_cases {

using tree_cases::hashed;
using tree_cases::Random;
using tree_cases::shown;
using tree_cases::Strings;

struct Volume {
    std::string uuid, name, mountPath, device;
};
struct Walk {
    bool ok = true, rootMissing = false;
    std::string error;
    size_t files = 0;
};

struct World {
    // Settings; an empty text is none, enabled -1 is not stored.
    int enabled = -1;
    std::string uuid, name, subfolder, shareFolder;

    std::vector<Volume> volumes;
    std::map<std::string, std::string> links;   // text of a link by its path
    Walk walk;                                  // how the next one ends
    int minutes = 0;
    std::string log;

    void note(const std::string &line) { log += line + '\n'; }
};

enum class Disk { Appeared, Disappeared, Changed };

// The world is told: "walk <folder>" as a scan runs, "scan ..." as its result arrives, "snapshot" and "handler" as one
// is published, "status" when the line may have changed, "log ..." for the console.
struct MirrorSubject {
    virtual ~MirrorSubject() = default;
    virtual void start() = 0;
    virtual void stop() = 0;
    virtual void settingsChanged() = 0;
    virtual void rescan() = 0;
    virtual void disk(Disk event, const Volume &volume) = 0;   // an empty uuid, name or mountPath is none
    virtual void runMain() = 0;
    virtual void runLane() = 0;
    virtual void passMinutes(int minutes) = 0;
    virtual std::string status() = 0;       // numbers as "#5", times as "@<minutes>"
    virtual std::string snapshot() = 0;     // "<state> <generation> <keys or -> <prefixes>", or "none"
};

inline const std::string kFirst = "AAAAAAAA-0000-0000-0000-000000000001", kSecond = "BBBBBBBB-0000-0000-0000-000000000002";

inline Volume volume(Random &r) {
    static const std::vector<Volume> kVolumes = {
        {kFirst, "SSD", "/Volumes/SSD", "disk4s1"}, {kFirst, "SSD", "/Volumes/SSD", "disk4s1"},
        {kFirst, "SSD", "/Volumes/SSD 1", "disk5s1"}, {kFirst, "Renamed", "/Volumes/SSD", "disk4s1"},
        {kFirst, "", "/Volumes/SSD", ""}, {kSecond, "Other", "/Volumes/Other", "disk6s1"},
        {kSecond, "Other", "/Volumes/SSD", "disk4s1"}, {"", "Card", "/Volumes/Card", "disk4s1"},
        {kFirst, "SSD", "", "disk4s1"}, {kSecond, "B\xC5\x99", "/Volumes/B\xC5\x99", "disk7"},
    };
    return r.of(kVolumes);
}

inline void changeSettings(Random &r, World &w) {
    static const Strings kUuids = {kFirst, kFirst, kFirst, "aaaaaaaa-0000-0000-0000-000000000001", "bbbbbbbb-0000-0000-0000-000000000002", ""};
    static const Strings kSubfolders = {"", "", "", "sub/dir", "music", "a/./b//", "../x", "/abs"};
    static const Strings kShares = {"~/Share", "~/Share", "~/Share", "~/Share", "/Users/u/NAS/", "relative", " ~/Share", ""};
    switch (r.below(5)) {
        case 0: w.enabled = r.oneIn(6) ? 0 : r.oneIn(3) ? -1 : 1; break;
        case 1: w.uuid = r.of(kUuids); break;
        case 2: w.subfolder = r.of(kSubfolders); break;
        case 3: w.shareFolder = r.of(kShares); break;
        default: break;                         // told without a change
    }
}

inline std::string run(uint32_t seed, World &w, MirrorSubject &t) {
    static const Strings kTargets = {"", "/Volumes/nas/music", "../nas", "/Users/u/Share", "/"};
    Random r(seed);
    const auto link = [&](const std::string &path) {
        const std::string target = r.of(kTargets);
        if (target.empty()) w.links.erase(path);
        else w.links[path] = target;
    };
    const auto mount = [&] {
        w.volumes.clear();
        const size_t count = r.below(4);
        for (size_t i = 0; i < count; i++) {
            const Volume v = volume(r);
            if (!v.uuid.empty() && !v.mountPath.empty()) w.volumes.push_back(v);
        }
    };
    if (!r.oneIn(5)) {
        w.uuid = kFirst;
        w.shareFolder = "~/Share";
    }
    for (int i = 0; i < 2; i++) changeSettings(r, w);
    w.walk.files = r.below(2000);
    mount();
    link("/Users/u/Share");

    const auto after = [&](const std::string &what) {
        w.note(what + ": " + t.status() + " | " + t.snapshot() + " | " + std::to_string(w.enabled) + ' ' + w.name);
    };
    after("before");
    if (r.oneIn(10)) t.settingsChanged();       // does nothing before the start
    t.start();
    after("start");
    const size_t steps = 6 + r.below(20);
    for (size_t i = 0; i < steps; i++) {
        const size_t kind = r.below(16);
        switch (kind) {
            case 0: case 1: changeSettings(r, w); t.settingsChanged(); break;
            case 2: mount(); break;
            case 3: t.rescan(); break;
            case 4: case 5: {
                const size_t event = r.below(3);
                t.disk(static_cast<Disk>(event), volume(r));
                break;
            }
            case 6: link("/Users/u/Share"); break;
            case 7: link("/Users/u/NAS"); break;
            case 8:
                w.walk = {};
                w.walk.files = r.below(2000);
                if (r.oneIn(2)) {
                    w.walk.ok = false;
                    w.walk.rootMissing = r.oneIn(2);
                    w.walk.error = w.walk.rootMissing ? "root missing" : r.oneIn(3) ? "bad \xFF" : "no r\xC5\x99" "ead";
                }
                break;
            case 9: case 10: t.runLane(); break;
            case 11: t.runMain(); break;
            case 12: case 13: t.runLane(); t.runMain(); break;
            case 14: t.passMinutes(static_cast<int>(1 + r.below(40))); break;
            default:
                if (r.oneIn(6)) t.stop();
                else t.start();
                break;
        }
        after(std::to_string(kind));
    }
    return w.log;
}

const uint32_t kSeeds = 1500;

} // namespace mirror_cases
