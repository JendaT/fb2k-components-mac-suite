//
//  IntakePathNSTests.mm
//  foo_jl_intake_mac
//
//  copyUTF8 and IntakeNormalizedPath (IntakePathNS).
//
//

#import <Foundation/Foundation.h>

#include "../src/Core/IntakePathNS.h"
#include "TestHarness.h"

using namespace intake;

static void testWrapper() {
    g_context = "nsstring";
    PathStatus status = PathStatus::Empty;
    CHECK([IntakeNormalizedPath(@"file:///a/b/", &status) isEqualToString:@"/a/b"] &&
              status == PathStatus::Ok,
          "NSString wrapper normalizes");
    NSString *nfd = [NSString stringWithUTF8String:"/Cafe\xCC\x81"];
    NSString *nfc = [NSString stringWithUTF8String:"/Caf\xC3\xA9"];
    CHECK([[IntakeNormalizedPath(nfd, nullptr) dataUsingEncoding:NSUTF8StringEncoding]
              isEqualToData:[nfc dataUsingEncoding:NSUTF8StringEncoding]],
          "NSString wrapper composes NFD to NFC bytes");
    CHECK(IntakeNormalizedPath(@"mac-volume://X/a", &status) == nil &&
              status == PathStatus::UnhandledScheme,
          "NSString wrapper reports an unhandled scheme");
    CHECK(IntakeNormalizedPath(nil, &status) == nil && status == PathStatus::Empty,
          "nil input is Empty");
    std::string bytes;
    intake::copyUTF8(nfc, bytes);
    CHECK(bytes == "/Caf\xC3\xA9", "copyUTF8 copies the UTF-8 bytes");
}

int main() {
    @autoreleasepool {
        testWrapper();
    }
    TEST_MAIN_END();
}
