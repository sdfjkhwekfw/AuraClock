#import <UIKit/UIKit.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import "AxsAuraClockConfig.h"
#import "AxsAuraClockPrivate.h"

// ===================== 常量 =====================
static NSString *const kLogPath = @"/var/mobile/Library/AuraClock.log";
static NSString *const kFontsDir = @"/var/jb/Library/AuraClock/Fonts";

// ===================== 日志 =====================
static void axs_auraclock_log(NSString *msg) {
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], msg];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:kLogPath];
    if (fh) { [fh seekToEndOfFile]; [fh writeData:data]; }
    else { [data writeToFile:kLogPath atomically:YES]; }
}

// ===================== 字体注册与可变轴 =====================
static NSString *gFontPostScriptName = nil;

static void axs_auraclock_registerFonts(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:kFontsDir withIntermediateDirectories:YES attributes:nil error:nil];
    NSArray *files = [fm contentsOfDirectoryAtPath:kFontsDir error:nil] ?: @[];
    for (NSString *name in files) {
        NSString *lower = name.lowercaseString;
        if (![lower hasSuffix:@".otf"] && ![lower hasSuffix:@".ttf"]) continue;
        NSString *path = [kFontsDir stringByAppendingPathComponent:name];
        NSURL *url = [NSURL fileURLWithPath:path];
        CFErrorRef err = NULL;
        Boolean ok = CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &err);
        if (!ok) {
            axs_auraclock_log([NSString stringWithFormat:@"[FONT] 注册失败 %@", name]);
            if (err) CFRelease(err);
            continue;
        }
        CTFontDescriptorRef desc = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)@{
            (__bridge NSString *)kCTFontURLAttribute: url
        });
        if (desc) {
            CTFontRef ct = CTFontCreateWithFontDescriptor(desc, 12.0, NULL);
            if (ct) {
                CFStringRef ps = CTFontCopyPostScriptName(ct);
                if (ps) {
                    gFontPostScriptName = (__bridge_transfer NSString *)ps;
                    axs_auraclock_log([NSString stringWithFormat:@"[FONT] 已注册 %@ -> %@", name, gFontPostScriptName]);
                }
                CFRelease(ct);
            }
            CFRelease(desc);
        }
    }
}

// 用可变轴创建 UIFont；iOS 17 兼容写法：CTFontDescriptor toll-free bridge 到 NSFontDescriptor
static UIFont *axs_auraclock_variationFont(CGFloat pointSize, CGFloat wght, CGFloat wdth, CGFloat hght, CGFloat soft) {
    if (!gFontPostScriptName.length) {
        return [UIFont systemFontOfSize:pointSize weight:UIFontWeightRegular];
    }
    wght = MAX(1.0, MIN(1000.0, wght));
    wdth = MAX(60.0, MIN(100.0, wdth));
    hght = MAX(100.0, MIN(500.0, hght));
    soft = MAX(0.0, MIN(100.0, soft));

    NSDictionary *variation = @{
        @"wght": @(wght), @"wdth": @(wdth),
        @"HGHT": @(hght), @"SOFT": @(soft),
    };

    CTFontDescriptorRef base = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)@{
        (__bridge NSString *)kCTFontNameAttribute: gFontPostScriptName
    });
    if (!base) return [UIFont fontWithName:gFontPostScriptName size:pointSize];

    CTFontDescriptorRef desc = CTFontDescriptorCreateCopyWithAttributes(base,
        (__bridge CFDictionaryRef)@{
            (__bridge NSString *)kCTFontVariationAttribute: variation
        });
    CFRelease(base);
    if (!desc) return [UIFont fontWithName:gFontPostScriptName size:pointSize];

    UIFont *result = [UIFont fontWithDescriptor:(__bridge id)desc size:pointSize];
    CFRelease(desc);
    if (result) return result;
    return [UIFont fontWithName:gFontPostScriptName size:pointSize];
}

// ===================== 视图状态 =====================
static UIView           *gContainer = nil;
static UIVisualEffectView *gBlurView  = nil;
static UILabel          *gMaskLabel  = nil;
static UILabel          *gHourLabel  = nil;
static BOOL              gLockVisible = NO;
static dispatch_source_t gTimer = nil;
static NSInteger         gLastMinute = -1;

// ===================== 偏好读取辅助 =====================
static CGFloat axs_auraclock_float(AxsAuraClockConfig *cfg, NSString *key, CGFloat def) {
    id v = [cfg axs_auraclock_valueForKey:key defaultValue:@(def)];
    if ([v isKindOfClass:[NSNumber class]]) return [v doubleValue];
    return def;
}

static BOOL axs_auraclock_bool(AxsAuraClockConfig *cfg, NSString *key, BOOL def) {
    id v = [cfg axs_auraclock_valueForKey:key defaultValue:@(def)];
    if ([v isKindOfClass:[NSNumber class]]) return [v boolValue];
    return def;
}

static UIColor *axs_auraclock_color(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]] || !raw.length) return [UIColor whiteColor];
    raw = [[raw stringByReplacingOccurrencesOfString:@"#" withString:@""]
        stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].uppercaseString;
    if (raw.length != 6) return [UIColor whiteColor];
    unsigned int v = 0;
    if (![[NSScanner scannerWithString:raw] scanHexInt:&v]) return [UIColor whiteColor];
    return [UIColor colorWithRed:((v>>16)&0xFF)/255.0 green:((v>>8)&0xFF)/255.0 blue:(v&0xFF)/255.0 alpha:1.0];
}

// ===================== 时间文本 =====================
static NSString *axs_auraclock_timeString(void) {
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale currentLocale];
    NSString *tpl = [NSDateFormatter dateFormatFromTemplate:@"j" options:0 locale:f.locale];
    f.dateFormat = [tpl containsString:@"H"] ? @"HH:mm" : @"h:mm";
    return [f stringFromDate:[NSDate date]];
}

// ===================== 锚点查找 =====================
static NSMutableSet *axs_auraclock_collectWindows(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableSet *windows = [NSMutableSet set];
    for (UIScene *sc in app.connectedScenes)
        if ([sc respondsToSelector:@selector(windows)])
            for (UIWindow *w in [(id)sc windows]) [windows addObject:w];
    return windows;
}

static UIView *axs_auraclock_findAnchor(void) {
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
    // 遍历所有窗口找 CoverSheet 窗口
    for (UIWindow *win in axs_auraclock_collectWindows()) {
        if (![NSStringFromClass([win class]) containsString:@"CoverSheet"]) continue;
        NSMutableArray *stack = [NSMutableArray arrayWithObject:win];
        while (stack.count) {
            UIView *v = stack.lastObject; [stack removeLastObject];
            // 找 CSProminentDisplayView
            if ([NSStringFromClass([v class]) isEqualToString:@"CSProminentDisplayView"]) {
                return v;
            }
            for (UIView *sub in v.subviews) [stack addObject:sub];
        }
    }
    // 兜底：找最大窗口
    UIView *best = nil;
    CGFloat bestH = 0;
    for (UIWindow *w in axs_auraclock_collectWindows()) {
        if (w.isHidden) continue;
        if (w.bounds.size.height > bestH) { bestH = w.bounds.size.height; best = w; }
    }
    return best;
}

// ===================== 容器创建 =====================
static void axs_auraclock_ensureContainer(void) {
    if (gContainer) return;

    UIView *anchor = axs_auraclock_findAnchor();
    if (!anchor) { axs_auraclock_log(@"[ERR] 找不到锚点"); return; }

    gContainer = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    gContainer.backgroundColor = [UIColor clearColor];
    gContainer.userInteractionEnabled = NO;
    gContainer.clipsToBounds = NO;
    gContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [anchor addSubview:gContainer];

    // 全屏磨砂玻璃层，被 maskLabel 裁成文字形状
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleDark];
    gBlurView = [[UIVisualEffectView alloc] initWithFrame:gContainer.bounds];
    gBlurView.effect = blur;
    gBlurView.userInteractionEnabled = NO;
    gBlurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gBlurView.alpha = 0;
    [gContainer addSubview:gBlurView];

    // 文字 mask：白色文字 = 显示模糊
    gMaskLabel = [[UILabel alloc] init];
    gMaskLabel.backgroundColor = [UIColor clearColor];
    gMaskLabel.textColor = [UIColor whiteColor];
    gMaskLabel.textAlignment = NSTextAlignmentCenter;
    gMaskLabel.numberOfLines = 1;
    gBlurView.maskView = gMaskLabel;

    // 大时间染色文字（叠在模糊层上）
    gHourLabel = [[UILabel alloc] init];
    gHourLabel.backgroundColor = [UIColor clearColor];
    gHourLabel.textColor = [UIColor whiteColor];
    gHourLabel.textAlignment = NSTextAlignmentCenter;
    gHourLabel.numberOfLines = 1;
    gHourLabel.userInteractionEnabled = NO;
    [gContainer addSubview:gHourLabel];

    axs_auraclock_log([NSString stringWithFormat:@"[OK] 锚点=%@ bounds=%@",
        NSStringFromClass([anchor class]), NSStringFromCGRect(anchor.bounds)]);
}

// ===================== 样式应用 =====================
static void axs_auraclock_applyStyles(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ axs_auraclock_applyStyles(); });
        return;
    }

    @try {
        AxsAuraClockConfig *cfg = [AxsAuraClockConfig axs_auraclock_shared];
        if (![cfg axs_auraclock_isEnabled]) {
            gContainer.hidden = YES;
            return;
        }

        if (!gFontPostScriptName) axs_auraclock_registerFonts();
        axs_auraclock_ensureContainer();
        if (!gContainer) return;

        gContainer.hidden = NO;
        [gContainer.superview bringSubviewToFront:gContainer];

        BOOL hideNative = axs_auraclock_bool(cfg, @"hideNativeTime", YES);
        if (!hideNative) {
            gHourLabel.hidden = YES;
            gBlurView.hidden = YES;
            return;
        }

        CGFloat wght = axs_auraclock_float(cfg, @"fontWeight", 400);
        CGFloat wdth = axs_auraclock_float(cfg, @"fontWidth", 100);
        CGFloat hght = axs_auraclock_float(cfg, @"fontHeight", 100);
        CGFloat soft = axs_auraclock_float(cfg, @"fontSoftness", 70);
        CGFloat scale = axs_auraclock_float(cfg, @"fontScale", 1.0);
        CGFloat blurIntensity = axs_auraclock_float(cfg, @"blurIntensity", 50);
        CGFloat vOff = axs_auraclock_float(cfg, @"vertOffset", 0);
        CGFloat hOff = axs_auraclock_float(cfg, @"horizOffset", 0);
        UIColor *tint = axs_auraclock_color([cfg axs_auraclock_valueForKey:@"tintColor" defaultValue:@"#FFFFFF"]);

        CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
        CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
        CGFloat baseSize = screenW * 0.22 * scale;

        UIFont *clockFont = axs_auraclock_variationFont(baseSize, wght, wdth, hght, soft);
        gHourLabel.font = clockFont;
        gHourLabel.textColor = tint;
        gHourLabel.text = axs_auraclock_timeString();
        gMaskLabel.font = clockFont;
        gMaskLabel.text = axs_auraclock_timeString();

        CGFloat centerX = screenW / 2.0 + hOff;
        CGFloat centerY = screenH * 0.30 + vOff;

        CGSize textSize = [gHourLabel sizeThatFits:CGSizeMake(screenW * 2, baseSize * 2)];
        CGRect textRect = CGRectMake(0, centerY - textSize.height / 2.0, screenW, textSize.height);
        gHourLabel.frame = textRect;
        gHourLabel.center = CGPointMake(centerX, centerY);
        gMaskLabel.frame = textRect;
        gMaskLabel.center = CGPointMake(centerX, centerY);

        gBlurView.frame = gContainer.bounds;
        gBlurView.alpha = blurIntensity / 100.0;
        gBlurView.hidden = (blurIntensity <= 0.5);

        axs_auraclock_log([NSString stringWithFormat:
            @"[STYLE] wght=%.0f wdth=%.0f hght=%.0f soft=%.0f scale=%.2f blur=%.0f size=%.0f",
            wght, wdth, hght, soft, scale, blurIntensity, baseSize]);
    } @catch (NSException *e) {
        axs_auraclock_log([NSString stringWithFormat:@"[STYLE-ERR] %@", e]);
    }
}

// ===================== 定时器 =====================
static void axs_auraclock_startTimer(void) {
    if (gTimer || !gLockVisible) return;
    gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, 1.0 * NSEC_PER_SEC),
                             1.0 * NSEC_PER_SEC, NSEC_PER_SEC / 10);
    dispatch_source_set_event_handler(gTimer, ^{
        if (!gLockVisible) return;
        NSInteger minute = [[NSCalendar currentCalendar] component:NSCalendarUnitMinute fromDate:[NSDate date]];
        if (minute != gLastMinute) {
            gLastMinute = minute;
            gHourLabel.text = axs_auraclock_timeString();
            gMaskLabel.text = axs_auraclock_timeString();
        }
    });
    dispatch_resume(gTimer);
}

static void axs_auraclock_stopTimer(void) {
    if (gTimer) { dispatch_source_cancel(gTimer); gTimer = nil; }
}

// ===================== 锁屏状态 =====================
static void axs_auraclock_lockDidAppear(NSString *source) {
    gLockVisible = YES;
    axs_auraclock_log([NSString stringWithFormat:@"[APPEAR] %@", source]);
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            axs_auraclock_applyStyles();
            axs_auraclock_startTimer();
        } @catch (NSException *e) {
            axs_auraclock_log([NSString stringWithFormat:@"[APPEAR-ERR] %@", e]);
        }
    });
}

static void axs_auraclock_lockDidDisappear(NSString *source) {
    gLockVisible = NO;
    axs_auraclock_log([NSString stringWithFormat:@"[DISAPPEAR] %@", source]);
    dispatch_async(dispatch_get_main_queue(), ^{ axs_auraclock_stopTimer(); });
}

// ===================== 原生时间隐藏（运行时 swizzle，类不存在不 crash） =====================
static void axs_auraclock_swizzleTimeView(void) {
    Class cls = objc_getClass("CSProminentTimeView");
    if (!cls) { axs_auraclock_log(@"[SWIZZLE] CSProminentTimeView 不存在"); return; }

    SEL setHiddenSel = @selector(setHidden:);
    Method m = class_getInstanceMethod(cls, setHiddenSel);
    if (!m) return;
    IMP origImp = method_getImplementation(m);

    IMP newImp = imp_implementationWithBlock(^(id _self, BOOL hidden) {
        AxsAuraClockConfig *cfg = [AxsAuraClockConfig axs_auraclock_shared];
        BOOL enabled = [cfg axs_auraclock_isEnabled];
        BOOL hide = axs_auraclock_bool(cfg, @"hideNativeTime", YES);
        if (enabled && hide) {
            ((void(*)(id, SEL, BOOL))origImp)(_self, setHiddenSel, YES);
        } else {
            ((void(*)(id, SEL, BOOL))origImp)(_self, setHiddenSel, hidden);
        }
    });
    method_setImplementation(m, newImp);
    axs_auraclock_log(@"[SWIZZLE] CSProminentTimeView 已 hook");
}

// ===================== 加载入口 =====================
%ctor {
    @autoreleasepool {
        axs_auraclock_log(@"AuraClock 加载 (iOS17 nathanlr rootless)");
        [AxsAuraClockConfig axs_auraclock_shared];

        // 偏好变更通知
        [[NSNotificationCenter defaultCenter] addObserverForName:@"AxsAuraClockPreferencesChanged"
            object:nil queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
            axs_auraclock_applyStyles();
        }];

        // 延迟注册字体和 swizzle（等 SpringBoard 加载完毕）
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 1.5 * NSEC_PER_SEC),
                       dispatch_get_main_queue(), ^{
            @try {
                axs_auraclock_registerFonts();
                axs_auraclock_swizzleTimeView();
            } @catch (NSException *e) {
                axs_auraclock_log([NSString stringWithFormat:@"[INIT-ERR] %@", e]);
            }
        });

        // 锁屏出现通知
        for (NSString *n in @[@"SBLockScreenViewDidAppearNotification",
                              @"SBDashBoardViewPresentedNotification",
                              @"SBFLockScreenPresentedNotification"]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil
                queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
                axs_auraclock_lockDidAppear(n);
            }];
        }
        for (NSString *n in @[@"SBLockScreenViewDidDisappearNotification",
                              @"SBDashBoardViewDismissedNotification",
                              @"SBFLockScreenDismissedNotification"]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil
                queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
                axs_auraclock_lockDidDisappear(n);
            }];
        }

        // 开机兜底：定时检查锁屏
        for (NSNumber *d in @[@2.0, @4.0, @8.0]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, d.doubleValue * NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{
                axs_auraclock_lockDidAppear([NSString stringWithFormat:@"boot-%@s", d]);
            });
        }
    }
}
