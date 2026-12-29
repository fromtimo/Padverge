#import "LevelIndicator.h"
#import <CoreImage/CoreImage.h>
#import <QuartzCore/QuartzCore.h>

static const CGFloat DigitHeight = 27;
static const CGFloat DigitWidth = 14.5;
static const CGFloat DigitPitch = 28;

@interface LevelDigitReel : NSObject
@property (nonatomic, readonly) CALayer *viewport;
- (instancetype)initWithX:(CGFloat)x;
- (void)updateTextStyle:(NSDictionary *)attributes scale:(CGFloat)scale;
- (void)showDigit:(NSInteger)digit direction:(NSInteger)direction duration:(CFTimeInterval)duration;
@end

@implementation LevelDigitReel {
    CALayer *_strip;
    NSArray<CATextLayer *> *_cells;
    NSInteger _digit;
    CGFloat _target;
}

- (instancetype)initWithX:(CGFloat)x {
    self = [super init];
    if (!self) return nil;
    _digit = -1;

    _viewport = [CALayer layer];
    _viewport.frame = CGRectMake(x, 0, DigitWidth, DigitHeight);
    _viewport.masksToBounds = YES;
    _viewport.opacity = 0;

    CAGradientLayer *edges = [CAGradientLayer layer];
    edges.frame = _viewport.bounds;
    edges.startPoint = CGPointMake(0.5, 0);
    edges.endPoint = CGPointMake(0.5, 1);
    edges.colors = @[(__bridge id)NSColor.clearColor.CGColor, (__bridge id)NSColor.blackColor.CGColor,
                     (__bridge id)NSColor.blackColor.CGColor, (__bridge id)NSColor.clearColor.CGColor];
    edges.locations = @[@0, @0.12, @0.88, @1];
    _viewport.mask = edges;

    CIFilter *blur = [CIFilter filterWithName:@"CIMotionBlur"];
    blur.name = @"reelBlur";
    [blur setValue:@(M_PI_2) forKey:kCIInputAngleKey];
    [blur setValue:@0 forKey:kCIInputRadiusKey];
    _viewport.filters = @[blur];

    _strip = [CALayer layer];
    _strip.anchorPoint = CGPointZero;
    _strip.position = CGPointZero;
    [_viewport addSublayer:_strip];
    NSMutableArray<CATextLayer *> *cells = [NSMutableArray arrayWithCapacity:30];
    for (NSInteger index = 0; index < 30; index++) {
        CATextLayer *cell = [CATextLayer layer];
        cell.frame = CGRectMake(0, -index * DigitPitch, DigitWidth, DigitHeight);
        cell.alignmentMode = kCAAlignmentCenter;
        [_strip addSublayer:cell];
        [cells addObject:cell];
    }
    _cells = cells;
    return self;
}

- (void)updateTextStyle:(NSDictionary *)attributes scale:(CGFloat)scale {
    for (NSUInteger index = 0; index < _cells.count; index++) {
        CATextLayer *cell = _cells[index];
        cell.contentsScale = scale;
        cell.string = [[NSAttributedString alloc] initWithString:
            [NSString stringWithFormat:@"%lu", (unsigned long)(index % 10)] attributes:attributes];
    }
}

- (void)rollFrom:(CGFloat)current to:(CGFloat)next duration:(CFTimeInterval)duration {
    _target = next;
    _strip.transform = CATransform3DMakeTranslation(0, next * DigitPitch, 0);
    CABasicAnimation *roll = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
    roll.fromValue = @(current * DigitPitch);
    roll.toValue = @(next * DigitPitch);
    roll.duration = duration;
    roll.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.18 :0.66 :0.28 :1];
    [_strip addAnimation:roll forKey:@"roll"];

    const CGFloat peakRadius = 2.5;
    NSString *radiusKey = @"filters.reelBlur.inputRadius";
    NSNumber *currentRadius = [_viewport.presentationLayer valueForKeyPath:radiusKey] ?: @0;
    CAKeyframeAnimation *motionBlur = [CAKeyframeAnimation animationWithKeyPath:radiusKey];
    motionBlur.values = @[currentRadius, @(peakRadius), @(peakRadius * 0.45), @0];
    motionBlur.keyTimes = @[@0, @0.13, @0.45, @1];
    motionBlur.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
    ];
    motionBlur.duration = duration;
    [_viewport addAnimation:motionBlur forKey:@"motionBlur"];
}

- (void)fadeFrom:(float)current to:(float)next duration:(CFTimeInterval)duration {
    _viewport.opacity = next;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(current);
    fade.toValue = @(next);
    fade.duration = duration;
    fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_viewport addAnimation:fade forKey:@"leadingDigit"];
}

- (void)showDigit:(NSInteger)digit direction:(NSInteger)direction duration:(CFTimeInterval)duration {
    if (!duration) {
        [_strip removeAnimationForKey:@"roll"];
        [_viewport removeAnimationForKey:@"motionBlur"];
        [_viewport removeAnimationForKey:@"leadingDigit"];
        _viewport.opacity = digit < 0 ? 0 : 1;
        if (digit >= 0) {
            _target = digit + 10;
            _strip.transform = CATransform3DMakeTranslation(0, _target * DigitPitch, 0);
        }
        _digit = digit;
        return;
    }
    if (digit == _digit) return;

    CALayer *visibleStrip = _strip.presentationLayer;
    CALayer *visibleViewport = _viewport.presentationLayer;
    CGFloat current = visibleStrip ? visibleStrip.transform.m42 / DigitPitch : _target;
    float opacity = visibleViewport ? visibleViewport.opacity : _viewport.opacity;
    if (digit < 0) {
        [self rollFrom:current to:_target + direction * 0.48 duration:duration];
        [self fadeFrom:opacity to:0 duration:duration];
    } else if (_digit < 0) {
        CGFloat next = digit + 10;
        CGFloat start = opacity > 0.02 ? current + 10 * round((next - current) / 10)
                                      : next - direction * 0.48;
        [self rollFrom:start to:next duration:duration];
        [self fadeFrom:opacity to:1 duration:duration];
    } else {
        NSInteger delta = digit - _digit;
        if (direction > 0 && delta < 0) delta += 10;
        if (direction < 0 && delta > 0) delta -= 10;
        CGFloat next = _target + delta;

        // Rebase identical copies of the reel instead of restarting at a digit boundary.
        CGFloat shift = floor(current / 10) * 10 - 10;
        current -= shift;
        next -= shift;
        if (next - current > 6) next -= 10;
        if (current - next > 6) next += 10;
        [self rollFrom:current to:next duration:duration];
    }
    _digit = digit;
}

@end

@interface LevelPercentageView : NSView
@property (nonatomic, copy) NSString *stringValue;
@property (nonatomic, weak) NSImageView *icon;
- (void)updateTextStyle;
- (void)showPercentage:(NSInteger)percentage animated:(BOOL)animated;
@end

@implementation LevelPercentageView {
    NSArray<LevelDigitReel *> *_reels;
    CATextLayer *_suffix;
    NSColor *_textColor;
    CGFloat _textScale;
    NSInteger _value;
    CFTimeInterval _lastUpdate;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.wantsLayer = YES;
    self.layerUsesCoreImageFilters = YES;
    _value = -1;

    NSMutableArray<LevelDigitReel *> *reels = [NSMutableArray arrayWithCapacity:3];
    for (NSInteger index = 0; index < 3; index++) {
        LevelDigitReel *reel = [[LevelDigitReel alloc] initWithX:2 + DigitWidth * index];
        [self.layer addSublayer:reel.viewport];
        [reels addObject:reel];
    }
    _reels = reels;
    _suffix = [CATextLayer layer];
    _suffix.frame = CGRectMake(46.5, 0, 18, DigitHeight);
    _suffix.alignmentMode = kCAAlignmentCenter;
    [self.layer addSublayer:_suffix];
    [self updateTextStyle];
    return self;
}

- (void)updateTextStyle {
    NSAppearance *appearance = self.window.contentView.effectiveAppearance ?: self.effectiveAppearance;
    NSAppearanceName name = [appearance bestMatchFromAppearancesWithNames:@[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    NSColor *foreground = [name isEqualToString:NSAppearanceNameDarkAqua]
        ? NSColor.whiteColor : [NSColor colorWithWhite:0.10 alpha:1];
    if (![self.icon.contentTintColor isEqual:foreground]) self.icon.contentTintColor = foreground;

    CGFloat scale = self.window ? self.window.backingScaleFactor : 2;
    if ([_textColor isEqual:foreground] && _textScale == scale) return;
    _textColor = foreground;
    _textScale = scale;
    NSDictionary *attributes = @{
        NSFontAttributeName: [NSFont monospacedDigitSystemFontOfSize:22 weight:NSFontWeightMedium],
        NSForegroundColorAttributeName: foreground,
    };
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (LevelDigitReel *reel in _reels) [reel updateTextStyle:attributes scale:scale];
    _suffix.contentsScale = scale;
    _suffix.string = [[NSAttributedString alloc] initWithString:@"%" attributes:attributes];
    [CATransaction commit];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self updateTextStyle];
}

- (void)viewDidChangeBackingProperties {
    [super viewDidChangeBackingProperties];
    [self updateTextStyle];
}

- (void)showPercentage:(NSInteger)percentage animated:(BOOL)animated {
    if (percentage == _value) return;
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval interval = now - _lastUpdate;
    BOOL roll = animated && _value >= 0 && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
    CFTimeInterval duration = roll ? fmin(0.28, fmax(0.115, 0.105 + interval * 0.98)) : 0;
    NSInteger direction = percentage > _value ? 1 : -1;
    _value = percentage;
    _lastUpdate = now;
    self.stringValue = [NSString stringWithFormat:@"%ld%%", (long)percentage];
    [self setAccessibilityLabel:self.stringValue];

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_reels[0] showDigit:percentage >= 100 ? 1 : -1 direction:direction duration:duration];
    [_reels[1] showDigit:percentage >= 10 ? percentage / 10 % 10 : -1 direction:direction duration:duration];
    [_reels[2] showDigit:percentage % 10 direction:direction duration:duration];
    [CATransaction commit];
}

@end

@interface LevelIndicatorContentView : NSView
@property (nonatomic, weak) LevelPercentageView *percentage;
@end

@implementation LevelIndicatorContentView
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self.percentage updateTextStyle];
}
@end

@implementation LevelIndicator {
    NSPanel *_panel;
    NSImageView *_icon;
    LevelPercentageView *_percentage;
    NSString *_symbol;
    NSInteger _shownPercentage;
    NSTimer *_hideTimer;
    NSUInteger _presentation;
    BOOL _fadingOut;
}

- (void)createPanel {
    NSRect bounds = NSMakeRect(0, 0, 126, 54);
    _panel = [[NSPanel alloc] initWithContentRect:bounds
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:YES];
    _panel.opaque = NO;
    _panel.backgroundColor = NSColor.clearColor;
    _panel.hasShadow = NO;
    _panel.level = NSStatusWindowLevel;
    _panel.ignoresMouseEvents = YES;
    _panel.hidesOnDeactivate = NO;
    _panel.animationBehavior = NSWindowAnimationBehaviorNone;
    _panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces |
        NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorTransient;

    LevelIndicatorContentView *root = [[LevelIndicatorContentView alloc] initWithFrame:bounds];
    _panel.contentView = root;

    NSRect islandBounds = NSInsetRect(bounds, 3, 4);
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0,
        NSWidth(islandBounds), NSHeight(islandBounds))];
    if (@available(macOS 26.0, *)) {
        NSGlassEffectView *glass = [[NSGlassEffectView alloc] initWithFrame:islandBounds];
        glass.cornerRadius = 13;
        glass.style = NSGlassEffectViewStyleRegular;
        glass.contentView = content;
        [root addSubview:glass];
        content.translatesAutoresizingMaskIntoConstraints = NO;
        [NSLayoutConstraint activateConstraints:@[
            [content.leadingAnchor constraintEqualToAnchor:glass.leadingAnchor],
            [content.trailingAnchor constraintEqualToAnchor:glass.trailingAnchor],
            [content.topAnchor constraintEqualToAnchor:glass.topAnchor],
            [content.bottomAnchor constraintEqualToAnchor:glass.bottomAnchor],
        ]];
    } else {
        NSVisualEffectView *material = [[NSVisualEffectView alloc] initWithFrame:islandBounds];
        material.material = NSVisualEffectMaterialHUDWindow;
        material.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        material.state = NSVisualEffectStateActive;
        material.wantsLayer = YES;
        material.layer.cornerRadius = 13;
        material.layer.masksToBounds = YES;
        [material addSubview:content];
        [root addSubview:material];
    }

    NSView *iconSlot = [NSView new];
    _icon = [[NSImageView alloc] initWithFrame:NSMakeRect(0, 0, 26, 26)];
    [iconSlot addSubview:_icon];
    _icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:20 weight:NSFontWeightMedium];
    _icon.imageAlignment = NSImageAlignCenter;
    _icon.imageScaling = NSImageScaleProportionallyDown;

    _percentage = [[LevelPercentageView alloc] initWithFrame:NSMakeRect(0, 0, 66, 27)];
    _percentage.icon = _icon;
    root.percentage = _percentage;
    [_percentage setAccessibilityElement:YES];
    _shownPercentage = -1;

    NSStackView *row = [NSStackView stackViewWithViews:@[iconSlot, _percentage]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 8;
    row.translatesAutoresizingMaskIntoConstraints = NO;
    [content addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [row.centerYAnchor constraintEqualToAnchor:content.centerYAnchor],
        [iconSlot.widthAnchor constraintEqualToConstant:26],
        [iconSlot.heightAnchor constraintEqualToConstant:26],
        [_percentage.widthAnchor constraintEqualToConstant:66],
        [_percentage.heightAnchor constraintEqualToConstant:27],
    ]];
}

- (void)showLevel:(float)level title:(NSString *)title symbol:(NSString *)symbol
         onScreen:(NSScreen *)screen {
    if (!screen || !isfinite(level)) return;
    if (!_panel) [self createPanel];
    [_percentage updateTextStyle];
    if (![_symbol isEqualToString:symbol]) {
        _symbol = [symbol copy];
        _icon.image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:title];
    }

    NSInteger percentage = lroundf(fminf(1, fmaxf(0, level)) * 100);
    if (percentage != _shownPercentage) {
        _shownPercentage = percentage;
        [_percentage showPercentage:percentage animated:_panel.visible];
    }

    NSRect screenFrame = screen.frame;
    NSPoint origin = NSMakePoint(round(NSMidX(screenFrame) - NSWidth(_panel.frame) / 2),
                                 round(NSMidY(screenFrame) - NSHeight(_panel.frame) / 2));
    if (!NSEqualPoints(origin, _panel.frame.origin)) [_panel setFrameOrigin:origin];
    if (_fadingOut) {
        ++_presentation;
        _fadingOut = NO;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
            context.duration = 0;
            self->_panel.animator.alphaValue = 1;
        }];
    }
    if (!_panel.visible) {
        _panel.alphaValue = 1;
        [_panel orderFrontRegardless];
    }

    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:0.85];
    if (_hideTimer.valid) {
        _hideTimer.fireDate = deadline;
    } else {
        __weak LevelIndicator *weakSelf = self;
        _hideTimer = [NSTimer timerWithTimeInterval:0.85 repeats:NO block:^(NSTimer *timer __unused) {
            [weakSelf hide];
        }];
        [NSRunLoop.mainRunLoop addTimer:_hideTimer forMode:NSRunLoopCommonModes];
    }
}

- (void)hide {
    _hideTimer = nil;
    _fadingOut = YES;
    NSUInteger presentation = ++_presentation;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = 0.26;
        self->_panel.animator.alphaValue = 0;
    } completionHandler:^{
        if (presentation != self->_presentation) return;
        self->_fadingOut = NO;
        [self->_panel orderOut:nil];
    }];
}

- (void)dismiss {
    [_hideTimer invalidate];
    _hideTimer = nil;
    ++_presentation;
    _fadingOut = NO;
    [_panel orderOut:nil];
}

- (void)dealloc {
    [_hideTimer invalidate];
    [_panel orderOut:nil];
}
@end
