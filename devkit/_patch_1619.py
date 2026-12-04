#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.19 补丁：系统层解压确认，彻底不依赖 Blinker 主程序类名。

所有锚点必须恰好命中 1 次，否则不写盘。备份 Tweak.xm.bak-v1619（不入库）。
"""
import io
import os
import shutil
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "Tweak.xm")

PATCHES = []


def add(name, old, new):
    PATCHES.append((name, old, new))


# ---- 1) 版本史 + 版本号 ----
add("版本史",
    "//   build.sh 有一条判据查它（buildTagMatch），漏改直接构建失败。\n#define OKA_BUILD_TAG @\"v1.6.18\"",
    """//   v1.6.19：v1.6.18 装机后 /oka-xfer 实锤 engStart=2 / engMain=2
//     （BNArchive 解压 operation 确实跑了），而 engGrid=0、extPrompt=0、
//     extNoPath=0、keepHits=0 —— 三轮复测同一形态：所有 _TtC7Blinker*
//     主程序类上的钩一次都没触发，AVAudioSession（系统类）与 BNArchive
//     （独立框架）上的钩却都活着。设备上的 Blinker 主程序 build 与分析
//     样本不同，按 mangled 类名挂的任何钩都会挂空。
//     本版把「是否解压」提示改挂系统 Foundation 类
//     -[NSOperationQueue addOperation:]：BNArchive 的 MZOperationQueueManager
//     持有 NSOperationQueue，二进制 __objc_selrefs 里 addOperation: 实证存在；
//     且 operation 尚未入队时不调 orig = 真正「什么都不做」，不会像拦
//     start/main 那样让 NSOperationQueue 挂死。Blinker 类钩全部保留（无害，
//     且提供类名命中自证），但不再是弹窗的必经路径。
//     同时修 v1.6.18 的一个判据 bug：OkaForceNoUnlink 原用 if (*raw) 计数，
//     unlinkOnSuccess 默认 NO 时 engUnlinkOff 永远 0，自证失真；改为无条件
//     写 0 + 独立 engUnlinkSeen 计数，一次分清「找不到 ivar」与「原值是 0」。
//   build.sh 有一条判据查它（buildTagMatch），漏改直接构建失败。
#define OKA_BUILD_TAG @"v1.6.19\"""")

# ---- 2) 新常量 / 全局计数 ----
add("全局计数",
    'static NSString *gOkaMoreFilePath = nil;   // 打开「更多」菜单时快照的当前文件路径\n',
    '''static NSString *gOkaMoreFilePath = nil;   // 打开「更多」菜单时快照的当前文件路径

// ---- v1.6.19 系统层解压确认自证计数（/oka-xfer） ----
static void (*orig_qAddOperation)(id, SEL, id) = NULL;
static NSInteger gQHookOK      = 0;   // NSOperationQueue 钩注册成功（orig 指针非空）
static NSInteger gQAddSeen     = 0;   // addOperation: 被调用总数
static NSInteger gQExtractSeen = 0;   // 目标 op = MZAsyncExtractionOperation 的次数
static NSInteger gQPrompt      = 0;   // 弹了几次确认框
static NSInteger gQOK          = 0;   // 确认解压几次
static NSInteger gQCancel      = 0;   // 取消几次
static NSInteger gQNoVC        = 0;   // 拿不到顶层 VC、兜底放行几次
static NSInteger gQGrace       = 0;   // 宽限内直接放行几次
static NSInteger gQClsFBC      = 0;   // NSClassFromString(FBC mangled) 命中
static NSInteger gQClsGrid     = 0;   // NSClassFromString(GridVC mangled) 命中
static NSInteger gQClsExt      = 0;   // NSClassFromString(ExtractionOperation) 命中
static NSInteger gEngUnlinkSeenCount = 0;  // 找到 unlinkOnSuccess ivar 的次数
static NSInteger gQStartUnconfirmed = 0;   // start 触发时队列钩从未命中（自证「直接 start」路径）
static NSTimeInterval gQDeclinedAt = -1e9;
static NSMutableArray *gQPendingOps = nil;  // 待决 @[queue, op]
static BOOL gQPromptShowing = NO;
// 用户取消后同一批后续 operation 的收拢窗口（毫秒级同批 add，2s 足够）；
// 超过窗口的新点击照常弹窗，不会把用户后来点的另一个包静默丢掉。
static const NSTimeInterval kOkaQBatchWindow = 2.0;
''')

# ---- 3a) my_mzStart 自证：队列钩从未命中却进了 start = 直接 start 路径 ----
add("start 自证",
    '''    if (extCls && [self isKindOfClass:extCls]) {
        dispatch_sync(OkaSyncQueue(), ^{ gEngStartCount++; });
        if (gEnableKeepArchive) OkaForceNoUnlink(self);
    }''',
    '''    if (extCls && [self isKindOfClass:extCls]) {
        dispatch_sync(OkaSyncQueue(), ^{
            gEngStartCount++;
            // 若 addOperation: 钩一次都没命中却跑到了 start，说明该 build
            // 绕过了队列（直接 [op start]）。此时无法在不挂死队列的前提下
            // 拦截，但这个计数能让下一轮装机一次定位，不必再猜。
            if (gQAddSeen == 0) gQStartUnconfirmed++;
        });
        if (gEnableKeepArchive) OkaForceNoUnlink(self);
    }''')

# ---- 3) 修 OkaForceNoUnlink 的计数语义 ----
add("unlink 计数",
    '''    uint8_t *raw = (uint8_t *)(__bridge void *)op + ivar_getOffset(iv);
    if (*raw) {
        *raw = 0;
        dispatch_sync(OkaSyncQueue(), ^{ gEngUnlinkOffCount++; });
    }
    return YES;''',
    '''    uint8_t *raw = (uint8_t *)(__bridge void *)op + ivar_getOffset(iv);
    uint8_t old = *raw;
    *raw = 0;   // 无条件写 NO：原值本来是 NO 时也要算「已置成功」
    dispatch_sync(OkaSyncQueue(), ^{
        gEngUnlinkSeenCount++;
        if (old) gEngUnlinkOffCount++;   // 记录「原本是 YES、被改掉」的次数
    });
    return YES;''')

# ---- 4) 系统层队列钩函数块（插在点选收口注释前） ----
add("队列钩函数块",
    '// ---- 点选收口：-[FilesGridViewController collectionView:didSelectItemAtIndexPath:] ----',
    r'''// ===========================================================================
// 六之补二、v1.6.19：系统层解压确认（不再依赖任何 Blinker 主程序类）
// ===========================================================================
// 三轮真机复测（v1.6.16 / v1.6.17 / v1.6.18）同一个形态：_TtC7Blinker* 类
// 上的 UI 钩计数恒 0，AVAudioSession（系统类）与 BNArchive（独立框架）上的
// 钩都活着。v1.6.18 的 /oka-xfer 实锤 engStart=2 / engMain=2（解压 operation
// 确实跑了）、engGrid=0 / extPrompt=0。结论：设备上的 Blinker 主程序 build
// 与分析样本不同，按 mangled 类名挂的钩全挂空；但 BNArchive 的 operation
// 必经 NSOperationQueue -addOperation:（二进制 selrefs 实证）。这是系统
// Foundation 类，类名恒定；且 operation 尚未入队时不调 orig = 真正
// 「什么都不做」，不会像拦 start/main 那样让队列挂死。
// ===========================================================================

// 从解压 operation 猜原文件路径（拿不到返回 nil，不阻塞功能）。
// mzFile 是 Swift 类型，可能是 struct —— object_getIvar 对它返回的是把
// 非对象内存当 id 解释，后续 respondsToSelector: 会直接崩且 @try 抓不住。
// 所以先按 ivar 类型编码过滤：只处理 '@' 开头的 ObjC 对象类型。
static NSString *OkaPathFromExtractionOp(id op) {
    if (!op) return nil;
    @try {
        Ivar iv = class_getInstanceVariable(object_getClass(op), "mzFile");
        const char *enc = iv ? ivar_getTypeEncoding(iv) : NULL;
        if (!enc || enc[0] != '@') return nil;   // struct / 标量一律不碰
        id f = object_getIvar(op, iv);
        if (![f isKindOfClass:[NSObject class]]) return nil;
        NSString *p = OkaPathFromFileObject(f);
        if (p.length) return p;
        for (NSString *sel in @[@"name", @"fileName", @"path"]) {
            SEL s = NSSelectorFromString(sel);
            if ([f respondsToSelector:s]) {
                id v = ((id (*)(id, SEL))objc_msgSend)(f, s);
                if ([v isKindOfClass:[NSString class]] && [v length]) return v;
            }
        }
    } @catch (NSException *e) { }
    return nil;
}

// 取出待决批次并决定命运。必须在 OkaSyncQueue 之外调 orig / OkaKeepAdd
// （OkaKeepAdd 自己也 dispatch_sync 到同一串行队列，套进去会死锁）。
static void OkaQDecide(BOOL proceed) {
    __block NSArray *batch = nil;
    dispatch_sync(OkaSyncQueue(), ^{
        batch = [(gQPendingOps ?: @[]) copy];
        [gQPendingOps removeAllObjects];
        gQPromptShowing = NO;
    });
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (proceed) {
        gExtConfirmedAt = now;
        gExtOKCount++;
        dispatch_sync(OkaSyncQueue(), ^{ gQOK++; });
        for (NSArray *pair in batch) {
            id op = pair[1];
            NSString *p = OkaPathFromExtractionOp(op);
            if (p.length) { OkaKeepAdd(p); gOkaMoreFilePath = p; }
            orig_qAddOperation(pair[0], @selector(addOperation:), op);
        }
    } else {
        gExtCancelCount++;
        dispatch_sync(OkaSyncQueue(), ^{ gQCancel++; gQDeclinedAt = now; });
        // 丢弃：operation 从未入队，解压不发生，原文件原地不动
    }
}

static void OkaQShowPrompt(void) {
    UIViewController *vc = OkaTopViewController();
    if (![vc isKindOfClass:[UIViewController class]]) {
        dispatch_sync(OkaSyncQueue(), ^{ gQNoVC++; });
        OkaQDecide(YES);   // 弹不出来就放行，绝不静默吞掉用户要的解压
        return;
    }
    __block NSString *name = nil;
    dispatch_sync(OkaSyncQueue(), ^{
        for (NSArray *pair in (gQPendingOps ?: @[])) {
            NSString *p = OkaPathFromExtractionOp(pair[1]);
            if (p.length) { name = p.lastPathComponent; break; }
        }
    });
    dispatch_sync(OkaSyncQueue(), ^{ gQPrompt++; });
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:
            [NSString stringWithFormat:@"是否解压「%@」？", name ?: @"压缩包"]
                         message:@"点「解压」后开始解压，原文件会留在同一目录。\n\n"
                                 @"（本提示由 WiFi 传输插件提供）"
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"解压"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { OkaQDecide(YES); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消"
                                           style:UIAlertActionStyleCancel
                                         handler:^(UIAlertAction *a) { OkaQDecide(NO); }]];
    [vc presentViewController:ac animated:YES completion:nil];
}

static void my_qAddOperation(id self, SEL _cmd, id op) {
    Class extCls = NSClassFromString(@"_TtC9BNArchive26MZAsyncExtractionOperation");
    dispatch_sync(OkaSyncQueue(), ^{ gQAddSeen++; });
    // 非目标 operation、提示关闭、框架类没找到：一律原样放行。
    if (!gEnableArchivePrompt || !extCls || ![op isKindOfClass:extCls]) {
        orig_qAddOperation(self, _cmd, op);
        return;
    }
    dispatch_sync(OkaSyncQueue(), ^{ gQExtractSeen++; });
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - gExtConfirmedAt < kOkaExtConfirmGrace) {
        dispatch_sync(OkaSyncQueue(), ^{ gQGrace++; });
        orig_qAddOperation(self, _cmd, op);
        return;
    }
    if (now - gQDeclinedAt < kOkaQBatchWindow) return;  // 刚取消的同一批，一并丢弃
    __block BOOL needPrompt = NO;
    dispatch_sync(OkaSyncQueue(), ^{
        if (!gQPendingOps) gQPendingOps = [NSMutableArray array];
        [gQPendingOps addObject:@[self, op]];   // 数组持有 queue 与 operation
        if (!gQPromptShowing) { gQPromptShowing = YES; needPrompt = YES; }
    });
    if (needPrompt) {
        if ([NSThread isMainThread]) OkaQShowPrompt();
        else dispatch_async(dispatch_get_main_queue(), ^{ OkaQShowPrompt(); });
    }
}

// ---- 点选收口：-[FilesGridViewController collectionView:didSelectItemAtIndexPath:] ----''')

# ---- 5) 注册块 ----
add("注册块",
    '        // ---- v1.6.16 B2：删除通道拦 keep-set ----',
    '''        // ---- v1.6.19：系统层解压确认（唯一必经路径，不依赖 Blinker 类名） ----
        // 类名命中自证：FBC / GridVC 为 0 而 ExtractionOperation 为 1，
        // 就实锤「设备上的 Blinker 主程序 build 与分析样本不同」。
        gQClsFBC  = NSClassFromString(FILESBROWSER_CLASS_MANGLED) ? 1 : 0;
        gQClsGrid = NSClassFromString(@"_TtC7Blinker23FilesGridViewController") ? 1 : 0;
        gQClsExt  = NSClassFromString(@"_TtC9BNArchive26MZAsyncExtractionOperation") ? 1 : 0;
        HookInstanceMethod([NSOperationQueue class], @selector(addOperation:),
                           (IMP)my_qAddOperation, (void **)&orig_qAddOperation,
                           "-[NSOperationQueue addOperation:]（v1.6.19 系统层解压确认）");
        gQHookOK = orig_qAddOperation ? 1 : 0;

        // ---- v1.6.16 B2：删除通道拦 keep-set ----''')

# ---- 6) /oka-xfer 字段 ----
add("自证字段",
    '    [d setObject:(root ? NSStringFromClass([root class]) : @"(nil)") forKey:@"rootVC"];',
    '''    // v1.6.19 系统层解压确认自证。装机后先看 qHook（1 = 钩挂上了），
    // 再看 qSeen（addOperation 被调用过没）/ qExtract（认出解压 operation 没）
    // / qPrompt（弹了没）。clsFBC / clsGrid / clsExt 用来一次判定
    // 「设备上的 Blinker 主程序 build 与分析样本是否一致」。
    [d setObject:[NSNumber numberWithInteger:gQHookOK] forKey:@"qHook"];
    [d setObject:[NSNumber numberWithInteger:gQAddSeen] forKey:@"qSeen"];
    [d setObject:[NSNumber numberWithInteger:gQExtractSeen] forKey:@"qExtract"];
    [d setObject:[NSNumber numberWithInteger:gQPrompt] forKey:@"qPrompt"];
    [d setObject:[NSNumber numberWithInteger:gQOK] forKey:@"qOK"];
    [d setObject:[NSNumber numberWithInteger:gQCancel] forKey:@"qCancel"];
    [d setObject:[NSNumber numberWithInteger:gQNoVC] forKey:@"qNoVC"];
    [d setObject:[NSNumber numberWithInteger:gQGrace] forKey:@"qGrace"];
    [d setObject:[NSNumber numberWithInteger:gQClsFBC] forKey:@"clsFBC"];
    [d setObject:[NSNumber numberWithInteger:gQClsGrid] forKey:@"clsGrid"];
    [d setObject:[NSNumber numberWithInteger:gQClsExt] forKey:@"clsExt"];
    [d setObject:[NSNumber numberWithInteger:gEngUnlinkSeenCount] forKey:@"engUnlinkSeen"];
    [d setObject:[NSNumber numberWithInteger:gQStartUnconfirmed] forKey:@"startUnconfirmed"];
    [d setObject:(root ? NSStringFromClass([root class]) : @"(nil)") forKey:@"rootVC"];''')


def main():
    raw = io.open(SRC, encoding="utf-8").read()
    work = raw
    for name, old, new in PATCHES:
        n = work.count(old)
        if n != 1:
            sys.stderr.write("✗ 锚点 [%s] 命中 %d 次（要求恰好 1 次），不写盘\n" % (name, n))
            return 1
        work = work.replace(old, new, 1)
        print("  ✓ %s" % name)
    shutil.copyfile(SRC, SRC + ".bak-v1619")
    io.open(SRC, "w", encoding="utf-8", newline="").write(work)
    import hashlib
    print("✓ 已写入，sha256=%s…  备份 Tweak.xm.bak-v1619" %
          hashlib.sha256(work.encode("utf-8")).hexdigest()[:16])
    return 0


if __name__ == "__main__":
    sys.exit(main())
