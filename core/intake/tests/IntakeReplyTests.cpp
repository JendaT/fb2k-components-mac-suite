//
//  IntakeReplyTests.cpp
//  foo_jl_intake
//
//  The parsers of the CLI's replies against results recorded from them
//  (fixtures/replies): a whole reply, and that reply with each value left
//  out or replaced by one of another type (RecordedCases.h). Then the JSON
//  texts at the edge of what parseJsonValue takes, envelopes with each exit
//  code, and the output of a detached run, which has none.
//

#define _CRT_SECURE_NO_WARNINGS  // getenv
#include "intake/IntakeExecuteTracker.h"
#include "intake/tests/RecordedCases.h"
#include "intake/tests/ReplyDumps.h"
#include "intake/tests/Suite.h"

using namespace reply_dumps;

static std::string folder() { return JL_FIXTURES "/replies/"; }

static void same(const std::string &what, bool ok) {
    CHECK(ok, what.c_str());
}

static const std::vector<Reply> kReplies = {
    {"version", version},
    {"status", status},
    {"collections", collections},
    {"income", income},
    {"doctor", doctor},
    {"execute-dry-run", executeDryRun},
    {"gc-dry-run", gcDryRun},
    {"sidecar", sidecar},
    {"scan", scan},
    {"init", init},
    {"bootstrap", bootstrap},
    {"tags", tags},
    {"tag-apply", tagApply},
    {"detached", [](std::string_view text) { return envelope(parseDetachedOutput(text)); }},
    {"run-execute", runFile},
    {"run-tag-write", runFile},
    {"envelope-0", [](std::string_view text) { return envelope(parseEnvelope(text, 0)); }},
    {"envelope-1", [](std::string_view text) { return envelope(parseEnvelope(text, 1)); }},
    {"envelope-2", [](std::string_view text) { return envelope(parseEnvelope(text, 2)); }},
};

static void testReplies() {
    for (const Reply &reply : kReplies) {
        g_context = reply.name;
        const std::string path = folder() + reply.name;
        const std::string text = recorded::readFile(path + ".json");
        CHECK(!text.empty(), "its file is there");
        if (text.empty()) continue;
        recorded::compare(path + ".txt", recorded::blocks(text, reply.dump), same);
    }
}

// UTF-16 units of UTF-8 text.
static size_t units(const std::string &text) {
    size_t count = 0;
    for (const char c : text) {
        const auto byte = static_cast<unsigned char>(c);
        if (byte < 0x80 || byte >= 0xC0) count += byte >= 0xF0 ? 2 : 1;
    }
    return count;
}

// One line for each value: its place, its type, and what a reader gets.
static void value(Dump &d, const std::string &name, const Json &v) {
    if (v.isNull()) {
        d.put(name + " null", true);
    } else if (const std::string *text = v.asString()) {
        d.put(name + " text", *text);
        d.put(name + " units", units(*text));
    } else if (const std::optional<bool> flag = v.asBool()) {
        d.put(name + " bool", *flag);
    } else if (v.isNumber()) {
        long long integer = 0;
        const bool isInteger = isJsonInteger(v, &integer);
        d.put(name + " isInteger", isInteger);
        if (isInteger) d.put(name + " integer", integer);
        d.put(name + " number", *v.asDouble());
    } else if (const Json::Array *list = v.asArray()) {
        d.put(name + " array", list->size());
        if (list->size() > 8) return;
        for (size_t i = 0; i < list->size(); i++) value(d, name + "/" + std::to_string(i), (*list)[i]);
    } else {
        std::vector<Json::Member> members = *v.asObject();
        d.put(name + " object", members.size());
        std::sort(members.begin(), members.end(), [](const auto &a, const auto &b) { return a.key < b.key; });
        for (const Json::Member &m : members) value(d, name + "/" + escaped(m.key), m.value);
    }
}

static std::string nested(const char *open, const char *inside, const char *close, int depth) {
    std::string out;
    for (int i = 0; i < depth; i++) out += open;
    out += inside;
    for (int i = 0; i < depth; i++) out += close;
    return out;
}

static std::string block(const std::string &title, const Lines &lines) {
    std::string out = "# " + title + "\n";
    for (const std::string &line : lines) out += line + "\n";
    return out;
}

static void testSyntax() {
    g_context = "syntax";
    using namespace std::string_literals;
    const std::vector<std::string> texts = {
        "", " ", "null", "true", " true ", "True", "nul", "\"x\"", "'x'", "1", "{}", "[]", "[1,2]", "[1 2]",
        // Members: the first of two keys, commas, comments, text after the value
        "{\"a\":1,\"a\":2}", "{\"a\":1,\"A\":2}", "{\"\":1}", "{\"a\" : 1 }", "{a:1}", "{1:1}", "{\"a\"}", "{\"a\":}",
        "[1,]", "[,1]", "[1,,2]", "[,]", "{\"a\":1,}", "{,}", "{,\"a\":1}", "[1] x", "[1][2]", "{}{}", "1 2", "[1]\n\t\r ",
        "[1]\f", "[1]\v", "\f[1]", "[1", "{\"a\":1", "\"x", "[1}", "/* c */[1]", "[1]// c", "[1 /* c */]", "# c\n[1]",
        "{\"caf\xC3\xA9\":1,\"cafe\xCC\x81\":2}", "{\"cafe\xCC\x81\":2,\"caf\xC3\xA9\":1}",
        // Marks and bytes
        "\xEF\xBB\xBF[1]", "\xEF\xBB\xBF", " \xEF\xBB\xBF[1]", "[1]\0"s, "\0[1]"s, "[\0" "1]"s, "\"a\0b\""s, "[1]\0[2]"s,
        "\xFF\xFE[\0" "1\0]\0"s, "[\0" "1\0]\0"s, "\0[\0" "1\0]"s,
        "\"\xFF\"", "\"a\xC3\"", "\"\xC0\x80\"", "\"\xED\xA0\xBD\"", "\"\xF4\x90\x80\x80\"", "\"\xF0\x9F\x98\x80\"",
        "\"\xEF\xBF\xBE\"", "\"\xEF\xBB\xBFx\"", "[1]\xFF", "\"a\tb\"", "\"a\nb\"", "\"a\x01" "b\"", "\"a\x7F" "b\"",
        "\"cafe\xCC\x81\"", "\"\xE2\x80\xA8\"",
        // Escapes
        "\"\\\"\\\\\\/\\b\\f\\n\\r\\t\"", "\"\\a\"", "\"\\'\"", "\"\\", "\"\\u0041\"", "\"\\U0041\"", "\"\\u00e9\"",
        "\"\\u00E9\"", "\"\\u004\"", "\"\\u00g1\"", "\"\\u0000\"", "\"a\\u0000b\"", "\"\\ud83d\\ude00\"", "\"\\ud83d\"",
        "\"\\ude00\"", "\"\\ude00\\ud83d\"", "\"\\ud83dx\"", "\"\\ud83d\\n\"", "\"\\ud83d\\ud83d\\ude00\"", "\"\\ud83d\\u0041\"",
        "\"\\ufffe\"", "\"\\uffff\"", "{\"\\ud83d\":1}", "{\"\\u0061\":1,\"a\":2}", "{\"a\\u0000\":1,\"a\":2}",
        "[\"\\ud83d\", x]",
        // Numbers
        "0", "-0", "-0.0", "0.0", "1.0", "1.", ".5", "+1", "-", "--1", "01", "-01", "00", "0x10", "1e3", "1E+3", "1e-3",
        "1e", "1e+", "1.5e2", "10.00", "1_0", "1,5", "NaN", "Infinity", "-Infinity", "inf", "nan",
        "2147483647", "2147483648", "4294967296", "9007199254740993", "9223372036854775807", "9223372036854775808",
        "-9223372036854775808", "-9223372036854775809", "18446744073709551615", "18446744073709551616",
        "100000000000000000000000000000000000000000", "1e19", "1e308", "1e309", "1e400", "-1e400", "1e-400", "5e-324",
        "0.1", "0.30000000000000004", "3.141592653589793238462643383279", "123456789.123456789", "1e22", "1e23",
        "0.000001", "1234567890123456789012", "9007199254740993.0", "9223372036854775807.0", "1.7976931348623157e308",
    };
    std::string out;
    for (const std::string &text : texts) {
        // By itself and in an array: a text that is one string or number is refused.
        for (const std::string &whole : {text, "[" + text + "]"}) {
            Dump d;
            const Json v = parseJsonValue(whole);
            if (v.isNull()) d.put("", "refused");
            else value(d, "", v);
            out += block("<" + escaped(whole) + ">", d.lines);
        }
    }
    const struct {
        const char *title;
        std::string text;
    } deep[] = {{"512 arrays", nested("[", "", "]", 512)},
                {"513 arrays", nested("[", "", "]", 513)},
                {"1000 arrays", nested("[", "", "]", 1000)},
                {"512 objects", nested("{\"a\":", "1", "}", 512)},
                {"1000 objects", nested("{\"a\":", "1", "}", 1000)},
                {"100000 arrays", nested("[", "", "]", 100000)},
                {"a number of 400 digits", std::string(400, '1')},
                {"a fraction of 400 digits", "0." + std::string(400, '3')}};
    for (const auto &each : deep) {
        Dump d;
        d.put("taken", !parseJsonValue(each.text).isNull());
        out += block(each.title, d.lines);
    }
    // Two numbers are read otherwise than NSJSONSerialization read them for the record (see IntakeJson.h).
    const struct {
        std::string now, recorded;
    } known[] = {{"[100000000000000000000000000000000000000000]>\n array=1\n/0 isInteger=false\n/0 number=1e+41\n",
                  "[100000000000000000000000000000000000000000]>\n array=1\n/0 isInteger=false\n"
                  "/0 number=9.9999999999999981e+40\n"},
                 {"<[-1e400]>\n=\"refused\"\n", "<[-1e400]>\n array=1\n/0 isInteger=false\n/0 number=-inf\n"}};
    for (const auto &each : known) {
        const size_t at = out.find(each.now);
        CHECK(at != std::string::npos, "a known difference");
        if (at != std::string::npos) out.replace(at, each.now.size(), each.recorded);
    }
    recorded::compare(folder() + "json-syntax.txt", out, same);
}

static void testExitCodes() {
    g_context = "exit codes";
    const char *texts[] = {
        "", " \n", "null", "[]", "{", "{}", "\xEF\xBB\xBF{\"ok\":true,\"data\":1,\"errors\":[]}",
        " {\"ok\":true,\"data\":[],\"errors\":[]}\n", "{\"ok\":true,\"data\":null,\"errors\":[]}",
        "{\"ok\":true,\"errors\":[]}", "{\"ok\":1,\"data\":null,\"errors\":[]}",
        "{\"ok\":true,\"data\":{\"id\":\"itk_00000001\"},\"errors\":[]} warning",
        "warning\n{\"ok\":true,\"data\":null,\"errors\":[]}",
        "{\"ok\":false,\"data\":null,\"errors\":[]}", "{\"ok\":false,\"data\":[],\"errors\":[{\"code\":\"E_A\"}]}",
        "{\"ok\":true,\"data\":[],\"errors\":[{\"code\":\"E_A\",\"msg\":\"\xC3\xA9 \\ud83d\",\"path\":null}]}",
        "{\"ok\":false,\"data\":[{\"id\":\"a\"},{\"id\":2},3,{\"id\":\"b\"}],\"errors\":[{\"code\":\"E_A\",\"path\":\"\"}]}",
        "{\"ok\":false,\"data\":{},\"errors\":[{\"code\":\"E_A\"},{\"code\":\"E_B\",\"path_exists\":true,\"found\":[]}]}",
    };
    std::string out;
    for (const char *text : texts) {
        for (const int code : {0, 1, 2, 3, -1, 255}) {
            out += block("exit " + std::to_string(code) + " [" + escaped(text) + "]", envelope(parseEnvelope(text, code)));
        }
    }
    recorded::compare(folder() + "exit-codes.txt", out, same, "# exit ");
}

static void testDetached() {
    g_context = "detached";
    const char *texts[] = {
        "", " \n", "null", "[]", "{", "{}", "\xEF\xBB\xBF{\"ok\":true,\"data\":1,\"errors\":[]}",
        " {\"ok\":true,\"data\":[],\"errors\":[]}\n", "{\"ok\":true,\"data\":null,\"errors\":[]}",
        "{\"ok\":true,\"errors\":[]}", "{\"ok\":1,\"data\":null,\"errors\":[]}",
        "{\"ok\":true,\"data\":{\"id\":\"itk_00000001\"},\"errors\":[]} warning",
        "warning\n{\"ok\":true,\"data\":null,\"errors\":[]}",
        "{\"ok\":false,\"data\":null,\"errors\":[]}", "{\"ok\":false,\"data\":[],\"errors\":[{\"code\":\"E_A\"}]}",
        "{\"ok\":true,\"data\":[],\"errors\":[{\"code\":\"E_A\",\"msg\":\"\xC3\xA9 \\ud83d\",\"path\":null}]}",
        "{\"ok\":false,\"data\":[{\"id\":\"a\"},{\"id\":2},3,{\"id\":\"b\"}],\"errors\":[{\"code\":\"E_A\",\"path\":\"\"}]}",
        "{\"ok\":false,\"data\":{},\"errors\":[{\"code\":\"E_A\"},{\"code\":\"E_B\",\"path_exists\":true,\"found\":[]}]}",
    };
    std::string out;
    for (const char *text : texts) {
        out += "# detached [" + escaped(text) + "]\n";
        for (const std::string &line : envelope(parseDetachedOutput(text))) out += line + "\n";
    }
    recorded::compare(folder() + "exit-codes.txt", out, same, "# detached ");
}

TEST(suite) {
    testReplies();
    testSyntax();
    testExitCodes();
    testDetached();
    CHECK(!recorded::recording(), "a run that records checks nothing");
}
