#include "common/sqlite/Database.h"
#include <limits>
#include <sqlite3.h>

JL_BEGIN
namespace {

ErrorKind kindOf(int code) {
    switch (code & 0xff) {
        case SQLITE_BUSY:
        case SQLITE_LOCKED: return ErrorKind::Timeout;
        case SQLITE_READONLY:
        case SQLITE_PERM:
        case SQLITE_AUTH: return ErrorKind::Denied;
        case SQLITE_CORRUPT:
        case SQLITE_NOTADB: return ErrorKind::Malformed;
        case SQLITE_FULL: return ErrorKind::NoSpace;
        case SQLITE_TOOBIG: return ErrorKind::TooLarge;
        case SQLITE_INTERRUPT: return ErrorKind::Cancelled;
        default: return ErrorKind::Failed;
    }
}

// Only for a database that has to exist. Where SQLite may create one, it ends with a read-only attempt, which finds
// no file whatever the real cause was.
bool isMissing(sqlite3* db, const std::string& path) {
    if (!db || (sqlite3_errcode(db) & 0xff) != SQLITE_CANTOPEN || sqlite3_extended_errcode(db) == SQLITE_CANTOPEN_ISDIR) return false;
    // ENOENT and ERROR_FILE_NOT_FOUND are both 2; 3 is ERROR_PATH_NOT_FOUND.
    const int system = sqlite3_system_errno(db);
    if (system != 2 && system != 3) return false;
    // The Mac opens a folder for reading, so the refusal comes later, with a system error left from something else.
    sqlite3_vfs* vfs = sqlite3_vfs_find(nullptr);
    int exists = 0;
    return vfs && vfs->xAccess(vfs, path.c_str(), SQLITE_ACCESS_EXISTS, &exists) == SQLITE_OK && !exists;
}

Error lastError(sqlite3* db, int code) {
    if (!db) return {ErrorKind::Failed, code, sqlite3_errstr(code)};
    // SQLite doesn't promise to record misuse in the connection, which may then still have an older error.
    if (((sqlite3_errcode(db) ^ code) & 0xff) != 0) return {kindOf(code), code, sqlite3_errstr(code)};
    return {kindOf(code), sqlite3_extended_errcode(db), sqlite3_errmsg(db)};
}

class SqliteStatement final : public Database::Statement {
public:
    explicit SqliteStatement(sqlite3_stmt* statement) : statement_(statement) {}
    ~SqliteStatement() override { sqlite3_finalize(statement_); }
    SqliteStatement(const SqliteStatement&) = delete;
    SqliteStatement& operator=(const SqliteStatement&) = delete;

    void bind(int index, std::int64_t v) override { bound(sqlite3_bind_int64(statement_, index, v)); }
    void bind(int index, double v) override { bound(sqlite3_bind_double(statement_, index, v)); }
    // A null pointer would bind NULL, and an empty view may have one.
    void bind(int index, std::string_view v) override {
        bound(sqlite3_bind_text64(statement_, index, v.empty() ? "" : v.data(), v.size(), SQLITE_TRANSIENT, SQLITE_UTF8));
    }
    void bind(int index, ByteView v) override {
        bound(v.empty() ? sqlite3_bind_zeroblob(statement_, index, 0)
                        : sqlite3_bind_blob64(statement_, index, v.data(), v.size(), SQLITE_TRANSIENT));
    }
    void bindNull(int index) override { bound(sqlite3_bind_null(statement_, index)); }

    Result<bool> step() override {
        // First, because after the end every bind is refused until reset(), and repeating "done" would hide that.
        if (bindError_) return *bindError_;
        // SQLite itself would run the statement again or refuse, depending on how it was built.
        if (ended_) return *ended_;
        const int code = sqlite3_step(statement_);
        if (code == SQLITE_ROW) return true;
        if (code == SQLITE_DONE) return *(ended_ = Result<bool>(false));
        return *(ended_ = Result<bool>(lastError(sqlite3_db_handle(statement_), code)));
    }
    void reset() override {
        sqlite3_reset(statement_);
        sqlite3_clear_bindings(statement_);
        ended_.reset();
        bindError_.reset();
    }

    bool isNull(int column) override { return sqlite3_column_type(statement_, column) == SQLITE_NULL; }
    std::int64_t integer(int column) override { return sqlite3_column_int64(statement_, column); }
    double real(int column) override { return sqlite3_column_double(statement_, column); }
    // The length is that of the last conversion, so it has to be asked for after the value.
    std::string text(int column) override {
        const auto* data = reinterpret_cast<const char*>(sqlite3_column_text(statement_, column));
        if (!data) return {};
        return std::string(data, static_cast<std::size_t>(sqlite3_column_bytes(statement_, column)));
    }
    Bytes blob(int column) override {
        const auto* data = static_cast<const std::uint8_t*>(sqlite3_column_blob(statement_, column));
        if (!data) return {};
        return Bytes(data, data + sqlite3_column_bytes(statement_, column));
    }

private:
    void bound(int code) {
        if (code != SQLITE_OK && !bindError_) bindError_ = lastError(sqlite3_db_handle(statement_), code);
    }

    sqlite3_stmt* statement_;
    std::optional<Error> bindError_;
    std::optional<Result<bool>> ended_;
};

class SqliteDatabase final : public Database {
public:
    explicit SqliteDatabase(sqlite3* db) : db_(db) {}
    // Not sqlite3_close, which refuses while there are statements and would leave the file open for good.
    ~SqliteDatabase() override { sqlite3_close_v2(db_); }
    SqliteDatabase(const SqliteDatabase&) = delete;
    SqliteDatabase& operator=(const SqliteDatabase&) = delete;

    Status execute(std::string_view sql) override {
        const int code = sqlite3_exec(db_, std::string(sql).c_str(), nullptr, nullptr, nullptr);
        if (code != SQLITE_OK) return lastError(db_, code);
        return std::monostate{};
    }
    Result<std::unique_ptr<Statement>> prepare(std::string_view sql) override {
        if (sql.size() > static_cast<std::size_t>(std::numeric_limits<int>::max())) {
            return Error{ErrorKind::TooLarge, SQLITE_TOOBIG, "the SQL is too long"};
        }
        sqlite3_stmt* statement = nullptr;
        const int code = sqlite3_prepare_v2(db_, sql.empty() ? "" : sql.data(), static_cast<int>(sql.size()), &statement, nullptr);
        if (code != SQLITE_OK) return lastError(db_, code);
        if (!statement) return Error{ErrorKind::Failed, SQLITE_MISUSE, "no SQL statement"};
        return std::unique_ptr<Statement>(std::make_unique<SqliteStatement>(statement));
    }
    void interruptWhile(const std::atomic<bool>* stop) override {
        // Every 100 steps of SQLite's machine; nonzero interrupts.
        sqlite3_progress_handler(db_, stop ? 100 : 0, stop ? [](void* p) { return static_cast<const std::atomic<bool>*>(p)->load() ? 1 : 0; } : nullptr,
                                 const_cast<std::atomic<bool>*>(stop));
    }
    std::int64_t changes() override { return sqlite3_changes(db_); }

private:
    sqlite3* db_;
};

}

Result<std::unique_ptr<Database>> Database::open(const std::string& path, Mode mode) {
    // SQLite would open what stands before the zero byte.
    if (path.find('\0') != std::string::npos) return Error{ErrorKind::Failed, SQLITE_CANTOPEN, "a zero byte in the path"};
    int flags = SQLITE_OPEN_NOMUTEX;
    switch (mode) {
        case Mode::ReadWriteCreate: flags |= SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE; break;
        case Mode::ReadWrite: flags |= SQLITE_OPEN_READWRITE; break;
        case Mode::ReadOnly: flags |= SQLITE_OPEN_READONLY; break;
    }
    sqlite3* db = nullptr;
    // The path is UTF-8 on Windows too: SQLite converts it for the system.
    const int code = sqlite3_open_v2(path.c_str(), &db, flags, nullptr);
    if (code != SQLITE_OK) {
        Error error = lastError(db, code);
        if (mode != Mode::ReadWriteCreate && isMissing(db, path)) error.kind = ErrorKind::NotFound;
        sqlite3_close_v2(db);
        return error;
    }
    return std::unique_ptr<Database>(std::make_unique<SqliteDatabase>(db));
}
JL_END
