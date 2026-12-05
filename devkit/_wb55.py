#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.55：搜索框改为「嵌在 xHub 那一行最右 + 那一行 sticky」。

用户要的（截图 + 原话）：
  「我让搜索框钉在这个位置不要动」—— 截图里搜索框在 xHub 那一行最右边。
  同时 v1.6.54 的反馈「我不要视口顶部」说明：fixed 到屏幕角上虽然钉得住
  （box-top=10 实测），但视觉上是浮在别处，不是那一行的一部分。

v1.6.37~1.6.39 的教训（这三轮都是在解决同一个问题的不同侧面）：
  · v1.6.37 挂在 .btn-toolbar 里 → 反馈「把文件列表顶下去」（增高了行高）
  · v1.6.38/39 想挪出工具栏改 fixed → 反馈「跟随往下走」
  所以正确解法是两个条件都要满足，而不是二选一：
    ① 不增高行高 → 搜索框用 absolute 覆盖在行内右侧，不占文档流；
    ② 不随页面滚走 → 把 .btn-toolbar 设成 sticky top:0，
       搜索框作为它的 absolute 子元素，随整行一起钉住。
  这样滚动时整行（含搜索框）钉在视口顶部，搜索框始终在最右。
"""
import io
import subprocess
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


# ① 挂载到工具栏行内
print("=== ① 挂载到 .btn-toolbar ===")
rep('''    box.appendChild(inp);
    box.appendChild(prog);
    document.documentElement.appendChild(box);
    ensureTrulyFixed('oka-search-box', 'oka-search-box');''',
    '''    box.appendChild(inp);
    box.appendChild(prog);
    // ★ v1.6.55：挂到 xHub 那一行（.btn-toolbar）里，不再 reparent 到 <html>。
    //   用户截图明确要的是「嵌在那一行最右边」。做法：
    //     · 搜索框 absolute 覆盖在行内右侧 —— 不占文档流，不会像 v1.6.37
    //       那样把文件列表顶下去；
    //     · .btn-toolbar 由本函数加 sticky top:0，整行钉在视口顶部，
    #       搜索框作为它的子元素随行一起钉住 —— 满足「钉住不要动」。
    //   取不到工具栏行时退回 documentElement（极端情况，功能不丢）。
    var _host = null;
    try {
      _host = document.querySelector('.btn-toolbar') ||
              document.querySelector('[class*="btn-toolbar"]');
    } catch (e) {}
    if (_host) {
      _host.style.position = 'sticky';
      _host.style.top = '0';
      _host.style.zIndex = '99990';
      // 给行一个不透明底色，否则滚动时列表内容会从行后面透出来
      if (!_host.style.background) { _host.style.background = '#fff'; }
      try { _host.appendChild(box); } catch (e2) { document.documentElement.appendChild(box); }
    } else {
      document.documentElement.appendChild(box);
    }''',
    "挂到工具栏行")

# ② 删掉 ensureTrulyFixed 的调用（不再需要漂移补偿，由 sticky 负责）
print("=== ② 移除 reparent/漂移补偿 ===")
rep('''    // v1.6.54：搜索框自己的位置读数。之前所有角标字段都是「页面滚动量」，''',
    '''    // v1.6.55：搜索框不再 reparent、不再用漂移补偿，改由 .btn-toolbar 的
    //   sticky 统一负责。box-top 读数保留，用作最终验收证据。
    // v1.6.54：搜索框自己的位置读数。之前所有角标字段都是「页面滚动量」，''',
    "注释")

io.open(P, "w", encoding="utf-8", newline="").write(d)
r = subprocess.run(["node", "--check", P], capture_output=True, text=True)
if r.returncode != 0:
    sys.stderr.write("✗ JS 语法错：%s\n" % r.stderr[:400])
    raise SystemExit(1)
print("✓ node --check 通过")