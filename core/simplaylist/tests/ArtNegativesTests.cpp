//
//  ArtNegativesTests.cpp
//  foo_simplaylist_mac
//
//  What a load's answer leaves behind, and that a mount clears it. An unreachable volume once left
//  a track without art for the session, and the purge on mount could never match its key.
//

#include "TestHarness.h"
#include "simplaylist/ArtNegatives.h"

using namespace jl::simplaylist;

using namespace jl::simplaylist::art;

namespace {

const char kKey[] = "mac-volume://4FA6D2C1-0B3E-4C5D-8E7F-112233445566/music/Album/x.flac";
const char kFileKey[] = "file:///Volumes/Disk/Album/x.flac";
const double kNow = 1000;

struct AnswerRow {
    ArtAnswer answer;
    bool reachable;
    bool confirmed;  // Stays blocked however long it's been
    bool retries;    // Blocked for kRetrySeconds and no longer
    const char *what;
};

const AnswerRow kAnswerRows[] = {
    {ArtAnswer::Image, true, false, false, "an image leaves nothing"},
    {ArtAnswer::NotFound, true, true, false, "not found with the track there is confirmed"},
    {ArtAnswer::NotFound, false, false, true, "not found with the track away says nothing"},
    {ArtAnswer::Failed, true, false, true, "an error, with the track there"},
    {ArtAnswer::Failed, false, false, true, "an error, with the track away"},
    {ArtAnswer::Aborted, true, false, false, "an abort leaves nothing"},
    {ArtAnswer::Aborted, false, false, false, "an abort, with the track away"},
};

}  // namespace

int main() {
    {
        g_context = "answers";
        for (const AnswerRow &row : kAnswerRows) {
            ArtNegatives negatives;
            negatives.record(kKey, row.answer, row.reachable, kNow);
            CHECK(negatives.hasNoImage(kKey, kNow) == (row.confirmed || row.retries), row.what);
            CHECK(negatives.hasNoImage(kKey, kNow + ArtNegatives::kRetrySeconds - 0.001) == (row.confirmed || row.retries),
                  row.what);
            CHECK(negatives.hasNoImage(kKey, kNow + ArtNegatives::kRetrySeconds) == row.confirmed, row.what);
            CHECK(negatives.hasNoImage(kKey, kNow + 86400) == row.confirmed, row.what);
            CHECK(negatives.isConfirmed(kKey) == row.confirmed, row.what);
            CHECK(!negatives.hasNoImage(kFileKey, kNow), "only its own key");
        }
    }

    {
        g_context = "a retry's outcome";
        ArtNegatives negatives;
        negatives.record(kKey, ArtAnswer::Failed, true, kNow);

        const double later = kNow + ArtNegatives::kRetrySeconds;
        CHECK(!negatives.hasNoImage(kKey, later), "the next draw tries again");

        negatives.record(kKey, ArtAnswer::Failed, true, later);
        CHECK(negatives.hasNoImage(kKey, later + ArtNegatives::kRetrySeconds - 1), "failing again waits again");
        CHECK(!negatives.hasNoImage(kKey, later + ArtNegatives::kRetrySeconds), "from the new time");

        negatives.record(kKey, ArtAnswer::Image, true, later);
        CHECK(!negatives.hasNoImage(kKey, later), "an image ends the wait");

        negatives.record(kKey, ArtAnswer::Failed, true, later);
        negatives.record(kKey, ArtAnswer::Aborted, true, later);
        CHECK(!negatives.hasNoImage(kKey, later), "an abort leaves no retry time");

        negatives.record(kKey, ArtAnswer::Failed, true, later);
        negatives.record(kKey, ArtAnswer::NotFound, true, later);
        CHECK(negatives.hasNoImage(kKey, later + 86400), "the volume came back and there's no art");
    }

    {
        // The defect: the purge built its prefix from NSURLVolumeUUIDStringKey, and a mac-volume://
        // UUID matches nothing macOS reports, so these keys stayed for the session.
        g_context = "a mount";
        ArtNegatives negatives;
        negatives.record(kKey, ArtAnswer::NotFound, true, kNow);
        negatives.record(kFileKey, ArtAnswer::NotFound, true, kNow);
        negatives.record("mac-volume://other/music/y.flac", ArtAnswer::NotFound, false, kNow);
        negatives.record("mac-volume://other/music/z.flac", ArtAnswer::Failed, true, kNow);
        CHECK_EQ(negatives.clear(), 4, "says how many");
        CHECK(!negatives.hasNoImage(kKey, kNow), "a mac-volume negative");
        CHECK(!negatives.hasNoImage(kFileKey, kNow), "a file negative");
        CHECK(!negatives.hasNoImage("mac-volume://other/music/y.flac", kNow), "a not-found that waits");
        CHECK(!negatives.hasNoImage("mac-volume://other/music/z.flac", kNow), "an error that waits");
        CHECK_EQ(negatives.clear(), 0, "nothing left");

        negatives.record(kKey, ArtAnswer::NotFound, true, kNow);
        CHECK(negatives.hasNoImage(kKey, kNow), "and it can be confirmed again");
    }

    {
        g_context = "an abort isn't no image";
        for (const ArtAnswer answer : {ArtAnswer::Image, ArtAnswer::NotFound, ArtAnswer::Failed}) {
            CHECK(answerGivenAbort(answer, false) == answer, "with no abort, the answer stands");
        }
        // An abort nobody sent is the host's own. Left as one it records nothing, so the next draw starts the key
        // again, and it goes round for as long as the key is wanted.
        CHECK(answerGivenAbort(ArtAnswer::Aborted, false) == ArtAnswer::Failed, "an abort nobody sent is an error");
        {
            ArtNegatives negatives;
            negatives.record(kKey, answerGivenAbort(ArtAnswer::Aborted, false), true, kNow);
            CHECK(negatives.hasNoImage(kKey, kNow), "so it waits");
            CHECK(!negatives.hasNoImage(kKey, kNow + ArtNegatives::kRetrySeconds), "for its minute");
        }
        CHECK(answerGivenAbort(ArtAnswer::Image, true) == ArtAnswer::Image, "an image that beat its abort stays");
        CHECK(answerGivenAbort(ArtAnswer::NotFound, true) == ArtAnswer::Aborted, "a not-found says nothing then");
        CHECK(answerGivenAbort(ArtAnswer::Failed, true) == ArtAnswer::Aborted, "nor does an exception");
        CHECK(answerGivenAbort(ArtAnswer::Aborted, true) == ArtAnswer::Aborted, "an abort is an abort");

        // Cut short during the check that the track is there, the not-found looks like a volume away.
        for (const ArtAnswer answer : {ArtAnswer::NotFound, ArtAnswer::Failed}) {
            ArtNegatives negatives;
            negatives.record(kKey, answerGivenAbort(answer, true), false, kNow);
            CHECK(!negatives.hasNoImage(kKey, kNow), "nothing blocks the next load");
            CHECK_EQ(negatives.clear(), 0, "and nothing is held");
        }
    }

    {
        // The track changed, so an embedded cover may have come with it.
        g_context = "forgetting one track";
        ArtNegatives negatives;
        CHECK(!negatives.forget(kKey), "nothing known says so");

        negatives.record(kKey, ArtAnswer::NotFound, true, kNow);
        negatives.record(kFileKey, ArtAnswer::NotFound, true, kNow);
        CHECK(negatives.forget(kKey), "a confirmed one was known");
        CHECK(!negatives.hasNoImage(kKey, kNow), "and gone");
        CHECK(negatives.hasNoImage(kFileKey, kNow), "the other stays");
        CHECK(!negatives.forget(kKey), "and it's only known once");

        negatives.record(kKey, ArtAnswer::Failed, true, kNow);
        CHECK(negatives.forget(kKey), "one waiting for a retry was known");
        CHECK(!negatives.hasNoImage(kKey, kNow), "and doesn't wait any more");

        negatives.record(kKey, ArtAnswer::NotFound, false, kNow);
        CHECK(negatives.forget(kKey), "a not-found with the track away waits as well");
        CHECK(!negatives.hasNoImage(kKey, kNow), "and goes the same way");
        CHECK_EQ(negatives.clear(), 1, "only the other is left");

        negatives.record(kKey, ArtAnswer::NotFound, true, kNow);
        negatives.forget(kKey);
        negatives.record(kKey, ArtAnswer::NotFound, true, kNow);
        CHECK(negatives.hasNoImage(kKey, kNow), "it can be confirmed again");
    }

    {
        g_context = "forgetting keeps the bound and the order";
        ArtNegatives negatives(10);
        for (int i = 0; i < 10; i++) {
            negatives.record(std::to_string(i), ArtAnswer::NotFound, true, kNow);
        }
        CHECK(negatives.forget("0"), "the oldest");
        negatives.record("10", ArtAnswer::NotFound, true, kNow);
        CHECK(negatives.hasNoImage("1", kNow), "there was room, so nothing else goes");
        CHECK_EQ(negatives.clear(), 10, "at the bound");

        for (int i = 0; i < 10; i++) {
            negatives.record(std::to_string(i), ArtAnswer::NotFound, true, kNow);
        }
        negatives.forget("1");
        negatives.record("1", ArtAnswer::NotFound, true, kNow);  // Back as the newest
        negatives.record("10", ArtAnswer::NotFound, true, kNow);
        CHECK(!negatives.hasNoImage("0", kNow), "the oldest goes");
        CHECK(negatives.hasNoImage("1", kNow), "and it counts from when it came back");
        CHECK(negatives.hasNoImage("2", kNow), "and only a tenth");

        // Over and over on one track, as tag edits may be. Nothing's left behind to fill the bound.
        ArtNegatives churn(3);
        churn.record("a", ArtAnswer::NotFound, true, kNow);
        churn.record("b", ArtAnswer::NotFound, true, kNow);
        for (int i = 0; i < 1000; i++) {
            churn.record("c", ArtAnswer::NotFound, true, kNow);
            churn.forget("c");
        }
        churn.record("c", ArtAnswer::NotFound, true, kNow);
        CHECK(churn.hasNoImage("a", kNow), "nothing went for the churn");
        churn.record("d", ArtAnswer::NotFound, true, kNow);
        CHECK(!churn.hasNoImage("a", kNow), "and the oldest is still the first to go");
        CHECK(churn.hasNoImage("b", kNow), "with the next behind it");
    }

    {
        g_context = "the confirmed set is bounded, oldest first";
        ArtNegatives negatives(10);
        for (int i = 0; i < 10; i++) {
            negatives.record(std::to_string(i), ArtAnswer::NotFound, true, kNow);
        }
        for (int i = 0; i < 10; i++) {
            CHECK(negatives.hasNoImage(std::to_string(i), kNow), "all ten fit");
        }

        negatives.record("0", ArtAnswer::NotFound, true, kNow);
        CHECK(negatives.hasNoImage("9", kNow), "a repeat isn't an insert");
        CHECK(negatives.hasNoImage("0", kNow), "a repeat doesn't evict");

        negatives.record("10", ArtAnswer::NotFound, true, kNow);
        CHECK(!negatives.hasNoImage("0", kNow), "the oldest goes");
        CHECK(negatives.hasNoImage("1", kNow), "and only a tenth");
        CHECK(negatives.hasNoImage("10", kNow), "the new one is in");
        CHECK_EQ(negatives.clear(), 10, "at the bound");
    }

    {
        g_context = "a small bound still evicts";
        ArtNegatives negatives(1);
        negatives.record("a", ArtAnswer::NotFound, true, kNow);
        negatives.record("b", ArtAnswer::NotFound, true, kNow);
        CHECK(!negatives.hasNoImage("a", kNow), "the old one");
        CHECK(negatives.hasNoImage("b", kNow), "the new one");
    }

    {
        g_context = "the retry map is bounded";
        ArtNegatives negatives(3);
        negatives.record("a", ArtAnswer::Failed, true, kNow);
        negatives.record("b", ArtAnswer::Failed, true, kNow);
        negatives.record("c", ArtAnswer::Failed, true, kNow + 30);

        negatives.record("c", ArtAnswer::Failed, true, kNow + 30);
        CHECK(negatives.hasNoImage("a", kNow + 30), "a repeat isn't an insert");

        const double later = kNow + ArtNegatives::kRetrySeconds;
        negatives.record("d", ArtAnswer::Failed, true, later);
        CHECK(!negatives.hasNoImage("a", later), "lapsed");
        CHECK(negatives.hasNoImage("c", later), "still waiting");
        CHECK(negatives.hasNoImage("d", later), "the new one");
        CHECK_EQ(negatives.clear(), 2, "the lapsed ones went");

        negatives.record("a", ArtAnswer::Failed, true, kNow);
        negatives.record("b", ArtAnswer::Failed, true, kNow);
        negatives.record("c", ArtAnswer::Failed, true, kNow);
        negatives.record("d", ArtAnswer::Failed, true, kNow);
        CHECK(negatives.hasNoImage("d", kNow), "nothing lapsed, and the new one is still in");
        CHECK(!negatives.hasNoImage("a", kNow), "the others try again sooner");
        CHECK_EQ(negatives.clear(), 1, "never past the bound");
    }

    TEST_MAIN_END();
}
