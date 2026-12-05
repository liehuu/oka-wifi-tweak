#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.38 两项用户反馈。

① 搜索框让文件列表下移
   v1.6.37 我把搜索框 append 进原 .btn-toolbar，给工具栏增加了高度，
   整个文件列表被顶下去。改成挂到 body + position:fixed，完全不占文档流
   （与通知浮层、任务面板同一套思路）。

② 搜索出的文件要能「打开所在文件夹」
   原先点文件结果只走下载。现在每个文件项右侧加一个文件夹小按钮，
   点它跳到该文件所在目录；点条目本身仍是下载（用户一般是想下载）。
   两个动作分开，不用猜。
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


# ① 不再进工具栏，改为挂 body
print("=== ① 搜索框移出工具栏 ===")
rep('''      // v1.6.37 搜索框。放工具栏末尾（批量操作栏右边），不打乱原有按钮。
      $('.btn-toolbar').first().append(HTML_SEARCH_BOX);''',
    '''      // v1.6.37 搜索框放工具栏末尾 —— 用户装机反馈「会让文件列表下移」
      //   （append 进 .btn-toolbar 给工具栏加了高度，整个列表被顶下去）。
      //   v1.6.38 改为挂到 body + position:fixed，完全不占文档流。
      $('body').append(HTML_SEARCH_BOX);''',
    "移出工具栏")

# ② 文件项加「打开所在文件夹」按钮
print("=== ② 结果项加文件夹按钮 ===")
rep("""          html.push(
            '<div class="oka-search-item" data-path="' + esc(h.path) + '" ' +
            'data-dir="' + (h.isDir ? '1' : '0') + '">' +
            '<span class="oka-search-icon">' + (h.isDir ? '\\uD83D\\uDCC1' : '\\uD83D\\uDCC4') + '</span>' +
            '<span class="oka-search-name">' + esc(h.label) + '</span>' +
            '</div>'
          );""",
    """          // v1.6.38：文件项额外给一个「打开所在文件夹」按钮。点条目本身
          //   仍是下载（用户多数时候就是要下载这个文件），文件夹按钮在右
          //   侧单独一小块，两个动作分开、不用猜。目录项没有这个按钮 ——
          //   点它本身就是进目录。
          html.push(
            '<div class="oka-search-item" data-path="' + esc(h.path) + '" ' +
            'data-dir="' + (h.isDir ? '1' : '0') + '">' +
            '<span class="oka-search-icon">' + (h.isDir ? '\\uD83D\\uDCC1' : '\\uD83D\\uDCC4') + '</span>' +
            '<span class="oka-search-name">' + esc(h.label) + '</span>' +
            (h.isDir ? ''
              : '<span class="oka-search-goto" title="打开所在文件夹">\\uD83D\\uDCC2</span>') +
            '</div>'
          );""",
    "加按钮")

# ③ 点击委托：识别 goto 按钮
print("=== ③ 点击委托分支 ===")
rep("""        var p = t.getAttribute('data-path');
        var isDir = t.getAttribute('data-dir') === '1';
        if (!p) { return; }
        if (isDir) {""",
    """        var p = t.getAttribute('data-path');
        var isDir = t.getAttribute('data-dir') === '1';
        if (!p) { return; }
        // v1.6.38：点的是「打开所在文件夹」小按钮 —— 取所在目录并跳转。
        //   必须在 isDir 判断之前拦下，否则会走成下载。
        if (e.target && e.target.className &&
            String(e.target.className).indexOf('oka-search-goto') >= 0) {
          var dir = p.split('/').slice(0, -1).join('/');
          if (dir) {
            if (typeof window._reload === 'function') { window._reload(dir); }
            box.style.display = 'none';
          }
          return;
        }
        if (isDir) {""",
    "goto 分支")

io.open(P, "w", encoding="utf-8", newline="").write(d)
r = subprocess.run(["node", "--check", P], capture_output=True, text=True)
if r.returncode != 0:
    sys.stderr.write("✗ JS 语法错：%s\n" % r.stderr[:400])
    raise SystemExit(1)
print("✓ node --check 通过")