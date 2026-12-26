#include "album_art/fb2k/HostAlbum.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/AlbumFolder.h"
#include "album_art/fb2k/ArtFetch.h"
#include "album_art/fb2k/HostExecutor.h"

JL_COMPONENT_BEGIN(album_art)

namespace {

class Reader final : public AlbumReader {
public:
    explicit Reader(std::shared_ptr<Files> files) : files_(std::move(files)) {}

    void read(const TrackInfo& track, std::function<void(std::optional<AlbumFacts>)> done) override {
        stop();
        if (hostIsShuttingDown()) return;
        ArtTickets::Ticket ticket = artTickets().make(metadb::get()->handle_create(track.location.c_str(), track.subsong));
        if (!*ticket) return;
        running_ = ticket;
        postFetch([ticket = std::move(ticket), files = files_, token = token_, done = std::move(done)]() mutable {
            ArtFetchWork& work = ticket->value();
            std::optional<AlbumFacts> album;
            try {
                FolderVerdict verdict = judgeFolder(readFolder(work.track, *files, work.abort));
                if (verdict.oneAlbum) album = std::move(verdict.album);
            } catch (...) {                                        // stopped, or the quit
            }
            // The answer goes along, as only the main thread may let go of it
            hostExecutor().postMain([album = std::move(album), token = std::move(token), done = std::move(done)] {
                if (!hostIsShuttingDown() && !token.cancelled()) done(album);
            });
        });
    }

    void stop() override {
        token_.cancel();
        token_ = CancelToken();
        if (ArtTickets::Ticket ticket = running_.lock()) artTickets().stop({std::move(ticket)});
        running_.reset();
    }

private:
    const std::shared_ptr<Files> files_;
    CancelToken token_;                                            // of the one that is read
    std::weak_ptr<GateHeld<ArtFetchWork>> running_;
};

}  // namespace

std::shared_ptr<AlbumReader> makeAlbumReader(std::shared_ptr<Files> files) { return std::make_shared<Reader>(std::move(files)); }

JL_COMPONENT_END
