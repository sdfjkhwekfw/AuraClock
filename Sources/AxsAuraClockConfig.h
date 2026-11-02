#pragma once

#import <Foundation/Foundation.h>

@interface AxsAuraClockConfig : NSObject
+ (instancetype)axs_auraclock_shared;
- (BOOL)axs_auraclock_isEnabled;
- (id)axs_auraclock_valueForKey:(NSString *)key defaultValue:(id)defaultValue;
- (void)axs_auraclock_reload;
@end
