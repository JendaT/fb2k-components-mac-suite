//
//  DownloadSession.h
//
//  The window that follows the saver: a small non-activating one, from the
//  first batch queued until the user closes it
//

#pragma once

#include "tidal/LibrarySaver.h"

JL_COMPONENT_BEGIN(tidal)

/// Points.
struct DownloadWindowMetrics {
    double inset = 14, spacing = 8, contentWidth = 400, listHeight = 130;
    double smallText = 11, text = 13;  // the count and the summary are in `text`
};
inline constexpr DownloadWindowMetrics kDownloadWindow;
inline constexpr char kDownloadWindowTitle[] = "TIDAL Downloads";

struct DownloadView {
    /// The count, the current track, the bar and Cancel; else the summary, the
    /// problems, if there are any, and the button for the folder and Close.
    bool isRunning = false;
    std::string destination;
    std::string count, current;
    std::size_t done = 0, total = 1;  // of the bar
    bool canCancel = true;
    std::string summary;
    std::vector<std::string> problems;
    bool canShowFolder = false;
};

/// Every batch queued since the window last showed its end state. Main thread.
class DownloadSession {
public:
    const DownloadView &view() const { return view_; }
    /// For the button; empty while nothing was started.
    const std::string &folder() const { return destination_; }

    /// Whether the window has to be shown now, without taking the focus.
    bool follow(const SaveEvent &event);
    /// The user pressed Cancel; the saver's cancelAll() is the caller's.
    void cancel();
    /// The user closed the window. It stays away until the next batch.
    void closeWindow() { isClosed_ = pending_ > 0; }

private:
    void refresh();
    void showEnd();

    DownloadView view_;
    std::size_t pending_ = 0;  // batches
    std::size_t total_ = 0, done_ = 0, saved_ = 0, skipped_ = 0, failed_ = 0, cancelled_ = 0;
    std::string destination_;
    bool isCancelling_ = false, isClosed_ = false;
};

JL_COMPONENT_END
