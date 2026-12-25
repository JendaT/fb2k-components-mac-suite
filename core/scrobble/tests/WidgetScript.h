//
//  WidgetScript.h
//  foo_jl_scrobble_mac
//
//  Runs fixtures/widget_view.txt: what the stats widget draws, where it reacts
//  to the mouse, and what its menus hold.
//
//  "== name" starts a new widget. "> command argument" is something that
//  happens, the lines after it are all that came of it. "#" is a comment.
//  The file was recorded once from the running code. It is never changed to
//  make a test pass.
//

#pragma once

#include "common/tests/Check.h"
#include "Fixtures.h"
#include "common/Geometry.h"
#include "common/Numbers.h"

namespace widget {

using Arguments = std::vector<std::string>;

inline double number(const std::string& s) { return jl::num::leadingDouble(s); }
inline int whole(const std::string& s) { return static_cast<int>(jl::num::leadingInt(s)); }

// Any text is as wide as it has characters, so that the file holds on every system
inline jl::Size textSize(std::string_view text, double fontSize) {
    std::size_t characters = 0;
    for (std::size_t at = 0; at < text.size(); ++at) characters += (static_cast<unsigned char>(text[at]) & 0xC0) != 0x80;
    return {static_cast<double>(characters) * fontSize * 0.625, fontSize * 1.25};
}

inline constexpr const char* kTimeOfDay = "14:32";

struct Album { std::string name, artist; std::int64_t plays, rank; std::string imageUrl; };
struct Play { std::string name, artist, imageUrl; std::int64_t secondsAgo; bool now; };

/// The size is in the address. Without one the picture hasn't arrived.
inline std::string picture(int i) {
    static const char* const urls[] = {"https://img.example/300x300/a.png", "", "https://img.example/320x200/b.png", "https://img.example/late.png", "https://img.example/100x260/c.png"};
    return urls[i % 5];
}
inline std::optional<jl::Size> pictureSize(const std::string& url) {
    const std::vector<std::string_view> parts = jl::text::split(url, "/");
    if (parts.size() < 5) return std::nullopt;
    const std::vector<std::string_view> sides = jl::text::split(parts[3], "x");
    return jl::Size{number(std::string(sides[0])), number(std::string(sides[1]))};
}
inline std::string name(int i) {
    static const char* const names[] = {"Slow Tide", "Glass", "B\u0159ehy", "A Rather Long Name That Has to Go Over Several Lines", "", "\U0001F3B5 Low Water", "7"};
    return names[i % 7];
}
inline std::string artist(int i) {
    static const char* const artists[] = {"Vela Norn", "Ko\u017Eich", "", "The Quite Extraordinarily Long Orchestra of Lower Something"};
    return artists[i % 4];
}
inline std::vector<Album> albums(int count) {
    std::vector<Album> out;
    for (int i = 0; i < count; ++i) out.push_back({name(i), artist(i), 137 - 11 * i, i == 6 ? 0 : i + 1, picture(i)});
    return out;
}
inline std::vector<Play> plays(int count, bool now) {
    static constexpr std::int64_t ago[] = {20, 150, 1830, 7300, 90100, 400000};
    std::vector<Play> out;
    for (int i = 0; i < count; ++i) out.push_back({name(i), artist(i), picture(i), ago[i % 6], now && i == 0});
    return out;
}

// How things are written into the file
inline std::string shown(double v) {
    std::string s = jl::num::fixed(v, 2);
    while (s.back() == '0') s.pop_back();
    if (s.back() == '.') s.pop_back();
    return s == "-0" ? "0" : s;
}
inline std::string shown(jl::Point p) { return shown(p.x) + "," + shown(p.y); }
inline std::string shown(const jl::Rect& r) { return shown(r.x) + "," + shown(r.y) + " " + shown(r.w) + "x" + shown(r.h); }
inline std::string grey(double white, double alpha) { return "grey " + shown(white) + "/" + shown(alpha); }

/// For a map: one letter for what a click does
inline char letter(const std::vector<std::string>& came) {
    static const std::string_view letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789";
    if (came.empty()) return '.';
    const std::string& line = came.back();
    if (line.starts_with("album ")) return letters[static_cast<std::size_t>(whole(line.substr(6)))];
    if (line.starts_with("track ")) return letters[static_cast<std::size_t>(whole(line.substr(6)))];
    if (line == "open profile") return '@';
    if (line == "refresh") return '$';
    if (line == "toggle slideshow") return '*';
    if (line == "previous mode") return '<';
    if (line == "next mode") return '>';
    if (line.find("Charts") != line.npos) return '1';
    if (line.find("Weekly") != line.npos) return '2';
    if (line.find("Albums") != line.npos) return '3';
    if (line.find("30") != line.npos) return '4';
    return '?';
}

class Rig {
public:
    virtual ~Rig() = default;
    std::vector<std::string> notes;
    void note(std::string line) { notes.push_back(std::move(line)); }

    /// One of the widget's values, see run() for those with a meaning of their own
    virtual void set(const std::string& what, const Arguments& a) = 0;
    virtual void draw() = 0;
    virtual void enter() = 0;
    virtual void leave() = 0;
    virtual void move(jl::Point at) = 0;                    // notes "redraw"
    virtual void press(jl::Point at) = 0;
    virtual void rightPress(jl::Point at) = 0;
    virtual void wheel(jl::Point at, double dy, bool precise) = 0;   // notes "redraw" or "passed on"
    virtual void choose(int item) = 0;                      // in the menu that came last
    virtual void animate(const std::string& style) = 0;     // notes the way of each tile
    virtual void animationEnds() = 0;
};

inline void run(Rig& rig, const std::string& command, const Arguments& a) {
    const auto at = [&] { return jl::Point{number(a.at(0)), number(a.at(1))}; };
    if (command == "draw") rig.draw();
    else if (command == "enter") rig.enter();
    else if (command == "leave") rig.leave();
    else if (command == "move") rig.move(at());
    else if (command == "press") rig.press(at());
    else if (command == "click") { rig.move(at()); rig.notes.clear(); rig.press(at()); }
    else if (command == "right") rig.rightPress(at());
    else if (command == "wheel") rig.wheel(at(), number(a.at(2)), a.at(3) == "precise");
    else if (command == "choose") rig.choose(whole(a.at(0)));
    else if (command == "animate") rig.animate(a.at(0));
    else if (command == "animation-ends") rig.animationEnds();
    else if (command == "map") {                            // width, height, step
        const double step = number(a.at(2));
        std::vector<std::string> rows;
        for (double y = 1; y < number(a.at(1)); y += step) {
            std::string& row = rows.emplace_back();
            for (double x = 1; x < number(a.at(0)); x += step) {
                rig.move({x, y});
                rig.notes.clear();
                rig.press({x, y});
                row += letter(rig.notes);
            }
        }
        rig.notes = rows;
    } else rig.set(command, a);
}

/// The whole file as it comes out of a run, with the commands and comments it has
template <class Make> std::string replay(const std::vector<std::vector<std::string>>& file, Make make) {
    std::string out;
    std::unique_ptr<Rig> rig;
    for (const std::vector<std::string>& fields : file) {
        const std::string line = joined(fields, "\t");
        if (line.starts_with("== ")) {
            rig = make();
            out += line + "\n";
        } else if (line.starts_with("#")) {
            out += line + "\n";
        } else if (line.starts_with("> ")) {
            Arguments words;
            for (const std::string_view word : jl::text::split(std::string_view(line).substr(2), " ")) words.emplace_back(word);
            rig->notes.clear();
            run(*rig, words[0], Arguments(words.begin() + 1, words.end()));
            out += line + "\n";
            for (const std::string& note : rig->notes) out += note + "\n";
        }
    }
    return out;
}

template <class Make> void runAll(Make make) {
    const auto file = fixtureLines("widget_view.txt");
    const std::string now = replay(file, make);
    const std::vector<std::string_view> lines = jl::text::split(now, "\n");
    std::string scenario, command;
    int different = 0;
    for (std::size_t i = 0; i < std::max(file.size(), lines.size() - 1); ++i) {
        const std::string expected = i < file.size() ? joined(file[i], "\t") : "(end)";
        const std::string got = i + 1 < lines.size() ? std::string(lines[i]) : "(end)";
        if (expected.starts_with("== ")) scenario = expected;
        if (expected.starts_with("> ")) command = expected;
        CHECK_EQ(got, expected);
        if (got != expected && ++different == 5) {
            std::printf("in %s, %s. The rest isn't compared\n", scenario.c_str(), command.c_str());
            return;
        }
    }
}

} // namespace widget
