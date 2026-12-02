#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.16 起用户增强二（解压先问 + 保留原文件）源码闸门，v1.6.17 补点文件入口。

用法：python3 devkit/check-v1616-archive.py <Tweak.xm>
退出码 0 = 通过；1 = 有判据未满足；2 = 判据自身不可信。

这个功能的失效形态全是**静默**的：钩子没挂上 = 照旧直解压直删；弹窗写了
但 keep-set 没放路径 = 原文件还是被删；删保护三通道少一层 = 换一条内部
路径就漏。每条判据对应一种真实失效形态：

  X1 K_EXT_HOOKS    五个入口都注册了：FBC 三个解压 action + 点压缩包的
                    总入口 handleArchiveAction:（v1.6.17 补，真机实测：
                    「点 ipa/zip 直解压直删」走它，v1.6.16 漏 hook 它 =
                     弹窗不弹、keep-set 空、原文件照删）+ 目录选择器
                    fileExtractToAction:。少一个 = 那条路照旧不问。
  X2 K_EXT_CLASS    解压钩子挂的类来自 FILESBROWSER_CLASS_MANGLED /
                    _TtC7Blinker28FilesPathSelectionCordinator —— 用
                    Blinker.FilesBrowserController 查不到类，静默不生效。
  X3 K_EXT_PROMPT   确认弹窗真的存在（alert + 解压/取消两个 action）。
  X4 K_EXT_KEEP     点「解压」的处理里先 OkaKeepAdd(path) 再放行 ——
                    顺序反了 = 原文件条目没进 keep-set 就被删。
  X5 K_EXT_DELETE   删除三通道都拦了：NSFileManager removeItemAtPath: /
                    removeItemAtURL: + libc unlink / unlinkat。
  X6 K_EXT_MANUAL   显式删除两个 action 先撤 keep 再走原版（用户本人的
                    删除意图优先，否则刚解压完想手删要等 TTL）。
  X7 K_EXT_PREFS    ArchivePrompt / KeepArchive 两个偏好读进了全局变量。
  X8 K_EXT_RENEW    keep 条目命中即续期 + 宽限放行也续期 —— 解压是异步的，
                    删除发生时条目必须还活着；一次性 TTL 会在长流程后半段失效。
  X9 K_EXT_PROMINENT handleArchiveAction: 钩必须当场补读快照，快照源是
                    ivar prominentFile（v1.6.17）—— 点文件行的当前文件
                    只在这里；没有它，点文件这条路 keep-set 依然拿不到路径。

"""
import importlib.util
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def _load_stripper():
    spec = importlib.util.spec_from_file_location(
        "check_nolog", os.path.join(HERE, "check-nolog.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.strip_comments


def _load_fnbody():
    """_fn_body 与音频闸门同一套花括号配对实现 —— 复制一份必然漂移。"""
    spec = importlib.util.spec_from_file_location(
        "check_v1616_audio", os.path.join(HERE, "check-v1616-audio.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod._fn_body


strip_comments = _load_stripper()
_fn_body = _load_fnbody()

K_EXT_HOOKS = "extHooks"
K_EXT_CLASS = "extClass"
K_EXT_PROMPT = "extPrompt"
K_EXT_KEEP = "extKeep"     # v1.6.22：「保留原文件」功能已撤，此键不再产生判据
K_EXT_DELETE = "extDelete"   # 同上（已撤）
K_EXT_MANUAL = "extManual"   # 同上（已撤）
K_EXT_PREFS = "extPrefs"     # 同上（已撤）
K_EXT_RENEW = "extRenew"     # 同上（已撤）
K_EXT_PROMINENT = "extProminent"


def run(code):
    fails = []
    notes = []

    def bad(key, msg):
        if key not in fails:
            fails.append(key)
            notes.append("[%s] %s" % (key, msg))

    # ---- X1 四个解压入口注册 ----
    fbc_sels = ("handleArchiveAction:", "handleExtractHereAction:",
                "handleExtractToAction:", "handleExtractionAction:toDir:")
    for sel in fbc_sels:
        if ('NSSelectorFromString(@"%s")' % sel) not in code:
            bad(K_EXT_HOOKS, "没注册 %s：点这一路的压缩包照旧直接解压，不问、也不保原件。" % sel)
    if ('NSSelectorFromString(@"fileExtractToAction:")') not in code:
        bad(K_EXT_HOOKS, "没注册 fileExtractToAction:：选完目录那条路照旧直接解压。")

    # ---- X2 挂的类必须来对地方 ----
    # 结构判据：my_extractHere 注册行的类变量，其最近的赋值必须来自
    # LookupClass(FILESBROWSER_CLASS_MANGLED, ...)（与 navswitch ① 同纪律：
    # 全局匹配会因为文件里出现别的 FBC 引用而恒真）。
    for anchor_imp in ("my_archive", "my_extractHere", "my_fscExtractTo"):
        ipos = code.find("(IMP)%s," % anchor_imp)
        if ipos < 0:
            bad(K_EXT_CLASS, "找不到 %s 的注册调用点。" % anchor_imp)
            continue
        seg = code[:ipos]
        hk = seg.rfind("HookInstanceMethod(")
        if hk < 0:
            bad(K_EXT_CLASS, "%s 的注册不在 HookInstanceMethod 调用里。" % anchor_imp)
            continue
        m = re.match(r"\s*(\w+)\s*,", seg[hk + len("HookInstanceMethod("):])
        if not m:
            bad(K_EXT_CLASS, "解析不出 %s 注册用的类变量名。" % anchor_imp)
            continue
        var = m.group(1)
        want = ("FILESBROWSER_CLASS_MANGLED"
                if anchor_imp in ("my_archive", "my_extractHere")
                else "_TtC7Blinker28FilesPathSelectionCordinator")
        last = None
        for mm in re.finditer(r"Class\s+%s\s*=\s*LookupClass\s*\(\s*([\w@\"]+)" % re.escape(var), code):
            if mm.start() < ipos:
                last = mm
        if last is None or want not in last.group(1):
            bad(K_EXT_CLASS,
                "挂 %s 的类变量 `%s` 不是来自含 %s 的 LookupClass：挂错类 = 完全不生效。"
                % (anchor_imp, var, want))

    # ---- X3 确认弹窗 ----
    body = _fn_body(code, "static void OkaPresentExtractConfirm(")
    if body is None:
        bad(K_EXT_PROMPT, "找不到 OkaPresentExtractConfirm 函数体：没有确认弹窗。")
    else:
        if "alertControllerWithTitle" not in body:
            bad(K_EXT_PROMPT, "确认弹窗没有 alertControllerWithTitle：用户看不到任何提示。")
        if "actionWithTitle:@\"解压\"" not in body:
            bad(K_EXT_PROMPT, "弹窗没有「解压」action：用户无法确认，解压永远走不到。")
        if "UIAlertActionStyleCancel" not in body:
            bad(K_EXT_PROMPT, "弹窗没有取消样式的 action：用户没有「不解压」的出口。")

    # ---- X7 偏好（v1.6.22 只留还在用的这一个） ----
    # KeepArchive 已随「保留原文件」功能撤除；ArchivePrompt 是弹窗总开关，仍在用。
    if not re.search(r'd\[@"ArchivePrompt"\]\s*\)\s*gEnableArchivePrompt\s*=', code):
        bad(K_EXT_PREFS,
            "LoadPrefs 没读 ArchivePrompt 到 gEnableArchivePrompt：plist 开关是装饰，"
            "关掉它也照样弹窗。")

    # ---- X9 点文件入口的快照源（v1.6.17 真机教训） ----
    # 点文件行 / 点 ipa·zip 走 handleArchiveAction:，当前文件只写在 ivar
    # prominentFile 里；没有这个快照，确认弹窗拿不到文件名、keep-set 拿不到
    # 路径 —— 弹了也白弹，原文件照样被删（v1.6.16 实测就是这个形态）。
    ab = _fn_body(code, "static void my_archive(")
    if ab is None:
        bad(K_EXT_PROMINENT, "找不到 my_archive 函数体：点压缩包的总入口没被 hook。")
    elif "OkaSnapshotProminentFile(" not in ab:
        bad(K_EXT_PROMINENT, "my_archive 没有调 OkaSnapshotProminentFile：handleArchiveAction: 命中时拿不到当前文件路径。")
    sb = _fn_body(code, "static void OkaSnapshotProminentFile(")
    if sb is None:
        bad(K_EXT_PROMINENT, "找不到 OkaSnapshotProminentFile 函数体：点文件路径无处可取。")
    elif '"prominentFile"' not in sb:
        bad(K_EXT_PROMINENT, "快照函数没读 ivar prominentFile：点文件行这条路 keep-set 依然空。")

    return fails, notes


def main():
    if len(sys.argv) != 2:
        sys.stderr.write(__doc__)
        return 2
    raw = open(sys.argv[1], encoding="utf-8").read()
    code = strip_comments(raw)
    fails, notes = run(code)
    for n in notes:
        sys.stderr.write("  ✗ %s\n" % n)
    if fails:
        sys.stderr.write("✗ v1.6.16 解压/留原件闸门未通过（%d 项，v1.6.17 含点文件入口判据）\n" % len(fails))
        return 1
    sys.stdout.write("✓ v1.6.22 解压确认：五入口含点压缩包总入口 handleArchiveAction: / prominentFile 快照 / 挂类正确 / 确认弹窗（「保留原文件」判据已随功能撤除）\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())