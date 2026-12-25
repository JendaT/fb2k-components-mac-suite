#import <Foundation/Foundation.h>
#include "common/tests/Check.h"
#include "playback_controls/tests/ControlsFakes.h"

// AppKit reports errors with Objective-C exceptions, and one that leaves a task of the main thread ends the program.

using namespace jl::playback_controls;
using namespace jl::playback_controls::fakes;

TEST(anObjectiveCExceptionInTheView) {
    Setup s;
    const auto panel = s.panel(kBar);
    s.take();
    s.display.fail = [] { [NSException raise:NSRangeException format:@"too far"]; };
    panel->shown();
    CHECK_EQ(s.take(), "failed to update playback state;failed to update track info;");
    s.updates.volumeChanged();
    s.executor->runMain();
    CHECK_EQ(s.take(), "failed to read the volume;");
    s.display.fail = nullptr;
    panel->shown();
    CHECK_EQ(s.take(), "pause 0 dim;db 0;track Not Playing|;");
}
