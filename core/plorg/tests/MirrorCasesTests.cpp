//
//  MirrorCasesTests.cpp
//  foo_plorg
//
//  The mirror SSD against tests/fixtures/mirror.txt: a hash of all that a sequence of MirrorCases.h did.
//

#include "common/Text.h"
#include "common/tests/Check.h"
#include "plorg/tests/FakeMirror.h"
#include "plorg/tests/MirrorCases.h"

#include <chrono>
#include <cstdio>
#include <fstream>

using namespace jl::plorg;
using namespace mirror_cases;

namespace {

class Subject final : public MirrorSubject {
public:
    explicit Subject(World &w) : w_(w) {
        const jl::WallTime begin = s_.clock->wall();
        s_.host->disks = [&w] {
            std::vector<MirrorVolume> out;
            for (const Volume &v : w.volumes) {
                out.push_back(known(v));
                // The list of disks names one without a name after its folder.
                if (v.name.empty()) out.back().name = v.mountPath.substr(v.mountPath.rfind('/') + 1);
            }
            return out;
        };
        s_.host->target = [&w](const std::string &folder) {
            const auto link = w.links.find(folder);
            return link == w.links.end() ? "" : resolveLinkTarget(folder, link->second, jl::path::Style::Posix);
        };
        s_.host->walked = [&w](const std::string &folder, bool cancelled) {
            w.note("walk " + folder + (cancelled ? " cancelled" : ""));
            return WalkResult{w.walk.ok, w.walk.rootMissing, w.walk.error, std::vector<uint64_t>(w.walk.files % 7, 1), w.walk.files};
        };
        s_.host->told = [&w](const WalkResult &r, bool discarded) {
            w.note("scan " + std::to_string(r.fileCount) + (r.ok ? " ok " : " failed ") + shown(r.error) + (discarded ? " discarded" : ""));
        };
        s_.host->time = [begin](jl::WallTime t) { return '@' + std::to_string(std::chrono::duration_cast<std::chrono::minutes>(t - begin).count()); };
        s_.log->told = [&w](const std::string &line) { w.note("log [Plorg Mirror] " + line); };
        published_ = s_.mirror->published.add([&w] { w.note("snapshot\nhandler"); });
        status_ = s_.mirror->statusChanged.add([&w] { w.note("status"); });
    }

    void start() override { with([&] { s_.mirror->start(); }); }
    void stop() override { s_.mirror->stop(); }
    void settingsChanged() override { with([&] { s_.mirror->settingsChanged(); }); }
    void rescan() override { with([&] { s_.mirror->rescanNow(); }); }
    void disk(Disk event, const Volume &volume) override {
        MirrorVolume v = known(volume);
        v.mountPath = jl::text::normalize(v.mountPath, jl::text::Form::Decomposed);   // it came out of an NSURL
        with([&] { s_.mirror->diskEvent(static_cast<MirrorController::DiskEvent>(event), v); });
    }
    void runMain() override { with([&] { s_.executor->runMain(); }); }
    void runLane() override { s_.runLane(); }
    void passMinutes(int minutes) override { with([&] { s_.executor->advance(std::chrono::minutes(minutes)); }); }
    std::string status() override { return s_.mirror->statusText(); }
    std::string snapshot() override {
        const auto p = s_.snapshots->current();
        if (!p) return "none";
        std::string out = std::to_string(static_cast<int>(p->state)) + ' ' + std::to_string(p->mountGeneration) + ' ' +
                          (p->index ? std::to_string(p->index->size()) : "-");
        for (const MirrorPrefix &prefix : p->prefixes) out += ' ' + prefix.raw;
        return out;
    }

private:
    static MirrorVolume known(const Volume &v) { return {v.uuid, v.name, v.mountPath, v.device}; }

    template <class F> void with(F work) {
        s_.settings->erase(settings::kMirrorEnabled);
        if (w_.enabled >= 0) s_.settings->setInt(settings::kMirrorEnabled, w_.enabled);
        s_.settings->setString(settings::kMirrorVolumeUUID, w_.uuid);
        s_.settings->setString(settings::kMirrorVolumeName, w_.name);
        s_.settings->setString(settings::kMirrorSubfolder, w_.subfolder);
        s_.settings->setString(settings::kMirrorShareFolder, w_.shareFolder);
        work();
        w_.enabled = static_cast<int>(s_.settings->getInt(settings::kMirrorEnabled, -1));
        w_.name = s_.settings->getString(settings::kMirrorVolumeName, "");
    }

    World &w_;
    fake_mirror::Setup s_;
    jl::ObserverList<>::Token published_, status_;
};

} // namespace

TEST(recordedSequences) {
    std::ifstream file(JL_FIXTURES "/mirror.txt", std::ios::binary);
    std::string line;
    int shownCases = 0;
    for (uint32_t seed = 0; seed < kSeeds; seed++) {
        std::getline(file, line);
        World world;
        Subject subject(world);
        const std::string result = run(seed, world, subject);
        const std::string got = hashed(result) + ' ' + std::to_string(seed);
        CHECK_EQ(got, line);
        if (got != line && ++shownCases <= 2) std::printf("%u gave\n%s\n", seed, result.c_str());
    }
    CHECK(!std::getline(file, line));
}
