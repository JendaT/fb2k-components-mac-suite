//
//  IntakeDeleteForm.h
//  foo_jl_intake
//
//  The question of Delete local copy… (IntakeGcPlan): the files, and the
//  playlist rows that still play them. "Swap, then delete" is there only when
//  a swap can move every one of those rows. gc's own list may come while the
//  question is open: the text changes then, never the buttons.
//
//  The buttons, in this order: Delete, marked as destructive; "Cancel", which
//  Escape presses; "Swap, then delete", if it is offered. Return presses none.
//
//  Main thread only.
//

#pragma once

#include <functional>
#include <string>
#include <utility>

#include "common/Base.h"

JL_COMPONENT_BEGIN(intake)

inline constexpr const char *kDeleteButton = "Delete";
inline constexpr const char *kSwapThenDeleteButton = "Swap, then delete";

enum class DeleteAnswer { Cancel, Delete, SwapThenDelete };

class DeleteForm {
public:
    DeleteForm(std::string title, std::string message, bool offersSwap)
        : title_(std::move(title)), message_(std::move(message)), offersSwap_(offersSwap) {}

    const std::string &title() const { return title_; }
    const std::string &message() const { return message_; }
    bool offersSwap() const { return offersSwap_; }

    // The view: `changed` runs when the message is another one, until the view
    // sets an empty one.
    void onChange(std::function<void()> changed) { changed_ = std::move(changed); }
    void setMessage(std::string message) {
        message_ = std::move(message);
        if (changed_) changed_();
    }

private:
    std::string title_;
    std::string message_;
    bool offersSwap_;
    std::function<void()> changed_;
};

JL_COMPONENT_END
