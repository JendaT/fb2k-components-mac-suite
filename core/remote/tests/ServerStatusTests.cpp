#include "common/tests/Check.h"
#include "remote/ServerStatus.h"

using namespace jl::remote;
using Kind = ListenerEvent::Kind;

TEST(texts) {
    CHECK_EQ(ServerStatus::off().text, "Off");
    CHECK_EQ(ServerStatus::starting(8890).text, "Starting on port 8890\xE2\x80\xA6");
    CHECK_EQ(ServerStatus::notOpened(8890).text, "Could not open port 8890");
    CHECK_EQ(ServerStatus::after({Kind::Ready}, 8890).text, "Listening on port 8890");
    CHECK_EQ(ServerStatus::after({Kind::Waiting}, 8890).text, "Waiting for the network\xE2\x80\xA6");
    CHECK_EQ(ServerStatus::after({Kind::Failed, true, "Address already in use"}, 8890).text, "Port 8890 is in use by another app");
    CHECK_EQ(ServerStatus::after({Kind::Failed, false, "Permission denied"}, 1024).text,
             "Could not listen on port 1024 (Permission denied)");
}

TEST(listening) {
    CHECK(ServerStatus::after({Kind::Ready}, 1).listening);
    CHECK(!ServerStatus::off().listening);
    CHECK(!ServerStatus::starting(1).listening);
    CHECK(!ServerStatus::notOpened(1).listening);
    CHECK(!ServerStatus::after({Kind::Waiting}, 1).listening);
    CHECK(!ServerStatus::after({Kind::Failed}, 1).listening);
}
