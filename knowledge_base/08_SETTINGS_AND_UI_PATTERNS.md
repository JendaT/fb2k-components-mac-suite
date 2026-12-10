# Settings Persistence and UI Update Patterns

This document covers key patterns for settings management, UI updates, and dynamic rendering in foobar2000 macOS components, based on lessons learned from building foo_wave_seekbar_mac.

## 1. Settings Persistence with fb2k::configStore

### The Problem with cfg_var
Traditional `cfg_var_legacy` does **NOT persist** on macOS foobar2000 v2. It's designed for Windows file-based config only. Attempting to use `cfg_var_modern` results in linker errors due to missing SDK implementations.

### The Solution: fb2k::configStore API
foobar2000 v2 on macOS uses SQLite-backed config storage via `fb2k::configStore`:

```cpp
// ConfigHelper.h - Wrapper for safe config access
#pragma once
#include "../fb2k_sdk.h"

namespace waveform_config {

inline int64_t getConfigInt(const char* key, int64_t defaultValue) {
    try {
        auto store = fb2k::configStore::get();
        if (store) {
            return store->getConfigInt(key, defaultValue);
        }
    } catch (...) {}
    return defaultValue;
}

inline void setConfigInt(const char* key, int64_t value) {
    try {
        auto store = fb2k::configStore::get();
        if (store) {
            store->setConfigInt(key, value);
        }
    } catch (...) {}
}

inline bool getConfigBool(const char* key, bool defaultValue) {
    return getConfigInt(key, defaultValue ? 1 : 0) != 0;
}

inline void setConfigBool(const char* key, bool value) {
    setConfigInt(key, value ? 1 : 0);
}

// Define config keys as constants
static const char* const kKeyDisplayMode = "display_mode";
static const char* const kKeyCacheSizeMB = "cache_size_mb";
// ... more keys

} // namespace waveform_config
```

### Key Points
- Always wrap configStore calls in try/catch - the store may not be available during shutdown
- Use consistent key naming: `component_name.setting_name` pattern recommended
- Config is persisted automatically by foobar2000 at shutdown
- Debug: Run foobar2000 from CLI to see `setConfigInt()` calls logged at shutdown

---

## 2. Dynamic Settings Updates

### The Problem
Views don't automatically respond to preference changes. Users change settings in Preferences, but the UI doesn't update.

### The Solution: NSNotificationCenter Pattern

**Step 1: Define notification name**
```objc
// Use a unique notification name
static NSString *const kSettingsChangedNotification = @"WaveformSeekbarSettingsChanged";
```

**Step 2: Post notification from Preferences**
```objc
// In WaveformPreferences.mm
- (void)notifySettingsChanged {
    [[NSNotificationCenter defaultCenter]
        postNotificationName:@"WaveformSeekbarSettingsChanged"
                      object:nil];
}

- (void)displayModeChanged:(id)sender {
    using namespace waveform_config;
    setConfigInt(kKeyDisplayMode, [_displayModePopup indexOfSelectedItem]);
    [self notifySettingsChanged];  // Always notify after saving
}
```

**Step 3: Observe in View**
```objc
// In WaveformSeekbarView.mm
- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        // Register for settings changes
        [[NSNotificationCenter defaultCenter]
            addObserver:self
               selector:@selector(handleSettingsChanged:)
                   name:@"WaveformSeekbarSettingsChanged"
                 object:nil];
        [self reloadSettings];
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)handleSettingsChanged:(NSNotification *)notification {
    [self reloadSettings];
}

- (void)reloadSettings {
    using namespace waveform_config;
    _displayMode = static_cast<WaveformDisplayMode>(
        getConfigInt(kKeyDisplayMode, kDefaultDisplayMode));
    _shadePlayedPortion = getConfigBool(kKeyShadePlayedPortion, kDefaultShadePlayedPortion);
    // ... load all settings

    [self setNeedsDisplay:YES];  // Trigger redraw
}
```

---

## 3. Preferences Page Layout

### Flipped Coordinate System
macOS uses bottom-left origin by default. For top-down layout (like Windows), create a flipped container:

```objc
@interface FlippedView : NSView
@end

@implementation FlippedView
- (BOOL)isFlipped { return YES; }
@end

// In loadView:
- (void)loadView {
    FlippedView *container = [[FlippedView alloc] initWithFrame:NSMakeRect(0, 0, 450, 400)];
    self.view = container;
    [self buildUI];
}
```

### Layout Pattern
```objc
- (void)buildUI {
    CGFloat labelX = 20;
    CGFloat controlX = 130;
    CGFloat y = 15;  // Start from top (flipped coordinates)

    // Section header
    [self.view addSubview:[self createLabel:@"Display" at:NSMakePoint(labelX, y)]];
    y += 22;

    // Control row
    [self.view addSubview:[self createLabel:@"Mode:" at:NSMakePoint(labelX + 10, y + 3)]];
    _modePopup = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(controlX, y, 150, 25)];
    [_modePopup addItemWithTitle:@"Option 1"];
    [_modePopup setTarget:self];
    [_modePopup setAction:@selector(modeChanged:)];
    [self.view addSubview:_modePopup];
    y += 30;

    // Checkbox
    _checkbox = [[NSButton alloc] initWithFrame:NSMakeRect(labelX + 10, y, 250, 20)];
    _checkbox.buttonType = NSButtonTypeSwitch;
    _checkbox.title = @"Enable feature";
    [_checkbox setTarget:self];
    [_checkbox setAction:@selector(checkboxChanged:)];
    [self.view addSubview:_checkbox];
    y += 30;
}

- (NSTextField *)createLabel:(NSString *)text at:(NSPoint)point {
    NSTextField *label = [[NSTextField alloc] initWithFrame:NSMakeRect(point.x, point.y, 200, 17)];
    label.stringValue = text;
    label.bezeled = NO;
    label.editable = NO;
    label.drawsBackground = NO;
    label.font = [NSFont systemFontOfSize:11];
    return label;
}
```

### Card Design: Container Cards (Intake)

The suite's newer preferences pages (Waveform Seekbar, SimPlaylist, Intake)
put settings in rounded cards 302 pt wide, in columns that follow the
pane's width. Intake builds each card as a self-contained container; the two
references place every control on the page with frames.

Code: `extensions/foo_jl_intake_mac/src/UI/IntakePrefsCards.h` (card,
wrapping label), `IntakePrefsPage.h` (page, scroll view),
`src/Core/IntakePrefsLayout.h` (column rule, card frames; plain C++, unit
tested). Status: built 2026-11-27, offscreen AppKit tests pass; the in-app
check is pending.

| | Waveform Seekbar | SimPlaylist | Intake |
|---|---|---|---|
| Controls | Page subviews, framed from a y that advances; the box inserted behind them | The same; each card's views kept in a list | Inside the card: one NSBox holding one vertical NSStackView (Auto Layout) |
| Card height | The y advance at build time; a hint reserves lines for text that changes | The y advance; a note that changes height moves the views under it by hand (`showNote:`) | The stack's `fittingSize` height plus 2 × 14 pt padding |
| Column switch | Removes every view, builds the page again, reloads the settings | Moves each card's view list (`moveViews`) | Moves each card's box (origin only) |
| Columns | 2-3 | 2-4, `columnsForWidth` with 16 pt hysteresis | 1-3, the same rule |

**The pattern:**

1. **Card = NSBox + one stack.** NSBoxCustom, no title, radius 8, 1 pt
   `separatorColor` border, `labelColor` at 0.035 as fill,
   `contentViewMargins` zero (NSBox insets its content by default). Its
   content view holds one vertical NSStackView with
   `translatesAutoresizingMaskIntoConstraints = NO`, a required width (274
   for a 302 card), top and leading pinned 14 pt in, and **no bottom pin**:
   the box's content view keeps autoresizing constraints, so a required
   bottom pin fights a text that grows.
2. **Measure.** The box is the card's width by the stack's
   `fittingSize.height` + 28, rounded up. Set the frame only when it
   differs.
3. **Exact wrap widths up front.** Every wrapping label gets its real width
   when it is built: 274, 254 under a checkbox (20 pt hint indent), less
   beside a label column. A label that starts at a guess and corrects
   itself after a layout pass is measured too tall the first time, and
   nothing measures it again.
4. **Frame-placed page.** The page is flipped, framed by hand (autoresizing
   mask 0), with **no constraints to the clip view or scroll view**:
   constraints from the page reach the preferences host, which then keeps
   the pane at the page's minimum width (Intake's old page held it at about
   561 pt whatever the window did). A scroll view subclass overrides both
   `setFrame:` and `setFrameSize:` and fits the columns each time (the host
   sets the frame before adding the view; window resizes set it too). The
   column count comes from the scroll view's width less a legacy vertical
   scroller, so a scroller appearing never changes it.
5. **Column switch moves, never rebuilds.** Only the boxes' origins change
   (and a wide card's width), so a field being edited keeps its text and
   its field editor. The Tab order is chained once, by card, and put into
   the window's loop by `joinWindowKeyViewLoop` (see the gotcha below); a
   column switch touches neither.
6. **One reflow trigger.** The wrapping label subclass overrides
   `invalidateIntrinsicContentSize` (text, attributed text, font and wrap
   width changes all call it) and tells the nearest ancestor adopting a
   small protocol. The page sets `needsLayout`; its `layout` re-measures
   every card, places the cards and resizes the page (and so the scroll
   range). There is no list of the places that set a text, async
   completions included. Change frames only when they differ, and ignore
   the labels' calls during the page's own pass, or one layout pass asks
   for another.
7. **One-column fallback.** A narrow pane gets one column (page 342 pt)
   instead of a clipped page: the wide card shrinks from 620 to 302 pt
   (re-measured, not rebuilt) and its table scrolls sideways. Below 342 pt
   the pane scrolls sideways. Everything that depends on the page's width
   (the info button at the top right, the intro's wrap width, the wide
   card) follows every width change.
8. **Disclosure.** Advanced settings sit behind a triangle row
   (`addDisclosure:open:` ... `endDisclosure`): the views added between the
   two are hidden while it is closed, which makes the card's stack detach
   them, and toggling calls the same reflow trigger. Hiding a field that is
   being edited ends its editing, so the usual end-of-edit save still runs;
   Tab skips hidden views, so the chained order stays as it is.

**Gotchas:**

- **`preferredMaxLayoutWidth` is the alignment rect's width, not the
  frame's.** An NSTextField label's frame is 4 pt wider than its alignment
  rect (2 pt each side). Setting `preferredMaxLayoutWidth` from the frame
  width measures the text 4 pt wider than it is drawn: a text whose
  one-line width falls within those 4 pt is measured as one line and drawn
  as two, and the frame hides the second. macOS avoids leaving one word
  alone on the last line, so the visible cut can fall a word or two early
  (a hint on Intake's page stopped at "...the target paths the").
  Fix: set the wrap width and a required width constraint on the label
  (`widthAnchor` is the alignment rect's) together, never from a frame.
- **A row that hugs at its views' compression resistance squeezes them.**
  A horizontal NSStackView row hugging vertically at 750 ties with its
  views' vertical compression resistance (750), so Auto Layout may shrink a
  taller view to the shortest one's height: a two-line value was cut to one
  line, and a Browse… button squeezed to its heading's height. Rows hug at
  249; wrapping labels resist vertical compression at 999.
- **The Preferences window replaces a page's Tab order.** Its nib
  (`FB2KPreferencesDialog.nib`) sets `autorecalculatesKeyViewLoop` and no
  `initialFirstResponder`, and foobar2000 never touches the loop in code.
  AppKit then overwrites every `nextKeyView` in the window with a geometric
  order at the first show (between `viewWillAppear` and `viewDidAppear`)
  and, after any view is added or removed (a table reload adds rows), again
  at the next Tab. A chain set once survives only where the geometric order
  happens to match it (a single column, each field left of its Browse…);
  on the cards the first Tab went from the info button to the CLI's
  Browse…. Intake's fix (`IntakePrefsScrollView joinWindowKeyViewLoop`,
  from `viewWillAppear` and `viewDidAppear`): recalculate once with the
  page in place, find the host's views before and after the page in that
  loop, link the chain between them, and set `autorecalculatesKeyViewLoop`
  NO while the page is shown. Give the setting back both when the page
  leaves the window (`viewWillMoveToWindow:`) and when it is hidden, itself
  or through an ancestor (`viewDidHide`): a host may hide the page it no
  longer shows instead of removing it, and a hold left on freezes the other
  pages' loop. Join again in `viewDidUnhide` and never join while
  `isHiddenOrHasHiddenAncestor`. In a window on screen an
  `NSViewController` gets `viewWillDisappear`/`viewDidDisappear` on a hide
  and `viewWillAppear`/`viewDidAppear` on an unhide (in a window never
  ordered in, none of them), but before the view's own `viewDidHide` or
  `viewDidUnhide`, while `isHiddenOrHasHiddenAncestor` still gives the old
  value: a join from `viewWillAppear`/`viewDidAppear` on an unhide does
  nothing, so `viewDidUnhide` is the join that counts (and the
  disappear/appear work, e.g. saving fields, runs on every hide and
  unhide). One release path (a weak held window, forgotten when given
  back), so the setting is given back once and only to a window that had
  it on. AppKit details: hide notifications go parent first; a view moved
  out of a hidden superview (removed, or added to a shown view in the same
  window or another) gets `viewDidUnhide` while still in its window
  (superview still hidden), before the move's `viewWillMoveToWindow:`, so
  skip a join there and join in `viewDidMoveToWindow` when the view ends up
  shown in a window (`viewDidMoveToSuperview` comes before
  `viewWillMoveToWindow:`, with the old window still set);
  `recalculateKeyViewLoop` links hidden views too (Tab skips them); views
  added while the flag is NO are not marked for recalculation, and a hide
  marks nothing, so call `recalculateKeyViewLoop` when giving the flag back
  (else a page added before the held page is hidden stays out of the loop
  until the next view is added or removed). To check an order,
  Tab with real key events or
  `selectKeyViewFollowingView:` from the field; `selectNextKeyView:` while
  a field is edited starts from the field editor and does not move on.
- **AppKit breaks lines after "/".** A fixed hint listing paths
  ("/opt/homebrew/bin and /usr/local/bin") can end a line with "/" and
  start the next with "usr/local/bin". A word joiner (U+2060) after each
  "/" of the displayed text keeps each path on one line
  (`IntakePrefsUnbrokenPaths`); set tooltips and accessibility text from
  the plain text. Not for paths the user types: a long one must still
  break.

---

## 4. Core Graphics Waveform Rendering

### Basic Pattern
```objc
- (void)drawRect:(NSRect)dirtyRect {
    [super drawRect:dirtyRect];

    CGContextRef context = [[NSGraphicsContext currentContext] CGContext];
    CGRect bounds = self.bounds;

    // Draw background
    [self.backgroundColor setFill];
    NSRectFill(bounds);

    // Draw waveform
    [self drawWaveformInContext:context bounds:bounds];

    // Draw played overlay
    [self drawPlayedOverlayInContext:context bounds:bounds];
}
```

### Color Handling
Always convert to device RGB for Core Graphics:
```objc
NSColor *deviceColor = [self.waveformColor colorUsingColorSpace:[NSColorSpace deviceRGBColorSpace]];
if (!deviceColor) deviceColor = self.waveformColor;

CGFloat r = deviceColor.redComponent;
CGFloat g = deviceColor.greenComponent;
CGFloat b = deviceColor.blueComponent;

CGContextSetRGBStrokeColor(context, r, g, b, alpha);
```

### Gradient Bands for Fade Effect
Draw waveform in multiple passes with decreasing alpha for smooth fade:
```objc
const int gradientBands = 8;
for (int band = 0; band < gradientBands; band++) {
    CGFloat bandStart = (CGFloat)band / gradientBands;
    CGFloat bandEnd = (CGFloat)(band + 1) / gradientBands;
    CGFloat alpha = 1.0 - (bandStart * 0.6);  // Fade from 1.0 to 0.4

    CGContextSetRGBStrokeColor(context, r, g, b, alpha);
    CGContextSetLineWidth(context, 1.0);
    CGContextBeginPath(context);

    for (size_t i = 0; i < bucketCount; i++) {
        CGFloat peakVal = data[i];
        if (peakVal > bandStart) {
            CGFloat drawPeak = MIN(peakVal, bandEnd);
            // Draw line segment for this band
        }
    }
    CGContextStrokePath(context);
}
```

### Stereo Layout
Draw L/R channels in separate halves:
```objc
CGFloat quarterHeight = viewHeight / 4.0;
CGFloat channelAmplitude = quarterHeight - padding;
CGFloat leftCenterY = viewHeight * 0.75;   // Top half
CGFloat rightCenterY = viewHeight * 0.25;  // Bottom half
```

---

## 5. Animated Effects

### Time-Based Animation
Use `CFAbsoluteTimeGetCurrent()` for smooth, frame-independent animation:
```objc
CGFloat time = CFAbsoluteTimeGetCurrent();
CGFloat pulse = 0.5 + 0.5 * sin(time * frequency * 2.0 * M_PI);
```

### BPM Sync Pattern
Read BPM from track metadata and use it to drive animation frequency:
```objc
// In callback when track changes
const char* bpmStr = info.meta_get("BPM", 0);
if (!bpmStr) bpmStr = info.meta_get("bpm", 0);
if (!bpmStr) bpmStr = info.meta_get("TBPM", 0);  // ID3v2 frame
if (bpmStr) {
    bpm = atof(bpmStr);
}

// In view
- (CGFloat)animationFrequencyWithDefault:(CGFloat)defaultHz {
    if (self.bpmSync && self.trackBpm > 0) {
        return self.trackBpm / 60.0;  // BPM to Hz
    }
    return defaultHz;
}
```

### 60 FPS Timer for Smooth Updates
```objc
- (void)startPositionTimer {
    [self stopPositionTimer];
    _positionTimer = [NSTimer scheduledTimerWithTimeInterval:1.0/60.0
                                                      target:self
                                                    selector:@selector(updatePosition:)
                                                    userInfo:nil
                                                     repeats:YES];
}

- (void)updatePosition:(NSTimer *)timer {
    // Update playback position and redraw
    [self.waveformView setNeedsDisplay:YES];
}
```

---

## 6. Heat Map / Rainbow Coloring

### Amplitude to Color (Heat Map)
```objc
- (void)getHeatMapColorForAmplitude:(CGFloat)amplitude
                                  r:(CGFloat*)r g:(CGFloat*)g b:(CGFloat*)b {
    amplitude = MAX(0.0, MIN(1.0, amplitude));

    if (amplitude < 0.25) {
        // Blue to Cyan
        *r = 0.0; *g = amplitude / 0.25; *b = 1.0;
    } else if (amplitude < 0.5) {
        // Cyan to Green
        CGFloat t = (amplitude - 0.25) / 0.25;
        *r = 0.0; *g = 1.0; *b = 1.0 - t;
    } else if (amplitude < 0.75) {
        // Green to Yellow
        CGFloat t = (amplitude - 0.5) / 0.25;
        *r = t; *g = 1.0; *b = 0.0;
    } else {
        // Yellow to Red
        CGFloat t = (amplitude - 0.75) / 0.25;
        *r = 1.0; *g = 1.0 - t; *b = 0.0;
    }
}
```

### Position to Color (Rainbow)
```objc
- (void)getRainbowColorForPosition:(CGFloat)position
                                 r:(CGFloat*)r g:(CGFloat*)g b:(CGFloat*)b {
    CGFloat hue = fmod(position, 1.0);
    // HSV to RGB conversion with S=1, V=1
    int hi = (int)(hue * 6.0) % 6;
    CGFloat f = hue * 6.0 - (int)(hue * 6.0);

    switch (hi) {
        case 0: *r = 1.0; *g = f;     *b = 0.0;   break;
        case 1: *r = 1-f; *g = 1.0;   *b = 0.0;   break;
        case 2: *r = 0.0; *g = 1.0;   *b = f;     break;
        case 3: *r = 0.0; *g = 1.0-f; *b = 1.0;   break;
        case 4: *r = f;   *g = 0.0;   *b = 1.0;   break;
        default: *r = 1.0; *g = 0.0;  *b = 1.0-f; break;
    }
}
```

---

## 7. Common Pitfalls

### Memory Management
- **Never pass pointers to local std::optional** - causes use-after-free
- Controller should store owned copy: `std::unique_ptr<WaveformData> _storedWaveform`
- Pass `.get()` to view for display

### Race Conditions
- Avoid duplicate async requests from multiple code paths
- Use a single point of control for waveform requests

### Dark Mode
```objc
- (void)viewDidChangeEffectiveAppearance {
    [self updateColorsForAppearance];
    [self setNeedsDisplay:YES];
}

- (void)updateColorsForAppearance {
    BOOL isDark = [self.effectiveAppearance.name
        containsString:NSAppearanceNameDarkAqua];
    // Select appropriate color set
}
```

### Retina Support
```objc
CGFloat scale = self.window.backingScaleFactor;
// Use scale for high-resolution rendering if needed
```

---

## 8. Debugging Tips

### Console Output
Run foobar2000 from CLI to see all console messages:
```bash
pkill -x foobar2000; sleep 1; /Applications/foobar2000.app/Contents/MacOS/foobar2000
```

### Verifying Component Load
When foobar2000 starts from CLI, it logs component loading. Use this to verify builds work at runtime (not just compile):

```
2025-12-26 17:59:29.285 foobar2000[98621:464287] Component : foo_plorg API 81
2025-12-26 17:59:29.285 foobar2000[98621:464287] Added 5 services
2025-12-26 17:59:29.289 foobar2000[98621:464287] Component : foo_simplaylist API 81
2025-12-26 17:59:29.289 foobar2000[98621:464287] Added 5 services
2025-12-26 17:59:29.294 foobar2000[98621:464287] Component : foo_scrobble API 81
2025-12-26 17:59:29.294 foobar2000[98621:464287] Added 4 services
2025-12-26 17:59:29.296 foobar2000[98621:464287] Component : foo_wave_seekbar API 81
2025-12-26 17:59:29.296 foobar2000[98621:464287] Added 6 services
2025-12-26 17:59:29.296 foobar2000[98621:464287] Total: 730 services, 130 classes
2025-12-26 17:59:29.296 foobar2000[98621:464287] Components loaded in: 0:00.013339
```

A successful load shows:
- **Component name** recognized (e.g., `foo_simplaylist`)
- **API version** (81 = current SDK version)
- **Services registered** (confirms component initialized properly)

If a component fails to load, it will either be missing from the list or show an error message. This verification confirms the binary is valid, loads into the host process, and registers its services correctly.

### Config Debugging
Add logging to config helpers:
```cpp
inline int64_t getConfigInt(const char* key, int64_t defaultValue) {
    try {
        auto store = fb2k::configStore::get();
        if (store) {
            int64_t value = store->getConfigInt(key, defaultValue);
            FB2K_console_formatter() << "[Config] get " << key << " = " << value;
            return value;
        }
    } catch (...) {}
    return defaultValue;
}
```

### View Refresh Issues
If view doesn't update:
1. Check `[self setNeedsDisplay:YES]` is called
2. Verify notification observer is registered
3. Confirm `reloadSettings` reads the correct config keys
4. Check `drawRect:` is being called (add logging)
