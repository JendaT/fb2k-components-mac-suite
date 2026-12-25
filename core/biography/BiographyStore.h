#pragma once
#include "biography/ApiConstants.h"
#include "biography/Biography.h"
#include "common/Executor.h"
#include "common/Log.h"
#include "common/sqlite/Database.h"
JL_COMPONENT_BEGIN(biography)
// The biographies that are kept, in the database of version 1.1.0: its file, columns and times mustn't change. Any thread.
class BiographyStore {
public:
    // The folder has to exist. Without a database nothing is found and nothing kept.
    BiographyStore(const std::string& path, Executor& executor, std::shared_ptr<Clock> clock, std::shared_ptr<Log> log,
                   std::int64_t maxBytes = kMaxDatabaseBytes);
    ~BiographyStore();                                             // writes what is waiting and closes the file
    BiographyStore(const BiographyStore&) = delete;
    BiographyStore& operator=(const BiographyStore&) = delete;

    void keep(Biography b, const std::string& artist);             // under the name that was asked for; soon
    std::optional<Biography> find(const std::string& artist);      // waits for what was kept before. An old one is marked as stale

private:
    void open(const std::string& path);
    void write(const Biography& b, const std::string& key);
    std::optional<Biography> read(const std::string& artist);
    void limitSize();

    const std::shared_ptr<Clock> clock_;
    const std::shared_ptr<Log> log_;
    const std::int64_t maxBytes_;
    std::unique_ptr<Database> db_;                                 // on the lane only
    const std::shared_ptr<Lane> lane_;
};
JL_COMPONENT_END
