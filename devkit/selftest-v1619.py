#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check-v1619-system.py 的反证套件（反向注入三段式 + 判据全覆盖）。

 ① 良性样本（真实 Tweak.xm）必须 PASS；
 ② 每个破坏样本必须：锚点在源码里恰好命中 1 次、注入后字节确实变了、
    且让**目标判据键**变红（顺带红了的单独打印不判失败——避免
    「A 判据误拦 B 的样本、B 其实没被验证」被悄悄掩盖）；
 ③ 所有 12 条判据键都必须至少被一个破坏样本覆盖（一条没有对应
    破坏样本的规则 = 永远通过的规则，等于装饰）；
 ④ 还原后复跑仍 PASS，磁盘上的真实 Tweak.xm 字节不变（sha256 前后一致）。

样本构造纪律：payload 一律改成**真会出错的样子**（selector 写错、
取消分支又调 orig、条件写回到 v1.6.18、字段张冠李戴、裸 cast），
不靠「删标识符」凑数。

用法：python3 devkit/selftest-v1619.py [Tweak.xm 路径]
"""
import hashlib
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def _load(name, filename):
    spec = importlib.util.spec_from_file_location(
        name, os.path.join(HERE, filename))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


SYS = _load("check_v1619_system", "check-v1619-system.py")

# (名称, 目标判据键, 旧片段, 新片段)
INJECTIONS = [
    # ---- S1 版本宏 / ver 取宏 ----
    # v1.6.20 起判据只校验「合法 vX.Y.Z 形态」，不再绑定具体版本号。
    # 所以破坏样本要打成**非法形态**（空串 / 缺 v 前缀），而不是"旧版本号"。
    # ★ 样本锚点用 @TAG@ 占位，main() 里替换成真实版本号 —— 不能再写死
    #   某个具体版本（v1.6.20 → v1.6.21 升级时，写死的锚点直接失效，
    #   整套反证静默变成"样本失效"而不是"判据失效"，会掩盖真问题）。
    ("版本宏打成非法形态（缺 v 前缀）", SYS.K_SYS_TAG,
     '#define OKA_BUILD_TAG @"@TAG@"',
     '#define OKA_BUILD_TAG @"@TAG_NOV@"'),
    ("版本宏打成空串", SYS.K_SYS_TAG,
     '#define OKA_BUILD_TAG @"@TAG@"',
     '#define OKA_BUILD_TAG @""'),
    ("ver 字段硬编码版本串", SYS.K_SYS_TAG,
     '    [d setObject:OKA_BUILD_TAG forKey:@"ver"];',
     '    [d setObject:@"@TAG@" forKey:@"ver"];'),

    # ---- S2 系统类注册形态 / qHook 自证 ----
    # selector 写错：挂到不存在的方法上，钩永远不触发（v1.6.18 三轮形态）
    ("注册 selector 写错", SYS.K_SYS_REG,
     "HookInstanceMethod([NSOperationQueue class], @selector(addOperation:),",
     "HookInstanceMethod([NSOperationQueue class], @selector(addOperationWithBlock:),"),
    # 挂错系统类：类名尾笔加 X，子串判据会恒真，完整正则必须拦下
    ("注册挂错系统类（尾笔加 X）", SYS.K_SYS_REG,
     "HookInstanceMethod([NSOperationQueue class], @selector(addOperation:),",
     "HookInstanceMethod([NSOperationQueueX class], @selector(addOperation:),"),
    # IMP 换成别人的钩函数
    ("注册 IMP 写成别的钩", SYS.K_SYS_REG,
     "                           (IMP)my_qAddOperation, (void **)&orig_qAddOperation,",
     "                           (IMP)my_gridSelect, (void **)&orig_qAddOperation,"),
    # qHook 恒 1：钩没挂上也报成功，自证变摆设
    ("qHook 自证恒 1", SYS.K_SYS_REG,
     "        gQHookOK = orig_qAddOperation ? 1 : 0;",
     "        gQHookOK = 1;"),

    # ---- S3 只拦解压 operation ----
    # 去掉 isKindOfClass：App 里所有异步 operation 都被拦（比原 bug 更糟）
    ("不过滤 operation 类型", SYS.K_SYS_FILTER,
     "    if (!gEnableArchivePrompt || !extCls || ![op isKindOfClass:extCls]) {",
     "    if (!gEnableArchivePrompt || !extCls) {"),
    # 非目标静默吞掉：不放行直接 return
    ("非目标 operation 被静默吞掉", SYS.K_SYS_FILTER,
     "    if (!gEnableArchivePrompt || !extCls || ![op isKindOfClass:extCls]) {\n"
     "        orig_qAddOperation(self, _cmd, op);\n"
     "        return;\n"
     "    }",
     "    if (!gEnableArchivePrompt || !extCls || ![op isKindOfClass:extCls]) {\n"
     "        return;\n"
     "    }"),

    # ---- S4 弹窗兜底 / 两按钮 ----
    # 取不到 VC 时直接丢弃 = 静默吞掉用户要的解压（禁止形态）
    ("取不到 VC 不兜底放行", SYS.K_SYS_PROMPTVC,
     "        OkaQDecide(YES);   // 弹不出来就放行，绝不静默吞掉用户要的解压\n"
     "        return;",
     "        return;"),
    ("确认框取消按钮被改名", SYS.K_SYS_PROMPTVC,
     '    [ac addAction:[UIAlertAction actionWithTitle:@"取消"\n'
     "                                           style:UIAlertActionStyleCancel\n"
     "                                         handler:^(UIAlertAction *a) { OkaQDecide(NO); }]];",
     '    [ac addAction:[UIAlertAction actionWithTitle:@"关闭"\n'
     "                                           style:UIAlertActionStyleCancel\n"
     "                                         handler:^(UIAlertAction *a) { OkaQDecide(NO); }]];"),
    ("弹窗没有 present", SYS.K_SYS_PROMPTVC,
     "                                         handler:^(UIAlertAction *a) { OkaQDecide(NO); }]];\n"
     "    [vc presentViewController:ac animated:YES completion:nil];",
     "                                         handler:^(UIAlertAction *a) { OkaQDecide(NO); }]];\n"
     "    (void)ac;"),

    # ---- S5 确认分支 ----
    # 点了「解压」却什么都不入队（假弹窗）
    ("确认分支不批量入队", SYS.K_SYS_OK,
     "            orig_qAddOperation(pair[0], @selector(addOperation:), op);",
     "            (void)op;"),
    # 不设确认时刻：宽限失效，同批每个 op 都弹窗
    ("确认分支不设宽限时刻", SYS.K_SYS_OK,
     "        gExtConfirmedAt = now;\n        gExtOKCount++;",
     "        gExtOKCount++;"),
    # orig 挪到 for 之前（套进串行队列会死锁）——死锁判据必须能失败
    ("orig 套进 for 之前（死锁形态）", SYS.K_SYS_OK,
     "        dispatch_sync(OkaSyncQueue(), ^{ gQOK++; });\n"
     "        for (NSArray *pair in batch) {",
     "        for (NSArray *pair in batch) { orig_qAddOperation(pair[0], @selector(addOperation:), pair[1]); }\n"
     "        dispatch_sync(OkaSyncQueue(), ^{ gQOK++; });\n"
     "        for (NSArray *pair in batch) {"),

    # ---- S6 取消分支（原始 bug 复发） ----
    # 取消后照样把 operation 入队 = 点取消解压照做、原文件照删
    ("取消分支又调 orig（原始 bug）", SYS.K_SYS_CANCEL,
     "            if (cancelledPath.length) gQDeclinedPath = [cancelledPath copy];",
     "            for (NSArray *pair in batch) orig_qAddOperation(pair[0], @selector(addOperation:), pair[1]);\n"
     "            if (cancelledPath.length) gQDeclinedPath = [cancelledPath copy];"),
    ("取消不记 declinedAt", SYS.K_SYS_CANCEL,
     "            gQDeclinedAt = now;",
     "            /* 不记时刻 */"),

    # ---- S7 批处理 ----
    ("去掉 gQPromptShowing 门控", SYS.K_SYS_BATCH,
     "        if (!gQPromptShowing) { gQPromptShowing = YES; needPrompt = YES; }",
     "        needPrompt = YES;"),
    ("决策后不清空 pending", SYS.K_SYS_BATCH,
     "        [gQPendingOps removeAllObjects];",
     "        // no-op：留着旧 operation 下次重复入队"),
    ("决策后不复位 promptShowing", SYS.K_SYS_BATCH,
     "        gQPromptShowing = NO;\n    });",
     "    });"),
    # v1.6.21：判据已改为「时间窗内 **且同一文件**」。破坏样本要打掉
    # 文件判定 —— 那正是「不是每次都弹窗」的原始形态。
    # 退回只看时间：删掉文件比对（gQDeclinedPath 从判据里消失）→ 跨文件误吞
    ("同批丢弃退回只看时间（跨文件误吞）", SYS.K_SYS_BATCH,
     "    BOOL sameAsDeclined = curPath.length && gQDeclinedPath.length\n"
     "                          && [curPath isEqualToString:gQDeclinedPath];",
     "    BOOL sameAsDeclined = YES;"),
    ("同批丢弃不记 qBatchDrop（无声吞掉）", SYS.K_SYS_BATCH,
     "        dispatch_sync(OkaSyncQueue(), ^{ gQBatchDrop++; });",
     "        /* 不记 */"),

    # ---- S8 确认宽限 ----
    # 宽限内吞掉后续 operation：解压只做一半
    ("宽限分支不放行 orig", SYS.K_SYS_GRACE,
     "        dispatch_sync(OkaSyncQueue(), ^{ gQGrace++; });\n"
     "        orig_qAddOperation(self, _cmd, op);\n"
     "        return;",
     "        dispatch_sync(OkaSyncQueue(), ^{ gQGrace++; });\n"
     "        return;"),
    ("宽限条件写死 NO", SYS.K_SYS_GRACE,
     "    if (sameOpFile && now - gExtConfirmedAt < kOkaExtConfirmGrace) {\n"
     "        dispatch_sync(OkaSyncQueue(), ^{ gQGrace++; });",
     "    if (NO) {\n"
     "        dispatch_sync(OkaSyncQueue(), ^{ gQGrace++; });"),


    # ---- S7b 系统层宽限必须比对文件（v1.6.23 修回归） ----
    # 只看时间：解压过一次后 120s 内点任何压缩包都被静默放行
    ("系统层宽限退回只看时间（一次之后不弹）", SYS.K_SYS_BATCH,
     "    BOOL sameOpFile = NO;\n"
     "    NSString *opPath = OkaPathFromExtractionOp(op);\n"
     "    if (opPath.length && gOkaGracePath.length\n"
     "        && [opPath isEqualToString:gOkaGracePath]) {\n"
     "        sameOpFile = YES;\n"
     "    }\n"
     "    if (sameOpFile && now - gExtConfirmedAt < kOkaExtConfirmGrace) {",
     "    if (YES && now - gExtConfirmedAt < kOkaExtConfirmGrace) {"),
    # 连文件名比对整段都删掉：宽限只看时间 → 一次之后永不弹
    ("系统层宽限删掉文件名比对整段", SYS.K_SYS_BATCH,
     "    BOOL sameOpFile = NO;\n"
     "    NSString *opPath = OkaPathFromExtractionOp(op);\n"
     "    if (opPath.length && gOkaGracePath.length\n"
     "        && [opPath isEqualToString:gOkaGracePath]) {\n"
     "        sameOpFile = YES;\n"
     "    }\n",
     "    BOOL sameOpFile = YES;\n"),

    # ---- S9b v1.6.24 自动改名 ----
    # 退回「直接 return YES 假装成功」：App 拿不存在的 .zip 解压 → 失败
    ("自动改名退回 return YES 假装成功", SYS.K_SYS_BATCH,
     "    if (s && t && link(s, t) == 0) {",
     "    if (0 && s && t) {"),
    # 签名判定整个删掉 → hook 对所有 move/copy 生效，误伤用户正常操作
    ("自动改名删掉签名判定（误伤所有 move/copy）", SYS.K_SYS_BATCH,
     "static BOOL OkaIsAutoZipRename(NSString *src, NSString *dst) {",
     "static BOOL OkaIsAutoZipRename_REMOVED(NSString *src, NSString *dst) {"),
    # link 失败不计数
    ("自动改名 link 失败不计数", SYS.K_SBX_BATCH if hasattr(SYS, 'K_SBX_BATCH') else SYS.K_SYS_BATCH,
     "    dispatch_sync(OkaSyncQueue(), ^{ gZipRenameFallback++; });\n}",
     "    /* 不计数 */\n}"),

    # ---- S9c v1.6.25 清理 .zip ----
    # ① 删除清理调用 → .zip 永远留在目录
    ("解压完成路径删掉清理（my_mzMain 后不清）", SYS.K_SYS_BATCH,
     "    //        而在 start 时就删则没这个保证（那正是没提前删的原因）。\n"
     "    OkaCleanupZipLinks();",
     "    //        而在 start 时就删则没这个保证（那正是没提前删的原因）。\n"
     "    /* 不清理 */"),
    # ② 清理改成遍历目录删 → 误删用户自己的压缩包（数据事故）
    ("v1.6.25 清理改成扫目录删", SYS.K_SYS_BATCH,
     "        paths = [(gOkaZipLinkPaths ?: @[]) copy];\n"
     "        [gOkaZipLinkPaths removeAllObjects];",
     "        paths = [[NSFileManager defaultManager]\n"
     "                 contentsOfDirectoryAtPath:@\"\" error:NULL];\n"
     "        [gOkaZipLinkPaths removeAllObjects];"),
    # ③ link 成功不登记 → 清理表空，恒清不掉
    ("v1.6.25 link 成功不登记路径", SYS.K_SYS_BATCH,
     "            if (![gOkaZipLinkPaths containsObject:dst]) [gOkaZipLinkPaths addObject:dst];",
     "            /* 不登记 */"),

    # ---- S9d v1.6.26 取消也要清 ----
    # 只留 my_mzMain 一处清理（v1.6.25 的原形态）→ 取消路径清不掉
    ("只保留 my_mzMain 一处清理（取消路径清不掉）", SYS.K_SYS_BATCH,
     "        OkaCleanupZipLinks();",
     "        /* 取消时不清 */"),
    # 连 my_mzMain 那处也删 → 全都不清
    ("清理函数体清空（zip 永远残留）", SYS.K_SYS_BATCH,
     "        if ([fm fileExistsAtPath:p] && [fm removeItemAtPath:p error:&e]) {\n"
     "            dispatch_sync(OkaSyncQueue(), ^{ gZipCleanupCount++; });\n"
     "        }",
     "        /* 什么都不删 */"),

    # ---- S9e v1.6.27 block 模式 ----
    # 删掉 block 分支 → 只剩 link 一条路，用户没得选
    ("v1.6.27 删掉 block 分支", SYS.K_SYS_BATCH,
     '    if ([gZipRenameMode isEqualToString:@"block"]) {',
     '    if (NO) {'),
    # plist 切不回 → block 失败就锁死
    # 必须连**赋值行**一起去掉：只改 if 条件、赋值还在时，
    # 收紧后的判据（查 gZipRenameMode = ...copy 那一行）照样通过。
    ("v1.6.27 去掉 plist NoZipRenameMode", SYS.K_SYS_BATCH,
     '    if ([d[@"NoZipRenameMode"] isKindOfClass:[NSString class]]\n'
     '        && [((NSString *)d[@"NoZipRenameMode"]) length]) {\n'
     '        gZipRenameMode = [(NSString *)d[@"NoZipRenameMode"] copy];\n'
     '    }',
     '    /* plist 读取整段删除 */'),
    # block 不计数 → 分不清触发与否
    ("v1.6.27 block 分支不计数", SYS.K_SYS_BATCH,
     "        dispatch_sync(OkaSyncQueue(), ^{ gZipRenameBlocked++; });",
     "        /* 不计数 */"),

    # ---- S9f v1.6.30 同口径 ----
    # 把网页侧改回权威口径 → 两处状态再次分裂
    ("网页 state 退回权威口径（两处不一致）", SYS.K_SYS_BATCH,
     '    [d setObject:[NSNumber numberWithInteger:OkaXferStateForDisplay()] forKey:@"state"];',
     '    [d setObject:[NSNumber numberWithInteger:OkaXferStateNow(NO)] forKey:@"state"];'),
    # 只读口径被改成会写 latch 的版本 → 网页轮询接管 App 侧账本
    ("显示口径改成会写 latch", SYS.K_SYS_BATCH,
     "    return OkaXferConnState(OkaXferActiveConnections(), YES);\n"
     "}\n\n"
     "// latch 剩余秒数（只读）",
     "    NSInteger _n = OkaXferActiveConnections();\n"
     "    if (_n > 0) gXferConnSeenAt = [NSDate timeIntervalSinceReferenceDate];\n"
     "    return OkaXferConnState(_n, YES);\n"
     "}\n\n"
     "// latch 剩余秒数（只读）"),
    # 去掉 authState 对照字段
    ("去掉 authState 对照字段", SYS.K_SYS_BATCH,
     '    [d setObject:[NSNumber numberWithInteger:OkaXferStateNow(NO)] forKey:@"authState"];',
     '    /* 无对照字段 */'),

    # ---- S10 start 旁路自证 ----
    ("my_mzStart 去掉 startUnconfirmed 自证", SYS.K_SYS_STARTSELF,
     "            if (gQAddSeen == 0) gQStartUnconfirmed++;",
     "            // no self-proof"),

    # ---- S11 /oka-xfer 值映射 ----
    # 字段张冠李戴：qHook 取成 qSeen 的变量，装机照着错值排错
    ("qHook 字段张冠李戴", SYS.K_SYS_XFER,
     '    [d setObject:[NSNumber numberWithInteger:gQHookOK] forKey:@"qHook"];',
     '    [d setObject:[NSNumber numberWithInteger:gQAddSeen] forKey:@"qHook"];'),
    ("qExtract 字段缺失", SYS.K_SYS_XFER,
     '    [d setObject:[NSNumber numberWithInteger:gQExtractSeen] forKey:@"qExtract"];\n',
     ''),

    # ---- S12 裸 ARC cast ----
    # 在新增函数体里注入真实 ARC 事故形态（不是删标识符凑数）
    ("新增函数里裸 (void *)op", SYS.K_SYS_ARC,
     '    Class extCls = NSClassFromString(@"_TtC9BNArchive26MZAsyncExtractionOperation");\n'
     "    dispatch_sync(OkaSyncQueue(), ^{ gQAddSeen++; });",
     '    Class extCls = NSClassFromString(@"_TtC9BNArchive26MZAsyncExtractionOperation");\n'
     "    void *bad = (void *)op;\n"
     "    dispatch_sync(OkaSyncQueue(), ^{ gQAddSeen++; });"),
]

# 良性扰动：不许误报（只加注释，不改行为）
BENIGN = [
    ("良性：注释提到 NSOperationQueue",
     "// 说明：NSOperationQueue 是系统 Foundation 类，addOperation: 是唯一必经路径。"),
    ("良性：注释提到取消分支",
     "// 说明：用户点取消时 operation 从未入队，解压不发生，原文件原地不动。"),
    ("良性：注释提到确认宽限",
     "// 说明：确认后 kOkaExtConfirmGrace 内的同批 operation 直接放行，不重复弹窗。"),
    ("良性：注释提到 unlink 无条件写",
     "// 说明：unlinkOnSuccess 无条件写 NO，engUnlinkSeen 单独计数。"),
    ("良性：注释提到裸 cast 禁令",
     "// 说明：id 转 void * 必须 (__bridge void *)，ARC 下裸 cast 会编译失败。"),
]

ALL_KEYS = [
    SYS.K_SYS_TAG, SYS.K_SYS_REG, SYS.K_SYS_FILTER, SYS.K_SYS_PROMPTVC,
    SYS.K_SYS_OK, SYS.K_SYS_CANCEL, SYS.K_SYS_BATCH, SYS.K_SYS_GRACE,
    # v1.6.22：K_SYS_UNLINK 随「保留原文件」功能撤除，判据已删。
    SYS.K_SYS_BATCH,
    SYS.K_SYS_STARTSELF, SYS.K_SYS_XFER, SYS.K_SYS_ARC,
]


def main():
    src_path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(HERE), "Tweak.xm")
    raw = open(src_path, encoding="utf-8").read()
    before = hashlib.sha256(raw.encode("utf-8")).hexdigest()

    # 把样本里的 @TAG@ 占位替换成源码里的真实版本号（含 @TAG_NOV@ 去 v 版本）。
    # 这样升级版本时反证套件不需要跟着改，也不会静默退化成"锚点失效"。
    import re as _re
    _m = _re.search(r'#define\s+OKA_BUILD_TAG\s+@"([^"]+)"', raw)
    _tag = _m.group(1) if _m else "v0.0.0"
    _tag_nov = _tag[1:] if _tag.startswith("v") else _tag
    INJECTIONS[:] = [
        (n, k, o.replace("@TAG_NOV@", _tag_nov).replace("@TAG@", _tag),
         w.replace("@TAG_NOV@", _tag_nov).replace("@TAG@", _tag))
        for (n, k, o, w) in INJECTIONS
    ]

    ok = True

    # ③ 判据全覆盖：没有对应破坏样本的规则 = 永远通过的规则
    covered = {key for _, key, _, _ in INJECTIONS}
    missing = [k for k in ALL_KEYS if k not in covered]
    if missing:
        ok = False
        print("  ✗ 判据没有对应破坏样本（等于永远通过）：%s" % ",".join(missing))
    else:
        print("  ✓ %d 条判据各有至少一个破坏样本" % len(ALL_KEYS))

    # ① 良性
    fails, notes = SYS.run(SYS.strip_comments(raw))
    if fails:
        ok = False
        print("  ✗ 良性样本不应失败：%s" % fails)
        for n in notes:
            print("      %s" % n)
    else:
        print("  ✓ 良性样本系统层闸门 PASS")

    # ② 破坏样本
    for name, key, old, new in INJECTIONS:
        hits = raw.count(old)
        if hits != 1:
            ok = False
            print("  ✗ %s：锚点命中 %d 次（要求恰好 1 次），样本失效" % (name, hits))
            continue
        mutated = raw.replace(old, new, 1)
        if mutated == raw:
            ok = False
            print("  ✗ %s：注入后字节没变（old==new 或替换空转）" % name)
            continue
        fails, _ = SYS.run(SYS.strip_comments(mutated))
        if key in fails:
            extra = [k for k in fails if k != key]
            print("  ✓ %-34s → %s 变红%s" % (
                name, key, ("（顺带：%s）" % ",".join(extra)) if extra else ""))
        else:
            ok = False
            print("  ✗ %-34s → 未被拦截！失败键=%s" % (
                name, fails or "（无，闸门放行）"))

    # 良性扰动
    for name, ins in BENIGN:
        mutated = raw + "\n" + ins
        fails, _ = SYS.run(SYS.strip_comments(mutated))
        if fails:
            ok = False
            print("  ✗ %s 误报：%s" % (name, fails))
        else:
            print("  ✓ %-34s 不误报" % name)

    # ④ 还原复跑
    after = hashlib.sha256(raw.encode("utf-8")).hexdigest()
    fails, _ = SYS.run(SYS.strip_comments(raw))
    if before != after or fails:
        ok = False
        print("  ✗ 还原后复跑不干净（字节变了 / 闸门仍红：%s）" % fails)
    else:
        print("  ✓ 还原后复跑干净（磁盘 Tweak.xm 字节未变：%s…）" % before[:16])

    if ok:
        print("✓ v1.6.19 反证完成：%d 破坏样本全部精确命中目标判据；%d 良性不误报；"
              "%d 条判据全覆盖；还原干净"
              % (len(INJECTIONS), len(BENIGN), len(ALL_KEYS)))
        return 0
    print("✗ 有样本行为不符合预期")
    return 1


if __name__ == "__main__":
    sys.exit(main())
