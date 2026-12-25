//
//  ReviewModel.h
//  core/bpm
//
//  The review window of an "Analyze BPM" run: current tag, new value, where it
//  came from and how it compares, with Double/Halve for half/double tempo
//  mistakes. Tags are written only from here, and only for checked rows. The
//  window shows what this says and tells it what the user did.
//

#pragma once

#include "bpm/TrackRow.h"
#include "common/Base.h"
#include "common/Collections.h"
#include "common/Colour.h"
#include "common/Drawing.h"

#include <cstddef>
#include <cstdint>
#include <span>
#include <string>
#include <vector>

JL_COMPONENT_BEGIN(bpm)

enum class ReviewColumn { Write, Track, Tag, New, Compare, Source };

struct ReviewColumnInfo {
    ReviewColumn column;
    const char *id;
    const char *title;
    const char *help;               // of the header
    double width, minWidth;
    double maxWidth;                // 0: no limit
    bool sortable;
    bool stretches;                 // takes what the window gains or loses in width
};
// Left to right
std::span<const ReviewColumnInfo> reviewColumns();

// Fixed texts and sizes of the window, in points
struct ReviewWindow {
    static constexpr double kWidth = 820, kHeight = 480, kMinWidth = 560, kMinHeight = 280;
    static constexpr double kMargin = 16;           // around the buttons and the summary
    static constexpr double kTableGap = 12;         // from the table to the buttons
    static constexpr double kButtonGap = 8, kButtonGroupGap = 20, kSummaryGap = 16;
    static constexpr const char *kDouble = "Double", *kDoubleHelp = "Double the new value of the selected rows";
    static constexpr const char *kHalve = "Halve", *kHalveHelp = "Halve the new value of the selected rows";
    static constexpr const char *kCancel = "Cancel";
};

struct ReviewCell {
    std::string text, help;         // empty help: none
    Align align = Align::Left;
    Role role = Role::Text;
};

struct ReviewSort {
    ReviewColumn column;
    bool ascending = true;
};

struct ReviewInput {
    TrackRow track;
    std::string title, path;
};

class ReviewModel {
public:
    explicit ReviewModel(std::vector<ReviewInput> tracks);

    std::string windowTitle() const;
    std::size_t rowCount() const { return items_.size(); }

    // Of the Write column: the box alone
    bool checked(std::size_t row) const { return items_.at(row).checked; }
    bool canCheck(std::size_t row) const { return items_.at(row).writable && items_.at(row).hasValue(); }
    void setChecked(std::size_t row, bool on) { items_.at(row).checked = on; }
    // Of the others
    ReviewCell cell(std::size_t row, ReviewColumn column) const;

    // The first key decides, the next ones among equals; rows equal in all
    // of them keep the order they have
    void sort(std::span<const ReviewSort> keys);
    // Double or Halve: the new value of the rows that have one
    void scale(const IndexSet &rows, double factor);

    // "3 from TIDAL, 9 analyzed, ..."
    std::string summary() const;
    std::string writeTitle() const;
    bool canWrite() const;

    struct Tag {
        std::size_t track;          // index in the constructor's list
        std::string value;
    };
    // The checked rows, in the order they are shown
    std::vector<Tag> tagsToWrite() const;

private:
    struct Item {
        std::size_t track = 0;
        ResultSource source = ResultSource::None;
        std::string title, path, currentText, sourceText;
        std::string titleKey, sourceKey;    // what they sort by
        double currentValue = 0.0;          // NaN when the tag is missing or unreadable
        double value = 0.0;                 // NaN when there is no result
        bool writable = false;
        bool uncertain = false;             // local analysis without a clear beat
        bool checked = false;

        bool hasValue() const;
        bool differsFromTag() const;        // writing would change the tag
        const char *comparison() const;     // same / double / half / different
    };
    static int compare(const Item &a, const Item &b, ReviewColumn column);
    std::size_t checkedCount() const;

    std::vector<Item> items_;
};

JL_COMPONENT_END
