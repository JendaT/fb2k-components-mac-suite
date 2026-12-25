#pragma once
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iterator>
#include <random>
#include <string>
// The path of a database that no other run uses. Deleted at the end, which on Windows works only if it is closed.
struct TemporaryFile {
    TemporaryFile() {
        std::random_device random;
        path = folder() + "jl-biography-" + std::to_string(random()) + std::to_string(random()) + ".db";
    }
    explicit TemporaryFile(const std::string& copyOf) : TemporaryFile() {
        std::ifstream from(copyOf, std::ios::binary);
        std::ofstream(path, std::ios::binary) << from.rdbuf();
    }
    TemporaryFile(const TemporaryFile&) = delete;
    TemporaryFile& operator=(const TemporaryFile&) = delete;
    ~TemporaryFile() { for (const char* suffix : {"-journal", "-wal", "-shm", ""}) std::remove((path + suffix).c_str()); }
    std::string path;

private:
    static std::string folder() {
        for (const char* name : {"TMPDIR", "TEMP"}) if (const char* found = std::getenv(name)) return std::string(found) + "/";
        return {};
    }
};
