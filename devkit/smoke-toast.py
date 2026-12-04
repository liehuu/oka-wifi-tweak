#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""smoke test：把 oka-wifi.js 的真实 OkaToast 代码抽出来，在 Node 里跑一遍
带 noHist 与不带 noHist 的调用，确认不会抛 ReferenceError。

为什么必须有
============
v1.6.35 上线后用户反馈「点击下载没反应」。根因：`add()` 的函数体引用了
参数 `noHist`，但签名 `function add(level, html, key)` 里**没有声明它** ——
成为自由变量，运行到那一行就 ReferenceError，整个 showResult 链断裂。
而 `node --check` 只做语法检查，**查不出这种引用未声明变量的运行时错误**，
所以当时它给了我一个假的绿色。

这个 smoke test 补上那一层：真跑代码，而不是只看语法。

做法：从 oka-wifi.js 里抽出 `show:` 那段（OkaToast 的公开入口）及其依赖的
最小集合，塞进 Node 的 vm 里执行。抽不动的部分用 stub 顶掉——重点是让
`add(level, html, key, noHist)` 这条路真的被执行到。
"""
import io
import json
import os
import re
import subprocess
import sys
import tempfile

# 从脚本自身位置推仓库根，不依赖调用方的 cwd
_here = os.path.dirname(os.path.abspath(__file__))
JS = os.path.join(os.path.dirname(_here), "web", "oka-wifi.js")
src = io.open(JS, encoding="utf-8").read()

# 1) 先静态查：add 的签名参数个数 vs 函数体里出现的标识符
sig = re.search(r"function add\(([^)]*)\)", src)
if not sig:
    sys.exit("✗ 找不到 add 定义")
params = [p.strip() for p in sig.group(1).split(",") if p.strip()]
print("add 签名参数: %s" % params)

# 函数体（到下一个顶层 function 或注释块）
i = src.find("function add(")
j = src.find("\n    function ", i + 10)
body = src[i:j]
# 函数体里引用了哪些形参之外的标识符（粗查：形参里的都算合法）
for p in params:
    pass
# 只关心这次踩的坑：体里用了 noHist 但签名没有
if "noHist" in body and "noHist" not in params:
    sys.exit("✗ add() 函数体用了 noHist，但签名里没声明 —— "
             "这正是 v1.6.35 让下载按钮失灵的那个 bug")

print("✓ add 签名与函数体一致（noHist 已声明）")

# 2) 运行时 smoke test：真跑一遍带第四参的调用
L = chr(10)
harness = r"""
// 最小 DOM/jQuery stub —— 只要让 add/bump 的路径不炸就行
var __els = [];
function fake$() {
  var o = {
    length: 1, 0: {scrollHeight: 0, scrollTop: 0},
    addClass: function(){return o;}, removeClass: function(){return o;},
    html: function(){return o;}, text: function(){return o;},
    prepend: function(){return o;}, toggle: function(){return o;},
    attr: function(){return o;}, remove: function(){return o;},
    scrollTop: function(){return o;}, find: function(){return fake$();},
    on: function(){return o;}, bind: function(){return o;}
  };
  return o;
}
var $ = fake$;
function ensureBox(){}
function bindChrome(){}
function armTimer(it){ it.timer = 1; }
function stopTimer(it){ it.timer = null; }
function refreshBar(){}
function pushHist(level, html, count){ globalThis.__hist = (globalThis.__hist||0)+1; }
var items = [];
var MAX = 3;
var LEVELS = 'oka-toast-info';
var history = [], HIST_MAX = 50;
function renderHistList(){}
function renderHistBadge(){}

// ==== 以下是被测代码（从 oka-wifi.js 原样抽出）====
"""

# 抽出 add / bump / show 三块
blocks = []
for name in ["function bump(", "function add("]:
    k = src.find(name)
    if k < 0:
        sys.exit("✗ 抽不到 %s" % name)
    # 往前吃掉紧邻的注释块
    s = k
    while True:
        prev = src.rfind("\n", 0, s - 1)
        line = src[prev + 1:s]
        if line.strip().startswith("//") or line.strip() == "":
            s = prev + 1
            if s <= 0:
                break
        else:
            break
    e = src.find("\n    }\n", k) + len("\n    }\n")
    blocks.append(src[s:e])

show_i = src.find("show: function (level, html, key, noHist)")
if show_i < 0:
    sys.exit("✗ 抽不到 show:")
show_e = src.find("}", src.find("add(level, html, key", show_i)) + 1
blocks.append("var OkaToast = (function () {" + "  var items = [];" + "  return {" + src[show_i:show_e] + "};" + "})();")

code = harness + L.join(blocks) + L + r"""
// 调用面：模拟下载链路（带 noHist）与结果通知（不带）
OkaToast.show('info', '正在读取 x · 0%', 'download|/a.deb', true);
OkaToast.show('info', '正在读取 x · 83%', 'download|/a.deb', true);
OkaToast.show('info', '正在读取 x · 100%', 'download|/a.deb', true);
OkaToast.show('success', '已保存 x', 'success|/a.deb');
console.log('SMOKE_OK hist_lines=' + globalThis.__hist);
"""

tf = tempfile.NamedTemporaryFile("w", suffix=".js", delete=False,
                                 encoding="utf-8")
tf.write(code)
tf.close()
try:
    r = subprocess.run(["node", tf.name], capture_output=True, text=True,
                       encoding="utf-8", errors="replace", timeout=60)
finally:
    os.unlink(tf.name)

print("--- smoke 输出 ---")
print(r.stdout.strip() or "(空)")
if r.stderr.strip():
    print("--- smoke stderr ---")
    print(r.stderr.strip()[:600])

if r.returncode != 0 or "SMOKE_OK" not in (r.stdout or ""):
    sys.exit("✗ smoke test 失败 —— 代码有运行时错误（node --check 查不出这种）")

hist = int(re.search(r"hist_lines=(\d+)", r.stdout).group(1))
print()
print("✓ smoke 通过：三次进度 + 一次结果，历史写入 %d 行" % hist)
if hist != 1:
    sys.exit("✗ 历史行数应为 1（只有结果入史），实际 %d" % hist)
print("✓ 进度不入史、结果入史 —— 行为正确")