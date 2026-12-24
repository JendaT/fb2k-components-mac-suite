//
//  ShellPreviewLayout.h
//  foo_simplaylist_mac
//
//  The drawing of JL Shell's default layout on Preferences' Try JL Shell card (P16): where everything goes in a drawing
//  `width` x `height` points, y down from its top. UI/SimPlaylistShellPreview draws it, small in the card and larger,
//  with the panels named, in the popover a click opens.
//
//  What it shows is the shell's defaults (foo_jl_shell's Core/ShellSettings.h and ShellPlan.cpp): preset Bar at the
//  bottom, Glass, sidebar and inspector shown, Full-bleed titlebar, the visualisation pane folded. So the window's three
//  buttons top left in the titlebar, the panels below it: the sidebar (Playlist Organizer), the pages panel (its header
//  with the page switcher, "Playlist" and "Now Playing", and the pane's toggle at its trailing end; SimPlaylist's rows
//  under it) and the inspector (Biography); and along the bottom the bar, Playback Controls beside the Waveform Seekbar.
//
//  The sizes are the shell's (its Core/ShellGeometry.h) in a 1280 x 800 window, scaled by the smaller of width / 1280 and
//  height / 800; the pages panel takes whatever width the sides leave, and the columns whatever height the titlebar and
//  the bar leave. At 1280 x 800 every panel is where the shell puts it. A drawing 176 wide would scale the gaps to 1.1 pt
//  and the corners to 1.65, so gaps, corners, the header, the window's buttons and the decoration's pitch have floors
//  (kMin...) that keep them visible; none applies from about 430 pt wide up. Panel edges are snapped to half points.
//  The rows, lines, buttons and waveform bars are decoration: shapes that read as text and controls, no words, no
//  covers.
//
//  Which panels the user would get (R2): Playlist Organizer, Biography and Waveform Seekbar are drawn dashed and empty
//  when their components don't resolve (ShellElements, from resolvedShellElements()); SimPlaylist, Album Art and
//  Playback Controls always as installed, since Install brings the last two. The words are Core/PrefsText.h's.
//
//  Pure C++: no SDK, no Foundation. Tested by tests/ShellPreviewLayoutTests.cpp.
//

#pragma once

#include "PrefsText.h"
#include "ShellElements.h"
#include "common/Base.h"

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <iterator>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(simplaylist)
namespace shell_preview {

// A rectangle, y down from the drawing's top.
struct Rect {
    double x = 0, y = 0, width = 0, height = 0;
    double maxX() const { return x + width; }
    double maxY() const { return y + height; }
    double midX() const { return x + width / 2; }
    double midY() const { return y + height / 2; }
};

// The shell's numbers (foo_jl_shell src/Core/ShellGeometry.h), in points in the window the drawing stands for.
inline constexpr double kReferenceWidth = 1280, kReferenceHeight = 800;
inline constexpr double kGap = 8;              // kGap: window edge to panels, between panels
inline constexpr double kRadius = 12;          // kRadius: panels and bands, Standard corners
inline constexpr double kHeaderHeight = 36;    // kHeaderHeight: the pages panel's header
inline constexpr double kBarHeight = 76;       // kBottomBarHeight
inline constexpr double kBandPaddingX = 12;    // kBandPaddingX
inline constexpr double kBandPaddingY = 8;     // kBandPaddingY: a bar slot 60 tall
inline constexpr double kControlsWidth = 320;  // kControlsWidth: the controls beside the seekbar
inline constexpr double kSlotGap = 12;         // kSlotGap: between the controls and the seekbar
inline constexpr double kSidebarWidth = 240;   // kSidebarMetrics.initial
inline constexpr double kInspectorWidth = 280; // kInspectorMetrics.initial
inline constexpr double kToggleWidth = 28;     // kCompactButtonWidth: the fold toggle's size
// Not the shell's: the window around it and the decoration, at the same 1280 x 800.
inline constexpr double kTitlebarHeight = 52;  // Full-bleed: the panels start under the titlebar and toolbar
inline constexpr double kWindowRadius = 16;
inline constexpr double kLightDiameter = 12;   // the window's buttons
inline constexpr double kLightPitch = 20;
inline constexpr double kLightCentre = 20;     // the first button's centre from the window's left edge
inline constexpr double kTabWidth = 120;       // a segment of the page switcher
inline constexpr double kContentInset = 12;    // decoration from a panel's edges
inline constexpr double kRowPitch = 22;        // a playlist row
inline constexpr double kWavePitch = 6;        // a waveform bar and the space after it
// Floors for small drawings.
inline constexpr double kMinGap = 2.5, kMinRadius = 3, kMinWindowRadius = 4, kMinHeader = 6, kMinLight = 4;
inline constexpr double kMinRowPitch = 5, kMinWavePitch = 2, kMinLine = 1;

inline constexpr int kPlayingRow = 2;       // the row drawn as the playing track
inline constexpr int kSelectedPlaylist = 0;  // the sidebar's highlighted line
inline constexpr double kPlayedShare = 0.38;  // how much of the waveform is drawn as played

struct Layout {
    double scale = 0;         // the smaller of width / 1280 and height / 800
    double gap = 0;           // between panels and from the window's edges
    double radius = 0;        // the panels' and the bar's corners
    double windowRadius = 0;  // the window's corners
    double line = 0;          // a line of decoration's thickness
    Rect window, titlebar;
    Rect lights[3];                     // the window's buttons, left to right: close, minimise, zoom
    Rect sidebar, pages, inspector, bar;  // the panels and the bar
    Rect header, body;                  // the pages panel's header and what's under it
    Rect tabs[2];                       // the page switcher's segments, "Playlist" (selected) and "Now Playing"
    Rect paneToggle;                    // the header's trailing button: the visualisation pane, folded
    Rect controls, seekbar;             // the bar's slots
    // Decoration.
    std::vector<Rect> sidebarLines;     // playlist names
    Rect selectedPlaylist;              // behind sidebarLines[kSelectedPlaylist]
    std::vector<Rect> rowTitles, rowTimes;  // each row's title and its duration at the right
    Rect playingRow;                    // behind rowTitles[kPlayingRow]
    std::vector<Rect> inspectorLines;   // a heading, then two paragraphs
    Rect transport[3];                  // previous, play, next
    std::vector<Rect> wave;             // the waveform's bars, left to right
    std::size_t played = 0;             // how many of them from the left are played
};

namespace detail {

inline double snap(double value) { return std::round(value * 2) / 2; }

inline Rect rect(double x, double y, double width, double height) {
    return {x, y, std::max(0.0, width), std::max(0.0, height)};
}

// A line of decoration `fraction` of `width` long, at x, centred in a row from y `pitch` tall.
inline Rect lineIn(double x, double y, double width, double pitch, double fraction, double line) {
    return rect(x, y + (pitch - line) / 2, width * fraction, line);
}

}  // namespace detail

inline Layout shellPreviewLayout(double width, double height) {
    using detail::rect;
    using detail::snap;
    Layout l;
    width = std::isfinite(width) ? std::max(0.0, width) : 0;
    height = std::isfinite(height) ? std::max(0.0, height) : 0;
    const double s = std::min(width / kReferenceWidth, height / kReferenceHeight);
    l.scale = s;
    const double gap = snap(std::max(kGap * s, kMinGap));
    l.gap = gap;
    l.radius = std::max(kRadius * s, kMinRadius);
    l.windowRadius = std::max(kWindowRadius * s, kMinWindowRadius);
    l.window = rect(0, 0, width, height);

    // The titlebar with the window's buttons, clear of the window's rounded corner.
    const double light = std::max(kLightDiameter * s, kMinLight);
    const double titlebar = snap(std::max(kTitlebarHeight * s, light + 2 * std::max(1.5, kMinGap * s)));
    l.titlebar = rect(0, 0, width, titlebar);
    const double pitch = std::max(kLightPitch * s, light * 1.5);
    const double first = std::max(kLightCentre * s, l.windowRadius * 0.75 + light / 2);
    for (int i = 0; i < 3; i++) {
        l.lights[i] = rect(first + i * pitch - light / 2, titlebar / 2 - light / 2, light, light);
    }

    // The bar along the bottom, the three columns from under the titlebar to kGap above it (ShellGeometry's
    // splitHeightFor, with topOffset the titlebar's height or kGap when larger).
    const double barHeight = snap(kBarHeight * s);
    l.bar = rect(gap, height - gap - barHeight, width - 2 * gap, barHeight);
    const double top = std::max(gap, titlebar);
    const double columnHeight = l.bar.y - gap - top;
    l.sidebar = rect(gap, top, snap(kSidebarWidth * s), columnHeight);
    const double inspectorWidth = snap(kInspectorWidth * s);
    l.inspector = rect(width - gap - inspectorWidth, top, inspectorWidth, columnHeight);
    const double pagesX = l.sidebar.maxX() + gap;
    l.pages = rect(pagesX, top, l.inspector.x - gap - pagesX, columnHeight);
    l.header = rect(l.pages.x, top, l.pages.width, std::min(l.pages.height, snap(std::max(kHeaderHeight * s, kMinHeader))));
    l.body = rect(l.pages.x, l.header.maxY(), l.pages.width, l.pages.maxY() - l.header.maxY());

    // The header: the switcher centred, the pane's toggle kGap from its trailing edge, both 0.6 of its height.
    const double control = snap(l.header.height * 0.6);
    const double controlY = l.header.y + (l.header.height - control) / 2;
    const double tab = std::min(kTabWidth * s, l.header.width / 3);
    for (int i = 0; i < 2; i++) l.tabs[i] = rect(l.header.midX() - tab + i * tab, controlY, tab, control);
    const double toggle = std::max(kToggleWidth * s, control);
    l.paneToggle = rect(l.header.maxX() - gap - toggle, controlY, toggle, control);

    // The bar's slots: the controls kControlsWidth wide, then the seekbar to the trailing padding.
    const double padX = std::max(kBandPaddingX * s, gap / 2), padY = std::max(kBandPaddingY * s, gap / 2);
    const double slotHeight = l.bar.height - 2 * padY;
    l.controls = rect(l.bar.x + padX, l.bar.y + padY, std::min(kControlsWidth * s, l.bar.width - 2 * padX), slotHeight);
    const double seekbarX = l.controls.maxX() + std::max(kSlotGap * s, gap / 2);
    l.seekbar = rect(seekbarX, l.controls.y, l.bar.maxX() - padX - seekbarX, slotHeight);

    // Decoration: lines a third of a row's pitch thick.
    const double rowPitch = std::max(kRowPitch * s, kMinRowPitch);
    const double line = std::max(rowPitch * 0.3, kMinLine);
    l.line = line;
    const double inset = std::max(kContentInset * s, gap);

    // The sidebar: seven playlist names, the first highlighted.
    {
        static constexpr double lengths[] = {0.62, 0.74, 0.5, 0.68, 0.56, 0.72, 0.44};
        const double x = l.sidebar.x + inset, w = l.sidebar.width - 2 * inset;
        double y = l.sidebar.y + inset / 2;
        for (double length : lengths) {
            if (y + rowPitch > l.sidebar.maxY() - inset / 2) break;
            l.sidebarLines.push_back(detail::lineIn(x, y, w, rowPitch, length, line));
            y += rowPitch;
        }
        l.selectedPlaylist = rect(l.sidebar.x + inset / 2, l.sidebar.y + inset / 2 + kSelectedPlaylist * rowPitch,
                                  l.sidebar.width - inset, rowPitch);
        if (l.sidebarLines.size() <= (std::size_t)kSelectedPlaylist) l.selectedPlaylist = Rect{};
    }

    // The pages: rows to the bottom, each a title and a duration at the right; the third playing.
    {
        static constexpr double lengths[] = {0.64, 0.5, 0.72, 0.57, 0.68, 0.45, 0.61, 0.76, 0.53, 0.66};
        const double x = l.body.x + inset, w = l.body.width - 2 * inset;
        const double time = std::min(std::max(36 * s, 3 * line), w / 4);
        const double titleWidth = std::max(0.0, w - time - inset);
        double y = l.body.y + inset / 2;
        for (std::size_t i = 0; y + rowPitch <= l.body.maxY() - inset / 2; i++, y += rowPitch) {
            l.rowTitles.push_back(detail::lineIn(x, y, titleWidth, rowPitch, lengths[i % std::size(lengths)], line));
            l.rowTimes.push_back(detail::lineIn(x + w - time, y, time, rowPitch, 1.0, line));
        }
        l.playingRow = rect(l.body.x + inset / 2, l.body.y + inset / 2 + kPlayingRow * rowPitch, l.body.width - inset,
                            rowPitch);
        if (l.rowTitles.size() <= (std::size_t)kPlayingRow) l.playingRow = Rect{};
    }

    // The inspector: a heading, then paragraphs of five and four lines, as far as they fit.
    {
        static constexpr double lengths[] = {0.92, 0.86, 0.95, 0.89, 0.64, -1, 0.9, 0.94, 0.83, 0.58};
        const double x = l.inspector.x + inset, w = l.inspector.width - 2 * inset;
        double y = l.inspector.y + inset / 2;
        const double heading = line * 1.5;
        if (y + rowPitch <= l.inspector.maxY() - inset / 2) {
            l.inspectorLines.push_back(rect(x, y + (rowPitch - heading) / 2, w * 0.55, heading));
            y += rowPitch * 1.5;
        }
        for (double length : lengths) {
            if (y + rowPitch > l.inspector.maxY() - inset / 2) break;
            if (length > 0) l.inspectorLines.push_back(detail::lineIn(x, y, w, rowPitch, length, line));
            y += length > 0 ? rowPitch : rowPitch / 2;
        }
    }

    // The controls: previous, play and next as circles at the slot's leading end, play the largest.
    {
        const double h = l.controls.height;
        const double side = h * 0.42, middle = h * 0.56, step = h * 0.7;
        const double cy = l.controls.midY();
        double cx = l.controls.x + h * 0.35;
        for (int i = 0; i < 3; i++, cx += step) {
            const double d = i == 1 ? middle : side;
            l.transport[i] = rect(cx - d / 2, cy - d / 2, d, d);
        }
    }

    // The seekbar: bars across it, their heights a fixed wave, the first kPlayedShare played.
    {
        const double wavePitch = std::max(kWavePitch * s, kMinWavePitch);
        const double bar = wavePitch * 0.6;
        const std::size_t count = l.seekbar.width >= bar ? (std::size_t)((l.seekbar.width - bar) / wavePitch) + 1 : 0;
        const double used = count > 0 ? (count - 1) * wavePitch + bar : 0;
        const double x0 = l.seekbar.x + (l.seekbar.width - used) / 2;
        for (std::size_t i = 0; i < count; i++) {
            const double t = (double)i;
            const double amplitude =
                0.22 + 0.78 * std::fabs(std::sin(t * 0.37) * std::sin(t * 0.113 + 1.0)) * (0.75 + 0.25 * std::cos(t * 1.7));
            const double h = std::max(line, l.seekbar.height * 0.82 * std::min(1.0, amplitude));
            l.wave.push_back(rect(x0 + t * wavePitch, l.seekbar.midY() - h / 2, bar, h));
        }
        l.played = (std::size_t)std::floor(count * kPlayedShare);
    }
    return l;
}

// Which of the drawing's panels are drawn as installed (R2).
struct Installed {
    bool sidebar = true;    // Playlist Organizer, plorg
    bool inspector = true;  // Biography
    bool seekbar = true;    // Waveform Seekbar
    bool operator==(const Installed &) const = default;
};

inline Installed installedFrom(const ShellElements &elements) {
    return {elements.plorg, elements.biography, elements.waveformSeekbar};
}

inline bool anyMissing(const Installed &installed) {
    return !installed.sidebar || !installed.inspector || !installed.seekbar;
}

// The line under the enlarged drawing: the dashed panels explained only when some are dashed.
inline std::string caption(const Installed &installed) {
    std::string text = prefs_text::kShellPreviewCaption;
    if (anyMissing(installed)) text += std::string(" ") + prefs_text::kShellPreviewDashedNote;
    return text;
}

// A panel's name, then " (not installed)" for a dashed one.
inline std::string panelName(const char *name, bool installed) {
    return installed ? std::string(name) : std::string(name) + " " + prefs_text::kShellPreviewNotInstalled;
}

// The enlarged drawing's accessibility description: the caption, then each panel by name in reading order.
inline std::string description(const Installed &installed) {
    using namespace prefs_text;
    const std::string names[] = {
        panelName(kShellPreviewSidebar, installed.sidebar),
        kShellPreviewPlaylist,
        kShellPreviewNowPlaying,
        panelName(kShellPreviewInspector, installed.inspector),
        kShellPreviewControls,
        panelName(kShellPreviewSeekbar, installed.seekbar),
    };
    std::string text = caption(installed);
    for (std::size_t i = 0; i < std::size(names); i++) text += (i == 0 ? " " : ", ") + names[i];
    return text + ".";
}

}  // namespace shell_preview
JL_COMPONENT_END
