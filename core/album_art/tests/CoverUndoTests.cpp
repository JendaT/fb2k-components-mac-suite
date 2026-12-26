#include "album_art/CoverUndo.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"
#include "PictureSamples.h"

using namespace samples;
using End = UndoReport::End;

namespace {

const std::string kFolder = "/Volumes/music/Album";

struct Bench : WriteHost, ArtHost, Prompts, Log {
    Bench() {
        for (const char* f : {"/Volumes/music/Album/01.flac", "/Trash/own.txt"}) files->addFile(f, "x");
    }
    bool hasTrash(const std::string&) override { CHECK(!executor->onMain() || direct); return trash; }
    Result<std::string> moveToTrash(const std::string& f) override {
        if (!trash || trashFails) return Error{ErrorKind::Failed};
        const std::string to = "/Trash/" + std::string(path::fileName(f, path::Style::Posix));
        if (const Status s = files->rename(f, to, false); !s) return s.error();
        return to;
    }
    bool writable(const std::string&) override { return true; }
    bool tagsTakePictures(const std::string&) override { return true; }
    EmbedReport embed(const std::string&, RemoteType, ByteView, WriteGate::Turn&) override { CHECK(false); return {}; }
    void artSaved(const TrackInfo& t, std::vector<SavedFile> f, std::function<void(std::vector<ShownInstead>)>) override {
        CHECK(executor->onMain());
        refreshed += t.location + "#" + std::to_string(t.subsong) + (f.empty() ? "" : " " + f.at(0).file) + ";";
    }
    void ask(Prompt p, std::function<void(int)> answer) override {
        CHECK(executor->onMain());
        asked = p.message + " [" + text::join(p.buttons, "] [") + "]";
        answered = std::move(answer);
    }
    void line(std::string_view s) override { CHECK(s.find('/') == s.npos); }

    // As the save does it.
    SavedCover save(const std::string& picture, std::vector<std::string> replace = {}, RemoteType type = RemoteType::Front) {
        RemoteArtwork a;
        a.type = type;
        Picture p;
        p.bytes = shared(picture);
        for (std::string& f : replace) f = kFolder + "/" + f;
        const SaveReport r = saveCover(*files, [this](const std::string& f) { return moveToTrash(f); }, {.folder = kFolder, .type = type, .picture = p, .name = CoverName::Cover, .replace = replace}, path::Style::Posix);
        CHECK(r.end == SaveEnd::Saved);
        TrackInfo t;
        t.location = "mac-volume://ID/Album/01.flac";
        t.subsong = 2;
        t.album = "Album";
        SavedCover c = savedCoverOf(t, a, p, r, SavedBy::Hand, executor->clock().wall(), path::Style::Posix);
        CHECK(covers->add(c));
        return c;
    }
    UndoReport undo(const SavedCover& c, bool mayDelete = false, const std::string& folder = kFolder) { return undoSave(*files, *this, c, folder, mayDelete, path::Style::Posix); }
    std::string all() const {
        std::string s;
        for (const std::string& p : files->paths()) if (const auto t = files->textAt(p); t && !p.ends_with("01.flac") && !p.ends_with("own.txt")) s += p.substr(p.find("Trash/") == p.npos ? kFolder.size() + 1 : 1) + "=" + *t + ";";
        return s;
    }
    void flow(const SavedCover& c, const std::string& folder = kFolder) {
        direct = false;
        const std::shared_ptr<Bench> self(std::shared_ptr<void>(), this);
        undoSaved(c, folder, {.covers = covers, .writer = self, .art = self, .files = files, .prompts = self, .executor = executor, .log = self, .gate = gate}, path::Style::Posix);
        executor->runAll();
    }

    std::shared_ptr<ManualExecutor> executor = std::make_shared<ManualExecutor>();
    std::shared_ptr<MemoryFiles> files = std::make_shared<MemoryFiles>(), profile = std::make_shared<MemoryFiles>();
    std::shared_ptr<CoverLog> covers = std::make_shared<CoverLog>(profile, "/covers.json", executor, path::Style::Posix);
    WriteGate gate{executor->makeLane("files", Priority::Utility)};
    bool trash = true, trashFails = false, direct = true;
    std::string refreshed, asked;
    std::function<void(int)> answered;
};

TEST(toTheTrash) {
    Bench b;
    const SavedCover c = b.save("new");
    CHECK_EQ(b.all(), "cover.jpg=new;");
    CHECK(b.undo(c).end == End::Undone);
    CHECK_EQ(b.all(), "Trash/cover.jpg=new;");
}

TEST(withoutATrash) {
    Bench b;
    b.trash = false;
    const SavedCover c = b.save("new");
    CHECK(b.undo(c).end == End::NoTrash);
    CHECK_EQ(b.all(), "cover.jpg=new;");
    CHECK(b.undo(c, true).end == End::Undone);
    CHECK_EQ(b.all(), "");
}

TEST(afterAReplace) {
    for (const bool trash : {true, false}) {
        Bench b;
        b.trash = trash;
        b.files->addFile(kFolder + "/cover.jpg", "old");
        b.files->addFile(kFolder + "/folder.png", "older");
        const SavedCover c = b.save("new", {"cover.jpg", "folder.png"});
        CHECK_EQ(b.all(), trash ? "Trash/old-cover.jpg=old;Trash/old-cover.png=older;cover.jpg=new;" : "cover.jpg=new;old-cover.jpg=old;old-cover.png=older;");
        CHECK(b.undo(c, !trash).end == End::Undone);
        CHECK_EQ(b.all(), trash ? "Trash/undone-cover.jpg=new;cover.jpg=old;folder.png=older;" : "cover.jpg=old;folder.png=older;");
    }
}

TEST(theOldPictureIsGone) {
    Bench b;
    b.files->addFile(kFolder + "/cover.jpg", "old");
    const SavedCover c = b.save("new", {"cover.jpg"});
    CHECK(b.files->remove("/Trash/old-cover.jpg"));
    const UndoReport r = b.undo(c);
    CHECK(r.end == End::Kept);
    CHECK_EQ(r.message, "The old picture is no longer there. cover.jpg was kept.");
    CHECK_EQ(b.all(), "cover.jpg=new;");
}

TEST(changedSince) {
    for (const char* other : {"abc", "longer"}) {                  // one of the same size
        Bench b;
        const SavedCover c = b.save("new");
        b.files->addFile(kFolder + "/cover.jpg", other);
        CHECK_EQ(b.undo(c).message, "cover.jpg has changed since. It was kept.");
        CHECK_EQ(b.all(), "cover.jpg=" + std::string(other) + ";");
        b.files->remove(kFolder + "/cover.jpg");
        CHECK_EQ(b.undo(c).message, "cover.jpg is no longer there. Nothing was changed.");
        b.files->setUnreachable("/Volumes/music", true);
        CHECK_EQ(b.undo(c).message, "The folder can't be reached. Nothing was changed.");
    }
}

// The drive has another name now.
TEST(anotherMountName) {
    Bench b;
    const SavedCover c = b.save("new");
    CHECK(b.files->rename("/Volumes/music", "/Volumes/music-1", false));
    CHECK(b.undo(c, false, "/Volumes/music-1/Album").end == End::Undone);
    CHECK(!b.files->exists("/Volumes/music-1/Album/cover.jpg"));
}

// Whatever step fails, no picture is lost, and nothing has another name than before.
TEST(aStepFails) {
    for (const bool trash : {true, false}) {
        for (int n = 1; n < 40; ++n) {
            Bench b;
            b.trash = trash;
            b.files->addFile(kFolder + "/cover.jpg", "old");
            b.files->addFile(kFolder + "/folder.png", "older");
            const SavedCover c = b.save("new", {"cover.jpg", "folder.png"});
            const std::string before = b.all();
            const int calls = b.files->calls();
            b.files->failCall(n);
            const End end = b.undo(c, !trash).end;
            if (b.files->calls() - calls < n) break;               // that many there aren't
            if (end == End::Undone) CHECK(b.files->textAt(kFolder + "/cover.jpg").value_or("") == "old" && b.files->textAt(kFolder + "/folder.png").value_or("") == "older");
            else CHECK_EQ(b.all(), before);
        }
    }
}

TEST(aNameThatIsTaken) {
    Bench b;
    b.files->addFile(kFolder + "/folder.png", "older");
    const SavedCover c = b.save("new", {"folder.png"});
    b.files->addFile(kFolder + "/folder.png", "the user's");
    const std::string before = b.all();
    CHECK(b.undo(c).end == End::Kept);
    CHECK_EQ(b.all(), before);
}

TEST(theFlow) {
    Bench b;
    const SavedCover c = b.save("new");
    b.flow(c);
    CHECK_EQ(b.asked, "");
    CHECK_EQ(b.refreshed, "mac-volume://ID/Album/01.flac#2 /Volumes/music/Album/cover.jpg;");
    CHECK(b.covers->saved().empty() && b.covers->isLeftAlone(albumKey("mac-volume://ID/Album", "Album")));
    b.flow(c);
    CHECK_EQ(b.asked, "It was undone already. [OK]");

    Bench none;
    none.trash = false;
    const SavedCover d = none.save("new");
    none.flow(d);
    CHECK_EQ(none.asked, "This drive has no Trash. Delete cover.jpg? [Delete] [Cancel]");
    none.answered(1);
    none.executor->runAll();
    CHECK(none.all() == "cover.jpg=new;" && none.covers->saved().size() == 1 && none.refreshed.empty());
    none.flow(d);
    none.answered(0);
    none.executor->runAll();
    CHECK(none.all().empty() && none.covers->saved().empty() && !none.refreshed.empty());

    Bench away;
    const SavedCover e = away.save("new");
    away.flow(e, "");
    CHECK_EQ(away.asked, "The folder can't be reached. Nothing was changed. [OK]");
    CHECK_EQ(away.covers->saved().size(), 1u);
}

// One that says it has a Trash, and then has none.
TEST(theTrashFails) {
    Bench b;
    b.files->addFile(kFolder + "/folder.png", "older");
    const SavedCover c = b.save("new", {"folder.png"});
    const std::string before = b.all();
    b.trashFails = true;
    CHECK(b.undo(c).end == End::NoTrash);
    CHECK_EQ(b.all(), before);
    CHECK(b.undo(c, true).end == End::Undone);
    CHECK_EQ(b.all(), "folder.png=older;");
}

}  // namespace
