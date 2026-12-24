//
//  QueueConfigTests.cpp
//  foo_jl_queue_manager
//
//  Unit tests for QueueConfig: stored key names, defaults and the column
//  table. The names are in users' settings, so a change has to fail here.
//  Pure C++, compiled standalone; run by CTest and by every build of the component.
//

#include "queue_manager/QueueConfig.h"

#include <cstdio>
#include <string>

using namespace jl::queue_manager;

static int g_failures = 0;
static int g_checks = 0;

static void check(bool condition, const char* name) {
    g_checks++;
    if (!condition) {
        g_failures++;
        printf("FAIL [%s]\n", name);
    }
}

static void checkText(const char* got, const char* want) {
    g_checks++;
    if (std::string(got) != want) {
        g_failures++;
        printf("FAIL: got \"%s\" want \"%s\"\n", got, want);
    }
}

static std::string describe(const ColumnInfo& c) {
    return std::string(c.identifier) + "|" + c.displayName + "|" + (c.titleFormat ? c.titleFormat : "(none)") + "|" +
           std::to_string(c.defaultWidth) + "|" + std::to_string(c.minWidth) + "|" + std::to_string(c.maxWidth) + "|" +
           (c.flexible ? "flexible" : "fixed");
}

int main() {
    checkText(kKeyVisibleColumns, "visible_columns");
    checkText(kKeyColumnWidthsJson, "column_widths_json");
    checkText(kKeyTransparentBackground, "transparent_background");
    checkText(kKeyPersistQueue, "persist_queue");
    checkText(kKeySavedQueue, "saved_queue");
    checkText(kKeyStopAfterQueue, "stop_after_queue");
    checkText(kKeyStopAfterQueueOnce, "stop_after_queue_once");

    checkText(kDefaultVisibleColumns, "queue_index,artist_title,duration");
    checkText(kDefaultColumnWidthsJson, "{}");
    check(kDefaultTransparentBackground, "transparent by default");
    check(kDefaultPersistQueue, "queue kept by default");
    check(!kDefaultStopAfterQueue, "stop after queue off by default");
    check(!kDefaultStopAfterQueueOnce, "only once off by default");

    const char* const columns[] = {
        "queue_index|#|(none)|30|30|50|fixed",
        "artist_title|Artist - Title|[%artist% - ]%title%|200|100|0|flexible",
        "artist|Artist|%artist%|120|60|0|flexible",
        "title|Title|%title%|150|60|0|flexible",
        "album|Album|%album%|150|60|0|flexible",
        "duration|Duration|%length%|60|50|80|fixed",
        "codec|Codec|%codec%|80|50|120|fixed",
    };
    const size_t count = sizeof(columns) / sizeof(columns[0]);
    check(kAvailableColumnsCount == count, "number of columns");
    for (size_t i = 0; i < count && i < kAvailableColumnsCount; i++) {
        checkText(describe(kAvailableColumns[i]).c_str(), columns[i]);
        check(findColumn(kAvailableColumns[i].identifier) == &kAvailableColumns[i], "column found by identifier");
    }
    check(findColumn("") == nullptr, "empty identifier");
    check(findColumn("Title") == nullptr, "identifiers are case-sensitive");
    check(kOrphanPlaylistIndex == static_cast<size_t>(-1), "orphan index");

    if (g_failures > 0) {
        printf("QueueConfigTests: %d of %d checks FAILED\n", g_failures, g_checks);
        return 1;
    }
    printf("QueueConfigTests: all %d checks passed\n", g_checks);
    return 0;
}
