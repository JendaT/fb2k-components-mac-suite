//
//  IntakeSetupSheetModel.h
//  foo_jl_intake
//
//  The state behind the setup sheet's window: the SetupModel it shows last,
//  what its controls hold (SetupInputs), and what a click or an edit does.
//  A window shows what IntakeSetupPages makes of the two, and passes every
//  click and edit in here; they go on to the SetupSheetEvents.
//
//  The inputs are filled when a page is built (a new page or mode), not by
//  later renders of the same page. Every edit goes out at once: on Income
//  and Library as the whole spec, else as the path of the field. An edit of
//  a control that isn't on the page shown is ignored: a folder chooser can
//  return after its page has gone.
//
//  An event may lead to another show(), and to the end of the sheet, before
//  the call that caused it returns. A window therefore stays alive until its
//  button's action is over.
//
//  Main thread only.
//

#pragma once

#include "common/Base.h"

#include <functional>
#include <memory>
#include <optional>
#include <string>
#include <vector>

#include "intake/IntakeSetupPages.h"

JL_COMPONENT_BEGIN(intake)

// What the sheet tells the flow: SetupController's methods of these names.
struct SetupSheetEvents {
    virtual ~SetupSheetEvents() = default;
    virtual void continuePressed() = 0;
    virtual void back() = 0;
    // Cancel, Later, Close and Done, Escape, and the owner window closing.
    virtual void closePressed() = 0;
    virtual void checkAgain() = 0;
    virtual void createPressed() = 0;
    virtual void buildPressed() = 0;
    virtual void setSpec(const SetupSpec &spec) = 0;
    virtual void setJournalPath(const std::string &path) = 0;
    virtual void setRulesDir(const std::string &path) = 0;
};

class SetupSheetModel {
public:
    explicit SetupSheetModel(std::shared_ptr<SetupSheetEvents> events);

    // The income rows are others now: the table reads them again, but not
    // while one of its cells is being edited. Set before the first show().
    std::function<void()> onRows;

    // True: another page or mode, whose items have to be built.
    bool show(const SetupModel &model);
    const SetupModel &shown() const { return model_; }
    const SetupInputs &inputs() const { return inputs_; }
    std::vector<SetupPartState> state(double now) const { return setupPageState(model_, inputs_, now); }
    SetupFooter footer() const { return setupFooter(model_); }

    // --- edits ---
    void typed(SetupPart field, const std::string &content);
    // Type: the choice. A row that isn't there is ignored.
    void typedInRow(std::size_t row, SetupCell cell, const std::string &content);
    void setSameAsLibrary(bool on);
    void selectRows(std::size_t count) { inputs_.selectedRows = count; }
    // Folders from the chooser: rows at the end, named by their folders.
    void addFolders(const std::vector<std::string> &folders);
    void removeRows(const std::vector<std::size_t> &rows);

    // --- clicks ---
    void leftPressed();
    void backPressed();
    void rightPressed();
    void checkAgainPressed();
    void ownerClosed();

private:
    bool shows(std::optional<SetupPage> page) const;
    void rowsChanged();
    void reportSpec();

    std::shared_ptr<SetupSheetEvents> events_;
    SetupModel model_;
    SetupInputs inputs_;
    bool built_ = false;
};

JL_COMPONENT_END
