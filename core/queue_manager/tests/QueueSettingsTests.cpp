#include "queue_manager/QueueSettings.h"
#include "common/tests/Check.h"

using namespace jl;
using namespace jl::queue_manager;

namespace {
struct Fixture {
    std::shared_ptr<SettingsStore> store = makeMemorySettings();
    QueueSettings settings{store};
};
}

TEST(defaultsOfANewProfile) {
    Fixture f;
    CHECK(f.settings.transparentBackground());
    CHECK(f.settings.persistQueue());
    CHECK(!f.settings.stopAfterQueue());
    CHECK(!f.settings.stopAfterQueueOnce());
    CHECK_EQ(f.settings.savedQueue(), "");
    CHECK(f.store->keys("foo_jl_queue_manager.").empty());         // reading writes nothing
}

// The switches are integers in users' profiles, and any number but 0 is on.
TEST(readsWhatIsStored) {
    Fixture f;
    f.store->setInt("foo_jl_queue_manager.transparent_background", 0);
    f.store->setInt("foo_jl_queue_manager.persist_queue", 0);
    f.store->setInt("foo_jl_queue_manager.stop_after_queue", 1);
    f.store->setInt("foo_jl_queue_manager.stop_after_queue_once", 7);
    f.store->setString("foo_jl_queue_manager.saved_queue", "QMQ1\n-\t0\t0\t/a\n");
    CHECK(!f.settings.transparentBackground());
    CHECK(!f.settings.persistQueue());
    CHECK(f.settings.stopAfterQueue());
    CHECK(f.settings.stopAfterQueueOnce());
    CHECK_EQ(f.settings.savedQueue(), "QMQ1\n-\t0\t0\t/a\n");
}

TEST(writesIntegersAndText) {
    Fixture f;
    f.settings.setStopAfterQueue(true);
    f.settings.setStopAfterQueueOnce(true);
    f.settings.setSavedQueue("QMQ1\n");
    CHECK_EQ(f.store->getInt("foo_jl_queue_manager.stop_after_queue", -1), 1);
    CHECK_EQ(f.store->getInt("foo_jl_queue_manager.stop_after_queue_once", -1), 1);
    CHECK_EQ(f.store->getString("foo_jl_queue_manager.saved_queue", "none"), "QMQ1\n");
    f.settings.setStopAfterQueue(false);
    f.settings.setStopAfterQueueOnce(false);
    f.settings.setSavedQueue("");
    CHECK_EQ(f.store->getInt("foo_jl_queue_manager.stop_after_queue", -1), 0);
    CHECK_EQ(f.store->getInt("foo_jl_queue_manager.stop_after_queue_once", -1), 0);
    CHECK_EQ(f.store->getString("foo_jl_queue_manager.saved_queue", "none"), "");
    CHECK_EQ(f.store->keys("foo_jl_queue_manager.").size(), 3);
}
