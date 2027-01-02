#import <Foundation/Foundation.h>

typedef void (^TrackpadFrame)(NSUInteger count, int identifier, float x, float y, BOOL palm, NSTimeInterval receivedAt, NSData * _Nullable preview);
BOOL StartTrackpad(TrackpadFrame _Nonnull handler);
void StopTrackpad(void);
void SetTrackpadPreviewEnabled(BOOL enabled);
BOOL PlayTrackpadTick(NSInteger level);
BOOL MediaApplicationHasRunningAudio(void);
void EnableBackgroundCursorControl(void);
BOOL LockMacScreen(void);
NSSize TrackpadSurfaceSizeMillimeters(void);

@protocol LevelControl <NSObject>
- (float)level;
- (BOOL)setLevel:(float)level;
@end

@interface KeyboardBacklight : NSObject <LevelControl>
- (nullable instancetype)init;
@end

@interface DisplayBacklight : NSObject <LevelControl>
- (nullable instancetype)init;
@end

@interface OutputVolume : NSObject <LevelControl>
- (nullable instancetype)init;
- (BOOL)isCurrentOutput;
- (nullable instancetype)initForMute;
- (BOOL)toggleMute;
- (BOOL)getLevel:(float * _Nonnull)level;
@end
