//
//  ConnectPrompt.cpp
//  foo_jl_scrobble_mac
//

#include "scrobble/ConnectPrompt.h"

#include "common/Text.h"

JL_COMPONENT_BEGIN(scrobble)

/// "User token" -> "user token", "API key" stays
static std::string lowercasedFirst(const std::string& label) {
    if (label.starts_with("API")) return label;
    return text::lower(label.substr(0, 1)) + label.substr(1);
}

ConnectForm connectForm(const Account& account, const std::string& server, const std::string& username, const std::string& secret, const std::string& error) {
    using What = ConnectForm::Field::What;
    const ServiceInfo& info = account.info();
    ConnectForm form;
    form.title = std::string("Connect to ") + info.name;
    form.warning = !error.empty();
    form.message = form.warning ? error : info.hint ? info.hint : "";
    if (info.needsServer()) form.fields.push_back({What::Server, "Server address", "https://", server});
    if (info.signInKind() == SignInKind::HandlePassword) form.fields.push_back({What::Username, "Handle", "name.bsky.social", username});
    if (info.signInKind() != SignInKind::Browser) form.fields.push_back({What::Secret, info.secretLabel, "", secret, true});
    if (info.helpUrl) {
        form.helpTitle = "Get the " + lowercasedFirst(info.secretLabel) + "...";
        form.helpUrl = info.helpUrl;
    }
    form.buttons = {"Connect", "Cancel"};
    if (account.needsSignIn()) form.buttons.push_back("Disconnect");
    return form;
}

namespace {

/// One attempt of the user, kept by whatever it waits for
struct Attempt : std::enable_shared_from_this<Attempt> {
    Attempt(Account& a, AskConnect f, std::shared_ptr<Prompts> p, std::shared_ptr<Executor> e)
        : account(a), askUser(std::move(f)), prompts(std::move(p)), executor(std::move(e)) {}

    void submit() {
        account.connect(server, username, secret, [self = shared_from_this()](const std::optional<std::string>& error) {
            if (!error) return;
            // Not from here: whoever tells is in the middle of something
            self->again = self->executor->after(Millis(0), [self, error = *error] {
                self->again.reset();
                self->ask(error);
            }, WhileTracking::Wait);
        });
    }
    void ask(const std::string& error) {
        ConnectForm form = connectForm(account, server, username, secret, error);
        std::vector<ConnectForm::Field> fields = form.fields;
        askUser(std::move(form), [self = shared_from_this(), fields = std::move(fields)](const ConnectAnswer& answer) { self->answered(fields, answer); });
    }
    void answered(const std::vector<ConnectForm::Field>& fields, const ConnectAnswer& answer) {
        using What = ConnectForm::Field::What;
        if (answer.button == 2) disconnectService(account, *prompts);
        if (answer.button != 0) return;
        for (std::size_t i = 0; i < fields.size() && i < answer.values.size(); ++i) {
            const What what = fields[i].what;
            (what == What::Server ? server : what == What::Username ? username : secret) = answer.values[i];
        }
        submit();
    }

    Account& account;
    const AskConnect askUser;
    const std::shared_ptr<Prompts> prompts;
    const std::shared_ptr<Executor> executor;
    std::string server, username, secret;
    TimerToken again;
};

} // namespace

void connectService(Account& account, AskConnect ask, std::shared_ptr<Prompts> prompts, std::shared_ptr<Executor> executor) {
    const auto attempt = std::make_shared<Attempt>(account, std::move(ask), std::move(prompts), std::move(executor));
    const ServiceInfo& info = account.info();
    if (info.needsServer()) attempt->server = account.server();
    attempt->username = account.username();
    if (info.signInKind() == SignInKind::Browser && !info.needsServer() && !account.needsSignIn()) attempt->submit();
    else attempt->ask("");
}

void disconnectService(Account& account, Prompts& prompts) {
    const std::size_t queued = account.queuedCount();
    if (queued == 0) {
        account.disconnect(false);
        return;
    }
    Prompt question;
    question.title = std::to_string(queued) + " scrobbles have not been sent to " + account.info().name + " yet.";
    question.message = "Keep them until you connect again, or delete them?";
    question.buttons = {"Disconnect and Keep", "Disconnect and Delete", "Cancel"};
    question.cancel = 2;
    question.warning = true;
    prompts.ask(std::move(question), [&account](int button) {
        if (button != 2) account.disconnect(button == 1);
    });
}

JL_COMPONENT_END
