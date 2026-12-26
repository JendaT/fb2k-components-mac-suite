#pragma once
#include "common/Base.h"
#include <atomic>
JL_BEGIN
class Database {                                                   // one connection, one thread at a time
public:
    enum class Mode { ReadWriteCreate, ReadWrite, ReadOnly };
    // NotFound: no such file, only from ReadWrite and ReadOnly. ReadWriteCreate gives Failed, for a missing folder too.
    static Result<std::unique_ptr<Database>> open(const std::string& path, Mode mode);
    virtual ~Database() = default;
    // Parameters count from 1, columns from 0. A statement may outlive its database, which then closes with it.
    class Statement { public: virtual ~Statement() = default;
        // Copies the value. After a step() it needs reset() first. A failure shows in every step() until reset().
        virtual void bind(int index, std::int64_t v) = 0; virtual void bind(int index, double v) = 0; virtual void bind(int index, std::string_view v) = 0; virtual void bind(int index, ByteView v) = 0; virtual void bindNull(int index) = 0;
        virtual Result<bool> step() = 0;                           // true: a row. After false or an error it gives the same again until reset()
        virtual void reset() = 0;                                  // clears the parameters too
        virtual bool isNull(int column) = 0; virtual std::int64_t integer(int column) = 0; virtual double real(int column) = 0; virtual std::string text(int column) = 0; virtual Bytes blob(int column) = 0; };
    virtual Status execute(std::string_view sql) = 0;              // any number of statements; rows are dropped
    virtual Result<std::unique_ptr<Statement>> prepare(std::string_view sql) = 0;   // the first statement in sql
    // While it is true, a statement that takes more than a moment ends with Cancelled, and what it did is undone. Set it
    // from any thread; it has to outlive the connection. Null: none.
    virtual void interruptWhile(const std::atomic<bool>* stop) = 0;
    virtual std::int64_t changes() = 0;                            // rows that the last INSERT, UPDATE or DELETE touched
};
JL_END
