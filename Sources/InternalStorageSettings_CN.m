// InternalStorageSettings_CN
// 目标进程: com.apple.Preferences
//
// 并入汉化的单文件实现，包含两块互不冲突的逻辑：
//  1) 主功能：fishhook 把 STStorageIsInternalInstall 固定返回 true，
//     让 iPhone 储存空间页显示被隐藏的内部存储/调试详情设置；
//  2) 界面汉化（定向）：只在 STStorage* 存储调试页归属内改写导航按钮/标题/字段行，
//     只对 radar 诊断弹窗改写正文/问句/动作按钮；其余设置面板、其它插件界面原样放行，
//     不改偏好键、字典键、派发选择子与持久化值。
//
// 说明: 本文件不链 CydiaSubstrate，hook 走 Objective-C runtime 方法替换。

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import "fishhook/fishhook.h"

#pragma mark - 主功能：启用隐藏存储设置

static BOOL (*orig_STStorageIsInternalInstall)(void);

static BOOL hooked_STStorageIsInternalInstall(void) {
    return true;
}

#pragma mark - 界面汉化：定向显示层映射

// 向上沿响应链找最近的 UIViewController；遇到导航控制器取其 topViewController。
static UIViewController *NearestVC(id view) {
    @try {
        if (![view isKindOfClass:[UIView class]]) return nil;
        UIResponder *r = (UIResponder *)view;
        while (r) {
            if ([r isKindOfClass:[UINavigationController class]]) {
                UIViewController *top = [(UINavigationController *)r topViewController];
                if (top) return top;
            }
            if ([r isKindOfClass:[UIViewController class]]) return (UIViewController *)r;
            r = [r nextResponder];
        }
    } @catch (NSException *e) {}
    return nil;
}

// 只在系统存储调试页(STStorage* 控制器)归属内改写文本，避免误伤设置里其它插件/面板。
static BOOL IsStorageContext(id view) {
    UIViewController *vc = NearestVC(view);
    if (!vc) return NO;
    NSString *cls = NSStringFromClass([vc class]);
    return [cls hasPrefix:@"STStorage"];
}

// 取当前可见顶层 VC（给无视图归属的 UIBarButtonItem 用）。
static UIViewController *TopVC(void) {
    @try {
        UIApplication *app = [UIApplication sharedApplication];
        UIViewController *top = app.keyWindow.rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
        return top;
    } @catch (NSException *e) { return nil; }
}

static BOOL IsStorageTopVC(void) {
    UIViewController *vc = TopVC();
    if (!vc) return NO;
    return [NSStringFromClass([vc class]) hasPrefix:@"STStorage"];
}

// 弹窗守卫：只改 radar / 存储诊断相关弹窗，其它弹窗一律原样放行。
static BOOL IsRadarText(NSString *s) {
    if (![s isKindOfClass:[NSString class]]) return NO;
    NSString *l = [s lowercaseString];
    return [l containsString:@"radar"] || [l containsString:@"disk space"] ||
           [l containsString:@"proceed"] || [l containsString:@"report attached"];
}

static NSString *Zh(NSString *s) {
    if (![s isKindOfClass:[NSString class]]) return s;
    if (s.length == 0) return s;
    NSString *t = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    // 导航按钮 / 详情页固定标题
    if ([t isEqualToString:@"RADAR"])        return @"诊断报告";
    if ([t isEqualToString:@"INTERNAL ONLY"]) return @"仅内部使用";
    if ([t isEqualToString:@"Media apps"])   return @"媒体应用";

    // 诊断反馈弹窗正文 / 问句段
    if ([t hasPrefix:@"This will generate a radar"])
        return @"这将生成一份附带磁盘空间报告的雷达反馈，准备过程最多可能需要 10 分钟。";
    if ([t hasPrefix:@"Would you like to proceed"])
        return @"是否继续？";

    // 详情页字段行：替换英文标签，保留数值与内部代号（D/S/E/P/FSPRG 不译）
    if ([t hasPrefix:@"Reported"] || [t hasPrefix:@"Calculated"] || [t containsString:@"Size:"]) {
        NSMutableString *m = [t mutableCopy];
        [m replaceOccurrencesOfString:@"Reported :"   withString:@"已上报：" options:0 range:NSMakeRange(0, m.length)];
        [m replaceOccurrencesOfString:@"Reported:"    withString:@"已上报：" options:0 range:NSMakeRange(0, m.length)];
        [m replaceOccurrencesOfString:@"Calculated :"  withString:@"已计算：" options:0 range:NSMakeRange(0, m.length)];
        [m replaceOccurrencesOfString:@"Calculated:"  withString:@"已计算：" options:0 range:NSMakeRange(0, m.length)];
        [m replaceOccurrencesOfString:@"Size:"         withString:@"大小：" options:0 range:NSMakeRange(0, m.length)];
        return m;
    }
    return s;
}

// 弹窗正文常含空行分隔的多段（说明段 + 问句段）。逐段/逐行翻译，
// 保留原有换行与空行结构，避免整段前缀替换吞掉后面的问句段。
static NSString *TranslateMultiline(NSString *msg) {
    if (![msg isKindOfClass:[NSString class]] || msg.length == 0) return msg;
    NSArray<NSString *> *blocks = [msg componentsSeparatedByString:@"\n\n"];
    NSMutableArray<NSString *> *outBlocks = [NSMutableArray array];
    for (NSString *block in blocks) {
        NSArray<NSString *> *lines = [block componentsSeparatedByString:@"\n"];
        NSMutableArray<NSString *> *cnLines = [NSMutableArray array];
        for (NSString *line in lines) [cnLines addObject:Zh(line)];
        [outBlocks addObject:[cnLines componentsJoinedByString:@"\n"]];
    }
    return [outBlocks componentsJoinedByString:@"\n\n"];
}

static void TranslateAlert(id alert) {
    @try {
        Class alertCls = NSClassFromString(@"UIAlertController");
        if (!alertCls || ![alert isKindOfClass:alertCls]) return;
        NSString *title = [alert valueForKey:@"title"];
        NSString *msg   = [alert valueForKey:@"message"];
        // 守卫：非 radar / 存储诊断弹窗原样放行，不动标题、正文与按钮。
        if (!IsRadarText(title) && !IsRadarText(msg)) return;
        NSString *nt = Zh(title);
        NSString *nm = TranslateMultiline(msg);
        if (title && nt && ![nt isEqualToString:title]) [alert setValue:nt forKey:@"title"];
        if (msg   && nm && ![nm isEqualToString:msg])   [alert setValue:nm   forKey:@"message"];
        // 动作按钮：仅在 radar 弹窗内把 OK / Cancel 中文化。
        for (id act in [alert valueForKey:@"actions"]) {
            NSString *at = [act valueForKey:@"title"];
            if (![at isKindOfClass:[NSString class]]) continue;
            NSString *trim = [at stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            if ([trim isEqualToString:@"OK"])           [act setValue:@"好的" forKey:@"title"];
            else if ([trim isEqualToString:@"Cancel"]) [act setValue:@"取消" forKey:@"title"];
        }
    } @catch (NSException *e) {}
}

#pragma mark - 入口

static IMP oSetText = NULL, oSetAttr = NULL, oSetTitle = NULL, oSetBBTitle = NULL, oPresent = NULL;

__attribute__((constructor))
static void InternalStorageSettings_CNInit(void) {
    @try {
        // 1) fishhook：固定返回 true，启用隐藏存储设置
        struct rebinding rebindings[1] = {
            {"STStorageIsInternalInstall", hooked_STStorageIsInternalInstall, (void *)&orig_STStorageIsInternalInstall}
        };
        rebind_symbols(rebindings, 1);

        // 2) 显示层汉化挂钩，延迟到主线程挂载
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            @try {
                Class lab = objc_getClass("UILabel");
                Method m1 = class_getInstanceMethod(lab, @selector(setText:));
                if (m1) {
                    oSetText = method_getImplementation(m1);
                    method_setImplementation(m1, imp_implementationWithBlock(^(id self, NSString *t) {
                        if (!IsStorageContext(self)) {
                            ((void(*)(id, SEL, NSString*))oSetText)(self, @selector(setText:), t);
                            return;
                        }
                        ((void(*)(id, SEL, NSString*))oSetText)(self, @selector(setText:), Zh(t));
                    }));
                }
                Method m2 = class_getInstanceMethod(lab, @selector(setAttributedText:));
                if (m2) {
                    oSetAttr = method_getImplementation(m2);
                    method_setImplementation(m2, imp_implementationWithBlock(^(id self, NSAttributedString *a) {
                        if (!IsStorageContext(self)) {
                            ((void(*)(id, SEL, id))oSetAttr)(self, @selector(setAttributedText:), a);
                            return;
                        }
                        NSString *o = [a string];
                        NSString *n = Zh(o ?: @"");
                        if (a && o && ![n isEqualToString:o]) {
                            NSMutableAttributedString *mu = [a mutableCopy];
                            [mu replaceCharactersInRange:NSMakeRange(0, [mu length]) withString:n];
                            ((void(*)(id, SEL, id))oSetAttr)(self, @selector(setAttributedText:), mu);
                            return;
                        }
                        ((void(*)(id, SEL, id))oSetAttr)(self, @selector(setAttributedText:), a);
                    }));
                }

                Class btn = objc_getClass("UIButton");
                Method m3 = class_getInstanceMethod(btn, @selector(setTitle:forState:));
                if (m3) {
                    oSetTitle = method_getImplementation(m3);
                    method_setImplementation(m3, imp_implementationWithBlock(^(id self, NSString *t, NSUInteger st) {
                        if (!IsStorageContext(self)) {
                            ((void(*)(id, SEL, NSString*, NSUInteger))oSetTitle)(self, @selector(setTitle:forState:), t, st);
                            return;
                        }
                        ((void(*)(id, SEL, NSString*, NSUInteger))oSetTitle)(self, @selector(setTitle:forState:), Zh(t), st);
                    }));
                }

                Class item = objc_getClass("UIBarButtonItem");
                Method m4 = class_getInstanceMethod(item, @selector(setTitle:));
                if (m4) {
                    oSetBBTitle = method_getImplementation(m4);
                    method_setImplementation(m4, imp_implementationWithBlock(^(id self, NSString *t) {
                        if (!IsStorageTopVC()) {
                            ((void(*)(id, SEL, NSString*))oSetBBTitle)(self, @selector(setTitle:), t);
                            return;
                        }
                        ((void(*)(id, SEL, NSString*))oSetBBTitle)(self, @selector(setTitle:), Zh(t));
                    }));
                }

                Class vc = objc_getClass("UIViewController");
                Method m5 = class_getInstanceMethod(vc, @selector(presentViewController:animated:completion:));
                if (m5) {
                    oPresent = method_getImplementation(m5);
                    method_setImplementation(m5, imp_implementationWithBlock(^(id self, UIViewController *vc, BOOL anim, void (^comp)(void)) {
                        @try { if (vc) TranslateAlert(vc); } @catch (NSException *e) {}
                        ((void(*)(id, SEL, UIViewController *, BOOL, void (^)(void)))oPresent)(self, @selector(presentViewController:animated:completion:), vc, anim, comp);
                    }));
                }
            } @catch (NSException *e) {}
        });
    } @catch (NSException *e) {}
}
