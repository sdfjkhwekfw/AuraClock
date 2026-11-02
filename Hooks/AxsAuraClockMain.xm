#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>

// ===================== 常量 =====================
static NSString *const kLogPath = @"/var/mobile/Library/AuraClock.log";

// ===================== 日志 =====================
static void axs_auraclock_log(NSString *msg) {
    NSString *line = [NSString stringWithFormat:@"%@ %@\n", [NSDate date], msg];
    NSData *data = [line dataUsingEncoding:NSUTF8StringEncoding];
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:kLogPath];
    if (fh) { [fh seekToEndOfFile]; [fh writeData:data]; }
    else { [data writeToFile:kLogPath atomically:YES]; }
}

// ===================== 窗口收集 =====================
static NSMutableSet *axs_auraclock_collectWindows(void) {
    UIApplication *app = [UIApplication sharedApplication];
    NSMutableSet *windows = [NSMutableSet set];
    for (UIScene *sc in app.connectedScenes)
        if ([sc respondsToSelector:@selector(windows)])
            for (UIWindow *w in [(id)sc windows]) [windows addObject:w];
    return windows;
}

// ===================== 文本识别 =====================
static BOOL axs_auraclock_matchesTimeText(NSString *s) {
    if (!s.length) return NO;
    NSPredicate *p = [NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"^\\d{1,2}:\\d{2}$"];
    return [p evaluateWithObject:s];
}

static NSString *axs_auraclock_labelText(UILabel *lab) {
    if (lab.text.length) return lab.text;
    return lab.attributedText.string;
}

// ===================== 时间文本 =====================
static NSString *axs_auraclock_timeString(void) {
    NSDateFormatter *f = [[NSDateFormatter alloc] init];
    f.locale = [NSLocale currentLocale];
    NSString *tpl = [NSDateFormatter dateFormatFromTemplate:@"j" options:0 locale:f.locale];
    f.dateFormat = [tpl containsString:@"H"] ? @"HH:mm" : @"h:mm";
    return [f stringFromDate:[NSDate date]];
}

// ===================== 视图状态 =====================
static UIView *gContainer = nil;
static UILabel *gTestLabel = nil;

// ===================== 锚点查找 =====================
static UIView *axs_auraclock_fullscreenAncestor(UIView *label) {
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
    UIView *node = label;
    while (node.superview) {
        node = node.superview;
        if (node.bounds.size.height >= screenH * 0.75) return node;
    }
    return label.superview;
}

static UIView *axs_auraclock_visibleAnchor(UIView *anchor) {
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
    UIView *node = anchor;
    while (node) {
        if (!node.isHidden && node.bounds.size.height >= screenH * 0.50) return node;
        node = node.superview;
    }
    return anchor;
}

static NSArray *axs_auraclock_superviewChain(UIView *label) {
    NSMutableArray *chain = [NSMutableArray array];
    UIView *node = label.superview;
    while (node) { [chain addObject:node]; node = node.superview; }
    return chain;
}

static UIView *axs_auraclock_commonAncestor(NSArray *chains) {
    if (chains.count == 0) return nil;
    if (chains.count == 1) {
        NSArray *first = (NSArray *)chains[0];
        return first.firstObject;
    }
    NSUInteger minLen = NSNotFound;
    for (NSArray *c in chains) minLen = MIN(minLen, c.count);
    UIView *common = nil;
    for (NSUInteger i = 0; i < minLen; i++) {
        NSArray *first = (NSArray *)chains[0];
        UIView *ref = first[i];
        BOOL same = YES;
        for (NSArray *c in chains) { if (c[i] != ref) { same = NO; break; } }
        if (!same) break;
        common = ref;
    }
    return common;
}

static UIView *axs_auraclock_findNativeAnchor(void) {
    NSMutableArray *chains = [NSMutableArray array];
    UIView *timeLabel = nil;
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;

    for (UIWindow *win in axs_auraclock_collectWindows()) {
        NSMutableArray *stack = [NSMutableArray arrayWithObject:win];
        while (stack.count) {
            UIView *v = stack.lastObject; [stack removeLastObject];
            if ([v isKindOfClass:[UILabel class]]) {
                NSString *text = axs_auraclock_labelText((UILabel *)v);
                if (axs_auraclock_matchesTimeText(text)) {
                    [chains addObject:axs_auraclock_superviewChain(v)];
                    if (!timeLabel) timeLabel = v;
                }
            }
            for (UIView *sub in v.subviews) [stack addObject:sub];
        }
    }

    UIView *common = axs_auraclock_commonAncestor(chains);
    UIView *anchor = nil;
    if (common && common.bounds.size.height >= screenH * 0.50) {
        anchor = common;
    } else if (timeLabel) {
        anchor = axs_auraclock_fullscreenAncestor(timeLabel);
    }
    if (anchor) anchor = axs_auraclock_visibleAnchor(anchor);

    if (anchor) {
        axs_auraclock_log([NSString stringWithFormat:
            @"[ANCHOR] %@ window=%@ bounds=%@",
            NSStringFromClass([anchor class]),
            NSStringFromClass([anchor.window class]),
            NSStringFromCGRect(anchor.bounds)]);
    }
    return anchor;
}

// ===================== 容器创建 =====================
static void axs_auraclock_ensureContainer(void) {
    if (gContainer) return;

    UIView *anchor = axs_auraclock_findNativeAnchor();
    if (!anchor) { axs_auraclock_log(@"[ERR] 找不到锚点"); return; }

    gContainer = [[UIView alloc] initWithFrame:[UIScreen mainScreen].bounds];
    gContainer.backgroundColor = [UIColor clearColor];
    gContainer.userInteractionEnabled = NO;
    gContainer.clipsToBounds = NO;
    gContainer.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [anchor addSubview:gContainer];

    // 测试用红色大文字
    gTestLabel = [[UILabel alloc] init];
    gTestLabel.backgroundColor = [UIColor clearColor];
    gTestLabel.textColor = [UIColor redColor];
    gTestLabel.font = [UIFont systemFontOfSize:80 weight:UIFontWeightBold];
    gTestLabel.textAlignment = NSTextAlignmentCenter;
    gTestLabel.numberOfLines = 1;
    gTestLabel.userInteractionEnabled = NO;
    gTestLabel.text = @"TEST";
    [gContainer addSubview:gTestLabel];

    CGFloat screenW = [UIScreen mainScreen].bounds.size.width;
    CGFloat screenH = [UIScreen mainScreen].bounds.size.height;
    gTestLabel.frame = CGRectMake(0, screenH * 0.3, screenW, 100);

    axs_auraclock_log(@"[OK] 容器已创建");
}

// ===================== 锁屏状态 =====================
static void axs_auraclock_lockDidAppear(NSString *source) {
    axs_auraclock_log([NSString stringWithFormat:@"[APPEAR] %@", source]);
    dispatch_async(dispatch_get_main_queue(), ^{
        @try {
            axs_auraclock_ensureContainer();
            gTestLabel.text = axs_auraclock_timeString();
        } @catch (NSException *e) {
            axs_auraclock_log([NSString stringWithFormat:@"[APPEAR-ERR] %@", e]);
        }
    });
}

// ===================== 加载入口 =====================
%ctor {
    @autoreleasepool {
        axs_auraclock_log(@"AuraClock 最小测试版加载");

        for (NSString *n in @[@"SBLockScreenViewDidAppearNotification",
                              @"SBDashBoardViewPresentedNotification",
                              @"SBFLockScreenPresentedNotification"]) {
            [[NSNotificationCenter defaultCenter] addObserverForName:n object:nil
                queue:[NSOperationQueue mainQueue] usingBlock:^(NSNotification *note) {
                axs_auraclock_lockDidAppear(n);
            }];
        }

        for (NSNumber *d in @[@1.0, @3.0, @6.0]) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, d.doubleValue * NSEC_PER_SEC),
                           dispatch_get_main_queue(), ^{
                axs_auraclock_lockDidAppear([NSString stringWithFormat:@"boot-%.1fs", d.doubleValue]);
            });
        }
    }
}
