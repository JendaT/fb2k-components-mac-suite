//
//  LinkStore.mm
//  foo_plorg_mac
//
//  plorg_links.json. See LinkStore.h.
//

#include "LinkStore.h"

#import <Foundation/Foundation.h>

#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

#include <cerrno>
#include <cstdio>
#include <cstring>

namespace plorg_link JL_HIDDEN {

namespace {

std::string fileName(const std::string &path) {
    size_t slash = path.rfind('/');
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

// --- Files -----------------------------------------------------------------

enum class FileRead { Ok, Missing, Failed };

FileRead readWholeFile(const std::string &path, NSMutableData *bytes, std::string &err) {
    int fd = open(path.c_str(), O_RDONLY | O_CLOEXEC);
    if (fd < 0) {
        if (errno == ENOENT) return FileRead::Missing;
        err = "cannot open " + fileName(path) + ": " + strerror(errno);
        return FileRead::Failed;
    }
    char buffer[65536];
    for (;;) {
        ssize_t n = read(fd, buffer, sizeof(buffer));
        if (n == 0) break;
        if (n < 0) {
            if (errno == EINTR) continue;
            err = "cannot read " + fileName(path) + ": " + strerror(errno);
            close(fd);
            return FileRead::Failed;
        }
        [bytes appendBytes:buffer length:(NSUInteger)n];
    }
    close(fd);
    return FileRead::Ok;
}

bool writeAndFlush(int fd, NSData *bytes) {
    const char *p = (const char *)bytes.bytes;
    size_t left = bytes.length;
    while (left > 0) {
        ssize_t n = write(fd, p, left);
        if (n < 0) {
            if (errno == EINTR) continue;
            return false;
        }
        p += n;
        left -= (size_t)n;
    }
    // Not every file system has F_FULLFSYNC.
    return fcntl(fd, F_FULLFSYNC) == 0 || fsync(fd) == 0;
}

bool replaceFile(const std::string &path, NSData *bytes, std::string &err) {
    const std::string temp = path + ".tmp";
    int fd = open(temp.c_str(), O_WRONLY | O_CREAT | O_TRUNC | O_CLOEXEC, 0644);
    if (fd < 0) {
        err = "cannot write " + fileName(temp) + ": " + strerror(errno);
        return false;
    }
    bool written = writeAndFlush(fd, bytes);
    int writeError = errno;
    if (close(fd) != 0 && written) {
        written = false;
        writeError = errno;
    }
    if (!written) {
        err = "cannot write " + fileName(temp) + ": " + strerror(writeError);
        unlink(temp.c_str());
        return false;
    }
    if (rename(temp.c_str(), path.c_str()) != 0) {
        err = "cannot replace " + fileName(path) + ": " + strerror(errno);
        unlink(temp.c_str());
        return false;
    }
    return true;
}

// Moves a damaged file out of the way without overwriting an earlier one.
// Returns what to tell the user.
std::string moveAside(const std::string &path) {
    std::string target;
    for (int i = 1; i < 1000; i++) {
        target = path + ".bad" + (i > 1 ? std::to_string(i) : "");
        struct stat st;
        if (lstat(target.c_str(), &st) != 0 && errno == ENOENT) break;
        target.clear();
    }
    if (target.empty() || rename(path.c_str(), target.c_str()) != 0) {
        return "it could not be moved aside";
    }
    return "kept as " + fileName(target);
}

// --- JSON to values --------------------------------------------------------

bool toString(id value, std::string &out) {
    if (![value isKindOfClass:[NSString class]]) return false;
    NSData *utf8 = [(NSString *)value dataUsingEncoding:NSUTF8StringEncoding];
    if (!utf8) return false;
    out.assign((const char *)utf8.bytes, utf8.length);
    return true;
}

// Reads the known fields of one JSON object. A missing field keeps its
// default; one of the wrong type is remembered in `problem`.
class FieldReader {
public:
    FieldReader(NSDictionary *object, std::string name) : object_(object), name_(std::move(name)) {}

    std::string problem;

    void string(NSString *key, std::string &out) {
        id value = object_[key];
        if (value && !toString(value, out)) complain(key);
    }
    void flag(NSString *key, bool &out) {
        id value = object_[key];
        if (!value) return;
        if ([value isKindOfClass:[NSNumber class]]) out = [value boolValue];
        else complain(key);
    }
    void number(NSString *key, int64_t &out) {
        id value = object_[key];
        if (!value) return;
        if ([value isKindOfClass:[NSNumber class]]) out = [value longLongValue];
        else complain(key);
    }
    void strings(NSString *key, std::vector<std::string> &out) {
        for (id value in list(key)) {
            std::string s;
            if (!toString(value, s)) return complain(key);
            out.push_back(std::move(s));
        }
    }
    void items(NSString *key, std::vector<LinkBaseItem> &out) {
        for (id value in list(key)) {
            LinkBaseItem item;
            NSArray *pair = [value isKindOfClass:[NSArray class]] ? value : nil;
            if (pair.count != 2 || !toString(pair[0], item.id) || !toString(pair[1], item.native)) {
                return complain(key);
            }
            out.push_back(std::move(item));
        }
    }
    void require(NSString *key, bool present) {
        if (!present) complain(key);
    }
    bool has(NSString *key) const { return object_[key] != nil; }

private:
    NSArray *list(NSString *key) {
        id value = object_[key];
        if (!value || [value isKindOfClass:[NSArray class]]) return value;
        complain(key);
        return nil;
    }
    void complain(NSString *key) {
        if (problem.empty()) problem = name_ + ": bad or missing \"" + key.UTF8String + "\"";
    }

    NSDictionary *object_;
    std::string name_;
};

bool readLink(id value, size_t index, LinkRecord &link, std::string &problem) {
    const std::string name = "link " + std::to_string(index + 1);
    if (![value isKindOfClass:[NSDictionary class]]) {
        problem = name + " is not an object";
        return false;
    }
    FieldReader r((NSDictionary *)value, name);
    r.string(@"linkId", link.linkId);
    r.string(@"kind", link.kind);
    r.string(@"hubGuid", link.hubGuid);
    r.string(@"hubName", link.hubName);
    r.string(@"remoteId", link.remoteId);
    r.string(@"remotePath", link.remotePath);
    r.string(@"remoteName", link.remoteName);
    r.string(@"state", link.state);
    r.strings(@"createFolderPath", link.createFolderPath);
    r.string(@"firstSync", link.firstSync);
    r.items(@"baseHub", link.baseHub);
    r.items(@"baseRemote", link.baseRemote);
    r.strings(@"refused", link.refused);
    r.strings(@"approvedRemovals", link.approvedRemovals);
    r.string(@"skipped", link.skipped);
    r.flag(@"preWriteValid", link.preWriteValid);
    r.flag(@"preWriteDoubtful", link.preWriteDoubtful);
    r.strings(@"preWriteRemote", link.preWriteRemote);
    r.items(@"preWriteBaseHub", link.preWriteBaseHub);
    r.items(@"preWriteBaseRemote", link.preWriteBaseRemote);
    r.number(@"preWriteTime", link.preWriteTime);
    r.flag(@"lostWrite", link.lostWrite);
    r.string(@"remoteStamp", link.remoteStamp);
    r.number(@"lastSync", link.lastSync);
    // Without these a link is no link; and a lost base is not an empty one:
    // it would bring back every track that was removed since.
    r.require(@"linkId", !link.linkId.empty());
    r.require(@"kind", !link.kind.empty());
    r.require(@"hubGuid", !link.hubGuid.empty());
    r.require(@"baseHub", r.has(@"baseHub"));
    r.require(@"baseRemote", r.has(@"baseRemote"));
    problem = r.problem;
    return problem.empty();
}

bool readMatches(id value, std::map<std::string, LinkMatch> &matches, std::string &problem) {
    if (!value) return true;
    if (![value isKindOfClass:[NSDictionary class]]) {
        problem = "\"matches\" is not an object";
        return false;
    }
    NSDictionary *object = value;
    for (NSString *key in object) {
        std::string native;
        if (!toString(key, native) || ![object[key] isKindOfClass:[NSDictionary class]]) {
            problem = "a match is not an object";
            return false;
        }
        LinkMatch match;
        FieldReader r(object[key], "match of " + native);
        r.string(@"id", match.id);
        r.string(@"how", match.how);
        r.flag(@"confirmed", match.confirmed);
        if (!r.problem.empty()) {
            problem = r.problem;
            return false;
        }
        matches[native] = std::move(match);
    }
    return true;
}

// The file's JSON object and the profile it belongs to.
bool parseDocument(NSData *bytes, NSDictionary *__strong &document, std::string &profile,
                   std::string &problem) {
    NSError *error = nil;
    id parsed = bytes.length > 0 ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:&error]
                                 : nil;
    if (![parsed isKindOfClass:[NSDictionary class]]) {
        NSString *why = error.userInfo[NSDebugDescriptionErrorKey] ?: error.localizedDescription;
        problem = bytes.length == 0 ? "it is empty" : why ? why.UTF8String : "it is not a JSON object";
        return false;
    }
    document = parsed;
    if (!toString(document[@"profile"], profile) || profile.empty()) {
        problem = "it does not say which profile it belongs to";
        return false;
    }
    return true;
}

bool readDocument(NSDictionary *document, LinkStoreData &data, std::string &problem) {
    FieldReader r(document, "the file");
    r.flag(@"sessionRunning", data.sessionRunning);
    if (!r.problem.empty()) {
        problem = r.problem;
        return false;
    }
    id links = document[@"links"];
    if (![links isKindOfClass:[NSArray class]]) {
        problem = "it has no list of links";
        return false;
    }
    for (id value in (NSArray *)links) {
        LinkRecord link;
        if (!readLink(value, data.links.size(), link, problem)) return false;
        data.links.push_back(std::move(link));
    }
    return readMatches(document[@"matches"], data.matches, problem);
}

// --- Values to JSON --------------------------------------------------------

// Remembers the first string that is not valid UTF-8, which JSON can't hold.
class JSONWriter {
public:
    std::string problem;

    NSString *string(const std::string &s) {
        NSString *out = [[NSString alloc] initWithBytes:s.data() length:s.size()
                                               encoding:NSUTF8StringEncoding];
        if (out) return out;
        if (problem.empty()) problem = "not valid UTF-8: " + s;
        return @"";
    }
    NSArray *strings(const std::vector<std::string> &list) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:list.size()];
        for (const std::string &s : list) [out addObject:string(s)];
        return out;
    }
    NSArray *items(const std::vector<LinkBaseItem> &list) {
        NSMutableArray *out = [NSMutableArray arrayWithCapacity:list.size()];
        for (const LinkBaseItem &item : list) [out addObject:@[ string(item.id), string(item.native) ]];
        return out;
    }

    void link(const LinkRecord &link, NSMutableDictionary *out) {
        out[@"linkId"] = string(link.linkId);
        out[@"kind"] = string(link.kind);
        out[@"hubGuid"] = string(link.hubGuid);
        out[@"hubName"] = string(link.hubName);
        out[@"remoteId"] = string(link.remoteId);
        out[@"remotePath"] = string(link.remotePath);
        out[@"remoteName"] = string(link.remoteName);
        out[@"state"] = string(link.state);
        out[@"createFolderPath"] = strings(link.createFolderPath);
        out[@"firstSync"] = string(link.firstSync);
        out[@"baseHub"] = items(link.baseHub);
        out[@"baseRemote"] = items(link.baseRemote);
        out[@"refused"] = strings(link.refused);
        out[@"approvedRemovals"] = strings(link.approvedRemovals);
        out[@"skipped"] = string(link.skipped);
        out[@"preWriteValid"] = @(link.preWriteValid);
        out[@"preWriteDoubtful"] = @(link.preWriteDoubtful);
        out[@"preWriteRemote"] = strings(link.preWriteRemote);
        out[@"preWriteBaseHub"] = items(link.preWriteBaseHub);
        out[@"preWriteBaseRemote"] = items(link.preWriteBaseRemote);
        out[@"preWriteTime"] = @(link.preWriteTime);
        out[@"lostWrite"] = @(link.lostWrite);
        out[@"remoteStamp"] = string(link.remoteStamp);
        out[@"lastSync"] = @(link.lastSync);
    }
};

// The links of the file being replaced, by linkId.
NSDictionary<NSString *, NSDictionary *> *linksById(NSDictionary *document) {
    NSMutableDictionary<NSString *, NSDictionary *> *out = [NSMutableDictionary dictionary];
    id links = document[@"links"];
    if (![links isKindOfClass:[NSArray class]]) return out;
    for (id link in (NSArray *)links) {
        if (![link isKindOfClass:[NSDictionary class]]) continue;
        id linkId = link[@"linkId"];
        if ([linkId isKindOfClass:[NSString class]]) out[linkId] = link;
    }
    return out;
}

} // namespace

LinkLoad loadLinks(const std::string &path, const std::string &profilePath, LinkStoreData &data,
                   std::string &err) {
    @autoreleasepool {
        data = LinkStoreData();
        err.clear();

        NSMutableData *bytes = [NSMutableData data];
        switch (readWholeFile(path, bytes, err)) {
            case FileRead::Ok: break;
            case FileRead::Missing: return LinkLoad::Empty;
            case FileRead::Failed: return LinkLoad::Damaged;
        }

        NSDictionary *document = nil;
        std::string profile, problem;
        LinkStoreData read;
        bool usable = parseDocument(bytes, document, profile, problem);
        if (usable && profile != profilePath) {
            err = fileName(path) + " belongs to another profile (" + profile + ")";
            return LinkLoad::OtherProfile;
        }
        usable = usable && readDocument(document, read, problem);
        if (!usable) {
            err = fileName(path) + " is damaged (" + problem + "); " + moveAside(path);
            return LinkLoad::Damaged;
        }
        data = std::move(read);
        return LinkLoad::Ok;
    }
}

bool saveLinks(const std::string &path, const std::string &profilePath, const LinkStoreData &data,
               std::string &err) {
    @autoreleasepool {
        err.clear();

        NSMutableData *oldBytes = [NSMutableData data];
        NSDictionary *oldDocument = nil;
        switch (readWholeFile(path, oldBytes, err)) {
            case FileRead::Missing: break;
            case FileRead::Failed: return false;
            case FileRead::Ok: {
                std::string profile, problem;
                LinkStoreData old;
                bool usable = parseDocument(oldBytes, oldDocument, profile, problem);
                if (usable && profile != profilePath) {
                    err = fileName(path) + " belongs to another profile (" + profile + "); not replaced";
                    return false;
                }
                if (!usable || !readDocument(oldDocument, old, problem)) {
                    err = fileName(path) + " is damaged (" + problem + "); not replaced";
                    return false;
                }
                break;
            }
        }

        // Starting from what is there keeps fields this version doesn't know.
        JSONWriter writer;
        NSMutableDictionary *document =
            oldDocument ? [oldDocument mutableCopy] : [NSMutableDictionary dictionary];
        if (!document[@"version"]) document[@"version"] = @1;
        document[@"profile"] = writer.string(profilePath);
        document[@"sessionRunning"] = @(data.sessionRunning);

        NSDictionary<NSString *, NSDictionary *> *oldLinks = linksById(oldDocument);
        NSMutableArray *links = [NSMutableArray arrayWithCapacity:data.links.size()];
        for (const LinkRecord &link : data.links) {
            NSDictionary *old = oldLinks[writer.string(link.linkId)];
            NSMutableDictionary *object = old ? [old mutableCopy] : [NSMutableDictionary dictionary];
            writer.link(link, object);
            [links addObject:object];
        }
        document[@"links"] = links;

        NSMutableDictionary *matches = [NSMutableDictionary dictionary];
        for (const auto &match : data.matches) {
            matches[writer.string(match.first)] = @{
                @"id": writer.string(match.second.id),
                @"how": writer.string(match.second.how),
                @"confirmed": @(match.second.confirmed),
            };
        }
        document[@"matches"] = matches;

        if (!writer.problem.empty()) {
            err = "cannot save the playlist links: " + writer.problem;
            return false;
        }
        NSError *error = nil;
        NSData *bytes = [NSJSONSerialization dataWithJSONObject:document
                                                        options:NSJSONWritingWithoutEscapingSlashes
                                                          error:&error];
        if (!bytes) {
            err = std::string("cannot save the playlist links: ") +
                  (error.localizedDescription.UTF8String ?: "not valid JSON");
            return false;
        }
        return replaceFile(path, bytes, err);
    }
}

} // namespace plorg_link
