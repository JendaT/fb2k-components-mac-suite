//
//  SyncMap.cpp
//

#include "tidal/SyncMap.h"

#include "common/Text.h"
#include <algorithm>

JL_COMPONENT_BEGIN(tidal)

constexpr std::string_view kUuidToNameKey = "uuidToName";
constexpr std::string_view kNameToUuidKey = "nameToUUID";
constexpr std::string_view kUuidToGuidKey = "uuidToGUID";
constexpr std::string_view kUserIdKey = "userID";
constexpr std::string_view kNeedsPullKey = "needsPull";
constexpr std::string_view kKeptGuidsKey = "keptGUIDs";   // GUID -> "yes"

const std::string *lookUp(const TextMap &map, std::string_view key) {
    const auto found = map.find(key);
    return found == map.end() ? nullptr : &found->second;
}

TextMap SyncEntries::names() const {
    TextMap names = uuidToName;
    std::map<std::string_view, int> namesPerUuid;
    for (const auto &[name, uuid] : nameToUuid) ++namesPerUuid[uuid];
    for (const auto &[name, uuid] : nameToUuid) {
        if (namesPerUuid[uuid] == 1) names.try_emplace(uuid, name);
    }
    return names;
}

std::optional<std::string> playlistGuid(std::string_view value) {
    constexpr std::string_view pattern = "00000000-0000-0000-0000-000000000000";
    if (value.size() != pattern.size()) return std::nullopt;
    std::string guid(value);
    for (std::size_t i = 0; i < guid.size(); ++i) {
        char &c = guid[i];
        if (pattern[i] == '-' ? c == '-' : c >= '0' && c <= '9') continue;
        if (pattern[i] == '-') return std::nullopt;
        if (c >= 'a' && c <= 'f') c = static_cast<char>(c - 'a' + 'A');
        if (c < 'A' || c > 'F') return std::nullopt;
    }
    return guid == pattern ? std::nullopt : std::optional(std::move(guid));
}

void SyncMap::takeUserId(std::string_view userId) {
    if (!userId_ && !userId.empty()) userId_ = userId;
}

std::optional<std::string> SyncMap::refusal(std::string_view userId, bool push) const {
    if (userId.empty()) return "Not signed in to TIDAL";
    if (userId_ && *userId_ != userId) {
        return "The synced playlists belong to another TIDAL account. Sign in to that one to sync; nothing was changed.";
    }
    if (push && keepsFile_) {
        return "The list of synced playlists can't be read or replaced, so a push could create every playlist again. "
               "See the console; nothing was changed.";
    }
    if (push && needsPull) {
        return "The list of synced playlists could not be read. Run Pull from TIDAL first, so that a push doesn't "
               "create every playlist again; nothing was changed.";
    }
    return std::nullopt;
}

void SyncMap::setName(const std::string &name, const std::optional<std::string> &guid, const std::string &uuid) {
    if (guid) {
        kept_.erase(*guid);
        std::vector<std::string> others;
        for (const auto &[other, otherGuid] : entries_.uuidToGuid) {
            if (otherGuid == *guid && other != uuid) others.push_back(other);
        }
        for (const std::string &other : others) remove(other);
    }
    if (const std::string *previousName = lookUp(entries_.uuidToName, uuid)) {
        const auto owner = entries_.nameToUuid.find(*previousName);
        if (owner != entries_.nameToUuid.end() && owner->second == uuid) entries_.nameToUuid.erase(owner);
    }
    entries_.uuidToName[uuid] = name;
    entries_.nameToUuid[name] = uuid;
    if (guid) entries_.uuidToGuid[uuid] = *guid;
    else entries_.uuidToGuid.erase(uuid);   // the old GUID was another playlist's
}

bool SyncMap::adoptGuids(const TextMap &guidByUuid, const TextMap &newNames) {
    const TextMap names = entries_.names();
    bool added = false;
    for (const auto &[uuid, guid] : guidByUuid) {
        const std::string *name = lookUp(names, uuid);
        if (!name) name = lookUp(newNames, uuid);
        const bool isTaken = std::ranges::any_of(entries_.uuidToGuid, [&](const auto &entry) { return entry.second == guid; });
        if (entries_.uuidToGuid.contains(uuid) || !name || isTaken) continue;
        entries_.uuidToName[uuid] = *name;
        entries_.nameToUuid.try_emplace(*name, uuid);
        entries_.uuidToGuid[uuid] = guid;
        kept_.erase(guid);
        added = true;
    }
    return added;
}

void SyncMap::remove(const std::string &uuid) {
    entries_.uuidToName.erase(uuid);
    entries_.uuidToGuid.erase(uuid);
    std::erase_if(entries_.nameToUuid, [&](const auto &entry) { return entry.second == uuid; });
}

void SyncMap::unlink(const std::string &uuid) {
    const std::string *guid = lookUp(entries_.uuidToGuid, uuid);
    std::optional<std::string> kept = guid ? std::optional(*guid) : std::nullopt;
    remove(uuid);
    if (kept) kept_.insert(*std::move(kept));
}

static Json storedPairs(const TextMap &pairs) {
    Json::Object members;
    for (const auto &[key, value] : pairs) members.push_back({key, Json::string(value)});
    return Json::object(std::move(members));
}

/// The pairs of text in `value`; empty when it is no object.
static TextMap textPairs(const Json *value) {
    TextMap pairs;
    const Json::Object *object = value ? value->asObject() : nullptr;
    if (!object) return pairs;
    for (const Json::Member &member : *object) {
        if (const std::string *text = member.value.asString()) pairs.try_emplace(member.key, *text);
    }
    return pairs;
}

Json SyncMap::stored() const {
    Json out = Json::object();
    out.set(std::string(kUuidToNameKey), storedPairs(entries_.uuidToName));
    out.set(std::string(kNameToUuidKey), storedPairs(entries_.nameToUuid));
    out.set(std::string(kUuidToGuidKey), storedPairs(entries_.uuidToGuid));
    if (userId_) out.set(std::string(kUserIdKey), Json::string(*userId_));
    if (!kept_.empty()) {
        Json::Object kept;
        for (const std::string &guid : kept_) kept.push_back({guid, Json::string("yes")});
        out.set(std::string(kKeptGuidsKey), Json::object(std::move(kept)));
    }
    if (needsPull) out.set(std::string(kNeedsPullKey), Json::string("yes"));
    return out;
}

std::optional<SyncMap> SyncMap::fromStored(const Json &stored) {
    const Json *uuidToName = stored.find(kUuidToNameKey), *nameToUuid = stored.find(kNameToUuidKey);
    if (!(uuidToName && uuidToName->asObject()) && !(nameToUuid && nameToUuid->asObject())) return std::nullopt;

    SyncMap map;
    map.entries_.uuidToName = textPairs(uuidToName);
    map.entries_.nameToUuid = textPairs(nameToUuid);
    map.takeUserId(stored.stringOr(kUserIdKey));
    map.needsPull = stored.find(kNeedsPullKey) != nullptr;

    const TextMap names = map.entries_.names();
    std::map<std::string, int, std::less<>> claims;
    TextMap &guids = map.entries_.uuidToGuid;
    for (const auto &[uuid, value] : textPairs(stored.find(kUuidToGuidKey))) {
        const auto guid = playlistGuid(value);
        if (!guid || !names.contains(uuid)) continue;
        guids[uuid] = *guid;
        ++claims[*guid];
    }
    std::erase_if(guids, [&](const auto &entry) { return claims[entry.second] > 1; });
    for (const auto &[value, yes] : textPairs(stored.find(kKeptGuidsKey))) {
        const auto guid = playlistGuid(value);
        if (guid && !claims.contains(*guid)) map.kept_.insert(*guid);
    }
    return map;
}

SyncMap SyncMap::ofUnreadableFile(bool keepsFile) {
    SyncMap map;
    map.needsPull = true;
    map.keepsFile_ = keepsFile;
    return map;
}

static std::string padded(int number, std::size_t digits) {
    const std::string s = std::to_string(number);
    return s.size() < digits ? std::string(digits - s.size(), '0') + s : s;
}

std::string unreadableFileName(std::string_view fileName, const CivilTime &now) {
    return std::string(fileName) + ".unreadable-" + padded(now.date.year, 4) + padded(now.date.month, 2) +
           padded(now.date.day, 2) + "-" + padded(now.hour, 2) + padded(now.minute, 2) + padded(now.second, 2);
}

std::string unreadableFileMessage(std::string_view fileName, std::string_view reason, std::string_view movedTo,
                                  const std::optional<std::string> &moveError) {
    const std::string start =
        std::string(fileName) + " can't be read (" + std::string(reason.empty() ? "not a sync map" : reason) + ")";
    return moveError ? start + " or moved aside (" + *moveError + "); it is left as it is and nothing is saved"
                     : start + "; kept as " + std::string(movedTo);
}

JL_COMPONENT_END
