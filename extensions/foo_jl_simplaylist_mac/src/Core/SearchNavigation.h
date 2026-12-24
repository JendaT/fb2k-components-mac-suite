//
//  SearchNavigation.h
//  foo_simplaylist_mac
//
//  Go to the album, artist, year, genre or BPM, or a radio (unified-search design S43, K6, S48, S50), the host's half: what
//  a navigation does next once its tracks are resolved (nextStep), where the track it came from is among them (placeOf),
//  whether the Browser holds the same one already (holdsTarget), and whether one another source didn't answer goes on to
//  Local (goesOnToLocal). Integration/SourceHost.mm reads the facts and does the steps; the links and clicks that start
//  one are core/simplaylist/BrowserLinks.h's.
//
//  Header-only, no SDK: CoreFoundation through TrackPathKey.h. Tested by Tests/SearchNavigationTests.mm; compiled as
//  plain C++ by Scripts/check_sdk_free.sh.
//

#pragma once

#include "simplaylist/SearchElementPolicy.h"
#include "simplaylist/SearchSession.h"
#include "simplaylist/ShowHold.h"
#include "CoreNames.h"
#include "TrackPathKey.h"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>

namespace SearchNavigation {

enum class Step {
    Drop,          // the user went on to something else: nothing, in silence
    ResolveAgain,  // on a corpus that holds every change so far
    Nothing,       // no tracks: nothing written, a beep
    AskForPage,    // ask the shell for the element's page, then look again on the next main-queue turn
    NoPanel,       // it was asked and no Browser panel came: nothing written, a beep
    Focus,         // the Browser holds them already: only its focus and selection move
    Show,          // the write, then the focus and selection
};

struct Facts {
    bool wanted = true;           // nothing the user did since asks for something else
    size_t tracks = 0;            // resolved
    bool hasSource = false;       // the track the navigation came from is among them
    bool corpusStale = false;     // as the resolve was asked for, the library or a playlist had changed since the corpus
    bool resolvedAgain = false;   // this answer is the second resolve's
    bool browserVisible = false;  // a Browser panel the user can see
    bool pageAsked = false;       // the shell was asked for the page, a turn ago
    bool held = false;            // holdsTarget
    bool provider = false;        // another source's than Local (S50): no corpus to be stale, and a repeat asks and writes again
};

// A track just added to a playlist may be missing from an old corpus, so a result without the source track is asked for
// once more before it is taken as it is. The page comes last: a navigation that finds nothing leaves the user where they
// were.
inline Step nextStep(const Facts &now) {
    if (!now.wanted) return Step::Drop;
    if (!now.provider && (now.tracks == 0 || !now.hasSource) && now.corpusStale && !now.resolvedAgain) return Step::ResolveAgain;
    if (now.tracks == 0) return Step::Nothing;
    if (!now.browserVisible) return now.pageAsked ? Step::NoPanel : Step::AskForPage;
    return now.held && !now.provider ? Step::Focus : Step::Show;
}

// Whether a navigation to another source whose resolve ended so goes on to Local, as a link does while the source isn't
// ready (S51): it couldn't be reached. localKey: Local's key for the link's album or artist, empty for a radio and for the
// menu's items that name the source. Any other failure is the source's own answer.
inline bool goesOnToLocal(SearchSession::Status ended, const std::string &localKey) {
    return !localKey.empty() && (ended == SearchSession::Status::Offline || ended == SearchSession::Status::Timeout);
}

// Where the track is among count tracks: isTrack(i), the same handle, else by its path's NFC form and subsong, since a
// corpus keeps one Unicode form of a path. Only a path past ASCII has another form (TrackPathKey.h), so the second pass,
// about 1 to 2 us a track (estimated), runs for such a path alone and skips the ASCII ones.
template <class IsTrack, class PathAt, class SubsongAt>
std::optional<size_t> placeOf(size_t count, IsTrack &&isTrack, PathAt &&pathAt, SubsongAt &&subsongAt, const char *path,
                              uint32_t subsong) {
    for (size_t i = 0; i < count; i++) {
        if (isTrack(i)) return i;
    }
    if (simplaylist::isAsciiPath(path)) return std::nullopt;
    const std::string key = simplaylist::nfcPathKey(path, subsong);
    for (size_t i = 0; i < count; i++) {
        if (subsongAt(i) != subsong || simplaylist::isAsciiPath(pathAt(i))) continue;
        if (simplaylist::nfcPathKey(pathAt(i), subsong) == key) return i;
    }
    return std::nullopt;
}

// Whether the last Show was of the same album or artist, or the same year, genre or BPM (what says which), and left the
// very tracks this resolve found, by count and set hash (S43). The caller asks whether the Browser still holds that Show.
inline bool holdsTarget(const std::optional<ShowKey> &shown, const std::optional<simplaylist::ShowHold> &hold,
                        ShowKey::What what, uint32_t kind, const std::string &id,
                        const std::optional<simplaylist::TrackSet> &found) {
    return shown && shown->what == what && shown->kind == kind && shown->id == id && hold &&
           hold->setHash && found && hold->count == found->count && *hold->setHash == found->hash;
}

}  // namespace SearchNavigation
