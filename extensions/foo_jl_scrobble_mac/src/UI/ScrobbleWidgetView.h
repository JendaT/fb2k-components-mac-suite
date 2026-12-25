//
//  ScrobbleWidgetView.h
//  foo_jl_scrobble_mac
//
//  Custom NSView for displaying Last.fm stats widget. What it shows and where
//  is worked out in scrobble/WidgetViewModel.h.
//

#pragma once

#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@class TopAlbum;
@class RecentTrack;
@class ScrobbleWidgetView;

// The numbers are those of the enums in scrobble/WidgetTypes.h

typedef NS_ENUM(NSInteger, ScrobbleWidgetState) {
    ScrobbleWidgetStateLoading,      // Initial load in progress
    ScrobbleWidgetStateNotAuth,      // User not authenticated
    ScrobbleWidgetStateEmpty,        // No data available
    ScrobbleWidgetStateReady,        // Data loaded and ready
    ScrobbleWidgetStateError         // Error occurred
};

typedef NS_ENUM(NSInteger, ScrobbleChartPeriod) {
    ScrobbleChartPeriodWeekly = 0,   // 7 day
    ScrobbleChartPeriodMonthly,      // 1 month
    ScrobbleChartPeriodOverall,      // All time
    ScrobbleChartPeriodCount         // Sentinel for counting
};

typedef NS_ENUM(NSInteger, ScrobbleChartType) {
    ScrobbleChartTypeAlbums = 0,     // Top albums
    ScrobbleChartTypeArtists,        // Top artists
    ScrobbleChartTypeTracks,         // Top tracks
    ScrobbleChartTypeCount           // Sentinel for counting
};

typedef NS_ENUM(NSInteger, ScrobbleDisplayStyle) {
    ScrobbleDisplayStyleDefault = 0,     // Grid layout with square album art
    ScrobbleDisplayStylePlayback2025     // Bubble layout with circular images
};

typedef NS_ENUM(NSInteger, ScrobbleWidgetViewMode) {
    ScrobbleWidgetViewModeCharts = 0,   // Top charts (albums/artists/tracks by period)
    ScrobbleWidgetViewModeTracks,       // Recent scrobbled tracks list
    ScrobbleWidgetViewModeCount         // Sentinel
};

// Legacy aliases for compatibility
typedef ScrobbleChartPeriod ScrobbleChartPage;
#define ScrobbleChartPageWeekly ScrobbleChartPeriodWeekly
#define ScrobbleChartPageMonthly ScrobbleChartPeriodMonthly
#define ScrobbleChartPageOverall ScrobbleChartPeriodOverall
#define ScrobbleChartPageCount ScrobbleChartPeriodCount

@protocol ScrobbleWidgetViewDelegate <NSObject>
@optional
- (void)widgetViewRequestsRefresh:(ScrobbleWidgetView *)view;
- (void)widgetViewRequestsContextMenu:(ScrobbleWidgetView *)view atPoint:(NSPoint)point;
- (void)widgetViewOpenLastFmProfile:(ScrobbleWidgetView *)view;
// Period navigation (arrows)
- (void)widgetViewNavigatePreviousPeriod:(ScrobbleWidgetView *)view;
- (void)widgetViewNavigateNextPeriod:(ScrobbleWidgetView *)view;
// Type navigation (arrows)
- (void)widgetViewNavigatePreviousType:(ScrobbleWidgetView *)view;
- (void)widgetViewNavigateNextType:(ScrobbleWidgetView *)view;
// Period selection (Weekly/Monthly/All Time)
- (void)widgetView:(ScrobbleWidgetView *)view didSelectPeriod:(ScrobbleChartPeriod)period;
// Type selection (Albums/Artists/Tracks)
- (void)widgetView:(ScrobbleWidgetView *)view didSelectType:(ScrobbleChartType)type;
// Album click
- (void)widgetView:(ScrobbleWidgetView *)view didClickAlbumAtIndex:(NSInteger)index;
// View mode selection (Charts/Tracks)
- (void)widgetView:(ScrobbleWidgetView *)view didSelectViewMode:(ScrobbleWidgetViewMode)mode;
// Track count selection (10/30/50)
- (void)widgetView:(ScrobbleWidgetView *)view didSelectTrackCount:(NSInteger)count;
// View mode arrow navigation
- (void)widgetViewNavigatePreviousViewMode:(ScrobbleWidgetView *)view;
- (void)widgetViewNavigateNextViewMode:(ScrobbleWidgetView *)view;
// Recent track click
- (void)widgetView:(ScrobbleWidgetView *)view didClickRecentTrackAtIndex:(NSInteger)index;
// Slideshow button (click) and its menu (right-click)
- (void)widgetViewToggleSlideshow:(ScrobbleWidgetView *)view;
- (void)widgetView:(ScrobbleWidgetView *)view didSelectSlideshowInterval:(NSInteger)seconds;
- (void)widgetView:(ScrobbleWidgetView *)view didToggleSlideshowScreen:(NSInteger)screen;
@end

@interface ScrobbleWidgetView : NSView

// Delegate for handling interactions
@property (nonatomic, weak, nullable) id<ScrobbleWidgetViewDelegate> delegate;

// Current state
@property (nonatomic, assign) ScrobbleWidgetState state;
@property (nonatomic, copy, nullable) NSString *errorMessage;

// Profile info
@property (nonatomic, copy, nullable) NSString *username;
@property (nonatomic, strong, nullable) NSImage *profileImage;

// View mode
@property (nonatomic, assign) ScrobbleWidgetViewMode viewMode;

// Current chart settings
@property (nonatomic, assign) ScrobbleChartPeriod currentPeriod;
@property (nonatomic, assign) ScrobbleChartType currentType;

// Album grid data
@property (nonatomic, copy, nullable) NSArray<TopAlbum *> *topAlbums;
@property (nonatomic, strong, nullable) NSDictionary<NSURL*, NSImage*> *albumImages;  // Loaded images by URL

// Recent tracks data (for Tracks view mode)
@property (nonatomic, copy, nullable) NSArray<RecentTrack *> *recentTracks;
@property (nonatomic, assign) NSInteger recentTrackCount;  // Selected count (10/30/50)

// Status info
@property (nonatomic, assign) NSInteger scrobbledToday;
@property (nonatomic, assign) NSInteger queueCount;
@property (nonatomic, strong, nullable) NSDate *lastUpdated;

// Streak info
@property (nonatomic, assign) NSInteger streakDays;               // Current streak length (0 = no streak)
@property (nonatomic, assign) BOOL streakNeedsContinuation;       // No scrobbles today, streak at risk
@property (nonatomic, assign) BOOL streakDiscoveryInProgress;     // Discovery still running
@property (nonatomic, assign) BOOL streakEnabled;                 // Whether streak display is enabled

// Display style
@property (nonatomic, assign) ScrobbleDisplayStyle displayStyle;  // Grid or bubble layout

// Background settings
@property (nonatomic, strong, nullable) NSColor *backgroundColor;  // Custom background (nil = system default)
@property (nonatomic, assign) BOOL useGlassBackground;             // Use NSVisualEffectView

// Loading overlay - keeps content visible while refreshing
@property (nonatomic, assign) BOOL isRefreshing;

// Slideshow (set by the controller; drives the button and its menu)
@property (nonatomic, assign) BOOL slideshowActive;
@property (nonatomic, assign) NSInteger slideshowInterval;  // seconds
@property (nonatomic, assign) NSInteger slideshowScreens;   // WidgetSlideshow screen bit mask

// Update UI with current data
- (void)refreshDisplay;

// Set display style with optional animation
- (void)setDisplayStyle:(ScrobbleDisplayStyle)style animated:(BOOL)animated;

@end

NS_ASSUME_NONNULL_END
