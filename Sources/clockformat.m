//
//  clockformat.m
//  AuraClock - 锁屏时间格式化实现
//

#import "clockformat.h"

static BOOL systemUses24HourClock(void) {
    NSLocale *locale = [NSLocale currentLocale];
    NSString *tpl = [NSDateFormatter dateFormatFromTemplate:@"j" options:0 locale:locale];
    return [tpl containsString:@"H"];
}

NSString *ltTimeString(void) {
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale currentLocale];
    f.dateFormat = systemUses24HourClock() ? @"HH:mm" : @"h:mm";
    return [f stringFromDate:[NSDate date]];
}
