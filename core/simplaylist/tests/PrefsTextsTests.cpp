//
//  PrefsTextsTests.cpp
//  foo_simplaylist_mac
//
//  The Preferences pages' words (core/simplaylist/PrefsText.h, p9-design P9-3, N12): no text or pop-up item is empty, every one is
//  valid UTF-8 with no emoji code point but the one warning sign that opens the group pattern's "right fix" paragraph
//  (D339), every (?) text is under 900 characters; the Layout Lines note says the panel
//  always shows the chosen playlist (no longer "whichever one is active"); Try a line names "View › Layout › Edit
//  Layout…"; the Pattern syntax text gives N12's [Disc %discnumber%] example and %album artist%'s fallback, and the old
//  claim that [%album artist% - ][%album%] gives just "Album" is gone; the group pattern's placeholder is PR #26's
//  pattern; each pop-up has an item per stored value. The (?) texts' markup (core/simplaylist/HelpMarkup.h, P11-1): each closes
//  (no backtick or link markup left in what the popover shows), the 900-character bound is on what it shows, the
//  Pattern syntax text has its headed sections, its fields and examples as code, and ends with the link to the Title
//  Formatting Reference on the foobar2000 wiki; only that text links anywhere; Keep playback's and Try JL Shell's hold no
//  markup. Try JL Shell (P9-10, N8, N17): the design's intro and gate hint,
//  its (?) naming Install, Switch to JL Shell and Back to My Layout, the way back by hand ending in deleting state.txt
//  with its paths left as placeholders (no path is written here), N17's LayoutChanged sentence, the button titles the
//  texts name, and no placeholder but the ones Core/ShellTrialCard.h fills. Try JL Shell's drawing (P16): the plan's
//  tooltip, R2's caption, the shell's page titles and the panels' names. The install's restart question (P17): its
//  question and buttons, and the hint and the (?) saying that restart can switch to JL Shell. Pure C++, compiled standalone; run by
//  Scripts/build.sh.
//

#include "simplaylist/HelpMarkup.h"
#include "simplaylist/PrefsText.h"
#include "TestHarness.h"

#include <cstdint>
#include <cstring>
#include <optional>
#include <set>
#include <string>
#include <vector>

using namespace jl::simplaylist;

using namespace jl::simplaylist::prefs_text;
namespace help_markup = jl::simplaylist::help_markup;

namespace {

// The text's code points, or nullopt when it isn't valid UTF-8 (overlong forms and surrogates included).
std::optional<std::vector<uint32_t>> codePoints(const char *text) {
    std::vector<uint32_t> points;
    const auto *s = reinterpret_cast<const unsigned char *>(text);
    while (*s) {
        uint32_t point = 0;
        int extra = 0;
        if (*s < 0x80) {
            point = *s;
        } else if ((*s & 0xE0) == 0xC0) {
            point = *s & 0x1F;
            extra = 1;
        } else if ((*s & 0xF0) == 0xE0) {
            point = *s & 0x0F;
            extra = 2;
        } else if ((*s & 0xF8) == 0xF0) {
            point = *s & 0x07;
            extra = 3;
        } else {
            return std::nullopt;
        }
        s++;
        for (int i = 0; i < extra; i++, s++) {
            if ((*s & 0xC0) != 0x80) return std::nullopt;
            point = (point << 6) | (*s & 0x3F);
        }
        const uint32_t smallest[] = {0, 0x80, 0x800, 0x10000};
        if (point < smallest[extra] || point > 0x10FFFF || (point >= 0xD800 && point <= 0xDFFF)) return std::nullopt;
        points.push_back(point);
    }
    return points;
}

// Emoji, and what builds them (variation selector 16, the joiner, the keycap, tags). Typographic characters the page
// uses, such as … › ⌥ • → —, aren't.
bool isEmoji(uint32_t p) {
    if (p >= 0x1F000 && p <= 0x1FAFF) return true;  // pictographs, emoticons, transport, flags, and the rest
    if (p >= 0x2600 && p <= 0x27BF) return true;    // miscellaneous symbols, dingbats
    if (p == 0x231A || p == 0x231B || p == 0x2328 || p == 0x23CF || (p >= 0x23E9 && p <= 0x23F3) ||
        (p >= 0x23F8 && p <= 0x23FA)) {
        return true;
    }
    if (p == 0x25AA || p == 0x25AB || p == 0x25B6 || p == 0x25C0 || (p >= 0x25FB && p <= 0x25FE)) return true;
    if ((p >= 0x2B05 && p <= 0x2B07) || p == 0x2B1B || p == 0x2B1C || p == 0x2B50 || p == 0x2B55) return true;
    if (p == 0x3030 || p == 0x303D || p == 0x3297 || p == 0x3299) return true;
    if (p == 0xFE0F || p == 0x200D || p == 0x20E3) return true;
    if (p >= 0xE0020 && p <= 0xE007F) return true;
    return false;
}

// The warning sign the group pattern's (?) opens its "right fix" paragraph with, at the user's request (D339): U+26A0, then
// VS16 for its emoji form.
constexpr uint32_t kWarningSign = 0x26A0;
constexpr uint32_t kEmojiForm = 0xFE0F;

// No text is empty and every one is valid UTF-8 with no emoji code point; warningSigns is how many warning signs (U+26A0
// U+FE0F) the text holds instead, each followed by a space, and nothing else of an emoji.
void checkText(const char *name, const char *text, int warningSigns = 0) {
    g_context = name;
    CHECK(text != nullptr && text[0] != '\0', "not empty");
    if (text == nullptr) return;
    const std::optional<std::vector<uint32_t>> points = codePoints(text);
    CHECK(points.has_value(), "valid UTF-8");
    if (!points) return;
    bool emoji = false;
    int signs = 0;
    for (size_t i = 0; i < points->size(); i++) {
        const uint32_t p = (*points)[i];
        if (p == kWarningSign && i + 2 < points->size() && (*points)[i + 1] == kEmojiForm && (*points)[i + 2] == ' ') {
            signs++;
            i++;  // and its VS16
            continue;
        }
        emoji = emoji || isEmoji(p);
    }
    CHECK(!emoji, "no emoji code point but the warning signs it has");
    CHECK_EQ(signs, warningSigns, "its warning signs, each U+26A0 U+FE0F and a space");
}

bool contains(const char *text, const char *part) {
    return std::strstr(text, part) != nullptr;
}

std::size_t characters(const char *text) {
    const std::optional<std::vector<uint32_t>> points = codePoints(text);
    return points ? points->size() : SIZE_MAX;
}

}  // namespace

int main() {
    g_context = "the checker";
    CHECK(codePoints("\xF0\x9F\x98\x80").has_value() && isEmoji(codePoints("\xF0\x9F\x98\x80")->at(0)),
          "a face is an emoji");
    CHECK(isEmoji(0x2705) && isEmoji(0x26A0) && isEmoji(0xFE0F) && isEmoji(0x2B50), "check mark, warning sign, VS16, star");
    CHECK(!codePoints("\xC0\x80").has_value(), "an overlong form isn't valid");
    CHECK(!codePoints("\xED\xA0\x80").has_value(), "a surrogate isn't valid");
    CHECK(!codePoints("\xE2\x80").has_value(), "a cut sequence isn't valid");
    for (uint32_t typographic : {0x2026u, 0x203Au, 0x2325u, 0x2022u, 0x2192u, 0x2014u, 0x2318u}) {
        CHECK(!isEmoji(typographic), "… › ⌥ • → — ⌘ aren't emoji");
    }
    CHECK_EQ(characters("\xE2\x80\xA6x"), 2, "characters count code points");

    std::set<std::string> names;
    int helpTexts = 0;
    for (const PrefsTextEntry &entry : kPrefsTexts) {
        names.insert(entry.name);
        // The one emoji: the warning sign at the group pattern's "right fix" (D339).
        checkText(entry.name, entry.text, std::strcmp(entry.name, "kGroupPatternHelp") == 0 ? 1 : 0);
        if (entry.help) {
            helpTexts++;
            const std::string shown = help_markup::plainText(entry.text);
            CHECK(characters(shown.c_str()) < 900, "a (?) text shows under 900 characters");
            CHECK(shown.find('`') == std::string::npos && shown.find("](") == std::string::npos,
                  "its markup closes: no backtick or link markup shown");
        }
    }
    g_context = "the list";
    CHECK_EQ(names.size(), std::size(kPrefsTexts), "each text listed once");
    CHECK_EQ(helpTexts, 5, "five (?) texts: Pattern syntax, Group pattern, Try a line, Keep playback, Try JL Shell");

    for (const PrefsItemList &list : kPrefsItemLists) {
        g_context = list.name;
        CHECK(list.count >= 2, "a choice of two or more");
        std::set<std::string> items;
        for (std::size_t i = 0; i < list.count; i++) {
            checkText(list.name, list.items[i]);
            items.insert(list.items[i]);
        }
        g_context = list.name;
        CHECK_EQ(items.size(), list.count, "no item twice");
    }

    g_context = "items per stored value";
    CHECK_EQ(std::size(kSizeItems), 3, "row size and column header size: 0 compact, 1 normal, 2 large");
    CHECK_EQ(std::size(kGroupHeaderSpacingItems), 3, "group header spacing: 0-2");
    CHECK_EQ(std::size(kAlbumSpacingItems), 4, "album spacing: 0-2 rows and Inset");
    CHECK_EQ(std::size(kAccentItems), 2, "accent: 0 none, 1 tinted");
    CHECK_EQ(std::size(kQueueColumnItems), 2, "queue column: 0 brackets, 1 accent color");
    CHECK_EQ(std::size(kFinderOpenItems), 3, "open from Finder: 0 replace, 1 append, 2 named");

    g_context = "the Layout Lines note, fixed";
    CHECK(!contains(kLayoutLinesNote, "whichever one is active"), "no longer the backwards note");
    CHECK(contains(kLayoutLinesNote, "always shows the playlist chosen here"), "the panel always shows the chosen playlist");

    g_context = "Try a line";
    CHECK(contains(kTryALineHelp, "View \xE2\x80\xBA Layout \xE2\x80\xBA Edit Layout\xE2\x80\xA6"),
          "names View › Layout › Edit Layout…");
    CHECK(contains(kTryALineHelp, kCopyLineButton), "names the Copy Line button");

    g_context = "Pattern syntax (N12)";
    const std::string patternShown = help_markup::plainText(kPatternSyntaxHelp);
    CHECK(!contains(patternShown.c_str(), "just \"Album\""), "the old claim is gone");
    CHECK(contains(patternShown.c_str(),
                   "[Disc %discnumber%] shows \"Disc 2\" when the track has a disc number, and nothing when it hasn't."),
          "the [ ... ] example");
    CHECK(contains(patternShown.c_str(), "%album artist% falls back to %artist% when a track has no album artist tag."),
          "the fallback sentence");
    CHECK(contains(patternShown.c_str(), "$if2(%album artist%,%artist%)"), "the $if2 example");

    g_context = "Pattern syntax, formatted (P11-1)";
    {
        using namespace help_markup;
        const std::vector<Line> lines = parse(kPatternSyntaxHelp);
        std::vector<std::string> headings;
        std::set<std::string> code;
        int links = 0;
        for (const Line &line : lines) {
            if (line.kind == LineKind::Heading) headings.push_back(lineText(line));
            for (const Run &run : line.runs) {
                if (run.kind == RunKind::Code) code.insert(run.text);
                if (run.kind == RunKind::Link) links++;
            }
        }
        CHECK(headings == std::vector<std::string>({"Fields", "Optional parts", "Fallbacks", "Where groups start",
                                                     "Previews"}),
              "short headed sections: fields, optional parts, $if2, where groups start, the previews");
        bool headed = true;
        for (const Line &line : lines) headed = headed && (line.kind != LineKind::Heading || line.gapBefore);
        CHECK(headed, "a gap before each heading");
        for (const char *field : {"%artist%", "%album artist%", "%album%", "%title%", "%tracknumber%", "%discnumber%",
                                  "%date%", "%length%", "[ \xE2\x80\xA6 ]", "[Disc %discnumber%]", "$if2(%a%,%b%)",
                                  "$if2(%album artist%,%artist%)"}) {
            CHECK(code.count(field) == 1, "each field and example as code");
        }
        CHECK(!lines.empty() && lines.back().runs.size() == 1 && lines.back().runs[0].kind == RunKind::Link &&
                  lines.back().runs[0].text == "Title Formatting Reference (foobar2000 wiki)" &&
                  lines.back().runs[0].url ==
                      "https://wiki.hydrogenaudio.org/index.php?title=Foobar2000:Title_Formatting_Reference",
              "it ends with the link to the Title Formatting Reference on the foobar2000 wiki, a line of its own");
        CHECK_EQ(links, 1, "one link");
        for (const PrefsTextEntry &entry : kPrefsTexts) {
            if (!entry.help || entry.text == kPatternSyntaxHelp) continue;
            bool linkless = true;
            for (const Line &line : parse(entry.text)) {
                for (const Run &run : line.runs) linkless = linkless && run.kind != RunKind::Link;
            }
            g_context = entry.name;
            CHECK(linkless, "no other (?) text links anywhere");
        }
        g_context = "Pattern syntax, formatted (P11-1)";
        CHECK(escape(kKeepPlayingHelp) == kKeepPlayingHelp && escape(kTryShellHelp) == kTryShellHelp,
              "Keep playback's and Try JL Shell's texts hold no markup character");
        bool paragraphs = true;
        for (const char *text : {kKeepPlayingHelp, kTryShellHelp}) {
            for (const Line &line : parse(text)) paragraphs = paragraphs && line.kind == LineKind::Paragraph;
        }
        CHECK(paragraphs, "and show as plain paragraphs");
        const std::vector<Line> steps = parse(kTryALineHelp);
        int numbered = 0;
        for (const Line &line : steps) numbered += line.kind == LineKind::Numbered;
        CHECK_EQ(numbered, 4, "Try a line's four steps, each with a hanging indent");
    }

    g_context = "the group pattern";
    CHECK(std::string(kGroupPatternPlaceholder) == "['['%date%']' ][%album%]", "PR #26's pattern");
    CHECK(contains(kGroupPatternHelp, kGroupPatternPlaceholder), "its (?) gives it as the example");
    CHECK(contains(kGroupPatternHelp, kHeaderPatternPlaceholder), "with the header field's placeholder");
    CHECK(contains(kGroupPatternHelp, "The right fix is correct tags.") && contains(kGroupPatternHelp, "Album Artist"),
          "its (?) ends with the advice to fix the tags, naming the tag");
    CHECK(contains(kGroupPatternHelp, "\n\n\xE2\x9A\xA0\xEF\xB8\x8F The right fix is correct tags."),
          "the advice's paragraph opens with the warning sign, U+26A0 U+FE0F and a space (D339)");

    g_context = "placeholders";
    CHECK(std::string(kHeaderPatternPlaceholder) == "[%album artist% - ][%album%]", "the header's, as before P9");
    CHECK(std::string(kSubgroupPatternPlaceholder) == "[Disc %discnumber%]", "the subgroup's, as before P9");

    g_context = "the drag checkbox";
    CHECK(contains(kDragToFinderMoveCheckbox, "\xE2\x8C\xA5"), "names the Option key by its symbol");

    g_context = "a click on a link (S47)";
    CHECK_EQ(std::size(kLinkClickItems), 2, "one item per stored value");
    CHECK(std::string(kLinkClickItems[0]) == "Opens it in the Browser" && std::string(kLinkClickItems[1]) == "Edits the tag",
          "0 opens, 1 edits");
    CHECK(contains(kLinkClickHint, "\xE2\x8C\xA5-click does the other."), "the hint says what Option does");

    g_context = "Try JL Shell (P9-10)";
    CHECK(std::string(kTryShellIntro) ==
              "JL Shell is a new full-window layout for foobar2000 with SimPlaylist at its centre. It's an early test "
              "version and may change or break.",
          "the design's intro");
    CHECK(contains(kTryShellGateHint, "Nothing is downloaded until you click.") &&
              contains(kTryShellGateHint, "Preferences \xE2\x80\xBA Components"),
          "the gate's hint: nothing before a click, and the host's own page as the fallback");
    CHECK(contains(kTryShellGateHint, "JL Shell, Album Art and Playback Controls") &&
              contains(kTryShellGateHint, "asks once to restart") &&
              contains(kTryShellHelp, "Album Art and Playback Controls") && contains(kTryShellHelp, "asks once to restart"),
          "the hint and the (?) name the set the gate installs, with one restart (P14)");
    CHECK(contains(kTryShellGateHint, "that restart can also switch to JL Shell") &&
              contains(kTryShellHelp, "that restart can also switch to JL Shell"),
          "and that the restart can switch to JL Shell too (P17)");
    CHECK(contains(kTryShellHelp, "Install") && contains(kTryShellHelp, "Switch to JL Shell") &&
              contains(kTryShellHelp, "Back to My Layout") && contains(kTryShellHelp, "only after you click Install"),
          "the (?) names Install, Switch and Back, and that only a click contacts GitHub");
    CHECK(contains(kTryShellHelp, "JL Shell alone") &&
              contains(kTryShellHelp, "Preferences \xE2\x80\xBA Display \xE2\x80\xBA JL Shell") &&
              !contains(kTryShellHelp, "panels you have installed"),
          "the switch writes JL Shell alone, whose own page sets the layout (D347)");
    CHECK(std::string(kTryShellCard) == "Try JL Shell" && std::string(kTryShellBadge) == "\xC2\xB7 Experimental",
          "TRY JL SHELL \xC2\xB7 EXPERIMENTAL, once in capitals");

    g_context = "Try JL Shell's drawing (P16)";
    CHECK(std::string(kShellPreviewTooltip) == "JL Shell's default layout. Click to enlarge.", "the plan's tooltip");
    CHECK(std::string(kShellPreviewCaption) + " " + kShellPreviewDashedNote ==
              "JL Shell's default layout. Dashed panels belong to components that aren't installed; the shell leaves "
              "them out.",
          "R2's line under the enlarged drawing");
    CHECK(std::string(kShellPreviewPlaylistTab) == "Playlist" && std::string(kShellPreviewNowPlayingTab) == "Now Playing",
          "the shell's own page titles (its JLShellPages.mm)");
    CHECK(std::string(kShellPreviewSidebar) == "Playlist Organizer" && std::string(kShellPreviewInspector) == "Biography" &&
              std::string(kShellPreviewControls) == "Playback Controls" &&
              std::string(kShellPreviewSeekbar) == "Waveform Seekbar" && contains(kShellPreviewNowPlaying, "Album Art"),
          "the panels by their components' names, Album Art on the Now Playing page");
    CHECK(std::string(kShellPreviewNotInstalled) == "(not installed)", "(not installed)");
    for (const char *manual : {kShellManualRestore, kShellManualRestoreInProfile}) {
        const std::string text = manual;
        CHECK(contains(manual, "quit foobar2000") && contains(manual, "{saved}") && contains(manual, "{layout}") &&
                  contains(manual, "{state}"),
              "the way back by hand: quit, then copy and delete, its paths placeholders (N8)");
        const std::string last = "{state}.";
        CHECK(text.size() > last.size() && text.compare(text.size() - last.size(), last.size(), last) == 0,
              "deleting state.txt last (N17)");
    }
    for (const char *manual : {kShellManualRestoreNoFile, kShellManualRestoreNoFileInProfile}) {
        const std::string text = manual;
        CHECK(contains(manual, "quit foobar2000") && contains(manual, "delete {layout}") && contains(manual, "{state}") &&
                  !contains(manual, "{saved}") && !contains(manual, "copy"),
              "no UI-Layout.txt before the switch: delete it as Back does, copy nothing over it (P9-L)");
        const std::string last = "{state}.";
        CHECK(text.size() > last.size() && text.compare(text.size() - last.size(), last.size(), last) == 0,
              "deleting state.txt last (N17)");
    }
    CHECK(contains(kShellLayoutMissing, "UI-Layout.txt") && !contains(kShellLayoutMissing, "shell-edited") &&
              contains(kBackConfirmMissing, "UI-Layout.txt") && !contains(kBackConfirmMissing, "shell-edited"),
          "InShellEdited with the layout missing (N7): no edited copy promised, which restoreLayout doesn't write");
    CHECK(std::string(kShellLayoutChanged) == "Your layout changed since the last trial.", "N17's LayoutChanged words");
    CHECK(contains(kShellRecordNotRemoved, "couldn't be removed") && contains(kShellRecordNotRemoved, "{reason}"),
          "RecordNotRemoved says the trial record couldn't be removed, and why");
    CHECK(contains(kShellSwitchedRestartFailed, "Quit and reopen foobar2000 to finish.") &&
              contains(kShellRestoredRestartFailed, "Quit and reopen foobar2000 to finish."),
          "main_restart() false: quit and reopen (P9-D19)");
    CHECK(std::string(kSwitchRefused) == "Your layout file can't be saved safely ({reason}). Nothing was changed.",
          "the design's refusal");
    CHECK(contains(kSwitchConfirmText, "Back to My Layout") &&
              std::string(kBackToLayoutButton).compare(0, 17, "Back to My Layout") == 0,
          "the Switch confirmation names the Back button by its title");
    CHECK(contains(kSwitchConfirmText, "Preferences \xE2\x80\xBA Display \xE2\x80\xBA SimPlaylist"),
          "and where the page is");

    g_context = "the install's restart question (P17)";
    CHECK(std::string(kShellSetSwitchQuestion) ==
              "Switch to JL Shell with this restart? Your current layout is saved first, and playback stops. To come "
              "back, open Preferences \xE2\x80\xBA Display \xE2\x80\xBA SimPlaylist and click Back to My Layout.",
          "the plan's question, naming the page and the Back button as the Switch sheet does");
    CHECK(std::string(kSwitchConfirmButton) == "Switch and Restart" && std::string(kRestartOnlyButton) == "Restart Only" &&
              std::string(kRestartNowButton) == "Restart Now" && std::string(kLaterButton) == "Later",
          "its buttons: [Switch and Restart] [Restart Only] [Later], or [Restart Now] [Later]");
    CHECK(contains(kBackConfirmText, "{date}") && contains(kShellInShellSince, "{date}") &&
              contains(kShellReadyVersion, "{version}") && contains(kShellError, "{reason}"),
          "the placeholders Core/ShellTrialCard.h fills");
    for (const PrefsTextEntry &entry : kPrefsTexts) {
        g_context = entry.name;
        CHECK(!contains(entry.text, "/Users/") && !contains(entry.text, "~/"), "no path written in a text (N8)");
        const std::string text = entry.text;
        for (size_t at = text.find('{'); at != std::string::npos; at = text.find('{', at + 1)) {
            const size_t end = text.find('}', at);
            const std::string name = end == std::string::npos ? text.substr(at) : text.substr(at, end - at + 1);
            CHECK(name == "{version}" || name == "{date}" || name == "{reason}" || name == "{saved}" ||
                      name == "{layout}" || name == "{state}",
                  "only the placeholders the card fills");
        }
    }

    TEST_MAIN_END();
}
