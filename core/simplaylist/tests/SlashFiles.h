//
//  SlashFiles.h
//  foo_simplaylist_mac
//
//  MemoryFiles for code that joins paths the platform's own way: it takes only "/", and on Windows a join writes "\".
//

#pragma once

#include "common/Path.h"
#include "common/tests/Fakes.h"

#include <algorithm>
#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

struct SlashFiles final : jl::Files {
    using Text = const std::string &;
    jl::MemoryFiles disk;

    explicit SlashFiles(std::shared_ptr<const jl::Clock> clock = nullptr) : disk(std::move(clock)) {}

    static std::string at(std::string path) {
        if (jl::path::kNative == jl::path::Style::Windows) std::replace(path.begin(), path.end(), '\\', '/');
        return path;
    }

    void addFile(Text path, std::string_view text) { disk.addFile(at(path), text); }
    void addFolder(Text path) { disk.addFolder(at(path)); }
    void addLink(Text path, Text target) { disk.addLink(at(path), at(target)); }
    void setInfo(Text path, const std::function<void(jl::FileInfo &)> &change) { disk.setInfo(at(path), change); }
    void failCall(int n) { disk.failCall(n); }
    void setFreeSpace(uint64_t bytes) { disk.setFreeSpace(bytes); }
    int calls() const { return disk.calls(); }
    std::optional<std::string> textAt(Text path) const { return disk.textAt(at(path)); }
    bool exists(Text path) const { return disk.exists(at(path)); }
    std::vector<std::string> paths() const { return disk.paths(); }

    jl::Result<jl::Bytes> read(Text path, uint64_t maxBytes = UINT64_MAX) override { return disk.read(at(path), maxBytes); }
    jl::Result<jl::Bytes> readRange(Text path, uint64_t offset, size_t length) override { return disk.readRange(at(path), offset, length); }
    jl::Status write(Text path, jl::ByteView data, const jl::WriteOptions &options = {}) override { return disk.write(at(path), data, options); }
    jl::Status append(Text path, jl::ByteView data) override { return disk.append(at(path), data); }
    jl::Status writeAt(Text path, uint64_t offset, jl::ByteView data) override { return disk.writeAt(at(path), offset, data); }
    jl::Result<jl::FileInfo> stat(Text path, bool followLink = true) override { return disk.stat(at(path), followLink); }
    jl::Result<std::string> linkTarget(Text path) override { return disk.linkTarget(at(path)); }
    jl::Result<std::vector<jl::FolderEntry>> list(Text folder) override { return disk.list(at(folder)); }
    jl::Status makeFolder(Text path, bool parents, bool privateToUser = false) override {
        return disk.makeFolder(at(path), parents, privateToUser);
    }
    jl::Status rename(Text from, Text to, bool replace) override { return disk.rename(at(from), at(to), replace); }
    jl::Status copy(Text from, Text to) override { return disk.copy(at(from), at(to)); }
    jl::Status remove(Text path) override { return disk.remove(at(path)); }
    jl::Status removeTree(Text path) override { return disk.removeTree(at(path)); }
    jl::Status setModified(Text path, jl::WallTime t) override { return disk.setModified(at(path), t); }
    jl::Result<uint64_t> freeSpace(Text path) override { return disk.freeSpace(at(path)); }
    jl::Result<std::string> realPath(Text path) override { return disk.realPath(at(path)); }
};
