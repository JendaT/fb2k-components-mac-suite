//
//  IntakeSystemEvents.mm
//  foo_jl_intake
//

#include "IntakeSystemEvents.h"

#import <AppKit/AppKit.h>

#include <vector>

NSNotificationName const IntakeSettingsDidChangeNotification = @"JLIntakeSettingsDidChange";
NSNotificationName const IntakeStatusDidChangeNotification = @"JLIntakeStatusDidChange";

namespace intake JL_HIDDEN {

namespace {

class Observers {
public:
    ~Observers() {
        for (const Observer &o : all_) [o.center removeObserver:o.token];
    }
    // `task` by value: a block would keep a reference as one.
    void add(NSNotificationCenter *center, NSNotificationName name, jl::Task task) {
        id token = [center addObserverForName:name
                                       object:nil
                                        queue:NSOperationQueue.mainQueue
                                   usingBlock:^(NSNotification *) {
                                       task();
                                   }];
        all_.push_back({center, token});
    }

private:
    struct Observer {
        NSNotificationCenter *center;
        id token;
    };
    std::vector<Observer> all_;
};

} // anonymous namespace

std::shared_ptr<void> observeSystem(jl::Task volumesChanged, jl::Task settingsChanged) {
    const auto observers = std::make_shared<Observers>();
    NSNotificationCenter *workspace = NSWorkspace.sharedWorkspace.notificationCenter;
    observers->add(workspace, NSWorkspaceDidMountNotification, volumesChanged);
    observers->add(workspace, NSWorkspaceDidUnmountNotification, volumesChanged);
    observers->add(NSNotificationCenter.defaultCenter, IntakeSettingsDidChangeNotification, settingsChanged);
    return observers;
}

} // namespace intake
