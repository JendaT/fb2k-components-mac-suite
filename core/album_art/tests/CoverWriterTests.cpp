#include "album_art/CoverWriter.h"
#include "common/tests/Check.h"
#include "common/tests/Fakes.h"

using namespace jl;
using namespace jl::album_art;

namespace {

const std::string kFolder = "/Music/Album";
using Contents = std::map<std::string, std::string>;

Picture pictureOf(std::string_view text, PictureFormat format = PictureFormat::Jpeg) {
    Picture p;
    p.bytes = std::make_shared<const Bytes>(text.begin(), text.end());
    p.format = format;
    return p;
}

struct Disk {
    explicit Disk(Contents contents = {}, std::string where = kFolder) : folder(std::move(where)) {
        files.addFolder(folder);
        for (const auto& [name, text] : contents) files.addFile(folder + "/" + name, text);
    }
    SaveReport save(std::vector<std::string> replace = {}, RemoteType type = RemoteType::Front, PictureFormat format = PictureFormat::Jpeg, CoverName name = CoverName::Cover) {
        for (std::string& r : replace) r = folder + "/" + r;
        return saveCover(files, [this](const std::string& file) { return moveToTrash(file); },
                         {.folder = folder, .type = type, .picture = pictureOf("new", format), .name = name, .replace = std::move(replace)}, path::Style::Posix);
    }
    Result<std::string> moveToTrash(const std::string& file) {
        if (!trash) return Error{ErrorKind::Failed, 3328, "no Trash"};
        const std::string to = "/Trash/" + file.substr(file.rfind('/') + 1);
        files.addFolder("/Trash");
        if (const Status s = files.rename(file, to, false); !s) return s.error();
        return to;
    }
    Contents contents() const {
        Contents all;
        for (const std::string& path : files.paths()) if (path.starts_with(folder + "/")) all[path.substr(folder.size() + 1)] = files.textAt(path).value_or("(folder)");
        return all;
    }
    std::vector<std::string> found(RemoteType type = RemoteType::Front) {
        std::vector<std::string> names;
        const auto pictures = picturesOf(files, folder, type, path::Style::Posix);
        CHECK(static_cast<bool>(pictures));
        if (pictures) for (const FolderPicture& p : pictures.value()) names.push_back(p.path.substr(folder.size() + 1) + (p.damaged ? " damaged" : "") + " > " + p.aside);
        return names;
    }

    MemoryFiles files{nullptr, path::Style::Posix};
    std::string folder;
    bool trash = true;
};

// The same files, with something that comes between.
struct Racing final : Files {
    explicit Racing(MemoryFiles& f) : files(f) {}
    MemoryFiles& files;
    std::function<void()> meanwhile;                               // before the next write
    bool breaksOff = false;                                        // in the middle of a write
    void now() { if (meanwhile) std::exchange(meanwhile, nullptr)(); }
    Result<Bytes> read(const std::string& p, std::uint64_t m) override { return files.read(p, m); }
    Result<Bytes> readRange(const std::string& p, std::uint64_t o, std::size_t l) override { return files.readRange(p, o, l); }
    Status write(const std::string& p, ByteView d, const WriteOptions& o) override {
        now();
        if (!breaksOff) return files.write(p, d, o);
        files.write(p, d.first(1), o);
        return Error{ErrorKind::NoSpace};
    }
    Status append(const std::string& p, ByteView d) override { return files.append(p, d); }
    Status writeAt(const std::string& p, std::uint64_t o, ByteView d) override { return files.writeAt(p, o, d); }
    Result<FileInfo> stat(const std::string& p, bool f) override { return files.stat(p, f); }
    Result<std::string> linkTarget(const std::string& p) override { return files.linkTarget(p); }
    Result<std::vector<FolderEntry>> list(const std::string& f) override { return files.list(f); }
    Status makeFolder(const std::string& p, bool a, bool u) override { return files.makeFolder(p, a, u); }
    Status rename(const std::string& a, const std::string& b, bool r) override { return files.rename(a, b, r); }
    Status copy(const std::string& a, const std::string& b) override { return files.copy(a, b); }
    Status remove(const std::string& p) override { return files.remove(p); }
    Status removeTree(const std::string& p) override { return files.removeTree(p); }
    Status setModified(const std::string& p, WallTime t) override { return files.setModified(p, t); }
    Result<std::uint64_t> freeSpace(const std::string& p) override { return files.freeSpace(p); }
    Result<std::string> realPath(const std::string& p) override { return files.realPath(p); }
};

using Names = std::vector<std::string>;

TEST(names) {
    CHECK_EQ(std::string(coverFileName(RemoteType::Front, CoverName::Cover)), "cover");
    CHECK_EQ(std::string(coverFileName(RemoteType::Front, CoverName::Front)), "front");
    CHECK_EQ(std::string(coverFileName(RemoteType::Front, CoverName::Folder)), "folder");
    CHECK_EQ(std::string(coverFileName(RemoteType::Back, CoverName::Folder)), "back");
}

TEST(whatIsThere) {
    Disk d({{"Cover.JPG", "a"}, {"cover.png", ""}, {"FRONT.webp", "b"}, {"folder.jpeg", "c"}, {"folder.tif", "d"}, {"front.gif", "e"}, {"front.bmp", "f"},
            {"back.jpg", "g"}, {"cover.txt", "h"}, {"cover", "i"}, {"mycover.jpg", "j"}, {"old-cover.jpg", "k"}, {"front.jpg/x", "l"}});
    CHECK(d.found() == (Names{"Cover.JPG > old-cover-2.JPG", "FRONT.webp > old-cover.webp", "cover.png damaged > old-cover.png", "folder.jpeg > old-cover.jpeg",
                              "folder.tif > old-cover.tif", "front.bmp > old-cover.bmp", "front.gif > old-cover.gif"}));
    CHECK(d.found(RemoteType::Back) == Names{"back.jpg > old-back.jpg"});
    CHECK(d.found(RemoteType::Disc).empty());

    Disk two({{"cover.jpg", "a"}, {"folder.jpg", "b"}, {"front.png", "c"}});
    CHECK(two.found() == (Names{"cover.jpg > old-cover.jpg", "folder.jpg > old-cover-2.jpg", "front.png > old-cover.png"}));
}

// Never taken for an empty folder.
TEST(aListThatFails) {
    Disk d({{"cover.jpg", "old"}});
    d.files.setUnreachable(kFolder, true);
    const auto there = picturesOf(d.files, kFolder, RemoteType::Front, path::Style::Posix);
    CHECK(!there && there.error().kind == ErrorKind::Unreachable);
    const SaveReport r = d.save();
    CHECK(r.end == SaveEnd::Unreachable);
    CHECK_EQ(r.message, "the folder can't be reached");
    d.files.setUnreachable(kFolder, false);
    CHECK(d.contents() == (Contents{{"cover.jpg", "old"}}));
}

TEST(intoAnEmptyFolder) {
    for (const std::string& folder : {kFolder, std::string("/Music/Cafe\xCC\x81"), std::string("/Music/Caf\xC3\xA9")}) {   // the name's bytes stay
        Disk d({}, folder);
        const SaveReport r = d.save();
        CHECK(r.end == SaveEnd::Saved && r.moved.empty() && r.message.empty());
        CHECK_EQ(r.path, folder + "/cover.jpg");
        CHECK(d.contents() == (Contents{{"cover.jpg", "new"}}));
        CHECK(d.files.wasFlushed(r.path));
    }
    Disk d;
    CHECK_EQ(d.save({}, RemoteType::Front, PictureFormat::Png, CoverName::Folder).path, kFolder + "/folder.png");
    CHECK_EQ(d.save({}, RemoteType::Back).path, kFolder + "/back.jpg");
}

TEST(neverReplacesByItself) {
    for (const char* name : {"cover.jpg", "COVER.jpg", "folder.png", "front.jpeg"}) {
        Disk d({{name, "old"}});
        const SaveReport r = d.save();
        CHECK(r.end == SaveEnd::Exists);
        CHECK(r.existing == Names{kFolder + "/" + name});
        CHECK(d.contents() == (Contents{{name, "old"}}));
    }
    Disk empty({{"cover.jpg", ""}});                               // not even an empty one
    CHECK(empty.save().end == SaveEnd::Exists);
    // One that the user wasn't shown
    Disk d({{"cover.jpg", "old"}, {"front.jpg", "since"}});
    CHECK(d.save({"cover.jpg"}).end == SaveEnd::Exists);
    CHECK(d.contents() == (Contents{{"cover.jpg", "old"}, {"front.jpg", "since"}}));
}

// It comes between the look and the write.
TEST(somebodyElseIsFaster) {
    const MoveToTrash none = [](const std::string&) -> Result<std::string> { return Error{ErrorKind::Failed}; };
    {
        Disk d;
        Racing files(d.files);
        files.meanwhile = [&] { d.files.addFile(kFolder + "/cover.jpg", "theirs"); };
        const SaveReport r = saveCover(files, none, {.folder = kFolder, .picture = pictureOf("new")}, path::Style::Posix);
        CHECK(r.end == SaveEnd::Exists);
        CHECK(r.existing == Names{kFolder + "/cover.jpg"});
        CHECK(d.contents() == (Contents{{"cover.jpg", "theirs"}}));
    }
    {
        Disk d({{"front.jpg", "old"}});
        Racing files(d.files);
        files.meanwhile = [&] { d.files.addFile(kFolder + "/cover.jpg", "theirs"); };
        const SaveReport r = saveCover(files, none, {.folder = kFolder, .picture = pictureOf("new"), .replace = {kFolder + "/front.jpg"}}, path::Style::Posix);
        CHECK(r.end == SaveEnd::Exists);
        CHECK_EQ(r.existing.size(), 2u);
        CHECK(d.contents() == (Contents{{"cover.jpg", "theirs"}, {"front.jpg", "old"}}));
    }
}

TEST(aFolderHasTheName) {
    Disk d({{"cover.jpg/x", "x"}});
    const SaveReport r = d.save();
    CHECK(r.end == SaveEnd::Failed);
    CHECK_EQ(r.message, "something else has this name");
}

TEST(whyNot) {
    const auto why = [](ErrorKind kind) {
        Disk d;
        d.files.failCall(2, Error{kind, 0, "/Music/secret: why"});
        const SaveReport r = d.save();
        CHECK(d.contents().empty());
        CHECK(r.message.find("secret") == std::string::npos);
        return r.end;
    };
    CHECK(why(ErrorKind::Denied) == SaveEnd::ReadOnly);
    CHECK(why(ErrorKind::Unreachable) == SaveEnd::Unreachable);
    CHECK(why(ErrorKind::NotFound) == SaveEnd::Unreachable);
    CHECK(why(ErrorKind::Timeout) == SaveEnd::Unreachable);
    CHECK(why(ErrorKind::NoSpace) == SaveEnd::NoSpace);
    CHECK(why(ErrorKind::Failed) == SaveEnd::Failed);
    Disk full;
    full.files.setFreeSpace(1);
    CHECK(full.save().end == SaveEnd::NoSpace);
}

const Contents kOld{{"cover.png", "one"}, {"folder.jpg", "two"}};
const std::vector<std::string> kBoth{"cover.png", "folder.jpg"};

TEST(replaces) {
    Disk d(kOld);
    const SaveReport r = d.save(kBoth);
    CHECK(r.end == SaveEnd::Saved);
    CHECK(d.contents() == (Contents{{"cover.jpg", "new"}}));
    CHECK_EQ(r.moved.size(), 2u);
    CHECK(r.moved[0].from == kFolder + "/cover.png" && r.moved[0].to == "/Trash/old-cover.png" && r.moved[0].trash);
    CHECK_EQ(d.files.textAt("/Trash/old-cover.png").value_or(""), "one");
    CHECK_EQ(d.files.textAt("/Trash/old-cover.jpg").value_or(""), "two");
    CHECK(d.files.wasFlushed(kFolder + "/cover.jpg"));

    Disk same({{"cover.jpg", "old"}});
    CHECK(same.save({"cover.jpg"}).end == SaveEnd::Saved);
    CHECK(same.contents() == (Contents{{"cover.jpg", "new"}}));
}

TEST(withoutATrash) {
    Disk d({{"cover.jpg", "one"}, {"folder.jpg", "two"}, {"old-cover.jpg", "older"}});
    d.trash = false;
    const SaveReport r = d.save({"cover.jpg", "folder.jpg"});
    CHECK(r.end == SaveEnd::Saved);
    CHECK(d.contents() == (Contents{{"cover.jpg", "new"}, {"old-cover.jpg", "older"}, {"old-cover-2.jpg", "one"}, {"old-cover-3.jpg", "two"}}));
    CHECK(r.moved.size() == 2 && r.moved[0].to == kFolder + "/old-cover-2.jpg" && !r.moved[0].trash);
}

TEST(anEmptyOneJustGoes) {
    Disk d({{"cover.jpg", ""}});
    d.trash = false;
    const SaveReport r = d.save({"cover.jpg"});
    CHECK(r.end == SaveEnd::Saved && r.moved.empty());
    CHECK(d.contents() == (Contents{{"cover.jpg", "new"}}));
}

// The calls: list, write, two old names, the new name. Each fails once.
TEST(replacingFailsHalfway) {
    for (int step = 2; step <= 5; ++step) {
        for (const ErrorKind kind : {ErrorKind::Denied, ErrorKind::NoSpace, ErrorKind::Unreachable}) {
            Disk d(kOld);
            d.files.failCall(step, Error{kind});
            const SaveReport r = d.save(kBoth);
            CHECK(r.end != SaveEnd::Saved && r.end != SaveEnd::Exists && r.end != SaveEnd::Failed);
            CHECK(r.moved.empty());
            CHECK(d.contents() == kOld);                           // no hidden file either
            CHECK(!d.files.exists("/Trash"));
        }
    }
}

TEST(halfAPicture) {
    Disk d(kOld);
    Racing files(d.files);
    files.breaksOff = true;
    const SaveReport r = saveCover(files, [](const std::string&) -> Result<std::string> { return Error{ErrorKind::Failed}; },
                                   {.folder = kFolder, .picture = pictureOf("new"), .replace = {kFolder + "/cover.png", kFolder + "/folder.jpg"}}, path::Style::Posix);
    CHECK(r.end == SaveEnd::NoSpace);
    CHECK(d.contents() == kOld);
}

TEST(evenPuttingBackFails) {
    Disk d({{"cover.png", "one"}});
    d.files.failCall(4, Error{ErrorKind::NoSpace});                // the new name
    d.files.failCall(5, Error{ErrorKind::Denied});                 // the old one's
    const SaveReport r = d.save({"cover.png"});
    CHECK(r.end == SaveEnd::NoSpace);
    CHECK(r.moved.size() == 1 && r.moved[0].to == kFolder + "/old-cover.png");
    CHECK_EQ(r.message, "there is no space left; cover.png is called old-cover.png now");
    CHECK(d.contents() == (Contents{{"old-cover.png", "one"}}));
}

TEST(leftovers) {
    const auto clock = std::make_shared<ManualClock>();
    MemoryFiles files(clock, path::Style::Posix);
    const auto at = [](const char* name) { return kFolder + "/" + name; };
    const Names gone{".jl-1a2b3c4d-5e6f-4a7b.tmp"},
        stay{".jl-1A2B3C4D-5e6f-4a7b.tmp", ".jl-1a2b3c4d-5e6f-4a7.tmp", ".jl-1a2b3c4d-5e6f-4a7b.tmp2", ".jl-1a2b3c4d_5e6f-4a7b.tmp", ".jl-settings.tmp", "cover.jpg"};
    for (const auto* names : {&gone, &stay}) for (const std::string& name : *names) files.addFile(at(name.c_str()), "x");
    files.addFolder(at(".jl-00000000-0000-4000.tmp"));
    removeLeftovers(files, kFolder, clock->wall() + std::chrono::hours(23), path::Style::Posix);
    CHECK(files.exists(at(gone[0].c_str())));
    removeLeftovers(files, kFolder, clock->wall() + std::chrono::hours(25), path::Style::Posix);
    CHECK(!files.exists(at(gone[0].c_str())));
    for (const std::string& name : stay) CHECK(files.exists(at(name.c_str())));
    CHECK(files.exists(at(".jl-00000000-0000-4000.tmp")));
}

// Its own hidden file is of the form that is cleaned up.
TEST(whatAKillLeaves) {
    Disk d(kOld);
    d.files.failCall(3, Error{ErrorKind::Denied});
    d.files.failCall(4, Error{ErrorKind::Denied});                 // so it can't be removed
    d.save(kBoth);
    CHECK_EQ(d.contents().size(), 3u);
    removeLeftovers(d.files, kFolder, WallTime{} + std::chrono::hours(25), path::Style::Posix);
    CHECK(d.contents() == kOld);
}

TEST(windows) {
    MemoryFiles files(nullptr, path::Style::Windows);
    files.addFile("C:\\Music\\Album\\Cover.jpg", "old");
    const MoveToTrash none = [](const std::string&) -> Result<std::string> { return Error{ErrorKind::Failed}; };
    const SaveReport r = saveCover(files, none, {.folder = "C:\\Music\\Album", .picture = pictureOf("new"), .replace = {"C:\\Music\\Album\\Cover.jpg"}}, path::Style::Windows);
    CHECK(r.end == SaveEnd::Saved);
    CHECK_EQ(r.path, "C:\\Music\\Album\\cover.jpg");
    CHECK_EQ(files.textAt("C:\\Music\\Album\\old-cover.jpg").value_or(""), "old");
}

}  // namespace
