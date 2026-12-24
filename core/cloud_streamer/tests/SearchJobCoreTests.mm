//
//  SearchJobCoreTests.mm
//  foo_jl_cloud_streamer_mac
//
//  Unit tests for SearchJobCore (per-job abort and delivery claim, quit
//  registry). Compiled standalone (Foundation only); gating phase of
//  Scripts/build.sh.
//

#import <Foundation/Foundation.h>
#include "cloud_streamer/SearchJobCore.h"

#include <set>
#include <string>

using namespace jl::cloud_streamer;

static int g_failures = 0;
static int g_checks = 0;
static std::string g_context;

#define CHECK(cond, what)                                                        \
    do {                                                                         \
        g_checks++;                                                              \
        if (!(cond)) {                                                           \
            g_failures++;                                                        \
            printf("FAIL [%s] %s\n", g_context.c_str(), what);                   \
        }                                                                        \
    } while (0)

int main(void) {
    @autoreleasepool {

    // --- A delivery is claimed exactly once ---
    {
        g_context = "claim-once";
        JobRegistry reg;
        SearchJobPtr job = reg.start();
        CHECK(job != nullptr, "job started");
        CHECK(claimDelivery(job), "first claim wins");
        CHECK(!claimDelivery(job), "second claim loses");
        CHECK(!claimDelivery(nullptr), "null job never claims");
    }

    // --- Results once, then Drop ---
    {
        g_context = "outcome-once";
        JobRegistry reg;
        SearchJobPtr job = reg.start();
        CHECK(deliveryOutcome(job, false) == DeliveryOutcome::Results, "first outcome is Results");
        CHECK(deliveryOutcome(job, false) == DeliveryOutcome::Drop, "second outcome is Drop");
    }

    // --- Cancel is idempotent and gives Cancelled once ---
    {
        g_context = "cancel-idempotent";
        JobRegistry reg;
        SearchJobPtr job = reg.start();
        job->abort.store(true);
        job->abort.store(true);
        CHECK(job->abort.load(), "abort stays set");
        CHECK(deliveryOutcome(job, false) == DeliveryOutcome::Cancelled, "cancelled job reports Cancelled");
        CHECK(deliveryOutcome(job, false) == DeliveryOutcome::Drop, "and only once");
    }

    // --- A cancel after the worker finished still yields Cancelled, never results ---
    {
        g_context = "cancel-after-finish";
        JobRegistry reg;
        SearchJobPtr job = reg.start();
        // The worker has returned results; the main-thread hop has not run yet.
        job->abort.store(true);
        CHECK(deliveryOutcome(job, false) == DeliveryOutcome::Cancelled, "late cancel wins over results");
    }

    // --- Quitting drops everything ---
    {
        g_context = "quitting-drops";
        JobRegistry reg;
        SearchJobPtr live = reg.start();
        SearchJobPtr cancelled = reg.start();
        cancelled->abort.store(true);
        CHECK(deliveryOutcome(live, true) == DeliveryOutcome::Drop, "live job dropped when quitting");
        CHECK(deliveryOutcome(cancelled, true) == DeliveryOutcome::Drop, "cancelled job dropped when quitting");
        CHECK(deliveryOutcome(nullptr, false) == DeliveryOutcome::Drop, "null job dropped");
    }

    // --- cancelAll aborts every live job and stops new ones ---
    {
        g_context = "cancel-all";
        JobRegistry reg;
        SearchJobPtr a = reg.start();
        SearchJobPtr b = reg.start();
        SearchJobPtr finished = reg.start();
        reg.finish(finished->id);
        CHECK(reg.liveCount() == 2, "two live jobs");

        reg.cancelAll();
        CHECK(reg.quitting(), "quitting set");
        CHECK(a->abort.load() && b->abort.load(), "live jobs aborted");
        CHECK(!finished->abort.load(), "finished job untouched");
        CHECK(reg.start() == nullptr, "start after quit gives null");
        CHECK(deliveryOutcome(a, reg.quitting()) == DeliveryOutcome::Drop, "nothing delivered after quit");

        reg.finish(a->id);
        reg.finish(b->id);
        CHECK(reg.liveCount() == 0, "finish removes jobs");
        reg.finish(12345);
        CHECK(reg.liveCount() == 0, "finishing an unknown id is harmless");
    }

    // --- Ids are unique ---
    {
        g_context = "unique-ids";
        JobRegistry reg;
        std::set<uint64_t> ids;
        for (int i = 0; i < 100; i++) {
            SearchJobPtr job = reg.start();
            ids.insert(job->id);
            if (i % 2 == 0) reg.finish(job->id);
        }
        CHECK(ids.size() == 100, "100 jobs, 100 ids");
        CHECK(ids.count(0) == 0, "0 is never an id");
    }

    printf("\n%s: %d checks, %d failures\n",
           g_failures == 0 ? "PASS" : "FAIL", g_checks, g_failures);
    }
    return g_failures == 0 ? 0 : 1;
}
