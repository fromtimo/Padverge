#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TLEdge) {
    TLEdgeLeft, TLEdgeRight, TLEdgeTop, TLEdgeBottom
};
typedef NS_ENUM(NSInteger, TLEdgeAction) {
    TLEdgeActionNone = 0, TLEdgeActionKeyboard = 1, TLEdgeActionDisplay = 2,
    TLEdgeActionVolume = 4, TLEdgeActionMedia = 8
};
typedef NS_ENUM(NSInteger, TLCorner) {
    TLCornerTopLeft, TLCornerTopRight, TLCornerBottomLeft, TLCornerBottomRight
};
typedef NS_ENUM(NSInteger, TLCornerAction) {
    TLCornerActionNone, TLCornerActionLock, TLCornerActionSleepDisplay, TLCornerActionOpenApp,
    TLCornerActionScreenshotScreen, TLCornerActionScreenshotArea,
    TLCornerActionMissionControl, TLCornerActionSpotlight, TLCornerActionQuickNote,
    TLCornerActionShowDesktop, TLCornerActionNotificationCenter, TLCornerActionControlCenter,
    TLCornerActionToggleMute, TLCornerActionShortcut,
    TLCornerActionRestart, TLCornerActionShutDown
};
typedef NS_ENUM(NSInteger, TLCornerGesture) {
    TLCornerGestureSingleTap, TLCornerGestureDoubleTap, TLCornerGestureHold
};
typedef NS_ENUM(NSInteger, TLTheme) {
    TLThemeSystem, TLThemeLight, TLThemeDark
};

typedef struct {
    double left, right, top, bottom;
} TLZoneWidths;

extern const double TLMinimumZoneWidth;
extern const double TLMaximumZoneWidth;
double TLZoneWidthForEdge(TLZoneWidths widths, TLEdge edge);
NSInteger TLZoneContainingPoint(TLZoneWidths widths, double x, double y);
typedef struct {
    double topLeft, topRight, bottomLeft, bottomRight;
} TLCornerSizes;
NSSize TLSurfaceSize(NSSize size);
double TLMaximumCornerSize(NSSize surface);
double TLCornerSize(TLCornerSizes sizes, TLCorner corner);
CGRect TLCornerBounds(TLCornerSizes sizes, NSSize surface, TLCorner corner);
NSInteger TLCornerContainingPoint(TLCornerSizes sizes, NSSize surface, double x, double y);
BOOL TLGesturesAllowed(BOOL access, BOOL paused, BOOL excluded, BOOL preview, BOOL recording);

@interface TLAppException : NSObject
@property (nonatomic, copy, readonly) NSString *identifier;
@property (nonatomic, copy, readonly) NSString *name;
@property (nonatomic, copy, readonly) NSString *path;
@property (nonatomic, readonly) BOOL enabled;
@end

BOOL TLAccessibilityAccess(BOOL prompt);
void TLPrepareApplicationLanguage(void);

typedef NS_ENUM(NSInteger, TLLaunchWindow) {
    TLLaunchWindowBackground, TLLaunchWindowOnboarding, TLLaunchWindowPermission, TLLaunchWindowSettings
};
TLLaunchWindow TLWindowForLaunch(BOOL completedOnboarding, BOOL hasAccess, BOOL requestedSettings);

typedef struct {
    int32_t identifier;
    float x, y;
} TLPreviewContact;

extern NSNotificationName const TLTouchPreviewFrame;

extern NSNotificationName const TLSettingsDidChange;

@interface TLSettingsStore : NSObject
@property (class, readonly) TLSettingsStore *shared;
@property (nonatomic) BOOL recordingShortcut;
@property (nonatomic) BOOL hasCompletedOnboarding;
@property (nonatomic) TLCornerSizes cornerSizes;
@property (nonatomic, readonly) TLCornerSizes defaultCornerSizes;
@property (nonatomic, readonly) NSArray<TLAppException *> *appExceptions;
- (BOOL)addException:(NSURL *)url;
- (void)removeException:(NSString *)identifier;
- (void)setExceptionEnabled:(BOOL)enabled identifier:(NSString *)identifier;
- (nullable NSDictionary<NSString *, NSNumber *> *)shortcutForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture NS_SWIFT_NAME(shortcut(for:gesture:));
- (void)assignShortcut:(uint16_t)key modifiers:(uint64_t)modifiers toCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture NS_SWIFT_NAME(assignShortcut(_:modifiers:to:gesture:));
@property (nonatomic) BOOL previewActive;
@property (nonatomic, copy) NSString *applicationLanguage;
@property (nonatomic) NSSize trackpadSurfaceSize;
@property (nonatomic) BOOL trackpadAvailable;
@property (nonatomic) TLZoneWidths zoneWidths;
@property (nonatomic, readonly) TLZoneWidths defaultZoneWidths;
@property (nonatomic) BOOL indicatorsEnabled;
@property (nonatomic) BOOL hapticsEnabled;
@property (nonatomic) NSInteger hapticLevel;
@property (nonatomic) BOOL requiresOption;
@property (nonatomic) TLTheme theme;
@property (nonatomic, copy, nullable) NSString *message;
- (TLEdgeAction)actionForEdge:(TLEdge)edge NS_SWIFT_NAME(action(for:));
- (void)assignEdge:(TLEdge)edge action:(TLEdgeAction)action NS_SWIFT_NAME(assign(_:action:));
- (TLCornerAction)actionForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture NS_SWIFT_NAME(action(for:gesture:));
- (NSInteger)holdDurationForCorner:(TLCorner)corner NS_SWIFT_NAME(holdDuration(for:));
- (void)setHoldDuration:(NSInteger)seconds forCorner:(TLCorner)corner NS_SWIFT_NAME(setHoldDuration(_:for:));
- (void)assignCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture action:(TLCornerAction)action NS_SWIFT_NAME(assign(_:gesture:action:));
- (BOOL)assignApplication:(NSURL *)url toCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture NS_SWIFT_NAME(assignApplication(_:to:gesture:));
- (nullable NSURL *)applicationURLForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture NS_SWIFT_NAME(applicationURL(for:gesture:));
- (nullable NSString *)applicationNameForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture NS_SWIFT_NAME(applicationName(for:gesture:));
- (void)resetAssignments;
@end

NS_ASSUME_NONNULL_END
