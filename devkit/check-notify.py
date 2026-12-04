#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""通知浮层 OkaToast 的闸门 + 反证。

为什么必须单独一个闸门
====================
用户 v1.6.25 装机后反馈：「出一个错误就在顶部多一行，通知多了顶部堆成
一大串、把文件列表往下顶，还没有一键清除的入口」。

v1.6.28 的修法是把通知从文档流（原页面 #alerts）改成 fixed 浮层，
顺带解决四件事：限量、同类去重合并、自动消失（悬停暂停）、一键清除。
这四条每一条都曾在原实现里缺失，且都是「用户看得见但代码里不容易发现
被改坏」的性质 —— 所以逐条做判据，并对每条配破坏样本。

用法：python3 devkit/check-notify.py Tweak.xm
"""
import importlib.util
import os
import re
import sys

P = "web/oka-wifi.js"
BS = chr(92)   # 单个反斜杠：写正则用，避免 heredoc/shell 转义踩坑
Q = '"'


def strip_comments(s):
    """剥 /* */ 与 //，字符串字面量占位。与 build.sh 的同名逻辑一致，
    否则注释里的关键串会让判据假通过（v1.1.8 踩过）。"""
    out = []
    i = 0
    n = len(s)
    while i < n:
        c = s[i]
        if c == Q:
            out.append(c)
            i += 1
            while i < n:
                out.append(s[i])
                if s[i] == "\\" and i + 1 < n:
                    out.append(s[i + 1])
                    i += 2
                    continue
                if s[i] == Q:
                    i += 1
                    break
                i += 1
            continue
        if c == "/" and i + 1 < n and s[i + 1] == "*":
            i += 2
            while i + 1 < n and not (s[i] == "*" and s[i + 1] == "/"):
                i += 1
            i += 2
            continue
        if c == "/" and i + 1 < n and s[i + 1] == "/":
            while i < n and s[i] != "\n":
                i += 1
            continue
        out.append(c)
        i += 1
    return "".join(out)


def main():
    raw = open(P, encoding="utf-8").read()
    css = open("web/oka-wifi.css", encoding="utf-8").read()
    css_stripped = strip_comments(css)
    code = strip_comments(raw)
    fails = []

    # N1 浮层必须 fixed：否则又变回文档流，会把页面内容顶下去
    m = re.search(r"#oka-toasts\s*\{([^}]*)\}", css)
    if not m:
        fails.append("N1 css: 找不到 #oka-toasts 规则")
    else:
        body = m.group(1)
        if "position: fixed" not in body.replace("  ", " "):
            fails.append("N1 css: #oka-toasts 不是 position:fixed —— "
                         "又变回文档流，会把文件列表整片往下顶")
        if "pointer-events: none" not in body.replace("  ", " "):
            fails.append("N1 css: #oka-toasts 缺 pointer-events:none —— "
                         "整块浮层区域会挡住页面上的点击")

    # N2 限量：超了必须挤掉最早的（否则又无限堆）
    if "while (items.length >= MAX)" not in code:
        fails.append("N2 js: 缺限量逻辑（items.length >= MAX 时不淘汰最早的）——"
                     "通知多了又堆成一串")

    # N3 同类去重：同 key 必须只更新+计数，不新增条目
    if "items[i].key !== key" not in code and "items[i].key !== key" not in code:
        fails.append("N3 js: 缺同 key 去重判断 —— 同一错误反复出现会刷出 N 条")
    if "it.count += 1" not in code:
        fails.append("N3 js: 去重时没有累计计数 —— 用户看不出同一件事发生了 N 次")

    # N4 自动消失 + 悬停暂停
    if "TTL" not in code or "setTimeout(function () { remove(it); }" not in code:
        fails.append("N4 js: 缺自动消失计时 —— 通知要用户手动逐条关")
    if "'mouseenter'" not in code and "mouseenter" not in code:
        fails.append("N4 js: 缺 mouseenter 暂停 —— 通知会一闪就没，用户来不及看")

    # N5 一键清除：JS 绑定与 CSS 规则两边都要在，且判据必须带边界。
    #    （只查一边 = 按钮存在但没样式，或样式在但点击没绑）
    # !! 边界不能省：把类名改成 .oka-toasts-clear-x 时，
    #    "#oka-toasts .oka-toasts-clear" in css 仍为真（前者含后者作前缀），
    #    于是「规则被改名」完全拦不住。带引号 / 带 { 开头才能钉死。
    if not re.search(r'[\"]oka-toasts-clear[\"]', code):
        fails.append("N5 js: 缺一键清除的事件绑定（不带引号边界的检查不算）")
    if "function clear()" not in code:
        fails.append("N5 js: 缺 clear() 实现")
    if not re.search(r"#oka-toasts " + BS + ".oka-toasts-clear " + BS + "s*" + BS + "{", css):
        fails.append("N5 css: 缺 .oka-toasts-clear 规则 —— 清除按钮没样式、看不见")
    # 负向：不得出现改名变体（防换个类名绕过去）
    if "oka-toasts-clear-" in code or "oka-toasts-clear-" in css:
        fails.append("N5: 出现 oka-toasts-clear- 变体类名 —— 一键清除被改名绕过了")

    # N6 showResult 必须改走浮层，且签名不动（调用点零改动）
    m6 = re.search(r"function showResult\([^)]*\)\s*\{(.{0,200}?)\}", code, re.S)
    if not m6:
        fails.append("N6 js: 找不到 showResult 定义")
    elif "OkaToast.show(" not in m6.group(1):
        fails.append("N6 js: showResult 没走 OkaToast —— 结果条又回到文档流")
    if "#alerts" in code and "OkaToast" in code:
        # 只允许出现在注释里（已剥），剥后仍出现说明真的还在往 #alerts 写
        for line in code.split("\n"):
            if "#alerts" in line and "OkaToast" not in line:
                fails.append("N6 js: 仍有代码在写 #alerts（剥注释后）：%s"
                             % line.strip()[:60])
                break

    # N7 初始化失败不能往文档流 prepend（每失败一次堆一条、无 close）
    #    判据按**白名单**写，不按关键字：剥注释后 prepend( 只允许出现在
    #    toast 列表那一处（把新条目插到浮层顶部）。别处出现就是往文档流塞，
    #    无论它塞的是不是 alert。
    #    第一版按关键字找同行的 alert 字样，被换行绕过：prepend( 与
    #    <div class=\"alert\"> 分居两行，[^\n]* 匹配不到 —— 判据变摆设。
    pre = [l.strip() for l in code.split("\n") if "prepend(" in l]
    for t in pre:
        if "oka-toasts-list" not in t:
            fails.append("N7 js: 有 prepend( 不在 toast 列表上（往文档流塞）：%s" % t[:70])
            break

    # N9 死规则不得复活
    #    v1.6.28 装机验证产物时发现的：CSS 里还留着 .oka-result-alert 规则，
    #    而 JS 早已不创建这个 class —— 死样式留着会在以后改动时误导人
    #    （让人以为结果条还在文档流里）。剥注释后不得再出现。
    # ★ 必须用剥注释后的 css_stripped：注释里提到这个 class 是合法的
    #   （写改动说明要提它），拿未剥的原文查就是假 FAIL —— 这类错
    #   build.sh 的 window.location 判据也踩过。
    if "oka-result-alert" in css_stripped:
        fails.append("N9 css: 出现死规则 .oka-result-alert —— 结果条已改走浮层，"
                     "这个 class 没有任何 JS 再创建")

    # N8 空容器不能占版面
    if "toggle(items.length > 0)" not in code:
        fails.append("N8 js: 空容器没有按条数隐藏 —— 顶部会留一条常驻标题栏")

    if fails:
        for f in fails:
            sys.stderr.write("  ✗ [%s] %s\n" % (f.split(":", 1)[0], f))
        sys.stderr.write("✗ 通知浮层闸门未通过（%d 项）\n" % len(fails))
        return 1
    sys.stdout.write("✓ 通知浮层：fixed 不占文档流 / 限量 / 同类去重计数 / "
                     "自动消失+悬停暂停 / 一键清除 / showResult 已切换 / "
                     "无文档流 prepend / 空容器隐藏\n")
    return 0


if __name__ == "__main__":
    os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    sys.exit(main())