#include "Services.h"
#include <Security/Security.h>
#include <mutex>
// Not every component links it.
__asm__(".linker_option \"-framework\", \"Security\"");
JL_BEGIN
namespace {
template <class T> class Ref {
public:
    explicit Ref(T object = nullptr) : object_(object) {}
    Ref(const Ref&) = delete;
    Ref& operator=(const Ref&) = delete;
    ~Ref() { if (object_) CFRelease(object_); }
    T get() const { return object_; }
    T* out() { return &object_; }
private:
    T object_;
};

CFDataRef newData(std::string_view s) { return CFDataCreate(nullptr, reinterpret_cast<const UInt8*>(s.data()), static_cast<CFIndex>(s.size())); }
CFStringRef newString(std::string_view s) { return CFStringCreateWithBytes(nullptr, reinterpret_cast<const UInt8*>(s.data()), static_cast<CFIndex>(s.size()), kCFStringEncodingUTF8, false); }

Error failure(const char* what, OSStatus code) {
    ErrorKind kind = ErrorKind::Failed;
    if (code == errSecItemNotFound) kind = ErrorKind::NotFound;
    if (code == errSecAuthFailed || code == errSecInteractionNotAllowed || code == errSecInteractionRequired || code == errSecUserCanceled || code == errSecNotAvailable) kind = ErrorKind::Denied;
    return {kind, static_cast<int>(code), std::string("Keychain, ") + what + ": " + std::to_string(code)};
}

class MacSecrets final : public SecretStore {
public:
    explicit MacSecrets(std::string service) : service_(std::move(service)) {}

    Result<std::string> load(const std::string& name) override {
        const Query query(service_, name);
        if (!query) return notText();
        CFDictionarySetValue(query.get(), kSecReturnData, kCFBooleanTrue);
        CFDictionarySetValue(query.get(), kSecMatchLimit, kSecMatchLimitOne);
        Ref<CFTypeRef> found;
        const OSStatus code = SecItemCopyMatching(query.get(), found.out());
        if (code != errSecSuccess) return failure("load", code);
        if (!found.get() || CFGetTypeID(found.get()) != CFDataGetTypeID()) return failure("load", errSecDecode);
        const auto data = static_cast<CFDataRef>(found.get());
        return std::string(reinterpret_cast<const char*>(CFDataGetBytePtr(data)), static_cast<std::size_t>(CFDataGetLength(data)));
    }
    Status save(const std::string& name, const std::string& secret) override {
        if (secret.empty()) return erase(name);
        const std::lock_guard l(mutex_);
        const Query query(service_, name);
        if (!query) return notText();
        const Ref<CFDataRef> data(newData(secret));
        const Ref<CFMutableDictionaryRef> change(CFDictionaryCreateMutable(nullptr, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
        CFDictionarySetValue(change.get(), kSecValueData, data.get());
        CFDictionarySetValue(change.get(), kSecAttrAccessible, kSecAttrAccessibleWhenUnlocked);
        // Changed in place: deleting first would lose the old secret if the new one can't be written.
        OSStatus code = SecItemUpdate(query.get(), change.get());
        if (code == errSecItemNotFound) {
            CFDictionarySetValue(query.get(), kSecValueData, data.get());
            CFDictionarySetValue(query.get(), kSecAttrAccessible, kSecAttrAccessibleWhenUnlocked);
            code = SecItemAdd(query.get(), nullptr);
        }
        if (code != errSecSuccess) return failure("save", code);
        return std::monostate{};
    }
    Status erase(const std::string& name) override {
        const std::lock_guard l(mutex_);
        const Query query(service_, name);
        if (!query) return notText();
        const OSStatus code = SecItemDelete(query.get());
        if (code != errSecSuccess && code != errSecItemNotFound) return failure("erase", code);
        return std::monostate{};
    }

private:
    class Query {
    public:
        Query(const std::string& service, const std::string& name) : service_(newString(service)), name_(newString(name)), d_(CFDictionaryCreateMutable(nullptr, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks)) {
            if (!*this) return;
            CFDictionarySetValue(d_.get(), kSecClass, kSecClassGenericPassword);
            CFDictionarySetValue(d_.get(), kSecAttrService, service_.get());
            CFDictionarySetValue(d_.get(), kSecAttrAccount, name_.get());
        }
        // An empty one would match any item.
        explicit operator bool() const { return service_.get() && name_.get() && CFStringGetLength(service_.get()) > 0 && CFStringGetLength(name_.get()) > 0; }
        CFMutableDictionaryRef get() const { return d_.get(); }
    private:
        Ref<CFStringRef> service_, name_;
        Ref<CFMutableDictionaryRef> d_;
    };
    static Error notText() { return {ErrorKind::Malformed, 0, "no name for a secret"}; }

    const std::string service_;
    std::mutex mutex_;                                             // two threads that both find nothing would both add
};
}
std::shared_ptr<SecretStore> makeSecretStore(std::string service) { return std::make_shared<MacSecrets>(std::move(service)); }
JL_END
