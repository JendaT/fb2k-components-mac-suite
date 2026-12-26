#pragma once
#include "common/Input.h"
#include "common/Settings.h"
#include "playback_controls/ArrangementStore.h"

// The preferences page: which arrangements there are, with a preview to edit them in, which panel uses which, and how all
// panels behave. Main thread.
JL_COMPONENT_BEGIN(playback_controls)

// The one that JL Shell's bar uses if it was shown since the start, else that of the layout's panels.
std::string firstArrangement(ArrangementStore& store);

struct PanelUse {
    PanelKey panel;
    std::string title, help;
    std::string arrangement;                                   // the id that is chosen, or of what it shows if that one is gone
};
// The layout's panels, those with an id of their own, then JL Shell's: its bar and top band if it is installed, the others if
// they have a choice or were shown. A panel that is new gets its arrangement here.
std::vector<PanelUse> panelUses(ArrangementStore& store, bool shellInstalled);

Prompt deletePrompt(ArrangementStore& store, const ArrangementInfo& arrangement);
constexpr int kDelete = 0;                                     // its button that does it
Prompt failedPrompt(const char* what, const Error& error);

std::vector<SettingRow> behaviourRows();                       // switches
SettingRow sliderColourRow();                                  // a choice
SettingRow sliderOwnColourRow();                               // visible for SliderColour::Own

constexpr double kLeastPreview = 180, kMostPreview = 900;      // width
constexpr double kPreviewMarks[] = {304, 320};                 // JL Shell's column and its player bar
constexpr double kPreviewWidth = kPreviewMarks[1];             // at first
double previewWidth(double slider);                            // whole points, and the marks hold a slider that is near
struct PreviewHeight { const char* title; double points; };
constexpr PreviewHeight kPreviewHeights[] = {{"Player bar (60)", 60}, {"Top band (120)", 120}, {"Low (36)", 36}};

constexpr const char* kArrangementsCard = "Arrangements";
constexpr const char* kUsesCard = "Where they are used";
constexpr const char* kBehaviourCard = "Behaviour";
constexpr const char* kCopyHelp = "The first change to a built-in arrangement makes a copy. Then choose below where to use it.";
constexpr const char* kUnreadable = "Made by a newer version. It is kept, but can't be shown here.";
constexpr const char* kMarksHelp = "The marks: a column of JL Shell (304) and its player bar (320, unless made wider).";
constexpr const char* kEditedElsewhere = "A panel is being customized in its own window.";
constexpr const char* kEditHere = "Edit Here";
constexpr const char* kCopyLayoutLine = "Copy Layout Line for Another Panel";

JL_COMPONENT_END
