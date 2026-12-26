//
//  QueueCallback.cpp
//  foo_jl_queue_manager
//
//  Service factory for playback_queue_callback, and the queue's restore and
//  save at start and quit
//

#include "queue_manager/fb2k/QueueCallback.h"
#include "queue_manager/fb2k/QueueOperations.h"
#include "queue_manager/fb2k/StopAfterQueue.h"
#include "queue_manager/fb2k/StoredSettings.h"
#include "queue_manager/QueuePersistence.h"

JL_COMPONENT_BEGIN(queue_manager)

ObserverList<>& queueChanges() {
    static ObserverList<> observers;
    return observers;
}

ObserverList<>& queueQuit() {
    static ObserverList<> observers;
    return observers;
}

namespace {

// Playback queue callback implementation
class queue_callback_impl : public playback_queue_callback {
public:
    void on_changed(t_change_origin origin) override {
        stop_after_queue::onQueueChanged(origin);
        if (core_api::is_main_thread()) queueChanges().notify();
        else fb2k::inMainThread([] { queueChanges().notify(); });
    }
};

FB2K_SERVICE_FACTORY(queue_callback_impl);

// foobar2000 does not keep the playback queue across restarts, so it is
// saved on quit and re-added on the next start (when enabled).
void restoreSavedQueue() {
    if (!settings().persistQueue()) return;

    try {
        auto entries = deserialize(settings().savedQueue());
        if (entries.empty()) return;

        // Never append to a queue something else already populated
        if (queue_ops::getCount() > 0) return;

        size_t added = queue_ops::restoreFromPersistence(entries);
        pfc::string8 msg;
        msg << "[Queue Manager] Restored " << added << " queued item(s)";
        console::info(msg);
    } catch (const std::exception& e) {
        pfc::string8 msg;
        msg << "[Queue Manager] Queue restore failed: " << e.what();
        console::error(msg);
    }
}

void saveQueue() {
    try {
        // Disabled: clear any old snapshot so re-enabling later does not
        // resurrect a stale queue
        std::string blob;
        if (settings().persistQueue()) {
            blob = serialize(queue_ops::captureForPersistence());
        }
        settings().setSavedQueue(blob);
    } catch (const std::exception& e) {
        pfc::string8 msg;
        msg << "[Queue Manager] Queue save failed: " << e.what();
        console::error(msg);
    }
}

// Initialization/shutdown
class queue_manager_init : public initquit {
public:
    void on_init() override {
        restoreSavedQueue();
        console::info("[Queue Manager] Initialized");
    }

    void on_quit() override {
        saveQueue();

        stop_after_queue::shutdown();
        queueQuit().notify();
        queue_ops::releaseScripts();
    }
};

FB2K_SERVICE_FACTORY(queue_manager_init);

} // namespace
JL_COMPONENT_END
