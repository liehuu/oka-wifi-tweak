#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.33 三项用户反馈。

① 上传任务卡片默认展开（用户装机反馈截图：默认是折叠的）
② 通知历史去掉未读小红点（用户明确：不需要）
③ 通知历史面板打开时要实时刷新 —— 之前只在打开那一刻渲染一次，
   之后新通知进来历史面板不动，必须关掉再开才更新

③ 的做法：renderHistList() 里若面板正开着就重渲染；pushHist 每次
   都调 renderHistBadge（已有），在它内部顺带判断「开着就刷列表」。
   不另起 setInterval —— 那会把渲染频率与通知频率解耦，平白多一个轮询；
   跟着 pushHist 走是「有变化才刷」，一分钱不浪费。
"""
import ast
import io
import sys

L = chr(10)
P = "web/oka-wifi.js"
d = io.open(P, encoding="utf-8", newline="").read()


def rep(old, new, tag, cnt=1):
    global d
    n = d.count(old)
    print("  %-26s 命中 %d 次" % (tag, n))
    if n != cnt:
        sys.stderr.write("✗ %s 期望 %d 次\n" % (tag, cnt))
        raise SystemExit(1)
    d = d.replace(old, new, cnt)
    print("  ✓ 已改")


# ① 默认展开
print("=== ① 上传任务默认展开 ===")
rep("  var tasksExpanded = false;   // 明细区默认折叠，只有用户主动点「展开」才显示",
    "  // v1.6.33：用户装机反馈截图显示默认是折叠的，要求默认展开。\n"
    "  //   明细一眼可见，不用每次多戳一下「展开」。\n"
    "  var tasksExpanded = true;",
    "默认展开")

# ② ③ 通知历史
print()
print("=== ② ③ 通知历史：去小红点 + 打开时实时刷新 ===")
rep("""    function pushHist(level, html, count) {
      var t = new Date();
      function p(n) { return ('0' + n).slice(-2); }
      history.unshift({
        level: level,
        html: html,
        count: count || 1,
        at: p(t.getHours()) + ':' + p(t.getMinutes()) + ':' + p(t.getSeconds())
      });
      while (history.length > HIST_MAX) { history.pop(); }
      renderHistBadge();
    }""",
    """    function pushHist(level, html, count) {
      var t = new Date();
      function p(n) { return ('0' + n).slice(-2); }
      history.unshift({
        level: level,
        html: html,
        count: count || 1,
        at: p(t.getHours()) + ':' + p(t.getMinutes()) + ':' + p(t.getSeconds())
      });
      while (history.length > HIST_MAX) { history.pop(); }
      // v1.6.33：面板开着就顺手重渲染，不另起 setInterval ——
      //   跟着 pushHist 走是「有变化才刷」；起轮询等于把渲染频率与通知
      //   频率解耦，平白多一个定时器。
      //   （用户反馈：之前只在打开那一刻渲染一次，之后新通知进来面板不动，
      //     必须关掉再开才更新。）
      renderHistBadge();
      var w = document.getElementById('oka-hist-wrap');
      if (w && w.style.display !== 'none') { renderHistList(); }
    }""",
    "pushHist 实时刷")

# ② 去掉徽标：renderHistBadge 与安装逻辑
rep("""  var gHistUnread = 0;

  function renderHistBadge() {
    var b = document.getElementById('oka-hist-badge');
    if (!b) { return; }
    if (gHistUnread > 0) {
      b.textContent = gHistUnread > 99 ? '99+' : String(gHistUnread);
      b.style.display = '';
    } else {
      b.style.display = 'none';
    }
  }""",
    """  // v1.6.33：未读小红点整套撤掉 —— 用户明确「不需要」。
  //   只保留打开即刷新（toggleHist 里已有 renderHistList）。
  function renderHistBadge() { /* 不再有徽标，占位保持调用点不动 */ }""",
    "撤徽标渲染")

# 安装逻辑里的轮询与未读计数也撤
rep("""    // OkaToast 的 pushHist 在模块内部，徽标要等它推了才知道有几条未读 ——
    // 这里挂一个轻量轮询（只读 length，不重算任何东西）。
    installHistBtn();
    installHistPanel();
    setInterval(function () {
      if (document.getElementById('oka-hist-wrap') &&
          document.getElementById('oka-hist-wrap').style.display !== 'none') { return; }
      var n = OkaToast.hist().length;
      if (n > gHistUnread) {
        gHistUnread = n;
        renderHistBadge();
      }
    }, 1000);""",
    """    // v1.6.33：小红点撤掉后，这里不再需要未读轮询。
    //   实时刷新由 pushHist 内部「面板开着就重渲染」负责（见那里注释）。
    installHistBtn();
    installHistPanel();""",
    "撤轮询")

# toggleHist 里的清零一并撤
rep("""    if (show) {
      renderHistList();
      gHistUnread = 0;          // 打开即视为已读
      renderHistBadge();
    }""",
    """    if (show) {
      renderHistList();
    }""",
    "撤清零")

# histClear 里的 renderHistBadge 调用点保留（现在是空函数，无害），但清零变量要撤
rep("""      histClear: function () { history = []; renderHistBadge(); },""",
    """      histClear: function () { history = []; },""",
    "撤 histClear 徽标")

ast.parse(d)
io.open(P, "w", encoding="utf-8", newline="").write(d)
print()
print("✓ 三项改动完成，语法 OK")