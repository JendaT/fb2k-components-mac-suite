#pragma once
#include "common/Settings.h"
#include "common/tests/Check.h"
#include <limits>
// What every SettingsStore has to do. The keys used start with "jl.test.".
namespace {
inline jl::Bytes bytesOf(std::string_view s) { return jl::Bytes(s.begin(), s.end()); }

inline void checkSettingsStore(jl::SettingsStore& s) {
    using Presence = jl::SettingsStore::Presence;
    CHECK_EQ(s.getInt("jl.test.int", 7), 7);
    CHECK_EQ(s.getFloat("jl.test.float", 0.5), 0.5);
    CHECK(s.getBool("jl.test.bool", true));
    CHECK(!s.getBool("jl.test.bool", false));
    CHECK_EQ(s.getString("jl.test.text", "none"), "none");
    CHECK(s.getBlob("jl.test.blob").empty());
    CHECK_EQ(s.presence("jl.test.int"), Presence::Absent);

    s.setInt("jl.test.int", std::numeric_limits<std::int64_t>::min());
    CHECK_EQ(s.getInt("jl.test.int", 7), std::numeric_limits<std::int64_t>::min());
    CHECK_EQ(s.presence("jl.test.int"), Presence::Present);
    s.setInt("jl.test.int", 0);
    CHECK_EQ(s.getInt("jl.test.int", 7), 0);
    s.setFloat("jl.test.float", 1.0 / 3);
    CHECK_EQ(s.getFloat("jl.test.float", 0), 1.0 / 3);
    s.setBool("jl.test.bool", true);
    CHECK_EQ(s.getInt("jl.test.bool", 9), 1);
    CHECK(s.getBool("jl.test.bool", false));
    s.setInt("jl.test.bool", -5);
    CHECK(s.getBool("jl.test.bool", false));

    const std::string text = "Žluťoučký kůň 🎵\n\"x\"";
    s.setString("jl.test.text", text);
    CHECK_EQ(s.getString("jl.test.text", ""), text);
    s.setString("jl.test.text", "");
    CHECK_EQ(s.getString("jl.test.text", "none"), "");
    CHECK_EQ(s.presence("jl.test.text"), Presence::Present);
    s.setBlob("jl.test.blob", bytesOf(std::string_view("a\0b", 3)));
    CHECK(s.getBlob("jl.test.blob") == bytesOf(std::string_view("a\0b", 3)));
    CHECK_EQ(s.presence("jl.test.blob"), Presence::Present);
    CHECK_EQ(s.presence("jl.test.float"), Presence::Present);

    // Of another type.
    CHECK_EQ(s.getInt("jl.test.text", 3), 3);
    CHECK_EQ(s.getString("jl.test.int", "none"), "none");

    s.setInt("jl.tester", 1);
    CHECK(s.keys("jl.test.") == std::vector<std::string>{"jl.test.blob", "jl.test.bool", "jl.test.float", "jl.test.int", "jl.test.text"});
    CHECK(s.keys("jl.test.b") == std::vector<std::string>{"jl.test.blob", "jl.test.bool"});
    CHECK(s.keys("jl.test.x").empty());
    CHECK(s.keys("jl").empty());

    int runs = 0;
    s.transaction([&] { ++runs; s.setInt("jl.test.int", 5); s.erase("jl.test.blob"); });
    CHECK_EQ(runs, 1);
    CHECK_EQ(s.getInt("jl.test.int", 0), 5);
    CHECK(s.getBlob("jl.test.blob").empty());
    s.flush();
    for (const char* key : {"jl.test.int", "jl.test.float", "jl.test.bool", "jl.test.text", "jl.test.blob", "jl.tester"}) {
        s.erase(key);
        CHECK_EQ(s.presence(key), Presence::Absent);
    }
    CHECK_EQ(s.getInt("jl.test.int", 7), 7);
}
}
