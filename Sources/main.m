#import <AppKit/AppKit.h>
#import <Carbon/Carbon.h>
#import <ApplicationServices/ApplicationServices.h>
#import <IOKit/hidsystem/ev_keymap.h>
#import <IOKit/hidsystem/IOLLEvent.h>
#import <dlfcn.h>
#import "Hardware.h"
#import "LevelIndicator.h"
#import "SettingsStore.h"

@interface TLSettingsWindow : NSObject
+ (void)showOnPointerDisplay;
+ (void)installApplicationMenu;
+ (void)reopenFromWorkspace;
+ (void)showAtLaunchWithAccess:(BOOL)hasAccess requestedSettings:(BOOL)requestedSettings;
+ (void)accessDidChange:(BOOL)granted;
@end

@interface TLStatusPopover : NSObject
- (instancetype)initWithTogglePause:(void (^)(void))togglePause
                            settings:(void (^)(void))settings quit:(void (^)(void))quit;
@property (nonatomic, readonly, getter=isShown) BOOL shown;
- (void)toggleAtButton:(NSStatusBarButton *)button;
- (void)updateBrightness:(NSNumber *)brightness volume:(NSNumber *)volume keyboard:(NSNumber *)keyboard
                  paused:(BOOL)paused hasAccess:(BOOL)hasAccess listening:(BOOL)listening
                excluded:(NSString *)excluded preview:(BOOL)preview recording:(BOOL)recording;
@end

typedef NS_ENUM(NSInteger, GestureState) { Idle, Candidate, Adjusting, MediaSwiped, Ignored };

typedef NS_OPTIONS(NSUInteger, GestureTargets) {
    Keyboard = TLEdgeActionKeyboard,
    Display = TLEdgeActionDisplay,
    Volume = TLEdgeActionVolume,
    Media = TLEdgeActionMedia,
};

static const float CoarseGestureSensitivity = 0.858f;
static const float FineGestureSensitivity = 0.4095f;
static const NSInteger CoarseGestureStep = 10;
static const float GestureDirectionTravel = 0.55f;
static const float GestureDirectionRatio = 1.55f;

static float GestureActivationThreshold(double axisLength) {
    // Keep the standard 2.5% of the axis, bounded to 1–10 mm on unusual surfaces.
    return fmax(1, fmin(10, 0.025 * axisLength)) / axisLength;
}
static const NSTimeInterval TypingCooldown = 0.40;
static const float MediaSwipeDistance = 0.065f;
static const NSTimeInterval LevelTickSpacing = 0.018;
static const NSTimeInterval LimitTickSpacing = 0.055;
static const NSTimeInterval MaximumHapticInputAge = 0.032;
static const NSTimeInterval MaximumCornerTapDuration = 0.18;
static const NSTimeInterval MaximumDoubleTapGap = 0.32;
static const NSTimeInterval CursorContactTimeout = 0.25;


@interface AppDelegate : NSObject <NSApplicationDelegate>
- (BOOL)suppressPointerMovement:(CGEventRef)event;
- (void)reenablePointerTap;
@end

static CGEventRef FilterPointer(CGEventTapProxy proxy __unused, CGEventType type,
                                CGEventRef event, void *context) {
    AppDelegate *delegate = (__bridge AppDelegate *)context;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        [delegate reenablePointerTap];
        return event;
    }
    return [delegate suppressPointerMovement:event] ? NULL : event;
}

static void *MediaRemoteLibrary(void) {
    static void *library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        library = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote",
                         RTLD_LAZY | RTLD_LOCAL);
    });
    return library;
}

static BOOL SendDirectMediaCommand(NSInteger key) {
    typedef NS_ENUM(NSInteger, MediaRemoteCommand) {
        TogglePlayback = 2,
        NextTrack = 4,
        PreviousTrack = 5,
    };
    MediaRemoteCommand command;
    switch (key) {
        case NX_KEYTYPE_PLAY: command = TogglePlayback; break;
        case NX_KEYTYPE_NEXT: command = NextTrack; break;
        case NX_KEYTYPE_PREVIOUS: command = PreviousTrack; break;
        default: return NO;
    }

    static Boolean (*sendCommand)(NSInteger, NSDictionary *);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *library = MediaRemoteLibrary();
        if (library) sendCommand = dlsym(library, "MRMediaRemoteSendCommand");
    });
    return sendCommand && sendCommand(command, nil);
}

static NSEvent *MediaKeyEvent(NSInteger key, BOOL down) {
    NSInteger state = down ? 0xA : 0xB;
    return [NSEvent otherEventWithType:NSEventTypeSystemDefined location:NSZeroPoint
        modifierFlags:(NSEventModifierFlags)(state << 8) timestamp:0 windowNumber:0
        context:nil subtype:NX_SUBTYPE_AUX_CONTROL_BUTTONS data1:(key << 16) | (state << 8)
        data2:-1];
}

static BOOL ReadCursorPosition(CGPoint *position) {
    CGEventRef sample = CGEventCreate(NULL);
    if (!sample) return NO;
    *position = CGEventGetLocation(sample);
    CFRelease(sample);
    return YES;
}

@implementation AppDelegate {
    NSStatusItem *_item;
    TLStatusPopover *_statusPopover;
    BOOL _gesturesPaused;
    TLSettingsStore *_preferences;
    KeyboardBacklight *_backlight;
    DisplayBacklight *_displayBacklight;
    OutputVolume *_outputVolume;
    OutputVolume *_muteOutput;
    LevelIndicator *_levelIndicator;
    BOOL _listening;
    GestureState _gesture;
    int _finger;
    GestureTargets _targets;
    NSUInteger _candidateEdges;
    BOOL _horizontalGesture;
    float _startX, _startY;
    float _previousPosition;
    float _level;
    BOOL _fineAdjustment;
    CGPoint _cursorAnchor;
    BOOL _hasInitialCursorPosition;
    BOOL _hasCursorAnchor;
    CGError _cursorWarpError;
    BOOL _cursorDisconnected;
    BOOL _cursorHidden;
    BOOL _tapContactDown;
    NSInteger _tapRegion;
    int _tapFinger;
    NSTimer *_cornerHoldTimer;
    NSTimer *_singleTapTimer;
    NSInteger _firstTapRegion;
    CGPoint _firstTapOrigin;
    BOOL _requestedMediaAccess;
    NSUInteger _mediaSwipeRequest;
    NSTimer *_displaySleepTimer;
    NSTask *_screenshotTask;
    CGPoint _tapOrigin;
    NSTimeInterval _tapDownAt;
    NSTimeInterval _firstTapReleasedAt;
    BOOL _secondTap;
    NSTimer *_cursorTimeout;
    float _leftBand;
    float _topBand;
    TLZoneWidths _zones;
    TLCornerSizes _cornerSizes;
    NSSize _surface;
    TLEdgeAction _edgeActions[4];
    TLCornerAction _cornerActions[4][3];
    NSInteger _holdDurations[4];
    NSDictionary<NSString *, NSString *> *_enabledExceptions;
    NSString *_excludedApp;
    NSString *_frontAppIdentifier;
    NSUInteger _previewContactCount;
    BOOL _previewAwaitingLift;
    NSInteger _lastAppliedPercentage;
    NSInteger _lastHapticPercentage;
    CFTimeInterval _lastLevelTickTime;
    NSTimeInterval _gestureSampleTime;
    BOOL _limitAcknowledged;
    NSTimer *_limitTickTimer;
    CFTimeInterval _lastContact;
    CFMachPortRef _pointerTap;
    CFRunLoopSourceRef _tapSource;
    NSTimer *_permissionTimer;
    BOOL _gestureAccessGranted;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    NSImage *icon = [NSImage imageWithSize:NSMakeSize(19, 15) flipped:NO
        drawingHandler:^BOOL(NSRect bounds) {
            NSBezierPath *outline = [NSBezierPath
                bezierPathWithRoundedRect:NSInsetRect(bounds, 1.5, 1.5) xRadius:3 yRadius:3];
            [NSColor.blackColor setStroke];
            outline.lineWidth = 1.4;
            [outline stroke];
            NSBezierPath *detail = [NSBezierPath bezierPath];
            [detail moveToPoint:NSMakePoint(7, 4.5)];
            [detail lineToPoint:NSMakePoint(12, 4.5)];
            detail.lineWidth = 1.2;
            detail.lineCapStyle = NSLineCapStyleRound;
            [detail stroke];
            return YES;
        }];
    icon.template = YES;
    _item.button.image = icon;
    _item.button.toolTip = @"Padverge";
    [_item.button setAccessibilityLabel:@"Padverge"];

    __weak AppDelegate *weakSelf = self;
    _statusPopover = [[TLStatusPopover alloc] initWithTogglePause:^{
        [weakSelf toggleGesturePause];
    } settings:^{
        [weakSelf showSettings:nil];
    } quit:^{
        [NSApp terminate:nil];
    }];
    _item.button.target = self;
    _item.button.action = @selector(toggleStatusPopover:);
    [TLSettingsWindow installApplicationMenu];

    _preferences = TLSettingsStore.shared;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(preferencesChanged:)
        name:TLSettingsDidChange object:_preferences];
    _zones = _preferences.zoneWidths;
    [self applyTheme];
    _backlight = [KeyboardBacklight new];
    _displayBacklight = [DisplayBacklight new];
    [self startListening];
    [self reloadExceptions];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(frontApplicationChanged:)
        name:NSWorkspaceDidActivateApplicationNotification object:nil];
    _gestureAccessGranted = TLAccessibilityAccess(NO);
    if (_gestureAccessGranted) [self installPointerTap];
    BOOL restartSettings = [NSProcessInfo.processInfo.arguments containsObject:@"--show-settings-after-restart"];
    [TLSettingsWindow showAtLaunchWithAccess:_gestureAccessGranted requestedSettings:restartSettings];
    _permissionTimer = [NSTimer timerWithTimeInterval:0.5 repeats:YES block:^(NSTimer *timer __unused) {
        [weakSelf refreshGestureAccess];
        [weakSelf refreshVisibleStatusPopover];
    }];
    [NSRunLoop.mainRunLoop addTimer:_permissionTimer forMode:NSRunLoopCommonModes];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(didWake:)
        name:NSWorkspaceDidWakeNotification object:nil];
}

- (void)refreshGestureAccess {
    BOOL granted = TLAccessibilityAccess(NO);
    if (granted == _gestureAccessGranted) return;
    _gestureAccessGranted = granted;
    if (granted) {
        [self installPointerTap];
    } else {
        [self rejectContactUntilLiftIfActive];
        [_levelIndicator dismiss];
        [self removePointerTap];
    }
    [TLSettingsWindow accessDidChange:granted];
}

- (void)installPointerTap {
    if (_pointerTap && CFMachPortIsValid(_pointerTap)) {
        [self reenablePointerTap];
        return;
    }
    [self removePointerTap];
    if (!TLAccessibilityAccess(NO)) return;
    _pointerTap = CGEventTapCreate(kCGHIDEventTap, kCGHeadInsertEventTap,
        kCGEventTapOptionDefault, CGEventMaskBit(kCGEventMouseMoved),
        FilterPointer, (__bridge void *)self);
    if (!_pointerTap) {
        _pointerTap = CGEventTapCreate(kCGSessionEventTap, kCGHeadInsertEventTap,
            kCGEventTapOptionDefault, CGEventMaskBit(kCGEventMouseMoved),
            FilterPointer, (__bridge void *)self);
    }
    if (!_pointerTap) return;
    _tapSource = CFMachPortCreateRunLoopSource(NULL, _pointerTap, 0);
    if (!_tapSource) {
        [self removePointerTap];
        return;
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), _tapSource, kCFRunLoopCommonModes);
}

- (void)removePointerTap {
    if (_tapSource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), _tapSource, kCFRunLoopCommonModes);
        CFRelease(_tapSource);
        _tapSource = NULL;
    }
    if (_pointerTap) {
        CFMachPortInvalidate(_pointerTap);
        CFRelease(_pointerTap);
        _pointerTap = NULL;
    }
}

- (void)applyTheme {
    switch (_preferences.theme) {
        case TLThemeLight: NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua]; break;
        case TLThemeDark: NSApp.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]; break;
        default: NSApp.appearance = nil; break;
    }
}

- (BOOL)optionRequirementMet {
    return !_preferences.requiresOption ||
        (CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & kCGEventFlagMaskAlternate);
}

- (void)reloadGestureConfiguration {
    _zones = _preferences.zoneWidths;
    _cornerSizes = _preferences.cornerSizes;
    for (TLEdge edge = TLEdgeLeft; edge <= TLEdgeBottom; edge++) {
        _edgeActions[edge] = [_preferences actionForEdge:edge];
    }
    for (TLCorner corner = TLCornerTopLeft; corner <= TLCornerBottomRight; corner++) {
        _holdDurations[corner] = [_preferences holdDurationForCorner:corner];
        for (TLCornerGesture gesture = TLCornerGestureSingleTap; gesture <= TLCornerGestureHold; gesture++)
            _cornerActions[corner][gesture] = [_preferences actionForCorner:corner gesture:gesture];
    }
}

- (BOOL)gesturesAllowed {
    return TLGesturesAllowed(_gestureAccessGranted, _gesturesPaused, _excludedApp != nil,
                             _preferences.previewActive, _preferences.recordingShortcut);
}

- (void)updateFrontApplication:(NSRunningApplication *)app {
    NSString *identifier = app.bundleIdentifier;
    NSString *exception = identifier ? _enabledExceptions[identifier] : nil;
    NSString *excluded = exception ? (app.localizedName ?: exception) : nil;
    if ((_frontAppIdentifier != identifier && ![_frontAppIdentifier isEqualToString:identifier]) ||
        (_excludedApp != excluded && ![_excludedApp isEqualToString:excluded])) {
        [self rejectContactUntilLiftIfActive];
    }
    _frontAppIdentifier = identifier;
    _excludedApp = excluded;
    if (excluded) [_levelIndicator dismiss];
    [self refreshVisibleStatusPopover];
}

- (void)reloadExceptions {
    NSMutableDictionary *enabled = [NSMutableDictionary new];
    for (TLAppException *item in _preferences.appExceptions)
        if (item.enabled) enabled[item.identifier] = item.name;
    _enabledExceptions = enabled;
    [self updateFrontApplication:NSWorkspace.sharedWorkspace.frontmostApplication];
}

- (void)frontApplicationChanged:(NSNotification *)note {
    NSRunningApplication *app = note.userInfo[NSWorkspaceApplicationKey];
    if (NSThread.isMainThread) [self updateFrontApplication:app ?: NSWorkspace.sharedWorkspace.frontmostApplication];
    else dispatch_async(dispatch_get_main_queue(), ^{ [self updateFrontApplication:NSWorkspace.sharedWorkspace.frontmostApplication]; });
}

- (void)preferencesChanged:(NSNotification *)notification {
    NSString *kind = notification.userInfo[@"kind"];
    if ([kind isEqualToString:@"TouchPreview"]) {
        [self updateTouchPreview];
        [self refreshVisibleStatusPopover];
        return;
    }
    if ([kind isEqualToString:@"ZoneWidths"] || [kind isEqualToString:@"Assignments"]) {
        [self reloadGestureConfiguration];
        [self rejectContactUntilLiftIfActive];
    }
    if ([kind isEqualToString:@"AppExceptions"]) [self reloadExceptions];
    if ([kind isEqualToString:@"ShortcutRecording"]) {
        [self rejectContactUntilLiftIfActive];
        [self refreshVisibleStatusPopover];
    }
    if ([kind isEqualToString:@"Theme"]) [self applyTheme];
    if ([kind isEqualToString:@"IndicatorsEnabled"] && !_preferences.indicatorsEnabled) [_levelIndicator dismiss];
    if ([kind isEqualToString:@"HapticLevel"]) [self performLevelTick];
    if ([kind isEqualToString:@"HapticsEnabled"] && !_preferences.hapticsEnabled) [self cancelLimitTick];
    if ([kind isEqualToString:@"RequiresOption"])
        [self rejectContactUntilLiftIfActive];


}

- (void)rejectContactUntilLiftIfActive {
    _mediaSwipeRequest++;
    if (_tapContactDown || _gesture == Candidate || _gesture == Adjusting || _gesture == MediaSwiped)
        [self rejectContactUntilLift];
    else {
        [self cancelCornerRecognition];
        [self cancelDisplaySleep];
    }
}

- (BOOL)beginCursorLock {
    _cursorWarpError = kCGErrorSuccess;
    [self installPointerTap];
    EnableBackgroundCursorControl();

    if (!_hasInitialCursorPosition && !ReadCursorPosition(&_cursorAnchor)) return NO;

    if (CGAssociateMouseAndMouseCursorPosition(false) == kCGErrorSuccess) _cursorDisconnected = YES;
    if (!_cursorDisconnected) {
        if (!_pointerTap || !CGEventTapIsEnabled(_pointerTap)) return NO;
        _cursorWarpError = CGWarpMouseCursorPosition(_cursorAnchor);
        if (_cursorWarpError != kCGErrorSuccess) return NO;
    } else {
        [self restoreCursorAnchor];
    }

    _hasCursorAnchor = YES;
    if (!_cursorHidden) _cursorHidden = CGDisplayHideCursor(kCGDirectMainDisplay) == kCGErrorSuccess;
    if (_cursorTimeout) return YES;
    __weak AppDelegate *weakSelf = self;
    _cursorTimeout = [NSTimer timerWithTimeInterval:1.0 / 60.0 repeats:YES block:^(NSTimer *timer __unused) {
        [weakSelf maintainCursorLock];
    }];
    [NSRunLoop.mainRunLoop addTimer:_cursorTimeout forMode:NSRunLoopCommonModes];
    return YES;
}

- (void)maintainCursorLock {
    if (_hasCursorAnchor && (![self optionRequirementMet] ||
        NSProcessInfo.processInfo.systemUptime - _lastContact >= CursorContactTimeout)) {
        [self rejectContactUntilLift];
    } else if (_hasCursorAnchor) {
        [self restoreCursorAnchor];
        if (_cursorWarpError != kCGErrorSuccess) [self rejectContactUntilLift];
    } else {
        [self endCursorLock];
    }
}

- (void)endCursorLock {
    [self cancelLimitTick];
    BOOL restoreAnchor = _hasCursorAnchor;
    _hasCursorAnchor = NO;
    if (restoreAnchor) [self restoreCursorAnchor];
    if (_cursorDisconnected)
        _cursorDisconnected = CGAssociateMouseAndMouseCursorPosition(true) != kCGErrorSuccess;
    if (_cursorHidden && CGDisplayShowCursor(kCGDirectMainDisplay) == kCGErrorSuccess)
        _cursorHidden = NO;
    if (!_cursorHidden && !_cursorDisconnected) {
        [_cursorTimeout invalidate];
        _cursorTimeout = nil;
    }
}

- (void)restoreCursorAnchor {
    CGPoint current;
    if (ReadCursorPosition(&current) && !CGPointEqualToPoint(current, _cursorAnchor))
        _cursorWarpError = CGWarpMouseCursorPosition(_cursorAnchor);
}

- (BOOL)suppressPointerMovement:(CGEventRef)event {
    if (!_hasCursorAnchor) return NO;
    if (!CGPointEqualToPoint(CGEventGetLocation(event), _cursorAnchor))
        _cursorWarpError = CGWarpMouseCursorPosition(_cursorAnchor);
    return YES;
}

- (void)reenablePointerTap {
    if (_pointerTap) CGEventTapEnable(_pointerTap, true);
}

- (void)updateTouchPreview {
    [self rejectContactUntilLiftIfActive];
    [self endCursorLock];
    [self cancelDisplaySleep];
    [_levelIndicator dismiss];
    SetTrackpadPreviewEnabled(_preferences.previewActive);
    if (_preferences.previewActive) {
        _previewContactCount = _tapContactDown ? 1 : 0;
        [self startListening];
    } else {
        _previewAwaitingLift = _previewContactCount > 0;
        _tapContactDown = NO;
        _gesture = Idle;

    }
}

- (void)receiveTrackpadCount:(NSUInteger)count finger:(int)identifier x:(float)x y:(float)y
                        palm:(BOOL)palm receivedAt:(NSTimeInterval)receivedAt preview:(NSData *)preview {
    if (_preferences.previewActive) {
        _previewContactCount = preview ? preview.length / sizeof(TLPreviewContact) : count;
        if (preview) [NSNotificationCenter.defaultCenter postNotificationName:TLTouchPreviewFrame object:preview];
        return;
    }
    if (preview) {
        if (preview.length == 0) _previewAwaitingLift = NO;
        return;
    }
    if (_previewAwaitingLift) {
        if (count == 0) _previewAwaitingLift = NO;
        return;
    }
    if (![self gesturesAllowed] || _screenshotTask) {
        _gesture = count ? Ignored : Idle;
        _tapContactDown = count > 0;
        [self cancelCornerRecognition];
        return;
    }
    [self handleCount:count finger:identifier x:x y:y palm:palm receivedAt:receivedAt];
}

- (void)startListening {
    if (_listening) return;
    __weak AppDelegate *weakSelf = self;
    _listening = StartTrackpad(^(NSUInteger count, int identifier, float x, float y, BOOL palm,
                                 NSTimeInterval receivedAt, NSData *preview) {
        [weakSelf receiveTrackpadCount:count finger:identifier x:x y:y palm:palm receivedAt:receivedAt preview:preview];
    });
    _preferences.trackpadAvailable = _listening;
    NSSize surface = TrackpadSurfaceSizeMillimeters();
    if (surface.width > 0 && surface.height > 0) _preferences.trackpadSurfaceSize = surface;
    _surface = TLSurfaceSize(surface);
    _leftBand = 10.0 / _surface.width;
    _topBand = 10.0 / _surface.height;
    [self reloadGestureConfiguration];
}

- (void)didWake:(NSNotification *)notification {
    dispatch_async(dispatch_get_main_queue(), ^{
        StopTrackpad();
        self->_listening = NO;
        self->_gesture = Idle;
        self->_mediaSwipeRequest++;
        [self cancelDisplaySleep];
        self->_tapContactDown = NO;
        [self cancelCornerRecognition];
        [self endCursorLock];
        self->_backlight = [KeyboardBacklight new];
        self->_displayBacklight = [DisplayBacklight new];
        [self startListening];
        [self reloadExceptions];
    });
}

- (void)lockFromCornerTap {
    if (!LockMacScreen()) {
        _preferences.message = NSLocalizedString(@"macOS could not lock the screen.", nil);
    }
}

- (void)cancelDisplaySleep {
    [_displaySleepTimer invalidate];
    _displaySleepTimer = nil;
}

- (void)sleepDisplayFromCornerTap {
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/bin/pmset"];
    task.arguments = @[@"displaysleepnow"];
    task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
    task.standardError = NSFileHandle.fileHandleWithNullDevice;
    __weak AppDelegate *weakSelf = self;
    task.terminationHandler = ^(NSTask *finished) {
        if (finished.terminationStatus != 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [weakSelf reportDisplaySleepFailure];
            });
        }
    };
    if (![task launchAndReturnError:nil]) [self reportDisplaySleepFailure];
}

- (void)reportDisplaySleepFailure {
    _preferences.message = NSLocalizedString(@"macOS could not turn off the display.", nil);
}

- (void)takeScreenshotOfArea:(BOOL)selectArea {
    if (_screenshotTask) return;
    NSTask *task = [NSTask new];
    task.executableURL = [NSURL fileURLWithPath:@"/usr/sbin/screencapture"];
    task.arguments = selectArea ? @[@"-p", @"-d", @"-i", @"-s"] : @[@"-p", @"-d"];
    __weak AppDelegate *weakSelf = self;
    task.terminationHandler = ^(NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf screenshotDidFinish:finished];
        });
    };
    _screenshotTask = task;
    if (![task launchAndReturnError:nil]) {
        _screenshotTask = nil;
        _preferences.message = NSLocalizedString(@"Could not start Screenshot.", nil);
    }
}

- (void)screenshotDidFinish:(NSTask *)task {
    if (_screenshotTask == task) _screenshotTask = nil;
}

- (void)scheduleDisplaySleep {
    // Let the system finish handling the release before turning off the display.
    [self cancelDisplaySleep];
    __weak AppDelegate *weakSelf = self;
    _displaySleepTimer = [NSTimer timerWithTimeInterval:0.16 repeats:NO block:^(NSTimer *timer __unused) {
        [weakSelf cancelDisplaySleep];
        if (weakSelf && [weakSelf gesturesAllowed] && TLAccessibilityAccess(NO) && [weakSelf optionRequirementMet] && ![weakSelf typingRecently])
            [weakSelf sleepDisplayFromCornerTap];
    }];
    [NSRunLoop.mainRunLoop addTimer:_displaySleepTimer forMode:NSRunLoopCommonModes];
}

- (BOOL)sendMediaKey:(NSInteger)key {
    if (SendDirectMediaCommand(key)) return YES;
    if (!CGPreflightPostEventAccess()) {
        if (!_requestedMediaAccess) {
            _requestedMediaAccess = YES;
            if (!CGRequestPostEventAccess()) return NO;
        } else {
            return NO;
        }
    }
    NSEvent *down = MediaKeyEvent(key, YES);
    NSEvent *up = MediaKeyEvent(key, NO);
    CGEventRef downEvent = down.CGEvent;
    CGEventRef upEvent = up.CGEvent;
    if (!downEvent || !upEvent) return NO;
    CGEventPost(kCGHIDEventTap, downEvent);
    CGEventPost(kCGHIDEventTap, upEvent);
    return YES;
}

- (void)performMediaAction:(NSInteger)key {
    if ([self sendMediaKey:key]) {
        _lastLevelTickTime = NSProcessInfo.processInfo.systemUptime;
        [self performLevelTick];
    } else {
        _preferences.message = NSLocalizedString(@"Allow Accessibility access to send media keys.", nil);
    }
}

- (void)performTrackSkipIfPlaying:(NSInteger)key receivedAt:(NSTimeInterval)receivedAt {
    static void (*getIsPlaying)(dispatch_queue_t, void (^)(Boolean));
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *library = MediaRemoteLibrary();
        if (library) getIsPlaying = dlsym(library, "MRMediaRemoteGetNowPlayingApplicationIsPlaying");
    });
    NSUInteger request = ++_mediaSwipeRequest;
    __weak AppDelegate *weakSelf = self;
    __block BOOL finished = NO;
    void (^complete)(BOOL) = ^(BOOL isPlaying) {
        if (finished) return;
        finished = YES;
        AppDelegate *delegate = weakSelf;
        if (!delegate || !isPlaying || ![delegate gesturesAllowed] ||
            request != delegate->_mediaSwipeRequest ||
            NSProcessInfo.processInfo.systemUptime - receivedAt >= 0.15) return;
        if (delegate->_gesture == MediaSwiped && ![delegate beginCursorLock]) {
            [delegate rejectContactUntilLift];
            return;
        }
        [delegate performMediaAction:key];
    };
    __block BOOL fallbackStarted = NO;
    dispatch_block_t fallback = ^{
        AppDelegate *delegate = weakSelf;
        if (finished || fallbackStarted || !delegate || request != delegate->_mediaSwipeRequest) return;
        fallbackStarted = YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            BOOL audioRunning = MediaApplicationHasRunningAudio();
            dispatch_async(dispatch_get_main_queue(), ^{
                if (audioRunning) complete(YES);
            });
        });
    };
    if (getIsPlaying) {
        getIsPlaying(dispatch_get_main_queue(), ^(Boolean isPlaying) {
            if (isPlaying) complete(YES);
            else if (@available(macOS 15.4, *)) fallback();
            else complete(NO);
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 40 * NSEC_PER_MSEC), dispatch_get_main_queue(), fallback);
    } else {
        fallback();
    }
}

- (NSUInteger)edgesAtX:(float)x y:(float)y tolerance:(float)tolerance {
    NSUInteger edges = 0;
    if (x <= _zones.left * tolerance) edges |= 1u << TLEdgeLeft;
    if (x >= 1 - _zones.right * tolerance) edges |= 1u << TLEdgeRight;
    if (y >= 1 - _zones.top * tolerance) edges |= 1u << TLEdgeTop;
    if (y <= _zones.bottom * tolerance) edges |= 1u << TLEdgeBottom;
    return edges;
}

- (NSInteger)cornerAtX:(float)x y:(float)y {
    return TLCornerContainingPoint(_cornerSizes, _surface, x, y);
}

- (NSInteger)tapRegionAtX:(float)x y:(float)y {
    NSInteger corner = [self cornerAtX:x y:y];
    if (corner >= 0) {
        return (_cornerActions[corner][TLCornerGestureSingleTap] != TLCornerActionNone ||
                _cornerActions[corner][TLCornerGestureDoubleTap] != TLCornerActionNone ||
                _cornerActions[corner][TLCornerGestureHold] != TLCornerActionNone) ? corner + 1 : 0;
    }

    NSInteger edge = TLZoneContainingPoint(_zones, x, y);
    return edge >= 0 && _edgeActions[edge] == TLEdgeActionMedia ? edge + 5 : 0;
}

- (void)activateRegion:(NSInteger)region gesture:(TLCornerGesture)gesture {
    if (region >= 5) {
        [self performMediaAction:NX_KEYTYPE_PLAY];
        return;
    }
    TLCorner corner = region - 1;
    TLCornerAction action = _cornerActions[corner][gesture];
    if (action == TLCornerActionNone) return;
    [self performLevelTick];
    switch (action) {
        case TLCornerActionLock:
            [self lockFromCornerTap];
            break;
        case TLCornerActionSleepDisplay:
            [self scheduleDisplaySleep];
            break;
        case TLCornerActionScreenshotScreen:
            [self takeScreenshotOfArea:NO];
            break;
        case TLCornerActionScreenshotArea:
            [self takeScreenshotOfArea:YES];
            break;
        case TLCornerActionOpenApp: {
            NSURL *url = [_preferences applicationURLForCorner:corner gesture:gesture];
            NSString *failure = NSLocalizedString(@"The assigned application is unavailable. Choose it again in Trackpad settings.", nil);
            if (!url) {
                _preferences.message = failure;
                break;
            }
            [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:[NSWorkspaceOpenConfiguration configuration]
                completionHandler:^(NSRunningApplication *app, NSError *error) {
                    if (!app || error) dispatch_async(dispatch_get_main_queue(), ^{
                        self->_preferences.message = failure;
                    });
                }];
            break;
        }
        case TLCornerActionShortcut: {
            NSDictionary *shortcut = [_preferences shortcutForCorner:corner gesture:gesture];
            if (!shortcut || ![self postModifiedShortcut:[shortcut[@"key"] unsignedShortValue]
                                                   flags:[shortcut[@"modifiers"] unsignedLongLongValue]]) {
                _preferences.message = NSLocalizedString(@"Could not send the keyboard shortcut. Check Padverge’s permissions and release the shortcut key.", nil);
            }
            break;
        }
        case TLCornerActionToggleMute:
            [self toggleOutputMute];
            break;
        case TLCornerActionMissionControl:
        case TLCornerActionShowDesktop:
        case TLCornerActionSpotlight:
        case TLCornerActionQuickNote:
        case TLCornerActionNotificationCenter:
        case TLCornerActionControlCenter:
        case TLCornerActionRestart:
        case TLCornerActionShutDown:
            [self activateSystemAction:action];
            break;
        case TLCornerActionNone:
            break;
    }
}

- (void)toggleOutputMute {
    if (![_muteOutput isCurrentOutput]) _muteOutput = [[OutputVolume alloc] initForMute];
    if (![_muteOutput toggleMute]) {
        _preferences.message = NSLocalizedString(@"This audio output does not support muting.", nil);
        return;
    }
    float level;
    if ([_muteOutput getLevel:&level]) [self showGestureLevel:level target:Volume];
    [self refreshVisibleStatusPopover];
}

- (void)reportSystemActionFailure {
    _preferences.message = NSLocalizedString(@"This system action is unavailable on this Mac.", nil);
}

- (BOOL)postSystemShortcut:(CGKeyCode)key flags:(CGEventFlags)flags {
    if (!CGPreflightPostEventAccess()) return NO;
    CGEventRef down = CGEventCreateKeyboardEvent(NULL, key, true);
    CGEventRef up = CGEventCreateKeyboardEvent(NULL, key, false);
    BOOL ready = down && up;
    if (ready) {
        CGEventSetFlags(down, flags);
        CGEventSetFlags(up, flags);
        CGEventPost(kCGHIDEventTap, down);
        CGEventPost(kCGHIDEventTap, up);
    }
    if (down) CFRelease(down);
    if (up) CFRelease(up);
    return ready;
}

- (void)openSpotlight {
    // macOS stores the current "Show Spotlight search" shortcut as symbolic hot key 64.
    NSUserDefaults *defaults = [[NSUserDefaults alloc] initWithSuiteName:@"com.apple.symbolichotkeys"];
    NSDictionary *shortcut = [defaults dictionaryForKey:@"AppleSymbolicHotKeys"][@"64"];
    CGKeyCode key = kVK_Space;
    CGEventFlags flags = kCGEventFlagMaskCommand;
    if (shortcut) {
        NSDictionary *value = shortcut[@"value"];
        NSArray *parameters = value[@"parameters"];
        if (![shortcut[@"enabled"] boolValue] || ![value[@"type"] isEqual:@"standard"] ||
            parameters.count < 3 || ![parameters[1] isKindOfClass:NSNumber.class] ||
            ![parameters[2] isKindOfClass:NSNumber.class] || [parameters[1] unsignedLongLongValue] > 127) {
            [self reportSystemActionFailure];
            return;
        }
        key = [parameters[1] unsignedShortValue];
        flags = [parameters[2] unsignedLongLongValue];
    }
    if (![self postModifiedShortcut:key flags:flags]) [self reportSystemActionFailure];
}

- (BOOL)postModifiedShortcut:(CGKeyCode)key flags:(CGEventFlags)flags {
    const struct { CGEventFlags flag; CGKeyCode key; } modifiers[] = {
        {kCGEventFlagMaskShift, kVK_Shift}, {kCGEventFlagMaskControl, kVK_Control},
        {kCGEventFlagMaskAlternate, kVK_Option}, {kCGEventFlagMaskCommand, kVK_Command},
        {kCGEventFlagMaskSecondaryFn, kVK_Function}
    };
    const CGEventFlags allowed = kCGEventFlagMaskShift | kCGEventFlagMaskControl |
        kCGEventFlagMaskAlternate | kCGEventFlagMaskCommand | kCGEventFlagMaskSecondaryFn;
    if (!CGPreflightPostEventAccess() ||
        CGEventSourceKeyState(kCGEventSourceStateHIDSystemState, key)) return NO;
    flags &= allowed;
    CGEventFlags physical = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState) & allowed;
    CGEventFlags simulated = flags & ~physical;
    CGEventFlags state = physical;
    NSMutableArray *events = [NSMutableArray new];
    BOOL (^appendEvent)(CGKeyCode, bool, CGEventType, CGEventFlags) =
        ^BOOL(CGKeyCode code, bool down, CGEventType type, CGEventFlags eventFlags) {
            CGEventRef event = CGEventCreateKeyboardEvent(NULL, code, down);
            if (!event) return NO;
            CGEventSetType(event, type);
            CGEventSetFlags(event, eventFlags);
            [events addObject:CFBridgingRelease(event)];
            return YES;
        };
    BOOL ready = YES;
    NSUInteger count = sizeof(modifiers) / sizeof(modifiers[0]);
    for (NSUInteger i = 0; i < count && ready; i++) {
        if (!(simulated & modifiers[i].flag)) continue;
        state |= modifiers[i].flag;
        ready = appendEvent(modifiers[i].key, true, kCGEventFlagsChanged, state);
    }
    ready = ready && appendEvent(key, true, kCGEventKeyDown, flags) &&
        appendEvent(key, false, kCGEventKeyUp, flags);
    for (NSUInteger i = count; i > 0 && ready; i--) {
        if (!(simulated & modifiers[i - 1].flag)) continue;
        state &= ~modifiers[i - 1].flag;
        ready = appendEvent(modifiers[i - 1].key, false, kCGEventFlagsChanged, state);
    }
    if (ready) {
        for (id event in events) CGEventPost(kCGHIDEventTap, (__bridge CGEventRef)event);
    }
    return ready;
}

static NSAppleEventDescriptor *PowerDialogEvent(TLCornerAction action) {
    // Only request the loginwindow confirmation dialog, even if delivery fails.
    AEEventID eventID;
    switch (action) {
        case TLCornerActionRestart: eventID = kAEShowRestartDialog; break;
        case TLCornerActionShutDown: eventID = kAEShowShutdownDialog; break;
        default: return nil;
    }
    ProcessSerialNumber system = {0, kSystemProcess};
    NSAppleEventDescriptor *target = [NSAppleEventDescriptor descriptorWithDescriptorType:typeProcessSerialNumber
        bytes:&system length:sizeof(system)];
    return [NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass eventID:eventID
        targetDescriptor:target returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
}

- (void)activateSystemAction:(TLCornerAction)action {
    if (action == TLCornerActionRestart || action == TLCornerActionShutDown) {
        NSError *error = nil;
        NSAppleEventDescriptor *event = PowerDialogEvent(action);
        [event sendEventWithOptions:NSAppleEventSendNoReply timeout:kAEDefaultTimeout error:&error];
        if (!event || error) [self reportSystemActionFailure];
        return;
    }
    if (action == TLCornerActionSpotlight) {
        [self openSpotlight];
        return;
    }
    if (action == TLCornerActionShowDesktop) {
        // Send Dock's Show Desktop command without launching an app or changing focus.
        CGError (*sendDockNotification)(CFStringRef, int) = dlsym(RTLD_DEFAULT, "CoreDockSendNotification");
        if (!sendDockNotification || sendDockNotification(CFSTR("com.apple.showdesktop.awake"), 0) != kCGErrorSuccess) {
            [self reportSystemActionFailure];
        }
        return;
    }
    if (action == TLCornerActionMissionControl) {
        NSURL *url = [NSURL fileURLWithPath:@"/System/Applications/Mission Control.app"];
        if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
            [self reportSystemActionFailure];
            return;
        }
        NSWorkspaceOpenConfiguration *configuration = NSWorkspaceOpenConfiguration.configuration;
        configuration.createsNewApplicationInstance = YES;
        __weak AppDelegate *weakSelf = self;
        [NSWorkspace.sharedWorkspace openApplicationAtURL:url configuration:configuration
            completionHandler:^(NSRunningApplication *application, NSError *error) {
                if (!application || error) dispatch_async(dispatch_get_main_queue(), ^{
                    [weakSelf reportSystemActionFailure];
                });
            }];
        return;
    }

    BOOL sent = NO;
    switch (action) {
        case TLCornerActionQuickNote:
            if ([NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.Notes"])
                sent = [self postSystemShortcut:kVK_ANSI_Q flags:kCGEventFlagMaskSecondaryFn];
            break;
        case TLCornerActionNotificationCenter: sent = [self postSystemShortcut:kVK_ANSI_N flags:kCGEventFlagMaskSecondaryFn]; break;
        case TLCornerActionControlCenter: sent = [self postSystemShortcut:kVK_ANSI_C flags:kCGEventFlagMaskSecondaryFn]; break;
        default: break;
    }
    if (!sent) [self reportSystemActionFailure];
}

- (void)cancelPendingSingleTap {
    [_singleTapTimer invalidate];
    _singleTapTimer = nil;
    _firstTapReleasedAt = 0;
}

- (void)cancelCornerHold {
    [_cornerHoldTimer invalidate];
    _cornerHoldTimer = nil;
}

- (void)cancelCornerRecognition {
    [self cancelPendingSingleTap];
    [self cancelCornerHold];
    _tapRegion = 0;
}

- (BOOL)canActivateCorner {
    return [self gesturesAllowed] && !_screenshotTask &&
        [self optionRequirementMet] && ![self typingRecently] &&
        !CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft) &&
        !CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonRight);
}

- (void)confirmPendingSingleTap {
    NSInteger region = _firstTapRegion;
    BOOL pending = _singleTapTimer && NSProcessInfo.processInfo.systemUptime - _firstTapReleasedAt
        < MaximumDoubleTapGap + 0.15;
    [self cancelPendingSingleTap];
    if (pending && [self canActivateCorner]) [self activateRegion:region gesture:TLCornerGestureSingleTap];
}

- (void)confirmCornerHold {
    [self cancelCornerHold];
    if (!_tapContactDown || _tapRegion < 1 || _tapRegion > 4 || ![self canActivateCorner] ||
        NSProcessInfo.processInfo.systemUptime - _gestureSampleTime >= CursorContactTimeout) return;
    NSInteger region = _tapRegion;
    [self rejectContactUntilLift];
    [self activateRegion:region gesture:TLCornerGestureHold];
}

- (void)trackTapCount:(NSUInteger)count finger:(int)finger x:(float)x y:(float)y at:(NSTimeInterval)time {
    if (!count) {
        if (!_tapContactDown) return;
        _tapContactDown = NO;
        [self cancelCornerHold];
        NSInteger region = _tapRegion;
        _tapRegion = 0;
        if (!region || time - _tapDownAt > MaximumCornerTapDuration ||
            NSProcessInfo.processInfo.systemUptime - time >= 0.15) return;

        if (_secondTap) {
            [self activateRegion:region gesture:TLCornerGestureDoubleTap];
            return;
        }

        BOOL hasSingle = region < 5 &&
            _cornerActions[region - 1][TLCornerGestureSingleTap] != TLCornerActionNone;
        BOOL hasDouble = region >= 5 ||
            _cornerActions[region - 1][TLCornerGestureDoubleTap] != TLCornerActionNone;
        if (!hasDouble) {
            if (hasSingle) [self activateRegion:region gesture:TLCornerGestureSingleTap];
            return;
        }

        _firstTapRegion = region;
        _firstTapOrigin = _tapOrigin;
        _firstTapReleasedAt = time;
        if (hasSingle) {
            __weak AppDelegate *weakSelf = self;
            NSTimeInterval remaining = fmax(0, time + MaximumDoubleTapGap - NSProcessInfo.processInfo.systemUptime);
            _singleTapTimer = [NSTimer timerWithTimeInterval:remaining repeats:NO block:^(NSTimer *timer __unused) {
                [weakSelf confirmPendingSingleTap];
            }];
            [NSRunLoop.mainRunLoop addTimer:_singleTapTimer forMode:NSRunLoopCommonModes];
        }
        return;
    }

    if (!_tapContactDown) {
        [self cancelDisplaySleep];
        _tapContactDown = YES;
        _tapFinger = finger;
        _tapRegion = [self tapRegionAtX:x y:y];
        NSTimeInterval gap = time - _firstTapReleasedAt;
        _secondTap = _tapRegion && _tapRegion == _firstTapRegion && _firstTapReleasedAt > 0 &&
            gap >= 0.025 && gap <= MaximumDoubleTapGap &&
            fabs(x - _firstTapOrigin.x) <= 2 * _leftBand && fabs(y - _firstTapOrigin.y) <= 2 * _topBand;
        if (_secondTap) [self cancelPendingSingleTap];
        else [self confirmPendingSingleTap];
        _tapDownAt = time;
        _tapOrigin = CGPointMake(x, y);
        if (_tapRegion >= 1 && _tapRegion <= 4 &&
            _cornerActions[_tapRegion - 1][TLCornerGestureHold] != TLCornerActionNone) {
            __weak AppDelegate *weakSelf = self;
            NSTimeInterval duration = _holdDurations[_tapRegion - 1];
            NSTimeInterval remaining = fmax(0, time + duration - NSProcessInfo.processInfo.systemUptime);
            _cornerHoldTimer = [NSTimer timerWithTimeInterval:remaining repeats:NO block:^(NSTimer *timer __unused) {
                [weakSelf confirmCornerHold];
            }];
            [NSRunLoop.mainRunLoop addTimer:_cornerHoldTimer forMode:NSRunLoopCommonModes];
        }
    } else {
        float dx = fabs(x - _tapOrigin.x) / _leftBand;
        float dy = fabs(y - _tapOrigin.y) / _topBand;
        if (finger != _tapFinger ||
            (_tapRegion >= 1 && _tapRegion <= 4 && [self cornerAtX:x y:y] != _tapRegion - 1) ||
            fmaxf(dx, dy) > 0.20f) {
            _tapRegion = 0;
            [self cancelCornerHold];
        } else if (_cornerHoldTimer && fmaxf(dx, dy) > 0.10f) {
            [self cancelCornerHold];
        }
    }
}

- (BOOL)fineAdjustmentRequested {
    CGEventFlags flags = CGEventSourceFlagsState(kCGEventSourceStateCombinedSessionState);
    return (flags & kCGEventFlagMaskCommand) != 0;
}

- (BOOL)typingRecently {
    CFTimeInterval down = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGEventKeyDown);
    CFTimeInterval up = CGEventSourceSecondsSinceLastEventType(kCGEventSourceStateHIDSystemState, kCGEventKeyUp);
    CFTimeInterval elapsed = fmin(down, up);
    return elapsed >= 0 && elapsed < TypingCooldown;
}

- (void)rejectContactUntilLift {
    _mediaSwipeRequest++;
    [self endCursorLock];
    [self cancelDisplaySleep];
    _gesture = Ignored;
    _tapContactDown = YES;
    [self cancelCornerRecognition];
}

- (void)handleCount:(NSUInteger)count finger:(int)finger x:(float)x y:(float)y
              palm:(BOOL)palm receivedAt:(NSTimeInterval)receivedAt {
    _gestureSampleTime = receivedAt;
    if ((count || _tapContactDown) && (![self optionRequirementMet] || [self typingRecently])) [self rejectContactUntilLift];
    if (count == 0) {
        [self endCursorLock];
        _gesture = Idle;
        [self trackTapCount:count finger:finger x:x y:y at:receivedAt];
        return;
    }
    if (count != 1 || palm || !isfinite(x) || !isfinite(y)) {
        [self rejectContactUntilLift];
        return;
    }
    if (CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonLeft) ||
        CGEventSourceButtonState(kCGEventSourceStateCombinedSessionState, kCGMouseButtonRight)) {
        [self rejectContactUntilLift];
        return;
    }
    [self trackTapCount:count finger:finger x:x y:y at:receivedAt];
    if (_gesture == Ignored) return;
    CFTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    _lastContact = now;
    if (_gesture == Idle) {
        _mediaSwipeRequest++;
        NSInteger edge = TLZoneContainingPoint(_zones, x, y);
        _candidateEdges = edge >= 0 ? 1u << edge : 0;
        if ([self cornerAtX:x y:y] >= 0) {
            // On the existing corner hitboxes, the swipe axis still separates adjacent gestures.
            _candidateEdges = [self edgesAtX:x y:y tolerance:1];
        }
        for (TLEdge candidate = TLEdgeLeft; candidate <= TLEdgeBottom; candidate++) {
            if (_edgeActions[candidate] == TLEdgeActionNone) _candidateEdges &= ~(1u << candidate);
        }
        if (!_candidateEdges) {
            _gesture = Ignored;
            return;
        }
        _gesture = Candidate;
        _hasInitialCursorPosition = ReadCursorPosition(&_cursorAnchor);
        _finger = finger;
        _startX = x;
        _startY = y;
        return;
    }
    if (_finger != finger) {
        [self rejectContactUntilLift];
        return;
    }
    if (_gesture == MediaSwiped) return;
    if (_gesture == Candidate) {
        _candidateEdges &= [self edgesAtX:x y:y tolerance:1.15f];
        float dx = fabsf(x - _startX);
        float dy = fabsf(y - _startY);
        float horizontalTravel = dx / _leftBand;
        float verticalTravel = dy / _topBand;
        NSUInteger horizontalEdges = _candidateEdges & ((1u << TLEdgeTop) | (1u << TLEdgeBottom));
        NSUInteger verticalEdges = _candidateEdges & ((1u << TLEdgeLeft) | (1u << TLEdgeRight));
        TLEdge horizontalEdge = horizontalEdges & (1u << TLEdgeTop) ? TLEdgeTop : TLEdgeBottom;
        TLEdge verticalEdge = verticalEdges & (1u << TLEdgeLeft) ? TLEdgeLeft : TLEdgeRight;
        BOOL horizontal = horizontalTravel > GestureDirectionRatio * verticalTravel;
        BOOL vertical = verticalTravel > GestureDirectionRatio * horizontalTravel;
        float horizontalThreshold = GestureActivationThreshold(_surface.width);
        float verticalThreshold = GestureActivationThreshold(_surface.height);
        if (!_candidateEdges ||
            (horizontal && !horizontalEdges && dx >= horizontalThreshold) ||
            (vertical && !verticalEdges && dy >= verticalThreshold) ||
            (!horizontal && !vertical && fmaxf(horizontalTravel, verticalTravel) >= GestureDirectionTravel)) {
            [self rejectContactUntilLift];
            return;
        }

        if (horizontal == vertical) return;
        TLEdge edge = horizontal ? horizontalEdge : verticalEdge;
        float threshold = horizontal ? horizontalThreshold : verticalThreshold;
        float travel = horizontal ? x - _startX : y - _startY;
        if (fabsf(travel) < threshold) return;
        GestureTargets action = (GestureTargets)_edgeActions[edge];
        if (action == Media) {
            if (fabsf(travel) < MediaSwipeDistance) return;
            [self cancelCornerRecognition];
            _gesture = MediaSwiped;
            if (now - receivedAt < 0.15) {
                BOOL next = horizontal ? travel < 0 : travel > 0;
                [self performTrackSkipIfPlaying:next ? NX_KEYTYPE_NEXT : NX_KEYTYPE_PREVIOUS receivedAt:receivedAt];
            }
            return;
        }

        if (action == Volume) _outputVolume = [OutputVolume new];
        id<LevelControl> control = [self controlForTarget:action];
        if (!control) {
            [self rejectContactUntilLift];
            return;
        }
        _targets = action;
        _horizontalGesture = horizontal;
        _level = [control level];
        _previousPosition = (horizontal ? _startX : _startY) + copysignf(threshold, travel);
        _lastAppliedPercentage = _lastHapticPercentage = lroundf(_level * 100);
        _gesture = Adjusting;
        _fineAdjustment = [self fineAdjustmentRequested];
        [self cancelCornerRecognition];
        _limitAcknowledged = NO;
        if (![self beginCursorLock]) {
            [self rejectContactUntilLift];
            return;
        }
        [self showGestureLevel:_level target:_targets];
    }

    float position = _horizontalGesture ? x : y;
    float delta = position - _previousPosition;
    _previousPosition = position;
    if (_targets == Volume && ![_outputVolume isCurrentOutput]) {
        [self cancelLimitTick];
        _limitAcknowledged = NO;
        _outputVolume = [OutputVolume new];
        if (!_outputVolume) {
            [self endCursorLock];
            _gesture = Ignored;
            return;
        }
        _level = [_outputVolume level];
        _lastAppliedPercentage = _lastHapticPercentage = lroundf(_level * 100);
        return;
    }
    BOOL fineAdjustment = [self fineAdjustmentRequested];
    if (fineAdjustment != _fineAdjustment) {
        _fineAdjustment = fineAdjustment;
        _level = _lastAppliedPercentage / 100.0f;
    }
    if (delta == 0) return;

    float sensitivity = _fineAdjustment ? FineGestureSensitivity : CoarseGestureSensitivity;
    _level = fminf(1, fmaxf(0, _level + delta * sensitivity));
    float percent = _level * 100;
    NSInteger percentage = lroundf(percent);
    if (!_fineAdjustment) {
        float steps = percent / CoarseGestureStep;
        // Preserve a starting value between marks until the next mark in the direction of travel.
        percentage = CoarseGestureStep * (NSInteger)(delta > 0 ? floorf(steps + 0.00001f)
                                                              : ceilf(steps - 0.00001f));
        percentage = delta > 0 ? MAX(percentage, _lastAppliedPercentage)
                               : MIN(percentage, _lastAppliedPercentage);
    }
    BOOL atLimit = (percentage == 0 && delta < 0) || (percentage == 100 && delta > 0);
    if (percentage > 0 && percentage < 100) _limitAcknowledged = NO;
    if (percentage == _lastAppliedPercentage) {
        if (atLimit) [self tickAtLimit];
        return;
    }
    if ([self applyLevel:percentage / 100.0f target:_targets fromGesture:YES atLimit:atLimit])
        _lastAppliedPercentage = percentage;
}

- (void)showLevel:(float)level title:(NSString *)title symbol:(NSString *)symbol {
    if (!_preferences.indicatorsEnabled) return;
    if (!_levelIndicator) _levelIndicator = [LevelIndicator new];
    NSScreen *screen = _item.button.window.screen ?: NSScreen.mainScreen;
    [_levelIndicator showLevel:level title:title symbol:symbol onScreen:screen];
}

- (void)showGestureLevel:(float)level target:(GestureTargets)target {
    switch (target) {
        case Keyboard:
            [self showLevel:level title:NSLocalizedString(@"Keyboard backlight", nil) symbol:@"keyboard"];
            break;
        case Display:
            [self showLevel:level title:NSLocalizedString(@"Display brightness", nil) symbol:@"sun.max"];
            break;
        case Volume:
            [self showLevel:level title:NSLocalizedString(@"Volume", nil) symbol:level > 0 ? @"speaker.wave.2.fill" : @"speaker.slash.fill"];
            break;
        default:
            break;
    }
}

- (void)performLevelTick {
    if (!_preferences.hapticsEnabled || PlayTrackpadTick(_preferences.hapticLevel)) return;
    [NSHapticFeedbackManager.defaultPerformer performFeedbackPattern:NSHapticFeedbackPatternAlignment
        performanceTime:NSHapticFeedbackPerformanceTimeNow];
}

- (void)cancelLimitTick {
    [_limitTickTimer invalidate];
    _limitTickTimer = nil;
}

- (void)tickAtLimit {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!_preferences.hapticsEnabled || _limitAcknowledged || _limitTickTimer || now - _gestureSampleTime >= MaximumHapticInputAge) return;

    _limitAcknowledged = YES;
    _lastLevelTickTime = now;
    [self performLevelTick];
    __weak AppDelegate *weakSelf = self;
    _limitTickTimer = [NSTimer timerWithTimeInterval:LimitTickSpacing repeats:NO block:^(NSTimer *timer __unused) {
        [weakSelf finishLimitTick];
    }];
    [NSRunLoop.mainRunLoop addTimer:_limitTickTimer forMode:NSRunLoopCommonModes];
}

- (void)finishLimitTick {
    _limitTickTimer = nil;
    if (_gesture != Adjusting) return;
    _lastLevelTickTime = NSProcessInfo.processInfo.systemUptime;
    [self performLevelTick];
}

- (void)tickAtLevel:(float)level target:(GestureTargets)target {
    if (_gesture != Adjusting || _targets != target || !isfinite(level)) return;
    NSInteger current = lroundf(fminf(1, fmaxf(0, level)) * 100);
    if (current == _lastHapticPercentage) return;
    _lastHapticPercentage = current;

    // Feedback belongs to the current movement, so skip ticks that would overlap.
    CFTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (_limitTickTimer || now - _gestureSampleTime >= MaximumHapticInputAge ||
        now - _lastLevelTickTime < LevelTickSpacing)
        return;
    _lastLevelTickTime = now;
    [self performLevelTick];
}

- (id<LevelControl>)controlForTarget:(GestureTargets)target {
    switch (target) {
        case Keyboard: return _backlight;
        case Display: return _displayBacklight;
        case Volume: return _outputVolume;
        default: return nil;
    }
}

- (BOOL)applyLevel:(float)level target:(GestureTargets)target fromGesture:(BOOL)fromGesture atLimit:(BOOL)atLimit {
    id<LevelControl> control = [self controlForTarget:target];
    if (![control setLevel:level]) {
        _preferences.message = NSLocalizedString(@"macOS could not apply this adjustment.", nil);
        return NO;
    }
    if (fromGesture) {
        if (atLimit) {
            _lastHapticPercentage = lroundf(level * 100);
            [self tickAtLimit];
        } else {
            [self tickAtLevel:level target:target];
        }
    }
    [self showGestureLevel:[control level] target:target];
    return YES;
}

- (void)showSettings:(id)sender {
    [TLSettingsWindow showOnPointerDisplay];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)hasVisibleWindows {
    [TLSettingsWindow reopenFromWorkspace];
    return NO;
}

static NSNumber *StatusLevel(id<LevelControl> control) {
    if (!control) return nil;
    float level = [control level];
    return isfinite(level) && level >= 0 && level <= 1 ? @(level) : nil;
}

- (void)refreshStatusPopover {
    OutputVolume *volume = [_outputVolume isCurrentOutput] ? _outputVolume : [OutputVolume new];
    [_statusPopover updateBrightness:StatusLevel(_displayBacklight) volume:StatusLevel(volume)
        keyboard:StatusLevel(_backlight) paused:_gesturesPaused hasAccess:_gestureAccessGranted listening:_listening
        excluded:_excludedApp preview:_preferences.previewActive recording:_preferences.recordingShortcut];
}

- (void)refreshVisibleStatusPopover {
    if (_statusPopover.shown) [self refreshStatusPopover];
}

- (void)toggleStatusPopover:(NSStatusBarButton *)sender {
    if (!_statusPopover.shown) [self refreshStatusPopover];
    [_statusPopover toggleAtButton:sender];
}

- (void)toggleGesturePause {
    _gesturesPaused = !_gesturesPaused;
    if (_gesturesPaused) {
        [self rejectContactUntilLiftIfActive];
        [_levelIndicator dismiss];
    }
    [self refreshVisibleStatusPopover];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [self cancelDisplaySleep];
    SetTrackpadPreviewEnabled(NO);
    StopTrackpad();
    [self endCursorLock];
    [_permissionTimer invalidate];
    [self cancelCornerRecognition];
    if (_screenshotTask.running) [_screenshotTask terminate];
    [self removePointerTap];
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [NSNotificationCenter.defaultCenter removeObserver:self];
}
@end

int main(void) {
    @autoreleasepool {
        TLPrepareApplicationLanguage();
        NSApplication *app = NSApplication.sharedApplication;
        AppDelegate *delegate = [AppDelegate new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
