#include "common/tests/Check.h"
#include "playback_controls/Arrangement.h"

using namespace jl;
using namespace jl::playback_controls;

namespace {
std::string document(const std::string& content) {
    return R"({"format":"jl.playback-controls.arrangement","version":1,"id":"a","name":"A","spacing":6,"margins":false,"rowGap":4,)" + content + "}";
}
std::string rowOf(const std::string& items) { return document(R"("rows":[{"left":[)" + items + "]}]"); }

// Read and written again it is the same text.
void survives(const std::string& json) {
    const Result<Arrangement> a = readArrangement(json);
    CHECK(static_cast<bool>(a));
    if (a) CHECK_EQ(writeArrangement(a.value()), json);
}
Item only(const std::string& item) {
    const Result<Arrangement> a = readArrangement(rowOf(item));
    CHECK(static_cast<bool>(a));
    return a && a.value().rows[0].zones[0].size() == 1 ? a.value().rows[0].zones[0][0] : Item();
}
ErrorKind refusal(const std::string& json) {
    const Result<Arrangement> a = readArrangement(json);
    return a ? ErrorKind::None : a.error().kind;
}
std::string repeated(const std::string& s, int n) {
    std::string out;
    for (int i = 0; i < n; i++) out += (i ? "," : "") + s;
    return out;
}
}

TEST(roundTrip) {
    survives(rowOf(R"({"type":"previous"},{"type":"play-pause","size":"large","disc":true},{"type":"next","keep":"low"})"));
    survives(document(R"("lead":[{"type":"art"}],"rows":[{"left":[{"type":"text","top":"%title%","bottom":""}],"centre":[{"type":"seek"}],)"
                      R"("right":[{"type":"volume","width":80}]},{},{"right":[{"type":"divider"}]}],"trail":[{"type":"mute","size":"extra"}])"));
    survives(rowOf(R"({"type":"jump-back","seconds":30},{"type":"space","width":20.5},{"type":"space","flexible":true},)"
                   R"({"type":"time","show":"custom","format":"%length% / \"x\""},{"type":"time"},{"type":"time","show":"remaining"})"));
    survives(rowOf(R"({"type":"selector","source":"c1bb9a42-0000-4000-8000-0123456789ab","name":"Output","symbol":"hifi","face":"both"},)"
                   R"({"type":"command","menu":"context","target":"selection","command":"c1bb9a42-0000-4000-8000-0123456789ab",)"
                   R"("sub":"00000000-0000-0000-0000-000000000000","path":"File/Open","label":"Open","symbol":"folder","face":"text"})"));
    survives(rowOf(R"({"type":"group","background":true,"items":[{"type":"random"},{"type":"order"}]},{"type":"group","items":[]})"));
    for (const char* type : {"previous", "stop", "play-pause", "next", "random", "jump-back", "jump-forward", "stop-after-current", "mute", "volume",
                             "seek", "time", "text", "art", "order", "selector", "space", "divider"}) {
        const std::string item = std::string(R"({"type":")") + type + "\"}";
        survives(rowOf(item));
        CHECK(only(item).type != ItemType::Unknown);
    }
}

TEST(whatIsRead) {
    const Result<Arrangement> read = readArrangement(document(
        R"("lead":[{"type":"art"}],"rows":[{"left":[{"type":"group","items":[{"type":"stop"}]}],"centre":[{"type":"next"}]},{"right":[{"type":"mute"}]}],"trail":[{"type":"order"}])"));
    CHECK(static_cast<bool>(read));
    if (!read) return;
    const Arrangement& a = read.value();
    CHECK_EQ(a.id, "a");
    CHECK_EQ(a.name, "A");
    CHECK_EQ(a.rows.size(), 2u);
    const Item& group = a.rows[0].zones[0][0];
    CHECK_EQ(group.type, ItemType::Group);
    CHECK_EQ(group.children[0].type, ItemType::Stop);
    const ItemId ids[] = {a.lead[0].id, group.id, group.children[0].id, a.rows[0].zones[1][0].id, a.rows[1].zones[2][0].id, a.trail[0].id};
    for (std::size_t i = 0; i < std::size(ids); i++) CHECK_EQ(ids[i], i + 1);
}

TEST(defaults) {
    CHECK_EQ(only(R"({"type":"volume"})").width, 100.0);
    CHECK_EQ(only(R"({"type":"space"})").width, 12.0);
    CHECK_EQ(only(R"({"type":"jump-back"})").seconds, 10);
    CHECK_EQ(only(R"({"type":"time"})").show, TimeShown::ElapsedTotal);
    CHECK_EQ(only(R"({"type":"selector"})").face, Face::Text);
    CHECK_EQ(only(R"({"type":"command"})").face, Face::Icon);
    CHECK(!only(R"({"type":"text","top":"x"})").bottom);
    CHECK_EQ(only(R"({"type":"stop"})").size, ItemSize::Medium);
    const std::pair<const char*, Keep> keeps[] = {
        {"play-pause", Keep::Always}, {"previous", Keep::High}, {"next", Keep::High}, {"selector", Keep::Low}, {"command", Keep::Low},
        {"art", Keep::Low}, {"stop", Keep::Normal}, {"volume", Keep::Normal}, {"text", Keep::Normal}, {"group", Keep::Normal}};
    for (const auto& [type, keep] : keeps) CHECK_EQ(only(std::string(R"({"type":")") + type + "\"}").keep, keep);
    CHECK_EQ(points(ItemSize::Small), 20.0);
    CHECK_EQ(points(ItemSize::Medium), 28.0);
    CHECK_EQ(points(ItemSize::Large), 32.0);
    CHECK_EQ(points(ItemSize::Extra), 48.0);
}

TEST(numbersAreLimited) {
    struct { const char* item; double Item::*field; double expected; } const rows[] = {
        {R"({"type":"volume","width":10})", &Item::width, 60},   {R"({"type":"volume","width":1e300})", &Item::width, 400},
        {R"({"type":"space","width":-5})", &Item::width, 2},     {R"({"type":"space","width":999})", &Item::width, 200}};
    for (const auto& r : rows) CHECK_EQ(only(r.item).*r.field, r.expected);
    CHECK_EQ(only(R"({"type":"jump-back","seconds":0})").seconds, 1);
    CHECK_EQ(only(R"({"type":"jump-forward","seconds":99999999999})").seconds, 600);
    CHECK_EQ(only(R"({"type":"jump-forward","seconds":2.6})").seconds, 3);
    const Result<Arrangement> a = readArrangement(
        R"({"format":"jl.playback-controls.arrangement","version":1,"spacing":-1,"rowGap":1000,"rows":[{}]})");
    CHECK(static_cast<bool>(a));
    if (a) CHECK_EQ(a.value().spacing, 0.0);
    if (a) CHECK_EQ(a.value().rowGap, 40.0);
}

TEST(whatIsUnknownSurvives) {
    survives(rowOf(R"({"type":"lyrics","lines":[1,{"a":null}],"size":"giant"},{"type":"stop","glow":{"x":0.1}},7,"text",{"size":"small"})"));
    survives(document(R"("rows":[{"left":[{"type":"stop"}],"tint":"red"}],"theme":{"dark":true})"));
    survives(rowOf(R"({"type":"stop","seconds":3})"));         // a field of another type
    CHECK_EQ(only(R"({"type":"lyrics"})").type, ItemType::Unknown);
    CHECK_EQ(only("7").type, ItemType::Unknown);

    // Values that can't be used: the default holds, and the text stays until the field gets another value.
    const std::string odd = R"({"type":"volume","size":"giant","keep":3,"width":"wide"})";
    survives(rowOf(odd));
    Item volume = only(odd);
    CHECK_EQ(volume.width, 100.0);
    CHECK_EQ(volume.size, ItemSize::Medium);
    volume.width = 90;
    Arrangement a;
    a.rows.resize(1);
    a.rows[0].zones[0] = {volume};
    const Result<Arrangement> again = readArrangement(writeArrangement(a));
    CHECK(static_cast<bool>(again));
    if (again) CHECK_EQ(again.value().rows[0].zones[0][0].width, 90.0);
    survives(document(R"("rows":[{"left":"x"}],"lead":5)"));
}

TEST(groupsDontNest) {
    const std::string json = R"({"type":"group","items":[{"type":"group","items":[{"type":"stop"}]},{"type":"next"}]})";
    survives(rowOf(json));
    const Item group = only(json);
    CHECK_EQ(group.children.size(), 2u);
    CHECK_EQ(group.children[0].type, ItemType::Unknown);
    CHECK_EQ(group.children[1].type, ItemType::Next);
}

TEST(limits) {
    CHECK_EQ(refusal(document(R"("rows":[{},{},{}])")), ErrorKind::None);
    CHECK_EQ(refusal(document(R"("rows":[{},{},{},{}])")), ErrorKind::TooLarge);
    CHECK_EQ(refusal(rowOf(repeated(R"({"type":"stop"})", 64))), ErrorKind::None);
    CHECK_EQ(refusal(rowOf(repeated(R"({"type":"stop"})", 65))), ErrorKind::TooLarge);
    // Blocks, groups and what is in them count too
    const std::string sixty = R"({"type":"group","items":[)" + repeated(R"({"type":"stop"})", 59) + "]}";
    CHECK_EQ(refusal(document(R"("lead":[{"type":"art"},{"type":"art"}],"rows":[{"left":[)" + sixty + R"(]}],"trail":[{"type":"x"},{"type":"x"}])")), ErrorKind::None);
    CHECK_EQ(refusal(document(R"("lead":[{"type":"art"},{"type":"art"}],"rows":[{"left":[)" + sixty + R"(]}],"trail":[{"type":"x"},{"type":"x"},{"type":"x"}])")), ErrorKind::TooLarge);
    const std::string empty = rowOf("");
    CHECK_EQ(refusal(empty + std::string(kMaxTextBytes - empty.size(), ' ')), ErrorKind::None);
    CHECK_EQ(refusal(empty + std::string(kMaxTextBytes - empty.size() + 1, ' ')), ErrorKind::TooLarge);
}

TEST(whatIsNoArrangement) {
    const std::string start = R"({"format":"jl.playback-controls.arrangement",)";
    for (const std::string& json : {std::string(), std::string("x"), std::string("[]"), std::string("{}"), start + R"("rows":[{}]})",
                                    start + R"("version":0,"rows":[{}]})", start + R"("version":"1","rows":[{}]})", start + R"("version":1})",
                                    start + R"("version":1,"rows":[]})", start + R"("version":1,"rows":{}})", start + R"("version":1,"rows":[1]})",
                                    std::string(R"({"format":"other","version":1,"rows":[{}]})"), rowOf("{").substr(0, 80), rowOf("\"\xff\"")}) {
        CHECK_EQ(refusal(json), ErrorKind::Malformed);
    }
    const Result<Arrangement> newer = readArrangement(start + R"("version":2,"rows":[{}]})");
    CHECK(!newer);
    if (!newer) CHECK_EQ(newer.error().message, "made by a newer version");
}

TEST(sameContentButForTheName) {
    const auto read = [](const std::string& json) { return readArrangement(json).value(); };
    const Arrangement a = read(rowOf(R"({"type":"stop"},{"type":"volume"})"));
    Arrangement b = a;
    b.id = "b";
    b.name = "B";
    b.rows[0].zones[0][0].id = 77;
    CHECK(sameContent(a, b));
    CHECK(sameContent(a, read(rowOf(R"({"size":"medium","type":"stop"},{"type":"volume","width":100.0,"keep":"normal"})"))));
    CHECK(!sameContent(a, read(rowOf(R"({"type":"volume"},{"type":"stop"})"))));
    CHECK(!sameContent(a, read(rowOf(R"({"type":"stop"},{"type":"volume","width":80})"))));
    CHECK(!sameContent(a, read(rowOf(R"({"type":"stop"},{"type":"volume","x":1})"))));
    b.spacing = 4;
    CHECK(!sameContent(a, b));
}
