#import "Hardware.h"
#import "SettingsStore.h"
#import <CoreGraphics/CoreGraphics.h>
#import <AudioToolbox/AudioHardwareService.h>
#import <dlfcn.h>
#import <IOKit/IOKitLib.h>
#import <objc/message.h>

typedef void (*ContactCallback)(CFTypeRef, const void *, size_t, double, size_t);
static CFArrayRef devices;
static CFTypeRef trackpad;
static int (*stopDevice)(CFTypeRef);
static void (*unregisterCallback)(CFTypeRef, ContactCallback);
static TrackpadFrame frameHandler;
static _Atomic(NSUInteger) generation;
static _Atomic(BOOL) previewEnabled;

void SetTrackpadPreviewEnabled(BOOL enabled) {
    previewEnabled = enabled;
}

static NSData *PreviewContacts(const void *contacts, size_t count) {
    // MultitouchSupport supplies a contiguous array of 96-byte contact records.
    TLPreviewContact points[32];
    NSUInteger valid = 0;
    for (size_t index = 0; contacts && index < count && index < 32; index++) {
        const unsigned char *bytes = (const unsigned char *)contacts + index * 96;
        int phase;
        memcpy(&phase, bytes + 20, sizeof(phase));
        if (phase < 3 || phase >= 7) continue;
        TLPreviewContact point;
        memcpy(&point.identifier, bytes + 16, sizeof(point.identifier));
        memcpy(&point.x, bytes + 32, sizeof(point.x));
        memcpy(&point.y, bytes + 36, sizeof(point.y));
        if (!isfinite(point.x) || !isfinite(point.y)) continue;
        point.x = fminf(1, fmaxf(0, point.x));
        point.y = fminf(1, fmaxf(0, point.y));
        points[valid++] = point;
    }
    return [NSData dataWithBytes:points length:valid * sizeof(TLPreviewContact)];
}

static BOOL ContactLooksLikePalm(float size, float majorAxis, float minorAxis) {
    if (!isfinite(size) || !isfinite(majorAxis) || !isfinite(minorAxis)) return NO;
    return size >= 2.2f || (majorAxis >= 22.0f && minorAxis >= 12.0f) ||
        (size >= 1.5f && minorAxis >= 9.0f && majorAxis - minorAxis >= 5.5f);
}

static void ReceiveContacts(CFTypeRef device, const void *contacts, size_t count,
                            double timestamp __unused, size_t frame __unused) {
    NSData *preview = previewEnabled ? PreviewContacts(contacts, count) : nil;
    int identifier = 0;
    int phase = 0;
    float x = 0, y = 0;
    BOOL palm = NO;
    if (count == 1 && contacts) {
        // Read fields in the first contact only, so no device-specific stride is needed.
        const unsigned char *bytes = contacts;
        memcpy(&identifier, bytes + 16, sizeof(identifier));
        memcpy(&phase, bytes + 20, sizeof(phase));
        if (phase < 3 || phase >= 7) count = 0;
        memcpy(&x, bytes + 32, sizeof(x));
        memcpy(&y, bytes + 36, sizeof(y));
        if (count == 1) {
            float size, majorAxis, minorAxis;
            memcpy(&size, bytes + 48, sizeof(size));
            memcpy(&majorAxis, bytes + 60, sizeof(majorAxis));
            memcpy(&minorAxis, bytes + 64, sizeof(minorAxis));
            palm = ContactLooksLikePalm(size, majorAxis, minorAxis);
        }
    }
    NSUInteger token = generation;
    NSTimeInterval receivedAt = NSProcessInfo.processInfo.systemUptime;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (token == generation && trackpad == device && frameHandler)
            frameHandler(count, identifier, x, y, palm, receivedAt, preview);
    });
}

BOOL StartTrackpad(TrackpadFrame handler) {
    static void *library;
    if (trackpad) return YES;
    if (!library)
        library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY);
    if (!library) return NO;

    CFArrayRef (*createList)(void) = dlsym(library, "MTDeviceCreateList");
    bool (*isBuiltIn)(CFTypeRef) = dlsym(library, "MTDeviceIsBuiltIn");
    int (*startDevice)(CFTypeRef, int) = dlsym(library, "MTDeviceStart");
    void (*registerCallback)(CFTypeRef, ContactCallback) = dlsym(library, "MTRegisterContactFrameCallback");
    unregisterCallback = dlsym(library, "MTUnregisterContactFrameCallback");
    stopDevice = dlsym(library, "MTDeviceStop");
    if (!createList || !isBuiltIn || !startDevice || !registerCallback ||
        !unregisterCallback || !stopDevice) return NO;

    devices = createList();
    if (!devices) return NO;
    for (CFIndex index = 0; index < CFArrayGetCount(devices); index++) {
        CFTypeRef candidate = CFArrayGetValueAtIndex(devices, index);
        if (!isBuiltIn(candidate)) continue;
        frameHandler = [handler copy];
        trackpad = candidate;
        generation++;
        registerCallback(trackpad, ReceiveContacts);
        if (startDevice(trackpad, 0) == 0) return YES;
        unregisterCallback(trackpad, ReceiveContacts);
        trackpad = NULL;
    }
    StopTrackpad();
    return NO;
}

void StopTrackpad(void) {
    generation++;
    if (trackpad) {
        unregisterCallback(trackpad, ReceiveContacts);
        stopDevice(trackpad);
        trackpad = NULL;
    }
    frameHandler = nil;
    if (devices) {
        CFRelease(devices);
        devices = NULL;
    }
}

NSSize TrackpadSurfaceSizeMillimeters(void) {
    if (!trackpad) return NSZeroSize;
    void *library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY);
    if (!library) return NSZeroSize;
    int (*dimensions)(CFTypeRef, int *, int *) = dlsym(library, "MTDeviceGetSensorSurfaceDimensions");
    int width = 0, height = 0;
    if (dimensions) dimensions(trackpad, &width, &height);
    dlclose(library);
    if (width < 5000 || width > 30000 || height < 3000 || height > 20000) return NSZeroSize;
    return NSMakeSize(width / 100.0, height / 100.0);
}

static uint64_t BuiltInTrackpadID(void) {
    io_iterator_t services = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault,
        IOServiceMatching("AppleMultitouchTrackpadHIDEventDriver"), &services) != KERN_SUCCESS) return 0;

    uint64_t identifier = 0;
    io_service_t service;
    while (!identifier && (service = IOIteratorNext(services))) {
        CFTypeRef builtIn = IORegistryEntryCreateCFProperty(service, CFSTR("Built-In"), NULL, 0);
        if (builtIn == kCFBooleanTrue) {
            CFTypeRef property = IORegistryEntryCreateCFProperty(service, CFSTR("mt-device-id"), NULL, 0);
            if (property && CFGetTypeID(property) == CFNumberGetTypeID())
                CFNumberGetValue(property, kCFNumberSInt64Type, &identifier);
            if (property) CFRelease(property);
        }
        if (builtIn) CFRelease(builtIn);
        IOObjectRelease(service);
    }
    IOObjectRelease(services);
    return identifier;
}

BOOL PlayTrackpadTick(NSInteger level) {
    static CFTypeRef (*create)(uint64_t);
    static IOReturn (*openActuator)(CFTypeRef, unsigned int);
    static IOReturn (*actuate)(CFTypeRef, int, unsigned int, float, float);
    static IOReturn (*closeActuator)(CFTypeRef);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *library = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY);
        if (!library) return;
        create = dlsym(library, "MTActuatorCreateFromDeviceID");
        openActuator = dlsym(library, "MTActuatorOpen");
        actuate = dlsym(library, "MTActuatorActuate");
        closeActuator = dlsym(library, "MTActuatorClose");
    });
    if (!create || !openActuator || !actuate || !closeActuator) return NO;

    static uint64_t identifier;
    if (!identifier) identifier = BuiltInTrackpadID();
    if (!identifier) return NO;

    CFTypeRef actuator = create(identifier);
    if (!actuator) {
        identifier = 0;
        return NO;
    }
    BOOL played = NO;
    if (openActuator(actuator, 0) == kIOReturnSuccess) {
        enum { weakClick = 1, lightTap = 4 };
        const int waveform = level == 2 ? lightTap : weakClick;
        played = actuate(actuator, waveform, 0, 0, 0) == kIOReturnSuccess;
        closeActuator(actuator);
    }
    CFRelease(actuator);
    return played;
}

void EnableBackgroundCursorControl(void) {
    static dispatch_once_t once;
    static int (*connection)(void);
    static CGError (*setProperty)(int, int, CFStringRef, CFTypeRef);
    dispatch_once(&once, ^{
        void *skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
        if (!skyLight) return;
        connection = dlsym(skyLight, "CGSMainConnectionID");
        if (!connection) connection = dlsym(skyLight, "_CGSDefaultConnection");
        setProperty = dlsym(skyLight, "CGSSetConnectionProperty");
    });
    if (!connection || !setProperty) return;
    int connectionID = connection();
    setProperty(connectionID, connectionID, CFSTR("SetsCursorInBackground"), kCFBooleanTrue);
}

BOOL LockMacScreen(void) {
    static void (*lockScreen)(void);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/A/login", RTLD_LAZY);
        if (login) lockScreen = dlsym(login, "SACLockScreenImmediate");
    });
    if (!lockScreen) return NO;
    lockScreen();
    return YES;
}

@implementation KeyboardBacklight {
    id _client;
    uint64_t _keyboard;
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    static void *library;
    if (!library)
        library = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY);
    if (!library) return nil;

    _client = [NSClassFromString(@"KeyboardBrightnessClient") new];
    SEL copyIDs = NSSelectorFromString(@"copyKeyboardBacklightIDs");
    if (![_client respondsToSelector:copyIDs] ||
        ![_client respondsToSelector:NSSelectorFromString(@"brightnessForKeyboard:")] ||
        ![_client respondsToSelector:NSSelectorFromString(@"setBrightness:forKeyboard:")]) return nil;

    void *result = ((void *(*)(id, SEL))objc_msgSend)(_client, copyIDs);
    NSArray<NSNumber *> *ids = (__bridge_transfer NSArray *)result;
    if (!ids.count) return nil;
    _keyboard = ids.firstObject.unsignedLongLongValue;
    SEL isBuiltIn = NSSelectorFromString(@"isKeyboardBuiltIn:");
    if ([_client respondsToSelector:isBuiltIn]) {
        for (NSNumber *number in ids) {
            if (((BOOL (*)(id, SEL, uint64_t))objc_msgSend)(_client, isBuiltIn, number.unsignedLongLongValue)) {
                _keyboard = number.unsignedLongLongValue;
                break;
            }
        }
    }
    return self;
}

- (float)level {
    return ((float (*)(id, SEL, uint64_t))objc_msgSend)(
        _client, NSSelectorFromString(@"brightnessForKeyboard:"), _keyboard);
}

- (BOOL)setLevel:(float)level {
    return ((BOOL (*)(id, SEL, float, uint64_t))objc_msgSend)(
        _client, NSSelectorFromString(@"setBrightness:forKeyboard:"), level, _keyboard);
}
@end

@implementation DisplayBacklight {
    CGDirectDisplayID _display;
    int (*_getBrightness)(CGDirectDisplayID, float *);
    int (*_setBrightness)(CGDirectDisplayID, float);
}

- (instancetype)init {
    self = [super init];
    if (!self) return nil;
    static void *library;
    if (!library)
        library = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY);
    if (!library) return nil;

    _getBrightness = dlsym(library, "DisplayServicesGetBrightness");
    _setBrightness = dlsym(library, "DisplayServicesSetBrightness");
    if (!_getBrightness || !_setBrightness) return nil;

    CGDirectDisplayID displays[32];
    uint32_t count = 0;
    if (CGGetActiveDisplayList(32, displays, &count) != kCGErrorSuccess) return nil;
    for (uint32_t index = 0; index < count; index++) {
        float level;
        if (CGDisplayIsBuiltin(displays[index]) && _getBrightness(displays[index], &level) == 0) {
            _display = displays[index];
            return self;
        }
    }
    return nil;
}

- (float)level {
    float level = 0;
    _getBrightness(_display, &level);
    return level;
}

- (BOOL)setLevel:(float)level {
    return _setBrightness(_display, level) == 0;
}
@end

static AudioDeviceID DefaultOutput(void) {
    AudioObjectPropertyAddress property = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    AudioDeviceID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &property, 0, NULL, &size, &device) != noErr)
        return kAudioObjectUnknown;
    return device;
}

static BOOL IsMediaApplication(NSString *identifier) {
    static NSArray<NSString *> *identifiers;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        identifiers = @[@"com.apple.Music", @"com.apple.podcasts", @"com.apple.TV",
            @"com.apple.QuickTimePlayerX", @"com.spotify.client", @"org.videolan.vlc", @"com.colliderli.iina",
            @"com.apple.Safari", @"com.apple.WebKit.GPU", @"com.google.Chrome",
            @"org.mozilla.firefox", @"com.microsoft.edgemac", @"com.brave.Browser", @"com.operasoftware.Opera"];
    });
    for (NSString *mediaID in identifiers) {
        if ([identifier caseInsensitiveCompare:mediaID] == NSOrderedSame) return YES;
        if ([identifier length] > mediaID.length && [identifier characterAtIndex:mediaID.length] == '.' &&
            [identifier compare:mediaID options:NSCaseInsensitiveSearch range:NSMakeRange(0, mediaID.length)] == NSOrderedSame)
            return YES;
    }
    return NO;
}

BOOL MediaApplicationHasRunningAudio(void) {
    if (@available(macOS 14.2, *)) {
        AudioObjectPropertyAddress list = {
            kAudioHardwarePropertyProcessObjectList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain,
        };
        UInt32 size = 0;
        if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &list, 0, NULL, &size) != noErr || !size)
            return NO;
        NSMutableData *data = [NSMutableData dataWithLength:size];
        AudioObjectID *processes = data.mutableBytes;
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &list, 0, NULL, &size, processes) != noErr)
            return NO;

        AudioObjectPropertyAddress output = {
            kAudioProcessPropertyIsRunningOutput, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain,
        };
        AudioObjectPropertyAddress bundle = {
            kAudioProcessPropertyBundleID, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain,
        };
        for (NSUInteger i = 0; i < size / sizeof(AudioObjectID); i++) {
            UInt32 running = 0;
            UInt32 propertySize = sizeof(running);
            if (AudioObjectGetPropertyData(processes[i], &output, 0, NULL, &propertySize, &running) != noErr || !running)
                continue;
            CFStringRef identifier = NULL;
            propertySize = sizeof(identifier);
            OSStatus status = AudioObjectGetPropertyData(processes[i], &bundle, 0, NULL, &propertySize, &identifier);
            NSString *bundleID = CFBridgingRelease(identifier);
            if (status == noErr && bundleID.length && IsMediaApplication(bundleID)) return YES;
        }
    }
    return NO;
}

static const AudioObjectPropertyAddress OutputMuteProperty = {
    kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain,
};

@implementation OutputVolume {
    AudioDeviceID _device;
    AudioObjectPropertyAddress _volumeProperty;
    float _levelBeforeSoftwareMute;
}

- (instancetype)init {
    return [self initAllowingMuteOnly:NO];
}

- (instancetype)initForMute {
    return [self initAllowingMuteOnly:YES];
}

- (instancetype)initAllowingMuteOnly:(BOOL)allowMuteOnly {
    self = [super init];
    if (!self) return nil;
    _device = DefaultOutput();
    if (_device == kAudioObjectUnknown) return nil;

    AudioObjectPropertySelector selectors[] = {
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        kAudioDevicePropertyVolumeScalar,
    };
    for (NSUInteger index = 0; index < sizeof(selectors) / sizeof(selectors[0]); index++) {
        AudioObjectPropertyAddress property = {
            selectors[index], kAudioDevicePropertyScopeOutput, kAudioObjectPropertyElementMain,
        };
        Boolean writable = false;
        float level = 0;
        UInt32 size = sizeof(level);
        if (AudioObjectIsPropertySettable(_device, &property, &writable) == noErr && writable &&
            AudioObjectGetPropertyData(_device, &property, 0, NULL, &size, &level) == noErr) {
            _volumeProperty = property;
            return self;
        }
    }
    Boolean writable = false;
    return allowMuteOnly && AudioObjectIsPropertySettable(_device, &OutputMuteProperty, &writable) == noErr &&
        writable ? self : nil;
}

- (BOOL)isCurrentOutput {
    return _device == DefaultOutput();
}

- (BOOL)isMuted {
    UInt32 muted = 0;
    UInt32 size = sizeof(muted);
    return AudioObjectHasProperty(_device, &OutputMuteProperty) &&
        AudioObjectGetPropertyData(_device, &OutputMuteProperty, 0, NULL, &size, &muted) == noErr && muted;
}

- (BOOL)toggleMute {
    if (![self isCurrentOutput]) return NO;
    if (_levelBeforeSoftwareMute > 0 && self.level == 0) {
        if (![self setLevel:_levelBeforeSoftwareMute]) return NO;
        _levelBeforeSoftwareMute = 0;
        return YES;
    }
    _levelBeforeSoftwareMute = 0;

    UInt32 muted = 0;
    UInt32 size = sizeof(muted);
    if (AudioObjectGetPropertyData(_device, &OutputMuteProperty, 0, NULL, &size, &muted) == noErr) {
        UInt32 newMute = !muted;
        if (AudioObjectSetPropertyData(_device, &OutputMuteProperty, 0, NULL, sizeof(newMute), &newMute) == noErr)
            return YES;
        if (muted) return NO;
    }

    // Some outputs have a writable volume but no writable mute control.
    if (!_volumeProperty.mSelector) return NO;
    float level;
    size = sizeof(level);
    if (AudioObjectGetPropertyData(_device, &_volumeProperty, 0, NULL, &size, &level) != noErr ||
        !isfinite(level) || level < 0 || level > 1) return NO;
    if (level == 0) return YES;
    if (![self setLevel:0]) return NO;
    _levelBeforeSoftwareMute = level;
    return YES;
}

- (BOOL)getLevel:(float *)level {
    if (![self isCurrentOutput]) return NO;
    if ([self isMuted]) {
        *level = 0;
        return YES;
    }
    if (!_volumeProperty.mSelector) return NO;
    UInt32 size = sizeof(*level);
    return AudioObjectGetPropertyData(_device, &_volumeProperty, 0, NULL, &size, level) == noErr &&
        isfinite(*level) && *level >= 0 && *level <= 1;
}

- (float)level {
    float level = 0;
    return [self getLevel:&level] ? level : 0;
}

- (BOOL)setLevel:(float)level {
    if (![self isCurrentOutput]) return NO;
    if (AudioObjectSetPropertyData(_device, &_volumeProperty, 0, NULL, sizeof(level), &level) != noErr)
        return NO;
    if (level > 0 && [self isMuted]) {
        UInt32 muted = 0;
        if (AudioObjectSetPropertyData(_device, &OutputMuteProperty, 0, NULL, sizeof(muted), &muted) != noErr)
            return NO;
    }
    return YES;
}
@end
