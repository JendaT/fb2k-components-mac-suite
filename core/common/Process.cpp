#include "common/Process.h"
#include "common/Text.h"
#include <algorithm>
JL_BEGIN
namespace {
bool hasNul(std::string_view s) { return s.find('\0') != std::string_view::npos; }
Error malformed(std::string what) { return {ErrorKind::Malformed, 0, std::move(what)}; }

// cmd.exe runs these, and its own rules for special characters undo our quoting.
bool isBatchFile(std::string_view program) {
    while (!program.empty() && std::string_view(". \\/").find(program.back()) != std::string_view::npos) program.remove_suffix(1);   // Windows drops them from a path
    const std::size_t dot = program.rfind('.');
    if (dot == std::string_view::npos) return false;
    const std::string_view extension = program.substr(dot);
    return text::equalsAsciiCase(extension, ".bat") || text::equalsAsciiCase(extension, ".cmd");
}
}

std::optional<Error> checkProcess(const ProcessSpec& spec, path::Style style) {
    if (hasNul(spec.program) || !path::isAbsolute(spec.program, style)) return malformed("the program needs an absolute path: " + spec.program);
    if (!spec.workingFolder.empty() && (hasNul(spec.workingFolder) || !path::isAbsolute(spec.workingFolder, style))) return malformed("the working folder needs an absolute path");
    if (std::ranges::any_of(spec.arguments, hasNul)) return malformed("an argument contains NUL");
    for (const auto& [name, value] : spec.environment)
        if (name.empty() || name.find('=') != std::string::npos || hasNul(name) || hasNul(value)) return malformed("not an environment variable: " + name);
    if (style == path::Style::Windows) {
        const std::string program = path::normalize(spec.program, style);
        if (isBatchFile(program)) return Error{ErrorKind::Denied, 0, "batch files aren't started: " + spec.program};
        // Windows would take these off once more, and what is left may name another file.
        if (program.ends_with('.') || program.ends_with(' ')) return malformed("a program's name can't end like this: " + spec.program);
        if (spec.program.find('"') != std::string::npos) return malformed("a quotation mark in the program's path");
        bool valid = text::isValidUtf8(spec.program) && text::isValidUtf8(spec.workingFolder);
        for (const std::string& a : spec.arguments) valid = valid && text::isValidUtf8(a);
        for (const auto& [name, value] : spec.environment) valid = valid && text::isValidUtf8(name) && text::isValidUtf8(value);
        if (!valid) return malformed("not UTF-8");
    }
    return std::nullopt;
}

std::string windowsCommandLine(std::string_view program, std::span<const std::string> arguments) {
    // The first word has rules of its own: a backslash is never special in it.
    std::string line = '"' + std::string(program) + '"';
    for (const std::string& argument : arguments) {
        line += ' ';
        if (!argument.empty() && argument.find_first_of(" \t\n\v\r\"") == std::string::npos) { line += argument; continue; }
        line += '"';
        std::size_t backslashes = 0;
        for (const char c : argument) {
            if (c == '\\') { ++backslashes; continue; }
            // Only in front of a quotation mark do backslashes count, and there each has to be doubled.
            line.append(c == '"' ? 2 * backslashes + 1 : backslashes, '\\');
            backslashes = 0;
            line += c;
        }
        line.append(2 * backslashes, '\\');
        line += '"';
    }
    return line;
}

void LineReader::add(std::string_view piece) {
    for (std::size_t end; (end = piece.find('\n')) != std::string_view::npos; piece.remove_prefix(end + 1)) {
        take(piece.substr(0, end));
        if (line_.ends_with('\r')) line_.pop_back();
        const std::string line = std::exchange(line_, {});
        if (onLine_) onLine_(line);
    }
    take(piece);
}
void LineReader::finish() {
    if (line_.empty()) return;
    const std::string line = std::exchange(line_, {});
    if (onLine_) onLine_(line);
}
void LineReader::take(std::string_view part) { line_ += part.substr(0, maxLength_ - std::min(maxLength_, line_.size())); }
JL_END
