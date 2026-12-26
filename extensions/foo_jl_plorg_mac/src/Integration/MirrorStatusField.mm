//
//  MirrorStatusField.mm
//  foo_plorg_mac
//
//  Starts the mirror SSD's service, and core/plorg/fb2k/MirrorField.h over it.
//

#include "../fb2k_sdk.h"
#import "../Core/MirrorStatusService.h"
#include "Services.h"
#include "plorg/fb2k/MirrorField.h"
// [plorg mirror selftest] begin (temporary, revert before merge)
#include "MirrorSelfTest.h"
// [plorg mirror selftest] end

using namespace jl::plorg;

std::shared_ptr<const MirrorSnapshot> jl::plorg::currentMirrorSnapshot() {
    return PlorgMirrorCurrentSnapshot();
}

namespace {

// Never destroyed: a pass may still run while foobar2000 quits.
MirrorRefresh &refresh() {
    static MirrorRefresh &made = *new MirrorRefresh({
        .executor = jl::makeExecutor(),
        .clock = jl::makeClock(),
        // [plorg mirror selftest] begin (temporary, revert before merge)
        .passed = [](const MirrorRefresh::Pass &pass) { PlorgMirrorSelfTestRefresh(pass.seconds, pass.collected, pass.unique, pass.changed); },
        // [plorg mirror selftest] end
    });
    return made;
}

class plorg_mirror_initquit : public initquit {
public:
    void on_init() override {
        @autoreleasepool {
            PlorgMirrorStatusService *service = [PlorgMirrorStatusService shared];
            service.snapshotPublishedHandler = ^{
                refresh().schedule();
            };
            [service start];
        }
    }

    void on_quit() override {
        refresh().stop();
        @autoreleasepool {
            [[PlorgMirrorStatusService shared] stop];
        }
    }
};

FB2K_SERVICE_FACTORY(plorg_mirror_initquit);

} // anonymous namespace
