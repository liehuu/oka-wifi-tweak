#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.16 用户增强一（不抢音频）源码闸门。

用法：python3 devkit/check-v1616-audio.py <Tweak.xm>
退出码 0 = 通过；1 = 有判据未满足；2 = 判据自身不可信（剥注释器自证失败）。

判据盯的不是「AVAudioSession 这几个字出现过」，而是**会让功能静默失效**的
几种形态（全部来自这个功能自己的失效面）：

  A1 K_AUD_HOOKS   四个钩子真的注册了（setActive: 两条 + setCategory: 两条）。
                   只写 my_ 函数不注册 = 一个字节都不生效，界面零变化。
  A2 K_AUD_BLOCK   setActive:YES 的拦截路径必须是「返回 YES 假装成功」，
                   不能是「调用原实现」或「返回 NO」——返回 NO 会让宿主
                   以为激活失败并重试/报错，返回 YES 且不进原实现才既不
                   打断别人也不惊动宿主。
  A3 K_AUD_CATEGORY  category 改写目标必须是 Ambient（kOkaQuietCategory
                   的值就是 @"AVAudioSessionCategoryAmbient"）。改成
                   「直接 return orig 不改写」= Playback 照旧打断别人。
  A4 K_AUD_PREFS   BlockAudio / AllowHostAudio 两个偏好真的读进了全局变量
                   —— 读都不读，plist 里写什么都没有，开关是装饰。
  A5 K_AUD_UNGATED 注册处不能包在 if (gEnableBlockAudio) 里。教训同
                   v1.6.5 快捷菜单：gate 住注册，用户关掉再开必须重装才生效。

每条判据都写了「破坏后应该怎样变红」，由 selftest-v1616.py 逐条注入反证。
"""
import importlib.util
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def _load_stripper():
    """复用 check-nolog.py 的剥注释状态机 —— 写两份必然漂移，
    而判据漂移的后果是"注释当代码"或"代码当注释"两类假红/假绿。"""
    spec = importlib.util.spec_from_file_location(
        "check_nolog", os.path.join(HERE, "check-nolog.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.strip_comments


strip_comments = _load_stripper()

K_AUD_HOOKS = "audHooks"
K_AUD_BLOCK = "audBlock"
K_AUD_CATEGORY = "audCategory"
K_AUD_PREFS = "audPrefs"
K_AUD_UNGATED = "audUngated"


def _fn_body(code, signature):
    """按'函数定义形式'取函数体（不裸 find 函数名）：从 signature 后的
    第一个 { 起做花括号配对，字符串/字符/注释内容里的括号不计。"""
    i = code.find(signature)
    if i < 0:
        return None
    j = code.find("{", i)
    if j < 0:
        return None
    depth = 0
    k = j
    n = len(code)
    while k < n:
        c = code[k]
        if c in "\"'":
            k += 1
            while k < n:
                if code[k] == "\\":
                    k += 2
                    continue
                if code[k] == c:
                    k += 1
                    break
                k += 1
            continue
        if c == "/" and k + 1 < n and code[k + 1] == "/":
            e = code.find("\n", k)
            k = n if e < 0 else e
            continue
        if c == "/" and k + 1 < n and code[k + 1] == "*":
            e = code.find("*/", k + 2)
            k = n if e < 0 else e + 2
            continue
        if c == "{":
            depth += 1
        elif c == "}":
            depth -= 1
            if depth == 0:
                return code[j:k + 1]
        k += 1
    return None


def run(code):
    fails = []
    notes = []

    def bad(key, msg):
        if key not in fails:
            fails.append(key)
            notes.append("[%s] %s" % (key, msg))

    # ---- A1 四个钩子注册 ----
    for sel in ("setActive:error:", "setActive:withOptions:error:",
                "setCategory:error:", "setCategory:mode:options:error:"):
        pat = 'HookInstanceMethod(av, @selector(%s)' % sel
        if pat not in code:
            alt = 'HookInstanceMethod(av, NSSelectorFromString(@"%s")' % sel
            if alt not in code:
                bad(K_AUD_HOOKS,
                    "AVAudioSession 没注册 %s：不抢音频的功能少一条路，" % sel +
                    "宿主换成另一个 SDK 调用形态时就漏拦。")
    # 类查找本身也要在（NSClassFromString(@"AVAudioSession")）
    if 'NSClassFromString(@"AVAudioSession")' not in code:
        bad(K_AUD_HOOKS, "没有 NSClassFromString(@\"AVAudioSession\") 取类：钩子挂不上去。")

    # ---- A2 setActive:YES 拦截路径（v1.6.20 口径重写）----
    # ★ v1.6.16~v1.6.19 的判据要求「拦截时 return YES 假装成功、不调原实现」。
    #   那条设计被真机推翻：假装成功 = session 从没真正激活 = **宿主自己的
    #   播放器也没声音**（用户实测「在 xhub 里打开音乐没有声音」）。
    #   用「关掉功能」实现「不打断」，属于过度拦截。
    # v1.6.20 的正确形态：
    #   ① 激活**真发生**（必须调 orig_avSetActive / orig_avSetActiveOpts）；
    #   ② 但激活前把类别压成 Ambient —— Ambient 与别人混音、尊重静音键，
    #      所以宿主能出声、别人正在播的也不会断。
    # 判据因此反转：不再要求 `return YES;` 短路，改为要求「有 orig 调用」
    # 且「有把类别压成 Ambient 的动作」。
    body = _fn_body(code, "static BOOL my_avSetActive(")
    if body is None:
        bad(K_AUD_BLOCK, "找不到 my_avSetActive 函数体：拦截逻辑没落地。")
    else:
        if "return YES;" in body.split("orig_avSetActive")[0]:
            bad(K_AUD_BLOCK,
                "my_avSetActive 仍在激活前 `return YES;` 短路：session 从不真正激活，"
                "宿主自己的播放器也会没声音（v1.6.20 真机实测的形态）。"
                "应当让激活真的发生，只把类别降级为 Ambient。")
        if "orig_avSetActive(self, _cmd, active, err);" not in body:
            bad(K_AUD_BLOCK, "my_avSetActive 丢了原实现调用：激活永远不会发生，宿主导不出声。")
        if "kOkaQuietCategory" not in body:
            bad(K_AUD_BLOCK,
                "my_avSetActive 激活前没有把类别压成 kOkaQuietCategory(Ambient)："
                "真实激活 + 非 Ambient 类别 = 会打断别人正在播的音频。")
        if "gAllowHostAudio" not in body:
            bad(K_AUD_BLOCK, "my_avSetActive 不读 AllowHostAudio：用户没有任何放行宿主音频的口子。")
    # withOptions 变体同口径（单独判：它是第二条真实调用路径）
    body2 = _fn_body(code, "static BOOL my_avSetActiveOpts(")
    if body2 is None:
        bad(K_AUD_BLOCK, "找不到 my_avSetActiveOpts 函数体：setActive:withOptions:error: 路线没人拦。")
    else:
        if "return YES;" in body2.split("orig_avSetActiveOpts")[0]:
            bad(K_AUD_BLOCK,
                "my_avSetActiveOpts 仍在激活前 `return YES;` 短路：宿主导不出声。")
        if "orig_avSetActiveOpts(" not in body2:
            bad(K_AUD_BLOCK, "my_avSetActiveOpts 丢了原实现调用：withOptions 路线永远不会激活。")
        if "kOkaQuietCategory" not in body2:
            bad(K_AUD_BLOCK,
                "my_avSetActiveOpts 激活前没有把类别压成 Ambient：会打断别人。")

    # ---- A3 category 改写目标必须是 Ambient ----
    if not re.search(r'static NSString \*const kOkaQuietCategory\s*=\s*@"AVAudioSessionCategoryAmbient";', code):
        bad(K_AUD_CATEGORY, "kOkaQuietCategory 没有定义成 AVAudioSessionCategoryAmbient：改写目标不对。")
    # v1.6.20：宿主二进制里 setCategory:withOptions:error: 有 selref（实证），
    # 之前漏挂 —— 从这条路设 Playback 会绕过降级。四个入口都要在。
    for fn in ("my_avSetCategory", "my_avSetCategoryMode", "my_avSetCategoryOpts"):
        body = _fn_body(code, "static BOOL %s(" % fn)
        if body is None:
            bad(K_AUD_CATEGORY, "找不到 %s 函数体。" % fn)
        elif "kOkaQuietCategory" not in body:
            bad(K_AUD_CATEGORY,
                "%s 没有把 loud category 改写成 kOkaQuietCategory：Playback 照旧打断别人。" % fn)
    if "setCategory:withOptions:error:" not in code:
        bad(K_AUD_CATEGORY,
            "没有注册 setCategory:withOptions:error: 钩：宿主确实在用这个方法设类别"
            "（Blinker 二进制 selref 实证），漏挂 = 从这条路设 Playback 时不被降级。")
    if "OkaIsLoudCategory" not in code:
        bad(K_AUD_CATEGORY, "缺 OkaIsLoudCategory：哪些 category 需要降级没有判据。")

    # ---- A4 两个偏好读进全局 ----
    for key, var in (("BlockAudio", "gEnableBlockAudio"),
                     ("AllowHostAudio", "gAllowHostAudio")):
        if not re.search(r'd\[@"%s"\]\s*\)\s*%s\s*=' % (re.escape(key), re.escape(var)), code):
            bad(K_AUD_PREFS,
                "LoadPrefs 没读 %s 到 %s：plist 里写什么都没有，开关是装饰。" % (key, var))

    # ---- A5 注册不能 gate 住 ----
    reg_pos = code.find("HookInstanceMethod(av, @selector(setActive:error:),")
    if reg_pos < 0:
        pass  # A1 已报
    else:
        window = code[max(0, reg_pos - 1200):reg_pos]
        if re.search(r"if\s*\(\s*gEnableBlockAudio\s*\)", window):
            bad(K_AUD_UNGATED,
                "音频钩子注册被包在 if (gEnableBlockAudio) 里：关掉再开必须重装才生效"
                "（v1.6.5 快捷菜单同款教训）。")

    # ---- A6 函数指针的声明顺序（v1.6.20 CI 实测）----
    # v1.6.20 首轮 CI 三 job 全红在：
    #   use of undeclared identifier 'orig_avSetCategory'
    #   call to undeclared function 'orig_avSetCategory' (ISO C99 不支持隐式声明)
    #   redefinition of 'orig_avSetCategory' as different kind of symbol
    # 三个错同源：my_avSetActive 在激活前要压类别，引用了定义在它之后的
    # 函数指针，却没有任何前向声明。本机没有 clang，静态闸门（当时）看不出来。
    #
    # 判据（不依赖 `= NULL` 这一种写法 —— 前向声明也可以是不带初始化的
    # `static T name;`，只找 `= NULL` 会对这种形态彻底失明，实测踩过）：
    #   取「声明行」= static/extern + 类型 + 名字 + `;` 或 `= ...;`
    #   取「首次使用行」= 该名字出现在别的语句里（调用 / 取地址 / 判空）
    #   要求 首次使用行 > 声明行。
    for name in ("orig_avSetCategory", "orig_avSetActive",
                 "orig_avSetCategoryMode", "orig_avSetCategoryOpts",
                 "orig_avSetActiveOpts"):
        declpat = re.compile(
            r"^[ \t]*(?:static|extern)[ \t]+[A-Za-z_]\w*[ \t]+%s[ \t]*(?:=[^;]*)?;"
            % re.escape(name), re.M)
        decls = [mm.start() for mm in declpat.finditer(code)]
        uses = [mm.start() for mm in re.finditer(r"\b%s\b" % re.escape(name), code)]
        if not uses:
            continue   # 该指针整个没出现：由 A1「没注册」那条报，不重复报
        if not decls:
            # 被使用但**没有任何声明** —— 这正是 v1.6.20 首轮 CI 的形态：
            # my_avSetActive 用了 orig_avSetCategory，而它只在后面才定义。
            first_use = min(uses)
            bad(K_AUD_BLOCK,
                "%s 被使用（第 %d 行）但全文件没有任何 static/extern 声明："
                "C99 下是「call to undeclared function」+「redefinition as "
                "different kind of symbol」两条硬错误（v1.6.20 首轮 CI 三 job "
                "全红就是这个）。必须在首次使用之前补 `static <类型> %s;`。"
                % (name, code[:first_use].count("\n") + 1, name))
            continue
        first_decl = min(decls)
        # 该名字在声明之外的所有出现
        uses = []
        for mm in re.finditer(r"\b%s\b" % re.escape(name), code):
            if mm.start() in decls:
                continue
            if any(d0 <= mm.start() < d0 + 200 and code[d0:mm.start()].count(";") == 0
                   for d0 in decls):
                continue   # 落在声明语句自身范围内
            uses.append(mm.start())
        if not uses:
            continue
        first_use = min(uses)
        if first_use < first_decl:
            line = code[:first_use].count("\n") + 1
            bad(K_AUD_BLOCK,
                "%s 在第 %d 行就被使用、但声明在第 %d 行之后（或根本没有）："
                "C99 下是「call to undeclared function」+「redefinition as "
                "different kind of symbol」两条硬错误（v1.6.20 首轮 CI 三 job "
                "全红就是这个形态）。必须在首次使用之前补 `static <类型> %s;`。"
                % (name, line, code[:first_decl].count("\n") + 1, name))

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
        sys.stderr.write("✗ v1.6.16 音频闸门未通过（%d 项）\n" % len(fails))
        return 1
    sys.stdout.write("✓ v1.6.16 音频：四钩注册 / 假装成功 / Ambient 降级 / 偏好双开关 / 注册不 gate\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())