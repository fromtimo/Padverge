#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <objc/runtime.h>
#import <assert.h>
#import <dlfcn.h>

static NSMutableArray<NSDictionary *> *postedEvents;
static CGEventFlags heldFlags;
static CGKeyCode heldKey = UINT16_MAX;
static _Atomic(BOOL) testAudioRunning;
static BOOL TestMediaApplicationHasRunningAudio(void) { return testAudioRunning; }
static void TestGetIsPlaying(dispatch_queue_t queue, void (^completion)(Boolean)) {
    dispatch_async(queue, ^{ completion(false); });
}
static void *TestMediaRemoteSymbol(void *library, const char *name) {
    if (strcmp(name, "MRMediaRemoteGetNowPlayingApplicationIsPlaying") == 0) return (void *)TestGetIsPlaying;
    return dlsym(library, name);
}
static bool TestButtonState(CGEventSourceStateID state, CGMouseButton button) { return false; }
static bool TestPostAccess(void) { return true; }
static bool TestKeyState(CGEventSourceStateID state, CGKeyCode key) { return heldKey == key; }
static CGEventFlags TestFlags(CGEventSourceStateID state) { return heldFlags; }
static CGEventRef TestCreateKey(CGEventSourceRef source, CGKeyCode key, bool down) {
    return (CGEventRef)CFBridgingRetain([@{@"key": @(key), @"down": @(down)} mutableCopy]);
}
static void TestSetType(CGEventRef event, CGEventType type) {
    ((__bridge NSMutableDictionary *)event)[@"type"] = @(type);
}
static void TestSetFlags(CGEventRef event, CGEventFlags flags) {
    ((__bridge NSMutableDictionary *)event)[@"flags"] = @(flags);
}
static void TestPost(CGEventTapLocation location, CGEventRef event) {
    assert(location == kCGHIDEventTap);
    [postedEvents addObject:(__bridge NSDictionary *)event];
}

#define CGEventSourceButtonState TestButtonState
#define CGPreflightPostEventAccess TestPostAccess
#define CGEventSourceKeyState TestKeyState
#define CGEventSourceFlagsState TestFlags
#define CGEventCreateKeyboardEvent TestCreateKey
#define CGEventSetType TestSetType
#define CGEventSetFlags TestSetFlags
#define CGEventPost TestPost
#define MediaApplicationHasRunningAudio TestMediaApplicationHasRunningAudio
#define dlsym TestMediaRemoteSymbol
#define main PadvergeMain
#import "main.m"
#undef main

@implementation TLSettingsWindow
+ (void)showOnPointerDisplay {}
+ (void)installApplicationMenu {}
+ (void)reopenFromWorkspace {}
+ (void)showAtLaunchWithAccess:(BOOL)hasAccess requestedSettings:(BOOL)requestedSettings {}
+ (void)accessDidChange:(BOOL)granted {}
@end

@implementation TLStatusPopover
- (instancetype)initWithTogglePause:(void (^)(void))pause settings:(void (^)(void))settings quit:(void (^)(void))quit { return [super init]; }
- (BOOL)isShown { return NO; }
- (void)toggleAtButton:(NSStatusBarButton *)button {}
- (void)updateBrightness:(NSNumber *)brightness volume:(NSNumber *)volume keyboard:(NSNumber *)keyboard
                  paused:(BOOL)paused hasAccess:(BOOL)access listening:(BOOL)listening
                excluded:(NSString *)excluded preview:(BOOL)preview recording:(BOOL)recording {}
@end

// Use a temporary property list instead of modifying the installed application's defaults.
static NSString *settingsPath;
@interface TestDefaults : NSObject
@property NSMutableDictionary *values;
+ (instancetype)testDefaults;
@end
@implementation TestDefaults
+ (instancetype)testDefaults {
    static TestDefaults *defaults;
    if (!defaults) {
        defaults = [TestDefaults new];
        defaults.values = [NSMutableDictionary dictionaryWithContentsOfFile:settingsPath] ?: [NSMutableDictionary new];
    }
    return defaults;
}
- (id)objectForKey:(NSString *)key { return self.values[key]; }
- (NSArray *)arrayForKey:(NSString *)key { return self.values[key]; }
- (NSDictionary *)dictionaryForKey:(NSString *)key { return self.values[key]; }
- (BOOL)boolForKey:(NSString *)key { return [self.values[key] boolValue]; }
- (void)setBool:(BOOL)value forKey:(NSString *)key { self.values[key] = @(value); }
- (void)setObject:(id)object forKey:(NSString *)key { self.values[key] = object; }
- (void)removeObjectForKey:(NSString *)key { [self.values removeObjectForKey:key]; }
- (void)registerDefaults:(NSDictionary *)values {
    for (NSString *key in values) if (!self.values[key]) self.values[key] = values[key];
}
@end

@interface FakeApplication : NSObject
@property NSString *bundleIdentifier;
@property NSString *localizedName;
@end
@implementation FakeApplication
@end

@interface FakeLevel : NSObject <LevelControl>
@end
@implementation FakeLevel
- (float)level { return 0.4f; }
- (BOOL)setLevel:(float)level { return YES; }
@end

@interface TestDelegate : AppDelegate
@property NSUInteger activations;
@property NSUInteger adjustments;
@property float appliedLevel;
@property NSUInteger cursorLocks;
@property NSUInteger trackSkips;
@property NSInteger sentMediaKey;
- (void)frame:(NSUInteger)count x:(float)x y:(float)y;
- (void)checkPlaybackThenSend:(NSInteger)key;
@end
@implementation TestDelegate
- (BOOL)typingRecently { return NO; }
- (void)performLevelTick {}
- (void)showGestureLevel:(float)level target:(GestureTargets)target {}
- (void)activateSystemAction:(TLCornerAction)action { self.activations++; }
- (void)performTrackSkipIfPlaying:(NSInteger)key receivedAt:(NSTimeInterval)receivedAt { self.trackSkips++; }
- (void)performMediaAction:(NSInteger)key { self.sentMediaKey = key; }
- (void)checkPlaybackThenSend:(NSInteger)key {
    [super performTrackSkipIfPlaying:key receivedAt:NSProcessInfo.processInfo.systemUptime];
}
- (BOOL)beginCursorLock { self.cursorLocks++; return YES; }
- (id<LevelControl>)controlForTarget:(GestureTargets)target { return [FakeLevel new]; }
- (BOOL)applyLevel:(float)level target:(GestureTargets)target fromGesture:(BOOL)gesture atLimit:(BOOL)limit {
    self.adjustments++;
    self.appliedLevel = level;
    return YES;
}
- (void)frame:(NSUInteger)count x:(float)x y:(float)y {
    [self receiveTrackpadCount:count finger:1 x:x y:y palm:NO receivedAt:NSProcessInfo.processInfo.systemUptime preview:nil];
}
@end

static void CheckGeometry(void) {
    NSSize surface = NSMakeSize(120, 80);
    TLCornerSizes sizes = {20, 5, 8, 10};
    CGRect bounds = TLCornerBounds(sizes, surface, TLCornerTopLeft);
    assert(fabs(bounds.size.width * 120 - 20) < 1e-8);
    assert(fabs(bounds.size.height * 80 - 20) < 1e-8);
    assert(TLCornerContainingPoint(sizes, surface, 0.12, 0.78) == TLCornerTopLeft);
    assert(TLCornerContainingPoint(sizes, surface, 0.95, 0.92) == -1);
    assert(TLCornerContainingPoint(sizes, surface, 1, 1) == TLCornerTopRight);
    assert(TLCornerContainingPoint(sizes, surface, NAN, 0) == -1);
    assert(TLMaximumCornerSize(NSMakeSize(30, 20)) < 10);
    assert(fabs(GestureActivationThreshold(surface.width) * surface.width - 3) < 1e-6);
    assert(fabs(GestureActivationThreshold(surface.height) * surface.height - 2) < 1e-6);
    for (unsigned bits = 0; bits < 32; bits++)
        assert(TLGesturesAllowed(bits & 1, bits & 2, bits & 4, bits & 8, bits & 16) == (bits == 1));
}

static void CheckShortcutPlayback(TestDelegate *delegate) {
    postedEvents = [NSMutableArray new];
    // Physical Option starts the gesture but must not be present on the emitted key.
    heldFlags = kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand;
    assert([delegate postModifiedShortcut:kVK_ANSI_5 flags:kCGEventFlagMaskShift | kCGEventFlagMaskCommand]);
    assert(postedEvents.count == 4);
    assert([postedEvents[0][@"key"] intValue] == kVK_Shift);
    assert([postedEvents[1][@"key"] intValue] == kVK_ANSI_5);
    assert([postedEvents[1][@"flags"] unsignedLongLongValue] == (kCGEventFlagMaskShift | kCGEventFlagMaskCommand));
    assert([postedEvents[2][@"type"] intValue] == kCGEventKeyUp);
    assert([postedEvents[3][@"flags"] unsignedLongLongValue] == heldFlags);
    heldKey = kVK_ANSI_5;
    assert(![delegate postModifiedShortcut:kVK_ANSI_5 flags:kCGEventFlagMaskCommand] && postedEvents.count == 4);
    heldKey = UINT16_MAX;
    heldFlags = 0;
}

static void CheckGestureTransitions(TLSettingsStore *store) {
    [store resetAssignments];
    assert(PowerDialogEvent(TLCornerActionRestart).eventID == kAEShowRestartDialog);
    assert(PowerDialogEvent(TLCornerActionShutDown).eventID == kAEShowShutdownDialog);
    assert(PowerDialogEvent(TLCornerActionNone) == nil);
    for (TLCornerAction action = TLCornerActionRestart; action <= TLCornerActionShutDown; action++) {
        [store assignCorner:TLCornerTopLeft gesture:TLCornerGestureDoubleTap action:action];
        assert([store actionForCorner:TLCornerTopLeft gesture:TLCornerGestureDoubleTap] == action);
    }
    [store assignCorner:TLCornerTopLeft gesture:TLCornerGestureSingleTap action:TLCornerActionSpotlight];
    [store assignCorner:TLCornerTopLeft gesture:TLCornerGestureDoubleTap action:TLCornerActionMissionControl];
    store.cornerSizes = (TLCornerSizes){20, 5, 8, 10};
    TestDelegate *delegate = [TestDelegate new];
    [delegate setValue:store forKey:@"preferences"];
    [delegate setValue:@YES forKey:@"gestureAccessGranted"];
    [delegate setValue:[NSValue valueWithSize:store.trackpadSurfaceSize] forKey:@"surface"];
    [delegate setValue:@(10.0 / 120) forKey:@"leftBand"];
    [delegate setValue:@(10.0 / 80) forKey:@"topBand"];
    [delegate reloadGestureConfiguration];
    CheckShortcutPlayback(delegate);
    FakeApplication *allowed = [FakeApplication new], *excluded = [FakeApplication new];
    allowed.bundleIdentifier = @"test.allowed";
    excluded.bundleIdentifier = @"test.excluded";
    [delegate setValue:@{excluded.bundleIdentifier: @"Excluded"} forKey:@"enabledExceptions"];
    [delegate updateFrontApplication:(NSRunningApplication *)allowed];

    // Equal horizontal and vertical travel from the corner is ambiguous.
    [delegate frame:1 x:0.025 y:0.98];
    [delegate frame:1 x:0.075 y:0.905];
    assert([[delegate valueForKey:@"gesture"] integerValue] == Ignored);
    [delegate frame:0 x:0 y:0];
    assert(delegate.cursorLocks == 0 && delegate.activations == 0);

    // A touch inside both the corner and the top edge can become an edge gesture.
    [delegate frame:1 x:0.025 y:0.98];
    [delegate frame:1 x:0.045 y:0.98]; // Below the standard 2.5% activation threshold.
    assert(delegate.cursorLocks == 0 && delegate.activations == 0);
    [delegate frame:1 x:0.055 y:0.98];
    assert(delegate.cursorLocks == 1 && delegate.activations == 0);
    [delegate frame:1 x:0.175 y:0.98];
    assert(fabsf(delegate.appliedLevel - 0.50f) < 1e-6f);
    heldFlags = kCGEventFlagMaskCommand;
    [delegate frame:1 x:0.20 y:0.98];
    assert(fabsf(delegate.appliedLevel - 0.51f) < 1e-6f);
    heldFlags = 0;
    NSUInteger adjustments = delegate.adjustments;
    [delegate updateFrontApplication:(NSRunningApplication *)excluded];
    [delegate frame:1 x:0.22 y:0.98];
    [delegate updateFrontApplication:(NSRunningApplication *)allowed];
    [delegate frame:1 x:0.30 y:0.98];
    assert(delegate.cursorLocks == 1 && delegate.adjustments == adjustments);
    [delegate frame:0 x:0 y:0];

    // A single tap waiting for a possible double tap cannot leak into the new app.
    [delegate frame:1 x:0.05 y:0.88];
    [delegate frame:0 x:0 y:0];
    [delegate updateFrontApplication:(NSRunningApplication *)excluded];
    [delegate toggleGesturePause];
    [delegate updateFrontApplication:(NSRunningApplication *)allowed];
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.36]];
    assert(delegate.activations == 0 && ![delegate gesturesAllowed]);

    [delegate toggleGesturePause];
    assert([delegate gesturesAllowed]);
    store.recordingShortcut = YES;
    assert(![delegate gesturesAllowed]);
    store.recordingShortcut = NO;
    store.previewActive = YES;
    assert(![delegate gesturesAllowed]);
    store.previewActive = NO;
    assert([delegate gesturesAllowed]);

    // At 1.5 times the vertical travel the gesture waits; past the 1.55 ratio it activates.
    [delegate frame:1 x:0.30 y:0.98];
    [delegate frame:1 x:0.34 y:0.94];
    assert(delegate.cursorLocks == 1);
    [delegate frame:1 x:0.343 y:0.94];
    assert(delegate.cursorLocks == 2);
    [delegate frame:0 x:0 y:0];

    // A media swipe uses its own threshold and sends only one command per contact.
    [delegate frame:1 x:0.50 y:0.02];
    [delegate frame:1 x:0.55 y:0.02];
    assert(delegate.trackSkips == 0);
    [delegate frame:1 x:0.57 y:0.02];
    [delegate frame:1 x:0.65 y:0.02];
    [delegate frame:0 x:0 y:0];
    assert(delegate.trackSkips == 1);

    if (@available(macOS 15.4, *)) {
        testAudioRunning = NO;
        [delegate checkPlaybackThenSend:NX_KEYTYPE_NEXT];
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
        assert(delegate.sentMediaKey == 0);
        testAudioRunning = YES;
        [delegate checkPlaybackThenSend:NX_KEYTYPE_PREVIOUS];
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
        assert(delegate.sentMediaKey == NX_KEYTYPE_PREVIOUS);
        [delegate checkPlaybackThenSend:NX_KEYTYPE_NEXT];
        [delegate toggleGesturePause];
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.12]];
        assert(delegate.sentMediaKey == NX_KEYTYPE_PREVIOUS);
    }
}

int main(int argc, char **argv) {
    @autoreleasepool {
        settingsPath = [NSString stringWithUTF8String:argv[1]];
        method_setImplementation(class_getClassMethod(NSUserDefaults.class, @selector(standardUserDefaults)),
            method_getImplementation(class_getClassMethod(TestDefaults.class, @selector(testDefaults))));
        TestDefaults *defaults = TestDefaults.testDefaults;
        TLSettingsStore *store = [TLSettingsStore new];
        store.trackpadSurfaceSize = NSMakeSize(120, 80);

        if (argc > 2) {
            assert(store.hasCompletedOnboarding);
            assert(TLWindowForLaunch(store.hasCompletedOnboarding, NO, NO) == TLLaunchWindowPermission);
            for (TLCorner corner = TLCornerTopLeft; corner <= TLCornerBottomRight; corner++) {
                for (TLCornerGesture gesture = TLCornerGestureSingleTap; gesture <= TLCornerGestureHold; gesture++) {
                    NSDictionary *shortcut = [store shortcutForCorner:corner gesture:gesture];
                    assert([shortcut[@"key"] integerValue] == corner * 3 + gesture);
                }
            }
            assert([store holdDurationForCorner:TLCornerTopLeft] == 3);
            assert(store.cornerSizes.topLeft == 20 && store.cornerSizes.topRight == 5);
            assert(![defaults objectForKey:@"TrackpadEdgeParameters"]);
            assert(fabs(store.zoneWidths.bottom - 0.16) < 1e-8);
            assert([store actionForEdge:TLEdgeLeft] == TLEdgeActionKeyboard);
            assert(store.appExceptions.count == 1 && !store.appExceptions.firstObject.enabled);
            [store removeException:@"com.apple.Notes"];
            assert(store.appExceptions.count == 0);
            puts("Persistence, isolated legacy cleanup, and 12 separate shortcuts passed.");
            return 0;
        }

        CheckGeometry();
        assert(!store.hasCompletedOnboarding);
        for (int granted = 0; granted < 2; granted++) {
            assert(TLWindowForLaunch(NO, granted, NO) == TLLaunchWindowOnboarding);
            assert(TLWindowForLaunch(NO, granted, YES) == TLLaunchWindowOnboarding);
        }
        assert(TLWindowForLaunch(YES, YES, NO) == TLLaunchWindowBackground);
        assert(TLWindowForLaunch(YES, YES, YES) == TLLaunchWindowSettings);
        assert(TLWindowForLaunch(YES, NO, NO) == TLLaunchWindowPermission);
        assert(TLWindowForLaunch(YES, NO, YES) == TLLaunchWindowPermission);
        store.zoneWidths = (TLZoneWidths){0.08, 0.09, 0.12, 0.16};
        [defaults setObject:@{@"2": @{@"distance": @8, @"speed": @2, @"precision": @2}}
                     forKey:@"TrackpadEdgeParameters"];
        [defaults setObject:@[@{@"action": @(TLCornerActionLock)}, @{}, @{}, @{}] forKey:@"TrackpadCorners"];
        NSMutableDictionary *expected = [defaults.values mutableCopy];
        [expected removeObjectForKey:@"TrackpadEdgeParameters"];
        store = [TLSettingsStore new];
        store.trackpadSurfaceSize = NSMakeSize(120, 80);
        assert([defaults.values isEqualToDictionary:expected]);
        assert([store actionForCorner:TLCornerTopLeft gesture:TLCornerGestureDoubleTap] == TLCornerActionLock);
        assert([store actionForCorner:TLCornerTopLeft gesture:TLCornerGestureSingleTap] == TLCornerActionNone);
        assert(store.cornerSizes.topLeft == 10);
        assert(store.appExceptions.count == 0);
        CheckGestureTransitions(store);

        for (TLCorner corner = TLCornerTopLeft; corner <= TLCornerBottomRight; corner++)
            for (TLCornerGesture gesture = TLCornerGestureSingleTap; gesture <= TLCornerGestureHold; gesture++)
                [store assignShortcut:(uint16_t)(corner * 3 + gesture) modifiers:kCGEventFlagMaskCommand
                             toCorner:corner gesture:gesture];
        [store setHoldDuration:3 forCorner:TLCornerTopLeft];
        [store assignEdge:TLEdgeLeft action:TLEdgeActionKeyboard];
        assert([store addException:[NSURL fileURLWithPath:@"/System/Applications/Notes.app"]]);
        assert([store addException:[NSURL fileURLWithPath:@"/System/Applications/Notes.app"]]);
        assert(store.appExceptions.count == 1);
        [store setExceptionEnabled:NO identifier:@"com.apple.Notes"];
        store.hasCompletedOnboarding = YES;
        assert([defaults.values writeToFile:settingsPath atomically:YES]);
        puts("Geometry, migration, standard edge and media gestures, pause transitions, and shortcut playback passed.");
    }
}
