#pragma once
//
//  SaverRig.h
//
//  SaveScenarios.h on the component's saver and its menu. The platform's test
//  gives the disk and the two questions.
//

#include "SaveScenarios.h"
#include "tidal/fb2k/TidalHost.h"
#include "tidal/fb2k/TidalSaveMenu.h"
#include "tidal/fb2k/TidalSaver.h"
#include <stdexcept>

JL_COMPONENT_BEGIN(tidal)

// Each scenario has its own.
TidalPlatform tidalPlatform() { throw std::logic_error("not here"); }

namespace saving {

/// The scenario's disk, with the programs that the scenario installs and
/// folders that take nothing.
class DiskFiles final : public Files {
public:
    /// By path, whether readers saw the old file or the whole new one.
    static inline std::map<std::string, bool> isWrittenWhole;
    std::set<std::string> locked;

    Result<Bytes> read(const std::string &p, std::uint64_t limit) override { return files().read(p, limit); }
    Result<Bytes> readRange(const std::string &p, std::uint64_t offset, std::size_t length) override { return files().readRange(p, offset, length); }
    Status write(const std::string &p, ByteView data, const WriteOptions &o) override {
        isWrittenWhole[p] = o.atomic;
        return refused(p) ? denied(p) : files().write(p, data, o);
    }
    Status append(const std::string &p, ByteView data) override { return refused(p) ? denied(p) : files().append(p, data); }
    Status writeAt(const std::string &p, std::uint64_t offset, ByteView data) override { return files().writeAt(p, offset, data); }
    Result<FileInfo> stat(const std::string &p, bool follow) override { return files().stat(p, follow); }
    Result<std::string> linkTarget(const std::string &p) override { return files().linkTarget(p); }
    Result<std::vector<FolderEntry>> list(const std::string &p) override { return files().list(p); }
    bool isExecutable(const std::string &p) override { return std::ranges::count(ffmpeg().installed, p) > 0; }
    Status makeFolder(const std::string &p, bool parents, bool isPrivate) override { return refused(p) && !files().stat(p) ? denied(p) : files().makeFolder(p, parents, isPrivate); }
    Status rename(const std::string &from, const std::string &to, bool replace) override { return refused(from) || refused(to) ? denied(to) : files().rename(from, to, replace); }
    Status copy(const std::string &from, const std::string &to) override { return refused(to) ? denied(to) : files().copy(from, to); }
    Status remove(const std::string &p) override { return refused(p) ? denied(p) : files().remove(p); }
    Status removeTree(const std::string &p) override { return refused(p) ? denied(p) : files().removeTree(p); }
    Status setModified(const std::string &p, WallTime t) override { return files().setModified(p, t); }
    Result<std::uint64_t> freeSpace(const std::string &p) override { return files().freeSpace(p); }
    Result<std::string> realPath(const std::string &p) override { return files().realPath(p); }

private:
    static Files &files() { return *disk().files; }
    bool refused(const std::string &p) const { return locked.contains(path::parent(p)); }
    static Error denied(const std::string &p) { return {ErrorKind::Denied, 0, p}; }
};

struct FfmpegProcesses final : Processes {
    struct Running final : RunningProcess {
        ProcessId id() const override { return {4711, 1}; }
        void terminateTree() override {
            if (ffmpegRun()) ffmpegRun()->stoppedAt = now();
        }
    };
    Result<std::shared_ptr<RunningProcess>> start(ProcessSpec spec, std::function<void(ProcessResult)> done) override {
        if (ffmpeg().failsToStart) return Error{ErrorKind::NotFound, 0, spec.program};
        startFfmpeg(spec.program, spec.arguments, std::chrono::duration<double>(spec.killAfter).count(),
                    [done](int exitCode, bool isSignalled, const std::string &errors) { done({.exitCode = exitCode, .signalled = isSignalled, .errors = errors}); });
        return std::shared_ptr<RunningProcess>(std::make_shared<Running>());
    }
    bool isAlive(ProcessId) override { return false; }
    std::optional<std::string> findProgram(std::string_view) override { return std::nullopt; }
};

class CoreRig : public Rig {
public:
    explicit CoreRig(NameOrder comesBefore, std::shared_ptr<Processes> processes = std::make_shared<FfmpegProcesses>())
        : comesBefore_(std::move(comesBefore)), processes_(std::move(processes)) { lookInterval = Millis(0); }

    void restart() override {
        // What the one before has started may still point to it.
        saver_ = new Parts(*this);
        listen_ = saver_->saver.events.add([](const SaveEvent &e) {
            expectHostQueue(true);
            switch (e.kind) {
                case SaveEvent::Kind::Queued: return toldQueued(e.batch, e.count);
                case SaveEvent::Kind::BatchStarted: return toldStarted(e.batch, e.name);
                case SaveEvent::Kind::TrackStarted: return toldTrack(e.batch, e.index, e.name);
                case SaveEvent::Kind::TrackEnded: return toldTrackEnd(e.batch, e.index, e.name, static_cast<int>(e.outcome), e.reason);
                case SaveEvent::Kind::BatchEnded: return toldEnd(e.batch, e.count, static_cast<int>(e.outcome), e.reason);
            }
        });
        menu_ = makeSaveMenu(saver_->saver);
    }
    void save(const Order &order, const std::string &folder) override {
        SaveOptions options{.target = order.into == Into::Library ? SaveTarget::Library : order.into == Into::Intake ? SaveTarget::Intake : SaveTarget::Folder,
                            .isFlat = order.into == Into::Flat};
        if (order.swap) {
            options.swap = std::make_shared<SwapContext>(SwapContext{pfc::print_guid(syncing::guidOf(order.swap->playlist)).c_str(), order.swap->paths});
        }
        saver_->saver.save(order.keys, folder, std::move(options));
    }
    void cancelAll() override { saver_->saver.cancelAll(); }
    void shutdown() override { saver_->saver.shutdown(); }
    void stopListening() override { listen_.reset(); }
    void setWritable(const std::string &folder, bool isWritable) override {
        if (isWritable) files_->locked.erase(folder);
        else files_->locked.insert(folder);
    }
    contextmenu_item_simple &menu() override { return *static_cast<contextmenu_item_simple *>(menu_.get_ptr()); }

private:
    static void expectHostQueue(bool is) {
        if (syncing::isInHostQueue() != is) note("!! in the other queue of the main thread");
    }

    struct Parts {
        const std::shared_ptr<Clock> clock{executor(), &executor()->clock()};
        const std::shared_ptr<HttpClient> http = std::make_shared<ShopServer>();
        const ApiClient api{ApiServices{.http = http, .executor = executor(), .clock = clock, .limiter = std::make_shared<RateLimiter>(), .gates = std::make_shared<ApiGates>()}};
        const StreamResolver streams{api, clock, std::make_shared<StreamCache>(),
                                     StreamHost{.ensureValidToken = [](auto done) { done(std::nullopt); },
                                                .preferredQuality = [] { return TidalConfig::getPreferredQuality(); },
                                                .isDashEnabled = [] { return TidalConfig::isDASHEnabled(); }}};
        DashCache dash{DashServices{http, executor(), clock}};
        LibrarySaver saver;

        explicit Parts(const CoreRig &rig)
            : saver({.api = api, .streams = streams, .dash = dash, .http = http, .files = rig.files_, .processes = rig.processes_,
                     .temporaryFolder = disk().temporary, .executor = executor(), .clock = clock,
                     .host = hostOf(rig), .whileWaiting = step}) {
            Session session;
            session.accessToken = "test-access";
            session.expiry = clock->wall() + std::chrono::days(30);
            session.countryCode = "US";
            api.setSession(session);
        }
        static SaverHost hostOf(const CoreRig &rig) {
            SaverHost host = saverHost(rig.files_, rig.processes_, rig.comesBefore_);
            // The scenarios install it in the Mac's places.
            host.findFfmpeg = [&rig] { return findFfmpeg(*rig.files_, *rig.processes_, path::Style::Posix); };
            host.askForCollection = [ask = host.askForCollection](const GenreQuestion &question) {
                expectHostQueue(false);
                return ask(question);
            };
            host.writeTags = [write = host.writeTags](const std::string &path, const Metadata &tags, std::function<void(TagWriteResult)> done) {
                expectHostQueue(true);
                write(path, tags, std::move(done));
            };
            host.swapRows = [swap = host.swapRows](const std::string &playlist, const std::vector<std::string> &rows, const std::string &path) {
                expectHostQueue(true);
                swap(playlist, rows, path);
            };
            return host;
        }
    };

    const NameOrder comesBefore_;
    const std::shared_ptr<DiskFiles> files_ = std::make_shared<DiskFiles>();
    const std::shared_ptr<Processes> processes_;
    Parts *saver_ = nullptr;
    ObserverList<const SaveEvent &>::Token listen_;
    service_ptr_t<contextmenu_item> menu_;
};

/// How the files were written.
inline std::string waysOfWriting(Rig &rig) {
    Saving s(rig);
    s.songs({"1"});
    ffmpeg().installed.clear();
    DiskFiles::isWrittenWhole.clear();
    s.save({.keys = {"1"}});
    std::string out;
    for (const auto &[path, isWhole] : DiskFiles::isWrittenWhole) out += std::string(path::fileName(path)) + (isWhole ? " whole\n" : " bit by bit\n");
    return out;
}
inline constexpr const char *kWaysOfWriting = ".01 - Song 1.part.flac bit by bit\ncover.jpg whole\n";

/// The server sees that an answer is no longer wanted only when it gets to it,
/// which is before or after what the saver says of the same cancel. These lines
/// come last.
inline std::vector<std::string> withoutOrderOfCancels(std::vector<std::string> lines) {
    std::ranges::stable_partition(lines, [](const std::string &line) { return !line.starts_with("  cancelled https://cdn.example/"); });
    return lines;
}

/// What differs from the recording, or nothing.
inline std::string differenceFrom(const std::map<std::string, std::vector<std::string>> &recorded, Rig &rig, const Scenario &scenario) {
    const auto found = recorded.find(scenario.name);
    if (found == recorded.end()) return std::string(scenario.name) + " isn't recorded";
    return player::firstDifference(scenario.name, text::join(withoutOrderOfCancels(player::writtenLines(outcome(rig, scenario))), "\n") + "\n",
                                   withoutOrderOfCancels(found->second));
}

}
JL_COMPONENT_END
