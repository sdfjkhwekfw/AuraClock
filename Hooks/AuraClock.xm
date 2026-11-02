//
//  AuraClock.xm
//  ============================================================================
//  锁屏大时间插件（iOS 17.0 / nathanlr rootless / ElleKit）
//
//  功能：
//    - 在 CSProminentDisplayView 内挂一个全屏透明容器，与原生时间同层级继承动画
//    - 用 axs66.otf（.SF Adaptive Soft Numeric 可变字体）渲染巨大 HH:mm
//    - 可变字体三轴实时可调：wght(1-1000) / wdth(60-100) / HGHT(100-500)
//    - 时间标签背后叠一层 UIVisualEffectView 磨砂玻璃，模糊强度可调
//    - 染色颜色、大小倍率、垂直/水平偏移全部走设置面板滑杆，实时生效
//    - 双保险隐藏原生时间（视图树 sweep + %hook CSProminentTimeView）
//
//  偏好域：com.aura.clock
//  日志：  /var/mobile/AuraClock.log
//  字体：  /var/jb/Library/AuraClock/Fonts/axs66.otf（内置）
//  通知：  com.aura.clock.prefschanged
//  ============================================================================

#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <math.h>
#import <substrate.h>
#import "clockformat.h"

// ===================== 常量 =====================
// Theos SDK 头文件缺 UIFont/CGFont 桥接声明，这里 forward declare
@interface UIFont (PrivateBridge)
+ (UIFont *)fontWithCGFont:(CGFontRef)cgFont size:(CGFloat)size;
@end

static NSString *const kPrefsPath = @"/var/mobile/Library/Preferences/com.aura.clock.plist";
static NSString *const kLogPath   = @"/var/mobile/AuraClock.log";

// rootless 字体目录：nathanlr rootless 下安装路径为 /var/jb/Library/AuraClock/Fonts
static NSString *kFontsDir(void) {
    return @"/var/jb/Library/AuraClock/Fonts";
}

static NSString *const kPrefsChangedNotification = @"com.aura.clock.prefschanged";

// ===================== 日志 =====================
static void writeLog(NSString *msg) {
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], msg];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:kLogPath];
    if (fh) { [fh seekToEndOfFile]; [fh writeData:data]; }
    else    { [data writeToFile:kLogPath atomically:YES]; }
}

// ===================== 偏好读取 =====================
static NSDictionary *loadPrefs(void) {
    NSDictionary *p = [NSDictionary dictionaryWithContentsOfFile:kPrefsPath];
    return p ?: @{};
}

static BOOL readBool(NSDictionary *prefs, NSString *key, BOOL def) {
    id v = prefs[key];
    if (v == nil || [v isKindOfClass:[NSNull class]]) return def;
    if ([v isKindOfClass:[NSNumber class]]) return [v boolValue];
    return [v integerValue] == 1;
}

static CGFloat readFloat(NSDictionary *prefs, NSString *key, CGFloat def) {
    id v = prefs[key];
    if (v == nil || [v isKindOfClass:[NSNull class]]) return def;
    return [v doubleValue];
}

// 解析染色颜色 hex（"#RRGGBB" 或 "RRGGBB"），alpha 由模糊强度另一路控制。
static UIColor *parseHexColor(NSString *raw) {
    if (![raw isKindOfClass:[NSString class]] || !raw.length) return [UIColor whiteColor];
    raw = [[raw stringByReplacingOccurrencesOfString:@"#" withString:@""]
           stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].uppercaseString;
    if (raw.length != 6) return [UIColor whiteColor];
    unsigned int v = 0;
    if (![[NSScanner scannerWithString:raw] scanHexInt:&v]) return [UIColor whiteColor];
    CGFloat r = ((v >> 16) & 0xFF) / 255.0;
    CGFloat g = ((v >> 8) & 0xFF) / 255.0;
    CGFloat b = (v & 0xFF) / 255.0;
    return [UIColor colorWithRed:r green:g blue:b alpha:1.0];
}

// ===================== 可变字体注册与创建 =====================
static NSString *gCustomFontPostScriptName = nil;  // axs66.otf 注册后的 PostScript 名

static void registerCustomFonts(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *dir = kFontsDir();
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];

    NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:dir error:nil] ?: @[];
    for (NSString *name in files) {
        NSString *lower = name.lowercaseString;
        if (![lower hasSuffix:@".otf"] && ![lower hasSuffix:@".ttf"]) continue;
        NSString *path = [dir stringByAppendingPathComponent:name];
        NSURL *url = [NSURL fileURLWithPath:path];
        CFErrorRef err = NULL;
        Boolean ok = CTFontManagerRegisterFontsForURL((__bridge CFURLRef)url, kCTFontManagerScopeProcess, &err);
        if (!ok) {
            writeLog([NSString stringWithFormat:@"[FONT] 注册失败 %@ err=%@", name, err ? (__bridge NSError *)err : @"(null)"]);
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
                    gCustomFontPostScriptName = (__bridge_transfer NSString *)ps;
                    writeLog([NSString stringWithFormat:@"[FONT] 已注册 %@ postScript=%@", name, gCustomFontPostScriptName]);
                }
                CFRelease(ct);
            }
            CFRelease(desc);
        }
    }
}

// 用可变轴 wght/wdth/HGHT/SOFT 创建 UIFont；失败回退系统字体。
static UIFont *variationFont(CGFloat pointSize, CGFloat wght, CGFloat wdth, CGFloat hght, CGFloat soft) {
    if (!gCustomFontPostScriptName.length) {
        return [UIFont systemFontOfSize:pointSize weight:UIFontWeightRegular];
    }
    // 轴值钳位到字体声明范围（axs66.otf：wght 1-1000 / wdth 60-100 / HGHT 100-500 / SOFT 0-100）
    wght = MAX(1.0, MIN(1000.0, wght));
    wdth = MAX(60.0, MIN(100.0, wdth));
    hght = MAX(100.0, MIN(500.0, hght));
    soft = MAX(0.0, MIN(100.0, soft));

    NSDictionary *variation = @{
        @"wght": @(wght),
        @"wdth": @(wdth),
        @"HGHT": @(hght),
        @"SOFT": @(soft),
    };
    CTFontDescriptorRef base = CTFontDescriptorCreateWithAttributes((__bridge CFDictionaryRef)@{
        (__bridge NSString *)kCTFontNameAttribute: gCustomFontPostScriptName
    });
    CTFontDescriptorRef desc = CTFontDescriptorCreateCopyWithAttributes(base,
        (__bridge CFDictionaryRef)@{
            (__bridge NSString *)kCTFontVariationAttribute: variation
        });
    if (base) CFRelease(base);
    if (!desc) return [UIFont systemFontOfSize:pointSize weight:UIFontWeightRegular];

    CTFontRef ct = CTFontCreateWithFontDescriptor(desc, pointSize, NULL);
    CFRelease(desc);
    if (!ct) return [UIFont systemFontOfSize:pointSize weight:UIFontWeightRegular];

    // 通过 CGFont 桥接 CTFont -> UIFont（保留 variation axes）
    CGFontRef cgFont = CTFontCopyGraphicsFont(ct, NULL);
    CFRelease(ct);
    if (cgFont) {
        UIFont *result = [UIFont fontWithCGFont:cgFont size:pointSize];
        CGFontRelease(cgFont);
        if (result) return result;
    }
    return [UIFont systemFontOfSize:pointSize weight:UIFontWeightRegular];
}

// ===================== 全局视图状态 =====================
static UIView           *gContainer   = nil;   // 挂在动画锚点内的全屏透明容器
static UIVisualEffectView *gBlurView  = nil;   // 全屏磨砂玻璃层，被 gMaskLabel 裁成文字形状
static UILabel          *gMaskLabel    = nil;   // 文字 mask：决定 blur 只在文字形状区域显示
static UILabel          *gHourLabel    = nil;   // 大时间染色文字（叠在模糊层上）
static UIView           *gAnchorView   = nil;
static BOOL              gLockVisible = NO;
static dispatch_source_t gTimer = nil;
static NSInteger         gLastMinute  = -1;
static NSInteger         gDiagRound   = 0;

// 偏好缓存（低频 applyStyles 刷新，高频回调只读）
static BOOL gPrefEnabled     = YES;
static BOOL gHideNativeTime  = YES;
static CGFloat gFontWeight   = 400;
static CGFloat gFontWidth    = 100;
static CGFloat gFontHeight   = 100;
static CGFloat gFontSoftness  = 70;   // SOFT 轴默认 70（字体默认值）
static CGFloat gFontScale    = 1.0;
static CGFloat gBlurIntensity = 50;
static UIColor *gTintColor   = nil;
static CGFloat gVertOffset    = 0;
static CGFloat gHorizOffset   = 0;

static void restoreNativeTime(void);

// ===================== 文本识别 =====================
static BOOL matchesTimeText(NSString *s) {
    if (!s.length) return NO;
    NSPredicate *p = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"^\\d{1,2}:\\d{2}$"];
    return [p evaluateWithObject:s];
}

static NSString *labelText(UILabel *lab) {
    if (lab.text.length) return lab.text;
    return lab.attributedText.string;
}

static NSString *viewPath(UIView *v) {
    NSMutableArray *parts = [NSMutableArray array];
    UIView *cur = v;
    while (cur) {
        [parts insertObject:NSStringFromClass([cur class]) atIndex:0];
        cur = cur.superview;
    }
    return [parts componentsJoinedByString:@" > "];
}

static NSString *describeViewChain(UIView *v) {
    NSMutableArray *parts = [NSMutableArray array];
    UIView *cur = v;
    NSInteger depth = 0;
    while (cur && depth < 12) {
        CGAffineTransform t = cur.transform;
        [parts addObject:[NSString stringWithFormat:
            @"%@{frame=%@,tx=%.1f,ty=%.1f,sx=%.2f,sy=%.2f,alpha=%.2f,hidden=%d}",
            NSStringFromClass([cur class]),
            NSStringFromCGRect(cur.frame),
            t.tx, t.ty, t.a, t.d, cur.alpha, cur.isHidden]];
        cur = cur.superview;
        depth++;
    }
    return [parts componentsJoinedByString:@"  >>  "];
}

static BOOL isStatusBarOrSwitcher(UIView *v) {
    NSString *cls = NSStringFromClass([v class]);
    if ([cls containsString:@"StatusBar"]) return YES;
    if ([viewPath(v) containsString:@"StatusBar"]) return YES;
    UIWindow *win = v.window;
    if (win && [NSStringFromClass([win class]) containsString:@"Switcher"]) return YES;
    return NO;
}

// ===================== 窗口收集 =====================
static NSMutableSet *collectWindows(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableSet *windows = [NSMutableSet set];
    for (UIScene *sc in app.connectedScenes)
        if ([sc respondsToSelector:@selector(windows)])
            for (UIWindow *w in [(id)sc windows]) [windows addObject:w];
    return windows;
}

static UIWindow *bestDisplayWindow(void) {
    UIWindow *best = nil;
    for (UIWindow *w in collectWindows()) {
        if (w.isHidden) continue;
        if (!best || w.bounds.size.height > best.bounds.size.height) best = w;
    }
    return best;
}

// ===================== 锚点查找 =====================
static UIView *fullscreenAncestor(UIView *label) {
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
    UIView *node = label;
    while (node.superview) {
        node = node.superview;
        if (node.bounds.size.height >= screenH * 0.75) return node;
    }
    return label.superview;
}

static UIView *visibleAnchor(UIView *anchor) {
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
    UIView *node = anchor;
    while (node) {
        if (!node.isHidden && node.bounds.size.height >= screenH * 0.50) return node;
        node = node.superview;
    }
    return anchor;
}

static NSArray<UIView *> *superviewChain(UIView *label) {
    NSMutableArray<UIView *> *chain = [NSMutableArray array];
    UIView *node = label.superview;
    while (node) { [chain addObject:node]; node = node.superview; }
    return chain;
}

static UIView *commonAncestorOfChains(NSArray<NSArray<UIView *> *> *chains) {
    if (chains.count == 0) return nil;
    if (chains.count == 1) return chains[0].firstObject;
    NSUInteger minLen = NSNotFound;
    for (NSArray *c in chains) minLen = MIN(minLen, c.count);
    UIView *common = nil;
    for (NSUInteger i = 0; i < minLen; i++) {
        UIView *ref = chains[0][i];
        BOOL same = YES;
        for (NSArray *c in chains) { if (c[i] != ref) { same = NO; break; } }
        if (!same) break;
        common = ref;
    }
    return common;
}

static UIView *findNativeAnchor(void) {
    NSMutableArray<NSArray<UIView *> *> *chains = [NSMutableArray array];
    UIView *timeLabel = nil;
    BOOL diag = (gDiagRound < 10);
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;

    for (UIWindow *win in collectWindows()) {
        NSMutableArray *stack = [NSMutableArray arrayWithObject:win];
        while (stack.count) {
            UIView *v = stack.lastObject; [stack removeLastObject];
            if ([v isKindOfClass:[UILabel class]]) {
                NSString *text = labelText((UILabel *)v);
                if (matchesTimeText(text)) {
                    [chains addObject:superviewChain(v)];
                    if (!timeLabel) timeLabel = v;
                    if (diag) {
                        writeLog([NSString stringWithFormat:
                            @"[ANCHOR-DIAG] text=%@ label=%@ directParent=%@\n  chain=%@",
                            text, NSStringFromClass([v class]),
                            NSStringFromClass([v.superview class]),
                            describeViewChain(v)]);
                    }
                }
            }
            for (UIView *sub in v.subviews) [stack addObject:sub];
        }
    }

    UIView *common = commonAncestorOfChains(chains);
    if (common && diag) {
        writeLog([NSString stringWithFormat:
            @"[COMMON-ANCESTOR] %@ frame=%@ bounds=%@ transform=(tx=%.1f,ty=%.1f)\n  chain=%@",
            NSStringFromClass([common class]),
            NSStringFromCGRect(common.frame), NSStringFromCGRect(common.bounds),
            common.transform.tx, common.transform.ty, describeViewChain(common)]);
    }

    UIView *anchor = nil;
    NSString *source = nil;
    if (common && common.bounds.size.height >= screenH * 0.50) {
        anchor = common;
        source = @"common-ancestor";
    } else if (timeLabel) {
        anchor = fullscreenAncestor(timeLabel);
        source = @"low-fullscreen";
    }
    if (anchor) anchor = visibleAnchor(anchor);

    if (anchor) {
        writeLog([NSString stringWithFormat:
            @"[ANCHOR-CHOICE] source=%@ anchor=%@ window=%@ bounds=%@",
            source, NSStringFromClass([anchor class]),
            NSStringFromClass([anchor.window class]),
            NSStringFromCGRect(anchor.bounds)]);
    }
    return anchor;
}

// ===================== 容器创建 =====================
static void ensureContainer(void) {
    if (gContainer) return;

    UIView *anchor = findNativeAnchor();
    BOOL fellBackToWindow = NO;
    if (!anchor) { anchor = bestDisplayWindow(); fellBackToWindow = YES; }
    if (!anchor) { writeLog(@"[ERR] 找不到挂载锚点"); return; }

    gAnchorView = anchor;
    gContainer = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    gContainer.backgroundColor = [UIColor clearColor];
    gContainer.userInteractionEnabled = NO;
    gContainer.clipsToBounds = NO;
    gContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [anchor addSubview:gContainer];

    // 全屏磨砂玻璃层：下面被 gMaskLabel 裁成文字形状
    UIBlurEffect *blur = [UIBlurEffect effectWithStyle:UIBlurEffectStyleDark];
    gBlurView = [[UIVisualEffectView alloc] initWithFrame:gContainer.bounds];
    gBlurView.effect = blur;
    gBlurView.userInteractionEnabled = NO;
    gBlurView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    gBlurView.alpha = 0;
    [gContainer addSubview:gBlurView];

    // 文字 mask：UILabel 白色文字 = 显示模糊；透明背景 = 不显示。
    // 作为 gBlurView.maskView，blur 只在文字形状的区域可见。
    gMaskLabel = [[UILabel alloc] init];
    gMaskLabel.backgroundColor = [UIColor clearColor];
    gMaskLabel.textColor = [UIColor whiteColor];
    gMaskLabel.textAlignment = NSTextAlignmentCenter;
    gMaskLabel.numberOfLines = 1;
    gMaskLabel.adjustsFontSizeToFitWidth = NO;
    gBlurView.maskView = gMaskLabel;

    // 大时间染色文字（叠在模糊层上，半透明让模糊透出来）
    gHourLabel = [[UILabel alloc] init];
    gHourLabel.backgroundColor = [UIColor clearColor];
    gHourLabel.textColor = [UIColor whiteColor];
    gHourLabel.adjustsFontSizeToFitWidth = NO;
    gHourLabel.textAlignment = NSTextAlignmentCenter;
    gHourLabel.numberOfLines = 1;
    gHourLabel.userInteractionEnabled = NO;
    [gContainer addSubview:gHourLabel];

    writeLog([NSString stringWithFormat:
        @"[OK]%s anchor=%@ window=%@ bounds=%@\n  anchor chain=%@",
        fellBackToWindow ? " [FALLBACK-WINDOW]" : "",
        NSStringFromClass([anchor class]),
        NSStringFromClass([anchor.window class]),
        NSStringFromCGRect(anchor.bounds),
        describeViewChain(anchor)]);
}

static void relinkIfNeeded(void) {
    if (!gContainer) return;
    if (gContainer.window) return;

    UIView *anchor = findNativeAnchor();
    BOOL fellBackToWindow = NO;
    if (!anchor) { anchor = bestDisplayWindow(); fellBackToWindow = YES; }
    if (!anchor) return;

    gAnchorView = anchor;
    gContainer.frame = [UIScreen mainScreen].bounds;
    gContainer.clipsToBounds = NO;
    [anchor addSubview:gContainer];
    writeLog([NSString stringWithFormat:
        @"[RELINK]%s anchor=%@ window=%@",
        fellBackToWindow ? " [FALLBACK-WINDOW]" : "",
        NSStringFromClass([anchor class]), NSStringFromClass([anchor.window class])]);
}

// ===================== 文本刷新 =====================
static void refreshTexts(void) {
    if (!gHourLabel) return;
    if (!gPrefEnabled || !gHideNativeTime) {
        restoreNativeTime();
        gHourLabel.hidden = YES;
        gBlurView.hidden = YES;
        return;
    }
    gHourLabel.hidden = NO;
    gBlurView.hidden = (gBlurView.alpha <= 0.01);
    NSString *text = ltTimeString();
    gHourLabel.text = text;
    if (gMaskLabel) gMaskLabel.text = text;
}

// ===================== 原生时间隐藏（动态 swizzle，类不存在不 crash） =====================
static void *kATimeHiddenKey = &kATimeHiddenKey;

static BOOL gTimeRestoring = NO;

static void swizzleProminentTimeView(void) {
    Class cls = objc_getClass("CSProminentTimeView");
    if (!cls) { writeLog(@"[SWIZZLE] CSProminentTimeView 不存在，跳过 hook"); return; }

    // 备份原始 setHidden:
    SEL origSel = @selector(setHidden:);
    Method origMethod = class_getInstanceMethod(cls, origSel);
    if (!origMethod) { writeLog(@"[SWIZZLE] CSProminentTimeView 无 setHidden:"); return; }
    IMP origImp = method_getImplementation(origMethod);

    // 替换 setHidden:
    IMP newImp = imp_implementationWithBlock(^(id _self, BOOL hidden) {
        if (gPrefEnabled && gHideNativeTime) {
            ((void(*)(id, SEL, BOOL))origImp)(_self, origSel, YES);
        } else {
            if (!gTimeRestoring) {
                gTimeRestoring = YES;
                if ([(UIView *)_self isHidden]) ((void(*)(id, SEL, BOOL))origImp)(_self, origSel, NO);
                gTimeRestoring = NO;
            }
            ((void(*)(id, SEL, BOOL))origImp)(_self, origSel, hidden);
        }
    });
    method_setImplementation(origMethod, newImp);

    // 替换 layoutSubviews
    SEL layoutSel = @selector(layoutSubviews);
    Method layoutMethod = class_getInstanceMethod(cls, layoutSel);
    if (layoutMethod) {
        IMP layoutOrigImp = method_getImplementation(layoutMethod);
        IMP layoutNewImp = imp_implementationWithBlock(^(id _self) {
            ((void(*)(id, SEL))layoutOrigImp)(_self, layoutSel);
            if (gPrefEnabled && gHideNativeTime) {
                ((void(*)(id, SEL, BOOL))origImp)(_self, origSel, YES);
            } else if (gPrefEnabled && !gTimeRestoring) {
                if ([(UIView *)_self isHidden]) {
                    gTimeRestoring = YES;
                    ((void(*)(id, SEL, BOOL))origImp)(_self, origSel, NO);
                    gTimeRestoring = NO;
                }
            }
        });
        method_setImplementation(layoutMethod, layoutNewImp);
    }
    writeLog(@"[SWIZZLE] CSProminentTimeView 已 swizzle");
}

static void dumpAndHideNative(void) {
    if (!gPrefEnabled || !gHideNativeTime) return;
    BOOL diag = (gDiagRound < 10);
    int hidden = 0;

    for (UIWindow *win in collectWindows()) {
        if (![NSStringFromClass([win class]) containsString:@"CoverSheet"]) continue;
        NSMutableArray *stack = [NSMutableArray arrayWithObject:win];
        while (stack.count) {
            UIView *v = stack.lastObject; [stack removeLastObject];

            if (v == gContainer || v == gHourLabel || v == gBlurView || v == gMaskLabel) continue;
            if (isStatusBarOrSwitcher(v)) {
                for (UIView *sub in v.subviews) [stack addObject:sub];
                continue;
            }
            if (![v isKindOfClass:[UILabel class]]) {
                for (UIView *sub in v.subviews) [stack addObject:sub];
                continue;
            }

            UILabel *lab = (UILabel *)v;
            NSString *text = labelText(lab);
            UIWindow *labWin = lab.window;
            CGPoint originInWindow = labWin ? [lab convertPoint:CGPointZero toView:labWin] : lab.frame.origin;
            BOOL inStatusBar = (originInWindow.y < 50);
            BOOL hitTime = !inStatusBar && matchesTimeText(text);

            if (diag && hitTime) {
                writeLog([NSString stringWithFormat:
                    @"[DIAG] text=%@ frame=%@ font=%@ path=%@",
                    text, NSStringFromCGRect(lab.frame), lab.font.description, viewPath(lab)]);
            }
            if (hitTime && !lab.isHidden) {
                objc_setAssociatedObject(lab, kATimeHiddenKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                lab.hidden = YES;
                hidden++;
                writeLog([NSString stringWithFormat:
                    @"[HIDE] %@ text=%@", NSStringFromClass([lab class]), text]);
            }

            for (UIView *sub in v.subviews) [stack addObject:sub];
        }
    }
    if (hidden > 0) writeLog([NSString stringWithFormat:@"[SWEEP] hidden=%d", hidden]);
    if (diag) gDiagRound++;
}

static void restoreNativeTime(void) {
    for (UIWindow *win in collectWindows()) {
        if (![NSStringFromClass([win class]) containsString:@"CoverSheet"]) continue;
        NSMutableArray *stack = [NSMutableArray arrayWithObject:win];
        while (stack.count) {
            UIView *v = stack.lastObject; [stack removeLastObject];
            if (isStatusBarOrSwitcher(v)) {
                for (UIView *sub in v.subviews) [stack addObject:sub];
                continue;
            }
            if ([v isKindOfClass:[UILabel class]]) {
                UILabel *lab = (UILabel *)v;
                NSString *text = labelText(lab);
                UIWindow *labWin = lab.window;
                CGPoint originInWindow = labWin ? [lab convertPoint:CGPointZero toView:labWin] : lab.frame.origin;
                BOOL inStatusBar = (originInWindow.y < 50);
                BOOL marked = (objc_getAssociatedObject(lab, kATimeHiddenKey) != nil);
                if (!inStatusBar && lab.isHidden && (marked || matchesTimeText(text))) {
                    lab.hidden = NO;
                    if (marked) objc_setAssociatedObject(lab, kATimeHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    writeLog([NSString stringWithFormat:@"[RESTORE-TIME] %@ text=%@",
                              NSStringFromClass([lab class]), text]);
                }
            }
            for (UIView *sub in v.subviews) [stack addObject:sub];
        }
    }
}

// ===================== 样式应用（必须主线程） =====================
static void applyStyles(void) {
    if (![NSThread isMainThread]) {
        dispatch_async(dispatch_get_main_queue(), ^{ applyStyles(); });
        return;
    }

    NSDictionary *prefs = loadPrefs();

    // 读偏好到全局缓存
    gPrefEnabled  = readBool(prefs, @"Enable", YES);
    gHideNativeTime = readBool(prefs, @"HideNativeTime", YES);
    gFontWeight   = readFloat(prefs, @"FontWeight", 400);
    gFontWidth    = readFloat(prefs, @"FontWidth", 100);
    gFontHeight   = readFloat(prefs, @"FontHeight", 100);
    gFontSoftness = readFloat(prefs, @"FontSoftness", 70);
    gFontScale    = readFloat(prefs, @"FontScale", 1.0);
    gBlurIntensity = readFloat(prefs, @"BlurIntensity", 50);
    gTintColor    = parseHexColor(prefs[@"TintColor"]);
    gVertOffset   = readFloat(prefs, @"VertOffset", 0);
    gHorizOffset  = readFloat(prefs, @"HorizOffset", 0);

    // 总开关关闭：隐藏容器，恢复原生
    if (!gPrefEnabled) {
        gContainer.hidden = YES;
        restoreNativeTime();
        return;
    }

    if (!gCustomFontPostScriptName) registerCustomFonts();
    ensureContainer();
    relinkIfNeeded();
    if (!gContainer) return;

    gContainer.hidden = NO;
    [gContainer.superview bringSubviewToFront:gContainer];

    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
    CGFloat containerW = gContainer.bounds.size.width;

    // 隐藏系统时间关闭 → 不接管时间，恢复原生
    if (!gHideNativeTime) {
        gHourLabel.hidden = YES;
        gBlurView.hidden = YES;
        restoreNativeTime();
        return;
    }

    // 基准字号：屏幕宽度的 0.22，乘以倍率（参考 iOS 锁屏大时间视觉）
    CGFloat baseSize = screenW * 0.22 * gFontScale;
    UIFont *clockFont = variationFont(baseSize, gFontWeight, gFontWidth, gFontHeight, gFontSoftness);
    gHourLabel.font = clockFont;
    gHourLabel.textColor = gTintColor;
    gHourLabel.text = ltTimeString();
    gMaskLabel.font = clockFont;
    gMaskLabel.text = ltTimeString();

    // 居中位置：屏幕水平中心 + 水平偏移；垂直位置约在屏幕 1/3 偏上 + 垂直偏移
    CGFloat centerX = screenW / 2.0 + gHorizOffset;
    CGFloat centerY = screenH * 0.30 + gVertOffset;

    // 测文字真实大小（给一个超宽限制，返回自然宽度）
    CGSize textSize = [gHourLabel sizeThatFits:CGSizeMake(containerW * 2, baseSize * 2)];

    // label 整行宽铺满容器，文字居中；高度按文字自然高度
    CGRect textRect = CGRectMake(0, centerY - textSize.height / 2.0, containerW, textSize.height);
    gHourLabel.frame = textRect;
    gHourLabel.textAlignment = NSTextAlignmentCenter;
    gHourLabel.center = CGPointMake(centerX, centerY);

    // maskLabel 与 gHourLabel 完全重合（blur 被裁成文字形状）
    gMaskLabel.frame = textRect;
    gMaskLabel.textAlignment = NSTextAlignmentCenter;
    gMaskLabel.center = CGPointMake(centerX, centerY);

    // 磨砂玻璃层全屏，由 maskView 裁成文字形状；alpha 控制模糊强度
    gBlurView.frame = gContainer.bounds;
    gBlurView.alpha = gBlurIntensity / 100.0;
    gBlurView.hidden = (gBlurIntensity <= 0.5);

    refreshTexts();
    writeLog([NSString stringWithFormat:
        @"[STYLE] enable=%d hideNative=%d wght=%.0f wdth=%.0f hght=%.0f soft=%.0f scale=%.2f blur=%.0f vOff=%.0f hOff=%.0f size=%.0f",
        gPrefEnabled, gHideNativeTime, gFontWeight, gFontWidth, gFontHeight, gFontSoftness,
        gFontScale, gBlurIntensity, gVertOffset, gHorizOffset, baseSize]);
}

// ===================== 定时器 =====================
static void startTimerIfNeeded(void) {
    if (gTimer || !gLockVisible) return;
    gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_timer(gTimer,
                             dispatch_time(DISPATCH_TIME_NOW, 120 * NSEC_PER_MSEC),
                             120 * NSEC_PER_MSEC, NSEC_PER_SEC / 10);
    dispatch_source_set_event_handler(gTimer, ^{
        if (!gLockVisible) return;
        refreshTexts();
        NSCalendar *cal = [NSCalendar currentCalendar];
        NSInteger minute = [cal component:NSCalendarUnitMinute fromDate:[NSDate date]];
        if (minute != gLastMinute) {
            gLastMinute = minute;
            refreshTexts();
            dumpAndHideNative();
        }
    });
    dispatch_resume(gTimer);
}

static void stopTimer(void) {
    if (gTimer) {
        dispatch_source_cancel(gTimer);
        gTimer = nil;
    }
}

// ===================== 锁屏状态 =====================
static void lockScreenDidAppear(NSString *source) {
    @try {
        BOOL wasHidden = !gLockVisible;
        gLockVisible = YES;
        writeLog([NSString stringWithFormat:@"[APPEAR] source=%@%s", source, wasHidden ? " (was hidden)" : ""]);
        dispatch_async(dispatch_get_main_queue(), ^{
            @try {
                applyStyles();
                dumpAndHideNative();
                refreshTexts();
                startTimerIfNeeded();
            } @catch (NSException *e) {
                writeLog([NSString stringWithFormat:@"[APPEAR-ERR] %@", e]);
            }
        });
    } @catch (NSException *e) {
        writeLog([NSString stringWithFormat:@"[APPEAR-EXT-ERR] %@", e]);
    }
}

static void lockScreenDidDisappear(NSString *source) {
    gLockVisible = NO;
    writeLog([NSString stringWithFormat:@"[DISAPPEAR] source=%@", source]);
    dispatch_async(dispatch_get_main_queue(), ^{
        stopTimer();
        gContainer.hidden = YES;
    });
}

// ===================== 偏好变更 =====================
static void prefsChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                         const void *object, CFDictionaryRef userInfo) {
    writeLog(@"[NOTIFY] 设置变更，实时刷新");
    dispatch_async(dispatch_get_main_queue(), ^{
        applyStyles();
        dumpAndHideNative();
    });
}

// ===================== 加载入口 =====================
%ctor {
    writeLog(@"AuraClock 加载 (iOS17 nathanlr rootless)");
    @autoreleasepool {
        @try {
            dispatch_async(dispatch_get_main_queue(), ^{
                @try { registerCustomFonts(); } @catch (NSException *e) { writeLog([NSString stringWithFormat:@"[FONT-ERR] %@", e]); }
            });
            // 动态 swizzle CSProminentTimeView（类不存在不 crash）
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2.0 * NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{
                @try { swizzleProminentTimeView(); } @catch (NSException *e) { writeLog([NSString stringWithFormat:@"[SWIZZLE-ERR] %@", e]); }
            });
        CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(),
                                         NULL, &prefsChanged,
                                         (__bridge CFStringRef)kPrefsChangedNotification,
                                         NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

        NSArray *appearNames = @[
            @"SBLockScreenViewDidAppearNotification",
            @"SBDashBoardViewPresentedNotification",
            @"SBFLockScreenPresentedNotification",
            @"SBLockScreenDidAppearNotification"
        ];
        NSArray *disappearNames = @[
            @"SBLockScreenViewDidDisappearNotification",
            @"SBDashBoardViewDismissedNotification",
            @"SBFLockScreenDismissedNotification",
            @"SBLockScreenDidDisappearNotification"
        ];
        for (NSString *n in appearNames)
            [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil
                                                                queue:[NSOperationQueue mainQueue]
                                                           usingBlock:^(NSNotification *note) {
            lockScreenDidAppear([NSString stringWithFormat:@"notify:%@", n]);
        }];
        for (NSString *n in disappearNames)
            [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil
                                                                queue:[NSOperationQueue mainQueue]
                                                           usingBlock:^(NSNotification *note) {
            lockScreenDidDisappear([NSString stringWithFormat:@"notify:%@", n]);
        }];

        for (NSNumber *d in @[@1.0, @2.5, @5.0, @9.0]) {
            NSString *src = [NSString stringWithFormat:@"boot-%.1fs", d.doubleValue];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(d.doubleValue * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{ lockScreenDidAppear(src); });
        }
        } @catch (NSException *e) {
            writeLog([NSString stringWithFormat:@"[CTOR-ERR] %@", e]);
        }
    }
}
