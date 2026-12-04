#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""彻底堵死「Connect to GitHub」弹窗，并给出手动推送的明确出路。

病根：脚本里留着「环境变量没有 OKA_GITHUB_TOKEN 就调 git credential fill」
这条路。本机凭据助手是 WorkBuddy 自带的 GCM，非交互 shell 里调它**必然弹
「Connect to GitHub」要你授权**。用户已三次明确反对这个弹窗，而这条路在这
个环境里根本拿不到 token，只会弹窗 —— 留着没有任何收益。

修法：
  1) 调 git 前注入 GIT_TERMINAL_PROMPT=0 + GCM_INTERACTIVE=never，让它
     直接失败而不是弹窗；
  2) 拿不到 token 时**不再重试**，直接打印一条用户可手动执行的命令，
     然后把退出码设为 3（区别于"推送被拒"1 和"没等到"2）。
  3) URL helper 也禁止（git config --global url.<x>.insteadOf 之类会走网络）。
"""
import sys

BS = chr(92)
L = chr(10)
GUARD = '''    _t = os.environ.get("OKA_GITHUB_TOKEN")
    if _t:
        return _t
    sys.stderr.write("（环境变量没有 OKA_GITHUB_TOKEN，尝试非交互取一次）" + chr(10))
    env = dict(os.environ)
    # ★ 这两个变量是必须的：本机凭据助手是 GCM，非交互 shell 里调它必然弹
    #   "Connect to GitHub" 要你授权。用户已三次明确反对该弹窗，而这条路在
    #   这个环境里根本拿不到 token，只会弹窗 —— 所以必须让它直接失败。
    env["GIT_TERMINAL_PROMPT"] = "0"
    env["GCM_INTERACTIVE"] = "never"
    env["GCM_BROWSER"] = "false"
    p = subprocess.run(
        ["git", "credential", "fill"],
        input="protocol=https\\nhost=github.com\\n\\n",
        capture_output=True, text=True, env=env, timeout=60)
    for line in p.stdout.splitlines():
        if line.startswith("password="):
            return line[len("password="):]
    sys.stderr.write(
        "✗ 取不到 GitHub token，推送中止（不再重试、不再弹窗）。" + chr(10) +
        "  手动推送一条命令即可：" + chr(10) +
        "    cd " + os.getcwd() + chr(10) +
        "    set OKA_GITHUB_TOKEN=<你的 token>" + chr(10) +
        "    python3 devkit/push-via-api.py" + chr(10))
    raise SystemExit(3)'''

for P in ["devkit/ci-wait.py", "devkit/push-via-api.py"]:
    d = open(P, encoding="utf-8").read()
    if "GIT_TERMINAL_PROMPT" in d:
        print("%s: 已有守卫，跳过" % P)
        continue
    lines = d.split(L)
    i = next(k for k, l in enumerate(lines) if l.startswith("def get_token"))
    j = i + 1
    # 删掉旧的环境变量优先块（从 _t 到 raise SystemExit 之前）
    while j < len(lines) and "_t = os.environ.get" not in lines[j]:
        j += 1
    if j >= len(lines):
        sys.stderr.write("✗ %s 找不到 _t = os.environ.get" % P)
        raise SystemExit(1)
    k = j
    while k < len(lines) and not lines[k].startswith("    p = subprocess.run"):
        k += 1
    if k >= len(lines):
        sys.stderr.write("✗ %s 找不到 subprocess.run" % P)
        raise SystemExit(1)
    # 删掉 j..k-1 的旧块，插入新守卫
    new_lines = lines[:j] + GUARD.split(L) + lines[k:]
    body = L.join(new_lines)
    if "import os" + L not in body:
        body = body.replace("import json" + L, "import json" + L + "import os" + L, 1)
    open(P, "w", encoding="utf-8", newline="").write(body)
    print("%s: 已加防弹窗守卫" % P)

import ast
for P in ["devkit/ci-wait.py", "devkit/push-via-api.py"]:
    ast.parse(open(P, encoding="utf-8").read())
print("语法 OK")