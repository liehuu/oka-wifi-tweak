#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.19 系统层解压确认源码闸门（NSOperationQueue addOperation: 收口）。

用法：python3 devkit/check-v1619-system.py <Tweak.xm>
退出码 0 = 通过；1 = 有判据未满足；2 = 判据自身不可信。

三轮真机复测（v1.6.16 / v1.6.17 / v1.6.18）同一形态：所有
_TtC7Blinker* 主程序类上的 UI 钩计数恒 0，而 AVAudioSession（系统类）
与 BNArchive（独立框架）上的钩活着。v1.6.18 的 /oka-xfer 实锤
engStart=2 / engMain=2（解压 operation 确实跑了）、engGrid=0 /
extPrompt=0 —— 设备上的 Blinker 主程序 build 与分析样本不同，按
mangled 类名挂的钩全挂空。

v1.6.19 把「是否解压」改挂系统 Foundation 类
-[NSOperationQueue addOperation:]：类名恒定，且 operation 尚未入队时
不调 orig = 真正「什么都不做」，不会像拦 start/main 那样让队列挂死。
同时修 v1.6.18 的一个自证 bug：OkaForceNoUnlink 用 if (*raw) 计数，
unlinkOnSuccess 默认 NO 时 engUnlinkOff 永远 0，分不清「找不到 ivar」
与「原值本来是 0」。

本闸门 12 条判据，每条对应一种真实失效形态；判据落在**函数体内 /
注册调用形态 / 值映射**上，不写「标识符存在」这类永真判据：

  S1  K_SYS_TAG       OKA_BUILD_TAG 存在且是合法 vX.Y.Z 形态（不与某个具体
                      版本号绑定 —— 绑定会让每次升级闸门误红）；/oka-xfer 的
                      ver 必须取宏（硬编码 = 版本行与产物脱节）。
  S2  K_SYS_REG       my_qAddOperation 必须注册到 [NSOperationQueue class]
                      + @selector(addOperation:) + &orig_qAddOperation，
                      整条调用形态全等（挂错类/selector = 全部挂空，正是
                      v1.6.18 三轮失败的形态）；qHook 自证必须基于 orig
                      指针三元式，不能恒 1（永真自证 = 摆设）。
  S3  K_SYS_FILTER    my_qAddOperation 只拦 MZAsyncExtractionOperation，
                      非目标必须原样 orig 放行 —— 漏判/吞掉 = App 里所有
                      异步 operation 全废（比原始 bug 更糟）。
  S4  K_SYS_PROMPTVC  OkaQShowPrompt 取不到 VC 必须 OkaQDecide(YES) 兜底
                      放行 + gQNoVC++；有 VC 必须 present + 解压/取消
                      两按钮 —— 静默吞掉用户要的解压是禁止形态。
  S5  K_SYS_OK        确认分支必须批量入队（for batch + orig）、记 keep
                      路径、设确认时刻宽限、且 orig 在 dispatch_sync 之外
                      （套进串行队列会死锁）。
  S6  K_SYS_CANCEL    取消分支**绝不**调 orig（用户点取消 = 解压不发生、
                      原文件原地不动），且记 gQDeclinedAt —— 调了 orig
                      就是「点取消照样解压照删」的原始 bug。
  S7  K_SYS_BATCH     gQPendingOps 收集 queue+op、gQPromptShowing 门控
                      只弹一次、决策后 removeAllObjects + 复位、取消后
                      kOkaQBatchWindow 内同批一并丢弃。
  S8  K_SYS_GRACE     确认宽限 kOkaExtConfirmGrace 内连续 operation 直接
                      orig 放行 + gQGrace++（否则同批每个都弹一次窗）。
  S9  K_SYS_UNLINK    OkaForceNoUnlink 无条件 *raw = 0（独立成行，不在
                      if 里）+ gEngUnlinkSeenCount++ + ivar_getOffset +
                      (__bridge void *) + 保留 old 计数 —— 修 v1.6.18
                      engUnlinkOff=0 自证失真 / ARC compile error 复发。
  S10 K_SYS_STARTSELF my_mzStart 里 gQAddSeen==0 时 gQStartUnconfirmed++
                      —— 自证「设备 build 直接 [op start] 绕过队列」，
                      下一轮装机一次定位，不必再猜。
  S11 K_SYS_XFER      13 个 /oka-xfer 自证字段齐全，且每个字段**值映射
                      到正确计数变量**（张冠李戴 = 自证彻底失真）。
  S12 K_SYS_ARC       v1.6.19 新增函数体不引入裸 id→void * cast ——
                      v1.6.18 首轮 CI 三 job 全红就红在这一行，本机无
                      clang，源码闸门是唯一本地防线。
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

K_SYS_TAG = "sysTag"
K_SYS_REG = "sysReg"
K_SYS_FILTER = "sysFilter"
K_SYS_PROMPTVC = "sysPromptVC"
K_SYS_OK = "sysOK"
K_SYS_CANCEL = "sysCancel"
K_SYS_BATCH = "sysBatch"
K_SYS_GRACE = "sysGrace"
K_SYS_UNLINK = "sysUnlink"
K_SYS_STARTSELF = "sysStartSelf"
K_SYS_XFER = "sysXfer"
K_SYS_ARC = "sysArc"

# /oka-xfer 字段 -> 计数变量。精确值映射，不是「字段存在」。
XFER_MAP = {
    "qHook": "gQHookOK",
    "qSeen": "gQAddSeen",
    "qExtract": "gQExtractSeen",
    "qPrompt": "gQPrompt",
    "qOK": "gQOK",
    "qCancel": "gQCancel",
    "qNoVC": "gQNoVC",
    "qGrace": "gQGrace",
    "clsFBC": "gQClsFBC",
    "clsGrid": "gQClsGrid",
    "clsExt": "gQClsExt",
    # v1.6.22：engUnlinkSeen 随「保留原文件」撤除。
    "startUnconfirmed": "gQStartUnconfirmed",
}

# 注册调用的完整形态。整串全等，不用子串包含（类名尾笔加 X 会恒真放行）。
REG_RE = re.compile(
    r"HookInstanceMethod\(\s*\[NSOperationQueue class\]\s*,\s*"
    r"@selector\(addOperation:\)\s*,\s*"
    r"\(IMP\)my_qAddOperation\s*,\s*\(void\s*\*\*\)\s*&orig_qAddOperation",
    re.S)

NEW_FN_SIGS = (
    "static NSString *OkaPathFromExtractionOp(",
    "static void OkaQDecide(",
    "static void OkaQShowPrompt(",
    "static void my_qAddOperation(",
    "static BOOL OkaForceNoUnlink(",
)


def run(code):
    fails = []
    notes = []

    def bad(key, msg):
        if key not in fails:
            fails.append(key)
            notes.append("[%s] %s" % (key, msg))

    # ---- S1 版本宏形态 + ver 取宏 ----
    # ★ v1.6.20 修正判据缺陷：原来把期望值钉死成 "v1.6.19"，于是每次升级
    #   版本闸门都会误红（v1.6.20 实测：功能全对、闸门红在版本号上）。
    #   「宏 == 本次 VERSION」这件事由 build.sh 的 buildTagMatch 判据负责
    #   （它能读环境变量 $VERSION）。本闸门只该管两件与版本号无关的事：
    #     ① 宏存在且是合法的 vX.Y.Z 形态（不是空、不是旧格式）；
    #     ② /oka-xfer 的 ver 字段必须取这个宏（硬编码会让版本行与产物脱节）。
    m = re.search(r'#define\s+OKA_BUILD_TAG\s+@"([^"]+)"', code)
    if m is None:
        bad(K_SYS_TAG, "找不到 #define OKA_BUILD_TAG：装机核对版本号全靠它。")
    elif not re.match(r'^v\d+\.\d+\.\d+$', m.group(1)):
        bad(K_SYS_TAG, 'OKA_BUILD_TAG 是 @"%s"，不是合法的 vX.Y.Z 形态。' % m.group(1))
    if not re.search(r'\[d setObject:OKA_BUILD_TAG forKey:@"ver"\]', code):
        bad(K_SYS_TAG, "/oka-xfer 的 ver 不是取 OKA_BUILD_TAG：硬编码版本串会与产物脱节。")

    # ---- S2 系统类注册形态 + qHook 自证 ----
    if not REG_RE.search(code):
        bad(K_SYS_REG,
            "my_qAddOperation 的注册不是 [NSOperationQueue class] + "
            "@selector(addOperation:) + (IMP)my_qAddOperation + "
            "&orig_qAddOperation 的完整形态：挂错类/selector 就是 v1.6.18 "
            "三轮真机「UI 钩全挂空」的原样复发。")
    if not re.search(r"gQHookOK\s*=\s*orig_qAddOperation\s*\?\s*1\s*:\s*0\s*;", code):
        bad(K_SYS_REG, "qHook 自证不是基于 orig 指针三元式（恒 1 = 钩没挂上也报成功，"
                       "自证变摆设）。")

    # ---- S3 只拦解压 operation，非目标原样放行 ----
    qb = _fn_body(code, "static void my_qAddOperation(")
    if qb is None:
        bad(K_SYS_FILTER, "找不到 my_qAddOperation 函数体：系统层拦截没落地。")
    else:
        if not re.search(r'NSClassFromString\(@"_TtC9BNArchive26MZAsyncExtractionOperation"\)', qb):
            bad(K_SYS_FILTER, "my_qAddOperation 没按 mangled 名取解压 operation 类。")
        if "isKindOfClass:extCls" not in qb:
            bad(K_SYS_FILTER, "my_qAddOperation 没有 isKindOfClass 判定：会拦下 App "
                              "里所有异步 operation（比原 bug 更糟）。")
        if not re.search(
                r"if\s*\([^)]*!\[op isKindOfClass:extCls\][^)]*\)\s*\{\s*"
                r"orig_qAddOperation\(self,\s*_cmd,\s*op\);\s*return;\s*\}", qb, re.S):
            bad(K_SYS_FILTER, "非目标 operation 没有原样 orig 放行 + return："
                              "会被静默吞掉，App 大面积异步任务失效。")

    # ---- S4 弹窗兜底 + 两按钮 ----
    sp = _fn_body(code, "static void OkaQShowPrompt(")
    if sp is None:
        bad(K_SYS_PROMPTVC, "找不到 OkaQShowPrompt 函数体：点压缩包没有提示。")
    else:
        nvc = _fn_body(sp, "if (![vc isKindOfClass:")
        if nvc is None:
            bad(K_SYS_PROMPTVC, "OkaQShowPrompt 没有「取不到 VC」分支。")
        else:
            if "OkaQDecide(YES)" not in nvc:
                bad(K_SYS_PROMPTVC, "取不到顶层 VC 时没有 OkaQDecide(YES) 兜底放行："
                                    "会静默吞掉用户要的解压（禁止形态）。")
            if "gQNoVC++" not in nvc:
                bad(K_SYS_PROMPTVC, "取不到 VC 时没有 gQNoVC++：装机分不清"
                                    "「弹了窗用户没看见」与「根本弹不出来」。")
        if "presentViewController:ac animated:YES completion:nil" not in sp:
            bad(K_SYS_PROMPTVC, "OkaQShowPrompt 没有 present 弹窗。")
        if 'actionWithTitle:@"解压"' not in sp or 'actionWithTitle:@"取消"' not in sp:
            bad(K_SYS_PROMPTVC, "确认框缺「解压」或「取消」按钮。")
        if "OkaQDecide(NO)" not in sp:
            bad(K_SYS_PROMPTVC, "取消按钮没有走 OkaQDecide(NO)：取消等于没取消。")

    # ---- S5 / S6 确认与取消分支（按 if/else 块切，不全局搜） ----
    dec = _fn_body(code, "static void OkaQDecide(")
    if dec is None:
        bad(K_SYS_OK, "找不到 OkaQDecide 函数体。")
        bad(K_SYS_CANCEL, "找不到 OkaQDecide 函数体。")
    else:
        then = _fn_body(dec, "if (proceed)")
        if then is None:
            bad(K_SYS_OK, "OkaQDecide 里找不到 if (proceed) 确认分支。")
        else:
            if not re.search(r"for\s*\(NSArray\s*\*pair in batch\)", then):
                bad(K_SYS_OK, "确认分支没有遍历 batch：同批只入队第一个 operation。")
            if not re.search(
                    r"orig_qAddOperation\(pair\[0\],\s*@selector\(addOperation:\),\s*op\)", then):
                bad(K_SYS_OK, "确认分支没有把 pending operation 批量入队："
                              "点了「解压」却什么都不解压（假弹窗）。")
            # v1.6.22：「保留原文件」功能已撤，不再要求记 keep-set。
            if not re.search(r"gExtConfirmedAt\s*=\s*now\s*;", then):
                bad(K_SYS_OK, "确认分支没设 gExtConfirmedAt：宽限失效，同批每个 op 都弹窗。")
            if "gQOK++" not in then:
                bad(K_SYS_OK, "确认分支没有 gQOK++ 自证。")
            # 防死锁 / 防重复入队：确认分支里 orig 必须**恰好一次**，
            # 且落在 for batch 之后。只查「第一个 orig 是否在第一个 for
            # 之前」会漏掉「for 之前另起一次入队」的形态（首个 orig 仍在
            # for 之后）——那会重复入队同一个 operation，直接崩。
            ncall = then.count("orig_qAddOperation(")
            fpos = then.find("for (NSArray *pair in batch)")
            opos = then.find("orig_qAddOperation(")
            if ncall != 1 or (fpos >= 0 and opos >= 0 and opos < fpos):
                bad(K_SYS_OK,
                    "确认分支的 orig_qAddOperation 调用数=%d（应为 1）或位置在 "
                    "for batch 之前：重复入队会崩，套进 dispatch_sync 会死锁。"
                    % ncall)
        ei = dec.find("} else {")
        els = _fn_body(dec[ei + 1:], "else") if ei >= 0 else None
        if els is None:
            bad(K_SYS_CANCEL, "OkaQDecide 里找不到 else 取消分支。")
        else:
            if "orig_qAddOperation" in els:
                bad(K_SYS_CANCEL, "取消分支调了 orig_qAddOperation：operation 照样入队，"
                                  "用户点「取消」解压照做、原文件照删 —— 原始 bug 原样复发。")
            if "gQDeclinedAt = now" not in els:
                bad(K_SYS_CANCEL, "取消分支没记 gQDeclinedAt：同批后续 operation "
                                  "收不拢，会再弹一次窗。")
            if "gQCancel++" not in els:
                bad(K_SYS_CANCEL, "取消分支没有 gQCancel++ 自证。")

    # ---- S7 批处理 ----
    if qb is not None:
        if not re.search(r"\[gQPendingOps addObject:@\[self,\s*op\]\]", qb):
            bad(K_SYS_BATCH, "my_qAddOperation 没把 @[queue, op] 收进 gQPendingOps："
                             "确认时无 op 可入队。")
        if not re.search(
                r"if\s*\(!gQPromptShowing\)\s*\{\s*gQPromptShowing\s*=\s*YES;\s*"
                r"needPrompt\s*=\s*YES;\s*\}", qb, re.S):
            bad(K_SYS_BATCH, "缺 gQPromptShowing 门控：同批每个 operation 弹一次窗。")
        # ★ v1.6.21 判据反转：原来的 `if (now - gQDeclinedAt < window) return;`
        #   是**全局时间戳**判据，会把「取消后 2 秒内点任何别的压缩包」都当同批
        #   静默丢弃 —— 正是装机反馈「不是每次都弹窗，不知道规律」的根因。
        #   现在要求：丢弃必须**同时**满足「时间窗内」与「同一个文件」，
        #   且丢弃时要记 qBatchDrop（让它可见，而不是无声吞掉）。
        if "kOkaQBatchWindow" not in qb:
            bad(K_SYS_BATCH, "缺 kOkaQBatchWindow：取消后同批收尾会重复弹窗。")
        elif not re.search(r"gQDeclinedPath", qb):
            bad(K_SYS_BATCH,
                "同批丢弃判据只看时间不看文件（gQDeclinedPath 缺失）："
                "用户取消后 2 秒内点任何别的压缩包都会被静默吞掉，"
                "正是「不是每次都弹窗」的根因。必须同时比对文件路径。")
        elif not re.search(r"gQBatchDrop\s*\+\+", qb):
            bad(K_SYS_BATCH,
                "同批丢弃没有计 gQBatchDrop：operation 被无声吞掉，"
                "装机时分不清「用户没点」与「被插件吃了」。")
    if dec is not None:
        if "[gQPendingOps removeAllObjects]" not in dec:
            bad(K_SYS_BATCH, "OkaQDecide 决策后没清空 gQPendingOps："
                             "下次确认会重复入队旧 operation。")
        if "gQPromptShowing = NO" not in dec:
            bad(K_SYS_BATCH, "OkaQDecide 没有复位 gQPromptShowing："
                             "弹过一次之后永远不再弹窗。")

    # ---- S7b 系统层宽限必须比对文件（v1.6.23 修回归） ----
    # v1.6.21 只给 UI 五钩加了 sameFile，系统层这条路漏了 —— 结果是
    # 「只要解压过一次就不再弹」。两处判据必须一致。
    # 必须是**真的比对**：出现 isEqualToString:gOkaGracePath，
    # 且宽限 if 的前缀里有那个布尔结果变量。只提变量名不算
    # （可以写成 BOOL same = YES; ... if (same && 时间) —— 那是假比对）。
    if not re.search(r"isEqualToString:\s*gOkaGracePath", qb):
        bad(K_SYS_BATCH,
            "系统层宽限判据没有拿 operation 路径与 gOkaGracePath 做真比对："
            "只看时间（now - gExtConfirmedAt < 120s）时，解压过一次后两分钟内"
            "点任何压缩包都被静默放行 —— 正是用户反馈的「解压过一次就不再弹」。")
    elif not re.search(r"if\s*\(\s*sameOpFile\s*&&\s*now\s*-\s*gExtConfirmedAt\s*<", qb):
        bad(K_SYS_BATCH,
            "系统层宽限 if 的前缀没有 sameOpFile 文件判定（看似比对了但没用）："
            "宽限条件实际只看时间，一次解压后 120s 内永不弹窗。")

    # ---- S8 确认宽限 ----
    # ★ v1.6.23：不能再按 "if (now - gExtConfirmedAt < kOkaExtConfirmGrace)"
    #   这个精确串取块 —— 宽限判据现在是
    #   `if (sameOpFile && now - gExtConfirmedAt < kOkaExtConfirmGrace)`，
    #   精确串匹配会直接失效（今天实测踩到）。改成按 { 起的花括号配对取块，
    #   这样前置条件怎么改都不影响判据。
    if qb is not None:
        gr = _fn_body(qb, "if (now - gExtConfirmedAt < kOkaExtConfirmGrace)")
        if gr is None:
            gr = _fn_body(qb, "now - gExtConfirmedAt < kOkaExtConfirmGrace")
        if gr is None:
            bad(K_SYS_GRACE, "my_qAddOperation 缺 kOkaExtConfirmGrace 确认宽限分支。")
        else:
            if "gQGrace++" not in gr:
                bad(K_SYS_GRACE, "宽限分支没有 gQGrace++ 自证。")
            if not re.search(r"orig_qAddOperation\(self,\s*_cmd,\s*op\);", gr):
                bad(K_SYS_GRACE, "宽限分支没有 orig 放行：确认后同批其余 "
                                 "operation 被静默吞掉，解压只做一半。")

    # ---- S9b v1.6.24 自动改名：必须做真比对且必须用 link ----
    # 拦 rename 的正确形态是「认出签名后 link()，而不是直接 return 假装成功」。
    # 直接拦会让 App 拿一个不存在的 .zip 去解压而失败。
    # 必须匹配**函数定义**（static BOOL + 两个 NSString\* 形参），不能只匹配调用点：
    # 把定义改名而调用点不变时，调用点匹配仍然命中 —— 判据就变成摆设。
    if not re.search(r"static\s+BOOL\s+OkaIsAutoZipRename\(NSString\s+\*\w+\s*,\s*NSString\s+\*\w+\)", code):
        bad(K_SYS_BATCH,
            "v1.6.24 找不到 OkaIsAutoZipRename：没有自动改名签名判定，"
            "hook 会对所有 move/copy 生效，必然误伤用户正常的移动与复制。")
    if not re.search(r"if\s*\(\s*s\s*&&\s*t\s*&&\s*link\(\s*s\s*,\s*t\s*\)\s*==\s*0\s*\)", code):
        bad(K_SYS_BATCH,
            "认出自动改名后没有走 link()：直接 return YES 假装 move 成功时，"
            "App 会拿一个不存在的 .zip 去解压 → 解压失败。必须 link() 让 "
            ".zip 成为同一 inode 的第二个名字。")
    if "gZipRenameFallback++" not in code:
        bad(K_SYS_BATCH,
            "link 失败没有 gZipRenameFallback 计数：装机时分不清"
            "「没触发」与「触发了但 link 失败退回原名操作」。")

    # ---- S9c v1.6.25 link 出来的 .zip 必须被清理 ----
    # 装机实测 v1.6.24：点 ipa 后 ipa 还在（link 方案生效），但多出一个同名
    # .zip —— 用户不要这个多余文件。清理必须满足三点：
    #   ① 时机在 orig_mzMain 之后（main() 返回 = 解压任务干完；在 start 时删
    #      则解压器可能中途重新打开该路径而失败）
    #   ② 只删**登记过**的路径（绝不能遍历目录删 zip —— 会误删用户自己的）
    #   ③ 有计数（装机时分不清「没触发」与「触发了但删失败」）
    if not re.search(r"OkaCleanupZipLinks\(\);", code):
        bad(K_SYS_BATCH,
            "v1.6.25 没有 OkaCleanupZipLinks() 调用：link 出来的 .zip 会一直"
            "留在目录里，用户看到一个多余的同名 zip 文件。")
    # ① 时机：orig_mzMain(self, _cmd); 之后必须紧跟清理调用
    mz = re.search(r"orig_mzMain\(self,\s*_cmd,\s*op\);(\s*OkaCleanupZipLinks\(\);)?",
                   code)
    if mz and not mz.group(1):
        bad(K_SYS_BATCH,
            "OkaCleanupZipLinks 没紧跟 orig_mzMain 之后：在 start 时就删会让"
            "解压器中途重新打开 .zip 路径而失败。清理必须等 main() 返回。")
    # ② 只删登记路径：必须通过 gOkaZipLinkPaths 取，不得直接扫目录
    # ★ 必须查**取 paths 的那一行**来自 gOkaZipLinkPaths，而不是查全局有没
    #   有这个名字：只改 copy 那一行、数组声明还留着时，全局检查照样通过。
    if not re.search(r"paths\s*=\s*\[\(gOkaZipLinkPaths\s*\?:\s*@\[\]\)\s*copy\]", code):
        bad(K_SYS_BATCH,
            "清理的 paths 不是从 gOkaZipLinkPaths 登记表取的：若改成遍历目录删 .zip，"
            "会误删用户自己的压缩包 — 那是不可逆的数据事故。")
    # 清理函数里不得出现 contentsOfDirectory（那就是在扫目录）
    if re.search(r"static void OkaCleanupZipLinks[\s\S]{0,600}?contentsOfDirectory", code):
        bad(K_SYS_BATCH,
            "OkaCleanupZipLinks 里出现 contentsOfDirectory：它在扫目录而不是"
            "查登记表，会误删用户自己的压缩包。")
    if "containsObject:dst" not in code:
        bad(K_SYS_BATCH,
            "link 成功后没把 dst 登记进 gOkaZipLinkPaths：清理表为空 = "
            "zipCleanup 恒 0，.zip 永远清不掉。")
    if "gZipCleanupCount++" not in code:
        bad(K_SYS_BATCH,
            "清理没有 gZipCleanupCount 计数：装机时分不清「没触发」与"
            "「触发了但 removeItem 失败」。")

    # ---- S9d v1.6.26 清理必须覆盖取消出口 ----
    # v1.6.25 装机数据：zipRenameLinkOK=2 / zipCleanup=0 / engMain=0 / qCancel=2
    #   —— 用户全取消，operation 从未入队，my_mzMain 不跑，清理永不执行。
    # 根因：改名（link）发生在弹窗之前，与用户选什么无关；收尾却只做了
    #   「确认解压」那一条路。取消是最高频路径，漏它 = 整个清理白做。
    # 判据：**两个出口**都要调 OkaCleanupZipLinks();
    if code.count("OkaCleanupZipLinks();") < 2:
        bad(K_SYS_BATCH,
            "OkaCleanupZipLinks() 调用少于 2 处：清理只挂在一个出口上。"
            "若只挂 my_mzMain（解压完成），用户点取消时 operation 从未入队、"
            "main 不跑 → 清理永不执行（v1.6.25 装机实测 linkOK=2/cleanup=0）。")
    # 取消分支必须调：OkaQDecide 的 else 块里要有（用「丢弃」注释定位 else 尾部）
    qd = _fn_body(code, "static void OkaQDecide(")
    if qd is not None:
        ei = qd.find("} else {")
        if ei < 0:
            bad(K_SYS_BATCH, "OkaQDecide 找不到 else 取消分支。")
        else:
            tail = qd[ei:]
            if "OkaCleanupZipLinks();" not in tail:
                bad(K_SYS_BATCH,
                    "取消分支（OkaQDecide 的 else）没有调 OkaCleanupZipLinks()："
                    "用户点取消时 operation 从未入队、main 不跑 → link 出来的 "
                    ".zip 永远清不掉。取消是最高频路径，这条漏了等于白做。")

    # ---- S9e v1.6.27 block 模式：让 zip 压根不出现 ----
    # 用户 v1.6.25 装机后新诉求：不要 zip 出现，而不是出现后删。
    # v1.6.24 实测 qOK=0 而 zip 仍出现 → 改名与「是否解压」解耦，
    # 所以「解压是否还需要 .zip 路径」是可独立验证的问题。
    # 但直接拦有未验证风险（App 若仍拿 .zip 解压会失败），故给两种模式、
    # 用 plist 切回，并用这一轮装机定论。
    if not re.search(r'OkaZipRenameDivert\(NSString \*src, NSString \*dst, BOOL \*out_OK\)', code):
        bad(K_SYS_BATCH, "v1.6.27 找不到 OkaZipRenameDivert 定义。")
    # block 分支必须存在
    if not re.search(r'if\s*\(\s*\[gZipRenameMode isEqualToString:@"block"\]\s*\)', code):
        bad(K_SYS_BATCH,
            "v1.6.27 没有 block 分支：只能「建 .zip 再删」，用户看不到"
            "「压根不出现」这个选项 —— 而那是 v1.6.25 装机后的新诉求。")
    # plist 必须能切回
    # 必须查**实际读取那一行**（d[@"NoZipRenameMode"] → gZipRenameMode），
    # 而不是查全局有没有这个字样 —— 只改 if 条件、赋值还在时，
    # 字样检查照样通过（今天实测踩到）。
    if not re.search(r'gZipRenameMode\s*=\s*\[\(NSString \*\)d\[@"NoZipRenameMode"\]\s*copy\]', code):
        bad(K_SYS_BATCH,
            "v1.6.27 没有 plist NoZipRenameMode：block 模式一旦解压失败，"
            "用户没法切回 link 模式，插件失去可回退性。")
    if "gZipRenameBlocked++" not in code:
        bad(K_SYS_BATCH,
            "block 分支没有 gZipRenameBlocked 计数：装机时分不清"
            "「没触发」与「触发了但拦不住」。")

    # ---- S9f v1.6.30 两处状态必须同口径 ----
    # 用户反馈「App 胶囊与 WiFi 传输页状态有时候不一致」。
    # 根因：胶囊走 OkaXferDisplayState()（带 25s latch + H1/H2/H3 滞回），
    #   /oka-xfer 的 state 走 OkaXferStateNow(NO)（裸瞬时值）。keep-alive
    #   空档那一秒 n==0，胶囊显示已连接、网页显示等待中。
    # 判据：/oka-xfer 的 state 必须取显示口径，不能取权威口径。
    #   （不能反过来把胶囊改成权威口径：OkaXferToggle 的开关决策要
    #     「现在到底开没开」，带 latch 会让用户以为开着、点下去却失败。）
    if not re.search(r'OkaXferStateForDisplay\(\)\s*\]\s*forKey:@"state"', code):
        bad(K_SYS_BATCH,
            "v1.6.30 /oka-xfer 的 state 没有取 OkaXferStateForDisplay()："
            "两处状态口径又分开了，App 胶囊与 WiFi 传输页会再次不一致"
            "（胶囊带滞回、网页裸瞬时值）。")
    # 只读口径必须真的只读：函数体内不得出现 gXferConnSeenAt = 的写入。
    #   否则网页轮询（高频）会不断刷新 latch，等于让网页决定 App 侧账本。
    _fb = _fn(code, "static NSInteger OkaXferStateForDisplay(")
    if _fb is None:
        bad(K_SYS_BATCH, "v1.6.30 找不到 OkaXferStateForDisplay 定义")
    elif re.search(r"gXferConnSeenAt\s*=", _fb):
        bad(K_SYS_BATCH,
            "v1.6.30 OkaXferStateForDisplay() 里写了 gXferConnSeenAt："
            "/oka-xfer 被网页轮询高频调用，让它写 latch 等于让网页轮询决定"
            "App 侧的滞回账本，两份职责缠在一起。")
    if not re.search(r'OkaXferStateNow\(NO\)\s*\]\s*forKey:@"authState"', code):
        bad(K_SYS_BATCH,
            "v1.6.30 缺 authState 对照字段：下次再反馈「状态不一致」，"
            "分不清是口径差还是宿主真的在抖，又得从头查。")

    # ---- S10 start 自证「直接 start 绕过队列」 ----
    st = _fn_body(code, "static void my_mzStart(")
    if st is None:
        bad(K_SYS_STARTSELF, "找不到 my_mzStart 函数体。")
    elif not re.search(r"if\s*\(gQAddSeen\s*==\s*0\)\s*gQStartUnconfirmed\+\+", st):
        bad(K_SYS_STARTSELF, "my_mzStart 缺 gQStartUnconfirmed 自证："
                             "若设备 build 直接 [op start] 绕过队列，"
                             "下一轮装机还是只能靠猜。")

    # ---- S11 /oka-xfer 13 字段 + 值映射 ----
    for key, var in XFER_MAP.items():
        if not re.search(
                r'\[d setObject:\[NSNumber numberWithInteger:%s\] forKey:@"%s"\]'
                % (re.escape(var), re.escape(key)), code):
            bad(K_SYS_XFER, '/oka-xfer 的 %s 字段缺失或取值变量不是 %s：'
                            '字段张冠李戴 = 自证彻底失真，装机照着错值排错。'
                            % (key, var))

    # ---- S12 新增函数体不引入裸 id→void * cast ----
    bodies = [b for b in (_fn_body(code, s) for s in NEW_FN_SIGS) if b is not None]
    if not bodies:
        bad(K_SYS_ARC, "一个 v1.6.19 新增函数体都找不到：ARC 判据无从落地。")
    for b in bodies:
        if re.search(r"\(\s*void\s*\*\s*\)\s*op\b", b):
            bad(K_SYS_ARC, "v1.6.19 新增函数里出现裸 (void *)op："
                           "ARC 下 requires a bridged cast（v1.6.18 首轮 CI 全红）。")

    return fails, notes


def _fn(src, header):
    """取 header 起始的函数体（到与之配对的 } 为止）。找不到返回 None。"""
    i = src.find(header)
    if i < 0:
        return None
    j = src.find('{', i)
    if j < 0:
        return None
    depth = 0
    k = j
    n = len(src)
    while k < n:
        if src[k] == '{':
            depth += 1
        elif src[k] == '}':
            depth -= 1
            if depth == 0:
                return src[i:k + 1]
        k += 1
    return None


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
        sys.stderr.write("✗ v1.6.19 系统层收口闸门未通过（%d 项）\n" % len(fails))
        return 1
    sys.stdout.write(
        "✓ v1.6.19 系统层收口：NSOperationQueue addOperation: 挂系统类 / "
        "取消不入队 / 确认批量入队 / 宽限与同批收拢 / unlink 无条件置 NO + "
        "seen 自证 / startUnconfirmed 旁路自证 / 13 字段精确值映射 / 无裸 ARC cast\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
