//
//  MVConfig.mm
//  foo_jl_milkvanced_mac
//

#import "MVConfig.h"
#include "../fb2k_sdk.h"
#include "../Core/TransitionCore.h"
#include <string>

std::atomic<bool> g_mvShutDown{false};

NSString *const MVConfigDidChangeNotification = @"MVConfigDidChangeNotification";

namespace {

const char *const kPrefix = "foo_jl_milkvanced.";
const char *const kPresetFolder = "preset_folder";       // string, "" = default
const char *const kAutoAdvance  = "auto_advance_seconds"; // double
const char *const kShuffle      = "shuffle";              // bool as int
const char *const kSimilar      = "similar_presets";      // bool as int
const char *const kSimilarBy    = "similar_by";           // int: 0 folder, 1 settings
const char *const kLastPreset   = "last_preset";          // string
const char *const kChangeOnBeat = "change_on_beat";       // bool as int
const char *const kBlend        = "blend_seconds";        // double
const char *const kAdvanceRand  = "auto_advance_random_seconds"; // double

const double kDefaultAutoAdvance = milk::kAutoAdvanceDefaultSeconds;

std::string fullKey(const char *key) { return std::string(kPrefix) + key; }

fb2k::configStore::ptr store() {
    if (g_mvShutDown.load()) return nullptr;
    try { return fb2k::configStore::get(); } catch (...) { return nullptr; }
}

NSString *getString(const char *key) {
    try {
        auto s = store();
        if (s.is_valid()) {
            fb2k::stringRef v = s->getConfigString(fullKey(key).c_str(), "");
            if (v.is_valid()) return [NSString stringWithUTF8String:v->c_str()] ?: @"";
        }
    } catch (...) {}
    return @"";
}

void setString(const char *key, NSString *value) {
    try {
        auto s = store();
        if (s.is_valid()) s->setConfigString(fullKey(key).c_str(), (value ?: @"").UTF8String);
    } catch (...) {}
}

void postChange() {
    [[NSNotificationCenter defaultCenter] postNotificationName:MVConfigDidChangeNotification object:nil];
}

NSString *defaultFolder() {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/foobar2000-v2/milkvanced-presets"];
}

} // namespace

NSString *MVPresetFolder(void) {
    NSString *path = getString(kPresetFolder);
    if (path.length == 0) path = defaultFolder();
    return path.stringByExpandingTildeInPath;
}

NSString *MVEnsurePresetFolder(void) {
    NSString *path = MVPresetFolder();
    if ([path isEqualToString:defaultFolder()] && ![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        [[NSFileManager defaultManager] createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];
    }
    return path;
}

void MVSetPresetFolder(NSString *path) {
    NSString *value = path.length ? path.stringByStandardizingPath : @"";
    if ([value isEqualToString:defaultFolder()]) value = @"";
    if ([value isEqualToString:getString(kPresetFolder)]) return;
    setString(kPresetFolder, value);
    postChange();
}

double MVAutoAdvanceSeconds(void) {
    try {
        auto s = store();
        if (s.is_valid()) return s->getConfigFloat(fullKey(kAutoAdvance).c_str(), kDefaultAutoAdvance);
    } catch (...) {}
    return kDefaultAutoAdvance;
}

void MVSetAutoAdvanceSeconds(double seconds) {
    if (seconds == MVAutoAdvanceSeconds()) return;
    try {
        auto s = store();
        if (s.is_valid()) s->setConfigFloat(fullKey(kAutoAdvance).c_str(), seconds);
    } catch (...) {}
    postChange();
}

double MVAutoAdvanceRandomSeconds(void) {
    try {
        auto s = store();
        if (s.is_valid())
            return milk::clampAutoAdvanceRandomSeconds(
                s->getConfigFloat(fullKey(kAdvanceRand).c_str(), milk::kAutoAdvanceRandomDefaultSeconds));
    } catch (...) {}
    return milk::kAutoAdvanceRandomDefaultSeconds;
}

void MVSetAutoAdvanceRandomSeconds(double seconds) {
    seconds = milk::clampAutoAdvanceRandomSeconds(seconds);
    if (seconds == MVAutoAdvanceRandomSeconds()) return;
    try {
        auto s = store();
        if (s.is_valid()) s->setConfigFloat(fullKey(kAdvanceRand).c_str(), seconds);
    } catch (...) {}
    postChange();
}

BOOL MVShuffle(void) {
    try {
        auto s = store();
        if (s.is_valid()) return s->getConfigInt(fullKey(kShuffle).c_str(), 1) != 0;
    } catch (...) {}
    return YES;
}

void MVSetShuffle(BOOL shuffle) {
    if (shuffle == MVShuffle()) return;
    try {
        auto s = store();
        if (s.is_valid()) s->setConfigInt(fullKey(kShuffle).c_str(), shuffle ? 1 : 0);
    } catch (...) {}
    postChange();
}

BOOL MVSimilarPresets(void) {
    try {
        auto s = store();
        if (s.is_valid()) return s->getConfigInt(fullKey(kSimilar).c_str(), 1) != 0;
    } catch (...) {}
    return YES;
}

void MVSetSimilarPresets(BOOL on) {
    if (on == MVSimilarPresets()) return;
    try {
        auto s = store();
        if (s.is_valid()) s->setConfigInt(fullKey(kSimilar).c_str(), on ? 1 : 0);
    } catch (...) {}
    postChange();
}

MVSimilarByMode MVSimilarBy(void) {
    try {
        auto s = store();
        if (s.is_valid()) return s->getConfigInt(fullKey(kSimilarBy).c_str(), 0) == 1 ? MVSimilarBySettings : MVSimilarByFolder;
    } catch (...) {}
    return MVSimilarByFolder;
}

void MVSetSimilarBy(MVSimilarByMode mode) {
    if (mode != MVSimilarBySettings) mode = MVSimilarByFolder;
    if (mode == MVSimilarBy()) return;
    try {
        auto s = store();
        if (s.is_valid()) s->setConfigInt(fullKey(kSimilarBy).c_str(), (int64_t)mode);
    } catch (...) {}
    postChange();
}

BOOL MVChangeOnBeat(void) {
    try {
        auto s = store();
        if (s.is_valid()) return s->getConfigInt(fullKey(kChangeOnBeat).c_str(), 1) != 0;
    } catch (...) {}
    return YES;
}

void MVSetChangeOnBeat(BOOL on) {
    if (on == MVChangeOnBeat()) return;
    try {
        auto s = store();
        if (s.is_valid()) s->setConfigInt(fullKey(kChangeOnBeat).c_str(), on ? 1 : 0);
    } catch (...) {}
    postChange();
}

double MVBlendSeconds(void) {
    try {
        auto s = store();
        if (s.is_valid())
            return milk::clampBlendSeconds(s->getConfigFloat(fullKey(kBlend).c_str(), milk::kBlendDefaultSeconds));
    } catch (...) {}
    return milk::kBlendDefaultSeconds;
}

void MVSetBlendSeconds(double seconds) {
    seconds = milk::clampBlendSeconds(seconds);
    if (seconds == MVBlendSeconds()) return;
    try {
        auto s = store();
        if (s.is_valid()) s->setConfigFloat(fullKey(kBlend).c_str(), seconds);
    } catch (...) {}
    postChange();
}

NSString *MVShownFilePath(void) {
    return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/foobar2000-v2/milkvanced-shown.bin"];
}

NSString *MVLastPreset(void) { return getString(kLastPreset); }

void MVSetLastPreset(NSString *path) {
    if ([path ?: @"" isEqualToString:getString(kLastPreset)]) return;
    setString(kLastPreset, path);   // internal bookkeeping: no change notification
}
