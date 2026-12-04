#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.18 补丁：BNArchive 引擎层收口 + 网格点选弹窗 + 守删启发式 + 版本自证。

背景（真机复测 v1.6.17 后）：用户点 ipa/zip 仍无弹窗、解压后原文件仍被删。
/oka-xfer 自证 extPrompt=0 / extNoPath=0 / keepHits=0 = 五条 UI 钩一次都没
触发。静态取证结论：
  1. 宿主文件浏览的两种展示样式（网格/列表）都走
     -[FilesGridViewController collectionView:didSelectItemAtIndexPath:]
     （Blinker 分类提供），不经过 v1.6.16/v1.6.17 钩的任何 selector；
  2. 所有解压最终都建 _TtC9BNArchive26MZAsyncExtractionOperation 并跑
     start→main；该 ObjC 类有 ivar unlinkOnSuccess —— 「解压完删原文件」
     的根因开关，Swift 侧 NSUserDefaults 开关，ObjC 无 setter；
  3. /oka-xfer 无版本字段，用户装的到底是哪版无法自证。

本补丁：
  A. 版本 v1.6.17 → v1.6.18（含头部版本史）。
  B. dlopen BNArchive 后 hook：
     · -[MZAsyncOperation start] / -[MZAsyncExtractionOperation main]
       —— 只做「强制 unlinkOnSuccess=NO」（ivar 直写），不弹窗不拦截，
       不制造 NSOperation 半途而废的挂起风险；
     · -[FilesGridViewController collectionView:didSelectItemAtIndexPath:]
       —— cell.fileName 是压缩包扩展名才弹「是否解压」。
  C. 守删启发式 OkaGuardShouldBlock：确认解压后 180s 内、删除目标是压缩包
     扩展名、且不是用户显式删除（handleDeleteAction:/fileDeleteAction:
     记 bypass，30s 有效）→ 删除通道一律假装成功。
  D. /oka-xfer 加 ver / engStart / engMain / engUnlinkOff / engGrid /
     guardHits 六个自证字段。

锚点全部 count==1 断言；写盘前备份 Tweak.xm.bak-v1618。
"""
import hashlib
import shutil
import sys

TWEAK = "Tweak.xm"

def read(p):
    return open(p, encoding="utf-8").read()

def main():
    s = read(TWEAK)
    orig = s

    def rep(old, new, n=1):
        nonlocal s
        c = s.count(old)
        assert c == n, "锚点命中 %d 次（期望 %d）：%r" % (c, n, old[:90])
        s = s.replace(old, new, n)

    # ---------- A. 版本 ----------
    rep('''//   v1.6.17：修 v1.6.16 的真机实测缺口——「点 ipa / zip 文件」走的不是
//     更多菜单里的解压项，而是 -[FBC handleArchiveAction:]（点文件行的
//     归档总入口），v1.6.16 没 hook 它，于是点压缩包照旧直解压、照旧删
//     原件（keep-set 里没有路径，删除三通道无奇可拦）。本版补上该钩，
//     并用 ivar prominentFile（点文件行时 App 写的当前文件，offset 16）
//     做快照——原来只快照 currentFileWithMoreAction（更多菜单 ivar），
//     这条路根本没有它。''',
'''//   v1.6.17：修 v1.6.16 的真机实测缺口——「点 ipa / zip 文件」走的不是
//     更多菜单里的解压项，而是 -[FBC handleArchiveAction:]（点文件行的
//     归档总入口），v1.6.16 没 hook 它，于是点压缩包照旧直解压、照旧删
//     原件（keep-set 里没有路径，删除三通道无奇可拦）。本版补上该钩，
//     并用 ivar prominentFile（点文件行时 App 写的当前文件，offset 16）
//     做快照——原来只快照 currentFileWithMoreAction（更多菜单 ivar），
//     这条路根本没有它。
//   v1.6.18：v1.6.17 装机后真机复测**仍然**无弹窗、仍删原文件（/oka-xfer
//     extPrompt=0/extNoPath=0/keepHits=0 三个计数全 0 = UI 钩一次未触发）。
//     静态取证：宿主两种展示样式（网格/列表）的点选都走
//     -[FilesGridViewController collectionView:didSelectItemAtIndexPath:]
//     （Blinker 分类），不经过任何已钩 selector；且解压引擎是独立框架
//     BNArchive——所有入口最终都建 _TtC9BNArchive26
//     MZAsyncExtractionOperation 跑 start→main，删原文件的根因开关是它的
//     ivar unlinkOnSuccess（Swift NSUserDefaults 扩展，ObjC 无 setter）。
//     本版三层收口：①引擎 start/main 强制 unlinkOnSuccess=NO（不弹窗、
//     不拦流程，无 NSOperation 挂起风险）；②网格点选钩按 cell.fileName
//     扩展名弹「是否解压」；③守删启发式——确认解压后 180s 内删除目标是
//     压缩包扩展名且非用户显式删除 → 删除通道假装成功。另加 /oka-xfer
//     的 ver 字段，装机排错第一眼即可确认跑的是哪一版。''')

    rep('#define OKA_BUILD_TAG @"v1.6.17"',
        '#define OKA_BUILD_TAG @"v1.6.18"')

    rep('//  六、v1.6.16 起用户增强二：解压先问 + 保留原文件（v1.6.17 补点文件入口）',
        '//  六、v1.6.16 起用户增强二：解压先问 + 保留原文件（v1.6.18 引擎层收口）')

    # ---------- 全局计数器与常量 ----------
    rep('''static const NSTimeInterval kOkaKeepTTL = 300.0;''',
        '''static const NSTimeInterval kOkaKeepTTL = 300.0;
// v1.6.18：确认解压后守删启发式的时间窗。宽于 keep-set TTL 无意义——
// 引擎的 unlinkOnSuccess 删除发生在解压成功那一刻，窗口够覆盖「解压→
// 成功回调→删原文件」整条链路即可；取 180s 是给大压缩包留余量。
static const NSTimeInterval kOkaGuardWindow = 180.0;
// v1.6.18：用户显式删除的 bypass 记录有效期。handleDeleteAction: /
// fileDeleteAction: 命中时写下用户当次要删的路径，守删启发式见到同一路径
// 在有效期内放行——否则「刚解压完一个包，顺手删掉另一个压缩包」会被误拦。
static const NSTimeInterval kOkaBypassTTL = 30.0;''')

    rep('''static NSTimeInterval gExtConfirmedAt = -1e9;''',
        '''static NSTimeInterval gExtConfirmedAt = -1e9;
// v1.6.18 引擎层与守删启发式自证计数（/oka-xfer）
static NSInteger gEngStartCount   = 0;   // MZAsyncOperation.start 命中（提取操作）
static NSInteger gEngMainCount    = 0;   // MZAsyncExtractionOperation.main 命中
static NSInteger gEngUnlinkOffCount = 0; // unlinkOnSuccess ivar 被强制 NO 的次数
static NSInteger gEngGridTapCount = 0;   // FilesGridViewController didSelectItem 命中
static NSInteger gGuardHitCount   = 0;   // 守删启发式拦下的删除次数
static NSString *gOkaUserDeleteBypass = nil;  // 用户显式删除的路径（短期放行）
static NSTimeInterval gOkaBypassAt = -1e9;     // 上者的写入时刻''')

    # ---------- 引擎层代码块 ----------
    rep('''static void OkaSnapshotProminentFile(id self) {
    NSString *p = OkaPathFromFileObject(OkaReadIvar(self, "prominentFile"));
    if (p.length) gOkaMoreFilePath = p;
}
''',
'''static void OkaSnapshotProminentFile(id self) {
    NSString *p = OkaPathFromFileObject(OkaReadIvar(self, "prominentFile"));
    if (p.length) gOkaMoreFilePath = p;
}

// ===========================================================================
// 六之补、v1.6.18：BNArchive 引擎层收口 + 网格点选弹窗 + 守删启发式
// ===========================================================================
// 【为什么补引擎层】（v1.6.17 装机复测取证，非猜测）
//   ① 用户点 ipa/zip 无弹窗、照删：/oka-xfer 的 extPrompt/extNoPath/keepHits
//      三个计数全 0 —— v1.6.16/v1.6.17 钩的五条 UI selector 一次都没触发。
//      静态分析：宿主文件浏览的网格/列表两种样式，点选统一走
//      -[FilesGridViewController collectionView:didSelectItemAtIndexPath:]
//      （Blinker 分类提供），FilesBrowserController 自己没有任何
//      didSelect 方法——v1.6.17 以为「点文件行走 handleArchiveAction:」，
//      那个 selector 只被更多菜单构造器引用，点选路径根本不经过它。
//   ② 删除是引擎行为：所有解压入口最终建
//      _TtC9BNArchive26MZAsyncExtractionOperation 并跑 start→main；删原
//      文件的开关是该实例的 ivar unlinkOnSuccess（Swift NSUserDefaults
//      扩展属性，ObjC 侧无 setter，只能按偏移写）。
//
// 【为什么引擎钩只置开关、不拦流程】
//   NSOperation 的异步语义：在 start/main 里拒绝调用原实现会让 operation
//   永远停在 ready 状态，NSOperationQueue 跟着挂起。引擎层因此只做
//   「哑改造」——强制 unlinkOnSuccess=NO，让原本要被删的原文件活下来，
//   不碰执行流。拦截弹窗放在 UI 层（网格点选钩），取消就真的什么都不跑。
//
// 【守删启发式的口径与误伤边界】
//   keep-set 依赖 UI 钩给出原文件路径；网格点选拿不到全路径（cell 只有
//   fileName）。启发式兜底：确认过解压（extOK/宽限）后 kOkaGuardWindow
//   秒内，删除目标是压缩包扩展名、且路径不在用户显式删除 bypass 名单
//   （30s 有效）里 → 删除通道一律假装成功。误伤面：「解压确认后 180s 内
//   用户亲手删另一个压缩包」——由 bypass 机制兜；真被误拦也只是「暂时
//   删不掉」，文件还在，窗口过后可再删，比原文件被静默删掉可接受。
// ---------------------------------------------------------------------------

// 压缩包扩展名判定。认结构不枚举合法值——按扩展名集合判，集合宁宽勿窄
// （漏一个扩展名 = 那一类文件的守删失效）。
static BOOL OkaLooksLikeArchivePath(NSString *p) {
    if (![p isKindOfClass:[NSString class]] || !p.length) return NO;
    static NSSet *exts = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        exts = [NSSet setWithObjects:@"zip", @"ipa", @"rar", @"7z", @"tar", @"gz",
                @"tgz", @"bz2", @"tbz", @"xz", @"txz", @"jar", @"war", @"apk",
                @"z", @"lz4", @"bz", @"cpio", @"iso", nil];
    });
    return [exts containsObject:[p pathExtension].lowercaseString];
}

// 最上层可视 VC（弹确认窗用）。presentedViewController / Nav / Tab 逐层
// 往下钻；取不到就不弹（文件比一次点击重要）。
static UIViewController *OkaTopViewController(void) {
    UIViewController *vc = KeyWindow().rootViewController;
    NSInteger guard = 0;
    while (vc && guard++ < 16) {
        if (vc.presentedViewController) { vc = vc.presentedViewController; continue; }
        if ([vc isKindOfClass:NSClassFromString(@"UINavigationController")]) {
            UIViewController *top = [(UINavigationController *)vc topViewController];
            if (top && top != vc) { vc = top; continue; }
        }
        if ([vc isKindOfClass:NSClassFromString(@"UITabBarController")]) {
            UIViewController *sel = [(UITabBarController *)vc selectedViewController];
            if (sel && sel != vc) { vc = sel; continue; }
        }
        break;
    }
    return [vc isKindOfClass:[UIViewController class]] ? vc : nil;
}

// 强制 unlinkOnSuccess=NO（v1.6.18 守原文件的根因落点）。
// obc ivar 偏移用运行期 class_getInstanceVariable/ivar_getOffset 取——
// Swift 类的 ivar 表带 tag 且布局版本相关，硬编码偏移等于下次换编译
// 选项就静默失效。写成功（或本来就是 NO）都返回 YES；类里没这个 ivar
// 才返回 NO（那意味着框架换版，自证计数 engUnlinkOff 会停在 0）。
static BOOL OkaForceNoUnlink(id op) {
    if (!op) return NO;
    Ivar iv = class_getInstanceVariable(object_getClass(op), "unlinkOnSuccess");
    if (!iv) return NO;
    uint8_t *raw = (uint8_t *)(void *)op + ivar_getOffset(iv);
    if (*raw) {
        *raw = 0;
        dispatch_sync(OkaSyncQueue(), ^{ gEngUnlinkOffCount++; });
    }
    return YES;
}

// 守删启发式：这一次删除是否该拦（v1.6.18）。
// 与 keep-set 的关系：keep-set 是精确路径保护（UI 钩给了路径的场景），
// 启发式是扩展名+时间窗的粗保护（拿不到路径时的兜底）。两者独立判定，
// 任一命中即拦。
static BOOL OkaGuardShouldBlock(NSString *p) {
    if (!gEnableKeepArchive) return NO;
    if (!OkaLooksLikeArchivePath(p)) return NO;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - gExtConfirmedAt > kOkaGuardWindow) return NO;   // 没有「刚确认过解压」
    if (gOkaUserDeleteBypass.length && [p isEqualToString:gOkaUserDeleteBypass]
        && now - gOkaBypassAt < kOkaBypassTTL) return NO;    // 用户显式删过这条
    return YES;
}

// 记录用户显式删除意图（供守删启发式 bypass）。
static void OkaNoteUserDelete(void) {
    gOkaUserDeleteBypass = [gOkaMoreFilePath copy];
    gOkaBypassAt = [NSDate timeIntervalSinceReferenceDate];
}

// ---- 引擎入口一：-[MZAsyncOperation start]（BNArchive 基类）----
// start 是 NSOperationQueue 对异步 operation 的调用入口，提取与压缩操作
// 都从这进。只对提取操作置 unlinkOnSuccess=NO；压缩（MZAsyncCompression-
// Operation）不碰。不拦流程 → 无挂起风险。
static void (*orig_mzStart)(id, SEL);
static void my_mzStart(id self, SEL _cmd) {
    Class extCls = NSClassFromString(@"_TtC9BNArchive26MZAsyncExtractionOperation");
    if (extCls && [self isKindOfClass:extCls]) {
        dispatch_sync(OkaSyncQueue(), ^{ gEngStartCount++; });
        if (gEnableKeepArchive) OkaForceNoUnlink(self);
    }
    orig_mzStart(self, _cmd);
}

// ---- 引擎入口二：-[MZAsyncExtractionOperation main] ----
// 有些代码路径直接操作 main（或 start 内部再转一手）。这里再置一次开关：
// 幂等，且覆盖「start 之前 flag 被拷进闭包、main 里又读一次」的版本。
// 同样不拦流程。
static void (*orig_mzMain)(id, SEL);
static void my_mzMain(id self, SEL _cmd) {
    dispatch_sync(OkaSyncQueue(), ^{ gEngMainCount++; });
    if (gEnableKeepArchive) OkaForceNoUnlink(self);
    orig_mzMain(self, _cmd);
}

// ---- 点选收口：-[FilesGridViewController collectionView:didSelectItemAtIndexPath:] ----
// 宿主网格/列表两种展示样式的点选总入口（静态取证：FBC 自身没有任何
// didSelect，Blinker 分类把 didSelect 挂在 FilesGridViewController 上）。
// 只对压缩包弹窗——cell.fileName（ObjC 属性）看扩展名；拿不到名字或不是
// 压缩包 → 原样放行（图片/视频/文本的点击绝不能被打扰）。
static void (*orig_gridSelect)(id, SEL, id, id);
static void my_gridSelect(id self, SEL _cmd, id cv, id indexPath) {
    if (!gEnableArchivePrompt) { orig_gridSelect(self, _cmd, cv, indexPath); return; }
    NSString *name = nil;
    @try {
        SEL fs = NSSelectorFromString(@"fileName");
        id cell = ((id (*)(id, SEL, id))objc_msgSend)(cv,
                                                     @selector(cellForItemAtIndexPath:),
                                                     indexPath);
        if (cell && [cell respondsToSelector:fs]) {
            id n = ((id (*)(id, SEL))objc_msgSend)(cell, fs);
            if ([n isKindOfClass:[NSString class]]) name = (NSString *)n;
        }
    } @catch (NSException *e) { name = nil; }
    dispatch_sync(OkaSyncQueue(), ^{ gEngGridTapCount++; });
    if (!name.length || !OkaLooksLikeArchivePath(name)) {
        orig_gridSelect(self, _cmd, cv, indexPath);
        return;
    }
    OkaMaybeConfirmExtract(OkaTopViewController(),
                           ^{ orig_gridSelect(self, _cmd, cv, indexPath); });
}
''')

    # ---------- 显式删除钩：加 bypass ----------
    rep('''static void (*orig_handleDelete)(id, SEL, id);
static void my_handleDelete(id self, SEL _cmd, id sender) {
    OkaKeepRemove(gOkaMoreFilePath);
    orig_handleDelete(self, _cmd, sender);
}
static void (*orig_fileDelete)(id, SEL, id);
static void my_fileDelete(id self, SEL _cmd, id sender) {
    OkaKeepRemove(gOkaMoreFilePath);
    orig_fileDelete(self, _cmd, sender);
}''',
'''static void (*orig_handleDelete)(id, SEL, id);
static void my_handleDelete(id self, SEL _cmd, id sender) {
    OkaKeepRemove(gOkaMoreFilePath);
    OkaNoteUserDelete();   // v1.6.18：记 bypass，别让守删启发式误伤用户自己删的包
    orig_handleDelete(self, _cmd, sender);
}
static void (*orig_fileDelete)(id, SEL, id);
static void my_fileDelete(id self, SEL _cmd, id sender) {
    OkaKeepRemove(gOkaMoreFilePath);
    OkaNoteUserDelete();   // v1.6.18：同上
    orig_fileDelete(self, _cmd, sender);
}''')

    # ---------- 删除四通道：加守删启发式 ----------
    rep('''static BOOL my_nsfm_removePath(id self, SEL _cmd, NSString *p, NSError **err) {
    if (gEnableKeepArchive && [p isKindOfClass:[NSString class]] && OkaKeepHit(p))
        return YES;   // 不删，也不写 error：调用方按成功处理
    return orig_nsfm_removePath(self, _cmd, p, err);
}''',
'''static BOOL my_nsfm_removePath(id self, SEL _cmd, NSString *p, NSError **err) {
    if (gEnableKeepArchive && [p isKindOfClass:[NSString class]]) {
        if (OkaKeepHit(p)) return YES;   // 不删，也不写 error：调用方按成功处理
        if (OkaGuardShouldBlock(p)) {
            dispatch_sync(OkaSyncQueue(), ^{ gGuardHitCount++; });
            return YES;
        }
    }
    return orig_nsfm_removePath(self, _cmd, p, err);
}''')

    rep('''static BOOL my_nsfm_removeURL(id self, SEL _cmd, NSURL *u, NSError **err) {
    if (gEnableKeepArchive && [u isKindOfClass:[NSURL class]]) {
        NSString *p = [u path];
        if (p.length && OkaKeepHit(p)) return YES;
    }
    return orig_nsfm_removeURL(self, _cmd, u, err);
}''',
'''static BOOL my_nsfm_removeURL(id self, SEL _cmd, NSURL *u, NSError **err) {
    if (gEnableKeepArchive && [u isKindOfClass:[NSURL class]]) {
        NSString *p = [u path];
        if (p.length) {
            if (OkaKeepHit(p)) return YES;
            if (OkaGuardShouldBlock(p)) {
                dispatch_sync(OkaSyncQueue(), ^{ gGuardHitCount++; });
                return YES;
            }
        }
    }
    return orig_nsfm_removeURL(self, _cmd, u, err);
}''')

    rep('''static int my_unlink(const char *path) {
    if (gEnableKeepArchive && path) {
        NSString *p = [NSString stringWithUTF8String:path];
        if (p.length && OkaKeepHit(p)) return 0;
    }
    return orig_unlink(path);
}''',
'''static int my_unlink(const char *path) {
    if (gEnableKeepArchive && path) {
        NSString *p = [NSString stringWithUTF8String:path];
        if (p.length) {
            if (OkaKeepHit(p)) return 0;
            if (OkaGuardShouldBlock(p)) {
                dispatch_sync(OkaSyncQueue(), ^{ gGuardHitCount++; });
                return 0;
            }
        }
    }
    return orig_unlink(path);
}''')

    rep('''static int my_unlinkat(int fd, const char *path, int flags) {
    if (gEnableKeepArchive && path) {
        NSString *p = [NSString stringWithUTF8String:path];
        if (p.length && OkaKeepHit(p)) return 0;
    }
    return orig_unlinkat(fd, path, flags);
}''',
'''static int my_unlinkat(int fd, const char *path, int flags) {
    if (gEnableKeepArchive && path) {
        NSString *p = [NSString stringWithUTF8String:path];
        if (p.length) {
            if (OkaKeepHit(p)) return 0;
            if (OkaGuardShouldBlock(p)) {
                dispatch_sync(OkaSyncQueue(), ^{ gGuardHitCount++; });
                return 0;
            }
        }
    }
    return orig_unlinkat(fd, path, flags);
}''')

    # ---------- /oka-xfer 自证字段 ----------
    rep('''    [d setObject:(root ? NSStringFromClass([root class]) : @"(nil)") forKey:@"rootVC"];''',
'''    // v1.6.18：版本与引擎层自证。ver 是装机排错第一眼——v1.6.16/v1.6.17
    // 装着的设备行为不会变，用户说「没弹窗」时先确认这里是不是 v1.6.18。
    // engStart/engMain = 引擎钩是否活着（提取操作进来几次）；
    // engUnlinkOff = unlinkOnSuccess 被置 NO 几次（0 = 框架换版/没生效）；
    // engGrid = 网格点选钩命中几次（含非压缩包）；guardHits = 守删启发式
    // 拦下几次（>0 = 原文件确实被保护过）。
    [d setObject:OKA_BUILD_TAG forKey:@"ver"];
    [d setObject:[NSNumber numberWithInteger:gEngStartCount] forKey:@"engStart"];
    [d setObject:[NSNumber numberWithInteger:gEngMainCount] forKey:@"engMain"];
    [d setObject:[NSNumber numberWithInteger:gEngUnlinkOffCount] forKey:@"engUnlinkOff"];
    [d setObject:[NSNumber numberWithInteger:gEngGridTapCount] forKey:@"engGrid"];
    [d setObject:[NSNumber numberWithInteger:gGuardHitCount] forKey:@"guardHits"];
    [d setObject:(root ? NSStringFromClass([root class]) : @"(nil)") forKey:@"rootVC"];''')

    # ---------- 注册区 ----------
    rep('''        // ---- v1.6.16 B2：删除通道拦 keep-set ----''',
'''        // ---- v1.6.18：BNArchive 引擎层 + 网格点选收口 ----
        // v1.6.17 装机复测取证：点选走 FilesGridViewController 的 didSelect
        // （Blinker 分类），UI 五钩一条都没触发；删除根因在引擎 ivar
        // unlinkOnSuccess。三层收口见「六之补」注释。
        {
            // BNArchive 是嵌入式独立框架，ctor 时刻可能还没加载：先 dlopen
            // 再查类。三条路依次试（privateFrameworks 绝对路径最可靠）。
            NSString *bnp = [NSString stringWithFormat:@"%@/BNArchive.framework/BNArchive",
                             [NSBundle mainBundle].privateFrameworksPath];
            void *bnh = dlopen(bnp.UTF8String, RTLD_LAZY);
            if (!bnh) bnh = dlopen("@rpath/BNArchive.framework/BNArchive", RTLD_LAZY);
            if (!bnh) bnh = dlopen("Frameworks/BNArchive.framework/BNArchive", RTLD_LAZY);

            Class mzBase = LookupClass(@"_TtC9BNArchive16MZAsyncOperation",
                                       @"BNArchive.MZAsyncOperation");
            if (mzBase) {
                HookInstanceMethod(mzBase, @selector(start),
                                   (IMP)my_mzStart, (void **)&orig_mzStart,
                                   "-[MZAsyncOperation start]（BNArchive 操作入口）");
            }
            Class mzExt = LookupClass(@"_TtC9BNArchive26MZAsyncExtractionOperation",
                                      @"BNArchive.MZAsyncExtractionOperation");
            if (mzExt) {
                HookInstanceMethod(mzExt, @selector(main),
                                   (IMP)my_mzMain, (void **)&orig_mzMain,
                                   "-[MZAsyncExtractionOperation main]");
            }
            if (gEnableArchivePrompt) {
                Class gridCls = LookupClass(@"_TtC7Blinker23FilesGridViewController",
                                            @"Blinker.FilesGridViewController");
                if (gridCls) {
                    HookInstanceMethod(gridCls,
                                       NSSelectorFromString(@"collectionView:didSelectItemAtIndexPath:"),
                                       (IMP)my_gridSelect, (void **)&orig_gridSelect,
                                       "-[FilesGridViewController collectionView:didSelectItemAtIndexPath:]");
                }
            }
        }

        // ---- v1.6.16 B2：删除通道拦 keep-set ----''')

    assert s != orig, "没有任何改动"
    shutil.copyfile(TWEAK, "Tweak.xm.bak-v1618")
    with open(TWEAK, "w", encoding="utf-8", newline="") as f:
        f.write(s)
    print("OK sha256:", hashlib.sha256(s.encode("utf-8")).hexdigest()[:16],
          "bytes:", len(s.encode("utf-8")))

if __name__ == "__main__":
    main()