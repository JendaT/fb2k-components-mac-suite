#pragma once
#include "common/Files.h"
#include "common/Path.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <memory>
// What every Files has to do, the fake one included. A test that includes this defines:
std::shared_ptr<jl::Files> newFiles();
std::string testFolder();                                          // absolute, native, and it exists. Emptied by the caller at the end
bool makeLink(const std::string& path, const std::string& target); // to a folder or file; false: this system can't, and those checks are left out
void makeReadOnly(const std::string& path);
extern const bool changesCase;                                     // whether a rename can change only the case. Wine does nothing then

namespace {
using jl::ErrorKind;
using Type = jl::FileInfo::Type;
inline jl::ByteView bytesOf(std::string_view s) { return {reinterpret_cast<const std::uint8_t*>(s.data()), s.size()}; }
template <class T> ErrorKind kindOf(const jl::Result<T>& r) { return r ? ErrorKind::None : r.error().kind; }

struct Place {
    std::shared_ptr<jl::Files> files = newFiles();
    std::string root;
    explicit Place(const char* name) : root(jl::path::join(testFolder(), name)) { CHECK_EQ(kindOf(files->makeFolder(root, true)), ErrorKind::None); }
    ~Place() { CHECK_EQ(kindOf(files->removeTree(root)), ErrorKind::None); }
    std::string at(std::string_view name) const { return jl::path::join(root, name); }
    std::string text(std::string_view name) const { const auto r = files->read(at(name)); return r ? std::string(r.value().begin(), r.value().end()) : "(none)"; }
    ErrorKind put(std::string_view name, std::string_view text, const jl::WriteOptions& o = {}) const { return kindOf(files->write(at(name), bytesOf(text), o)); }
    bool has(std::string_view name) const { return static_cast<bool>(files->stat(at(name), false)); }
    std::vector<std::string> names(std::string_view folder = "") const {
        std::vector<std::string> out;
        const auto l = files->list(folder.empty() ? root : at(folder));
        CHECK(l);
        if (l) for (const auto& e : l.value()) out.push_back(e.name);
        std::ranges::sort(out);
        return out;
    }
};
using Names = std::vector<std::string>;
}

TEST(readsAndWrites) {
    const Place p("rw");
    for (const bool atomic : {true, false}) {
        const std::string name = atomic ? "a" : "b";
        CHECK_EQ(p.put(name, "one two", {.atomic = atomic}), ErrorKind::None);
        CHECK_EQ(p.text(name), "one two");
        CHECK_EQ(p.put(name, "x", {.atomic = atomic}), ErrorKind::None);       // shorter: nothing of the old one stays
        CHECK_EQ(p.text(name), "x");
        CHECK_EQ(p.put(name, "", {.atomic = atomic, .flush = true}), ErrorKind::None);
        CHECK_EQ(p.text(name), "");
        CHECK_EQ(p.put(name, "y", {.atomic = atomic, .createNew = true}), ErrorKind::Exists);
        CHECK_EQ(p.text(name), "");
        CHECK_EQ(p.put(name + "new", "y", {.atomic = atomic, .createNew = true}), ErrorKind::None);
        CHECK_EQ(p.text(name + "new"), "y");
        CHECK_EQ(p.put("no/such", "y", {.atomic = atomic}), ErrorKind::NotFound);
    }
    CHECK((p.names() == Names{"a", "anew", "b", "bnew"}));          // no temporary file is left
    std::string large(3'000'000, 'q');
    for (std::size_t i = 0; i < large.size(); i += 777) large[i] = static_cast<char>(i);
    CHECK_EQ(p.put("large", large), ErrorKind::None);
    CHECK(p.text("large") == large);
}

TEST(readsAreLimited) {
    const Place p("limits");
    p.put("a", "0123456789");
    CHECK_EQ(kindOf(p.files->read(p.at("a"), 9)), ErrorKind::TooLarge);
    CHECK_EQ(kindOf(p.files->read(p.at("a"), 10)), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->read(p.at("a"), 0)), ErrorKind::TooLarge);
    CHECK_EQ(kindOf(p.files->read(p.at("none"))), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->read(p.root)), ErrorKind::Failed);
    const auto range = [&](std::uint64_t from, std::size_t n) { const auto r = p.files->readRange(p.at("a"), from, n); return r ? std::string(r.value().begin(), r.value().end()) : "(none)"; };
    CHECK_EQ(range(0, 3), "012");
    CHECK_EQ(range(8, 5), "89");
    CHECK_EQ(range(10, 5), "");
    CHECK_EQ(range(UINT64_MAX, 5), "");
    CHECK_EQ(range(4, 0), "");
    CHECK_EQ(range(0, SIZE_MAX), "0123456789");
}

TEST(appendsAndWritesInPlace) {
    const Place p("append");
    CHECK_EQ(kindOf(p.files->append(p.at("log"), bytesOf("one\n"))), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->append(p.at("log"), bytesOf("two\n"))), ErrorKind::None);
    CHECK_EQ(p.text("log"), "one\ntwo\n");
    CHECK_EQ(kindOf(p.files->writeAt(p.at("log"), 4, bytesOf("TWO"))), ErrorKind::None);
    CHECK_EQ(p.text("log"), "one\nTWO\n");
    CHECK_EQ(kindOf(p.files->writeAt(p.at("log"), 7, bytesOf("!!"))), ErrorKind::None);
    CHECK_EQ(p.text("log"), "one\nTWO!!");
    CHECK_EQ(kindOf(p.files->writeAt(p.at("log"), 11, bytesOf("x"))), ErrorKind::None);
    CHECK_EQ(p.text("log"), std::string("one\nTWO!!\0\0x", 12));
    CHECK_EQ(kindOf(p.files->writeAt(p.at("none"), 0, bytesOf("x"))), ErrorKind::NotFound);
    CHECK(!p.has("none"));
    CHECK_EQ(kindOf(p.files->append(p.root, bytesOf("x"))), ErrorKind::Failed);
    CHECK_EQ(kindOf(p.files->write(p.root, bytesOf("x"))), ErrorKind::Failed);
}

TEST(namesOutsideAscii) {
    const Place p("names");
    const Names names{"Björk – Jóga.flac", "Sigur Rós", "Žluťoučký kůň", "日本語 🎵.txt"};
    for (const std::string& n : names) CHECK_EQ(p.put(n, n), ErrorKind::None);
    CHECK(p.names() == names);
    for (const std::string& n : names) CHECK_EQ(p.text(n), n);
}

TEST(deepPaths) {                                                  // beyond the 260 characters of Windows
    const Place p("deep");
    std::string folder;
    for (int i = 0; i < 8; ++i) folder = jl::path::join(folder.empty() ? "x" : folder, std::string(50, 'n') + "é");
    CHECK_EQ(kindOf(p.files->makeFolder(p.at(folder), false)), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->makeFolder(p.at(folder), true)), ErrorKind::None);
    const std::string file = jl::path::join(folder, "file.txt");
    CHECK_EQ(p.put(file, "deep"), ErrorKind::None);
    CHECK_EQ(p.text(file), "deep");
    CHECK((p.names(folder) == Names{"file.txt"}));
    CHECK_EQ(kindOf(p.files->rename(p.at(file), p.at(jl::path::join(folder, "g")), false)), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->copy(p.at("x"), p.at("y"))), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->removeTree(p.at("x"))), ErrorKind::None);
    CHECK((p.names() == Names{"y"}));
}

TEST(information) {
    const Place p("info");
    p.put("a", "12345");
    const jl::WallTime then = jl::fromUtc({{2014, 3, 5}, 6, 7, 8}) + std::chrono::microseconds(123456);
    CHECK_EQ(kindOf(p.files->setModified(p.at("a"), then)), ErrorKind::None);
    const auto a = p.files->stat(p.at("a"));
    CHECK(a);
    if (!a) return;
    CHECK(a.value().type == Type::File);
    CHECK_EQ(a.value().size, 5u);
    CHECK(a.value().modified == then);
    CHECK(!a.value().hidden && !a.value().readOnly);
    p.put("b", "1", {.modified = then});
    const auto b = p.files->stat(p.at("b"));
    CHECK(b && b.value().modified == then);
    CHECK(b && b.value().volume == a.value().volume);
    const auto folder = p.files->stat(p.root);
    CHECK(folder && folder.value().type == Type::Folder && folder.value().size == 0);
    CHECK_EQ(kindOf(p.files->stat(p.at("none"))), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->stat(p.at("a/b"))), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->setModified(p.at("none"), then)), ErrorKind::NotFound);
    const auto l = p.files->list(p.root);
    CHECK(l && l.value().size() == 2);
    if (l) for (const auto& e : l.value()) CHECK(e.info.modified == then && e.info.type == Type::File && e.info.size == (e.name == "a" ? 5u : 1u));
    CHECK_EQ(kindOf(p.files->list(p.at("none"))), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->list(p.at("a"))), ErrorKind::Failed);
    const auto space = p.files->freeSpace(p.root);
    CHECK(space && space.value() > 0);
}

TEST(visits) {
    const Place p("visit");
    p.put("a", "1");
    p.put("b", "2");
    p.files->makeFolder(p.at("c"), true);
    const bool linked = makeLink(p.at("d"), p.at("c"));
    Names seen;
    const auto note = [&](const std::string& name, Type type) { seen.push_back(name + (type == Type::File ? " file" : type == Type::Folder ? " folder" : type == Type::Link ? " link" : " other")); return true; };
    CHECK_EQ(kindOf(p.files->visit(p.root, note)), ErrorKind::None);
    std::ranges::sort(seen);
    CHECK((seen == (linked ? Names{"a file", "b file", "c folder", "d link"} : Names{"a file", "b file", "c folder"})));
    int calls = 0;
    CHECK_EQ(kindOf(p.files->visit(p.root, [&](const std::string&, Type) { return ++calls < 2; })), ErrorKind::None);
    CHECK_EQ(calls, 2);
    seen.clear();
    CHECK_EQ(kindOf(p.files->visit(p.at("c"), note)), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->visit(p.at("none"), note)), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->visit(p.at("a"), note)), ErrorKind::Failed);
    CHECK(seen.empty());
}

TEST(roomOnTheDisk) {
    const Place p("room");
    std::string noise(100'000, ' ');                               // so that no disk can pack it
    std::uint32_t x = 1;
    for (char& c : noise) { x = x * 1664525 + 1013904223; c = static_cast<char>(x >> 24); }
    CHECK_EQ(p.put("a", noise, {.flush = true}), ErrorKind::None);
    const auto a = p.files->stat(p.at("a")), folder = p.files->stat(p.root);
    CHECK(a && a.value().allocated >= noise.size() && a.value().allocated < 10 * noise.size());
    CHECK(folder && folder.value().allocated == 0);
    const auto l = p.files->list(p.root);
    CHECK(a && l && l.value().size() == 1 && l.value()[0].info.allocated == a.value().allocated);
}

TEST(programs) {
    const Place p("programs");
    p.files->makeFolder(p.at("folder.exe"), true);
    CHECK(!p.files->isExecutable(p.at("folder.exe")));
    CHECK(!p.files->isExecutable(p.at("none.exe")));
}

TEST(folders) {
    const Place p("folders");
    CHECK_EQ(kindOf(p.files->makeFolder(p.at("a"), false)), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->makeFolder(p.at("a"), false)), ErrorKind::Exists);
    CHECK_EQ(kindOf(p.files->makeFolder(p.at("a"), true)), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->makeFolder(p.at("b/c"), false)), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->makeFolder(p.at("b/c/d"), true)), ErrorKind::None);
    p.put("f", "x");
    CHECK_EQ(kindOf(p.files->makeFolder(p.at("f"), true)), ErrorKind::Exists);
    CHECK_EQ(kindOf(p.files->remove(p.at("b"))), ErrorKind::Failed);
    CHECK(p.has("b/c/d"));
    CHECK_EQ(kindOf(p.files->remove(p.at("a"))), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->remove(p.at("f"))), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->remove(p.at("f"))), ErrorKind::NotFound);
    p.put("b/c/x", "x");
    CHECK_EQ(kindOf(p.files->removeTree(p.at("b"))), ErrorKind::None);
    CHECK(p.names().empty());
    CHECK_EQ(kindOf(p.files->removeTree(p.at("b"))), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->removeTree(jl::path::root(p.root))), ErrorKind::Denied);
}

TEST(renames) {
    const Place p("rename");
    const auto move = [&](const char* a, const char* b, bool replace) { return kindOf(p.files->rename(p.at(a), p.at(b), replace)); };
    p.put("a", "A");
    p.put("b", "B");
    CHECK_EQ(move("a", "b", false), ErrorKind::Exists);
    CHECK_EQ(p.text("b"), "B");
    CHECK_EQ(move("a", "b", true), ErrorKind::None);
    CHECK_EQ(p.text("b"), "A");
    CHECK(!p.has("a"));
    CHECK_EQ(move("a", "c", true), ErrorKind::NotFound);
    CHECK_EQ(move("b", "no/c", true), ErrorKind::NotFound);
    CHECK_EQ(move("b", "b", false), ErrorKind::None);
    CHECK_EQ(move("b", "B", false), ErrorKind::None);              // the case alone
    if (changesCase) CHECK((p.names() == Names{"B"}));
    p.files->makeFolder(p.at("case/in"), true);
    CHECK_EQ(move("case", "Case", false), ErrorKind::None);
    CHECK_EQ(move("Case/in", "Case/In", false), ErrorKind::None);
    if (changesCase) CHECK((p.names() == Names{"B", "Case"} && p.names("Case") == Names{"In"}));
    p.files->makeFolder(p.at("d/e"), true);
    p.files->makeFolder(p.at("empty"), true);
    CHECK_EQ(move("B", "empty", true), ErrorKind::Failed);
    CHECK_EQ(move("d", "B", true), ErrorKind::Failed);
    CHECK_EQ(move("empty", "d", true), ErrorKind::Exists);
    CHECK_EQ(move("d", "d/e/f", true), ErrorKind::Failed);
    CHECK_EQ(move("d", "empty", true), ErrorKind::None);
    CHECK(p.has("empty/e") && !p.has("d"));
}

TEST(replacesReadOnlyFiles) {
    const Place p("readonly");
    p.put("old", "old");
    p.put("new", "new");
    makeReadOnly(p.at("old"));
    CHECK_EQ(kindOf(p.files->rename(p.at("new"), p.at("old"), true)), ErrorKind::Denied);
    CHECK_EQ(p.text("old"), "old");
    CHECK_EQ(p.text("new"), "new");
    CHECK_EQ(kindOf(p.files->replaceFile(p.at("none"), p.at("old"))), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->replaceFile(p.at("new"), p.at("old"))), ErrorKind::None);
    CHECK_EQ(p.text("old"), "new");
    CHECK(!p.has("new"));
    const auto now = p.files->stat(p.at("old"));
    CHECK(now && !now.value().readOnly);
    p.put("a", "a");
    makeReadOnly(p.at("a"));
    CHECK_EQ(kindOf(p.files->replaceFile(p.at("a"), p.at("old"))), ErrorKind::None);
    const auto kept = p.files->stat(p.at("old"));
    CHECK(kept && kept.value().readOnly);
    CHECK_EQ(kindOf(p.files->replaceFile(p.at("old"), p.at("first"))), ErrorKind::None);   // nothing there yet
    p.files->makeFolder(p.at("folder"), true);
    CHECK_EQ(kindOf(p.files->replaceFile(p.at("first"), p.at("folder"))), ErrorKind::Failed);
    CHECK_EQ(p.text("first"), "a");
}

TEST(copies) {
    const Place p("copy");
    p.put("a", "A");
    const jl::WallTime then = jl::fromUtc({{2014, 3, 5}, 6, 7, 8});
    p.files->setModified(p.at("a"), then);
    CHECK_EQ(kindOf(p.files->copy(p.at("a"), p.at("b"))), ErrorKind::None);
    CHECK_EQ(p.text("b"), "A");
    const auto b = p.files->stat(p.at("b"));
    CHECK(b && b.value().modified == then);
    CHECK_EQ(kindOf(p.files->copy(p.at("a"), p.at("b"))), ErrorKind::Exists);
    CHECK_EQ(kindOf(p.files->copy(p.at("none"), p.at("c"))), ErrorKind::NotFound);
    CHECK_EQ(kindOf(p.files->copy(p.at("a"), p.at("no/c"))), ErrorKind::NotFound);
    p.files->makeFolder(p.at("d/e"), true);
    p.put("d/e/f", "F");
    CHECK_EQ(kindOf(p.files->copy(p.at("d"), p.at("g"))), ErrorKind::None);
    CHECK_EQ(p.text("g/e/f"), "F");
    CHECK_EQ(p.text("d/e/f"), "F");
    CHECK_EQ(kindOf(p.files->copy(p.at("d"), p.at("d/e/x"))), ErrorKind::Failed);
    CHECK((p.names("d/e") == Names{"f"}));
}

TEST(links) {
    const Place p("links");
    p.files->makeFolder(p.at("folder"), true);
    p.put("folder/inside", "kept");
    p.put("file", "1");
    if (!makeLink(p.at("toFolder"), p.at("folder"))) { std::printf("no links here: not checked\n"); return; }
    const auto link = p.files->stat(p.at("toFolder"), false), target = p.files->stat(p.at("toFolder"));
    CHECK(link && link.value().type == Type::Link);
    CHECK(target && target.value().type == Type::Folder);
    const auto named = p.files->linkTarget(p.at("toFolder"));
    CHECK(named && named.value() == p.at("folder"));
    CHECK_EQ(kindOf(p.files->linkTarget(p.at("file"))), ErrorKind::Failed);
    CHECK_EQ(kindOf(p.files->linkTarget(p.at("none"))), ErrorKind::NotFound);
    CHECK((p.names("toFolder") == Names{"inside"}));
    const auto l = p.files->list(p.root);
    if (l) for (const auto& e : l.value()) CHECK((e.info.type == Type::Link) == (e.name == "toFolder"));
    // By either path it is one file.
    const auto a = p.files->stat(p.at("folder/inside")), b = p.files->stat(p.at("toFolder/inside"));
    CHECK(a && b && a.value().id == b.value().id && a.value().volume == b.value().volume);
    const auto real = p.files->realPath(p.at("toFolder/inside")), plain = p.files->realPath(p.at("folder/inside"));
    CHECK(real && plain && real.value() == plain.value());

    // Deleting never goes through the link.
    CHECK_EQ(kindOf(p.files->remove(p.at("toFolder"))), ErrorKind::None);
    CHECK_EQ(p.text("folder/inside"), "kept");
    p.files->makeFolder(p.at("tree/sub"), true);
    CHECK(makeLink(p.at("tree/sub/link"), p.at("folder")));
    CHECK(makeLink(p.at("alone"), p.at("folder")));
    CHECK_EQ(kindOf(p.files->removeTree(p.at("tree"))), ErrorKind::None);
    CHECK_EQ(kindOf(p.files->removeTree(p.at("alone"))), ErrorKind::None);
    CHECK_EQ(p.text("folder/inside"), "kept");

    if (!makeLink(p.at("toFile"), p.at("file"))) { std::printf("no links to files here: not checked\n"); return; }
    for (const bool atomic : {true, false}) {
        CHECK_EQ(p.put("toFile", atomic ? "2" : "3", {.atomic = atomic}), ErrorKind::None);
        CHECK_EQ(p.text("file"), atomic ? "2" : "3");
        const auto still = p.files->stat(p.at("toFile"), false);
        CHECK(still && still.value().type == Type::Link);
    }
}

namespace {
// Called by the tests of the real ones: a fake stops the test.
[[maybe_unused]] void checkBadPaths() {
    const Place p("bad");
    for (const std::string& bad : {std::string("relative"), std::string(""), std::string("./x"), p.at("a") + std::string("\0b", 2)}) {
        CHECK_EQ(kindOf(p.files->read(bad)), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->write(bad, {})), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->stat(bad)), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->list(bad)), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->removeTree(bad)), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->makeFolder(bad, true)), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->rename(bad, p.at("x"), true)), ErrorKind::Malformed);
        CHECK_EQ(kindOf(p.files->copy(p.root, bad)), ErrorKind::Malformed);
    }
}
}
