# Troubleshooting Guide

## Quick Diagnostic Tools

### fb2k-debug - Component Toggle Tool

Interactive tool to quickly enable/disable components for debugging. It is the author's local script in `~/.local/bin`, not part of this repository; without it, use the `mv` commands under [Recovery Procedures](#recovery-procedures).


```bash
fb2k-debug
```

**Features:**
- Lists components sorted by modification time (newest first - most likely culprit)
- Green `●` = active, Red `○` = disabled
- Enter number to toggle, `a` to enable all, `q` to quit

**Example:**
```
=== foobar2000 Component Debugger ===

  ●  1) foo_jl_simplaylist              31 Dec 17:18
  ●  2) foo_jl_album_art.component      30 Dec 22:59
  ...
  ○ 12) foo_jl_cloud_streamer           30 Dec 19:16 DISABLED

Commands:  [1-12] toggle    [a] enable all    [q] quit
```

### View Crash Reports

```bash
# List recent crashes
ls -lt ~/Library/Logs/DiagnosticReports/foobar2000-*.ips | head -5

# View most recent
head -200 "$(ls -t ~/Library/Logs/DiagnosticReports/foobar2000-*.ips | head -1)"
```

### Console Logging

```bash
# Run foobar2000 with console output
/Applications/foobar2000.app/Contents/MacOS/foobar2000 2>&1 | tee /tmp/fb2k.log
```

**What to look for:**
- `Component : <name>` - component loading
- `Components loaded in:` - successful initialization
- Last component before hang is likely the culprit

---

## Common Issues

### Generated Xcode Project "Damaged" / Parse Error

**Symptoms:** `xcodebuild: error: Unable to read project ... damaged and cannot be opened due to a parse error` right after `--regenerate`.

**Cause:** `Scripts/generate_xcode_project.rb` emits file paths into project.pbxproj. Unquoted OpenStep plist tokens only allow alphanumerics and `_$/:.-`; a source file with any other character in its name (e.g. `TrackMetadata+FB2K.h` — the `+`) breaks parsing unless the path is quoted.

**Solution:** Emit quoted paths: `path = "#{file}";` (fixed in the albumart generator 2026-07-09; check other components' generators when adding files with special characters).

### foobar2000 Won't Start / Hangs on Launch

**Symptoms:** App opens but shows no window, or beach balls indefinitely.

**Cause:** A component crashes during initialization or first UI draw.

**Solution:**
1. Run `fb2k-debug`
2. Disable newest components first (top of list)
3. Try starting foobar2000
4. Binary search until culprit found

**Quick disable all custom components:**
```bash
mkdir -p ~/Library/foobar2000-v2/user-components-disabled
mv ~/Library/foobar2000-v2/user-components/foo_jl_* ~/Library/foobar2000-v2/user-components-disabled/
```

### Component Not Loading

**Symptoms:** Component doesn't appear in foobar2000.

**Check structure:**
```bash
# Should list foo_jl_<name>.component
ls ~/Library/foobar2000-v2/user-components/foo_jl_<name>/
```

**Expected structure** (what Preferences > Components and `Scripts/install.sh` both create):
```
foo_jl_plorg/
  foo_jl_plorg.component/
    Contents/
      MacOS/foo_jl_plorg
      Info.plist
```

**Invalid:** A second copy of the same component elsewhere in `user-components/`, e.g. an old flat `foo_jl_plorg.component/` beside the folder (causes duplicate loading).

### Duplicate Class Warning

**Symptoms:** Console shows `objc: Class X is implemented in both...`

**Cause:** Same Objective-C class name in multiple components.

**Solution:** Each component needs unique class prefixes:
- SimPlaylist: `SimPlaylist*`, `SP*`
- Plorg: `Plorg*`, `PO*`
- Waveform: `Waveform*`, `WS*`

### Component Crashes During Use

**Symptoms:** foobar2000 crashes when using a specific feature.

**Debug steps:**
1. Check crash report for source file (`.mm`, `.cpp`)
2. Look for null pointer access (`KERN_INVALID_ADDRESS at 0x0`)
3. Check the function name in stack trace

**Common crash causes:**
- Nil track metadata in drawing code
- Accessing deallocated objects
- Main thread blocked by I/O
- Uncaught exceptions in callbacks

### Stale Pixels Beside a Layer-Backed View After It Shrinks

**Symptoms:** A small layer-backed view that draws in `drawRect:` (an overlay, a pill, a badge) shows a piece of its earlier,
wider drawing just past its edge after it gets narrower, often after a hide and show. A redraw of the view doesn't remove it.

**Cause:** From macOS 14, `NSView.clipsToBounds` defaults to NO. AppKit then backs a drawing view with a content layer wider
than the view, for what it might draw past its edges, and the view's layer doesn't mask it. When the view shrinks and its
origin moves (anchored at its right, say), that layer keeps the old drawing past the new edge: only the bounds are drawn
again. `renderInContext:` doesn't show it (it has each view draw again); the window's capture and `CARenderer` do.

**Solution:** `self.clipsToBounds = YES` on the view (available back to 10.9; earlier systems clip by default). Found on
SimPlaylist's status pill (P9S-G); `extensions/foo_jl_simplaylist_mac/Tests/SimPlaylistStatusPillTests.mm` composites a
window's layers with `CARenderer` to check it.

### A View's Background Fill Covers Its Siblings

**Symptoms:** Views beside a view that fills its background (`NSRectFill(dirtyRect)`) go blank, showing only that fill,
after a relayout or a redraw of their superview. Sibling views added earlier are covered. With no fill (a glass mode, say)
everything shows.

**Cause:** The same macOS 14 default. An unclipped view's `dirtyRect` can reach past its bounds, up to the whole of its
superview (`{{0, -74}, {200, 200}}` for a view at y 74 after a move and a redraw of its root), and what it draws there
isn't masked.

**Solution:** `self.clipsToBounds = YES`, and fill `NSIntersectionRect(dirtyRect, self.bounds)`. Found on SimPlaylist's
search results, which covered the search field and strip with Glass off (U3-1 P4, run18);
`extensions/foo_jl_simplaylist_mac/Tests/JLSearchResultsViewTests.mm` (`testFillInBounds`) renders that layout with
`cacheDisplayInRect:`, which shows it too.

### Inline Code Backgrounds Touch Between Lines in a Text View

**Symptoms:** Text with `NSBackgroundColorAttributeName` on short runs (inline code) shows square tints that touch the ones
on the next line, and adding `lineSpacing` makes them touch more.

**Cause:** TextKit 1 fills a background run over its whole line fragment, `lineSpacing` included.

**Solution:** An `NSLayoutManager` subclass overriding `fillBackgroundRectArray:count:forCharacterRange:color:` that insets
each rect and rounds it, only for runs whose background attribute is that colour (the selection goes to `super`). Put it
in with `[textView.textContainer replaceLayoutManager:]` on a view from `+[NSTextView textViewUsingTextLayoutManager:NO]`:
the view keeps owning the text storage, which a hand-built storage, layout manager and container under ARC would need
kept alive by hand. SimPlaylist's (?) popovers do this (`src/UI/SimPlaylistPrefsCards.mm`, P11-1).

---

## Directory Reference

### foobar2000 v2 (Current)

| Purpose | Location |
|---------|----------|
| Components | `~/Library/foobar2000-v2/user-components/` |
| Configuration | `~/Library/foobar2000-v2/config.sqlite` (all components' settings, via `fb2k::configStore`) |
| Crash Reports | `~/Library/Logs/DiagnosticReports/foobar2000-*.ips` |

### Legacy v1 (Don't Use)

| Purpose | Location |
|---------|----------|
| Components | `~/Library/Application Support/foobar2000/user-components/` |

**Note:** Legacy location can cause conflicts. Move any components there to v2 location.

---

## Recovery Procedures

### Disable Single Component

```bash
mv ~/Library/foobar2000-v2/user-components/foo_jl_<name> \
   ~/Library/foobar2000-v2/user-components-disabled/
```

### Re-enable Component

```bash
mv ~/Library/foobar2000-v2/user-components-disabled/foo_jl_<name> \
   ~/Library/foobar2000-v2/user-components/
```

### Back Up Configuration

Settings of all components live in `config.sqlite`; there are no per-component files to delete. Quit foobar2000 first, then:

```bash
cp ~/Library/foobar2000-v2/config.sqlite ~/Library/foobar2000-v2/config.sqlite.bak
```

### Full Reset (Nuclear Option)

```bash
# Backup everything
mv ~/Library/foobar2000-v2 ~/Library/foobar2000-v2.bak

# Start foobar2000 - creates fresh config
open /Applications/foobar2000.app

# Restore components only (not config)
cp -r ~/Library/foobar2000-v2.bak/user-components/* ~/Library/foobar2000-v2/user-components/
```

---

## Prevention Best Practices

### 1. Null-Safe Drawing Code

```objc
// BAD - crashes if title is nil
NSString *title = track.title;
[title drawInRect:rect];

// GOOD - handles nil safely
NSString *title = track.title ?: @"";
if (title.length > 0) {
    [title drawInRect:rect];
}
```

### 2. Guard Initialization

```objc
- (void)onInit {
    @try {
        // initialization code
    } @catch (NSException *e) {
        NSLog(@"[%@] Init failed: %@", self.class, e);
    }
}
```

### 3. Background Thread for Heavy Work

```objc
// BAD - blocks UI
NSData *data = [NSData dataWithContentsOfFile:path];

// GOOD - async loading
dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSData *data = [NSData dataWithContentsOfFile:path];
    dispatch_async(dispatch_get_main_queue(), ^{
        [self processData:data];
    });
});
```

### 4. Test After Every Build

```bash
# Build and install (never call xcodebuild directly)
./Scripts/build.sh --install

# Test immediately
/Applications/foobar2000.app/Contents/MacOS/foobar2000 2>&1 | head -50
```

### 5. Keep fb2k-debug Handy

When something breaks, newest component is usually the culprit. `fb2k-debug` sorts by modification time for exactly this reason.

---

## Incident History

| Date | Issue | Cause | Resolution |
|------|-------|-------|------------|
| 2026-01-03 | Right-click crash | SimPlaylist C++ pointer bridged as ObjC object in context menu | Removed `representedObject` assignment in v1.1.6 |
| 2025-12-31 | App won't start | SimPlaylist crash in `drawSparseTrackRow:` + duplicate biography component | Disabled SimPlaylist, removed duplicate |

See `docs/DEBUG_REPORT_2025-12-31.md` for full analysis.
See `docs/DEBUG_REPORT_2026-01-03_context_menu_crash.md` for context menu crash analysis.
