//
//  ArtFakes.h
//  foo_simplaylist_mac
//
//  A host, pictures and folders for the tests of the art fetch and the art cache. An image file is "img:<name>", one that
//  opens and doesn't render "cut:<name>", one that renders and doesn't encode "raw:<name>", and one of too many pixels
//  "vast:<name>".
//

#pragma once

#include "SlashFiles.h"
#include "simplaylist/ArtHost.h"
#include "simplaylist/QuitGate.h"

#include <algorithm>
#include <functional>
#include <map>
#include <memory>
#include <string>
#include <vector>

namespace art_fakes {

using namespace jl::simplaylist;
using namespace jl::simplaylist::art;

inline jl::SharedBytes sharedBytes(std::string_view text) { return std::make_shared<const jl::Bytes>(text.begin(), text.end()); }
inline std::string textOf(const jl::SharedBytes &bytes) { return bytes ? std::string(bytes->begin(), bytes->end()) : "(none)"; }

struct FakePicture final : ArtPicture {
    std::string name;
    int pixels;
    size_t size;
    FakePicture(std::string n, int p, size_t s) : name(std::move(n)), pixels(p), size(s) {}
    size_t bytes() const override { return size; }
};
inline std::string nameOf(const ArtPicturePtr &picture) {
    if (!picture) return "(none)";
    const auto &fake = static_cast<const FakePicture &>(*picture);
    return fake.name + "@" + std::to_string(fake.pixels);
}

struct FakePictures final : ArtPictures {
    int opened = 0;
    size_t size = 100;
    static bool isOf(const std::string &text, const char *kind) { return text.starts_with(kind); }

    ArtPicturePtr open(const jl::SharedBytes &file, bool &tooLarge) override {
        opened++;
        const std::string text = textOf(file);
        tooLarge = isOf(text, "vast:");
        return isOf(text, "img:") || isOf(text, "cut:") || isOf(text, "raw:") ? std::make_shared<FakePicture>(text, 0, size) : nullptr;
    }
    ArtPicturePtr forStore(const ArtPicture &source) override {
        const std::string &name = static_cast<const FakePicture &>(source).name;
        return isOf(name, "cut:") ? nullptr : std::make_shared<FakePicture>(name, 512, size);
    }
    std::optional<Encoded> encode(const ArtPicture &sized) override {
        const std::string &name = static_cast<const FakePicture &>(sized).name;
        if (isOf(name, "raw:")) return std::nullopt;
        return Encoded{sharedBytes(name), ArtKind::Jpeg};
    }
    ArtPicturePtr decode(const jl::SharedBytes &stored, int pixels) override {
        const std::string text = textOf(stored);
        return isOf(text, "img:") ? std::make_shared<FakePicture>(text, pixels, size) : nullptr;
    }
};

struct FakeFolders final : ArtFolders {
    std::shared_ptr<jl::Files> files;
    explicit FakeFolders(std::shared_ptr<jl::Files> f) : files(std::move(f)) {}
    std::optional<std::string> resolve(const std::string &folder) override {
        const auto info = files->stat(folder);
        if (!info || info.value().type != jl::FileInfo::Type::Folder) return std::nullopt;
        return folder;
    }
    std::optional<File> file(const std::string &folder, const std::string &name) override {
        if (name.starts_with("bad")) return std::nullopt;
        return File{folder + "/" + name, "<" + name + ">"};
    }
};

struct Lines final : jl::Log {
    std::vector<std::string> lines;
    void line(std::string_view text) override { lines.emplace_back(text); }
};

// The host as a table of tracks by path, with what's alive in it.
struct FakeHost {
    struct Entry {
        ArtHostAnswer answer{ArtAnswer::NotFound, nullptr};
        ArtTrack::Tags tags;
        bool reachable = true;
        bool noPath = false;
        std::function<void(ArtTrack &)> during;  // In the host's call.
    };
    std::map<std::string, Entry> tracks;
    std::vector<std::string> asked;
    std::vector<std::string> aborted;
    int alive = 0;

    Entry &image(const std::string &path, std::string_view file) {
        Entry &entry = tracks[path];
        entry.answer = {ArtAnswer::Image, sharedBytes(file)};
        return entry;
    }
    Entry &none(const std::string &path) {
        Entry &entry = tracks[path];
        entry.answer = {ArtAnswer::NotFound, nullptr};
        return entry;
    }
    int count(const std::string &path) const { return static_cast<int>(std::count(asked.begin(), asked.end(), path)); }
};

struct FakeTrack final : ArtTrack {
    FakeHost &host;
    const std::string name;
    bool aborting = false;
    FakeTrack(FakeHost &h, std::string n) : host(h), name(std::move(n)) { host.alive++; }
    ~FakeTrack() override { host.alive--; }

    std::optional<std::string> path() override { return host.tracks[name].noPath ? std::nullopt : std::optional(name); }
    Tags tags() override { return host.tracks[name].tags; }
    ArtHostAnswer askManager() override {
        host.asked.push_back(name);
        const FakeHost::Entry entry = host.tracks[name];
        if (entry.during) entry.during(*this);
        return entry.answer;
    }
    bool isReachable() override { return host.tracks[name].reachable; }
    bool isAborting() const override { return aborting; }
    void abort() override {
        aborting = true;
        host.aborted.push_back(name);
    }
};

struct FakeJob final : ArtJob {
    FakeHost &host;
    const std::string name;
    FakeJob(FakeHost &h, std::string n) : host(h), name(std::move(n)) {}
    std::unique_ptr<ArtTrack> track() const override { return std::make_unique<FakeTrack>(host, name); }
};

struct FakeChange final : ArtChange {
    FakeHost &host;
    const std::vector<std::string> names;
    FakeChange(FakeHost &h, std::vector<std::string> n) : host(h), names(std::move(n)) {}
    size_t count() const override { return names.size(); }
    std::optional<std::string> cover(size_t i) const override {
        return names[i].empty() ? std::nullopt : std::optional(artStoreKey(names[i].c_str(), 0));
    }
    std::unique_ptr<ArtTrack> track(size_t i) const override { return std::make_unique<FakeTrack>(host, names[i]); }
};

}  // namespace art_fakes
