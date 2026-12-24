#include "WinSupport.h"
#include "common/Path.h"
#include "common/Text.h"
#include <sddl.h>
JL_BEGIN
namespace win {
namespace {
bool isDriveGone(const std::string& path) {
    const auto root = path::root(path, path::Style::Windows);
    if (root.size() != 3) return false;                            // "C:\"; a share has error codes of its own
    const auto w = wide(root);
    return w && GetDriveTypeW(w->c_str()) == DRIVE_NO_ROOT_DIR;
}
}

std::optional<std::wstring> wide(std::string_view s) {
    if (s.find('\0') != std::string_view::npos) return std::nullopt;
    const auto units = text::toUtf16(s);
    if (!units) return std::nullopt;
    return std::wstring(units->begin(), units->end());
}
std::string narrow(std::wstring_view s) { return text::fromUtf16(std::u16string(s.begin(), s.end())); }

Result<std::wstring> longPath(const std::string& asked) {
    const Error malformed{ErrorKind::Malformed, 0, "not a full path: " + asked};
    if (asked.find('\0') != std::string::npos) return malformed;
    std::string p = text::replaceAll(asked, "/", "\\");
    if (p.starts_with("\\\\?\\UNC\\")) p.replace(0, 8, "\\\\");
    else if (p.starts_with("\\\\?\\")) p.erase(0, 4);
    if (p.starts_with("\\\\?") || p.starts_with("\\\\.") || !path::isAbsolute(p, path::Style::Windows)) return malformed;
    p = path::normalize(p, path::Style::Windows);
    if (p.find(':', 2) != std::string::npos) return malformed;
    const auto w = wide(p);
    if (!w) return malformed;
    return w->starts_with(L"\\\\") ? L"\\\\?\\UNC" + w->substr(1) : L"\\\\?\\" + *w;
}
std::string plainPath(std::wstring_view p) {
    for (const std::wstring_view prefix : {L"\\\\?\\", L"\\??\\"}) {
        if (!p.starts_with(prefix)) continue;
        p.remove_prefix(prefix.size());
        return p.starts_with(L"UNC\\") ? "\\" + narrow(p.substr(3)) : narrow(p);
    }
    return narrow(p);
}

Error error(const std::string& what, DWORD code) {
    ErrorKind kind = ErrorKind::Failed;
    switch (code) {
        case ERROR_FILE_NOT_FOUND: case ERROR_PATH_NOT_FOUND: kind = isDriveGone(what) ? ErrorKind::Unreachable : ErrorKind::NotFound; break;
        case ERROR_ACCESS_DENIED: case ERROR_WRITE_PROTECT: case ERROR_SHARING_VIOLATION: case ERROR_LOCK_VIOLATION: case ERROR_PRIVILEGE_NOT_HELD:
        case ERROR_LOGON_FAILURE: case ERROR_NETWORK_ACCESS_DENIED: kind = ErrorKind::Denied; break;
        case ERROR_FILE_EXISTS: case ERROR_ALREADY_EXISTS: kind = ErrorKind::Exists; break;
        case ERROR_DISK_FULL: case ERROR_HANDLE_DISK_FULL: case ERROR_DISK_QUOTA_EXCEEDED: kind = ErrorKind::NoSpace; break;
        case ERROR_INVALID_NAME: case ERROR_BAD_PATHNAME: case ERROR_FILENAME_EXCED_RANGE: kind = ErrorKind::Malformed; break;
        case ERROR_INVALID_DRIVE: case ERROR_NOT_READY: case ERROR_REM_NOT_LIST: case ERROR_BAD_NETPATH: case ERROR_NETWORK_BUSY: case ERROR_DEV_NOT_EXIST:
        case ERROR_UNEXP_NET_ERR: case ERROR_NETNAME_DELETED: case ERROR_BAD_NET_NAME: case ERROR_SEM_TIMEOUT: case ERROR_NO_SUCH_DEVICE:
        case ERROR_DEVICE_NOT_CONNECTED: case ERROR_CONNECTION_UNAVAIL: case ERROR_NO_NET_OR_BAD_PATH: case ERROR_NO_NETWORK: case ERROR_CONNECTION_REFUSED:
        case ERROR_NETWORK_UNREACHABLE: case ERROR_HOST_UNREACHABLE: case ERROR_CONNECTION_ABORTED: case ERROR_HOST_DOWN: kind = ErrorKind::Unreachable; break;
        default: break;
    }
    return {kind, static_cast<int>(code), what + ": error " + std::to_string(code)};
}

PrivateAccess::PrivateAccess() {
    HANDLE opened = nullptr;
    if (!OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &opened)) return;
    const Handle token(opened);
    alignas(TOKEN_USER) std::uint8_t buffer[sizeof(TOKEN_USER) + SECURITY_MAX_SID_SIZE];
    DWORD size = 0;
    if (!GetTokenInformation(token.get(), TokenUser, buffer, sizeof buffer, &size)) return;
    LPWSTR user = nullptr;
    if (!ConvertSidToStringSidW(reinterpret_cast<const TOKEN_USER*>(buffer)->User.Sid, &user)) return;
    const std::wstring access = L"D:P(A;OICI;FA;;;" + std::wstring(user) + L")(A;OICI;FA;;;SY)";
    LocalFree(user);
    PSECURITY_DESCRIPTOR made = nullptr;
    if (ConvertStringSecurityDescriptorToSecurityDescriptorW(access.c_str(), SDDL_REVISION_1, &made, nullptr)) attributes_.lpSecurityDescriptor = made;
}
}
JL_END
