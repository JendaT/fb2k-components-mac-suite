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
inline constexpr char kServiceRow[] = "service ";               // followed by the service's id: a checkbox, a button, a picture and the status
inline constexpr char kQueueListRow[] = "queueList";
inline constexpr char kDeleteRow[] = "delete";
inline constexpr char kFooterRow[] = "footer";

struct PlacedRow {
    SettingRow row;
    Point at;                                       // its top left corner, in points with y down
};
struct QueueColumn {
    enum class What { Service, Artist, Title, Album, Date } what;
    const char* title;
    double width, minWidth;
};

struct PreferencesPage {
    std::string title;
    Size size;                                      // of what is seen of the page at first; its host stretches it, and the page scrolls
    double height;                                  // of the whole page
    Point titleAt;
    std::vector<PlacedRow> rows;                    // from top to bottom
    double right;                                   // free beside the rows
    double checkboxWidth, buttonWidth;              // of a service, whose parts are `serviceSpacing` apart
    double pictureSide;                             // of the account's, which is round
    double serviceSpacing;
    double queueHeight;                             // the list goes on to `right`
    std::vector<QueueColumn> columns;
};
PreferencesPage preferencesPage();

JL_COMPONENT_END
