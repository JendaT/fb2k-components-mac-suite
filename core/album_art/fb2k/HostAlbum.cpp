#include "album_art/fb2k/HostAlbum.h"
#include "album_art/HostGate.h"
#include "album_art/fb2k/HostCover.h"
#include "album_art/fb2k/HostExecutor.h"

JL_COMPONENT_BEGIN(album_art)

// work: on a worker; what it throws gives `failed`.
template <class T, class Work> void FolderJudge::run(const HostTrack& track, T failed, Work work, std::function<void(T)> done) {
    stop();
    if (hostIsShuttingDown()) return;
    ArtTickets::Ticket ticket = artTickets().make(metadb::get()->handle_create(track.location.c_str(), track.subsong));
    if (!*ticket) return;
    running_ = ticket;
    postFetch([ticket = std::move(ticket), answer = std::move(failed), work = std::move(work), token = token_, done = std::move(done)]() mutable {
        try {
            answer = work(ticket->value());
        } catch (...) {                                            // stopped, or the quit
        }
        // done goes along, as only the main thread may let go of it
        hostExecutor().postMain([answer = std::move(answer), token = std::move(token), done = std::move(done)] {
            if (!hostIsShuttingDown() && !token.cancelled()) done(answer);
        });
    });
}

void FolderJudge::read(const HostTrack& track, std::function<void(FolderVerdict verdict)> done) {
    run<FolderVerdict>(track, {false, "The folder can't be read", {}}, [files = files_](ArtFetchWork& work) { return judgeFolder(readFolder(work.track, *files, work.abort)); }, std::move(done));
}

void FolderJudge::look(const HostTrack& track, bool coverOnly, std::function<void(AlbumLook look)> done) {
    run<AlbumLook>(track, {}, [files = files_, coverOnly](ArtFetchWork& work) {
        AlbumLook look{coverState(work.track, work.abort), {}};
        if (look.cover == CoverState::Missing && !coverOnly) look.album = judgeFolder(readFolder(work.track, *files, work.abort));
        return look;
    }, std::move(done));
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
