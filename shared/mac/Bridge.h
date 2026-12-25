#pragma once
#import <AppKit/AppKit.h>
#include "ObjcName.h"
#include "common/Collections.h"
#include "common/DateTime.h"
#include "common/Drawing.h"
#include "common/Host.h"
#include "common/Input.h"
#include "common/Text.h"
// Between the core's types and Apple's, for .mm files. After "using namespace jl" the names Rect and Point are also
// those of MacTypes.h: write jl::Rect.
JL_BEGIN
// Both ns and nsOrNil drop a U+FEFF at the start, one of them, and make U+FFFD of a byte A9 on its own, as Foundation does.
inline NSString* _Nullable nsOrNil(std::string_view s) {           // invalid UTF-8 gives nil: use it where the old code relied on nil
    return [[NSString alloc] initWithBytes:s.empty() ? "" : s.data() length:s.size() encoding:NSUTF8StringEncoding];
}
inline NSString* _Nonnull ns(std::string_view s) { return nsOrNil(s) ?: @""; }   // invalid UTF-8 gives @"", never nil
NSString* _Nullable nsWhole(std::string_view s);                   // nsOrNil, but a U+FEFF at the start stays: for names and tags that go back to where they came from
std::string str(NSString* _Nullable s);                            // nil gives ""; a lone surrogate becomes U+FFFD
std::optional<std::string> strictStr(NSString* _Nullable s);       // nothing for nil and for a lone surrogate, which no file could hold
inline std::optional<std::string> optStr(NSString* _Nullable s) { return s ? std::optional(str(s)) : std::nullopt; }
NSData* _Nonnull data(SharedBytes b);                              // no copy, keeps b alive
Bytes bytes(NSData* _Nullable d);
NSArray<NSString*>* _Nonnull ns(std::span<const std::string> v);
std::vector<std::string> strs(NSArray<NSString*>* _Nullable a);

inline NSDate* _Nonnull ns(WallTime t) { return [NSDate dateWithTimeIntervalSince1970:unixSeconds(t)]; }
inline NSDate* _Nullable nsOrNil(std::optional<WallTime> t) { return t ? ns(*t) : nil; }
inline std::optional<WallTime> wallTime(NSDate* _Nullable d) { return d ? std::optional(fromUnixSeconds(d.timeIntervalSince1970)) : std::nullopt; }

inline CGRect cg(const Rect& r) { return CGRectMake(r.x, r.y, r.w, r.h); }
inline Rect rect(CGRect r) { return {r.origin.x, r.origin.y, r.size.width, r.size.height}; }
inline CGPoint cg(Point p) { return CGPointMake(p.x, p.y); }
inline Point point(CGPoint p) { return {p.x, p.y}; }
inline CGSize cg(Size s) { return CGSizeMake(s.w, s.h); }
inline Size size(CGSize s) { return {s.width, s.height}; }
CGPathRef _Nonnull newPath(const Path& p) CF_RETURNS_RETAINED;

NSIndexSet* _Nonnull ns(const IndexSet& s);                        // indexes below 0 are left out
IndexSet indexSet(NSIndexSet* _Nullable s);
NSRange utf16Range(std::string_view s, text::Match m);             // UTF-8 offsets to NSString ones
NSError* _Nonnull ns(const Error& e, NSString* _Nonnull domain);

// Without an appearance a role gives the system's colour, which changes with it; but with an alpha it is worked out for the appearance of now.
NSColor* _Nonnull colour(const Paint& p, NSAppearance* _Nullable a);
NSFont* _Nonnull font(const Font& f);

unsigned modifiers(NSEventModifierFlags f);
PointerInput pointer(NSEvent* _Nonnull e, NSView* _Nonnull v);     // in the view's coordinates. secondary: the right button, or a click with Control
std::optional<KeyInput> key(NSEvent* _Nonnull e);                  // nothing for keys that core has no name for, and dead ones

// chosen gets the item's id, on the main thread, before the menu's own call returns. The menu keeps it.
NSMenu* _Nonnull menu(std::span<const MenuItem> items, std::function<void(int id)> chosen);

HostParameters hostParameters(id _Nullable parameters);            // the dictionary of a panel's instantiate; other than strings are skipped
bool catchObjc(void (* _Nonnull body)(void* _Nullable), void* _Nullable context, std::string& what);   // for fb2kx::setForeignCatch
JL_END
