//
//  MirrorSelfTest.mm
//  foo_plorg_mac
//
//  [plorg mirror selftest] TEMPORARY live check for %plorg_mirror_status%.
//  Logs to the foobar2000 console and ~/Library/Logs/foobar2000/jl_plorg_mirror_selftest.log;
//  revert before merge.
//

#include "../fb2k_sdk.h"
#import "../Core/MirrorStatusService.h"
#include "MirrorSelfTest.h"

#include <cstdio>
#include <cstring>
#include <mutex>
#include <vector>

using namespace plorg_mirror;

namespace {

NSString *clockNow() {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [[NSDateFormatter alloc] init];
        formatter.dateFormat = @"HH:mm:ss.SSS";
    });
    return [formatter stringFromDate:[NSDate date]];
}

// Also appended to ~/Library/Logs/foobar2000/jl_plorg_mirror_selftest.log, so
// the live check can be read without the console window.
void appendToLogFile(const char *text) {
    static std::mutex mutex;
    static FILE *file = nullptr;
    static bool opened = false;
    std::lock_guard<std::mutex> lock(mutex);
    if (!opened) {
        opened = true;
        NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Logs/foobar2000"];
        [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES
                                                   attributes:nil error:nil];
        NSString *path = [dir stringByAppendingPathComponent:@"jl_plorg_mirror_selftest.log"];
        file = fopen(path.fileSystemRepresentation, "a");
        if (file) {
            NSString *stamp = [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                             dateStyle:NSDateFormatterShortStyle
                                                             timeStyle:NSDateFormatterMediumStyle];
            fprintf(file, "=== session start %s ===\n", stamp.UTF8String ?: "");
        }
    }
    if (!file) return;
    fprintf(file, "%s\n", text);
    fflush(file);
}

void logLine(NSString *line) {
    NSString *text = [NSString stringWithFormat:@"%@ %@", clockNow(), line ?: @"(unprintable)"];
    const char *utf8 = text.UTF8String ?: "(unprintable)";
    FB2K_console_formatter() << "[plorg mirror selftest] " << utf8;
    appendToLogFile(utf8);
}

// %s in a format reads the system C string encoding, not UTF-8.
NSString *ns(const std::string &s) {
    return [NSString stringWithUTF8String:s.c_str()] ?: @"(not UTF-8)";
}

const char *stateName(MirrorState state) {
    switch (state) {
        case MirrorState::Off: return "Off";
        case MirrorState::NotConnected: return "NotConnected";
        case MirrorState::Indexing: return "Indexing";
        case MirrorState::Ready: return "Ready";
        case MirrorState::ScanFailed: return "ScanFailed";
    }
    return "?";
}

} // namespace

void PlorgMirrorSelfTestDiskEvent(const char *kind, const std::string &bsdName,
                                  NSString *uuid, NSString *mountPath) {
    logLine([NSString stringWithFormat:@"DA %s bsd=%@ uuid=%@ path=%@",
             kind, bsdName.empty() ? @"-" : ns(bsdName), uuid ?: @"-", mountPath ?: @"-"]);
}

void PlorgMirrorSelfTestScan(double seconds, size_t files, bool ok,
                             const std::string &error, bool discarded) {
    logLine([NSString stringWithFormat:@"scan %s in %.3f s, %zu files%s%@",
             ok ? "ok" : "FAILED", seconds, files,
             discarded ? " (discarded: mount or folder changed)" : "",
             error.empty() ? @"" : [@", error: " stringByAppendingString:ns(error)]]);
}

void PlorgMirrorSelfTestRefresh(double seconds, size_t collected, size_t unique, size_t changed) {
    logLine([NSString stringWithFormat:@"refresh pass in %.3f s: %zu handles collected, %zu unique, "
             @"%zu changed -> one dispatch_refresh", seconds, collected, unique, changed]);
}

void PlorgMirrorSelfTestSnapshot() {
    std::shared_ptr<const MirrorSnapshot> snapshot = PlorgMirrorCurrentSnapshot();
    if (!snapshot) {
        logLine(@"snapshot: none");
        return;
    }
    NSMutableString *prefixes = [NSMutableString string];
    for (const MirrorPrefix &p : snapshot->prefixes) {
        [prefixes appendFormat:@" %@", ns(p.raw)];
    }
    logLine([NSString stringWithFormat:@"snapshot: state=%s generation=%llu index=%zu keys, prefixes:%@",
             stateName(snapshot->state), (unsigned long long)snapshot->mountGeneration,
             snapshot->index ? snapshot->index->size() : (size_t)0,
             prefixes.length ? prefixes : @" (none)"]);

    auto pm = playlist_manager::get();
    const size_t active = pm->get_active_playlist();
    if (active == SIZE_MAX) {
        logLine(@"active playlist: none");
        return;
    }
    pfc::string8 name;
    pm->playlist_get_name(active, name);
    metadb_handle_list items;
    pm->playlist_get_all_items(active, items);

    size_t counts[5] = {0, 0, 0, 0, 0};
    std::vector<std::string> onExamples, offExamples;
    const size_t count = items.get_count();
    for (size_t i = 0; i < count; i++) {
        const char *path = items[i]->get_path();
        if (!path) continue;
        MirrorValue v = mirrorValueForPath(snapshot.get(), path, strlen(path));
        counts[(size_t)v]++;
        if (v == MirrorValue::OnSSD && onExamples.size() < 3) onExamples.push_back(path);
        if (v == MirrorValue::NotOnSSD && offExamples.size() < 3) offExamples.push_back(path);
    }
    logLine([NSString stringWithFormat:@"active playlist \"%@\" (%zu tracks): on SSD %zu, not on SSD %zu, "
             @"SSD not connected %zu, SSD indexing %zu, none %zu",
             ns(name.c_str()), count,
             counts[(size_t)MirrorValue::OnSSD], counts[(size_t)MirrorValue::NotOnSSD],
             counts[(size_t)MirrorValue::NotConnected], counts[(size_t)MirrorValue::Indexing],
             counts[(size_t)MirrorValue::None]]);
    for (const std::string &p : onExamples) logLine([@"  on SSD: " stringByAppendingString:ns(p)]);
    for (const std::string &p : offExamples) logLine([@"  not on SSD: " stringByAppendingString:ns(p)]);
}
