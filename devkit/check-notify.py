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
    # 必须在 add() 和 adopt() 两个函数体内**都**有：v1.6.29 起两条入口
    # 都产出 toast，只堵一条那条就会绕过限量重新堆起来。
    for _h in ("function add(", "function adopt("):
        _b = _fn(code, _h)
        if _b is None or "while (items.length >= MAX)" not in _b:
            fails.append("N2 js: %s 里缺限量淘汰（items.length >= MAX 时不淘汰最早的）—— 通知多了又堆成一串" % _h[:-2])
    # N3 同类去重：同 key 必须只更新+计数，不新增条目
    # 按函数体查：add/adopt 都要有同 key 去重（共用了写法，但都要有）
    for _h in ("function add(", "function adopt("):
        _b = _fn(code, _h)
        if _b is None or "items[i].key !== key" not in _b:
            fails.append("N3 js: %s 里缺同 key 去重判断 —— 同一错误反复出现会刷出 N 条" % _h[:-2])
    if "count += 1" not in code:
        fails.append("N3 js: 去重时没有累计计数 —— 用户看不出同一件事发生了 N 次")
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
    # N7 不许把通知塞回文档流
    #    ★ v1.6.29 修：原先是白名单式「prepend( 只允许出现在 oka-toasts-list
    #    那一处」，结果把 adopt() 里往已接管节点内部插计数标签的合法用法
    #    （$n.prepend('<span class="oka-toast-count">')）也拦了 —— 假 FAIL。
    #    假 FAIL 比漏报更危险：它会让人去改本来正确的代码。
    #    改成禁止式：只禁「prepend 到 #alerts / .container」这两个文档流容器，
    #    别处怎么用都行。禁止式比白名单式准。
    # 禁止式：只禁塞回这两个文档流容器。列全形态 —— 第一版漏了
    # .container').first().prepend（实测样本用的就是这个），判据就假通过了。
    for bad in ("#alerts').prepend", ".container').prepend",
                ".container').first().prepend",
                "#alerts').append", ".container').append",
                ".container').first().append"):
        if bad in code:
            fails.append("N7 js: 有 prepend 到文档流容器（%s）—— 又把通知塞回顶部顶列表" % bad[:24])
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
    # N10 v1.6.29 接管原页面通知
    #    用户装机反馈：「通知还是会出现很多行，文件列表被通知往下顶」。
    #    截图里那些是原页面 GCDWebUploader 自己生成的
    #      error: Failed retrieving contents of "xxx"
    #    走 #alerts（文档流）。v1.6.28 只搬了我自己那批，原页面的照旧堆。
    # ★ 三条都必须盯「使用点」而不是名字：破坏样本改的都是使用点
    #   （new→function NOPE / .remove()→注释 / 调用→注释），定义还在，
    #   in 型判据会全部假通过。收紧为带括号/分号的调用/使用形态。
    # 必须在 watchHostAlerts() 函数体内查 —— 源码里还有别处的
    # MutationObserver（时间列的 applyRowTimes），按全局查堵不住
    # 「接管没启动」这种破坏。
    _wb = _fn(code, "function watchHostAlerts(")
    if _wb is None:
        fails.append("N10 js: 找不到 watchHostAlerts() 函数体")
    elif "new MutationObserver" not in _wb:
        fails.append("N10 js: watchHostAlerts() 里没有 new MutationObserver - 接管没启动，"
                     "原页面的通知照旧堆在文档流里把列表往下顶")
    # v1.6.58：要求两处调用。原判据只 re.search「存在」—— v1.6.58 补了
    #   IIFE 顶层兜底后，只删 ready 内那处的破坏样本仍能 PASS，闸门有形同
    #   虚设（selftest 报「未被拦截」两次才发现）。
    _nwa = len(re.findall(r"OkaToast\.watchHostAlerts\(\);", code))
    if _nwa < 2:
        fails.append("N10 js: OkaToast.watchHostAlerts 调用只有 " + str(_nwa)
                     + " 处，应有 ready 内主调用与顶层兜底两处"
                     + " —— 删掉任一处都会让接管在某些路径下不启动")
    if "function adopt(" not in code:
        fails.append("N10 js: 缺 adopt() - 没有真正的接管逻辑")
    # 接管必须去重（截图里同文案重复 4 次，应合并成 x4）
    if "host|" not in code:
        fails.append("N10 js: 接管没用 host| 前缀做 key - 同一条原页面错误"
                     "反复出现时会刷出 N 条，合并不了")
    # 接管必须撤掉 Bootstrap 原 close：两套关闭机制并存会让 items
    # 计数与界面不一致，限量随之失准
    # ★ 只能在 adopt() 函数体内查：data-dismiss 在别处也是合法的
    #   （预览弹窗的关闭按钮）。按位置查，不按全局字样查。
    ab = _fn(code, "function adopt(")
    if ab is None:
        fails.append("N10 js: 找不到 adopt() 函数体")
    elif not re.search(r"data-dismiss[\s\S]{0,80}?\.remove\(\)", ab):
        fails.append("N10 js: adopt() 里没有撤掉原 close 按钮 - 两套关闭机制并存，"
                     "items 计数和界面对不上，限量失准")
    # ---- N11 v1.6.31 批量操作 ----
    # 用户要求：多选文件/文件夹后出现「批量移动 / 批量删除 / 批量打包下载」按钮。
    # 查**按钮定义**那一行（id= 前缀 + 引号边界）：只查全局字样时，
    # 改了 HTML 的 id 而事件绑定/CSS 里还在，判据恒真。
    for _bid in ("oka-batch-move", "oka-batch-zip", "oka-batch-delete"):
        if not re.search(r"id" + BS + '="' + _bid + '"', code):
            fails.append("N11 js: 缺批量按钮定义 %s —— 多选后没有批量入口" % _bid)
    # 批量栏必须按选中数显隐
    if "batchBarSync" not in code:
        fails.append("N11 js: 缺 batchBarSync —— 批量栏不会随选中数显隐，"
                     "要么常驻占位，要么选中了也不出来")
    # 二次确认与失败汇总都在 batchDelete() 里 —— 按函数体查。
    # window.confirm 全局可能还有别处（虽然现在没有）；failures.push 在
    # batchDelete 与 doMove 各一份，全局查分不清是哪份被删。
    _bd = _fn(code, "function batchDelete(")
    if _bd is None:
        fails.append("N11 js: 找不到 batchDelete() 函数体")
    else:
        if "window.confirm(" not in _bd:
            fails.append("N11 js: 批量删除没有二次确认 —— 删除不可逆，"
                         "误触一次就全没了")
        if "failures.push" not in _bd:
            fails.append("N11 js: 批量删除没有失败汇总 —— 用户只知道'有失败'，"
                         "不知道是哪几条、为什么")
    # ---- N12 v1.6.31 通知历史 ----
    # 用户要求：浮层消失后仍能回看曾经的通知。
    if "pushHist" not in code:
        fails.append("N12 js: 缺 pushHist —— 历史缓冲没实现，浮层清掉就查不到")
    # 环形缓冲必须有上限（长跑后内存无界增长）
    _ph = _fn(code, "function pushHist(")
    if _ph is None:
        fails.append("N12 js: 找不到 pushHist() 函数体")
    elif "HIST_MAX" not in _ph or "history.pop()" not in _ph:
        fails.append("N12 js: 历史没有环形上限 —— 长跑的页面内存会无界增长")
    # bump 那条路也要记：否则 ×N 的通知在历史里只有 1 条 count=1
    _bm = _fn(code, "function bump(")
    if _bm is None or "pushHist" not in _bm:
        fails.append("N12 js: bump() 里没记历史 —— 同一条通知合并成 ×N 后，"
                     "历史里查不到那次重复，回看数字对不上")
    # 新条那条路也要记
    _ad = _fn(code, "function add(")
    if _ad is None or "pushHist" not in _ad:
        fails.append("N12 js: add() 里没记历史 —— 新产生的通知不会进历史")
    _ap = _fn(code, "function adopt(")
    if _ap is not None and "pushHist" not in _ap:
        fails.append("N12 js: adopt() 里没记历史 —— 接管过来的原页面通知"
                     "不会进历史")
    # ---- N14 v1.6.33 三项用户反馈 ----
    # ① 上传任务卡片默认展开（装机反馈截图：默认折叠，要求默认展开）
    # ★ 必须同时查定义处和**所有写点**：v1.6.33 只改了定义处就宣布交付，
    #   而批次开始时还有 setTasksExpanded(false) 把它覆盖掉，用户装机后
    #   看到的仍是折叠。「改默认值」要清点所有覆盖它的写点。
    if "var tasksExpanded = true;" not in code:
        fails.append("N14 js: tasksExpanded 定义不是 true —— 上传任务明细默认折叠")
    # 批次开始那行不许再写死 false
    import re as _re
    for _m in _re.finditer(r"setTasksExpanded\((true|false|tasksExpanded)\)", code):
        if _m.group(1) == "false":
            _ctx = code[max(0, _m.start()-200):_m.start()]
            if "batch" in _ctx or "running = true" in _ctx:
                fails.append("N14 js: 上传批次开始时又写死 setTasksExpanded(false) —— "
                             "定义处的 true 会被它覆盖，用户还是看到折叠")
    # ② 通知历史不要有未读小红点（用户明确：不需要）
    #    N12 里「必须有徽标 / 必须清零」那两条判据已随之删除 —— 它们与这条
    #    直接矛盾，留着会自己打自己。
    if "oka-hist-badge" in code:
        fails.append("N14 js: 又出现 oka-hist-badge —— 用户明确说不要小红点，"
                     "删掉的东西不许回来")
    if "gHistUnread" in code:
        fails.append("N14 js: 又出现 gHistUnread 未读计数 —— 同上，整套撤掉的东西")
    # 注释里也不许出现这两个名字：web 资源是整段编进 C 字符串常量的，
    #   注释文本照样进 dylib。产物负向指纹（build.sh 的 stale 清单）扫的是
    #   字节，代码里删干净而注释里还留着，一样会红。
    #   v1.6.33 实测踩到：源码只剩两行注释提它，产物里 PRESENT。
    _raw = open("web/oka-wifi.js", encoding="utf-8").read() if False else ""
    if "hist-badge" in open("web/oka-wifi.css", encoding="utf-8").read():
        fails.append("N14 css: 注释里还留着已撤类的名字 —— web 资源整段编进 C 常量，"
                     "注释文本照样进 dylib，产物负向指纹会红（v1.6.33 实测）")
    # ③ 面板打开时要实时刷新（用户反馈：必须关掉再开才更新）
    _ph = _fn(code, "function pushHist(")
    if _ph is None:
        fails.append("N14 js: 找不到 pushHist() 函数体")
    elif "renderHistList()" not in _ph:
        fails.append("N14 js: pushHist() 里没有 renderHistList() —— 通知历史面板"
                     "打开时不会实时刷新，用户必须关掉再开才看得到新通知")
    # 不许用 setInterval 绕回来：那会把渲染频率与通知频率解耦
    if "OkaToast.hist().length" in code:
        fails.append("N14 js: 又冒出未读轮询（hist().length）—— 小红点已撤，"
                     "这个轮询没有存在意义")
    # ---- N13 v1.6.32 上传卡片完成即隐藏 ----
    # 用户装机反馈：「上传任务的卡片，我想让他在任务完成后就不见，如果有失败，
    #   可以在历史通知那里进行重试，而不是在这里显示。」
    _fin = _fn(code, "function finish(")
    if _fin is None:
        fails.append("N13 js: 找不到 finish() 函数体")
    else:
        # 按函数体查，不按全局 —— tasksVisible(false) 别处也有（清除记录按钮），
        # 全局查分不清是哪处被删
        if "tasksVisible(false)" not in _fin:
            fails.append("N13 js: finish() 里没有 tasksVisible(false) - 上传完成后"
                         "卡片还赖在版面上，用户明确要求它消失")
        # 有失败项时通知里必须带重试按钮（用户说重试要在历史里做）
        if "failCount === 0" in _fin and "oka-hist-retry" not in _fin:
            fails.append("N13 js: 有失败项时通知里没有 oka-hist-retry 按钮 - 卡片藏了、"
                         "重试入口也没了，功能凭空消失")
    if "window.okaRetryFailedUpload" not in code:
        fails.append("N13 js: 缺 window.okaRetryFailedUpload - 历史里的重试按钮没有回调目标")
    _rf = _fn(code, "window.okaRetryFailedUpload = function")
    if _rf is not None and "retryFailed()" not in _rf:
        fails.append("N13 js: window.okaRetryFailedUpload 没调 retryFailed() - 按钮点了没反应")
    # ④ 重试前必须唤出卡片（否则用户在历史点了重试看不到进度）
    if _rf is not None and "tasksVisible(true)" not in _rf:
        fails.append("N13 js: 重试前没唤出卡片 - 用户在历史里点了重试，"
                     "界面毫无变化，会以为点了没生效")
    # ---- N15 v1.6.35 进度通知不写历史 ----
    # 用户装机反馈：「下载一个文件，为啥跳这么多通知」。
    # 根因两层：① 每个进度回调都 showResult->pushHist，且 html 各不同
    #   （0%/83%/100%），key 去重形同虚设；② 就算给了 key，bump() 里也
    #   调 pushHist（为让 xN 进历史），同 key 第 2..N 次仍会进来。
    # 修法：引入 noHist，进度类只刷浮层不写历史。
    if "noHist" not in code:
        fails.append("N15 js: 整个文件找不到 noHist —— 进度通知会灌满历史"
                     "（v1.6.35 用户实测：下载一个文件堆 5 条）")
    if "if (!rec.noHist) { pushHist" not in code:
        fails.append("N15 js: add() 没按 noHist 跳过 pushHist —— 首次创建"
                     "的进度通知照样入史")
    if "if (!it.noHist) { pushHist" not in code:
        fails.append("N15 js: bump() 没按 noHist 跳过 pushHist —— 同 key 第"
                     "2..N 次进度仍会入史，只是 count 在涨")
    # 下载进度那三处 + 列目录那处，必须带第四参 true
    if code.count("dk);") > 0:
        fails.append("N15 js: 有进度 notify 写成 dk); 而非 dk, true); —— "
                     "它们会入史")
    if "rootRel);" in code.replace("rootRel, true);", ""):
        fails.append("N15 js: 列目录进度没带 noHist")
    # ---- N16 v1.6.45 进度通知一律不入史 ----
    # 装机实测：下载文件夹 8 条「正在打包目录」、批量打包 3 条「正在收集」、
    #   批量删除 N 条「正在删除」全进了通知历史。
    # v1.6.35 只修了单文件下载和列目录，漏了这三个同源进度。
    # 根因有两种：有 key 但漏 noHist（bump 仍写历史），以及连 key 都没有
    #   （每个文件一条）。所以判据两头都查。
    import re as _re16
    _calls16 = []
    for _m in _re16.finditer(r"(?:showResult|OkaToast\.show)\(", code):
        _i = _m.end()
        _d = 1
        while _i < len(code) and _d > 0:
            if code[_i] == "(":
                _d += 1
            elif code[_i] == ")":
                _d -= 1
            _i += 1
        _calls16.append(code[_m.end():_i - 1].replace(chr(10), " "))
    for _a in _calls16:
        if not _re16.search(r"正在(打包目录|收集|删除|读取)", _a):
            continue
        if _a.count(",") < 3:
            fails.append("N16 js: 进度通知参数不足（key/noHist 缺）—— %s" % _a[:70])
        elif "true" not in _a.rsplit(",", 1)[-1]:
            fails.append("N16 js: 进度通知缺 noHist —— %s" % _a[:70])
    # ---- N17 v1.6.49 注入 HTML 拼装：自证标记必须与实况一致 ----
    # 装机实测「网页版失效」：给 OkaWebInjectionHTML 加版本桥接时，格式串
    #   多一个占位符却忘了同步加参数，stringWithFormat 会从栈上多取一个
    #   指针去填它 -> 野指针 -> 下发的注入 HTML 坏掉 -> 整个增强层失效。
    #   clang 不报错、webassets 自检不管拼装、CI 全绿，只有用户侧「全部
    #   失效」—— 最难自查的一类。
    # 判据只用子串切片与 count，不用正则（那些含反斜杠的正则在生成脚本里
    #   全被吃掉，我为此白跑了十几轮）。
    _xm17 = ""
    try:
        _xm17 = open("Tweak.xm", encoding="utf-8", newline="").read()
    except Exception:
        _xm17 = ""
    if not _xm17:
        fails.append("N17 objc: 读不到 Tweak.xm —— 无法校验注入拼装")
    else:
        if "OKA-INJECT-FMT" not in _xm17:
            fails.append("N17 objc: OkaWebInjectionHTML 缺自证标记 "
                         + "OKA-INJECT-FMT N fmt / M args"
                         + " —— 没它拦不住「占位符加了、参数忘了」这类全站失效")
        else:
            # 标记形如 OKA-INJECT-FMT 3 fmt / 3 args，用空格切片取数
            _m = _xm17.split("OKA-INJECT-FMT")[1]
            _m = _m.split("args")[0]
            _toks = _m.replace("/", " ").split()
            _fmt_claimed = int(_toks[0])
            _arg_claimed = int(_toks[-1])
            _i17 = _xm17.find("static NSString *OkaWebInjectionHTML")
            _end17 = _xm17.find("}", _i17)
            _seg17 = _xm17[_i17:_end17 if _end17 > _i17 else _i17 + 2400]
            # 只数格式串那一段：stringWithFormat: 起，到参数表的 ]; 止。
            #   （整段函数里还有版本桥接与自证标记里的占位符，直接 count 全函数
            #     会多算 —— v1.6.49 就是这么算出 5 个的。）
            _f17 = _seg17.find("stringWithFormat:")
            _pa17 = _seg17.find("];", _f17)
            _fmt_part = _seg17[_f17:_pa17] if (_f17 >= 0 and _pa17 > _f17) else ""
            _n_fmt = _fmt_part.count("%@")
            _lq17 = _seg17.rfind(chr(34), _f17, _pa17)
            _argsrc = _seg17[_lq17 + 1:_pa17] if _pa17 > 0 else ""
            _n_arg = _argsrc.count(",")
            if _fmt_claimed != _n_fmt:
                fails.append("N17 objc: 自证标记写 " + str(_fmt_claimed)
                             + " fmt、实况 " + str(_n_fmt) + " 个占位符"
                             + " —— 格式串改了但标记没同步")
            if _arg_claimed != _n_arg:
                fails.append("N17 objc: 自证标记写 " + str(_arg_claimed)
                             + " args、实况 " + str(_n_arg)
                             + " 个 —— 装机实测网页版失效那次就是 3 个占位符对 2 个参数")
            if _n_fmt != _n_arg:
                fails.append("N17 objc: OkaWebInjectionHTML 占位符 " + str(_n_fmt)
                             + " 个、参数 " + str(_n_arg)
                             + " 个 —— 不符时 stringWithFormat 会从栈上多取一个指针去填，"
                             + "得到野指针，下发的注入 HTML 全坏，用户侧表现为网页版失效")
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