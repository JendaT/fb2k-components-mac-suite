//
//  FakeDisk.h
//  foo_plorg
//
//  PlorgDisk on MemoryFiles. Each call here is one call or more there, so
//  MemoryFiles::failCall() reaches every step. `done` lists what was flushed and
//  replaced, in that order.
//

#pragma once

#include "common/tests/Fakes.h"
#include "plorg/PlorgDisk.h"

#include <functional>
#include <memory>
#include <string>
#include <utility>
#include <vector>

namespace plorg_tests {

class FakeDisk final : public jl::plorg::PlorgDisk {
public:
    explicit FakeDisk(jl::MemoryFiles &files) : _files(files) {}

    std::string stamp(const std::string &path) override {
        const jl::Result<jl::FileInfo> info = _files.stat(path);
        return info ? stampOf(info.value()) : std::string();
    }

    jl::Result<std::unique_ptr<NewFile>> create(const std::string &path, const std::string &permissionsOf) override {
        const jl::Result<jl::FileInfo> like = _files.stat(permissionsOf);
        if (!like) return like.error();
        jl::WriteOptions options;
        options.atomic = false;
        options.createNew = true;
        options.privateToUser = true;
        const jl::Status made = _files.write(path, {}, options);
        if (!made) return made.error();
        return std::unique_ptr<NewFile>(new Made(_files, path, like.value().readOnly));
    }

    jl::Status replace(const std::string &from, const std::string &to) override {
        if (before) before("replace " + to);
        const jl::Status renamed = _files.replaceFile(from, to);
        if (renamed) done.push_back("replace " + to);
        return renamed;
    }

    jl::Status flush(const std::string &path) override {
        if (before) before("flush " + path);
        const jl::Result<jl::FileInfo> info = _files.stat(path);
        if (!info) return info.error();
        done.push_back("flush " + path);
        return std::monostate{};
    }

    std::vector<std::string> done;
    std::function<void(const std::string &step)> before;  // what `done` will list

private:
    class Made final : public NewFile {
    public:
        Made(jl::MemoryFiles &files, std::string path, bool readOnly)
            : _files(files), _path(std::move(path)), _readOnly(readOnly) {}
        jl::Result<std::string> write(jl::ByteView data) override {
            const jl::Status written = _files.write(_path, data);
            if (!written) return written.error();
            _files.setInfo(_path, [this](jl::FileInfo &i) { i.readOnly = _readOnly; });
            const jl::Result<jl::FileInfo> info = _files.stat(_path);
            if (!info) return info.error();
            return stampOf(info.value());
        }

    private:
        jl::MemoryFiles &_files;
        const std::string _path;
        const bool _readOnly;
    };

    static std::string stampOf(const jl::FileInfo &i) {
        return std::to_string(i.volume) + ":" + std::to_string(i.id) + ":" + std::to_string(i.size) + ":" +
               std::to_string(i.modified.time_since_epoch().count()) + ":0";
    }

    jl::MemoryFiles &_files;
};

} // namespace plorg_tests
