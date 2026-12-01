#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check-v1618-engine.py 的反证套件（反向注入三段式）。

 ① 良性样本（真实 Tweak.xm）必须 PASS；
 ② 每个破坏样本必须让**目标判据键**变红（顺带红了的单独打印不判失败——
    避免「A 判据误拦 B 的样本、B 其实没被验证」被悄悄掩盖）；
 ③ 还原后复跑仍 PASS，磁盘上的真实 Tweak.xm 字节不变（sha256 前后一致）。

样本构造纪律：payload 一律改成**真会出错的样子**（selector 写错、类名写错、
少调一处、窗口不串确认时刻），不靠「删标识符」凑数。

用法：python3 devkit/selftest-v1618.py [Tweak.xm 路径]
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


ENG = _load("check_v1618_engine", "check-v1618-engine.py")

# (名称, 目标判据键, 旧片段, 新片段)
INJECTIONS = [
    # ---- X10/X11 三处注册 ----
    # start 注册的 selector 写错：引擎入口整个静默失效
    ("引擎：start 注册的 selector 写错", ENG.K_ENG_HOOKS,
     "HookInstanceMethod(mzBase, @selector(start),",
     "HookInstanceMethod(mzBase, @selector(startImmediately),"),
    # 网格点选注册的 selector 写错：点压缩包没有弹窗（用户实测形态）
    ("引擎：网格点选 selector 写错", ENG.K_ENG_HOOKS,
     'NSSelectorFromString(@"collectionView:didSelectItemAtIndexPath:"),',
     'NSSelectorFromString(@"collectionView:didUnselectItemAtIndexPath:"),'),
    # start 钩挂错类（类名多个字符）：完全不生效且无报错
    ("引擎：start 钩挂错类", ENG.K_ENG_CLASS,
     'Class mzBase = LookupClass(@"_TtC9BNArchive16MZAsyncOperation",',
     'Class mzBase = LookupClass(@"_TtC9BNArchive16MZAsyncOperationX",'),
    # 网格钩挂错类
    ("引擎：网格钩挂错类", ENG.K_ENG_CLASS,
     'Class gridCls = LookupClass(@"_TtC7Blinker23FilesGridViewController",',
     'Class gridCls = LookupClass(@"_TtC7Blinker23FilesGridViewControllerX",'),
    # ---- X12 强制 unlinkOnSuccess=NO ----
    # start 钩不置开关：这个入口漏置，原文件照删
    ("引擎：start 钩不置 unlink 开关", ENG.K_ENG_UNLINK,
     "        if (gEnableKeepArchive) OkaForceNoUnlink(self);\n    }\n    orig_mzStart(self, _cmd);",
     "    }\n    orig_mzStart(self, _cmd);"),
    # ivar 偏移硬编码：换编译选项后静默写到别处
    ("引擎：ivar 偏移硬编码", ENG.K_ENG_UNLINK,
     "uint8_t *raw = (uint8_t *)(__bridge void *)op + ivar_getOffset(iv);",
     "uint8_t *raw = (uint8_t *)(__bridge void *)op + 0x3000;"),
    # id→void* 漏 __bridge：v1.6.18 首轮 CI 三 job 全红的真实形态
    # （ARC compile error，本机无 clang 编不出来，静态闸门唯一防线）
    ("引擎：id 转 void* 漏 __bridge", ENG.K_ENG_UNLINK,
     "uint8_t *raw = (uint8_t *)(__bridge void *)op + ivar_getOffset(iv);",
     "uint8_t *raw = (uint8_t *)(void *)op + ivar_getOffset(iv);"),
    # ivar 名写错：置的不是删原文件那个开关
    ("引擎：ivar 名写错", ENG.K_ENG_UNLINK,
     'class_getInstanceVariable(object_getClass(op), "unlinkOnSuccess")',
     'class_getInstanceVariable(object_getClass(op), "unlinkOnSucccess")'),
    # ---- X13 网格点选 ----
    # 去掉扩展名判定：点图片/视频也弹解压窗（插件 bug 形态）
    ("引擎：网格点选不判扩展名", ENG.K_ENG_GRID,
     "    if (!name.length || !OkaLooksLikeArchivePath(name)) {",
     "    if (NO) {"),
    # 弹窗整个去掉：点了压缩包直接解压（v1.6.17 实测形态）
    ("引擎：网格点选不弹窗直接放行", ENG.K_ENG_GRID,
     "    OkaMaybeConfirmExtract(OkaTopViewController(),\n"
     "                           ^{ orig_gridSelect(self, _cmd, cv, indexPath); });",
     "    orig_gridSelect(self, _cmd, cv, indexPath);"),
    # ---- X14 扩展名集合 ----
    # 集合缺 ipa：用户实测的文件类型守删失效
    ("引擎：扩展名集合缺 ipa", ENG.K_ENG_ARCH,
     '@"zip", @"ipa", @"rar", @"7z", @"tar", @"gz",',
     '@"zip", @"rar", @"7z", @"tar", @"gz",'),
    # ---- X15 守删启发式 ----
    # unlink 通道不挂启发式：Swift 内部改走 libc 删原文件时漏拦
    ("守删：unlink 通道不挂启发式", ENG.K_GUARD,
     "            if (OkaGuardShouldBlock(p)) {\n"
     "                dispatch_sync(OkaSyncQueue(), ^{ gGuardHitCount++; });\n"
     "                return 0;\n"
     "            }\n"
     "        }\n"
     "    }\n"
     "    return orig_unlink(path);",
     "        }\n    }\n    return orig_unlink(path);"),
    # v1.6.20：守删窗口退回复用 gExtConfirmedAt（与「同批宽限」混用）
    ("守删：窗口退回共用确认时刻（跨点击误吞）", ENG.K_GUARD,
     "    if (now > gOkaDeletionGuardUntil) return NO;   // 不在「刚确认过解压」窗口内",
     "    if (now - gExtConfirmedAt > kOkaGuardWindow) return NO;"),
    # ---- X16 bypass ----
    # 显式删除不记 bypass：用户自己删压缩包被启发式误拦
    ("守删：显式删除不记 bypass", ENG.K_BYPASS,
     "    OkaKeepRemove(gOkaMoreFilePath);\n"
     "    OkaNoteUserDelete();   // v1.6.18：记 bypass，别让守删启发式误伤用户自己删的包",
     "    OkaKeepRemove(gOkaMoreFilePath);"),
    # ---- X17 /oka-xfer 自证 ----
    # ver 字段去掉：装没装新版只能靠猜（v1.6.18 之前的形态）
    ("自证：/oka-xfer 缺 ver 字段", ENG.K_VERX,
     '    [d setObject:OKA_BUILD_TAG forKey:@"ver"];\n',
     ''),
]

# 良性扰动：不许误报（只加注释，不改行为）
BENIGN = [
    ("良性：加一条提到解压引擎的注释",
     "// 说明：BNArchive 是宿主嵌入的解压框架，start/main 只置开关。"),
    ("良性：加一条提到删除开关的注释",
     "// 说明：unlinkOnSuccess 是解压成功后删原文件的开关，默认按用户设置走。"),
    ("良性：加一条提到守删窗口的注释",
     "// 说明：守删启发式只在确认解压后的窗口内生效，不影响日常删除。"),
    ("良性：加一条提到网格点选的注释",
     "// 说明：collectionView:didSelectItemAtIndexPath: 只对压缩包弹确认窗。"),
]


def main():
    src_path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(HERE), "Tweak.xm")
    raw = open(src_path, encoding="utf-8").read()
    before = hashlib.sha256(raw.encode("utf-8")).hexdigest()

    ok = True

    # ① 良性
    fails, notes = ENG.run(ENG.strip_comments(raw))
    if fails:
        ok = False
        print("  ✗ 良性样本不应失败：%s" % fails)
    else:
        print("  ✓ 良性样本引擎闸门 PASS")

    # ② 破坏样本
    for name, key, old, new in INJECTIONS:
        if old not in raw:
            ok = False
            print("  ✗ %s：锚点不在真实源码里（样本失效，先更新样本）" % name)
            continue
        mutated = raw.replace(old, new, 1)
        fails, _ = ENG.run(ENG.strip_comments(mutated))
        if key in fails:
            extra = [k for k in fails if k != key]
            print("  ✓ %-32s → %s 变红%s" % (
                name, key, ("（顺带：%s）" % ",".join(extra)) if extra else ""))
        else:
            ok = False
            print("  ✗ %-32s → 未被拦截！失败键=%s" % (name, fails or "（无，闸门放行）"))

    # 良性扰动
    for name, ins in BENIGN:
        mutated = raw + "\n" + ins
        fails, _ = ENG.run(ENG.strip_comments(mutated))
        if fails:
            ok = False
            print("  ✗ %s 误报：%s" % (name, fails))
        else:
            print("  ✓ %-32s 不误报" % name)

    # ③ 还原复跑
    after = hashlib.sha256(raw.encode("utf-8")).hexdigest()
    if before != after:
        ok = False
        print("  ✗ 磁盘上的 Tweak.xm 被改动（sha256 前后不一致）")
    else:
        print("  ✓ 还原后复跑（磁盘 Tweak.xm 字节未变：%s…）" % before[:16])

    if ok:
        print("✓ v1.6.18 反证完成：%d 破坏样本全部精确命中目标判据；良性/还原均干净"
              % len(INJECTIONS))
        return 0
    print("✗ 有样本行为不符合预期")
    return 1


if __name__ == "__main__":
    sys.exit(main())