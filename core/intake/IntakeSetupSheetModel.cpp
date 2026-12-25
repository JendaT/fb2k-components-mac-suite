//
//  IntakeSetupSheetModel.cpp
//  foo_jl_intake
//

#include "intake/IntakeSetupSheetModel.h"

#include <algorithm>
#include <optional>
#include <utility>

JL_COMPONENT_BEGIN(intake)

namespace {

std::optional<SetupPage> pageOf(SetupPart field) {
    switch (field) {
        case SetupPart::LibraryField:
        case SetupPart::HiresField: return SetupPage::Library;
        case SetupPart::JournalField: return SetupPage::Journal;
        case SetupPart::RulesField: return SetupPage::Rules;
        default: return std::nullopt;
    }
}

} // anonymous namespace

SetupSheetModel::SetupSheetModel(std::shared_ptr<SetupSheetEvents> events) : events_(std::move(events)) {}

bool SetupSheetModel::show(const SetupModel &model) {
    const bool build = !built_ || model.page != model_.page || model.mode != model_.mode;
    model_ = model;
    built_ = true;
    if (build) {
        inputs_ = setupInputs(model_);
    } else if (model_.page == SetupPage::Income && inputs_.income != model_.spec.income) {
        inputs_.income = model_.spec.income;
        if (onRows) onRows();
    }
    return build;
}

// --- edits ---

bool SetupSheetModel::shows(std::optional<SetupPage> page) const {
    return built_ && page == model_.page;
}

void SetupSheetModel::reportSpec() {
    SetupSpec spec = model_.spec;
    if (model_.page == SetupPage::Income) {
        spec.income = inputs_.income;
    } else if (model_.page == SetupPage::Library) {
        spec.library = inputs_.library;
        spec.hiresLibrary = inputs_.sameAsLibrary ? std::string() : inputs_.hiresLibrary;
    } else {
        return;
    }
    events_->setSpec(spec);
}

void SetupSheetModel::typed(SetupPart field, const std::string &content) {
    if (!shows(pageOf(field))) return;
    switch (field) {
        case SetupPart::LibraryField:
            inputs_.library = content;
            reportSpec();
            break;
        case SetupPart::HiresField:
            inputs_.hiresLibrary = content;
            reportSpec();
            break;
        case SetupPart::JournalField:
            inputs_.journalPath = content;
            events_->setJournalPath(content);
            break;
        case SetupPart::RulesField:
            inputs_.rulesDir = content;
            events_->setRulesDir(content);
            break;
        default: break;
    }
}

void SetupSheetModel::typedInRow(std::size_t row, SetupCell cell, const std::string &content) {
    if (!shows(SetupPage::Income) || row >= inputs_.income.size()) return;
    SetupIncome &income = inputs_.income[row];
    switch (cell) {
        case SetupCell::Name: income.name = content; break;
        case SetupCell::Folder: income.path = content; break;
        case SetupCell::Type: income.sourceType = content; break;
    }
    reportSpec();
}

void SetupSheetModel::setSameAsLibrary(bool on) {
    if (!shows(SetupPage::Library)) return;
    inputs_.sameAsLibrary = on;
    reportSpec();
}

void SetupSheetModel::rowsChanged() {
    if (onRows) onRows();
    reportSpec();
}

void SetupSheetModel::addFolders(const std::vector<std::string> &folders) {
    if (!shows(SetupPage::Income) || folders.empty()) return;
    for (const std::string &folder : folders) {
        SetupIncome income;
        income.path = folder;
        income.name = defaultIncomeName(folder, model_.style);
        income.sourceType = setupSourceTypes().front();
        inputs_.income.push_back(std::move(income));
    }
    rowsChanged();
}

void SetupSheetModel::removeRows(const std::vector<std::size_t> &rows) {
    if (!shows(SetupPage::Income) || rows.empty()) return;
    std::vector<SetupIncome> kept;
    for (std::size_t i = 0; i < inputs_.income.size(); i++) {
        if (std::find(rows.begin(), rows.end(), i) == rows.end()) kept.push_back(inputs_.income[i]);
    }
    inputs_.income = std::move(kept);
    inputs_.selectedRows = 0;
    rowsChanged();
}

// --- clicks ---

void SetupSheetModel::leftPressed() {
    events_->closePressed();
}

void SetupSheetModel::backPressed() {
    events_->back();
}

void SetupSheetModel::rightPressed() {
    const SetupFooter f = footer();
    if (!f.rightEnabled) return;
    switch (f.action) {
        case SetupAction::None: break;
        case SetupAction::Continue: events_->continuePressed(); break;
        case SetupAction::Create: events_->createPressed(); break;
        case SetupAction::Build: events_->buildPressed(); break;
        case SetupAction::Close: events_->closePressed(); break;
    }
}

void SetupSheetModel::checkAgainPressed() {
    events_->checkAgain();
}

void SetupSheetModel::ownerClosed() {
    events_->closePressed();
}

JL_COMPONENT_END
