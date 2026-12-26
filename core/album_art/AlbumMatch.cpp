#include "album_art/AlbumMatch.h"
#include "common/Text.h"

#include <algorithm>
#include <cmath>
#include <iterator>
#include <map>
#include <set>

JL_COMPONENT_BEGIN(album_art)

namespace {

constexpr double kSameLength = 3;                                  // seconds
constexpr double kEqualLength = 1.2;                               // the same, where a service has whole seconds
constexpr std::size_t kTracksForOneOff = 8;                        // one in so many may have another length if all others are equal
constexpr std::size_t kFewestTracks = 3;                           // that prove an album
constexpr int kCloseCount = 2;

using Words = std::vector<std::string>;

bool among(std::string_view word, std::initializer_list<std::string_view> words) { return std::ranges::find(words, word) != words.end(); }
bool isRemaster(std::string_view w) { return w.starts_with("remaster"); }
bool isGeneric(std::string_view w) { return among(w, {"version", "edition", "the", "explicit", "album"}); }
bool isYear(std::string_view w) { return w.size() == 4 && (w.starts_with("19") || w.starts_with("20")) && std::ranges::all_of(w, [](char c) { return c >= '0' && c <= '9'; }); }
bool isEdition(std::string_view w) {
    return isRemaster(w) || (w[0] >= '0' && w[0] <= '9') ||
           among(w, {"deluxe", "expanded", "extended", "bonus", "track", "tracks", "anniversary", "special", "limited", "collectors", "super", "legacy", "ep", "single", "live",
                     "remix", "instrumental", "demo", "karaoke", "acoustic", "tribute", "unplugged", "mono", "stereo", "reissue", "edition", "version"});
}
// The word for another recording of the same songs, or nothing.
std::string_view recordingOf(std::string_view w) {
    if (w.starts_with("remix")) return "remix";
    if (among(w, {"instrumental", "instrumentals"})) return "instrumental";
    if (among(w, {"demo", "demos"})) return "demo";
    if (among(w, {"live", "karaoke", "acoustic", "tribute"})) return w;
    return {};
}
std::set<std::string_view> recordings(const Words& words) {
    std::set<std::string_view> all;
    for (const std::string& w : words) if (const auto r = recordingOf(w); !r.empty()) all.insert(r);
    return all;
}

std::string folded(std::string_view s) { return text::fold(text::replaceInvalidUtf8(s), text::FoldCase | text::FoldDiacritics | text::FoldWidth); }

struct Letter { char32_t code; std::string_view bytes; };
// Of valid UTF-8.
std::vector<Letter> lettersOf(std::string_view s) {
    std::vector<Letter> out;
    for (std::size_t i = 0; i < s.size();) {
        const auto first = static_cast<unsigned char>(s[i]);
        const std::size_t n = first < 0x80 ? 1 : first < 0xE0 ? 2 : first < 0xF0 ? 3 : 4;
        char32_t c = n == 1 ? first : first & (0x7Fu >> n);
        for (std::size_t k = 1; k < n && i + k < s.size(); ++k) c = (c << 6) | (static_cast<unsigned char>(s[i + k]) & 0x3Fu);
        out.push_back({c, s.substr(i, n)});
        i += n;
    }
    return out;
}

enum class Kind { Letter, Separator, Nothing };
Kind kindOf(char32_t c) {
    // Signs such as "+" and "=" stay: some albums have no other name.
    if (c < 0x80) return c <= ' ' || c == 0x7F || std::string_view("\"(),-./:;<>[\\]_{|}~").find(static_cast<char>(c)) != std::string_view::npos ? Kind::Separator
                       : c == '\'' || c == '`' || c == '!' || c == '?' ? Kind::Nothing : Kind::Letter;
    if (c == 0xA1 || c == 0xBF || c == 0xB4 || c == 0x2BC || (c >= 0x2018 && c <= 0x201B) || c == 0x2032 || c == 0x200B || c == 0xFEFF || (c >= 0x300 && c <= 0x36F)) return Kind::Nothing;
    if (c == 0xA0 || c == 0xAB || c == 0xB7 || c == 0xBB || (c >= 0x2000 && c <= 0x206F) || (c >= 0x3000 && c <= 0x303F && c != 0x3005) || c == 0x30FB) return Kind::Separator;
    return Kind::Letter;
}

// Of folded text. Text without a single letter is one word as it is.
Words wordsIn(std::string_view s) {
    Words out;
    std::string word;
    const auto end = [&] { if (!word.empty()) out.push_back(std::exchange(word, {})); };
    for (const Letter& l : lettersOf(s)) {
        const Kind kind = kindOf(l.code);
        if (kind == Kind::Separator || l.code == '&') end();
        if (l.code == '&') out.push_back("and");
        else if (kind == Kind::Letter) word += l.bytes;
    }
    end();
    if (out.empty()) if (const auto rest = text::trim(s); !rest.empty()) out.emplace_back(rest);
    return out;
}

bool isGuest(const Words& w) { return !w.empty() && among(w[0], {"feat", "featuring", "ft"}); }
bool isDisc(const Words& w) { return w.size() == 2 && among(w[0], {"disc", "disk", "cd"}) && w[1][0] >= '0' && w[1][0] <= '9'; }
bool isPart(std::string_view w) { return among(w, {"part", "parts", "pt", "pts"}); }
bool isVolume(std::string_view w) { return among(w, {"vol", "volume"}); }

// 0: it is none.
int numeral(std::string_view w) {
    if (!w.empty() && w.size() <= 3 && std::ranges::all_of(w, [](char c) { return c >= '0' && c <= '9'; })) return std::stoi(std::string(w));
    constexpr std::string_view kRoman[] = {"i", "ii", "iii", "iv", "v", "vi", "vii", "viii", "ix", "x", "xi", "xii"};
    constexpr std::string_view kNamed[] = {"one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"};
    for (std::size_t i = 0; i < std::size(kRoman); ++i) if (w == kRoman[i]) return static_cast<int>(i) + 1;
    for (std::size_t i = 0; i < std::size(kNamed); ++i) if (w == kNamed[i]) return static_cast<int>(i) + 1;
    return 0;
}
// "Pt. II" and "Parts 2" become "part 2".
void unifyNumbers(Words& words) {
    for (std::size_t i = 0; i < words.size(); ++i) {
        const char* unit = isPart(words[i]) ? "part" : isVolume(words[i]) ? "vol" : nullptr;
        if (!unit || i + 1 == words.size() || numeral(words[i + 1]) == 0) continue;
        words[i] = unit;
        while (i + 1 < words.size() && numeral(words[i + 1]) != 0) {
            ++i;
            words[i] = std::to_string(numeral(words[i]));
        }
    }
}

// A title apart: its name, and what stands in brackets or behind a dash and tells which edition or recording it is.
struct Title {
    Words name, about;
    Words all() const { Words w = name; w.insert(w.end(), about.begin(), about.end()); return w; }
};

void addAbout(Title& title, Words words) {
    if (words.empty() || isGuest(words) || isDisc(words) || words == Words{"original", "mix"}) return;
    unifyNumbers(words);
    if (among(words[0], {"part", "vol"})) {
        title.name.insert(title.name.end(), words.begin(), words.end());
        return;
    }
    if (std::ranges::any_of(words, isRemaster)) std::erase_if(words, [](const std::string& w) { return isRemaster(w) || isYear(w) || among(w, {"digital", "digitally"}); });
    std::erase_if(words, isGeneric);
    title.about.insert(title.about.end(), words.begin(), words.end());
}

Title titleOf(std::string_view given) {
    std::string s = folded(given);
    std::vector<Words> asides;
    for (std::size_t from = 0;;) {                                 // the brackets, but not one that the title begins with
        const std::size_t open = s.find_first_of("([{", from);
        if (open == s.npos) break;
        const char opening = s[open], closing = opening == '(' ? ')' : opening == '[' ? ']' : '}';
        std::size_t close = open + 1;
        for (int depth = 1; close < s.size(); ++close) {
            if (s[close] == opening) ++depth;
            if (s[close] == closing && --depth == 0) break;
        }
        if (close >= s.size() || text::trim(std::string_view(s).substr(0, open)).empty()) {
            from = open + 1;
            continue;
        }
        asides.push_back(wordsIn(std::string_view(s).substr(open + 1, close - open - 1)));
        s.replace(open, close - open + 1, " ");
        from = open;
    }
    s = text::replaceAll(text::replaceAll(s, " \xE2\x80\x93 ", " - "), " \xE2\x80\x94 ", " - ");
    for (std::size_t dash; (dash = s.rfind(" - ")) != s.npos && dash > 0;) {   // "Kindred - EP"
        const Words behind = wordsIn(std::string_view(s).substr(dash + 3));
        if (behind.empty() || !(isGuest(behind) || isDisc(behind) || std::ranges::any_of(behind, [](const std::string& w) { return isEdition(w) && !(w[0] >= '0' && w[0] <= '9'); }))) break;
        asides.insert(asides.begin(), behind);
        s.resize(dash);
    }

    Title title;
    title.name = wordsIn(s);
    for (std::size_t i = 1; i < title.name.size(); ++i) {
        if (!among(title.name[i], {"feat", "featuring"}) || i + 1 == title.name.size()) continue;
        title.name.resize(i);
        break;
    }
    if (title.name.size() > 2 && isDisc({title.name.end() - 2, title.name.end()})) title.name.resize(title.name.size() - 2);
    if (title.name.size() > 1 && title.name[0] == "the") title.name.erase(title.name.begin());
    unifyNumbers(title.name);
    for (Words& words : asides) addAbout(title, std::move(words));
    return title;
}
// "Kindred EP" as "Kindred (EP)". Not for the title of a track, which may well be "Demo Tracks Live".
Title albumTitleOf(std::string_view given) {
    Title title = titleOf(given);
    Words behind;
    while (title.name.size() > 1 && isEdition(title.name.back()) && !(title.name.back()[0] >= '0' && title.name.back()[0] <= '9')) {
        behind.insert(behind.begin(), title.name.back());
        title.name.pop_back();
    }
    if (std::ranges::any_of(behind, isRemaster) && title.name.size() > 1 && isYear(title.name.back())) title.name.pop_back();
    addAbout(title, std::move(behind));
    std::ranges::sort(title.about);
    title.about.erase(std::unique(title.about.begin(), title.about.end()), title.about.end());
    return title;
}

// Without the gaps: "AC/DC" and "ACDC", "R.E.M." and "REM"
std::string closeUp(const Words& words) { return text::join(words, ""); }

Words artistWords(std::string_view name) {
    Words words = titleOf(name).all();
    std::erase(words, "and");
    return words;
}
bool isVarious(std::string_view artist) {
    return among(closeUp(artistWords(artist)), {"variousartists", "various", "va", "verschiedeneinterpreten", "verschiedene", "artistesdivers", "variosartistas", "ruzniinterpreti", "ruzni"});
}
bool sameArtist(std::string_view a, std::string_view b) {
    Words x = artistWords(a), y = artistWords(b);
    if (closeUp(x) == closeUp(y)) return true;
    std::ranges::sort(x);
    std::ranges::sort(y);
    return x == y;
}

// One has Latin letters and the other only others: they may be the same name, written in two scripts.
bool inOtherScripts(std::string_view a, std::string_view b) {
    const auto latin = [](std::string_view s) { return std::ranges::any_of(folded(s), [](char c) { return c >= 'a' && c <= 'z'; }); };
    const auto other = [](std::string_view s) {
        const std::string f = folded(s);
        return std::ranges::any_of(lettersOf(f), [](const Letter& l) { return l.code >= 0x370 && kindOf(l.code) == Kind::Letter && !(l.code >= 0x2000 && l.code < 0x2E80); });
    };
    return (latin(a) && !latin(b) && other(b)) || (latin(b) && !latin(a) && other(a));
}

enum class Names { Same, SameByGroup, Edition, Unknown, Other };
struct Compared { Names names; std::string reason; };

Compared compareNames(const AlbumFacts& mine, const AlbumClaim& theirs) {
    if (theirs.byGroupId && mine.releaseGroupId) return {Names::SameByGroup, "The tags name this album"};
    bool unknown = theirs.artist.empty() || theirs.album.empty() || mine.album.empty() || (mine.artist.empty() && !mine.various);
    const auto unlike = [&](std::string_view a, std::string_view b) {
        if (a.empty() || b.empty()) return false;
        if (!inOtherScripts(a, b)) return true;
        unknown = true;
        return false;
    };
    const bool various = mine.various || isVarious(mine.artist);
    if (!theirs.artist.empty() && (various || !mine.artist.empty())) {
        const bool bothVarious = various && isVarious(theirs.artist), oneVarious = various != isVarious(theirs.artist);
        if (oneVarious || (!bothVarious && !sameArtist(mine.artist, theirs.artist) && unlike(mine.artist, theirs.artist)))
            return {Names::Other, "Another artist: " + theirs.artist};
    }

    const Title a = albumTitleOf(mine.album), b = albumTitleOf(theirs.album);
    const auto other = [&] { return Compared{Names::Other, "Another album: " + theirs.album}; };
    if (closeUp(a.name) != closeUp(b.name)) {
        if (unlike(mine.album, theirs.album)) return other();
    } else if (a.about != b.about) {
        for (const char* recording : {"live", "karaoke", "tribute"}) if (recordings(a.all()).contains(recording) != recordings(b.all()).contains(recording)) return other();
        const auto ownName = [](const Words& words, const Words& without) {   // "Weezer (Blue Album)" and "Weezer (Green Album)"
            return std::ranges::any_of(words, [&](const std::string& w) { return !isEdition(w) && std::ranges::find(without, w) == without.end(); });
        };
        if (ownName(a.about, b.about) && ownName(b.about, a.about)) return other();
        if (!unknown) return {Names::Edition, "Another edition: " + theirs.album};
    }
    if (unknown) return {Names::Unknown, {}};
    return {Names::Same, "Same artist and title"};
}

using Places = std::map<std::pair<int, int>, const TrackFact*>;     // by disc and number

// Nothing if a number or length is missing, or two tracks have the same place.
std::optional<Places> placesOf(const TrackList& tracks) {
    Places places;
    for (const TrackFact& t : tracks) if (t.number <= 0 || !(t.seconds > 0) || !places.emplace(std::pair(t.disc, t.number), &t).second) return std::nullopt;
    return places;
}
std::set<int> discsOf(const TrackList& tracks) {
    std::set<int> discs;
    for (const TrackFact& t : tracks) discs.insert(t.disc);
    return discs;
}
// Each disc that is there has all from its first track to its last. Then a longer album may be a set of which some discs are missing.
bool wholeDiscs(const TrackList& tracks) {
    std::map<int, std::pair<int, int>> discs;                      // count, last
    for (const TrackFact& t : tracks) {
        auto& [count, last] = discs[t.disc];
        ++count;
        last = std::max(last, t.number);
    }
    return std::ranges::all_of(discs, [](const auto& d) { return d.second.first == d.second.second; });
}

// "Money (Mad Professor mix)" is also written "(Mad Professor remix)".
void unifyMixes(Words& a, Words& b) {
    const auto isMix = [](const std::string& w) { return among(w, {"mix", "remix"}); };
    if (std::ranges::any_of(a, isMix) && std::ranges::any_of(b, isMix)) for (Words* words : {&a, &b}) std::ranges::replace_if(*words, isMix, std::string("mix"));
}

bool sameTracks(const TrackList& mine, const TrackList& theirs) {
    const std::set<int> discs = discsOf(mine);
    TrackList onMyDiscs;
    std::ranges::copy_if(theirs, std::back_inserter(onMyDiscs), [&](const TrackFact& t) { return discs.contains(t.disc); });
    const auto a = placesOf(mine), b = placesOf(onMyDiscs);
    if (!a || !b || a->size() < kFewestTracks || a->size() != b->size()) return false;
    std::size_t otherTitles = 0, otherLengths = 0, unequal = 0;
    for (const auto& [place, track] : *a) {
        const auto found = b->find(place);
        if (found == b->end()) return false;
        const double off = std::fabs(track->seconds - found->second->seconds);
        if (off > kSameLength) ++otherLengths;
        else if (off > kEqualLength) ++unequal;
        Words x = titleOf(track->title).all(), y = titleOf(found->second->title).all();
        unifyMixes(x, y);
        if (closeUp(x) == closeUp(y)) continue;
        if (recordings(x) != recordings(y)) return false;
        ++otherTitles;
    }
    // A last track with another silence at its end, or one faded earlier, makes no other album.
    const bool lengths = otherLengths == 0 || (unequal == 0 && otherLengths <= a->size() / kTracksForOneOff);
    return lengths && otherTitles <= a->size() / 5;
}

std::string counted(std::size_t n) { return text::counted(static_cast<std::int64_t>(n), "track", "tracks"); }

}  // namespace

std::string matchKey(std::string_view name) { return text::join(titleOf(name).all(), " "); }

std::optional<std::string> withoutEdition(std::string_view album) {
    const Title title = albumTitleOf(album);
    Words all = wordsIn(folded(album));
    if (all.size() > 1 && all[0] == "the") all.erase(all.begin());
    unifyNumbers(all);
    return title.name.empty() || closeUp(title.name) == closeUp(all) ? std::nullopt : std::optional(text::join(title.name, " "));
}

AlbumFacts factsOf(const TrackInfo& track) {
    return {.artist = track.albumArtist.empty() ? track.artist : track.albumArtist, .album = track.album, .various = isVarious(track.albumArtist),
            .year = track.year, .releaseId = track.releaseId, .releaseGroupId = track.releaseGroupId, .tracks = {}};
}

Match matchAlbum(const AlbumFacts& mine, const AlbumClaim& theirs, const TrackList* theirTracks) {
    if (theirs.byReleaseId) {
        const bool same = mine.releaseId && text::equalsAsciiCase(*mine.releaseId, theirs.id);
        return {same && !mine.tracks.empty() ? MatchLevel::Exact : MatchLevel::Likely, "The tags name this release"};
    }
    Compared compared = compareNames(mine, theirs);
    switch (compared.names) {
        case Names::Other: return {MatchLevel::Wrong, std::move(compared.reason)};
        case Names::Edition: case Names::Unknown: return {MatchLevel::Possible, std::move(compared.reason)};
        case Names::Same: case Names::SameByGroup: break;
    }
    if (theirTracks && sameTracks(mine.tracks, *theirTracks)) return {MatchLevel::Proved, "Same artist, title and " + counted(mine.tracks.size())};
    if (compared.names == Names::SameByGroup || mine.tracks.empty()) return {MatchLevel::Likely, std::move(compared.reason)};

    std::size_t count = static_cast<std::size_t>(std::max(theirs.trackCount, 0));
    if (theirTracks) {
        const std::set<int> discs = discsOf(mine.tracks);
        const auto there = static_cast<std::size_t>(std::ranges::count_if(*theirTracks, [&](const TrackFact& t) { return discs.contains(t.disc); }));
        count = there ? there : theirTracks->size();
    }
    const int off = std::abs(static_cast<int>(count) - static_cast<int>(mine.tracks.size()));
    if (count > 0 && off > kCloseCount) return {MatchLevel::Possible, "Same artist and title, but " + counted(count) + " instead of " + std::to_string(mine.tracks.size())};
    return {MatchLevel::Likely, theirTracks ? "Same artist and title, but not the same tracks" : std::move(compared.reason)};
}

// Unknown ones behind the close, before the far.
std::pair<int, int> editionDistance(int tracks, int year, const AlbumClaim& theirs) {
    return {tracks && theirs.trackCount ? std::abs(theirs.trackCount - tracks) : 1, year && theirs.year ? std::min(std::abs(theirs.year - year), 100) : 100};
}

bool mayBeProved(const AlbumFacts& mine, const AlbumClaim& theirs) {
    if (theirs.id.empty() || theirs.byReleaseId || mine.tracks.size() < kFewestTracks || !placesOf(mine.tracks)) return false;
    const Names names = compareNames(mine, theirs).names;
    if (names != Names::Same && names != Names::SameByGroup) return false;
    const int more = theirs.trackCount - static_cast<int>(mine.tracks.size());
    return theirs.trackCount <= 0 || std::abs(more) <= kCloseCount || (more > 0 && wholeDiscs(mine.tracks));
}

FolderVerdict judgeFolder(const FolderFacts& folder) {
    const auto no = [](std::string why) { return FolderVerdict{false, std::move(why), {}}; };
    if (folder.tooMany) return no("Too many files in this folder");
    if (folder.files.empty()) return no("No album folder");
    if (folder.fromCueSheet || std::ranges::any_of(folder.files, [](const FileFact& f) { return f.tracks != 1; })) return no("Several tracks in one file");
    if (!std::ranges::all_of(folder.files, &FileFact::readable)) return no("Some files can't be read");
    const FileFact& first = folder.files.front();
    if (std::ranges::any_of(folder.files, [](const FileFact& f) { return f.info.album.empty(); })) return no("The tags name no album");

    const std::string several = "Several albums in this folder";
    AlbumFacts album{.artist = {}, .album = first.info.album, .various = false, .year = first.year, .releaseId = first.info.releaseId, .releaseGroupId = first.info.releaseGroupId, .tracks = {}};
    const Title title = albumTitleOf(first.info.album);
    std::map<std::string, std::pair<std::size_t, std::string>> artists;   // how often, and how it is written
    bool ofTheAlbum = false;                                       // the tags name an album artist, not only the tracks'
    std::set<std::pair<int, int>> places;
    const auto keepSame = [](std::optional<std::string>& id, const std::optional<std::string>& other) { if (!id || !other || !text::equalsAsciiCase(*id, *other)) id.reset(); };
    for (const FileFact& f : folder.files) {
        const Title other = albumTitleOf(f.info.album);
        if (closeUp(other.name) != closeUp(title.name) || other.about != title.about) return no(several);
        if (f.number > 0 && !places.emplace(f.disc, f.number).second) return no(several);
        auto& [count, name] = artists[closeUp(artistWords(f.info.albumArtist))];
        if (count++ == 0) name = f.info.albumArtist;
        if (f.info.albumArtist != f.info.artist) ofTheAlbum = true;
        if (f.year != album.year) album.year = 0;
        keepSame(album.releaseId, f.info.releaseId);
        keepSame(album.releaseGroupId, f.info.releaseGroupId);
        album.tracks.push_back({.disc = f.disc, .number = f.number, .title = f.info.title, .seconds = f.seconds});
    }
    if (artists.size() > 1 && ofTheAlbum) return no(several);
    const auto most = std::ranges::max_element(artists, {}, [](const auto& a) { return a.second.first; });
    // Without an album artist some tracks may name a guest, and those of a compilation each their own.
    album.various = most->second.first * 2 <= folder.files.size() || isVarious(most->second.second);
    if (!album.various) album.artist = most->second.second;
    return {true, {}, std::move(album)};
}

JL_COMPONENT_END
