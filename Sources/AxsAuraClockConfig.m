#import "AxsAuraClockConfig.h"
#import "AxsAuraClockPreferences.h"

@interface AxsAuraClockConfig ()
@property (atomic, copy) NSDictionary *snapshot;
@property (nonatomic, strong) dispatch_queue_t reloadQueue;
@end

static void axs_auraclock_preferencesDidChange(CFNotificationCenterRef center, void *observer,
                                          CFStringRef name, const void *object, CFDictionaryRef info) {
    AxsAuraClockConfig *config = (__bridge AxsAuraClockConfig *)observer;
    dispatch_async(config.reloadQueue, ^{
        [config axs_auraclock_reload];
    });
}

@implementation AxsAuraClockConfig

+ (instancetype)axs_auraclock_shared {
    static AxsAuraClockConfig *instance;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[self alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _reloadQueue = dispatch_queue_create("com.axs.auraclock.preferences", DISPATCH_QUEUE_SERIAL);
        [self axs_auraclock_reload];
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
            (__bridge const void *)self, axs_auraclock_preferencesDidChange,
            (__bridge CFStringRef)AxsAuraClockPreferencesChanged, NULL,
            CFNotificationSuspensionBehaviorDeliverImmediately);
        // Close the window between the first read and observer registration.
        dispatch_async(_reloadQueue, ^{ [self axs_auraclock_reload]; });
    }
    return self;
}

- (void)axs_auraclock_reload {
    self.snapshot = axs_auraclock_readPreferences();
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:AxsAuraClockPreferencesChanged object:self];
    });
}

- (id)axs_auraclock_valueForKey:(NSString *)key defaultValue:(id)defaultValue {
    return self.snapshot[key] ?: defaultValue;
}

- (BOOL)axs_auraclock_isEnabled {
    id value = [self axs_auraclock_valueForKey:@"enabled" defaultValue:@(NO)];
    return [value isKindOfClass:[NSNumber class]] ? [value boolValue] : NO;
}

- (void)dealloc {
    CFNotificationCenterRemoveEveryObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                            (__bridge const void *)self);
}

@end
