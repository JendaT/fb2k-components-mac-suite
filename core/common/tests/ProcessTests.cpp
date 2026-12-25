#include "common/Process.h"
#include "common/tests/Check.h"
#include <random>
using namespace jl;

namespace {
std::string quoted(std::initializer_list<std::string> arguments) { return windowsCommandLine("C:\\a b\\x.exe", std::vector<std::string>(arguments)); }

// The words as Microsoft documents its runtime to read them, written from that text and not from the function under test.
std::vector<std::string> read(std::string_view line) {
    std::vector<std::string> words;
    std::size_t i = 0;
    std::string word;
    bool inQuotes = false;
    for (; i < line.size() && (inQuotes || line[i] != ' '); ++i) {
        if (line[i] == '"') inQuotes = !inQuotes;
        else word += line[i];
    }
    words.push_back(word);
    while (true) {
        while (i < line.size() && (line[i] == ' ' || line[i] == '\t')) ++i;
        if (i == line.size()) return words;
        word.clear();
        inQuotes = false;
        while (i < line.size() && (inQuotes || (line[i] != ' ' && line[i] != '\t'))) {
            std::size_t slashes = 0;
            while (i < line.size() && line[i] == '\\') { ++slashes; ++i; }
            if (i == line.size() || line[i] != '"') {
                word.append(slashes, '\\');
                if (slashes == 0) word += line[i++];
                continue;
            }
            word.append(slashes / 2, '\\');
            if (slashes % 2 == 1) word += '"';
            else if (inQuotes && i + 1 < line.size() && line[i + 1] == '"') { word += '"'; ++i; }
            else inQuotes = !inQuotes;
            ++i;
        }
        words.push_back(word);
    }
}
}

TEST(windowsQuoting) {
    CHECK_EQ(quoted({}), R"("C:\a b\x.exe")");
    CHECK_EQ(quoted({"plain", "-o", "C:\\out\\"}), R"("C:\a b\x.exe" plain -o C:\out\)");
    CHECK_EQ(quoted({""}), R"("C:\a b\x.exe" "")");
    CHECK_EQ(quoted({"two words"}), R"("C:\a b\x.exe" "two words")");
    CHECK_EQ(quoted({"ends in \\"}), R"("C:\a b\x.exe" "ends in \\")");
    CHECK_EQ(quoted({"say \"hi\""}), R"("C:\a b\x.exe" "say \"hi\"")");
    CHECK_EQ(quoted({"\\\"", "a\\\\b c"}), R"("C:\a b\x.exe" "\\\"" "a\\b c")");
    CHECK_EQ(quoted({"a&b|c>d%PATH%^"}), R"("C:\a b\x.exe" a&b|c>d%PATH%^)");   // no shell reads it
}

TEST(windowsQuotingReadsBack) {
    std::mt19937 random(7);
    const std::string_view letters = "ab \\\\\\\"\"\t\n'%&";
    for (int round = 0; round < 20000; ++round) {
        std::vector<std::string> arguments(random() % 5);
        for (std::string& a : arguments)
            for (std::size_t n = random() % 9; n > 0; --n) a += letters[random() % letters.size()];
        std::vector<std::string> words = read(windowsCommandLine("C:\\p\\x.exe", arguments));
        const bool same = words.front() == "C:\\p\\x.exe" && std::vector<std::string>(words.begin() + 1, words.end()) == arguments;
        CHECK(same);
        if (!same) return;
    }
}

TEST(whatStartRefuses) {
    using path::Style;
    const auto kind = [](const ProcessSpec& s, Style style) { const auto e = checkProcess(s, style); return e ? e->kind : ErrorKind::None; };
    CHECK_EQ(kind({.program = "/bin/ls", .arguments = {"-l", ""}, .environment = {{"A", "b=c"}}, .workingFolder = "/tmp"}, Style::Posix), ErrorKind::None);
    CHECK_EQ(kind({.program = "ls"}, Style::Posix), ErrorKind::Malformed);
    CHECK_EQ(kind({.program = ""}, Style::Posix), ErrorKind::Malformed);
    CHECK_EQ(kind({.program = "/bin/ls", .arguments = {std::string("a\0b", 3)}}, Style::Posix), ErrorKind::Malformed);
    CHECK_EQ(kind({.program = "/bin/ls", .environment = {{"A=B", "c"}}}, Style::Posix), ErrorKind::Malformed);
    CHECK_EQ(kind({.program = "/bin/ls", .environment = {{"", "c"}}}, Style::Posix), ErrorKind::Malformed);
    CHECK_EQ(kind({.program = "/bin/ls", .workingFolder = "here"}, Style::Posix), ErrorKind::Malformed);
    CHECK_EQ(kind({.program = "/x/a.cmd"}, Style::Posix), ErrorKind::None);
    CHECK_EQ(kind({.program = "C:\\x\\yt-dlp.exe"}, Style::Windows), ErrorKind::None);
    CHECK_EQ(kind({.program = "yt-dlp.exe"}, Style::Windows), ErrorKind::Malformed);
    CHECK_EQ(kind({.program = "\\yt-dlp.exe"}, Style::Windows), ErrorKind::Malformed);
    for (const char* batch : {"C:\\x\\a.bat", "C:\\x\\a.CMD", "C:\\x\\a.bat. .", "C:\\x\\a.cmd  ", "C:\\x\\a.bat\\", "C:/x/a.bat/", "C:\\x\\a.bat\\.", "C:\\x\\a.bat\\b\\..", "C:\\x\\a.bat\\ ",
                              "C:\\x\\a.bat\\.. .", "\\\\?\\C:\\x\\a.bat\\.", "\\\\server\\share\\a.bat\\"}) CHECK_EQ(kind({.program = batch}, Style::Windows), ErrorKind::Denied);
    // Windows would take the end off, and what is left may be another name.
    for (const char* vague : {"C:\\x\\a.exe.", "C:\\x\\a.exe ", "C:\\x\\a.bat\\b\\.. "}) CHECK_EQ(kind({.program = vague}, Style::Windows), ErrorKind::Malformed);
    CHECK_EQ(kind({.program = "C:\\x.bat\\a.exe"}, Style::Windows), ErrorKind::None);
    CHECK_EQ(kind({.program = "C:\\x\\a\".exe"}, Style::Windows), ErrorKind::Malformed);
    CHECK_EQ(kind({.program = "C:\\x\\a.exe", .arguments = {"\xFF"}}, Style::Windows), ErrorKind::Malformed);
}

TEST(lines) {
    std::vector<std::string> seen;
    const auto keep = [&](std::string_view l) { seen.emplace_back(l); };
    LineReader r(keep);
    for (const std::string_view piece : {"on", "e\ntw", "o\r", "\n\nthr\ree\nend"}) r.add(piece);
    CHECK((seen == std::vector<std::string>{"one", "two", "", "thr\ree"}));
    r.finish();
    r.finish();
    CHECK_EQ(seen.size(), 5u);
    CHECK_EQ(seen.back(), "end");
    seen.clear();
    LineReader narrow(keep, 3);
    for (const std::string_view piece : {"ab", "cde", "f\ngh\n"}) narrow.add(piece);
    CHECK((seen == std::vector<std::string>{"abc", "gh"}));
}
