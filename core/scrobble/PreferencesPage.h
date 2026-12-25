//
//  PreferencesPage.h
//  foo_jl_scrobble_mac
//
//  The preferences page as data: its rows, their words and their places.
//  The platform's own: fonts, the gaps within a row, the size of a colour
//  control and the heights of the list's header and rows.
//

#pragma once

#include "common/Geometry.h"
#include "scrobble/ScrobbleSettings.h"

JL_COMPONENT_BEGIN(scrobble)

// The rows that PreferencesModel fills. The others are known by their setting's key.
inline constexpr char kAccountRow[] = "account";                // the picture, the name and the status, and a spinner
inline constexpr char kAccountButtonRow[] = "accountButton";
inline constexpr char kQueueLineRow[] = "queueLine";
inline constexpr char kSessionLineRow[] = "sessionLine";
inline constexpr char kQueueListRow[] = "queueList";
inline constexpr char kDeleteRow[] = "delete";
inline constexpr char kFooterRow[] = "footer";

struct PlacedRow {
    SettingRow row;
    Point at;                                       // its top left corner, in points with y down
};
struct QueueColumn {
    enum class What { Artist, Title, Album, Date } what;
    const char* title;
    double width, minWidth;
};

struct PreferencesPage {
    std::string title;
    Size size;                                      // as the page is made; its host stretches it
    Point titleAt;
    std::vector<PlacedRow> rows;                    // from top to bottom
    double right;                                   // free beside the rows
    double pictureSide;                             // of the account's, which is round
    std::string pictureSpokenName;                  // of its placeholder, for screen readers
    double queueHeight;                             // the list goes on to `right`
    std::vector<QueueColumn> columns;
};
PreferencesPage preferencesPage();

JL_COMPONENT_END
