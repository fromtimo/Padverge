#import "SettingsStore.h"
#import <ApplicationServices/ApplicationServices.h>

BOOL TLAccessibilityAccess(BOOL prompt) {
    NSMutableDictionary *options = [NSMutableDictionary dictionary];
    if (prompt) options[(__bridge NSString *)kAXTrustedCheckOptionPrompt] = @YES;
#if __MAC_OS_X_VERSION_MAX_ALLOWED >= 270300
    if (@available(macOS 27.3, *)) {
        options[(__bridge NSString *)kAXTrustedCheckOptionTargetBundleIdentifier] =
            (__bridge NSString *)kAXTrustedCheckTargetAllApplications;
    }
#endif
    return AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
}

NSNotificationName const TLTouchPreviewFrame = @"TrackpadLightTouchPreviewFrame";
const double TLMinimumZoneWidth = 0.035;
const double TLMaximumZoneWidth = 0.23;

static double ClampZoneWidth(double width, double fallback) {
    return isfinite(width) ? fmin(TLMaximumZoneWidth, fmax(TLMinimumZoneWidth, width)) : fallback;
}

double TLZoneWidthForEdge(TLZoneWidths widths, TLEdge edge) {
    switch (edge) {
        case TLEdgeLeft: return widths.left;
        case TLEdgeRight: return widths.right;
        case TLEdgeTop: return widths.top;
        case TLEdgeBottom: return widths.bottom;
    }
}

NSInteger TLZoneContainingPoint(TLZoneWidths widths, double x, double y) {
    // Raw touch y increases upwards. Diagonal seams assign shared corner space only once.
    double distance[] = {x, 1 - x, 1 - y, y};
    NSInteger best = -1;
    double normalized = 1.000001;
    for (TLEdge edge = TLEdgeLeft; edge <= TLEdgeBottom; edge++) {
        double ratio = distance[edge] / TLZoneWidthForEdge(widths, edge);
        if (ratio >= 0 && ratio < normalized) {
            best = edge;
            normalized = ratio;
        }
    }
    return best;
}

NSNotificationName const TLSettingsDidChange = @"TrackpadLightSettingsDidChange";
static NSString * const ChangeKind = @"kind";
static NSString * const EdgesKey = @"TrackpadEdges";
static NSString * const CornersKey = @"TrackpadCorners";

static NSArray<NSNumber *> *DefaultEdges(void) {
    return @[@(TLEdgeActionDisplay), @(TLEdgeActionVolume), @(TLEdgeActionKeyboard), @(TLEdgeActionMedia)];
}

static NSArray<NSDictionary *> *DefaultCorners(void) {
    NSDictionary *empty = @{@"action": @(TLCornerActionNone)};
    return @[empty, empty, empty, empty];
}

@implementation TLSettingsStore

+ (instancetype)shared {
    static TLSettingsStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [[self alloc] init]; });
    return store;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        [NSUserDefaults.standardUserDefaults registerDefaults:@{
            @"IndicatorsEnabled": @YES, @"HapticsEnabled": @YES,
            @"RequiresOption": @NO, @"Theme": @(TLThemeSystem),
        }];
    }
    return self;
}

- (void)notify:(NSString *)kind {
    [NSNotificationCenter.defaultCenter postNotificationName:TLSettingsDidChange object:self
        userInfo:@{ChangeKind: kind}];
}

- (void)setBool:(BOOL)value key:(NSString *)key {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults boolForKey:key] == value) return;
    [defaults setBool:value forKey:key];
    [self notify:key];
}

@synthesize previewActive = _previewActive;
- (void)setPreviewActive:(BOOL)value {
    if (_previewActive == value) return;
    _previewActive = value;
    [self notify:@"TouchPreview"];
}

- (TLZoneWidths)defaultZoneWidths {
    double width = self.trackpadSurfaceSize.width;
    double height = self.trackpadSurfaceSize.height;
    double x = ClampZoneWidth(10 / (width > 0 ? width : 120), 1.0 / 12);
    double y = ClampZoneWidth(10 / (height > 0 ? height : 80), 1.0 / 8);
    return (TLZoneWidths){x, x, y, y};
}

- (TLZoneWidths)zoneWidths {
    TLZoneWidths defaults = self.defaultZoneWidths;
    NSArray<NSNumber *> *stored = [NSUserDefaults.standardUserDefaults arrayForKey:@"TrackpadZoneWidths"];
    if (stored.count != 4) return defaults;
    for (id value in stored) if (![value isKindOfClass:NSNumber.class]) return defaults;
    return (TLZoneWidths){
        ClampZoneWidth(stored[0].doubleValue, defaults.left), ClampZoneWidth(stored[1].doubleValue, defaults.right),
        ClampZoneWidth(stored[2].doubleValue, defaults.top), ClampZoneWidth(stored[3].doubleValue, defaults.bottom)
    };
}

- (void)setZoneWidths:(TLZoneWidths)widths {
    TLZoneWidths defaults = self.defaultZoneWidths;
    [NSUserDefaults.standardUserDefaults setObject:@[
        @(ClampZoneWidth(widths.left, defaults.left)), @(ClampZoneWidth(widths.right, defaults.right)),
        @(ClampZoneWidth(widths.top, defaults.top)), @(ClampZoneWidth(widths.bottom, defaults.bottom))
    ] forKey:@"TrackpadZoneWidths"];
    [self notify:@"ZoneWidths"];
}

- (BOOL)indicatorsEnabled { return [NSUserDefaults.standardUserDefaults boolForKey:@"IndicatorsEnabled"]; }
- (void)setIndicatorsEnabled:(BOOL)value { [self setBool:value key:@"IndicatorsEnabled"]; }
- (BOOL)hapticsEnabled { return [NSUserDefaults.standardUserDefaults boolForKey:@"HapticsEnabled"]; }
- (void)setHapticsEnabled:(BOOL)value { [self setBool:value key:@"HapticsEnabled"]; }
- (BOOL)requiresOption { return [NSUserDefaults.standardUserDefaults boolForKey:@"RequiresOption"]; }
- (void)setRequiresOption:(BOOL)value { [self setBool:value key:@"RequiresOption"]; }
- (TLTheme)theme { return [NSUserDefaults.standardUserDefaults integerForKey:@"Theme"]; }
- (void)setTheme:(TLTheme)value {
    if (self.theme == value) return;
    [NSUserDefaults.standardUserDefaults setInteger:value forKey:@"Theme"];
    [self notify:@"Theme"];
}

@synthesize message = _message;
- (void)setMessage:(NSString *)message {
    if ([_message isEqualToString:message]) return;
    _message = [message copy];
    [self notify:@"Message"];
}

- (NSArray<NSNumber *> *)edges {
    NSArray *stored = [NSUserDefaults.standardUserDefaults arrayForKey:EdgesKey];
    return stored.count == 4 ? stored : DefaultEdges();
}

- (TLEdgeAction)actionForEdge:(TLEdge)edge {
    return [self edges][edge].integerValue;
}

- (void)assignEdge:(TLEdge)edge action:(TLEdgeAction)action {
    NSMutableArray<NSNumber *> *edges = [[self edges] mutableCopy];
    NSNumber *previous = edges[edge];
    if (previous.integerValue == action) return;
    NSUInteger duplicate = [edges indexOfObject:@(action)];
    if (action != TLEdgeActionNone && duplicate != NSNotFound) edges[duplicate] = previous;
    edges[edge] = @(action);
    [NSUserDefaults.standardUserDefaults setObject:edges forKey:EdgesKey];
    [self notify:@"Assignments"];
}

- (NSArray<NSDictionary *> *)corners {
    NSArray *stored = [NSUserDefaults.standardUserDefaults arrayForKey:CornersKey];
    return stored.count == 4 ? stored : DefaultCorners();
}

static NSString *CornerGestureKey(TLCornerGesture gesture) {
    switch (gesture) {
        case TLCornerGestureSingleTap: return @"singleTap";
        case TLCornerGestureHold: return @"hold";
        case TLCornerGestureDoubleTap: return @"doubleTap";
    }
}

- (NSDictionary *)entryForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture {
    NSDictionary *entry = [self corners][corner];
    // Older versions stored the double-tap assignment directly in the corner.
    if (gesture == TLCornerGestureDoubleTap && entry[@"action"]) return entry;
    return entry[CornerGestureKey(gesture)];
}

- (TLCornerAction)actionForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture {
    return [[self entryForCorner:corner gesture:gesture][@"action"] integerValue];
}

- (void)saveCorner:(TLCorner)corner key:(NSString *)key value:(id)value {
    NSMutableArray *corners = [[self corners] mutableCopy];
    NSDictionary *previous = corners[corner];
    NSMutableDictionary *assignments = previous[@"action"]
        ? [@{CornerGestureKey(TLCornerGestureDoubleTap): previous} mutableCopy]
        : [previous mutableCopy];
    assignments[key] = value;
    corners[corner] = assignments;
    [NSUserDefaults.standardUserDefaults setObject:corners forKey:CornersKey];
    [self notify:@"Assignments"];
}

- (NSInteger)holdDurationForCorner:(TLCorner)corner {
    NSInteger seconds = [[self corners][corner][@"holdDuration"] integerValue];
    return seconds >= 1 && seconds <= 3 ? seconds : 2;
}

- (void)setHoldDuration:(NSInteger)seconds forCorner:(TLCorner)corner {
    if (seconds < 1 || seconds > 3 || seconds == [self holdDurationForCorner:corner]) return;
    [self saveCorner:corner key:@"holdDuration" value:@(seconds)];
}

- (void)assignCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture action:(TLCornerAction)action {
    if (action == TLCornerActionOpenApp || action == [self actionForCorner:corner gesture:gesture]) return;
    [self saveCorner:corner key:CornerGestureKey(gesture) value:@{@"action": @(action)}];
}

- (BOOL)assignApplication:(NSURL *)url toCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture {
    NSBundle *bundle = [NSBundle bundleWithURL:url];
    if (!bundle.bundleIdentifier.length || ![url.pathExtension.lowercaseString isEqualToString:@"app"]) return NO;
    NSString *name = [NSFileManager.defaultManager displayNameAtPath:url.path];
    if ([name.pathExtension.lowercaseString isEqualToString:@"app"]) name = name.stringByDeletingPathExtension;
    NSMutableDictionary *entry = [@{@"action": @(TLCornerActionOpenApp),
        @"identifier": bundle.bundleIdentifier, @"path": url.path, @"name": name} mutableCopy];
    NSData *bookmark = [url bookmarkDataWithOptions:0 includingResourceValuesForKeys:nil relativeToURL:nil error:nil];
    if (bookmark) entry[@"bookmark"] = bookmark;
    [self saveCorner:corner key:CornerGestureKey(gesture) value:entry];
    return YES;
}

- (NSURL *)applicationURLForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture {
    NSDictionary *entry = [self entryForCorner:corner gesture:gesture];
    NSString *identifier = entry[@"identifier"];
    if (!identifier) return nil;
    NSData *bookmark = entry[@"bookmark"];
    if (bookmark) {
        BOOL stale = NO;
        NSURL *url = [NSURL URLByResolvingBookmarkData:bookmark
            options:NSURLBookmarkResolutionWithoutUI | NSURLBookmarkResolutionWithoutMounting
            relativeToURL:nil bookmarkDataIsStale:&stale error:nil];
        if (url && [[[NSBundle bundleWithURL:url] bundleIdentifier] isEqualToString:identifier]) return url;
    }
    NSURL *url = [NSURL fileURLWithPath:entry[@"path"]];
    if ([[[NSBundle bundleWithURL:url] bundleIdentifier] isEqualToString:identifier]) return url;
    url = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:identifier];
    return url && [[NSBundle bundleWithURL:url].bundleIdentifier isEqualToString:identifier] ? url : nil;
}

- (NSString *)applicationNameForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture {
    return [self entryForCorner:corner gesture:gesture][@"name"];
}

- (void)resetAssignments {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:EdgesKey];
    [defaults removeObjectForKey:CornersKey];
    [self notify:@"Assignments"];
}
@end
