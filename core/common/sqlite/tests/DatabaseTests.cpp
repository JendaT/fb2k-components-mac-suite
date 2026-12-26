#define _CRT_SECURE_NO_WARNINGS                                    // getenv
#include "common/sqlite/Database.h"
#include "common/tests/Check.h"
#include <algorithm>
#include <atomic>
#include <cstdlib>
#include <fstream>
#include <limits>
#include <random>

using namespace jl;
using Mode = Database::Mode;

namespace {

std::string temporaryFolder() {
    for (const char* name : {"TMPDIR", "TEMP"}) {
        if (const char* folder = std::getenv(name)) return std::string(folder) + "/";
    }
    return {};
}

// A path that no other run uses. Its files are deleted at the end, which on Windows works only if they're closed.
struct TemporaryPath {
    TemporaryPath() {
        std::random_device random;
        path = temporaryFolder() + "jl-sqlite-" + std::to_string(random()) + std::to_string(random()) + ".db";
    }
    ~TemporaryPath() {
        for (const char* suffix : {"-journal", "-wal", "-shm", ""}) std::remove((path + suffix).c_str());
    }
    std::string path;
};

std::unique_ptr<Database> opened(const std::string& path, Mode mode = Mode::ReadWriteCreate) {
    auto db = Database::open(path, mode);
    if (db) return std::move(db.value());
    jl::test::report(false, __FILE__, __LINE__, "open " + path + ": " + db.error().message);
    std::abort();
}

std::unique_ptr<Database::Statement> prepared(Database& db, std::string_view sql) {
    auto statement = db.prepare(sql);
    if (statement) return std::move(statement.value());
    jl::test::report(false, __FILE__, __LINE__, "prepare " + std::string(sql) + ": " + statement.error().message);
    std::abort();
}

bool isRow(const Result<bool>& r) { return r && r.value(); }
bool isDone(const Result<bool>& r) { return r && !r.value(); }

std::int64_t scalar(Database& db, std::string_view sql) {
    const auto statement = prepared(db, sql);
    return isRow(statement->step()) ? statement->integer(0) : -1;
}

}

TEST(valuesComeBackAsBound) {
    const auto db = opened(":memory:");
    CHECK(db->execute("CREATE TABLE t(a, b, c, d, e)"));
    const auto insert = prepared(*db, "INSERT INTO t VALUES(?, ?, ?, ?, ?)");
    const std::string text = "Dvořák 日本";
    const Bytes blob = {0, 255, 1, 0};
    insert->bind(1, std::numeric_limits<std::int64_t>::min());
    insert->bind(2, 0.1);
    insert->bind(3, text);
    insert->bind(4, blob);
    insert->bindNull(5);
    CHECK(isDone(insert->step()));

    const auto select = prepared(*db, "SELECT * FROM t");
    CHECK(isRow(select->step()));
    CHECK_EQ(select->integer(0), std::numeric_limits<std::int64_t>::min());
    CHECK_EQ(select->real(1), 0.1);
    CHECK_EQ(select->text(2), text);
    CHECK(select->blob(3) == blob);
    CHECK(select->isNull(4));
    CHECK_EQ(select->text(4), "");
    CHECK(select->blob(4).empty());
    CHECK_EQ(select->integer(4), 0);
    CHECK(!select->isNull(0));
    CHECK(isDone(select->step()));
}

TEST(emptyIsNotNull) {
    const auto db = opened(":memory:");
    const auto select = prepared(*db, "SELECT typeof(?), typeof(?), ?");
    select->bind(1, std::string_view());
    select->bind(2, ByteView());
    select->bind(3, std::string_view());
    CHECK(isRow(select->step()));
    CHECK_EQ(select->text(0), "text");
    CHECK_EQ(select->text(1), "blob");
    CHECK(!select->isNull(2));
}

TEST(textKeepsZeroBytes) {
    const auto db = opened(":memory:");
    const auto select = prepared(*db, "SELECT ?");
    const std::string text("a\0b", 3);
    select->bind(1, text);
    CHECK(isRow(select->step()));
    CHECK_EQ(select->text(0), text);
}

TEST(boundValuesAreCopied) {
    const auto db = opened(":memory:");
    const auto select = prepared(*db, "SELECT ?, ?");
    {
        std::string text(100, 'x');
        Bytes blob(100, 7);
        select->bind(1, text);
        select->bind(2, blob);
        std::fill(text.begin(), text.end(), 'y');
        std::fill(blob.begin(), blob.end(), std::uint8_t{8});
    }
    CHECK(isRow(select->step()));
    CHECK_EQ(select->text(0), std::string(100, 'x'));
    CHECK(select->blob(1) == Bytes(100, 7));
}

TEST(endedStatementDoesNotRunAgain) {
    const auto db = opened(":memory:");
    CHECK(db->execute("CREATE TABLE t(a)"));
    const auto insert = prepared(*db, "INSERT INTO t VALUES(?)");
    insert->bind(1, std::int64_t{1});
    CHECK(isDone(insert->step()));
    CHECK(isDone(insert->step()));
    CHECK_EQ(scalar(*db, "SELECT COUNT(*) FROM t"), 1);
}

TEST(resetClearsParameters) {
    const auto db = opened(":memory:");
    const auto select = prepared(*db, "SELECT ?");
    select->bind(1, std::int64_t{5});
    CHECK(isRow(select->step()));
    CHECK_EQ(select->integer(0), 5);
    select->reset();
    CHECK(isRow(select->step()));
    CHECK(select->isNull(0));
}

TEST(failedBindShowsInStep) {
    const auto db = opened(":memory:");
    CHECK(db->execute("CREATE TABLE t(a)"));
    const auto insert = prepared(*db, "INSERT INTO t VALUES(?)");
    insert->bind(2, std::int64_t{1});
    insert->bind(1, std::int64_t{1});
    CHECK(!insert->step());
    CHECK(!insert->step());
    CHECK_EQ(scalar(*db, "SELECT COUNT(*) FROM t"), 0);
    insert->reset();
    insert->bind(1, std::int64_t{1});
    CHECK(isDone(insert->step()));
    insert->bind(1, std::int64_t{2});                              // without reset
    CHECK(!insert->step());
    CHECK(!insert->step());
    insert->reset();
    insert->bind(1, std::int64_t{3});
    CHECK(isDone(insert->step()));
    CHECK_EQ(scalar(*db, "SELECT SUM(a) FROM t"), 4);
}

TEST(failedStepCanBeReset) {
    const auto db = opened(":memory:");
    CHECK(db->execute("CREATE TABLE t(a PRIMARY KEY); INSERT INTO t VALUES('x')"));
    const auto insert = prepared(*db, "INSERT INTO t VALUES(?)");
    insert->bind(1, "x");
    const auto failed = insert->step();
    CHECK(!failed);
    CHECK_EQ(failed.error().kind, ErrorKind::Failed);
    CHECK(failed.error().message.find("UNIQUE") != std::string::npos);
    insert->reset();
    insert->bind(1, "y");
    CHECK(isDone(insert->step()));
}

TEST(badSqlIsAnError) {
    const auto db = opened(":memory:");
    CHECK(!db->execute("CREATE TABEL t(a)"));
    const auto missing = db->prepare("SELECT * FROM missing");
    CHECK(!missing);
    CHECK(missing.error().message.find("missing") != std::string::npos);
    CHECK(!db->prepare(""));
    CHECK(!db->prepare("-- a comment"));
    CHECK(!db->prepare(std::string_view()));
}

TEST(sqlNeedsNoZeroByte) {
    const auto db = opened(":memory:");
    const std::string_view text = "SELECT 12345";
    CHECK_EQ(scalar(*db, text.substr(0, 9)), 12);
    CHECK(db->execute(std::string_view("CREATE TABLE t(a)!!").substr(0, 17)));
    CHECK_EQ(scalar(*db, "SELECT COUNT(*) FROM t"), 0);
}

// What the components do with their caches.
TEST(cacheStatements) {
    const TemporaryPath file;
    const auto db = opened(file.path);
    CHECK(db->execute("PRAGMA journal_mode=WAL;"));
    CHECK(db->execute("PRAGMA synchronous=NORMAL;"));
    CHECK(db->execute("PRAGMA cache_size=-2000;"));
    const auto mode = prepared(*db, "PRAGMA journal_mode");
    CHECK(isRow(mode->step()));
    CHECK_EQ(mode->text(0), "wal");
    mode->reset();

    CHECK(db->execute(R"(
        CREATE TABLE IF NOT EXISTS artists (name TEXT PRIMARY KEY COLLATE NOCASE, data BLOB, used REAL);
        CREATE INDEX IF NOT EXISTS idx_used ON artists(used);
    )"));
    const auto store = prepared(*db, "INSERT OR REPLACE INTO artists VALUES (?, ?, ?)");
    CHECK(db->execute("BEGIN IMMEDIATE"));
    for (int i = 0; i < 100; ++i) {
        store->reset();
        store->bind(1, "Artist " + std::to_string(i));
        store->bind(2, Bytes(5000, static_cast<std::uint8_t>(i)));
        store->bind(3, i + 0.5);
        CHECK(isDone(store->step()));
    }
    CHECK(db->execute("COMMIT"));
    CHECK(scalar(*db, "SELECT page_count * page_size FROM pragma_page_count, pragma_page_size") > 500000);

    const auto find = prepared(*db, "SELECT data FROM artists WHERE name = ?");
    find->bind(1, "ARTIST 42");
    CHECK(isRow(find->step()));
    CHECK(find->blob(0) == Bytes(5000, 42));

    CHECK(db->execute("DELETE FROM artists WHERE name IN (SELECT name FROM artists ORDER BY used ASC LIMIT 30)"));
    CHECK_EQ(db->changes(), 30);
    CHECK(!db->execute("VACUUM"));                                 // find is still on its row
    find->reset();
    CHECK(db->execute("VACUUM"));

    CHECK(db->execute("BEGIN IMMEDIATE; DELETE FROM artists"));
    CHECK(db->execute("ROLLBACK"));
    CHECK_EQ(scalar(*db, "SELECT COUNT(*) FROM artists"), 70);
}

TEST(modes) {
    const TemporaryPath file;
    for (Mode mode : {Mode::ReadOnly, Mode::ReadWrite}) {
        const auto missing = Database::open(file.path, mode);
        CHECK(!missing);
        CHECK_EQ(missing.error().kind, ErrorKind::NotFound);
        CHECK(!missing.error().message.empty());
    }
    CHECK_EQ(Database::open(file.path + "-folder/x.db", Mode::ReadOnly).error().kind, ErrorKind::NotFound);
    CHECK_EQ(Database::open(file.path + "-folder/x.db", Mode::ReadWriteCreate).error().kind, ErrorKind::Failed);
    CHECK(opened(file.path)->execute("CREATE TABLE t(a); INSERT INTO t VALUES(7)"));
    CHECK(opened(file.path, Mode::ReadWrite)->execute("INSERT INTO t VALUES(8)"));

    const auto db = opened(file.path, Mode::ReadOnly);
    CHECK_EQ(scalar(*db, "SELECT SUM(a) FROM t"), 15);
    const Status refused = db->execute("INSERT INTO t VALUES(9)");
    CHECK(!refused);
    CHECK_EQ(refused.error().kind, ErrorKind::Denied);
}

TEST(folderIsNotMissing) {
    for (Mode mode : {Mode::ReadOnly, Mode::ReadWrite, Mode::ReadWriteCreate}) {
        const auto folder = Database::open(JL_FIXTURES, mode);
        CHECK(!folder);
        CHECK(!folder && folder.error().kind == ErrorKind::Failed);
    }
}

// The database is there; what is missing is another file.
TEST(onlyOpenGivesNotFound) {
    const TemporaryPath file;
    const Status attached = opened(":memory:")->execute("ATTACH '" + file.path + "-folder/x.db' AS other");
    CHECK(!attached);
    CHECK(!attached && attached.error().kind == ErrorKind::Failed);
}

TEST(fullDatabaseIsNoSpace) {
    const auto db = opened(":memory:");
    CHECK(db->execute("CREATE TABLE t(a); PRAGMA max_page_count=10"));
    const Status full = db->execute("INSERT INTO t VALUES(zeroblob(1000000))");
    CHECK(!full);
    CHECK(!full && full.error().kind == ErrorKind::NoSpace);
}

TEST(hugeValueIsTooLarge) {
    const auto db = opened(":memory:");
    const auto select = prepared(*db, "SELECT zeroblob(3000000000)");
    const auto huge = select->step();
    CHECK(!huge);
    CHECK(!huge && huge.error().kind == ErrorKind::TooLarge);
}

TEST(pathWithZeroByteIsRefused) {
    CHECK(!Database::open(std::string(":memory:\0x", 10), Mode::ReadWriteCreate));
}

TEST(otherFileIsMalformed) {
    const TemporaryPath file;
    std::ofstream(file.path, std::ios::binary) << std::string(4096, 'x');
    const auto db = opened(file.path);
    const Status read = db->execute("SELECT * FROM sqlite_master");
    CHECK(!read);
    CHECK_EQ(read.error().kind, ErrorKind::Malformed);
}

TEST(lockedDatabaseTimesOut) {
    const TemporaryPath file;
    const auto first = opened(file.path), second = opened(file.path);
    CHECK(second->execute("PRAGMA busy_timeout=20"));
    CHECK(first->execute("CREATE TABLE t(a); BEGIN IMMEDIATE; INSERT INTO t VALUES(1)"));
    const Status refused = second->execute("BEGIN IMMEDIATE");
    CHECK(!refused);
    CHECK_EQ(refused.error().kind, ErrorKind::Timeout);
    CHECK(first->execute("COMMIT"));
    CHECK(second->execute("BEGIN IMMEDIATE; INSERT INTO t VALUES(2); COMMIT"));
    CHECK_EQ(scalar(*first, "SELECT COUNT(*) FROM t"), 2);
}

TEST(walIsSharedByConnections) {
    const TemporaryPath file;
    const auto writer = opened(file.path);
    CHECK(writer->execute("PRAGMA journal_mode=WAL; CREATE TABLE t(a); INSERT INTO t VALUES(1)"));
    const auto reader = opened(file.path, Mode::ReadOnly);
    CHECK(writer->execute("BEGIN IMMEDIATE; INSERT INTO t VALUES(2)"));
    CHECK_EQ(scalar(*reader, "SELECT COUNT(*) FROM t"), 1);
    CHECK(writer->execute("COMMIT"));
    CHECK_EQ(scalar(*reader, "SELECT COUNT(*) FROM t"), 2);
}

TEST(statementOutlivesItsDatabase) {
    const TemporaryPath file;
    auto db = opened(file.path);
    CHECK(db->execute("CREATE TABLE t(a); INSERT INTO t VALUES(7)"));
    auto select = prepared(*db, "SELECT a FROM t");
    db.reset();
    CHECK(isRow(select->step()));
    CHECK_EQ(select->integer(0), 7);
    select.reset();
    CHECK_EQ(std::remove(file.path.c_str()), 0);                   // Windows refuses while the file is open
}

TEST(interrupted) {
    const auto db = opened(":memory:");
    CHECK(db->execute("CREATE TABLE t(a); WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 10000) INSERT INTO t SELECT i FROM n"));
    std::atomic<bool> stop{false};
    db->interruptWhile(&stop);
    CHECK(db->execute("CREATE INDEX first ON t(a)"));
    stop = true;
    const Status refused = db->execute("BEGIN; DROP INDEX first; CREATE INDEX second ON t(a); COMMIT");
    CHECK(!refused);
    CHECK(refused.error().kind == ErrorKind::Cancelled);
    db->execute("ROLLBACK");
    stop = false;
    CHECK_EQ(scalar(*db, "SELECT count(*) FROM sqlite_master WHERE name = 'first'"), 1);
    CHECK_EQ(scalar(*db, "SELECT count(*) FROM sqlite_master WHERE name = 'second'"), 0);
    stop = true;
    db->interruptWhile(nullptr);
    CHECK_EQ(scalar(*db, "SELECT count(*) FROM t"), 10000);
}

// The file was written by the Mac's library. Its name was given by git, so finding it shows that the path arrives.
TEST(opensPathBeyondAscii) {
    const auto db = opened(JL_FIXTURES "/Дорога ø 日本 𝄞/øre.db", Mode::ReadOnly);
    const auto select = prepared(*db, "SELECT title, gain, art FROM tracks ORDER BY id");
    CHECK(isRow(select->step()));
    CHECK_EQ(select->text(0), "Dvořák");
    CHECK_EQ(select->real(1), -7.25);
    CHECK(select->blob(2) == Bytes{0, 255, 16});
    CHECK(isRow(select->step()));
    CHECK(select->isNull(0));
    CHECK(isDone(select->step()));
}

// The file stays: C++ alone can't delete such a name on Windows. Every run writes the same, so several at once agree.
TEST(createsPathBeyondAscii) {
    const std::string path = temporaryFolder() + "jl-sqlite Дорога ø 日本 𝄞.db";
    {
        const auto db = opened(path);
        CHECK(db->execute("PRAGMA busy_timeout=10000"));
        CHECK(db->execute("BEGIN IMMEDIATE; DROP TABLE IF EXISTS t; CREATE TABLE t(a); INSERT INTO t VALUES(7); COMMIT"));
    }
    const auto db = opened(path, Mode::ReadOnly);
    CHECK(db->execute("PRAGMA busy_timeout=10000"));
    CHECK_EQ(scalar(*db, "SELECT a FROM t"), 7);
}
