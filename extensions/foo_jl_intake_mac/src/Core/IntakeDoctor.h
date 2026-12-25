//
//  IntakeDoctor.h
//  foo_jl_intake
//
//  `intake doctor --json` (doc 03 v1.4 "Setup commands"; CLI 0.6.0, listed
//  in version.commands): what the CLI needs from the system, and the
//  findings the setup sheet's Requirements page and the Command-line tool
//  card show (doc 04 "Setup", "Requirements").
//
//  Parsing (parseDoctorData): `data` must be an object with every member of
//  the contract, each of its type: python {path: string, source: string,
//  version: string|null, error: string|null}, beets and mutagen
//  string|null, scripts {shim, tag_io: string|null}, shim_override bool,
//  tools {<name>: string|null}, discogs_token string, discogs_token_file
//  string. Anything else fails with a reason, and the card shows "Could not
//  be checked: <reason>." Unknown members are ignored. Open sets stay
//  strings: python.source, python.error, discogs_token and the tool names,
//  so a later CLI's new value shows as itself rather than failing.
//
//  Findings (doctorFindings): one per checked thing, in a fixed order:
//  python, beets, mutagen, the two scripts (only when missing), the shim
//  override (Info, only when set), tools (flac, metaflac, 7z, unar, then
//  other names sorted), the Discogs token. `title` is the thing's short
//  name ("beets", "7-Zip", "Discogs token"), which the card's summary line
//  lists; `detail` is the full line of the doc 04 table ("beets not found:
//  Intake cannot identify albums with beets. brew install beets"). The
//  token itself is never in the data and never shown.
//
//  Thread-safety: pure; adds its own autorelease pool.
//

#pragma once

#import <Foundation/Foundation.h>

#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "IntakeNames.h"
#include "common/Json.h"

namespace intake JL_HIDDEN {

struct DoctorPython {
    std::string path;    // may be a bare name when not found; shown as given
    std::string source;
    std::optional<std::string> version;
    std::optional<std::string> error;  // not_found, failed, timeout, placeholder, or a later value
};

struct DoctorData {
    DoctorPython python;
    std::optional<std::string> beets;
    std::optional<std::string> mutagen;
    std::optional<std::string> shimScript;   // scripts.shim
    std::optional<std::string> tagIoScript;  // scripts.tag_io
    bool shimOverride = false;
    // tools: flac, metaflac, 7z, unar first (those present), then the
    // other names sorted.
    std::vector<std::pair<std::string, std::optional<std::string>>> tools;
    std::string discogsToken;  // ok, missing, file_mode, or a later value
    std::string discogsTokenFile;
};

// False with `why` set when `data` does not have the contract's shape.
bool parseDoctorData(const Json &data, DoctorData &out, std::string &why);

enum class DoctorState {
    Found,
    Missing,
    Problem,
    Info,
};

struct DoctorFinding {
    std::string key;     // python, beets, mutagen, scripts.shim, scripts.tag_io, shim_override, tools.<name>, discogs_token
    DoctorState state = DoctorState::Found;
    std::string title;   // short name
    std::string detail;  // the full line
};

// `overrideCli`: the CLI in use is the user's own (CLI path set), so a
// missing script says "Check your CLI's checkout." rather than "Reinstall
// Intake."
std::vector<DoctorFinding> doctorFindings(const DoctorData &data, bool overrideCli);

// Missing and Problem findings, in order (what the card lists).
std::vector<DoctorFinding> doctorProblems(const std::vector<DoctorFinding> &findings);

// The card's line: "All found." or "<n> missing: beets, unar, Discogs
// token." (Missing and Problem findings, by title).
std::string doctorSummaryLine(const std::vector<DoctorFinding> &findings);

// "Found", "Missing", "Problem" or "Info", for VoiceOver.
const char *_Nonnull doctorStateWord(DoctorState state);

// Card 1 and sheet texts (doc 04 "Card 1 Requirements section", "Pages").
inline constexpr const char *_Nonnull kDoctorNoCliText = "Checked once a CLI is in use.";
inline constexpr const char *_Nonnull kDoctorNotListedText = "This CLI cannot check requirements (needs CLI 0.6.0).";
inline constexpr const char *_Nonnull kDoctorRunningText = "Checking…";
inline constexpr const char *_Nonnull kDoctorIntroText =
    "Intake runs these programs. A missing one limits what Intake can do. You can continue and install it later.";
// "Could not be checked: <error>." (card)
std::string doctorFailedCardText(const std::string &error);
// "The requirements could not be checked: <error>." (sheet)
std::string doctorFailedSheetText(const std::string &error);

} // namespace intake
