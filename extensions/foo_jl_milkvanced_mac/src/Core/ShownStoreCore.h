//
//  ShownStoreCore.h
//  foo_jl_milkvanced_mac
//
//  Persisted "already shown" preset set: stable 64-bit hashes of preset paths
//  relative to the preset folder, serialised with a version and the folder's hash.
//  Pure C++ (no SDK, no AppKit).
//
//  File layout (little-endian): "MVSH" | u32 version | u64 folder hash | u32 count | count x u64.
//

#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <unordered_set>
#include <vector>

namespace milk {

constexpr uint32_t kShownStoreVersion = 1;
constexpr size_t kShownStoreMaxCount = 4u * 1024u * 1024u;   // sanity bound on load

inline uint64_t fnv1a64(const std::string &s) {
    uint64_t h = 0xcbf29ce484222325ull;
    for (unsigned char c : s) { h ^= c; h *= 0x100000001b3ull; }
    return h;
}

// Path below folder ("Category/Style/x.milk"); the full path when it is not inside it.
inline std::string presetRelativePath(const std::string &full, const std::string &folder) {
    std::string f = folder;
    while (f.size() > 1 && f.back() == '/') f.pop_back();
    if (!f.empty() && full.size() > f.size() + 1 && full.compare(0, f.size(), f) == 0 && full[f.size()] == '/')
        return full.substr(f.size() + 1);
    return full;
}

inline std::vector<uint64_t> presetPathHashes(const std::vector<std::string> &paths, const std::string &folder) {
    std::vector<uint64_t> out;
    out.reserve(paths.size());
    for (const auto &p : paths) out.push_back(fnv1a64(presetRelativePath(p, folder)));
    return out;
}

namespace showndetail {
inline void put32(std::string &b, uint32_t v) { for (int i = 0; i < 4; i++) b.push_back((char)((v >> (8 * i)) & 0xff)); }
inline void put64(std::string &b, uint64_t v) { for (int i = 0; i < 8; i++) b.push_back((char)((v >> (8 * i)) & 0xff)); }
inline uint64_t get(const std::string &b, size_t at, int bytes) {
    uint64_t v = 0;
    for (int i = 0; i < bytes; i++) v |= (uint64_t)(unsigned char)b[at + i] << (8 * i);
    return v;
}
}

inline std::string serializeShown(uint64_t folderHash, const std::vector<uint64_t> &hashes) {
    using namespace showndetail;
    std::string b = "MVSH";
    b.reserve(20 + hashes.size() * 8);
    put32(b, kShownStoreVersion);
    put64(b, folderHash);
    put32(b, (uint32_t)hashes.size());
    for (uint64_t h : hashes) put64(b, h);
    return b;
}

// False (out cleared) on a short/corrupt file, another version or another folder.
inline bool deserializeShown(const std::string &b, uint64_t expectedFolderHash, std::vector<uint64_t> &out) {
    using namespace showndetail;
    out.clear();
    if (b.size() < 20 || b.compare(0, 4, "MVSH") != 0) return false;
    if (get(b, 4, 4) != kShownStoreVersion) return false;
    if (get(b, 8, 8) != expectedFolderHash) return false;
    uint64_t count = get(b, 16, 4);
    if (count > kShownStoreMaxCount || b.size() != 20 + count * 8) return false;
    out.reserve((size_t)count);
    for (size_t i = 0; i < count; i++) out.push_back(get(b, 20 + i * 8, 8));
    return true;
}

// Shown flags per preset index; hashes not in the list are ignored.
inline std::vector<bool> mapShownHashes(const std::vector<uint64_t> &pathHashes, const std::vector<uint64_t> &shown) {
    std::unordered_set<uint64_t> set(shown.begin(), shown.end());
    std::vector<bool> flags(pathHashes.size(), false);
    for (size_t i = 0; i < pathHashes.size(); i++) flags[i] = set.count(pathHashes[i]) != 0;
    return flags;
}

inline std::vector<uint64_t> shownHashesFor(const std::vector<uint64_t> &pathHashes, const std::vector<int> &indices) {
    std::vector<uint64_t> out;
    out.reserve(indices.size());
    for (int i : indices) if (i >= 0 && (size_t)i < pathHashes.size()) out.push_back(pathHashes[(size_t)i]);
    return out;
}

} // namespace milk
