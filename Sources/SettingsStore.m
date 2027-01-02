#import "SettingsStore.h"
#import <ApplicationServices/ApplicationServices.h>

static NSString * const LanguageKey = @"TrackpadApplicationLanguage";

void TLPrepareApplicationLanguage(void) {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSString *language = [defaults stringForKey:LanguageKey];
    if (![language isEqualToString:@"ru"] && ![language isEqualToString:@"en"]) {
        NSArray *systemLanguages = [defaults persistentDomainForName:NSGlobalDomain][@"AppleLanguages"];
        NSString *primary = systemLanguages.firstObject ?: NSLocale.preferredLanguages.firstObject;
        language = [[[NSLocale alloc] initWithLocaleIdentifier:primary ?: @"en"].languageCode isEqualToString:@"ru"]
            ? @"ru" : @"en";
        [defaults setObject:language forKey:LanguageKey];
    }
    NSArray *languages = @[language];
    if (![[defaults arrayForKey:@"AppleLanguages"] isEqualToArray:languages])
        [defaults setObject:languages forKey:@"AppleLanguages"];
}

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

NSNotificationName const TLTouchPreviewFrame = @"PadvergeTouchPreviewFrame";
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

static double ValidNumber(id value, double fallback, double low, double high) {
    if (![value isKindOfClass:NSNumber.class] || !isfinite([value doubleValue])) return fallback;
    return fmax(low, fmin(high, [value doubleValue]));
}

NSSize TLSurfaceSize(NSSize size) {
    return NSMakeSize(isfinite(size.width) && size.width >= 20 ? size.width : 120,
                      isfinite(size.height) && size.height >= 20 ? size.height : 80);
}

double TLMaximumCornerSize(NSSize surface) {
    surface = TLSurfaceSize(surface);
    return fmin(20, fmin(surface.width, surface.height) * 0.45);
}

double TLCornerSize(TLCornerSizes sizes, TLCorner corner) {
    switch (corner) {
        case TLCornerTopLeft: return sizes.topLeft;
        case TLCornerTopRight: return sizes.topRight;
        case TLCornerBottomLeft: return sizes.bottomLeft;
        case TLCornerBottomRight: return sizes.bottomRight;
    }
}

CGRect TLCornerBounds(TLCornerSizes sizes, NSSize surface, TLCorner corner) {
    surface = TLSurfaceSize(surface);
    double mm = TLCornerSize(sizes, corner);
    mm = isfinite(mm) ? fmax(5, fmin(TLMaximumCornerSize(surface), mm)) : fmin(10, TLMaximumCornerSize(surface));
    double w = mm / surface.width, h = mm / surface.height;
    return CGRectMake(corner & 1 ? 1 - w : 0, corner < TLCornerBottomLeft ? 1 - h : 0, w, h);
}

NSInteger TLCornerContainingPoint(TLCornerSizes sizes, NSSize surface, double x, double y) {
    if (!(x >= 0 && x <= 1 && y >= 0 && y <= 1)) return -1;
    for (TLCorner corner = TLCornerTopLeft; corner <= TLCornerBottomRight; corner++) {
        CGRect bounds = TLCornerBounds(sizes, surface, corner);
        if (x >= CGRectGetMinX(bounds) && x <= CGRectGetMaxX(bounds) &&
            y >= CGRectGetMinY(bounds) && y <= CGRectGetMaxY(bounds)) return corner;
    }
    return -1;
}

BOOL TLGesturesAllowed(BOOL access, BOOL paused, BOOL excluded, BOOL preview, BOOL recording) {
    return access && !paused && !excluded && !preview && !recording;
}

@interface TLAppException ()
@property (nonatomic, copy, readwrite) NSString *identifier;
@property (nonatomic, copy, readwrite) NSString *name;
@property (nonatomic, copy, readwrite) NSString *path;
@property (nonatomic, readwrite) BOOL enabled;
@end
@implementation TLAppException
@end

static NSString * const CornerSizesKey = @"TrackpadCornerSizes";
static NSString * const ExceptionsKey = @"TrackpadAppExceptions";

NSNotificationName const TLSettingsDidChange = @"PadvergeSettingsDidChange";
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

TLLaunchWindow TLWindowForLaunch(BOOL completedOnboarding, BOOL hasAccess, BOOL requestedSettings) {
    if (!completedOnboarding) return TLLaunchWindowOnboarding;
    if (!hasAccess) return TLLaunchWindowPermission;
    return requestedSettings ? TLLaunchWindowSettings : TLLaunchWindowBackground;
}

@implementation TLSettingsStore

- (BOOL)hasCompletedOnboarding {
    return [NSUserDefaults.standardUserDefaults boolForKey:@"HasCompletedOnboarding"];
}

- (void)setHasCompletedOnboarding:(BOOL)completed {
    [NSUserDefaults.standardUserDefaults setBool:completed forKey:@"HasCompletedOnboarding"];
}

- (NSString *)applicationLanguage {
    return [NSUserDefaults.standardUserDefaults stringForKey:LanguageKey] ?: @"en";
}

- (void)setApplicationLanguage:(NSString *)language {
    if (![language isEqualToString:@"ru"] && ![language isEqualToString:@"en"]) return;
    if ([self.applicationLanguage isEqualToString:language]) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults setObject:language forKey:LanguageKey];
    [defaults setObject:@[language] forKey:@"AppleLanguages"];
    [self notify:@"ApplicationLanguage"];
}

+ (instancetype)shared {
    static TLSettingsStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ store = [[self alloc] init]; });
    return store;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
        // Discard only the retired sensitivity overrides. Zone geometry and assignments use separate keys.
        [defaults removeObjectForKey:@"TrackpadEdgeParameters"];
        [defaults registerDefaults:@{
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
- (NSInteger)hapticLevel {
    NSInteger level = [NSUserDefaults.standardUserDefaults integerForKey:@"HapticLevel"];
    return MAX(1, MIN(2, level));
}
- (void)setHapticLevel:(NSInteger)value {
    value = MAX(1, MIN(2, value));
    if (self.hapticLevel == value) return;
    [NSUserDefaults.standardUserDefaults setInteger:value forKey:@"HapticLevel"];
    [self notify:@"HapticLevel"];
}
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
    if (stored.count != 4) return DefaultCorners();
    NSMutableArray *valid = [NSMutableArray arrayWithCapacity:4];
    for (id entry in stored) [valid addObject:[entry isKindOfClass:NSDictionary.class] ? entry : @{}];
    return valid;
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
    id assignment = entry[CornerGestureKey(gesture)];
    return [assignment isKindOfClass:NSDictionary.class] ? assignment : nil;
}

- (TLCornerAction)actionForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture {
    id value = [self entryForCorner:corner gesture:gesture][@"action"];
    NSInteger action = [value isKindOfClass:NSNumber.class] ? [value integerValue] : TLCornerActionNone;
    return action >= TLCornerActionNone && action <= TLCornerActionShutDown ? action : TLCornerActionNone;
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
    id value = [self corners][corner][@"holdDuration"];
    NSInteger seconds = [value isKindOfClass:NSNumber.class] ? [value integerValue] : 2;
    return seconds >= 1 && seconds <= 3 ? seconds : 2;
}

- (void)setHoldDuration:(NSInteger)seconds forCorner:(TLCorner)corner {
    if (seconds < 1 || seconds > 3 || seconds == [self holdDurationForCorner:corner]) return;
    [self saveCorner:corner key:@"holdDuration" value:@(seconds)];
}

- (void)assignCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture action:(TLCornerAction)action {
    if (action == TLCornerActionOpenApp || action == TLCornerActionShortcut ||
        action == [self actionForCorner:corner gesture:gesture]) return;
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

@synthesize recordingShortcut = _recordingShortcut;
- (void)setRecordingShortcut:(BOOL)recordingShortcut {
    if (_recordingShortcut == recordingShortcut) return;
    _recordingShortcut = recordingShortcut;
    [self notify:@"ShortcutRecording"];
}

- (TLCornerSizes)defaultCornerSizes {
    double size = fmin(10, TLMaximumCornerSize(self.trackpadSurfaceSize));
    return (TLCornerSizes){size, size, size, size};
}

- (TLCornerSizes)cornerSizes {
    NSArray *array = [NSUserDefaults.standardUserDefaults arrayForKey:CornerSizesKey];
    if (array.count != 4) return self.defaultCornerSizes;
    double max = TLMaximumCornerSize(self.trackpadSurfaceSize);
    return (TLCornerSizes){ValidNumber(array[0], 10, 5, max), ValidNumber(array[1], 10, 5, max),
                          ValidNumber(array[2], 10, 5, max), ValidNumber(array[3], 10, 5, max)};
}

- (void)setCornerSizes:(TLCornerSizes)sizes {
    double max = TLMaximumCornerSize(self.trackpadSurfaceSize);
    [NSUserDefaults.standardUserDefaults setObject:@[
        @(ValidNumber(@(sizes.topLeft), 10, 5, max)), @(ValidNumber(@(sizes.topRight), 10, 5, max)),
        @(ValidNumber(@(sizes.bottomLeft), 10, 5, max)), @(ValidNumber(@(sizes.bottomRight), 10, 5, max))
    ] forKey:CornerSizesKey];
    [self notify:@"ZoneWidths"];
}

static uint64_t const ShortcutModifierMask = kCGEventFlagMaskCommand | kCGEventFlagMaskAlternate |
    kCGEventFlagMaskControl | kCGEventFlagMaskShift | kCGEventFlagMaskSecondaryFn;

- (NSDictionary<NSString *, NSNumber *> *)shortcutForCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture {
    NSDictionary *entry = [self entryForCorner:corner gesture:gesture];
    NSNumber *key = entry[@"key"], *modifiers = entry[@"modifiers"];
    if ([self actionForCorner:corner gesture:gesture] != TLCornerActionShortcut ||
        ![key isKindOfClass:NSNumber.class] || key.unsignedLongLongValue > 127 ||
        key.doubleValue != key.unsignedShortValue ||
        ![modifiers isKindOfClass:NSNumber.class]) return nil;
    return @{@"key": key, @"modifiers": @(modifiers.unsignedLongLongValue & ShortcutModifierMask)};
}

- (void)assignShortcut:(uint16_t)key modifiers:(uint64_t)modifiers toCorner:(TLCorner)corner gesture:(TLCornerGesture)gesture {
    if (key > 127) return;
    [self saveCorner:corner key:CornerGestureKey(gesture)
               value:@{@"action": @(TLCornerActionShortcut), @"key": @(key), @"modifiers": @(modifiers & ShortcutModifierMask)}];
}

- (NSArray<TLAppException *> *)appExceptions {
    NSMutableArray *result = [NSMutableArray new];
    NSMutableSet *identifiers = [NSMutableSet new];
    for (id value in [NSUserDefaults.standardUserDefaults arrayForKey:ExceptionsKey]) {
        if (![value isKindOfClass:NSDictionary.class]) continue;
        NSDictionary *entry = value;
        NSString *identifier = entry[@"identifier"], *name = entry[@"name"], *path = entry[@"path"];
        NSNumber *enabled = entry[@"enabled"];
        if (![identifier isKindOfClass:NSString.class] || !identifier.length || [identifiers containsObject:identifier] ||
            ![name isKindOfClass:NSString.class] || ![path isKindOfClass:NSString.class] ||
            ![enabled isKindOfClass:NSNumber.class]) continue;
        TLAppException *exception = [TLAppException new];
        exception.identifier = identifier;
        exception.name = name;
        exception.path = path;
        exception.enabled = enabled.boolValue;
        [identifiers addObject:identifier];
        [result addObject:exception];
    }
    return result;
}

- (void)saveExceptions:(NSArray<TLAppException *> *)exceptions {
    NSMutableArray *entries = [NSMutableArray new];
    for (TLAppException *item in exceptions) {
        [entries addObject:@{@"identifier": item.identifier, @"name": item.name,
            @"path": item.path, @"enabled": @(item.enabled)}];
    }
    [NSUserDefaults.standardUserDefaults setObject:entries forKey:ExceptionsKey];
    [self notify:@"AppExceptions"];
}

- (BOOL)addException:(NSURL *)url {
    NSString *identifier = [NSBundle bundleWithURL:url].bundleIdentifier;
    if (!identifier.length || ![url.pathExtension.lowercaseString isEqualToString:@"app"]) return NO;
    NSMutableArray *items = [self.appExceptions mutableCopy];
    for (TLAppException *item in items) if ([item.identifier isEqualToString:identifier]) return YES;
    TLAppException *item = [TLAppException new];
    item.identifier = identifier;
    item.path = url.path;
    NSString *name = [NSFileManager.defaultManager displayNameAtPath:url.path];
    item.name = [name.pathExtension.lowercaseString isEqualToString:@"app"] ? name.stringByDeletingPathExtension : name;
    item.enabled = YES;
    [items addObject:item];
    [self saveExceptions:items];
    return YES;
}

- (void)removeException:(NSString *)identifier {
    NSArray *items = [self.appExceptions filteredArrayUsingPredicate:
        [NSPredicate predicateWithBlock:^BOOL(TLAppException *item, NSDictionary *bindings __unused) {
            return ![item.identifier isEqualToString:identifier];
        }]];
    [self saveExceptions:items];
}

- (void)setExceptionEnabled:(BOOL)enabled identifier:(NSString *)identifier {
    NSArray *items = self.appExceptions;
    for (TLAppException *item in items) {
        if (![item.identifier isEqualToString:identifier]) continue;
        if (item.enabled == enabled) return;
        item.enabled = enabled;
        [self saveExceptions:items];
        return;
    }
}

- (void)resetAssignments {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults removeObjectForKey:EdgesKey];
    [defaults removeObjectForKey:CornersKey];
    [self notify:@"Assignments"];
}
@end
