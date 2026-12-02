#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.24：废掉「点压缩包后自动改名成 .zip」。

做法：在 NSFileManager 的 move/copy（Path/URL 四个）上挂钩，认出「自动改名」
签名（同目录 && 目标是 .zip && 源不是 .zip && 源是普通文件），命中后不做
move/copy，改为 link() 让 .zip 成为同一 inode 的第二个名字：
  · 原文件保留原名（用户要的）
  · App 拿 .zip 去解压照样读得到（同一份内容）
  · 解压后 App 删 .zip 时，原名自动存活
link 失败则退回原 move/copy，绝不比今天更糟，并计数以便装机判读。
"""
import hashlib
import sys

P = "Tweak.xm"
d = open(P, encoding="utf-8").read()
before = hashlib.sha256(d.encode("utf-8")).hexdigest()

Q = '"'      # 双引号，避免 heredoc/字符串转义踩坑

BLOCK = '''// ---------------------------------------------------------------------------
// v1.6.24：废掉「点压缩包后自动改名成 .zip」（用户反馈 ipa / .uip 都中招）
// ---------------------------------------------------------------------------
// 【根因（反汇编实证，不是猜）】
//   Blinker 主程序 0x10016b900 处有一句 ObjC 调用，形态是标准的
//   -[NSFileManager xxxItemAtPath:toPath:error:]（两个路径 + error 出参）；
//   它前面 0x10016b72c 在做 pathExtension / '.' 的字符串拼接，
//   它后面 0x10016b97c 立刻拼出 ''' + Q + '''Copy and renamed to: ''' + Q + ''' 日志串。
//   判定链：App 对扩展名不识别的文件先探测内容（mime sniff），一旦认定为
//   压缩包，就把它改名 / 复制成 .zip 再喂解压器。所以按扩展名拦不住
//   （识别是按内容做的），但**改名这一步必经 NSFileManager**。
//
// 【做法】认出自动改名签名后，不做 move/copy，改为 link() 让 .zip 成为
//   同一 inode 的第二个名字。为什么不直接拦：直接拦会让 App 拿一个不存在
//   的 .zip 去解压而失败，而本地无环境验证不了那条路；link 则两条路都通。
//   link 失败（不同卷 / 保护等级 / 沙盒限制）时退回原 move/copy，绝不比
//   今天更糟，退回也计数。
// ---------------------------------------------------------------------------

// 自动改名签名。拿不准一律返回 NO —— 宁可漏，不可误伤用户的正常移动/复制。
static BOOL OkaIsAutoZipRename(NSString *src, NSString *dst) {
    if (![src isKindOfClass:[NSString class]] || ![dst isKindOfClass:[NSString class]]) return NO;
    if (!src.length || !dst.length) return NO;
    if (![[src stringByDeletingLastPathComponent]
            isEqualToString:[dst stringByDeletingLastPathComponent]]) return NO;  // 只认同目录
    NSString *se = [src pathExtension].lowercaseString;
    NSString *de = [dst pathExtension].lowercaseString;
    if (![de isEqualToString:@"zip"]) return NO;    // 目标必须是 .zip
    if ([se isEqualToString:@"zip"]) return NO;    // 本来就是 zip，别碰
    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:src isDirectory:&isDir]) return NO;
    if (isDir) return NO;                          // 只处理文件
    return YES;
}

static void OkaZipRenameDivert(NSString *src, NSString *dst, BOOL *out_OK) {
    dispatch_sync(OkaSyncQueue(), ^{ gZipRenameSeen++; });
    const char *s = [src fileSystemRepresentation];
    const char *t = [dst fileSystemRepresentation];
    if (s && t && link(s, t) == 0) {
        dispatch_sync(OkaSyncQueue(), ^{ gZipRenameLinkOK++; });
        if (out_OK) *out_OK = YES;
        return;
    }
    // link 失败：让调用方接着走 orig_（退回原语义）
    dispatch_sync(OkaSyncQueue(), ^{ gZipRenameFallback++; });
}

static BOOL (*orig_nsfm_movePath)(id, SEL, NSString *, NSString *, NSError **);
static BOOL my_nsfm_movePath(id self, SEL _cmd, NSString *src, NSString *dst,
                             NSError **err) {
    if (gEnableNoZipRename && OkaIsAutoZipRename(src, dst)) {
        BOOL ok = NO;
        OkaZipRenameDivert(src, dst, &ok);
        if (ok) return YES;
    }
    return orig_nsfm_movePath(self, _cmd, src, dst, err);
}

static BOOL (*orig_nsfm_moveURL)(id, SEL, NSURL *, NSURL *, NSError **);
static BOOL my_nsfm_moveURL(id self, SEL _cmd, NSURL *src, NSURL *dst,
                            NSError **err) {
    NSString *sp = [src path], *dp = [dst path];
    if (gEnableNoZipRename && sp.length && dp.length && OkaIsAutoZipRename(sp, dp)) {
        BOOL ok = NO;
        OkaZipRenameDivert(sp, dp, &ok);
        if (ok) return YES;
    }
    return orig_nsfm_moveURL(self, _cmd, src, dst, err);
}

static BOOL (*orig_nsfm_copyPath)(id, SEL, NSString *, NSString *, NSError **);
static BOOL my_nsfm_copyPath(id self, SEL _cmd, NSString *src, NSString *dst,
                             NSError **err) {
    if (gEnableNoZipRename && OkaIsAutoZipRename(src, dst)) {
        BOOL ok = NO;
        OkaZipRenameDivert(src, dst, &ok);
        if (ok) return YES;
    }
    return orig_nsfm_copyPath(self, _cmd, src, dst, err);
}

static BOOL (*orig_nsfm_copyURL)(id, SEL, NSURL *, NSURL *, NSError **);
static BOOL my_nsfm_copyURL(id self, SEL _cmd, NSURL *src, NSURL *dst,
                            NSError **err) {
    NSString *sp = [src path], *dp = [dst path];
    if (gEnableNoZipRename && sp.length && dp.length && OkaIsAutoZipRename(sp, dp)) {
        BOOL ok = NO;
        OkaZipRenameDivert(sp, dp, &ok);
        if (ok) return YES;
    }
    return orig_nsfm_copyURL(self, _cmd, src, dst, err);
}

'''

steps = []

# 1) 代码块：插在「最上层可视 VC」注释前
a1 = "// 最上层可视 VC（弹确认窗用）。presentedViewController / Nav / Tab 逐层"
steps.append((a1, BLOCK + a1, "自动改名钩代码块"))

# 2) 计数器与开关
a2 = "static NSInteger gQBatchDrop = 0;"
steps.append((a2, a2 + '''
static NSInteger gZipRenameSeen     = 0;   // 认出「自动改名成 .zip」的次数
static NSInteger gZipRenameLinkOK   = 0;   // 已用 link 保住原名的次数
static NSInteger gZipRenameFallback = 0;   // link 失败、退回原 move/copy 的次数
static BOOL      gEnableNoZipRename = YES; // plist NoZipRename 总闸''', "计数器与开关"))

# 3) 自证字段
a3 = '    [d setObject:[NSNumber numberWithInteger:gQBatchDrop] forKey:@"qBatchDrop"];'
add3 = a3 + '''
    // v1.6.24：自动改名是否被废掉
    //   zipRenameSeen     >0 = 识别签名真的出现了（App 确实在改名）
    //   zipRenameLinkOK   >0 = 原名已保住（用户说的「变成 zip」应消失）
    //   zipRenameFallback >0 = link 失败退回原名操作（仍会变 zip，但没坏）
    [d setObject:[NSNumber numberWithInteger:gZipRenameSeen] forKey:@"zipRenameSeen"];
    [d setObject:[NSNumber numberWithInteger:gZipRenameLinkOK] forKey:@"zipRenameLinkOK"];
    [d setObject:[NSNumber numberWithInteger:gZipRenameFallback] forKey:@"zipRenameFallback"];'''
steps.append((a3, add3, "自证字段"))

# 4) 注册：在 v1.6.19 系统层 addOperation: 注册之后插入独立块
a4 = '''        gQHookOK = orig_qAddOperation ? 1 : 0;'''
add4 = a4 + '''

        // ---- v1.6.24：废掉「自动改名成 .zip」 ----
        // 源头的内容识别拦不住（改二进制 = 破坏签名 + 误伤 mime 分流），
        // 但改名必经 NSFileManager：把 move/copy 换成 link，原名保住、
        // .zip 仍是同一份内容，App 的解压管线照常能读。
        {
            Class nsfm = [NSFileManager class];
            HookInstanceMethod(nsfm, @selector(moveItemAtPath:toPath:error:),
                               (IMP)my_nsfm_movePath, (void **)&orig_nsfm_movePath,
                               "-[NSFileManager moveItemAtPath:toPath:error:]");
            HookInstanceMethod(nsfm, @selector(moveItemAtURL:toURL:error:),
                               (IMP)my_nsfm_moveURL, (void **)&orig_nsfm_moveURL,
                               "-[NSFileManager moveItemAtURL:toURL:error:]");
            HookInstanceMethod(nsfm, @selector(copyItemAtPath:toPath:error:),
                               (IMP)my_nsfm_copyPath, (void **)&orig_nsfm_copyPath,
                               "-[NSFileManager copyItemAtPath:toPath:error:]");
            HookInstanceMethod(nsfm, @selector(copyItemAtURL:toURL:error:),
                               (IMP)my_nsfm_copyURL, (void **)&orig_nsfm_copyURL,
                               "-[NSFileManager copyItemAtURL:toURL:error:]");
        }'''
steps.append((a4, add4, "注册块"))

for old, new, tag in steps:
    n = d.count(old)
    print("%-14s 命中 %d 次" % (tag, n))
    if n != 1:
        sys.stderr.write("✗ %s 锚点不唯一，整体不动\n" % tag)
        raise SystemExit(1)
    d = d.replace(old, new, 1)

open(P, "w", encoding="utf-8", newline="").write(d)
print()
print("✓ v1.6.24 已写入")
print("sha256 %s → %s" % (before[:16],
                          hashlib.sha256(d.encode("utf-8")).hexdigest()[:16]))