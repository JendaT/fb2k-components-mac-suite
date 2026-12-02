//
//  TextureCheckCore.h
//  foo_jl_milkvanced_mac
//
//  Finds presets whose shaders sample image textures that are not installed
//  (projectM renders those black). Mirrors projectM 4.1.8: MilkdropShader
//  (sampler_ tokens, XY_ prefix strip, main/blurN, randNN) and TextureManager
//  (built-in noise textures, lower-case basename match, GetRandomTexture prefix).
//  Pure C++ (no SDK, no AppKit).
//

#pragma once

#include <cctype>
#include <cstddef>
#include <string>
#include <unordered_set>
#include <vector>

namespace milk {

constexpr size_t kTextureCheckMaxBytes = 1024 * 1024;   // presets are read whole up to this

namespace texdetail {

inline std::string lower(std::string s) {
    for (auto &c : s) c = (char)std::tolower((unsigned char)c);
    return s;
}

inline bool startsNoCase(const char *s, size_t n, const char *lit) {
    size_t m = std::char_traits<char>::length(lit);
    if (n < m) return false;
    for (size_t i = 0; i < m; i++)
        if (std::tolower((unsigned char)s[i]) != lit[i]) return false;
    return true;
}

// projectM Utils::StripComments: // and /* */ become spaces, newlines kept.
inline std::string stripComments(std::string s) {
    size_t i = 0;
    while (i < s.size()) {
        if (i + 1 < s.size() && s[i] == '/' && s[i + 1] == '/') {
            while (i < s.size() && s[i] != '\n' && s[i] != '\r') s[i++] = ' ';
        } else if (i + 1 < s.size() && s[i] == '/' && s[i + 1] == '*') {
            s[i] = s[i + 1] = ' ';
            i += 2;
            while (i < s.size()) {
                if (i + 1 < s.size() && s[i] == '*' && s[i + 1] == '/') { s[i] = s[i + 1] = ' '; i += 2; break; }
                if (s[i] != '\n' && s[i] != '\r') s[i] = ' ';
                i++;
            }
        } else {
            i++;
        }
    }
    return s;
}

inline bool isRandName(const std::string &lowerBase) {
    return lowerBase.size() >= 6 && lowerBase.compare(0, 4, "rand") == 0 &&
           std::isdigit((unsigned char)lowerBase[4]) && std::isdigit((unsigned char)lowerBase[5]) &&
           ((lowerBase[4] - '0') * 10 + (lowerBase[5] - '0')) <= 15;
}

} // namespace texdetail

// Warp + comp shader code (warp_N= / comp_N= lines, leading backtick removed).
inline std::string presetShaderCode(const std::string &text) {
    std::string code;
    const char *p = text.data(), *end = p + text.size();
    while (p < end) {
        const char *eol = p;
        while (eol < end && *eol != '\n') eol++;
        const char *ks = p;
        while (ks < eol && (*ks == ' ' || *ks == '\t')) ks++;
        size_t n = (size_t)(eol - ks);
        if ((texdetail::startsNoCase(ks, n, "warp_") || texdetail::startsNoCase(ks, n, "comp_")) &&
            n > 5 && std::isdigit((unsigned char)ks[5])) {
            const char *q = ks + 5;
            while (q < eol && std::isdigit((unsigned char)*q)) q++;
            if (q < eol && *q == '=') {
                q++;
                if (q < eol && *q == '`') q++;
                const char *ve = eol;
                if (ve > q && ve[-1] == '\r') ve--;
                code.append(q, ve);
                code.push_back('\n');
            }
        }
        p = eol < end ? eol + 1 : end;
    }
    return code;
}

// Names after "sampler_" in comment-stripped code, as projectM collects them
// (sampler_state excluded; also doubled "sampler_sampler_" declarations, see below).
inline std::vector<std::string> shaderSamplerNames(const std::string &code) {
    std::vector<std::string> names;
    std::string s = texdetail::stripComments(code);
    size_t found = s.find("sampler_");
    while (found != std::string::npos) {
        found += 8;
        size_t e = s.find_first_of(" ;,\n\r)", found);
        if (e != std::string::npos) {
            std::string name = s.substr(found, e - found);
            // "sampler_sampler_x" (a typo in some packs) declares an unused sampler; the
            // continuing search still collects "x" itself.
            if (name != "state" && !name.empty() && name.compare(0, 8, "sampler_") != 0) {
                bool dup = false;
                for (const auto &x : names) if (x == name) { dup = true; break; }
                if (!dup) names.push_back(name);
            }
        }
        found = s.find("sampler_", found);
    }
    return names;
}

// Installed image textures: lower-case basenames without extension.
struct TextureIndex {
    std::unordered_set<std::string> names;
    std::vector<std::string> list;
    void add(const std::string &lowerBase) {
        if (!lowerBase.empty() && names.insert(lowerBase).second) list.push_back(lowerBase);
    }
    bool empty() const { return names.empty(); }
};

// Lower-case basename of an image file projectM would load, "" for any other file.
inline std::string textureBaseName(const std::string &fileName) {
    size_t slash = fileName.find_last_of('/');
    std::string base = slash == std::string::npos ? fileName : fileName.substr(slash + 1);
    size_t dot = base.find_last_of('.');
    if (dot == std::string::npos || dot == 0) return {};
    std::string ext = texdetail::lower(base.substr(dot));
    static const char *const exts[] = {".jpg", ".jpeg", ".dds", ".png", ".tga", ".bmp", ".dib"};
    for (const char *e : exts)
        if (ext == e) return texdetail::lower(base.substr(0, dot));
    return {};
}

// True when projectM would find a real texture for this sampler name.
inline bool samplerAvailable(const std::string &samplerName, const TextureIndex &textures) {
    std::string base = samplerName;
    if (base.size() > 3 && base[2] == '_') base = base.substr(3);   // fw_/fc_/pw_/pc_ (or any XY_)
    std::string l = texdetail::lower(base);
    if (l == "main" || l == "blur1" || l == "blur2" || l == "blur3") return true;
    if (l == "noise_lq" || l == "noise_lq_lite" || l == "noise_mq" || l == "noise_hq" ||
        l == "noisevol_lq" || l == "noisevol_hq")
        return true;
    if (texdetail::isRandName(l)) {
        if (l.size() > 7 && l[6] == '_') {
            std::string prefix = l.substr(7);
            for (const auto &t : textures.list)
                if (t.compare(0, prefix.size(), prefix) == 0) return true;
            return false;
        }
        return !textures.empty();
    }
    return textures.names.count(l) != 0;
}

// Sampler names in the preset that would render black (empty: fine).
inline std::vector<std::string> presetMissingTextures(const std::string &text, const TextureIndex &textures) {
    std::vector<std::string> missing;
    for (const auto &n : shaderSamplerNames(presetShaderCode(text)))
        if (!samplerAvailable(n, textures)) missing.push_back(n);
    return missing;
}

inline bool presetNeedsMissingTexture(const std::string &text, const TextureIndex &textures) {
    return !presetMissingTextures(text, textures).empty();
}

} // namespace milk
