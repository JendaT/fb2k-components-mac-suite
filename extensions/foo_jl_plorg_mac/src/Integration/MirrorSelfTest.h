//
//  MirrorSelfTest.h
//  foo_plorg_mac
//
//  [plorg mirror selftest] TEMPORARY live check for %plorg_mirror_status%.
//  Revert the commit that added this file before merging (then run
//  build.sh --regenerate: the Xcode project is generated from src/).
//

#pragma once

#import <Foundation/Foundation.h>

#include <cstddef>
#include <string>

void PlorgMirrorSelfTestDiskEvent(const char *kind, const std::string &bsdName,
                                  NSString *uuid, NSString *mountPath);
void PlorgMirrorSelfTestScan(double seconds, size_t files, bool ok,
                             const std::string &error, bool discarded);
void PlorgMirrorSelfTestRefresh(double seconds, size_t collected, size_t unique, size_t changed);
void PlorgMirrorSelfTestSnapshot();
