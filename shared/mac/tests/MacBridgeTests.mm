#include "Bridge.h"
#import <objc/runtime.h>
#include "common/tests/Check.h"
using namespace jl;

namespace {
NSEvent* mouse(NSEventType type, NSEventModifierFlags flags, NSInteger clicks) {
    return [NSEvent mouseEventWithType:type location:NSMakePoint(10, 20) modifierFlags:flags timestamp:0 windowNumber:0 context:nil eventNumber:0 clickCount:clicks pressure:1];
}
NSEvent* pressed(NSString* characters, NSString* plain, NSEventModifierFlags flags) {
    return [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags timestamp:0 windowNumber:0 context:nil characters:characters charactersIgnoringModifiers:plain isARepeat:YES keyCode:0];
}
}

TEST(strings) {
    CHECK([ns(std::string_view("Žluťoučký 🎵")) isEqualToString:@"Žluťoučký 🎵"]);
    CHECK([ns(std::string_view()) isEqualToString:@""]);
    CHECK([ns(std::string_view("\xFF")) isEqualToString:@""]);
    CHECK(nsOrNil("\xFF") == nil);
    CHECK_EQ(ns(std::string_view("a\0b", 3)).length, 3u);
    CHECK_EQ(str(@"Žluťoučký 🎵"), "Žluťoučký 🎵");
    CHECK_EQ(str(nil), "");
    CHECK_EQ(str([NSString stringWithFormat:@"a%Cb", (unichar)0xD800]), "a\xEF\xBF\xBD" "b");
    CHECK_EQ(str(@"a\0b").size(), 3u);
    CHECK(!optStr(nil) && optStr(@"") == "");
    const std::vector<std::string> list{"a", "é"};
    CHECK((strs(ns(std::span<const std::string>(list))) == list));
    CHECK(strs(nil).empty());
    const std::string s = "é🎵b";
    CHECK(NSEqualRanges(utf16Range(s, {2, 5}), NSMakeRange(1, 3)));
}

TEST(textAsItIs) {
    CHECK_EQ(ns(std::string_view("\uFEFFa")).length, 1u);
    CHECK_EQ(nsWhole("\uFEFFa").length, 2u);
    CHECK_EQ(nsWhole("\uFEFF\uFEFF").length, 2u);
    CHECK([nsWhole("a\uFEFF") isEqualToString:@"a\uFEFF"] && nsWhole("").length == 0 && nsWhole("\xFF") == nil);
    for (const char* s : {"", "a", "\uFEFFé🎵"}) CHECK_EQ(strictStr(nsWhole(s)).value_or("(nothing)"), s);
    CHECK(!strictStr(nil));
    const unichar high = 0xD83C, low = 0xDFB5;
    for (NSString* bad in @[[NSString stringWithFormat:@"a%C", high], [NSString stringWithFormat:@"%Ca", high], [NSString stringWithFormat:@"%Ca", low], [NSString stringWithFormat:@"%C%C", low, high],
             [NSString stringWithFormat:@"%C%C%C", high, high, low]]) {
        CHECK(!strictStr(bad));
        CHECK([bad dataUsingEncoding:NSUTF8StringEncoding] == nil);
    }
}

TEST(dates) {
    const WallTime t = fromUtc({{2026, 12, 25}, 7, 8, 9}) + std::chrono::microseconds(123456);
    CHECK(wallTime(ns(t)) == t);
    CHECK_EQ(ns(WallTime{}).timeIntervalSince1970, 0.0);
    CHECK(!wallTime(nil) && nsOrNil(std::optional<WallTime>()) == nil && [nsOrNil(std::optional(t)) isEqualToDate:ns(t)]);
}

TEST(dataIsSharedNotCopied) {
    auto b = std::make_shared<const Bytes>(Bytes{1, 2, 3});
    const std::weak_ptr<const Bytes> watch = b;
    const void* at = b->data();
    @autoreleasepool {
        NSData* d = data(std::move(b));
        CHECK(d.bytes == at && d.length == 3);
        CHECK(!watch.expired());
        CHECK((bytes(d) == Bytes{1, 2, 3}));
        d = nil;
    }
    CHECK(watch.expired());
    CHECK_EQ(data(nullptr).length, 0u);
    CHECK(bytes(nil).empty());
}

TEST(indexes) {
    IndexSet s;
    s.add({2, 5});
    s.add({9, 10});
    NSIndexSet* n = ns(s);
    CHECK_EQ(n.count, 4u);
    CHECK([n containsIndexesInRange:NSMakeRange(2, 3)] && [n containsIndex:9]);
    CHECK(indexSet(n) == s);
    CHECK(indexSet(nil).empty());
}

TEST(colours) {
    NSColor* p3 = colour({Colour{{1, 0.5, 0, 0.5}, ColourSpace::DisplayP3}, 0.5}, nil);
    CHECK(p3.colorSpace == NSColorSpace.displayP3ColorSpace);
    CHECK_NEAR(p3.greenComponent, 0.5, 1e-9);
    CHECK_NEAR(p3.alphaComponent, 0.25, 1e-9);
    CHECK([colour({Role::Accent}, nil) isEqual:NSColor.controlAccentColor]);
    NSAppearance* light = [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSAppearance* dark = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    const auto brightness = [](NSColor* c) { return [c colorUsingColorSpace:NSColorSpace.sRGBColorSpace].redComponent; };
    for (const Role r : {Role::Background, Role::AlternateBackground, Role::HeaderBackground}) CHECK(brightness(colour({r}, light)) > 0.9 && brightness(colour({r}, dark)) < 0.3);
    CHECK(brightness(colour({Role::Text}, light)) < 0.1 && brightness(colour({Role::Text}, dark)) > 0.9);
    const double own = colour({Role::Text}, light).alphaComponent;
    CHECK_NEAR(colour({Role::Text, 0.5}, light).alphaComponent, own * 0.5, 1e-6);
    for (int r = 0; r <= static_cast<int>(Role::Orange); ++r) CHECK(colour({static_cast<Role>(r), 0.3}, dark) != nil);
}

TEST(fonts) {
    CHECK([font({}) isEqual:[NSFont systemFontOfSize:13 weight:NSFontWeightRegular]]);
    CHECK([font({.size = 9, .weight = 600, .fixedDigits = true}) isEqual:[NSFont monospacedDigitSystemFontOfSize:9 weight:NSFontWeightSemibold]]);
    CHECK([font({.role = FontRole::Monospaced, .size = 10}) isEqual:[NSFont monospacedSystemFontOfSize:10 weight:NSFontWeightRegular]]);
    CHECK((font({.weight = 700, .italic = true}).fontDescriptor.symbolicTraits & (NSFontDescriptorTraitItalic | NSFontDescriptorTraitBold)) == (NSFontDescriptorTraitItalic | NSFontDescriptorTraitBold));
    NSFont* shrunk = font({.size = 7, .shrunkFrom = 11});
    CHECK([shrunk isEqual:[NSFont fontWithDescriptor:[NSFont systemFontOfSize:11 weight:NSFontWeightRegular].fontDescriptor size:7]]);
}
TEST(aMissingMonospacedFontIsReplaced) {
    const Method method = class_getClassMethod(NSFont.class, @selector(monospacedSystemFontOfSize:weight:));
    const IMP old = method_setImplementation(method, imp_implementationWithBlock(^NSFont*(id, CGFloat, NSFontWeight) { return nil; }));
    NSFont* replaced = font({.role = FontRole::Monospaced, .size = 10.625});   // a size nobody asked for before
    method_setImplementation(method, old);
    CHECK([replaced isEqual:[NSFont systemFontOfSize:10.625 weight:NSFontWeightRegular]]);
    CHECK([font({.role = FontRole::Monospaced, .size = 10.625}) isEqual:[NSFont monospacedSystemFontOfSize:10.625 weight:NSFontWeightRegular]]);
}

TEST(events) {
    NSView* view = [[NSView alloc] initWithFrame:NSMakeRect(3, 4, 100, 100)];
    const PointerInput left = pointer(mouse(NSEventTypeLeftMouseDown, NSEventModifierFlagShift | NSEventModifierFlagCommand, 2), view);
    CHECK(left.clicks == 2 && !left.secondary && left.modifiers == (ModShift | ModPrimary));
    CHECK(pointer(mouse(NSEventTypeLeftMouseDown, NSEventModifierFlagControl, 1), view).secondary);
    CHECK(pointer(mouse(NSEventTypeRightMouseDown, 0, 1), view).secondary);
    CHECK_EQ(pointer(mouse(NSEventTypeMouseMoved, NSEventModifierFlagOption, 0), view).modifiers, static_cast<unsigned>(ModAlt));

    const auto k = [](NSString* c, NSString* plain, NSEventModifierFlags f = 0) { return key(pressed(c, plain, f)).value_or(KeyInput{}); };
    const auto one = [](unichar c) { return [NSString stringWithCharacters:&c length:1]; };
    CHECK(k(one(NSUpArrowFunctionKey), one(NSUpArrowFunctionKey)).key == Key::Up);
    CHECK(k(one(NSDeleteFunctionKey), one(NSDeleteFunctionKey)).key == Key::Delete);
    CHECK(k(one(0x7F), one(0x7F)).key == Key::Backspace);
    CHECK(k(one(3), one(3)).key == Key::Return);
    CHECK(k(one(0x19), one(0x19), NSEventModifierFlagShift).key == Key::Tab);
    CHECK(k(@" ", @" ").key == Key::Space);
    const KeyInput a = k(@"Á", @"Á", NSEventModifierFlagShift);
    CHECK(a.key == Key::Character && a.text == "Á" && a.modifiers == ModShift && a.repeat);
    CHECK_EQ(k(one(1), @"a", NSEventModifierFlagControl).text, "a");
    CHECK(!key(pressed(one(NSF5FunctionKey), one(NSF5FunctionKey), 0)));
    CHECK(!key(pressed(@"", @"", 0)));
    CHECK(!key(mouse(NSEventTypeLeftMouseDown, 0, 1)));
}

TEST(menus) {
    std::vector<int> chosen;
    NSMenu* m = nil;
    @autoreleasepool {
        const std::vector<MenuItem> items{{.id = 7, .title = "One", .checked = true}, {.kind = MenuItem::Kind::Separator}, {.kind = MenuItem::Kind::Heading, .title = "Head"},
            {.kind = MenuItem::Kind::Submenu, .title = "More", .children = {{.id = 9, .title = "Two", .mixed = true}, {.id = 10, .title = "Off", .enabled = false, .indent = 1}, {.title = "Deep", .indent = 99}}}};
        m = menu(items, [&](int id) { chosen.push_back(id); });
    }
    CHECK_EQ(m.numberOfItems, 4);
    CHECK([m.itemArray[0].title isEqualToString:@"One"] && m.itemArray[0].state == NSControlStateValueOn && m.itemArray[0].enabled);
    CHECK(m.itemArray[1].separatorItem);
    CHECK(m.itemArray[2].action == nil && [m.itemArray[2].title isEqualToString:@"Head"]);
    NSMenu* more = m.itemArray[3].submenu;
    CHECK(more.itemArray[0].indentationLevel == 0 && more.itemArray[1].indentationLevel == 1 && more.itemArray[2].indentationLevel == 15);
    CHECK(more.numberOfItems == 3 && more.itemArray[0].state == NSControlStateValueMixed && !more.itemArray[1].enabled);
    for (NSMenuItem* i in @[m.itemArray[0], more.itemArray[0]]) {   // as AppKit does; asking it needs an application
        CHECK(i.target != nil);
        ((void (*)(id, SEL, id))[i.target methodForSelector:i.action])(i.target, i.action, i);
    }
    CHECK((chosen == std::vector<int>{7, 9}));
}

TEST(pathsAndRects) {
    Path p;
    addLines(p, {{0, 0}, {10, 0}, {10, 5}}, true);
    p.push_back({PathSegment::Kind::Move, {20, 20}, {}, {}});
    p.push_back({PathSegment::Kind::Cubic, {20, 30}, {30, 30}, {30, 20}});
    const CGPathRef c = newPath(p);
    CHECK(CGRectEqualToRect(CGPathGetBoundingBox(c), CGRectMake(0, 0, 30, 30)));
    CHECK(CGPathContainsPoint(c, nullptr, CGPointMake(9, 1), false));
    CGPathRelease(c);
    CHECK((rect(cg(jl::Rect{1, 2, 3, 4})) == jl::Rect{1, 2, 3, 4}));
}

TEST(hostSlots) {
    CHECK_EQ(hostSlot(hostParameters(nil)), HostSlot::Classic);
    CHECK_EQ(hostSlot(hostParameters(@"jl_host")), HostSlot::Classic);
    CHECK_EQ(hostSlot(hostParameters(@{@"jl_host": @"Shell", @"jl_slot": @"Pane", @5: @"x", @"n": @5})), HostSlot::Pane);
    CHECK_EQ(hostParameters(@{@5: @"x", @"n": @5, @"a": @"b"}).size(), 1u);
}

TEST(objectiveCExceptions) {
    std::string what;
    CHECK(catchObjc([](void*) {}, nullptr, what));
    CHECK(!catchObjc([](void*) { [NSException raise:NSRangeException format:@"too far"]; }, nullptr, what));
    CHECK_EQ(what, "NSRangeException: too far");
    bool through = false;
    try { catchObjc([](void*) { throw 5; }, nullptr, what); } catch (int) { through = true; }
    CHECK(through);
}
