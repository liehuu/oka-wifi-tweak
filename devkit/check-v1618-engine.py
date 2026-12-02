#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.18 引擎层收口源码闸门（BNArchive start/main + 网格点选 + 守删启发式）。

用法：python3 devkit/check-v1618-engine.py <Tweak.xm>
退出码 0 = 通过；1 = 有判据未满足；2 = 判据自身不可信。

v1.6.17 装机复测的教训：五条 UI 钩注册齐全、CI 全绿、用户点 ipa 照旧
直解压直删。取证发现点选走 FilesGridViewController 的 didSelect（Blinker
分类），删除根因在引擎 ivar unlinkOnSuccess。本闸门钉住 v1.6.18 的三层
收口，每条判据对应一种真实失效形态：

  X10 K_ENG_HOOKS   三处注册都在：MZAsyncOperation start（引擎总入口）、
                    MZAsyncExtractionOperation main（兜一手）、
                    FilesGridViewController didSelectItemAtIndexPath:（点选
                    弹窗）。少一个 = 对应路径回到 v1.6.17 的老形态。
  X11 K_ENG_CLASS   注册用的类变量必须来自 LookupClass 首参精确等于正确
                    mangled 名（_TtC9BNArchive16MZAsyncOperation /
                    _TtC9BNArchive26MZAsyncExtractionOperation /
                    _TtC7Blinker23FilesGridViewController）—— 挂错类 =
                    完全不生效，与 navswitch① 同纪律：子串包含判据会恒真
                    （类名尾笔多点一个 X 也会过），必须全等。
  X12 K_ENG_UNLINK   OkaForceNoUnlink 必须按 ivar_getOffset 写
                    "unlinkOnSuccess"，且 start/main 两个钩都调它。
                    删原文件的根因开关，漏置 = 原文件照删；
                    id→void * 必须 (__bridge void *)——裸 cast 在
                    ARC 下是 compile error（首轮 CI 三 job 实测）。
  X13 K_ENG_GRID    网格点选钩必须按 cell.fileName 扩展名判定压缩包才弹
                    窗，且非压缩包/拿不到名字必须原样放行 —— 不判定 =
                    点图片视频也弹「是否解压」，是插件的 bug。
  X14 K_ENG_ARCH    压缩包扩展名集合必须含 ipa/zip/tar/rar/7z（认结构
                    不枚举；少一个 = 那一类文件守删失效）。
  X15 K_GUARD       守删启发式：OkaGuardShouldBlock 必须串起
                    OkaLooksLikeArchivePath + kOkaGuardWindow +
                    gExtConfirmedAt，且四个删除通道都调它 —— keep-set
                    拿不到路径时（网格点选）唯一兜底。
  X16 K_BYPASS      显式删除两钩必须记 bypass（OkaNoteUserDelete 写
                    gOkaUserDeleteBypass + gOkaBypassAt）—— 没有它，
                    「刚解压完顺手删另一个压缩包」会被启发式误拦。
  X17 K_VERX        /oka-xfer 必须带 ver（OKA_BUILD_TAG）与
                    engStart/engMain/engUnlinkOff/engGrid/guardHits —
                    —装机后分不清「没生效」与「装的是旧版」等于没法排错。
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
    spec = importlib.util.spec_from_file_location(
        "check_v1616_audio", os.path.join(HERE, "check-v1616-audio.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod._fn_body


strip_comments = _load_stripper()
_fn_body = _load_fnbody()

K_ENG_HOOKS = "engHooks"
K_ENG_CLASS = "engClass"
K_ENG_UNLINK = "engUnlink"
K_ENG_GRID = "engGrid"
K_ENG_ARCH = "engArch"
K_GUARD = "guard"
K_BYPASS = "bypass"
K_VERX = "verX"

REG_POINTS = (
    # (注册行必须出现的 IMP 名, selector 串, 类 mangled 片段)
    ("my_mzStart", '@selector(start)', "_TtC9BNArchive16MZAsyncOperation"),
    ("my_mzMain", '@selector(main)', "_TtC9BNArchive26MZAsyncExtractionOperation"),
    ("my_gridSelect",
     'NSSelectorFromString(@"collectionView:didSelectItemAtIndexPath:")',
     "_TtC7Blinker23FilesGridViewController"),
)


def run(code):
    fails = []
    notes = []

    def bad(key, msg):
        if key not in fails:
            fails.append(key)
            notes.append("[%s] %s" % (key, msg))

    # ---- X10/X11 三处注册 + 挂类来源 ----
    for imp, sel, want in REG_POINTS:
        ipos = code.find("(IMP)%s," % imp)
        if ipos < 0:
            bad(K_ENG_HOOKS, "没注册 %s：这一路回到 v1.6.17 已实测失效的形态。" % imp)
            continue
        if sel not in code[:ipos][-260:]:
            bad(K_ENG_HOOKS, "%s 注册行附近找不到 %s：注册的 selector 不对。" % (imp, sel))
        seg = code[:ipos]
        hk = seg.rfind("HookInstanceMethod(")
        if hk < 0:
            bad(K_ENG_CLASS, "%s 的注册不在 HookInstanceMethod 调用里。" % imp)
            continue
        m = re.match(r"\s*(\w+)\s*,", seg[hk + len("HookInstanceMethod("):])
        if not m:
            bad(K_ENG_CLASS, "解析不出 %s 注册用的类变量名。" % imp)
            continue
        var = m.group(1)
        last = None
        # 只信完整字符串字面量全等：子串包含会让「类名尾笔多点一个
        # X」这种真实笔误恒真放行（_TtC9BNArchive16...X 仍含 want）。
        for mm in re.finditer(r"Class\s+%s\s*=\s*LookupClass\s*\(\s*@\"([^\"]+)\"" % re.escape(var), code):
            if mm.start() < ipos:
                last = mm
        if last is None or last.group(1) != want:
            got = last.group(1) if last else "(无)"
            bad(K_ENG_CLASS,
                "挂 %s 的类变量 `%s` 的 LookupClass 首参 %s != %s：挂错类 = 完全不生效。"
                % (imp, var, got, want))

    # ---- X13 网格点选：只对压缩包弹窗 ----
    gs = _fn_body(code, "static void my_gridSelect(")
    if gs is None:
        bad(K_ENG_GRID, "找不到 my_gridSelect 函数体：点压缩包没有提示。")
    else:
        if "cellForItemAtIndexPath:" not in gs:
            bad(K_ENG_GRID, "my_gridSelect 没有 cellForItemAtIndexPath:：判不出点的哪个文件。")
        if "fileName" not in gs:
            bad(K_ENG_GRID, "my_gridSelect 没读 cell.fileName：无法按扩展名只弹压缩包。")
        if "OkaLooksLikeArchivePath(" not in gs:
            bad(K_ENG_GRID, "my_gridSelect 没有扩展名判定：点图片/视频也会弹解压窗（插件 bug）。")
        if "OkaMaybeConfirmExtract(" not in gs:
            bad(K_ENG_GRID, "my_gridSelect 没有走确认弹窗：点了压缩包还是直接解压。")

    # ---- X14 扩展名集合 ----
    ab = _fn_body(code, "static BOOL OkaLooksLikeArchivePath(")
    if ab is None:
        bad(K_ENG_ARCH, "找不到 OkaLooksLikeArchivePath 函数体：守删判定无处落地。")
    else:
        for e in ("ipa", "zip", "tar", "rar", "7z"):
            if ('@"%s"' % e) not in ab:
                bad(K_ENG_ARCH, "扩展名集合缺 %s：这类文件的守删/弹窗判定失效。" % e)

    # ---- X17 /oka-xfer 自证字段 ----
    # v1.6.22：engUnlinkOff / guardHits 随「保留原文件」功能撤除，字段不再导出。
    for key in ("ver", "engStart", "engMain", "engGrid"):
        if ('forKey:@"%s"' % key) not in code:
            bad(K_VERX, "/oka-xfer 缺 %s 字段：装没装上新版、引擎钩活不活，全靠猜。" % key)
    ver = re.search(r'\[d setObject:(\w+) forKey:@"ver"\]', code)
    if ver and ver.group(1) != "OKA_BUILD_TAG":
        bad(K_VERX, "ver 字段不是取 OKA_BUILD_TAG：版本行会与产物不同步（v1.6.12 踩过）。")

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
        sys.stderr.write("✗ v1.6.22 引擎/弹窗闸门未通过（%d 项）\n" % len(fails))
        return 1
    sys.stdout.write("✓ v1.6.22 引擎/弹窗：BNArchive 三钩注册 / 网格点选按扩展名弹窗 / 扩展名集合 / ver 自证（保留原文件判据已撤）\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())