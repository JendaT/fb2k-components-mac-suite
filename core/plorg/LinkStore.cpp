//
//  LinkStore.cpp
//  foo_plorg
//
//  plorg_links.json. See LinkStore.h.
//

#include "plorg/LinkStore.h"

#include "common/Json.h"
#include "common/Path.h"
#include "common/Text.h"

#include <utility>

JL_COMPONENT_BEGIN(plorg)

namespace {

std::string fileName(const std::string &path) {
    return std::string(path::fileName(path));
}

ByteView bytesOf(const std::string &s) {
    return ByteView((const uint8_t *)s.data(), s.size());
}

// --- Files -----------------------------------------------------------------

enum class FileRead { Ok, Missing, Failed };

FileRead readWholeFile(Files &files, const std::string &path, std::string &text, std::string &err) {
    const Result<Bytes> bytes = files.read(path);
    if (bytes) {
        text.assign(bytes.value().begin(), bytes.value().end());
        return FileRead::Ok;
    }
    if (bytes.error().kind == ErrorKind::NotFound) return FileRead::Missing;
    const char *what = bytes.error().kind == ErrorKind::Denied ? "cannot open " : "cannot read ";
    err = what + fileName(path) + ": " + reasonOf(bytes.error());
    return FileRead::Failed;
}

bool replaceFile(Files &files, PlorgDisk &disk, const std::string &path, const std::string &text, std::string &err) {
    const std::string temp = path + ".tmp";
    WriteOptions options;
    options.atomic = false;
    options.flush = true;
    const Status written = files.write(temp, bytesOf(text), options);
    const Status replaced = written ? disk.replace(temp, path) : written;
    if (replaced) return true;
    err = written ? "cannot replace " + fileName(path) : "cannot write " + fileName(temp);
    err += ": " + reasonOf(replaced.error());
    const Result<FileInfo> left = files.stat(temp, false);
    if (left && left.value().type == FileInfo::Type::File) files.remove(temp);
    return false;
}

// Moves a damaged file out of the way without overwriting an earlier one.
// Returns what to tell the user.
std::string moveAside(Files &files, const std::string &path) {
    std::string target;
    for (int i = 1; i < 1000; i++) {
        target = path + ".bad" + (i > 1 ? std::to_string(i) : "");
        const Result<FileInfo> taken = files.stat(target, false);
        if (!taken && taken.error().kind == ErrorKind::NotFound) break;
        target.clear();
    }
    if (target.empty() || !files.rename(path, target, false)) return "it could not be moved aside";
    return "kept as " + fileName(target);
}

// --- JSON to values --------------------------------------------------------

// A byte order mark at the start of a text is no part of it, as in decodeLikeNSString().
bool toString(const Json &value, std::string &out) {
    const std::string *s = value.asString();
    if (s) out = text::decodeLikeNSString(*s).value_or(*s);
    return s != nullptr;
}

// Reads the known fields of one JSON object. A missing field keeps its
// default; one of the wrong type is remembered in `problem`.
class FieldReader {
public:
    FieldReader(const Json &object, std::string name) : _object(object), _name(std::move(name)) {}

    std::string problem;

    void string(const char *key, std::string &out) {
        const Json *value = _object.find(key);
        if (value && !toString(*value, out)) complain(key);
    }
    void flag(const char *key, bool &out) {
        const Json *value = _object.find(key);
        if (!value) return;
        if (const auto number = value->numberAsDouble()) out = *number != 0;
        else complain(key);
    }
    void number(const char *key, int64_t &out) {
        const Json *value = _object.find(key);
        if (!value) return;
        if (const auto number = value->numberAsInt()) out = *number;
        else complain(key);
    }
    void strings(const char *key, std::vector<std::string> &out) {
        const Json::Array *values = list(key);
        if (!values) return;
        for (const Json &value : *values) {
            std::string s;
            if (!toString(value, s)) return complain(key);
            out.push_back(std::move(s));
        }
    }
    void items(const char *key, std::vector<LinkBaseItem> &out) {
        const Json::Array *values = list(key);
        if (!values) return;
        out.reserve(values->size());
        for (const Json &value : *values) {
            LinkBaseItem item;
            const Json::Array *pair = value.asArray();
            if (!pair || pair->size() != 2 || !toString((*pair)[0], item.id) || !toString((*pair)[1], item.native)) {
                return complain(key);
            }
            out.push_back(std::move(item));
        }
    }
    void require(const char *key, bool present) {
        if (!present) complain(key);
    }
    bool has(const char *key) const { return _object.find(key) != nullptr; }

private:
    const Json::Array *list(const char *key) {
        const Json *value = _object.find(key);
        if (value && !value->asArray()) complain(key);
        return value ? value->asArray() : nullptr;
    }
    void complain(const char *key) {
        if (problem.empty()) problem = _name + ": bad or missing \"" + key + "\"";
    }

    const Json &_object;
    const std::string _name;
};

bool readLink(const Json &value, size_t index, LinkRecord &link, std::string &problem) {
    const std::string name = "link " + std::to_string(index + 1);
    if (!value.asObject()) {
        problem = name + " is not an object";
        return false;
    }
    FieldReader r(value, name);
    r.string("linkId", link.linkId);
    r.string("kind", link.kind);
    r.string("hubGuid", link.hubGuid);
    r.string("hubName", link.hubName);
    r.string("remoteId", link.remoteId);
    r.string("remotePath", link.remotePath);
    r.string("remoteName", link.remoteName);
    r.string("state", link.state);
    r.strings("createFolderPath", link.createFolderPath);
    r.string("firstSync", link.firstSync);
    r.items("baseHub", link.baseHub);
    r.items("baseRemote", link.baseRemote);
    r.strings("refused", link.refused);
    r.strings("approvedRemovals", link.approvedRemovals);
    r.string("skipped", link.skipped);
    r.flag("preWriteValid", link.preWriteValid);
    r.flag("preWriteDoubtful", link.preWriteDoubtful);
    r.strings("preWriteRemote", link.preWriteRemote);
    r.items("preWriteBaseHub", link.preWriteBaseHub);
    r.items("preWriteBaseRemote", link.preWriteBaseRemote);
    r.number("preWriteTime", link.preWriteTime);
    r.flag("lostWrite", link.lostWrite);
    r.string("remoteStamp", link.remoteStamp);
    r.number("lastSync", link.lastSync);
    // Without these a link is no link; and a lost base is not an empty one:
    // it would bring back every track that was removed since.
    r.require("linkId", !link.linkId.empty());
    r.require("kind", !link.kind.empty());
    r.require("hubGuid", !link.hubGuid.empty());
    r.require("baseHub", r.has("baseHub"));
    r.require("baseRemote", r.has("baseRemote"));
    problem = r.problem;
    return problem.empty();
}

bool readMatches(const Json *value, std::map<std::string, LinkMatch> &matches, std::string &problem) {
    if (!value) return true;
    const Json::Object *object = value->asObject();
    if (!object) {
        problem = "\"matches\" is not an object";
        return false;
    }
    for (const Json::Member &member : *object) {
        if (!member.value.asObject()) {
            problem = "a match is not an object";
            return false;
        }
        LinkMatch match;
        FieldReader r(member.value, "match of " + member.key);
        r.string("id", match.id);
        r.string("how", match.how);
        r.flag("confirmed", match.confirmed);
        if (!r.problem.empty()) {
            problem = r.problem;
            return false;
        }
        matches[member.key] = std::move(match);
    }
    return true;
}

// The file's JSON object and the profile it belongs to.
bool parseDocument(const std::string &text, Json &document, std::string &profile, std::string &problem) {
    if (text.empty()) {
        problem = "it is empty";
        return false;
    }
    Result<Json> parsed = parseJson(text::decodeLikeNSString(text).value_or(text));
    if (!parsed || !parsed.value().asObject()) {
        problem = parsed ? "it is not a JSON object" : parsed.error().message;
        return false;
    }
    document = std::move(parsed.value());
    const Json *owner = document.find("profile");
    if (!owner || !toString(*owner, profile) || profile.empty()) {
        problem = "it does not say which profile it belongs to";
        return false;
    }
    return true;
}

bool readDocument(const Json &document, LinkStoreData &data, std::string &problem) {
    FieldReader r(document, "the file");
    r.flag("sessionRunning", data.sessionRunning);
    if (!r.problem.empty()) {
        problem = r.problem;
        return false;
    }
    const Json *links = document.find("links");
    if (!links || !links->asArray()) {
        problem = "it has no list of links";
        return false;
    }
    for (const Json &value : *links->asArray()) {
        LinkRecord link;
        if (!readLink(value, data.links.size(), link, problem)) return false;
        data.links.push_back(std::move(link));
    }
    return readMatches(document.find("matches"), data.matches, problem);
}

// --- Values to JSON --------------------------------------------------------

// Remembers the first string that is not valid UTF-8, which JSON can't hold.
class ValueWriter {
public:
    std::string problem;

    std::string text(const std::string &s) {
        if (auto decoded = text::decodeLikeNSString(s)) return std::move(*decoded);
        if (problem.empty()) problem = "not valid UTF-8: " + s;
        return "";
    }
    Json string(const std::string &s) { return Json::string(text(s)); }
    Json strings(const std::vector<std::string> &list) {
        Json::Array out;
        out.reserve(list.size());
        for (const std::string &s : list) out.push_back(string(s));
        return Json::array(std::move(out));
    }
    Json items(const std::vector<LinkBaseItem> &list) {
        Json::Array out;
        out.reserve(list.size());
        for (const LinkBaseItem &item : list) {
            Json::Array pair;
            pair.push_back(string(item.id));
            pair.push_back(string(item.native));
            out.push_back(Json::array(std::move(pair)));
        }
        return Json::array(std::move(out));
    }

    void link(const LinkRecord &link, Json &out) {
        out.set("linkId", string(link.linkId));
        out.set("kind", string(link.kind));
        out.set("hubGuid", string(link.hubGuid));
        out.set("hubName", string(link.hubName));
        out.set("remoteId", string(link.remoteId));
        out.set("remotePath", string(link.remotePath));
        out.set("remoteName", string(link.remoteName));
        out.set("state", string(link.state));
        out.set("createFolderPath", strings(link.createFolderPath));
        out.set("firstSync", string(link.firstSync));
        out.set("baseHub", items(link.baseHub));
        out.set("baseRemote", items(link.baseRemote));
        out.set("refused", strings(link.refused));
        out.set("approvedRemovals", strings(link.approvedRemovals));
        out.set("skipped", string(link.skipped));
        out.set("preWriteValid", Json::boolean(link.preWriteValid));
        out.set("preWriteDoubtful", Json::boolean(link.preWriteDoubtful));
        out.set("preWriteRemote", strings(link.preWriteRemote));
        out.set("preWriteBaseHub", items(link.preWriteBaseHub));
        out.set("preWriteBaseRemote", items(link.preWriteBaseRemote));
        out.set("preWriteTime", Json::integer(link.preWriteTime));
        out.set("lostWrite", Json::boolean(link.lostWrite));
        out.set("remoteStamp", string(link.remoteStamp));
        out.set("lastSync", Json::integer(link.lastSync));
    }

    Json matches(const std::map<std::string, LinkMatch> &all) {
        std::map<std::string, Json> byKey;  // two keys can be one when decoded; the last one stays
        for (const auto &match : all) {
            Json object = Json::object();
            const std::string key = text(match.first);
            object.set("id", string(match.second.id));
            object.set("how", string(match.second.how));
            object.set("confirmed", Json::boolean(match.second.confirmed));
            byKey[key] = std::move(object);
        }
        Json::Object out;
        out.reserve(byKey.size());
        for (auto &match : byKey) out.push_back({match.first, std::move(match.second)});
        return Json::object(std::move(out));
    }
};

// The links of the file being replaced, by linkId.
std::map<std::string, Json> linksById(const Json &document) {
    std::map<std::string, Json> out;
    const Json *links = document.find("links");
    if (!links || !links->asArray()) return out;
    for (const Json &link : *links->asArray()) {
        const Json *linkId = link.find("linkId");
        if (linkId && linkId->asString()) out[*linkId->asString()] = link;
    }
    return out;
}

} // namespace

LinkLoad loadLinks(Files &files, const std::string &path, const std::string &profilePath, LinkStoreData &data,
                   std::string &err) {
    data = LinkStoreData();
    err.clear();

    std::string text;
    switch (readWholeFile(files, path, text, err)) {
        case FileRead::Ok: break;
        case FileRead::Missing: return LinkLoad::Empty;
        case FileRead::Failed: return LinkLoad::Damaged;
    }

    Json document;
    std::string profile, problem;
    LinkStoreData read;
    bool usable = parseDocument(text, document, profile, problem);
    if (usable && profile != profilePath) {
        err = fileName(path) + " belongs to another profile (" + profile + ")";
        return LinkLoad::OtherProfile;
    }
    usable = usable && readDocument(document, read, problem);
    if (!usable) {
        err = fileName(path) + " is damaged (" + problem + "); " + moveAside(files, path);
        return LinkLoad::Damaged;
    }
    data = std::move(read);
    return LinkLoad::Ok;
}

bool saveLinks(Files &files, PlorgDisk &disk, const std::string &path, const std::string &profilePath,
               const LinkStoreData &data, std::string &err) {
    err.clear();

    // Starting from what is there keeps fields this version doesn't know.
    std::string oldText;
    Json document = Json::object();
    switch (readWholeFile(files, path, oldText, err)) {
        case FileRead::Missing: break;
        case FileRead::Failed: return false;
        case FileRead::Ok: {
            std::string profile, problem;
            LinkStoreData old;
            bool usable = parseDocument(oldText, document, profile, problem);
            if (usable && profile != profilePath) {
                err = fileName(path) + " belongs to another profile (" + profile + "); not replaced";
                return false;
            }
            if (!usable || !readDocument(document, old, problem)) {
                err = fileName(path) + " is damaged (" + problem + "); not replaced";
                return false;
            }
            break;
        }
    }

    ValueWriter writer;
    if (!document.find("version")) document.set("version", Json::integer(1));
    document.set("profile", writer.string(profilePath));
    document.set("sessionRunning", Json::boolean(data.sessionRunning));

    const std::map<std::string, Json> oldLinks = linksById(document);
    Json::Array links;
    links.reserve(data.links.size());
    for (const LinkRecord &link : data.links) {
        const auto old = oldLinks.find(writer.text(link.linkId));
        Json object = old == oldLinks.end() ? Json::object() : old->second;
        writer.link(link, object);
        links.push_back(std::move(object));
    }
    document.set("links", Json::array(std::move(links)));
    document.set("matches", writer.matches(data.matches));

    if (!writer.problem.empty()) {
        err = "cannot save the playlist links: " + writer.problem;
        return false;
    }
    JsonWriteOptions options;
    options.escapeSlashes = false;
    return replaceFile(files, disk, path, writeJson(document, options), err);
}

JL_COMPONENT_END
