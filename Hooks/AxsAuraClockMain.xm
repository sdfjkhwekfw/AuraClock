#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>

// 完全空的测试版：只写日志，不做任何视图操作
static NSString *const kLogPath = @"/var/mobile/Library/AuraClock.log";

%ctor {
    @autoreleasepool {
        NSString *line = [NSString stringWithFormat:@"%@ AuraClock 空测试版加载\n", [NSDate date]];
        NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
        [data writeToFile:kLogPath atomically:YES];
    }
}
