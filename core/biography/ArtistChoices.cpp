#include "biography/ArtistChoices.h"
#include "biography/BiographySettings.h"
#include "biography/MusicBrainzReply.h"
#include "biography/Names.h"
#include "biography/ReplyValues.h"
#include "common/Text.h"
#include <algorithm>
JL_COMPONENT_BEGIN(biography)
namespace {
// {"version": 1, "artists": {name: {"general": who, "albums": {album: who}}}, "pictures": {artist: {"main": id, "hidden": [ids]}}}
// who: {"mbid", "name", "note"}, without an "mbid" for none of MusicBrainz's.
constexpr std::int64_t kVersion = 1;
constexpr const char *kArtists = "artists", *kGeneral = "general", *kAlbums = "albums", *kPictures = "pictures", *kMain = "main", *kHidden = "hidden";
using Choice = ArtistChoices::Choice;

Json childOf(const Json& in, std::string_view key) {
    const Json* child = in.find(key);
    return child && child->asObject() ? *child : Json::object();
}
void put(Json& in, const std::string& key, Json child) {           // nothing empty is kept
    if (child.asObject() ? child.asObject()->empty() : !child.asArray() || child.asArray()->empty()) in.erase(key);
    else in.set(key, std::move(child));
}

Json write(const Choice& c) {
    Json out = Json::object();
    if (c.kind == Choice::Kind::NotMade) return out;
    if (c.kind == Choice::Kind::Artist) out.set("mbid", Json::string(c.artist.mbid));
    out.set("name", Json::string(c.artist.name));
    if (!c.artist.note.empty()) out.set("note", Json::string(c.artist.note));
    return out;
}

Choice choiceIn(const Json& in, std::string_view key) {
    const Json* one = in.find(key);
    if (!one || !textIn(*one, "name")) return {};
    const std::string mbid = one->stringOr("mbid");
    if (one->find("mbid") && !isMusicBrainzId(mbid)) return {};
    return {.kind = mbid.empty() ? Choice::Kind::NameOnly : Choice::Kind::Artist, .artist = {.mbid = text::lower(mbid), .name = one->stringOr("name"), .note = one->stringOr("note")}};
}

struct Pictures { std::string main; std::vector<std::string> hidden; };
Pictures picturesIn(const Json& all, const std::string& artistKey) {
    const Json its = childOf(childOf(all, kPictures), artistKey);
    Pictures out{.main = its.stringOr(kMain), .hidden = {}};
    if (const Json::Array* ids = arrayIn(its, kHidden)) for (const Json& id : *ids) if (const std::string* s = id.asString()) out.hidden.push_back(*s);
    return out;
}
void putPictures(Json& all, const std::string& artistKey, const Pictures& p) {
    Json pictures = childOf(all, kPictures), its = childOf(pictures, artistKey), ids = Json::array();
    for (const std::string& id : p.hidden) ids.push(Json::string(id));
    put(its, kHidden, std::move(ids));
    if (p.main.empty()) its.erase(kMain);
    else its.set(kMain, Json::string(p.main));
    put(pictures, artistKey, std::move(its));
    put(all, kPictures, std::move(pictures));
}

// Whether the user has said, for all albums or for one, that an artist shown by this name is none of MusicBrainz's. The name's
// pictures are that one's then. A longer credit may show it, too.
bool isNobodys(const Json& all, const std::string& key) {
    const Json artists = childOf(all, kArtists);
    for (const auto& [tagged, its] : *artists.asObject()) {
        const auto says = [&](const Choice& c) { return c.kind == Choice::Kind::NameOnly && (tagged == key || nameKey(c.artist.name) == key); };
        if (says(choiceIn(its, kGeneral))) return true;
        const Json albums = childOf(its, kAlbums);
        for (const auto& [album, who] : *albums.asObject()) if (says(choiceIn(albums, album))) return true;
    }
    return false;
}
// What was kept under the name of an artist with an ID, as far as it is this one's.
Pictures picturesByName(const Json& all, const ArtistIdentity& who) {
    const Pictures its = who.mbid ? picturesIn(all, artistKey(who.name)) : Pictures();
    return (its.main.empty() && its.hidden.empty()) || isNobodys(all, nameKey(who.name)) ? Pictures() : its;
}

bool has(const std::vector<std::string>& all, const std::string& one) { return std::ranges::find(all, one) != all.end(); }
Error unreadable() { return {ErrorKind::Denied, 0, "The corrections can't be read, so they stay as they are"}; }
}

const Json* ArtistChoices::read() const {
    if (store_.presence(kKeyChoices) == SettingsStore::Presence::Unreadable) return nullptr;
    std::string text = store_.getString(kKeyChoices, "");
    if (text_ != text) {
        all_.reset();
        const auto isWhole = [](const Json& all) {
            const auto isObject = [&](const char* key) { const Json* child = all.find(key); return !child || child->asObject(); };
            return all.intOr("version", 0) == kVersion && isObject(kArtists) && isObject(kPictures);
        };
        if (text.empty()) all_ = Json::object();
        else if (auto json = parseJson(text); json && isWhole(json.value())) all_ = std::move(json.value());
        text_ = std::move(text);
    }
    return all_ ? &*all_ : nullptr;
}

bool ArtistChoices::writable() const { return read() != nullptr; }

Status ArtistChoices::write(Json all) {
    const bool isEmpty = childOf(all, kArtists).asObject()->empty() && childOf(all, kPictures).asObject()->empty();
    all.set("version", Json::integer(kVersion));
    if (isEmpty) store_.erase(kKeyChoices);
    else store_.setString(kKeyChoices, writeJson(all, {.escapeSlashes = false}));
    return std::monostate();
}

Status ArtistChoices::forgetAll() {
    store_.erase(kKeyChoices);
    return std::monostate();
}

// ---- Who it is

Choice ArtistChoices::chosen(const std::string& nameKey, const std::string& albumKey) const {
    const Json* all = read();
    if (!all) return {};
    const Json its = childOf(childOf(*all, kArtists), nameKey);
    const Choice album = albumKey.empty() ? Choice() : choiceIn(childOf(its, kAlbums), albumKey);
    return album.kind == Choice::Kind::NotMade ? choiceIn(its, kGeneral) : album;
}

bool ArtistChoices::hasForAlbum(const std::string& nameKey, const std::string& albumKey) const {
    const Json* all = read();
    return all && !albumKey.empty() && choiceIn(childOf(childOf(childOf(*all, kArtists), nameKey), kAlbums), albumKey).kind != Choice::Kind::NotMade;
}

Status ArtistChoices::choose(const std::string& nameKey, const std::optional<std::string>& albumKey, const Choice& choice) {
    const Json* now = read();
    if (!now) return unreadable();
    Json all = *now, artists = childOf(all, kArtists), its = childOf(artists, nameKey);
    if (albumKey) {
        Json albums = childOf(its, kAlbums);
        put(albums, *albumKey, biography::write(choice));
        put(its, kAlbums, std::move(albums));
    } else {
        put(its, kGeneral, biography::write(choice));
    }
    put(artists, nameKey, std::move(its));
    put(all, kArtists, std::move(artists));
    return write(std::move(all));
}

// ---- Pictures

template <class Change> Status ArtistChoices::changePictures(const std::string& artistKey, Change change) {
    const Json* now = read();
    if (!now) return unreadable();
    Json all = *now;
    Pictures its = picturesIn(all, artistKey);
    change(its);
    putPictures(all, artistKey, its);
    return write(std::move(all));
}

Status ArtistChoices::hide(const std::string& artistKey, const std::string& pictureId, bool hidden) {
    return changePictures(artistKey, [&](Pictures& its) {
        std::erase(its.hidden, pictureId);
        if (hidden) its.hidden.push_back(pictureId);
        if (hidden && its.main == pictureId) its.main.clear();
    });
}

Status ArtistChoices::makeMain(const std::string& artistKey, const std::string& pictureId) {
    return changePictures(artistKey, [&](Pictures& its) { its.main = pictureId; });
}

Status ArtistChoices::showHidden(const ArtistIdentity& who) {
    const Status first = changePictures(who.key(), [](Pictures& its) { its.hidden.clear(); });
    return first && !picturesByName(*read(), who).hidden.empty() ? changePictures(artistKey(who.name), [](Pictures& its) { its.hidden.clear(); }) : first;
}

Status ArtistChoices::takeBackMain(const ArtistIdentity& who) {
    const Status first = changePictures(who.key(), [](Pictures& its) { its.main.clear(); });
    return first && !picturesByName(*read(), who).main.empty() ? changePictures(artistKey(who.name), [](Pictures& its) { its.main.clear(); }) : first;
}

Status ArtistChoices::adopt(const std::string& nameKey, const std::string& mbid) {
    const Json* now = read();
    if (!now) return unreadable();
    const std::string from = "name:" + nameKey, to = text::lower(mbid);
    const Pictures old = picturesIn(*now, from);
    if ((old.main.empty() && old.hidden.empty()) || isNobodys(*now, nameKey)) return std::monostate();
    Json all = *now;
    Pictures its = picturesIn(all, to);
    for (const std::string& id : old.hidden) if (!has(its.hidden, id) && id != its.main) its.hidden.push_back(id);
    if (its.main.empty() && !has(its.hidden, old.main)) its.main = old.main;
    putPictures(all, from, {});
    putPictures(all, to, its);
    return write(std::move(all));
}

ArtistChoices::Applied ArtistChoices::applied(const ArtistIdentity& who, std::vector<ArtistImage> images) const {
    Applied out{.images = std::move(images)};
    const Json* all = read();
    if (!all) return out;
    const Pictures byId = picturesIn(*all, who.key()), byName = picturesByName(*all, who);
    if (byId.main.empty() && byId.hidden.empty() && byName.main.empty() && byName.hidden.empty()) return out;
    // The ID's own main picture shows even if it is hidden under the name.
    out.hasHidden = std::erase_if(out.images, [&](const ArtistImage& i) {
        const std::string id = pictureId(i);
        return has(byId.hidden, id) || (has(byName.hidden, id) && id != byId.main);
    }) > 0;
    const std::string& main = byId.main.empty() ? byName.main : byId.main;
    const auto first = main.empty() ? out.images.end() : std::ranges::find(out.images, main, pictureId);
    out.hasMain = first != out.images.end();
    if (out.hasMain) std::rotate(out.images.begin(), first, first + 1);
    return out;
}
JL_COMPONENT_END
