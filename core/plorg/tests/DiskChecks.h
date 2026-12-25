//
//  DiskChecks.h
//  foo_plorg
//
//  What every PlorgDisk has to do, whatever the platform. Each one's test runs
//  this in an empty folder; it returns what went wrong.
//

#pragma once

#include "plorg/TraktorCollectionFile.h"

#include <functional>
#include <string>
#include <vector>

namespace plorg_tests {

inline std::vector<std::string> diskProblems(jl::Files &files, jl::plorg::PlorgDisk &disk, const std::string &folder,
                                             const std::function<void(const std::string &)> &markReadOnly,
                                             jl::path::Style style = jl::path::kNative) {
    std::vector<std::string> problems;
    auto check = [&](bool ok, const std::string &what) { if (!ok) problems.push_back(what); };
    auto at = [&](const char *name) { return jl::path::join(folder, name, style); };
    auto bytes = [](const std::string &s) { return jl::ByteView((const uint8_t *)s.data(), s.size()); };
    auto text = [&](const std::string &path) {
        const jl::Result<jl::Bytes> read = files.read(path);
        return read ? std::string(read.value().begin(), read.value().end()) : std::string("(none)");
    };
    auto readOnly = [&](const std::string &path) {
        const jl::Result<jl::FileInfo> info = files.stat(path);
        return info && info.value().readOnly;
    };

    const std::string a = at("a"), b = at("b");
    check(disk.stamp(a).empty(), "no stamp without a file");
    check(!disk.flush(a), "flush of a missing file fails");
    check(static_cast<bool>(files.write(a, bytes("a"))) && static_cast<bool>(files.write(b, bytes("b"))), "test files written");
    const auto taken = disk.create(b, a);
    check(!taken && taken.error().kind == jl::ErrorKind::Exists, "create refuses a name that is taken");
    check(text(b) == "b", "and leaves that file alone");
    markReadOnly(a);
    markReadOnly(b);
    check(readOnly(a) && readOnly(b), "test files are read-only");
    check(static_cast<bool>(disk.flush(a)), "flush of a read-only file");
    check(static_cast<bool>(disk.flush(folder)), "flush of a folder");
    const std::string stamp = disk.stamp(a);
    check(static_cast<bool>(disk.replace(a, b)), "a read-only file replaces another");
    check(text(b) == "a" && !files.stat(a), "it has the new name");
    check(!stamp.empty() && disk.stamp(b) == stamp, "and still its stamp");

    // A read-only collection, often enough that both backups are read-only too.
    const std::string path = at("collection.nml"), backups = at("backups");
    const std::string bak = jl::path::join(backups, "collection.nml.bak", style);
    std::string before = "<NML>0</NML>";
    check(static_cast<bool>(files.write(path, bytes(before))), "collection written");
    markReadOnly(path);
    for (int i = 1; i <= 4; i++) {
        const std::string now = "<NML>" + std::to_string(i) + "</NML>";
        jl::plorg::SwapRequest request;
        request.path = path;
        request.backupDir = backups;
        request.expectedStamp = disk.stamp(path);
        request.bytes = jl::plorg::NmlBytes::fromString(now);
        request.traktorRunning = [] { return false; };
        request.now = [i] { return int64_t{1800000000} + i * 2 * 24 * 60 * 60; };
        request.freeBytes = [] { return uint64_t{1000000}; };
        request.style = style;
        const std::string step = "swap " + std::to_string(i) + " of a read-only collection: ";
        std::string written, err;
        check(jl::plorg::swapCollection(files, disk, request, written, err), step + err);
        check(text(path) == now && readOnly(path), step + "the new one, read-only");
        check(!written.empty() && written == disk.stamp(path), step + "its stamp");
        check(text(bak) == before, step + "the backup");
        before = now;
    }
    check(text(bak + "2") == "<NML>2</NML>", "the older backup");
    return problems;
}

} // namespace plorg_tests
