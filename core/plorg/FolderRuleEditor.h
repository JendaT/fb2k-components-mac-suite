//
//  FolderRuleEditor.h
//  foo_plorg
//
//  Editing where foobar2000 finds the files on Traktor's disks.
//

#pragma once

#include "common/Executor.h"
#include "common/Path.h"
#include "plorg/LinkModel.h"
#include "plorg/MirrorController.h"

#include <cstddef>
#include <functional>
#include <optional>
#include <string>
#include <utility>
#include <vector>

JL_COMPONENT_BEGIN(plorg)

// Main thread only.
class FolderRuleEditor {
public:
    struct Services {
        PlaylistLinks &links;
        std::function<std::vector<MirrorVolume>()> disks;           // those that are there
        std::function<std::string(const std::string &)> shorten;    // a path in the home folder with "~"
        std::function<std::string(const std::string &)> expand;     // and back
        path::Style style = path::kNative;
    };
    struct View {
        std::function<void()> loaded;   // all rows are others
        std::function<void()> refresh;  // the message and busy() are
    };
    FolderRuleEditor(Services services, View view) : services_(std::move(services)), view_(std::move(view)) {}

    void load();     // the saved rules, else suggested ones
    void suggest();  // in place of the rows

    const std::vector<FolderRule> &rows() const { return rows_; }  // folder: as typed, with or without "~"
    struct Message {
        std::string text;
        bool problem = false;
    };
    const Message &message() const { return message_; }
    bool busy() const { return busy_; }

    enum class Column { Disk, Prefix, Folder };
    void setText(size_t row, Column column, const std::string &text);
    void setNewTracks(size_t row, bool on);
    size_t add();                           // the new row
    std::optional<size_t> remove(size_t row);  // the row to select then

    // Nothing: saved. Otherwise the row that can't be; message() says why. Empty rows are left out.
    std::optional<size_t> save();

private:
    void show(const std::vector<FolderRule> &rules);
    bool isWhole(const std::string &folder) const;

    Services services_;
    View view_;
    std::vector<FolderRule> rows_;
    Message message_;
    bool busy_ = false;
    LifeToken life_;
};

JL_COMPONENT_END
