#include "album_art/fb2k/HostAlbum.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/HostExecutor.h"

JL_COMPONENT_BEGIN(album_art)

void FolderJudge::read(const HostTrack& track, std::function<void(FolderVerdict verdict)> done) {
    stop();
    if (hostIsShuttingDown()) return;
    ArtTickets::Ticket ticket = artTickets().make(metadb::get()->handle_create(track.location.c_str(), track.subsong));
    if (!*ticket) return;
    running_ = ticket;
    postFetch([ticket = std::move(ticket), files = files_, token = token_, done = std::move(done)]() mutable {
        ArtFetchWork& work = ticket->value();
        FolderVerdict verdict{false, "The folder can't be read", {}};
        try {
            verdict = judgeFolder(readFolder(work.track, *files, work.abort));
        } catch (...) {                                            // stopped, or the quit
        }
        // The answer goes along, as only the main thread may let go of it
        hostExecutor().postMain([verdict = std::move(verdict), token = std::move(token), done = std::move(done)] {
            if (!hostIsShuttingDown() && !token.cancelled()) done(verdict);
        });
    });
}

void FolderJudge::stop() {
    token_.cancel();
    token_ = CancelToken();
    if (ArtTickets::Ticket ticket = running_.lock()) artTickets().stop({std::move(ticket)});
    running_.reset();
}

namespace {

class Reader final : public AlbumReader {
public:
    explicit Reader(std::shared_ptr<Files> files) : judge_(std::move(files)) {}

    void read(const TrackInfo& track, std::function<void(std::optional<AlbumFacts>)> done) override {
        judge_.read({track.location, track.subsong}, [done = std::move(done)](FolderVerdict verdict) {
            done(verdict.oneAlbum ? std::optional(std::move(verdict.album)) : std::nullopt);
        });
    }
    void stop() override { judge_.stop(); }

private:
    FolderJudge judge_;
};

}  // namespace

std::shared_ptr<AlbumReader> makeAlbumReader(std::shared_ptr<Files> files) { return std::make_shared<Reader>(std::move(files)); }

JL_COMPONENT_END
