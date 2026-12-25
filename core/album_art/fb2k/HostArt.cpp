#include "album_art/fb2k/HostArt.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/AlbumFolder.h"
#include "album_art/fb2k/ArtFetch.h"
#include "album_art/fb2k/ArtPanels.h"
#include "album_art/fb2k/HostCover.h"
#include "album_art/fb2k/HostExecutor.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

class Host final : public ArtHost {
public:
    explicit Host(std::shared_ptr<Files> files) : files_(std::move(files)) {}

    // The track's own panels first: the folder may take a while.
    void artSaved(const TrackInfo& track, std::vector<SavedFile> saved, std::function<void(std::vector<ShownInstead>)> answered) override {
        if (hostIsShuttingDown()) return;
        const metadb_handle_ptr handle = metadb::get()->handle_create(track.location.c_str(), track.subsong);
        metadb_handle_list own;
        own.add_item(handle);
        ArtPanels::instance().artChanged(own);
        if (saved.empty()) return answered({});

        ArtTickets::Ticket ticket = artTickets().make(handle);
        if (!*ticket) return;
        postFetch([ticket = std::move(ticket), files = files_, saved = std::move(saved), answered = std::move(answered), location = track.location, subsong = track.subsong,
                   native = track.file.value_or(track.location)]() mutable {
            ArtFetchWork& work = ticket->value();
            std::vector<ShownInstead> instead;
            std::vector<HostTrack> others;
            try {
                for (const SavedFile& s : saved) {
                    if (const auto i = shownInstead(s.type, askHost(work.track, s.type, work.abort), s.file, native)) instead.push_back(*i);
                }
                others = knownTracks(work.track, *files, work.abort);
            } catch (...) {                                        // the quit
            }
            std::erase_if(others, [&](const HostTrack& t) { return t.location == location && t.subsong == subsong; });
            // The answer goes along, as only the main thread may let go of it
            hostExecutor().postMain([instead = std::move(instead), others = std::move(others), answered = std::move(answered)] {
                if (hostIsShuttingDown()) return;
                metadb_handle_list tracks;
                for (const HostTrack& t : others) tracks.add_item(metadb::get()->handle_create(t.location.c_str(), t.subsong));
                if (tracks.get_count() > 0) ArtPanels::instance().artChanged(tracks);
                answered(instead);
            });
        });
    }

private:
    const std::shared_ptr<Files> files_;
};

}  // namespace

std::shared_ptr<ArtHost> makeArtHost(std::shared_ptr<Files> files) { return std::make_shared<Host>(std::move(files)); }

JL_COMPONENT_END
