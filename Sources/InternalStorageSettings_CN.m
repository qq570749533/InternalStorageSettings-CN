// InternalStorageSettings_CN
// 目标进程: com.apple.Preferences
//
// 单文件实现，两块互不冲突的逻辑：
//  1) 主功能：fishhook 把 STStorageIsInternalInstall 固定返回 true，
//     显示被隐藏的内部存储 / 调试详情设置；
//  2) 定向汉化：仅在 STStorage* 存储调试页层级内替换 RADAR 按钮、诊断弹窗、
//     详情页标题与字段行；其它设置面板、其它插件界面原样放行。
//
// 不链 CydiaSubstrate，hook 走 Objective-C runtime 方法替换。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "fishhook/fishhook.h"

#pragma mark - 主功能：启用隐藏存储设置

static BOOL hooked_STStorageIsInternalInstall(void) {
    return true;
}

#pragma mark - 定向白名单

static NSArray<NSString *> *TargetClassNames(void) {
    static NSArray *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @[ @"STStorageController",
                   @"STStorageOtherDetailController",
                   @"STStorageSystemDetailController" ];
    });
    return names;
}

static BOOL ClassInTarget(NSString *cls) {
    return [TargetClassNames() containsObject:cls];
}

// 目标调试页所在 bundle 是否已加载（任一目标类注册即视为加载）。
// 未加载时 setter 与扫描闸门直通，跳过全窗口 VC 树收集；类注册后进程内不反注册，YES 永久缓存。
static BOOL ISTargetLoaded(void) {
    static BOOL loaded = NO;
    if (loaded) return YES;
    for (NSString *n in TargetClassNames()) {
        if (objc_getClass([n UTF8String]) != nil) { loaded = YES; return YES; }
    }
    return NO;
}

#pragma mark - 汉化映射

static NSString *Trimmed(NSString *s) {
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

static NSDictionary<NSString *, NSString *> *ZhMap(void) {
    static NSDictionary *map;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        map = @{
            @"RADAR":         @"诊断报告",
            @"INTERNAL ONLY": @"仅内部使用",
            @"OK":            @"好的",
            @"Cancel":        @"取消",
            @"Reported":      @"已上报",
            @"Calculated":    @"已计算",
            @"Media apps":    @"媒体应用",
        };
    });
    return map;
}

static NSString *ZhTarget(NSString *s) {
    if (![s isKindOfClass:[NSString class]] || s.length == 0) return s;

    // 精确字典直查前置（词表最长键 "INTERNAL ONLY" 13 字符）；
    // 只有首尾确有空白时才分配裁剪串。
    NSString *hit = ZhMap()[s];
    if (hit) return hit;
    NSString *t = s;
    static NSCharacterSet *wsSet;
    if (!wsSet) wsSet = [NSCharacterSet whitespaceAndNewlineCharacterSet];
    if ([wsSet characterIsMember:[s characterAtIndex:0]] ||
        [wsSet characterIsMember:[s characterAtIndex:s.length - 1]]) {
        t = Trimmed(s);
        hit = ZhMap()[t];
        if (hit) return hit;
    }

    // 长句/前缀判定按首字母 + 长度快筛：短标签（绝大多数 setter）到此直接落到
    // 明细行检查，不再逐条 trim + 多次前缀/contains 扫描。
    unichar c0 = t.length ? [t characterAtIndex:0] : 0;
    if (c0 == 'T' && t.length >= 26) {
        // 诊断弹窗：正文与问句可能在同一条 message 串内，组合时两段都译，避免问句被丢弃。
        BOOL hasBody = [t hasPrefix:@"This will generate a radar"];
        BOOL hasAsk  = hasBody && [t containsString:@"Would you like to proceed"];
        if (hasBody && hasAsk)
            return @"这将生成一份附带磁盘空间报告的雷达反馈，准备过程最多可能需要 10 分钟。\n\n是否继续？";
        if (hasBody)
            return @"这将生成一份附带磁盘空间报告的雷达反馈，准备过程最多可能需要 10 分钟。";
        // 详情页顶部估算提示语
        if ([t hasPrefix:@"The manual sizing of the apps and media"])
            return @"手动估算应用与媒体占用空间可能需要几分钟，具体取决于待评估的数据量。";
    }
    if (t.length >= 25 && [t containsString:@"Would you like to proceed"]) {
        // 问句可能嵌在正文之后（非句首），长串才做这次 contains 扫描。
        return @"是否继续？";
    }
    if (c0 == 'S' && [t hasPrefix:@"Spotlight"]) return @"聚焦搜索";

    // 明细整行：行内替换标签词，保留数值与内部代号（D/S/E/P/FSPRG 不译）。
    // 最短触发词 "Size:" 5 字符，更短的串直接放行。
    if (s.length >= 5 &&
        ([s containsString:@"Reported"] || [s containsString:@"Calculated"] || [s containsString:@"Size:"])) {
        NSMutableString *m = [s mutableCopy];
        [m replaceOccurrencesOfString:@"Reported"    withString:@"已上报" options:0 range:NSMakeRange(0, m.length)];
        [m replaceOccurrencesOfString:@"Calculated" withString:@"已计算" options:0 range:NSMakeRange(0, m.length)];
        [m replaceOccurrencesOfString:@"Size:"       withString:@"大小：" options:0 range:NSMakeRange(0, m.length)];
        return [m copy];
    }
    return s;
}

#pragma mark - 定向隔离判定

// 沿父控制器链向上，判断是否属于白名单调试页
static BOOL IsTargetVCChain(UIViewController *vc) {
    @try {
        NSMutableSet *seen = [NSMutableSet set];
        while (vc && ![seen containsObject:vc]) {
            [seen addObject:vc];
            if (ClassInTarget(NSStringFromClass([vc class]))) return YES;
            UIViewController *p = [vc parentViewController];
            if (!p) break;
            vc = p;
        }
    } @catch (NSException *e) {}
    return NO;
}

// 常用类引用只取一次，避免递归 / 高频回调里反复 objc_getClass。
static Class gVCCls = Nil;
static Class gLabelCls = Nil;
static Class gButtonCls = Nil;
static void EnsureClasses(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gVCCls = objc_getClass("UIViewController");
        gLabelCls = objc_getClass("UILabel");
        gButtonCls = objc_getClass("UIButton");
    });
}

// 沿 responder 链找所属控制器
static UIViewController *OwningVC(id view) {
    @try {
        EnsureClasses();
        id r = view;
        while (r) {
            if (gVCCls && [r isKindOfClass:gVCCls]) return (UIViewController *)r;
            r = [r nextResponder];
        }
    } @catch (NSException *e) {}
    return nil;
}

// 收集窗口层级内全部控制器（presented / 子控制器 / 导航栈顶）
static void CollectVCs(id vc, NSMutableSet *out) {
    if (!vc) return;
    @try {
        EnsureClasses();
        if (!(gVCCls && [vc isKindOfClass:gVCCls])) return;
        if ([out containsObject:vc]) return;
        [out addObject:vc];
        if ([vc respondsToSelector:@selector(presentedViewController)] && [vc presentedViewController])
            CollectVCs([vc presentedViewController], out);
        if ([vc respondsToSelector:@selector(childViewControllers)])
            for (id c in [vc childViewControllers]) CollectVCs(c, out);
        if ([vc respondsToSelector:@selector(viewControllers)])
            for (id c in [vc viewControllers]) CollectVCs(c, out);
        if ([vc respondsToSelector:@selector(topViewController)])
            CollectVCs([vc topViewController], out);
        if ([vc respondsToSelector:@selector(visibleViewController)])
            CollectVCs([vc visibleViewController], out);
    } @catch (NSException *e) {}
}

// 当前窗口是否存在白名单控制器（setter 瞬间视图树未接好时的回退判定）
static BOOL TargetVisibleNow(void) {
    if (!ISTargetLoaded()) return NO;
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        UIWindow *w = nil;
        for (UIWindow *cw in app.windows) { if (cw.isKeyWindow) { w = cw; break; } }
        if (!w) w = app.keyWindow;
        if (!w) return NO;
        NSMutableSet *set = [NSMutableSet set];
        CollectVCs(w.rootViewController, set);
        for (UIViewController *vc in set)
            if (ClassInTarget(NSStringFromClass([vc class]))) return YES;
    } @catch (NSException *e) {}
    return NO;
}

// 判定视图是否属于白名单调试页层级：先沿 responder 链；取不到时回退可见导航栈。
static BOOL OnTargetUncached(id view) {
    if (!ISTargetLoaded()) return NO;
    if (IsTargetVCChain(OwningVC(view))) return YES;
    return TargetVisibleNow();
}

// setText: 是最热写入路径，判定结果短时缓存 0.15s：页面切换感知延迟可忽略，
// 滚动过程中成千上万次 setter 只付出一次遍历的代价。
static BOOL gOnTargetCached = NO;
static CFAbsoluteTime gOnTargetAt = 0;
static BOOL OnTarget(id view) {
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (now - gOnTargetAt < 0.15) return gOnTargetCached;
    gOnTargetCached = OnTargetUncached(view);
    gOnTargetAt = now;
    return gOnTargetCached;
}

static NSString *ZhForView(id view, NSString *s) {
    // 文本命中前置：未命中（绝大多数 setter）零 responder/VC 树遍历。
    NSString *zh = ZhTarget(s);
    if (zh == s || [zh isEqualToString:s]) return s;
    return OnTarget(view) ? zh : s;
}

// 属性串里带附件（图标/徽标/缩略图）时整串不碰：替换正文会把附件一起抹掉，表现就是该行空白。
static BOOL HasAttachment(NSAttributedString *t) {
    if (![t isKindOfClass:[NSAttributedString class]] || t.length == 0) return NO;
    __block BOOL found = NO;
    [t enumerateAttribute:NSAttachmentAttributeName
                  inRange:NSMakeRange(0, t.length)
                  options:0
               usingBlock:^(id value, NSRange range, BOOL *stop) {
        if (value) { found = YES; *stop = YES; }
    }];
    return found;
}

#pragma mark - 视图树兜底扫描

static void WalkViewsZh(UIView *view, NSMutableSet *visited) {
    if (!view || [visited containsObject:view]) return;
    [visited addObject:view];
    @try {
        EnsureClasses();
        for (UIView *sv in view.subviews) {
            @try {
                if (gLabelCls && [sv isKindOfClass:gLabelCls]) {
                    UILabel *lb = (UILabel *)sv;
                    NSString *o = lb.text;
                    NSString *n = ZhTarget(o);
                    if (o.length && ![n isEqualToString:o]) lb.text = n;
                } else if (gButtonCls && [sv isKindOfClass:gButtonCls]) {
                    UIButton *b = (UIButton *)sv;
                    NSString *o = [b titleForState:UIControlStateNormal];
                    NSString *n = ZhTarget(o);
                    if (o.length && ![n isEqualToString:o]) [b setTitle:n forState:UIControlStateNormal];
                }
            } @catch (NSException *e) {}
            WalkViewsZh(sv, visited);
        }
    } @catch (NSException *e) {}
}

static void WalkViewTree(UIView *root) {
    if (!root) return;
    WalkViewsZh(root, [NSMutableSet set]);
}

// 白名单控制器出现后，多次扫描其视图树，覆盖异步填充的明细行
static void RescanTargetVC(UIViewController *vc) {
    @try {
        if (!vc || !ClassInTarget(NSStringFromClass([vc class]))) return;
        __weak UIViewController *weakVC = vc;
        static const double delays[4] = {0.15, 0.6, 1.5, 3.0};
        for (int i = 0; i < 4; i++) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIViewController *strongVC = weakVC;
                if (strongVC && [strongVC respondsToSelector:@selector(view)]) WalkViewTree(strongVC.view);
            });
        }
    } @catch (NSException *e) {}
}

// 启动后短时段内的全树兜底扫描：仅当白名单控制器可见时，遍历各窗口视图树回写定向文本
static void ScheduledRescan(void) {
    @try {
        if (!TargetVisibleNow()) return;
        UIApplication *app = [UIApplication sharedApplication];
        for (UIWindow *w in app.windows) {
            UIViewController *vc = w.rootViewController;
            while (vc && vc.presentedViewController) vc = vc.presentedViewController;
            if (vc && [vc respondsToSelector:@selector(view)]) WalkViewTree(vc.view);
        }
    } @catch (NSException *e) {}
}

#pragma mark - 弹窗定向翻译

// 弹窗仅在由白名单调试页弹出时才翻译标题/正文/动作按钮
static void TranslateAlert(UIViewController *presentingVC, id alert) {
    @try {
        Class alertCls = NSClassFromString(@"UIAlertController");
        if (!alertCls || ![alert isKindOfClass:alertCls]) return;
        if (!IsTargetVCChain(presentingVC) && !TargetVisibleNow()) return;
        NSString *title = [alert valueForKey:@"title"];
        NSString *msg   = [alert valueForKey:@"message"];
        NSString *nt = ZhTarget(title);
        NSString *nm = ZhTarget(msg);
        if (title && nt && ![nt isEqualToString:title]) [alert setValue:nt forKey:@"title"];
        if (msg   && nm && ![nm isEqualToString:msg])   [alert setValue:nm   forKey:@"message"];
        for (id act in [alert valueForKey:@"actions"]) {
            NSString *at = [act valueForKey:@"title"];
            if (![at isKindOfClass:[NSString class]]) continue;
            NSString *trim = Trimmed(at);
            if ([trim isEqualToString:@"OK"])           [act setValue:@"好的" forKey:@"title"];
            else if ([trim isEqualToString:@"Cancel"]) [act setValue:@"取消" forKey:@"title"];
        }
    } @catch (NSException *e) {}
}

#pragma mark - 钩子安装

static void InstallUIHooks(void) {
    @try {
        Class lab = objc_getClass("UILabel");
        Method m1 = class_getInstanceMethod(lab, @selector(setText:));
        if (m1) {
            IMP orig = method_getImplementation(m1);
            method_setImplementation(m1, imp_implementationWithBlock(^(id self, NSString *t) {
                ((void(*)(id, SEL, NSString*))orig)(self, @selector(setText:), ZhForView(self, t));
            }));
        }
        Method m2 = class_getInstanceMethod(lab, @selector(setAttributedText:));
        if (m2) {
            IMP orig = method_getImplementation(m2);
            method_setImplementation(m2, imp_implementationWithBlock(^(id self, NSAttributedString *a) {
                // 带附件的属性串整串跳过，避免替换正文把图标/徽标抹掉导致该行空白。
                if (HasAttachment(a)) {
                    ((void(*)(id, SEL, id))orig)(self, @selector(setAttributedText:), a);
                    return;
                }
                if (a) {
                    NSString *o = [a string];
                    NSString *n = ZhForView(self, o ?: @"");
                    if (o.length && ![n isEqualToString:o]) {
                        NSMutableAttributedString *mu = [a mutableCopy];
                        [mu replaceCharactersInRange:NSMakeRange(0, [mu length]) withString:n];
                        ((void(*)(id, SEL, id))orig)(self, @selector(setAttributedText:), mu);
                        return;
                    }
                }
                ((void(*)(id, SEL, id))orig)(self, @selector(setAttributedText:), a);
            }));
        }

        Class btn = objc_getClass("UIButton");
        Method m3 = class_getInstanceMethod(btn, @selector(setTitle:forState:));
        if (m3) {
            IMP orig = method_getImplementation(m3);
            method_setImplementation(m3, imp_implementationWithBlock(^(id self, NSString *t, NSUInteger st) {
                ((void(*)(id, SEL, NSString*, NSUInteger))orig)(self, @selector(setTitle:forState:), ZhForView(self, t), st);
            }));
        }

        Class item = objc_getClass("UIBarButtonItem");
        Method m4 = class_getInstanceMethod(item, @selector(setTitle:));
        if (m4) {
            IMP orig = method_getImplementation(m4);
            method_setImplementation(m4, imp_implementationWithBlock(^(id self, NSString *t) {
                ((void(*)(id, SEL, NSString*))orig)(self, @selector(setTitle:), ZhForView(self, t));
            }));
        }

        Class vc = objc_getClass("UIViewController");
        Method m5 = class_getInstanceMethod(vc, @selector(presentViewController:animated:completion:));
        if (m5) {
            IMP orig = method_getImplementation(m5);
            method_setImplementation(m5, imp_implementationWithBlock(^(id self, UIViewController *vc, BOOL anim, void (^comp)(void)) {
                @try { TranslateAlert(self, vc); } @catch (NSException *e) {}
                ((void(*)(id, SEL, UIViewController *, BOOL, void (^)(void)))orig)(self, @selector(presentViewController:animated:completion:), vc, anim, comp);
            }));
        }
        Method m6 = class_getInstanceMethod(vc, @selector(viewDidAppear:));
        if (m6) {
            IMP orig = method_getImplementation(m6);
            method_setImplementation(m6, imp_implementationWithBlock(^(id self, BOOL anim) {
                ((void(*)(id, SEL, BOOL))orig)(self, @selector(viewDidAppear:), anim);
                @try { RescanTargetVC(self); } @catch (NSException *e) {}
            }));
        }
    } @catch (NSException *e) {}
}

__attribute__((constructor))
static void InternalStorageSettings_CNInit(void) {
    // 本体：重绑定内部安装标志函数（orig 槽位仅供 fishhook 回填，本插件不回调）
    static BOOL (*orig_STStorageIsInternalInstall)(void);
    struct rebinding rebindings[1] = {
        {"STStorageIsInternalInstall", hooked_STStorageIsInternalInstall, (void *)&orig_STStorageIsInternalInstall}
    };
    rebind_symbols(rebindings, 1);

    // 汉化：延迟到主队列安装 UI 钩子，避免加载阶段类未就绪
    @try {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            InstallUIHooks();
            static const double delays[4] = {0.5, 1.0, 1.8, 2.8};
            for (int i = 0; i < 4; i++) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{ ScheduledRescan(); });
            }
        });
    } @catch (NSException *e) {}
}
