#include "Services.h"
#include "WinSupport.h"
#include "common/Codec.h"
#include "common/Path.h"
#include <dpapi.h>
JL_BEGIN
namespace {
// One file for each secret, encrypted for this user on this computer (DPAPI).
class WinSecrets final : public SecretStore {
public:
    WinSecrets(std::string service, std::string folder) : service_(std::move(service)), folder_(std::move(folder)), files_(makeFiles()) {}

    Result<std::string> load(const std::string& name) override {
        if (name.empty()) return noName();
        const auto data = files_->read(fileOf(name), 1 << 20);
        if (!data) return data.error();
        DATA_BLOB in = blob(data.value()), out{};
        std::string bound = boundTo(name);
        DATA_BLOB entropy = blob(bound);
        if (!CryptUnprotectData(&in, nullptr, &entropy, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out)) return win::error("secret");
        std::string secret(reinterpret_cast<const char*>(out.pbData), out.cbData);
        SecureZeroMemory(out.pbData, out.cbData);
        LocalFree(out.pbData);
        return secret;
    }
    Status save(const std::string& name, const std::string& secret) override {
        if (name.empty()) return noName();
        if (secret.empty()) return erase(name);
        DATA_BLOB in = blob(secret), out{};
        std::string bound = boundTo(name);
        DATA_BLOB entropy = blob(bound);
        if (!CryptProtectData(&in, nullptr, &entropy, nullptr, nullptr, CRYPTPROTECT_UI_FORBIDDEN, &out)) return win::error("secret");
        const Bytes data(out.pbData, out.pbData + out.cbData);
        LocalFree(out.pbData);
        if (const Status made = files_->makeFolder(folder_, true); !made) return made;
        return files_->write(fileOf(name), data, {.privateToUser = true, .flush = true});
    }
    Status erase(const std::string& name) override {
        if (name.empty()) return noName();
        const Status gone = files_->remove(fileOf(name));
        if (!gone && gone.error().kind == ErrorKind::NotFound) return std::monostate{};
        return gone;
    }

private:
    static Error noName() { return {ErrorKind::Malformed, 0, "no name for a secret"}; }
    template <class T> static DATA_BLOB blob(const T& data) { return {static_cast<DWORD>(data.size()), reinterpret_cast<BYTE*>(const_cast<typename T::value_type*>(data.data()))}; }
    // Mixed into the encryption, so that one file put in place of another doesn't open.
    std::string boundTo(const std::string& name) const { return service_ + '\0' + name; }
    std::string fileOf(const std::string& name) const {
        const std::string bound = boundTo(name);
        const Sha256 hash = sha256({reinterpret_cast<const std::uint8_t*>(bound.data()), bound.size()});
        std::string file;
        for (std::size_t i = 0; i < 16; ++i) for (const int digit : {hash[i] >> 4, hash[i] & 15}) file += "0123456789abcdef"[digit];
        return path::join(folder_, file + ".secret", path::Style::Windows);
    }

    const std::string service_, folder_;
    const std::shared_ptr<Files> files_;
};
}
std::shared_ptr<SecretStore> makeSecretStore(std::string service, std::string folder) { return std::make_shared<WinSecrets>(std::move(service), std::move(folder)); }
JL_END
