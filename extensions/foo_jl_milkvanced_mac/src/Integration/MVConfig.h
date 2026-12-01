//
//  MVConfig.h
//  foo_jl_milkvanced_mac
//
//  Persistent MilkVanced settings (fb2k::configStore; cfg_var does not persist
//  on macOS v2). Main thread only.
//

#pragma once

#import <Foundation/Foundation.h>
#include <atomic>

NS_ASSUME_NONNULL_BEGIN

// Set by initquit::on_quit; nothing touches foobar2000 services afterwards.
extern std::atomic<bool> g_mvShutDown;

// Posted (main thread, no userInfo) when a user-facing setter changes a value
// (not for the last-preset bookkeeping).
extern NSString *const MVConfigDidChangeNotification;

// Default ~/Library/foobar2000-v2/milkvanced-presets/. Does not touch the filesystem.
NSString *MVPresetFolder(void);
// Same path; creates the folder first when it is the default one and missing (scan start).
NSString *MVEnsurePresetFolder(void);
void MVSetPresetFolder(NSString *path);

double MVAutoAdvanceSeconds(void);   // default 16 (MilkDrop 2)
void MVSetAutoAdvanceSeconds(double seconds);
double MVAutoAdvanceRandomSeconds(void);   // default 10: random 0..this extra per preset (clamped 0-30)
void MVSetAutoAdvanceRandomSeconds(double seconds);

BOOL MVShuffle(void);   // default YES
void MVSetShuffle(BOOL shuffle);

BOOL MVSimilarPresets(void);   // default YES: keep to the current style folder before moving on
void MVSetSimilarPresets(BOOL on);

// What "similar" means: 0 = style folder (default), 1 = preset settings (experimental).
typedef NS_ENUM(NSInteger, MVSimilarByMode) { MVSimilarByFolder = 0, MVSimilarBySettings = 1 };
MVSimilarByMode MVSimilarBy(void);
void MVSetSimilarBy(MVSimilarByMode mode);

// Change preset on beats (projectM hard-cut detection), blended. Default YES.
BOOL MVChangeOnBeat(void);
void MVSetChangeOnBeat(BOOL on);

// Preset blend (soft cut) length in seconds, clamped to 1-10. Default 5.
double MVBlendSeconds(void);
void MVSetBlendSeconds(double seconds);

// ~/Library/foobar2000-v2/milkvanced-shown.bin (presets shown in the current run). Pure path; any thread.
NSString *MVShownFilePath(void);

NSString *MVLastPreset(void);   // full path, "" when none
void MVSetLastPreset(NSString *path);

NS_ASSUME_NONNULL_END
