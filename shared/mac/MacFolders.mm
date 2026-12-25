#include "Bridge.h"
#include "Services.h"
#include "common/Files.h"
#include "common/Path.h"
#include <dlfcn.h>
JL_BEGIN
namespace {
const char kInThisImage = 0;

// The Resources folder of the bundle that this code was loaded from; next to the program itself if it is in none.
std::string resources() {
    Dl_info info{};
    if (!dladdr(&kInThisImage, &info) || !info.dli_fname) return {};
    std::string image = info.dli_fname;
    if (!path::isAbsolute(image)) image = str(NSBundle.mainBundle.executablePath);
    const std::string folder = path::parent(path::normalize(image));
    const std::string contents = path::parent(folder);
    const bool bundled = path::fileName(folder) == "MacOS" && path::fileName(contents) == "Contents";
    return bundled ? path::join(contents, "Resources") : folder;
}

class MacFolders final : public Folders {
public:
    explicit MacFolders(std::string profile) : profile_(path::normalize(profile)), resources_(resources()) {}
    std::string profile() const override { return profile_; }
    std::string cache() const override {
        @autoreleasepool {
            NSString* found = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
            return found ? str(found) : path::join(home(), "Library/Caches");
        }
    }
    std::string temporary() const override { @autoreleasepool { return path::normalize(str(NSTemporaryDirectory())); } }   // without its last slash
    std::string home() const override { @autoreleasepool { return str(NSHomeDirectory()); } }
    std::string componentResources() const override { return resources_; }
private:
    const std::string profile_, resources_;
};
}
std::shared_ptr<Folders> makeFolders(std::string profile) { return std::make_shared<MacFolders>(std::move(profile)); }
JL_END
