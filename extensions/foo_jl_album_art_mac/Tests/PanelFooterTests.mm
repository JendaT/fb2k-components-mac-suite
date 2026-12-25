//
//  PanelFooterTests.mm
//  foo_jl_album_art_mac
//
//  A panel's footer over a search and a save: which text wins, and what goes
//  away by itself. The controller and the root view are the real ones, what is
//  around them is AlbumArtControllerTests'. Some of this isn't as it should
//  be; the comments say where.
//

#pragma clang diagnostic ignored "-Wnullability-completeness"

#define PANEL_WITH_ITS_ROOT_VIEW
#include "PanelFakes.h"
#include "PanelUnderTest.h"
#include "ViewStory.h"
#include "../src/UI/AlbumArtView.mm"

#pragma clang diagnostic ignored "-Wnonnull"

using story::turnFor;
using story::waitFor;

namespace {

struct Panel {
    Panel() : controller([[AlbumArtController alloc] initWithParameters:nil]), view((AlbumArtView *)controller.view), search((id<RemoteArtworkSearchDelegate>)controller) {}
    std::string footer() const {
        switch (view.footerState) {
            case AlbumArtFooterStateIdle: return view.footerHeight > 0 ? "idle, but there" : "gone";
            case AlbumArtFooterStateSearching: return "search: " + jl::str(view.footerMessage);
            case AlbumArtFooterStateThumbnails: return std::to_string(view.footerThumbnailCount) + " thumbnails";
            case AlbumArtFooterStateError: return "error: " + jl::str(view.footerMessage);
        }
        return "?";
    }
    void fails(NSString *text) const {
        [search searchDidFailWithError:[NSError errorWithDomain:ArtworkFetchErrorDomain code:0 userInfo:@{NSLocalizedDescriptionKey : text}]];
    }
    void saves(ArtworkSaveResult result, NSString *message) const { [(id<ArtworkSaveDelegate>)controller saveController:nil didCompleteWithResult:result message:message]; }
    void finds(int count) const {
        NSMutableArray *results = [NSMutableArray array];
        for (int i = 0; i < count; i++) {
            const std::string name = std::to_string(i);
            [results addObject:[[ArtworkResult alloc] initWithArtwork:{.thumbnailUrl = "https://a.example/small/" + name, .fullUrl = "https://a.example/full/" + name}]];
        }
        [search searchDidFindResults:results];
    }
    AlbumArtController *const controller;
    AlbumArtView *const view;
    const id<RemoteArtworkSearchDelegate> search;
};

void check(const Panel &panel, const char *expected, const char *what) { CHECK_STR_EQ(jl::ns(panel.footer()), jl::ns(expected), what); }
void answerAll() {
    while (http->fake.deliver()) {}
    turnFor(0.05);
}

void testSearch() {
    TEST_CONTEXT("search");
    http->fake.setAnswer([](const jl::HttpRequest &) -> jl::Result<jl::HttpResponse> { return jl::HttpResponse{.status = 200, .headers = {}, .finalUrl = {}, .body = *fakes::picture(9)}; });
    const Panel p;
    check(p, "gone", "at first");
    [p.search searchDidStart];
    check(p, "search: Starting search...", "started");
    [p.search searchDidUpdateProgress:@"Searching A, B"];
    check(p, "search: Searching A, B", "progress");
    p.finds(2);
    check(p, "search: Searching A, B", "found, but not loaded");
    answerAll();
    check(p, "2 thumbnails", "loaded");

    // The results are shown, and in the same turn the word on the search takes them away again
    p.finds(2);
    check(p, "2 thumbnails", "found again");
    [p.search searchDidUpdateProgress:@"2 images found"];
    check(p, "search: 2 images found", "the last word");
    [p.search searchDidComplete];
    check(p, "search: 2 images found", "it stays, with moving dots");

    [(id<AlbumArtViewDelegate>)p.controller albumArtViewDidRequestCancelSearch:p.view];
    check(p, "gone", "cancelled");
}

// All panels side by side, since each waits for the three seconds to pass.
void testErrors() {
    TEST_CONTEXT("errors");
    fakes::playing = fakes::track("A");
    fakes::searchable = false;
    const Panel noTags, stale, fresh, twice, timedOut, foundAndTimedOut, unsaved, refused;

    [noTags.controller fetchMissingArtwork];
    check(noTags, "error: Insufficient metadata for search", "without tags");

    const CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
    stale.fails(@"Network unavailable");
    check(stale, "error: Network unavailable", "a failed search");
    fresh.fails(@"Network unavailable");
    twice.fails(@"One");

    // The timeout's own words are gone at once if nothing was found
    [timedOut.search searchDidStart];
    timedOut.fails(@"Search timed out");
    check(timedOut, "error: Search timed out", "timed out");
    [timedOut.search searchDidComplete];
    check(timedOut, "error: No artwork found", "nothing found");

    // And take the thumbnails away if something was
    foundAndTimedOut.finds(1);
    answerAll();
    check(foundAndTimedOut, "1 thumbnails", "found");
    foundAndTimedOut.fails(@"Search timed out");
    [foundAndTimedOut.search searchDidComplete];
    check(foundAndTimedOut, "error: Search timed out", "found and timed out");

    unsaved.saves(ArtworkSaveResultWriteFailed, nil);
    check(unsaved, "error: Failed to save artwork", "not saved");
    refused.saves(ArtworkSaveResultFolderNotWritable, @"No");
    check(refused, "error: No", "not saved, with a reason");

    turnFor(0.5);
    [stale.controller fetchMissingArtwork];                        // an error that stays, over one that goes
    [fresh.search searchDidStart];                                 // a new search, and only then such an error
    [fresh.controller fetchMissingArtwork];
    const CFAbsoluteTime second = CFAbsoluteTimeGetCurrent();
    twice.fails(@"Two");

    waitFor("the errors to go", [&] { return stale.footer() == "gone" && timedOut.footer() == "gone" && foundAndTimedOut.footer() == "gone" && unsaved.footer() == "gone" && refused.footer() == "gone"; });
    CHECK_TRUE(CFAbsoluteTimeGetCurrent() - start > 2.95, "after three seconds");
    waitFor("the second error to go", [&] { return twice.footer() == "gone"; });
    CHECK_TRUE(CFAbsoluteTimeGetCurrent() - second > 2.95, "three seconds after the second");
    turnFor(0.3);
    // These two are never taken away
    check(noTags, "error: Insufficient metadata for search", "still there");
    check(fresh, "error: Insufficient metadata for search", "still there after a new search");
    fakes::searchable = true;
    fakes::playing.release();
}

// A save doesn't end the search: what comes after it opens the footer again.
void testSaveDuringASearch() {
    TEST_CONTEXT("save");
    const Panel more, none;
    for (const Panel *p : {&more, &none}) {
        [p->search searchDidStart];
        p->finds(1);
        answerAll();
        p->saves(ArtworkSaveResultCancelled, nil);
        check(*p, "gone", "saved");
    }
    more.finds(2);
    answerAll();
    check(more, "2 thumbnails", "another source answers");
    [none.search searchDidComplete];
    check(none, "error: No artwork found", "the end of the search");
}

// What ends or empties a search, and what comes after it all the same.
void testClearing() {
    TEST_CONTEXT("clearing");
    const auto plays = [](const metadb_handle_ptr &track) {
        fakes::playing = track;
        for (const auto &weak : std::vector(fakes::panels)) if (const auto panel = weak.lock()) panel->trackSourceChanged();
    };
    const auto lightboxes = [] { return std::ranges::count_if(fakes::story, [](const std::string &line) { return line.starts_with("  lightbox: as"); }); };
    const auto click = [](const Panel &p) { [(id<AlbumArtViewDelegate>)p.controller albumArtView:p.view didSelectThumbnailAtIndex:0]; };
    fakes::story.clear();
    fakes::playing = fakes::track("A");
    const Panel p;

    [p.search searchDidStart];
    p.finds(2);
    plays(fakes::track("B"));
    check(p, "gone", "another track");
    answerAll();
    check(p, "gone", "the small pictures come too late");
    click(p);
    CHECK_EQ(lightboxes(), 0, "nothing to open");

    p.finds(2);
    answerAll();
    check(p, "2 thumbnails", "found");
    click(p);
    CHECK_EQ(lightboxes(), 1, "opens");
    fakes::searchable = false;
    [p.controller fetchMissingArtwork];
    check(p, "error: Insufficient metadata for search", "a new search that can't be");
    click(p);
    CHECK_EQ(lightboxes(), 2, "the results are still there");
    fakes::searchable = true;
    plays(nullptr);
    check(p, "gone", "no track");
    click(p);
    CHECK_EQ(lightboxes(), 2, "and gone");
    [p.controller fetchMissingArtwork];
    check(p, "gone", "no search without a track");

    plays(fakes::track("C"));
    p.finds(1);
    answerAll();
    [p.controller fetchMissingArtwork];
    check(p, "1 thumbnails", "a new search leaves the footer until it starts");
    click(p);
    CHECK_EQ(lightboxes(), 2, "but forgets the results");

    // The user's cancel keeps the results, so the downloads it ends come back as failed ones
    [p.search searchDidStart];
    http->waiting.clear();
    p.finds(2);
    [(id<AlbumArtViewDelegate>)p.controller albumArtViewDidRequestCancelSearch:p.view];
    check(p, "gone", "cancelled");
    CHECK_EQ(cancelledRequests(), 2, "with its downloads");
    answerAll();
    check(p, "2 thumbnails", "back again");
    click(p);
    CHECK_EQ(lightboxes(), 3, "and they open");
    p.fails(@"One");
    plays(fakes::track("D"));
    check(p, "gone", "an error too");
    fakes::playing.release();
}

}  // namespace

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        void (*const tests[])() = {testSearch, testErrors, testSaveDuringASearch, testClearing};
        for (const auto test : tests) @autoreleasepool { test(); }
        for (;;) {                                                 // the panels' own fetches
            std::vector<std::shared_ptr<fakes::Fetch>> waiting;
            {
                std::lock_guard lock(fakes::fetchMutex);
                waiting.swap(fakes::inside);
            }
            for (const auto &fetch : waiting) fetch->finish();
            turnFor(0.05);
            if (fakes::executor().posted == 0 && jl::album_art::hostShutdownGate().waitForDrain(jl::Millis(0)) == 0) break;
        }
    }
    return test_summary("PanelFooterTests");
}
