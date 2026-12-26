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

}  // namespace

TEST(theQuitReleasesTheCompiledPatterns) {
    host().store->ints[storedName(kKeyPersistQueue)] = 0;          // else it asks for the queue, which nobody here has
    host().services.emplace_back(titleformat_compiler::class_guid, new service_impl_t<FakeCompiler>());
    CHECK(queue_ops::getCompiledScript("%title%") == queue_ops::getCompiledScript("%title%"));
    queue_ops::getCompiledScript("%artist%");
    CHECK_EQ(FakeScript::alive, 2);
    int quits = 0;
    for (service_factory_base *f = service_factory_base::__internal__list; f; f = f->__internal__next) {
        if (f->get_class_guid() != initquit::class_guid) continue;
        service_ptr made;
        f->instance_create(made);
        static_cast<initquit *>(made.get_ptr())->on_quit();
        quits++;
    }
    CHECK_EQ(quits, 1);
    CHECK_EQ(FakeScript::alive, 0);
}
