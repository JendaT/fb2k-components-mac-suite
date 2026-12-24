#pragma once
#include "common/Base.h"
JL_BEGIN
class Database {                                                   // one connection, one thread at a time
public:
    enum class Mode { ReadWriteCreate, ReadWrite, ReadOnly };
    static Result<std::unique_ptr<Database>> open(const std::string& path, Mode mode);
    virtual ~Database() = default;
    class Statement { public: virtual ~Statement() = default;
        virtual void bind(int index, std::int64_t v) = 0; virtual void bind(int index, double v) = 0; virtual void bind(int index, std::string_view v) = 0; virtual void bind(int index, ByteView v) = 0; virtual void bindNull(int index) = 0;
        virtual Result<bool> step() = 0;                           // true: a row
        virtual void reset() = 0;
        virtual bool isNull(int column) = 0; virtual std::int64_t integer(int column) = 0; virtual double real(int column) = 0; virtual std::string text(int column) = 0; virtual Bytes blob(int column) = 0; };
    virtual Status execute(std::string_view sql) = 0;
    virtual Result<std::unique_ptr<Statement>> prepare(std::string_view sql) = 0;
    virtual std::int64_t changes() = 0;
};
JL_END
