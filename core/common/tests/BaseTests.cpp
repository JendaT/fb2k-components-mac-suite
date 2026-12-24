#include "common/tests/Check.h"

using namespace jl;

TEST(resultHoldsAValue) {
    Result<std::string> r = std::string("text");
    CHECK(r);
    CHECK_EQ(r.value(), "text");
    r.value() += "s";
    CHECK_EQ(std::as_const(r).value(), "texts");
}

TEST(resultHoldsAnError) {
    const Result<std::string> r = Error{ErrorKind::NotFound, 2, "no such file"};
    CHECK(!r);
    CHECK_EQ(r.error().kind, ErrorKind::NotFound);
    CHECK_EQ(r.error().code, 2);
    CHECK_EQ(r.error().message, "no such file");
}

TEST(resultOfZeroIsAValue) {
    const Result<int> r = 0;
    CHECK(r);
    CHECK_EQ(r.value(), 0);
}

TEST(statusSuccess) {
    CHECK(Status(std::monostate{}));
    CHECK(!Status(Error{ErrorKind::Cancelled}));
}

TEST(resultMovesItsValue) {
    Result<std::unique_ptr<int>> r = std::make_unique<int>(7);
    const std::unique_ptr<int> taken = std::move(r.value());
    CHECK_EQ(*taken, 7);
    CHECK(r.value() == nullptr);
}
