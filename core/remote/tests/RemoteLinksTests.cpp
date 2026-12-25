#include "common/tests/Check.h"
#include "remote/RemoteLinks.h"

using namespace jl::remote;
using Reach = NetworkInterface::Reach;

namespace {

std::string links(const std::vector<NetworkInterface>& interfaces) {
    std::string out;
    for (const std::string& link : buildLinks(interfaces, 8890, "abc-_1")) out += link + "\n";
    return out;
}

} // namespace

TEST(form) {
    CHECK_EQ(links({{"192.168.1.5", Reach::Preferred, true}}), "http://192.168.1.5:8890/#k=abc-_1\n");
    CHECK_EQ(links({}), "");
}

TEST(preferredFirst) {
    CHECK_EQ(links({{"10.0.0.7", Reach::Normal, true},
                    {"192.168.1.5", Reach::Preferred, true},
                    {"172.16.0.2", Reach::Normal, true},
                    {"192.168.2.5", Reach::Preferred, true}}),
             "http://192.168.1.5:8890/#k=abc-_1\nhttp://192.168.2.5:8890/#k=abc-_1\n"
             "http://10.0.0.7:8890/#k=abc-_1\nhttp://172.16.0.2:8890/#k=abc-_1\n");
}

TEST(leftOut) {
    CHECK_EQ(links({{"192.168.1.5", Reach::Preferred, false}}), "");          // Down
    CHECK_EQ(links({{"127.0.0.1", Reach::Normal, true, true}}), "");
    CHECK_EQ(links({{"192.168.64.1", Reach::Unreachable, true}}), "");
    CHECK_EQ(links({{"169.254.10.20", Reach::Preferred, true}}), "");
    CHECK_EQ(links({{"203.0.113.9", Reach::Preferred, true}}), "");
    CHECK_EQ(links({{"", Reach::Preferred, true}}), "");
}

TEST(eachOnce) {
    // The first one of an address decides its place.
    CHECK_EQ(links({{"10.0.0.7", Reach::Normal, true},
                    {"192.168.1.5", Reach::Preferred, true},
                    {"10.0.0.7", Reach::Preferred, true},
                    {"192.168.1.5", Reach::Normal, true}}),
             "http://192.168.1.5:8890/#k=abc-_1\nhttp://10.0.0.7:8890/#k=abc-_1\n");
}
