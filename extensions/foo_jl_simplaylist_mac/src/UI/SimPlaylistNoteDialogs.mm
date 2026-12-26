//
//  SimPlaylistNoteDialogs.mm
//  foo_simplaylist_mac
//

#import "SimPlaylistNoteDialogs.h"

#include "Bridge.h"
#include "MacPrompts.h"
#import "SimPlaylistNoteEditor.h"

#import <Cocoa/Cocoa.h>

using jl::Prompt;
using jl::simplaylist::NoteForm;

namespace simplaylist {

namespace {

struct Dialogs final : jl::simplaylist::NoteDialogs {
    void write(NoteForm form, std::function<void(std::optional<NoteForm>)> onMain) override {
        SimPlaylistNoteEditor *editor = [[SimPlaylistNoteEditor alloc] initWithTitle:jl::ns(form.title)
                                                                                text:jl::ns(form.words)
                                                                               style:jl::ns(form.style)
                                                                             problem:form.problem.empty() ? nil : jl::ns(form.problem)];
        if (![editor run]) {
            onMain(std::nullopt);
            return;
        }
        form.words = jl::str(editor.text);
        form.style = jl::str(editor.style);
        onMain(std::move(form));
    }
    void ask(Prompt prompt, bool destroys, std::function<void(int)> onMain) override {
        NSAlert *alert = jl::alertFor(prompt);
        alert.buttons.firstObject.hasDestructiveAction = destroys;
        const int button = jl::answerOf(prompt, [alert runModal]);
        if (onMain) onMain(button);
    }
    void copy(const std::string &words) override {
        [NSPasteboard.generalPasteboard clearContents];
        [NSPasteboard.generalPasteboard setString:jl::ns(words) forType:NSPasteboardTypeString];
    }
};

}  // namespace

jl::simplaylist::NoteDialogs &noteDialogs() {
    static Dialogs &dialogs = *new Dialogs();   // never destroyed, as the panels' parts
    return dialogs;
}

}  // namespace simplaylist
