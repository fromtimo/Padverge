#import <AppKit/AppKit.h>

@interface LevelIndicator : NSObject
- (void)dismiss;
- (void)showLevel:(float)level title:(NSString *)title symbol:(NSString *)symbol
         onScreen:(NSScreen *)screen;
@end
