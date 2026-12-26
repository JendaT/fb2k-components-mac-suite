#include "Bridge.h"
#include <algorithm>
#include <mutex>
#include <utility>
#include <vector>

@interface JL_OBJC_NAME(MenuTarget) : NSObject {
@public
    std::function<void(int)> _chosen;
}
- (void)choose:(NSMenuItem*)item;
@end
@implementation JL_OBJC_NAME(MenuTarget)
- (void)choose:(NSMenuItem*)item {
    const auto chosen = _chosen;                                   // what it does may throw the menu away
    if (chosen) chosen(static_cast<int>(item.tag));
}
@end

JL_BEGIN
std::string str(NSString* s) {
    const NSUInteger n = s.length;
    if (n == 0) return {};
    std::u16string units(n, u'\0');
    static_assert(sizeof(unichar) == sizeof(char16_t));
    [s getCharacters:reinterpret_cast<unichar*>(units.data()) range:NSMakeRange(0, n)];
    return text::fromUtf16(units);
}
std::optional<std::string> strictStr(NSString* s) {
    if (!s) return std::nullopt;
    const NSUInteger n = s.length;
    for (NSUInteger i = 0; i < n; ++i) {
        const unichar c = [s characterAtIndex:i];
        if (!CFStringIsSurrogateHighCharacter(c) && !CFStringIsSurrogateLowCharacter(c)) continue;
        if (CFStringIsSurrogateLowCharacter(c) || i + 1 == n || !CFStringIsSurrogateLowCharacter([s characterAtIndex:i + 1])) return std::nullopt;
        ++i;
    }
    return str(s);
}
NSString* nsWhole(std::string_view s) {
    constexpr std::string_view kMark = "\xEF\xBB\xBF";
    return nsOrNil(s.starts_with(kMark) ? std::string(kMark) + std::string(s) : std::string(s));   // one of two is dropped
}
NSData* data(SharedBytes b) {
    if (!b || b->empty()) return NSData.data;
    // The block holds b until the NSData goes.
    return [[NSData alloc] initWithBytesNoCopy:const_cast<std::uint8_t*>(b->data()) length:b->size() deallocator:^(void*, NSUInteger) { (void)b; }];
}
Bytes bytes(NSData* d) {
    Bytes out(d.length);
    if (!out.empty()) [d getBytes:out.data() length:out.size()];
    return out;
}
NSArray<NSString*>* ns(std::span<const std::string> v) {
    NSMutableArray* out = [NSMutableArray arrayWithCapacity:v.size()];
    for (const std::string& s : v) [out addObject:ns(std::string_view(s))];
    return out;
}
std::vector<std::string> strs(NSArray<NSString*>* a) {
    std::vector<std::string> out;
    out.reserve(a.count);
    for (NSString* s in a) out.push_back(str(s));
    return out;
}
CGPathRef newPath(const Path& p) {
    const CGMutablePathRef out = CGPathCreateMutable();
    for (const PathSegment& s : p) switch (s.kind) {
        case PathSegment::Kind::Move: CGPathMoveToPoint(out, nullptr, s.a.x, s.a.y); break;
        case PathSegment::Kind::Line: CGPathAddLineToPoint(out, nullptr, s.a.x, s.a.y); break;
        case PathSegment::Kind::Cubic: CGPathAddCurveToPoint(out, nullptr, s.a.x, s.a.y, s.b.x, s.b.y, s.c.x, s.c.y); break;
        case PathSegment::Kind::Close: CGPathCloseSubpath(out); break;
    }
    return out;
}

NSIndexSet* ns(const IndexSet& s) {
    NSMutableIndexSet* out = [NSMutableIndexSet indexSet];
    for (const IndexSet::Range& r : s.ranges()) {
        const std::int64_t begin = std::max<std::int64_t>(r.begin, 0);
        if (r.end > begin) [out addIndexesInRange:NSMakeRange(static_cast<NSUInteger>(begin), static_cast<NSUInteger>(r.end - begin))];
    }
    return out;
}
IndexSet indexSet(NSIndexSet* s) {
    __block IndexSet out;
    [s enumerateRangesUsingBlock:^(NSRange r, BOOL*) { out.add({static_cast<std::int64_t>(r.location), static_cast<std::int64_t>(NSMaxRange(r))}); }];
    return out;
}
NSRange utf16Range(std::string_view s, text::Match m) { return NSMakeRange(text::utf16Length(s.substr(0, m.at)), text::utf16Length(s.substr(m.at, m.length))); }
NSError* ns(const Error& e, NSString* domain) { return [NSError errorWithDomain:domain code:e.code userInfo:@{NSLocalizedDescriptionKey: ns(std::string_view(e.message))}]; }

static NSColor* systemColour(Role role) {                          // as shared/UIStyles.h has them
    switch (role) {
        case Role::Background: case Role::HeaderBackground: return NSColor.controlBackgroundColor;
        case Role::AlternateBackground: return [NSColor.controlBackgroundColor blendedColorWithFraction:0.03 ofColor:NSColor.labelColor] ?: NSColor.controlBackgroundColor;
        case Role::Text: return NSColor.labelColor;
        case Role::SecondaryText: return NSColor.secondaryLabelColor;
        case Role::TertiaryText: return NSColor.tertiaryLabelColor;
        case Role::Highlight: return NSColor.selectedContentBackgroundColor;
        case Role::HighlightText: return NSColor.selectedMenuItemTextColor;
        case Role::InactiveHighlight: return NSColor.unemphasizedSelectedContentBackgroundColor;
        case Role::Separator: return NSColor.separatorColor;
        case Role::Accent: return NSColor.controlAccentColor;
        case Role::Glass: return NSColor.clearColor;               // an effect view behind the content makes it
        case Role::Red: return NSColor.systemRedColor;
        case Role::Orange: return NSColor.systemOrangeColor;
    }
    return NSColor.labelColor;
}
NSColor* colour(const Paint& p, NSAppearance* a) {
    if (const Colour* c = std::get_if<Colour>(&p.source)) {
        const Rgba& v = c->value;
        return c->space == ColourSpace::DisplayP3 ? [NSColor colorWithDisplayP3Red:v.r green:v.g blue:v.b alpha:v.a * p.alpha] : [NSColor colorWithSRGBRed:v.r green:v.g blue:v.b alpha:v.a * p.alpha];
    }
    const Role role = std::get<Role>(p.source);
    if (!a && p.alpha == 1) return systemColour(role);
    __block NSColor* out = nil;
    [(a ?: NSAppearance.currentDrawingAppearance) performAsCurrentDrawingAppearance:^{
        NSColor* fixed = [systemColour(role) colorUsingType:NSColorTypeComponentBased] ?: systemColour(role);
        out = p.alpha == 1 ? fixed : [fixed colorWithAlphaComponent:fixed.alphaComponent * p.alpha];
    }];
    return out;
}
static NSFont* makeFont(const Font& f, bool& replaced) {
    double size = 13;
    int weight = 400;
    switch (f.role) {
        case FontRole::Body: break;
        case FontRole::BodyMedium: weight = 500; break;
        case FontRole::Small: size = 11; break;
        case FontRole::Header: size = 12; break;
        case FontRole::Title: size = 15; weight = 600; break;
        case FontRole::Monospaced: size = 12; break;
    }
    if (f.size > 0) size = f.size;
    if (f.weight != 0) weight = f.weight;
    const NSFontWeight w = weight >= 700 ? NSFontWeightBold : weight >= 600 ? NSFontWeightSemibold : weight >= 500 ? NSFontWeightMedium : NSFontWeightRegular;
    const double made = f.shrunkFrom > 0 ? f.shrunkFrom : size;
    const auto ask = [&] { return f.role == FontRole::Monospaced ? [NSFont monospacedSystemFontOfSize:made weight:w] : f.fixedDigits ? [NSFont monospacedDigitSystemFontOfSize:made weight:w] : [NSFont systemFontOfSize:made weight:w]; };
    // AppKit (seen on macOS 27.3.1) now and then gives nil and has the font when asked again. An attribute of nil throws.
    NSFont* out = ask();
    for (int more = 0; !out && more < 3; ++more) out = ask();
    if ((replaced = !out)) out = [NSFont systemFontOfSize:made weight:w];
    if (f.italic) out = [NSFont fontWithDescriptor:[out.fontDescriptor fontDescriptorWithSymbolicTraits:out.fontDescriptor.symbolicTraits | NSFontDescriptorTraitItalic] size:made] ?: out;
    if (made != size) out = [NSFont fontWithDescriptor:out.fontDescriptor size:size] ?: out;
    return out;
}
// Kept, because a canvas asks for every text it draws and AppKit takes microseconds each time.
NSFont* font(const Font& f) {
    static std::mutex mutex;
    static std::vector<std::pair<Font, NSFont*>> kept;
    constexpr std::size_t kMost = 32;                              // text that is fitted to its box asks for ever new sizes
    std::lock_guard lock(mutex);
    for (const auto& [of, made] : kept) if (of == f) return made;
    bool replaced = false;
    NSFont* made = makeFont(f, replaced);
    if (replaced) return made;                                     // the right one may come next time
    if (kept.size() >= kMost) kept.clear();
    kept.emplace_back(f, made);
    return made;
}

unsigned modifiers(NSEventModifierFlags f) {
    return (f & NSEventModifierFlagShift ? ModShift : 0u) | (f & NSEventModifierFlagCommand ? ModPrimary : 0u) | (f & NSEventModifierFlagOption ? ModAlt : 0u) | (f & NSEventModifierFlagControl ? ModMacControl : 0u);
}
PointerInput pointer(NSEvent* e, NSView* v) {
    PointerInput p;
    p.at = point([v convertPoint:e.locationInWindow fromView:nil]);
    p.modifiers = modifiers(e.modifierFlags);
    switch (e.type) {
        case NSEventTypeRightMouseDown: case NSEventTypeRightMouseUp: case NSEventTypeRightMouseDragged: p.secondary = true; break;
        case NSEventTypeLeftMouseDown: case NSEventTypeLeftMouseUp: case NSEventTypeLeftMouseDragged: p.secondary = (p.modifiers & ModMacControl) != 0; break;
        default: return p;                                         // clickCount throws for some of the others
    }
    p.clicks = static_cast<int>(e.clickCount);
    return p;
}
std::optional<KeyInput> key(NSEvent* e) {
    if (e.type != NSEventTypeKeyDown && e.type != NSEventTypeKeyUp) return std::nullopt;
    NSString* plain = e.charactersIgnoringModifiers;
    if (plain.length == 0) return std::nullopt;
    KeyInput k;
    k.modifiers = modifiers(e.modifierFlags);
    k.repeat = e.isARepeat;
    const unichar c = [plain characterAtIndex:0];
    switch (c) {
        case NSUpArrowFunctionKey: k.key = Key::Up; break;
        case NSDownArrowFunctionKey: k.key = Key::Down; break;
        case NSLeftArrowFunctionKey: k.key = Key::Left; break;
        case NSRightArrowFunctionKey: k.key = Key::Right; break;
        case NSPageUpFunctionKey: k.key = Key::PageUp; break;
        case NSPageDownFunctionKey: k.key = Key::PageDown; break;
        case NSHomeFunctionKey: k.key = Key::Home; break;
        case NSEndFunctionKey: k.key = Key::End; break;
        case NSDeleteFunctionKey: k.key = Key::Delete; break;
        case NSF2FunctionKey: k.key = Key::F2; break;
        case NSCarriageReturnCharacter: case NSNewlineCharacter: case NSEnterCharacter: k.key = Key::Return; break;
        case NSTabCharacter: case NSBackTabCharacter: k.key = Key::Tab; break;
        case NSDeleteCharacter: case NSBackspaceCharacter: k.key = Key::Backspace; break;
        case 0x1B: k.key = Key::Escape; break;
        case ' ': k.key = Key::Space; k.text = " "; break;
        default:
            if (c < 0x20 || (c >= 0xF700 && c <= 0xF8FF)) return std::nullopt;   // the other function keys
            k.key = Key::Character;
            // With Control the typed text is a control character.
            k.text = str(k.modifiers & ModMacControl ? plain : e.characters);
            if (k.text.empty()) return std::nullopt;
    }
    return k;
}

static void fill(NSMenu* menu, std::span<const MenuItem> items, JL_OBJC_NAME(MenuTarget)* target) {
    menu.autoenablesItems = NO;
    for (const MenuItem& i : items) {
        NSMenuItem* made = nil;
        NSString* title = ns(std::string_view(i.title));
        if (i.kind == MenuItem::Kind::Separator) made = [NSMenuItem separatorItem];
        if (i.kind == MenuItem::Kind::Heading) if (@available(macOS 14.0, *)) made = [NSMenuItem sectionHeaderWithTitle:title];
        if (!made) {
            made = [[NSMenuItem alloc] initWithTitle:title action:nil keyEquivalent:@""];
            made.enabled = i.enabled && i.kind != MenuItem::Kind::Heading;
            made.state = i.mixed ? NSControlStateValueMixed : i.checked ? NSControlStateValueOn : NSControlStateValueOff;
        }
        if (i.kind == MenuItem::Kind::Command) {
            made.tag = i.id;
            made.target = target;
            made.action = @selector(choose:);
            made.representedObject = target;                       // the target alone isn't kept
        }
        if (i.kind == MenuItem::Kind::Submenu) {
            made.submenu = [[NSMenu alloc] initWithTitle:title];
            fill(made.submenu, i.children, target);
        }
        if (i.indent > 0) made.indentationLevel = std::min(i.indent, 15);   // AppKit throws above that
        [menu addItem:made];
    }
}
NSMenu* menu(std::span<const MenuItem> items, std::function<void(int id)> chosen) {
    JL_OBJC_NAME(MenuTarget)* target = [JL_OBJC_NAME(MenuTarget) new];
    target->_chosen = std::move(chosen);
    NSMenu* out = [[NSMenu alloc] initWithTitle:@""];
    fill(out, items, target);
    return out;
}

HostParameters hostParameters(id parameters) {
    HostParameters out;
    if (![parameters isKindOfClass:NSDictionary.class]) return out;
    for (id k in (NSDictionary*)parameters) {
        id v = ((NSDictionary*)parameters)[k];
        if (![k isKindOfClass:NSString.class] || ![v isKindOfClass:NSString.class]) continue;
        const char* name = [k UTF8String];
        const char* value = [v UTF8String];
        if (name && value) out.insert_or_assign(name, value);
    }
    return out;
}
bool catchObjc(void (*body)(void*), void* context, std::string& what) {
    @try {
        body(context);
        return true;
    } @catch (NSException* e) {
        what = str(e.name) + ": " + str(e.reason);
        return false;
    }
}
JL_END
