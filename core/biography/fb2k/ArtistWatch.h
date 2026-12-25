#pragma once
#include <SDK/foobar2000.h>
#include "common/Executor.h"
#include "common/Observers.h"
JL_COMPONENT_BEGIN(biography)
// Tells the panels whose biography to show: the artist of the selected track, else of the playing one. Main thread.
class ArtistWatch {
public:
    using Observers = ObserverList<const std::string&>;            // the artist, empty if there is none. Told after foobar2000's callback has returned

    explicit ArtistWatch(std::shared_ptr<Executor> executor) : executor_(std::move(executor)) {}   // mustn't end while it has something to tell
    [[nodiscard]] Observers::Token add(Observers::Callback told) { return observers_.add(std::move(told)); }   // not told of what is there already

    void playing(metadb_handle_ptr track);
    void stopped(bool anotherFollows);                             // then nobody is told: the next track's artist comes at once, or the program ends
    void selectionChanged();

private:
    void tell();

    const std::shared_ptr<Executor> executor_;
    Observers observers_;
    metadb_handle_ptr playing_;
};

ArtistWatch& artistWatch();                                        // the one that foobar2000's callbacks go to. Never destroyed
std::shared_ptr<Executor> hostExecutor();                          // each platform's own files define it
JL_COMPONENT_END
