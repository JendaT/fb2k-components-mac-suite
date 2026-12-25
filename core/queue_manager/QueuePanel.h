#pragma once
#include "common/Input.h"
#include "queue_manager/QueueConfig.h"
JL_COMPONENT_BEGIN(queue_manager)

// The panel apart from its controls: texts, colours, menu and keys.

struct QueueRow { std::string artistTitle, duration; };            // made when the list is read; edited tags show at the next change of the queue

// The bytes as foobar2000 gave them. Where they aren't valid UTF-8, column.unreadable is shown.
std::string cellText(const ColumnInfo& column, const QueueRow& row, std::size_t index);
Role textRole(const ColumnInfo& column, bool selected);
std::string accessibilityText(std::size_t count);                  // of the whole list

enum MenuCommand : int { MenuStopAfterQueue = 1, MenuOnlyOnce = 2 };
struct PanelMenuItem { MenuItem item; int indent = 0; };
std::vector<PanelMenuItem> contextMenu(bool stopAfterQueue, bool onlyOnce);

enum class PanelAction { None, RemoveSelected, PlaySelected };
PanelAction actionFor(const KeyInput& key);                        // None: the key is left to the platform

JL_COMPONENT_END
