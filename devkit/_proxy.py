#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""push-via-api.py / ci-wait.py 的 curl 代理二选一。

实测结论（两边都得能跑，写死任何一条都会在另一边失败）：
  · 我的 Git Bash 环境：WorkBuddy 注入了 http_proxy=127.0.0.1:60034，
    那个代理对 api.github.com 返 502 —— 必须 --noproxy 直连（实测 200）。
  · 用户的 PowerShell：直连不通（curl: (28) Couldn't connect to server，
    21s 超时），但他的系统代理 127.0.0.1:10808 能上（浏览器正常）。
    所以必须 --proxy。

选择方式：环境变量 OKA_GH_PROXY。
  · 设置了      → --proxy <值>
  · 没设（默认）→ --noproxy api.github.com（保持我这边可用）
"""
import sys

BS = chr(92)
L = chr(10)


def patch(P, marker):
    d = open(P, encoding="utf-8").read()
    old = '    cmd = ["curl", "--noproxy", "api.github.com", "-sS", "--max-time", "60", "-X", method,'
    new = (
        "    # 代理二选一（见本文件顶部注释）：" + L
        "    #   OKA_GH_PROXY 设置了就走代理；没设就 --noproxy 直连。" + L
        "    _px = os.environ.get(\"OKA_GH_PROXY\")" + L
        "    _net = [\"curl\", \"-sS\", \"--max-time\", \"60\", \"-X\", method]" + L
        "    if _px:" + L
        "        _net += [\"--proxy\", _px]" + L
        "    else:" + L
        "        _net += [\"--noproxy\", \"api.github.com\"]" + L
        + (marker.split("<<CMD>>")[0]) + L
    )
    if d.count(old) != 1:
        return False
    d = d.replace(old, new, 1)
    open(P, "w", encoding="utf-8", newline="").write(d)
    return True


for P in ["devkit/push-via-api.py", "devkit/ci-wait.py"]:
    d = open(P, encoding="utf-8").read()
    if "OKA_GH_PROXY" in d:
        print("%s: 已有，跳过" % P)
        continue
    # 找到原来的 cmd = [...] 赋值，替换成 _net 赋值
    lines = d.split(L)
    i = next(k for k, l in enumerate(lines)
             if l.strip().startswith('cmd = ["curl"'))
    # 原 cmd = [ ... ] 可能跨多行，找到以 ] 或 ["curl" 开后到 list 结束
    j = i
    depth = 0
    started = False
    while j < len(lines):
        depth += lines[j].count("[") - lines[j].count("]")
        if lines[j].count("["):
            started = True
        if started and depth <= 0:
            break
        j += 1
    block = lines[i:j + 1]
    # 生成新块
    px_env = 'http://127.0.0.1:10808'
    new_block = [
        '    # 代理二选一（两边都得能跑，写死一条就会在另一边失败）：',
        '    #   我的 Git Bash：WorkBuddy 注入的代理对 api.github.com 返 502 → 必须 --noproxy',
        '    #   用户的 PowerShell：直连不通，但他的系统代理 127.0.0.1:10808 能上 → 必须 --proxy',
        '    _px = os.environ.get("OKA_GH_PROXY")',
        '    _base = ["curl", "-sS", "--max-time", "60", "-X", method]',
        '    if _px:',
        '        _base += ["--proxy", _px]',
        '    else:',
        '        _base += ["--noproxy", "api.github.com"]',
        '    cmd = _base + [',
    ]
    # 原 block 去掉第一行（cmd = ["curl"...）后剩下的 list 元素保留
    for bl in block[1:]:
        new_block.append(bl)
    # 原最后一行若是 "] 结尾" 已含；若不是则补
    lines[i:j + 1] = new_block
    body = L.join(lines)
    if "import os" + L not in body:
        body = body.replace("import json" + L, "import json" + L + "import os" + L, 1)
    open(P, "w", encoding="utf-8", newline="").write(body)
    print("%s: 已改" % P)

import ast
for P in ["devkit/push-via-api.py", "devkit/ci-wait.py"]:
    ast.parse(open(P, encoding="utf-8").read())
print("语法 OK")