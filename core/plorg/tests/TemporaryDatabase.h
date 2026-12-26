//
//  TemporaryDatabase.h
//
//  SQLite databases for the tests, in memory or in a file that goes with its object.
//

#pragma once

#include "common/sqlite/Database.h"

#include <cstdio>
#include <cstdlib>
#include <memory>
#include <random>
#include <stdexcept>
#include <string>
#include <utility>

inline std::unique_ptr<jl::Database> databaseOf(const std::string &path, const std::string &sql) {
    auto db = jl::Database::open(path, jl::Database::Mode::ReadWriteCreate);
    const auto made = db ? db.value()->execute(sql) : jl::Status(db.error());
    if (!made) throw std::runtime_error("no test database: " + made.error().message);
    return std::move(db.value());
}
inline std::unique_ptr<jl::Database> memoryDatabase(const std::string &sql) { return databaseOf(":memory:", sql); }

struct TemporaryDatabase {
    explicit TemporaryDatabase(const std::string &sql) {
        std::random_device random;
        const char *folder = std::getenv("TMPDIR");
        if (!folder) folder = std::getenv("TEMP");
        path = std::string(folder ? folder : ".") + "/jl-plorg-" + std::to_string(random()) + std::to_string(random()) + ".db";
        databaseOf(path, "PRAGMA synchronous=OFF; PRAGMA journal_mode=MEMORY;" + sql);
    }
    ~TemporaryDatabase() { std::remove(path.c_str()); }
    TemporaryDatabase(const TemporaryDatabase &) = delete;
    TemporaryDatabase &operator=(const TemporaryDatabase &) = delete;

    std::string path;
};
