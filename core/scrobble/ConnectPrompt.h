//
//  ConnectPrompt.h
//  foo_jl_scrobble_mac
//
//  Connecting a scrobbling service and disconnecting it: what the user is
//  asked, and what the answers do
//

#pragma once

#include "scrobble/Account.h"

JL_COMPONENT_BEGIN(scrobble)

/// A dialog with a title, a message, labelled one-line fields below each other, a small help button under them, and buttons
struct ConnectForm {
    // In points
    static constexpr double kWidth = 320, kSpacing = 4, kFieldGap = 10;     // kFieldGap: below a field
    static constexpr double kFontSize = 11;                                 // of the labels and the help button

    struct Field {
        enum class What { Server, Username, Secret } what;
        std::string label, placeholder, value;
        bool hidden = false;                        // typed characters aren't shown
        bool operator==(const Field&) const = default;
    };
    std::string title, message;
    bool warning = false;                           // the message is an error
    std::vector<Field> fields;                      // the first one has the focus
    std::string helpTitle, helpUrl;                 // both empty: no help button. It opens the page and the dialog stays.
    std::vector<std::string> buttons;               // the first is the default, the second is for Escape
    bool operator==(const ConnectForm&) const = default;
};
struct ConnectAnswer {
    int button = 1;
    std::vector<std::string> values;                // of the fields
};
/// Shows the dialog and answers on the main thread, not before it has returned
using AskConnect = std::function<void(ConnectForm form, std::function<void(const ConnectAnswer&)> onMain)>;

/// `error`: what was wrong with the last try; empty at the first
ConnectForm connectForm(const Account& account, const std::string& server, const std::string& username, const std::string& secret, const std::string& error);

/// Asks for what the service needs and connects; asks again until it works or the user gives up. A service that needs
/// nothing goes straight to the browser. The account, `prompts` and what `ask` needs must outlive the dialogs.
void connectService(Account& account, AskConnect ask, std::shared_ptr<Prompts> prompts, std::shared_ptr<Executor> executor);

/// Asks what to do with scrobbles that haven't been sent, if there are any
void disconnectService(Account& account, Prompts& prompts);

JL_COMPONENT_END
