#pragma once
#include <SDK/foobar2000.h>
#include "biography/ShownTrack.h"
#include "common/Executor.h"
#include "common/Observers.h"
JL_COMPONENT_BEGIN(biography)
// Knows the playing track and the selected tracks, and whose biography they ask for. Main thread.
class ArtistWatch {
public:
    using Observers = ObserverList<>;                              // told after foobar2000's callback has returned that artist() may be another one

    explicit ArtistWatch(std::shared_ptr<Executor> executor) : executor_(std::move(executor)) {}   // mustn't end while it has something to tell
    [[nodiscard]] Observers::Token add(Observers::Callback told) { return observers_.add(std::move(told)); }   // not told of what is there already
    // Of the track that counts; nothing if there is none, or if its tags aren't known yet. Not inside foobar2000's callbacks.
    std::optional<ArtistQuery> artist(Follow follow = Follow::Last);

    void playing(metadb_handle_ptr track);
    void stopped(bool anotherFollows);                             // then nobody is told: the next track's artist comes at once, or the program ends
    void streamSays(const file_info& info);                        // about the track it plays now
    void edited(metadb_handle_list_cref tracks);                   // sorted by pointer
    // foobar2000 reports the same tracks again after a new track or an edit of the playlist: that is no change.
    void selected(metadb_handle_list_cref tracks);
    void quit();                                                   // lets go of the tracks and takes no more: nothing destroys this, and foobar2000 is about to shut down

private:
    bool look(metadb_handle_list_cref tracks);
    void tell();

    const std::shared_ptr<Executor> executor_;
    Observers observers_;
    metadb_handle_ptr playing_;
    std::optional<ArtistQuery> stream_;                            // what the stream last said
    metadb_handle_list selection_;                                 // sorted by pointer
    metadb_handle_ptr selected_;                                   // the one of them that counts
    bool looked_ = false, selectionIsNewer_ = false, quit_ = false;
};

ArtistWatch& artistWatch();                                        // the one that foobar2000's callbacks go to. Never destroyed
std::shared_ptr<Executor> hostExecutor();                          // each platform's own files define it
JL_COMPONENT_END
