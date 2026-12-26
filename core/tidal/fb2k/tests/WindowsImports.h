#pragma once
//
//  WindowsImports.h
//
//  What a test program needs of foobar2000 only on Windows. Include it once in
//  a program.
//

#include "FakeSync.h"

// What the SDK calls of foobar2000's shared.dll here; the linker takes these in place of the DLL's.
static HANDLE __stdcall infiniteWait() {
    static const HANDLE never = CreateEventW(nullptr, TRUE, FALSE, nullptr);
    return never;
}
static void *beginCall(void *tracker, const char *) { return tracker; }
static void endCall(void *) {}
static int __stdcall compareNames(const char *a, t_size lengthA, const char *b, t_size lengthB) {
    return pfc::stricmp_ascii_ex(a, lengthA, b, lengthB);
}
extern "C" void *const __imp_GetInfiniteWaitEvent = reinterpret_cast<void *>(infiniteWait);
extern "C" void *const __imp_stricmp_utf8_ex = reinterpret_cast<void *>(compareNames);
extern "C" void *const beginCallImport __asm__("__imp_??0uCallStackTracker@@QEAA@PEBD@Z") = reinterpret_cast<void *>(beginCall);
extern "C" void *const endCallImport __asm__("__imp_??1uCallStackTracker@@QEAA@XZ") = reinterpret_cast<void *>(endCall);
extern "C" foobar2000_client *_cdecl foobar2000_get_interface(foobar2000_api *, HINSTANCE);

JL_COMPONENT_BEGIN(tidal)

struct WindowsPlaylistImports : syncing::SyncImports {
    // Not asked for.
    bool process_dropped_files(IDataObject *, pfc::list_base_t<metadb_handle_ptr> &, bool, HWND) override { return false; }
    bool process_dropped_files_check(IDataObject *) override { return false; }
    bool process_dropped_files_check_if_native(IDataObject *) override { return false; }
    IDataObject *create_dataobject(const pfc::list_base_const_t<metadb_handle_ptr> &) override { return nullptr; }
    bool process_dropped_files_check_ex(IDataObject *, DWORD *) override { return false; }
    bool process_dropped_files_delayed(dropped_files_data &, IDataObject *) override { return false; }
    void process_dropped_files_async(IDataObject *, t_uint32, HWND, process_locations_notify_ptr) override {}
};

JL_COMPONENT_END
