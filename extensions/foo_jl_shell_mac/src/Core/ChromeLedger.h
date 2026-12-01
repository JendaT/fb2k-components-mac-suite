//
//  ChromeLedger.h
//  foo_jl_shell
//
//  Who asks a host window for which titlebar (P13c, D402-D404). SDK-free;
//  UI/JLShellWindowChrome keeps one per window and applies what it says;
//  Tests/ChromeLedgerTests.cpp covers the rules.
//
//  - Each shell in the window is an owner with one live request.
//  - The window's originals are saved on the first request and restored
//    when the last owner leaves: a new shell that requests before the old
//    one releases (a layout switch) never saves the old shell's changes as
//    the originals.
//  - The latest request wins.
//  - Yield: when foobar2000 shows its toolbar again under Compact, the
//    shell stops hiding it. A yielded Compact acts as FullBleed until the
//    next request for Compact (a Preferences change, or a new shell).
//

#pragma once

#include "ShellSettings.h"

#include <algorithm>
#include <cstdint>
#include <optional>
#include <vector>

namespace jlshell {

class ChromeLedger {
public:
    /// Records `owner`'s request, replacing its earlier one, as the latest.
    /// A Compact request clears a yield. True on the first request (no
    /// owner before it): the caller saves the window's originals then.
    bool request(uint64_t owner, Titlebar titlebar) {
        const bool first = m_requests.empty();
        forget(owner);
        m_requests.push_back({owner, titlebar});
        if (titlebar == Titlebar::Compact) m_yielded = false;
        return first;
    }

    /// Drops `owner`'s request. True when that was the last owner: the
    /// caller restores the originals then. An unknown owner changes nothing
    /// and returns false.
    bool release(uint64_t owner) {
        if (!forget(owner)) return false;
        if (!m_requests.empty()) return false;
        m_yielded = false;
        return true;
    }

    /// The latest live request, as requested; nullopt with no owner.
    std::optional<Titlebar> requested() const {
        if (m_requests.empty()) return std::nullopt;
        return m_requests.back().titlebar;
    }

    /// What the window shows: the latest live request, a yielded Compact as
    /// FullBleed; nullopt with no owner (the originals).
    std::optional<Titlebar> effective() const {
        const std::optional<Titlebar> latest = requested();
        if (latest == Titlebar::Compact && m_yielded) return Titlebar::FullBleed;
        return latest;
    }

    /// foobar2000 showed its toolbar again: only while Compact is the
    /// latest request.
    void yieldCompact() {
        if (requested() == Titlebar::Compact) m_yielded = true;
    }

    bool yielded() const { return m_yielded; }
    bool empty() const { return m_requests.empty(); }
    size_t owners() const { return m_requests.size(); }

    /// Forgets every owner and the yield (the window closed).
    void clear() {
        m_requests.clear();
        m_yielded = false;
    }

private:
    struct Request {
        uint64_t owner;
        Titlebar titlebar;
    };

    bool forget(uint64_t owner) {
        const auto it = std::find_if(m_requests.begin(), m_requests.end(),
                                     [owner](const Request& r) { return r.owner == owner; });
        if (it == m_requests.end()) return false;
        m_requests.erase(it);
        return true;
    }

    std::vector<Request> m_requests;  // request order; the last is the latest
    bool m_yielded = false;
};

}  // namespace jlshell
