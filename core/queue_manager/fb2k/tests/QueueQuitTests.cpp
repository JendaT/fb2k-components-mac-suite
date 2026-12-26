//
//  QueueQuitTests.cpp
//  foo_jl_queue_manager
//
//  foobar2000's objects are let go of at the quit: exit() comes after foobar2000 has shut down.
//

#include "fb2k/tests/FakeHost.h"
#include "common/tests/Check.h"
#include "queue_manager/QueueConfig.h"
#include "queue_manager/QueueSettings.h"
#include "queue_manager/fb2k/QueueCallback.h"
#include "queue_manager/fb2k/QueueOperations.h"

using namespace jl;
using namespace jl::queue_manager;

namespace {

struct FakeScript : titleformat_object {
    inline static int alive = 0;
    FakeScript() { alive++; }
    ~FakeScript() { alive--; }
    void run(titleformat_hook *, pfc::string_base &out, titleformat_text_filter *) override { out = ""; }
};
struct FakeCompiler : titleformat_compiler {
    bool compile(titleformat_object::ptr &out, const char *) override {
        out = new service_impl_t<FakeScript>();
        return true;
    }
};

// The services as foobar2000 finds them.
template <class T, class Do>
int eachOf(Do what) {
    int found = 0;
    for (service_factory_base *f = service_factory_base::__internal__list; f; f = f->__internal__next) {
        if (f->get_class_guid() != T::class_guid) continue;
        service_ptr made;
        f->instance_create(made);
        what(*static_cast<T *>(made.get_ptr()));
        found++;
    }
    return found;
}

}  // namespace

TEST(theQuit) {
    host().store->ints[storedName(kKeyPersistQueue)] = 0;          // else it asks for the queue, which nobody here has
    host().services.emplace_back(titleformat_compiler::class_guid, new service_impl_t<FakeCompiler>());
    CHECK(queue_ops::getCompiledScript("%title%") == queue_ops::getCompiledScript("%title%"));
    queue_ops::getCompiledScript("%artist%");
    CHECK_EQ(FakeScript::alive, 2);
    int told = 0;
    const auto panel = queueQuit().add([&] { told++; });
    CHECK_EQ(eachOf<initquit>([](initquit &one) { one.on_quit(); }), 1);
    CHECK_EQ(told, 1);
    CHECK_EQ(FakeScript::alive, 0);

    CHECK(queue_ops::getCompiledScript("%title%").is_valid());     // made, but not kept
    CHECK_EQ(FakeScript::alive, 0);
    // The queue isn't asked for its tracks any more: a queue nobody has here would end the program.
    CHECK_EQ(eachOf<playback_queue_callback>([](playback_queue_callback &one) { one.on_changed(playback_queue_callback::changed_user_added); }), 1);
}
