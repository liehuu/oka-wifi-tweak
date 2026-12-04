#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""给 push-via-api.py 加防弹窗守卫（上一次 heredoc 转义没匹配上）。"""
import ast
import io
import sys

P = "devkit/push-via-api.py"
d = open(P, encoding="utf-8").read()
L = chr(10)
OLD = [
    '    sys.stderr.write("（环境变量没有 OKA_GITHUB_TOKEN，需要调 git 取一次。"',
    '                     "如果弹 Connect to GitHub 窗口，关掉即可）" + chr(10))',
    '    out = subprocess.run(',
    '        ["git", "credential", "fill"],',
    '        input="protocol=https',
    'host=github.com',
    '",',
    '        capture_output=True, text=True, check=True).stdout',
    '    for line in out.splitlines():',
    '        if line.startswith("password="):',
    '            return line[len("password="):]',
    '    sys.exit("凭据管理器里没有 github.com 的 token")',
]
OLD_S = L.join(OLD)

NEW = [
    '    # 这两个环境变量是必须的：本机凭据助手是 GCM，非交互 shell 里调它',
    '    # 必然弹 "Connect to GitHub" 要你授权。用户已三次明确反对该弹窗，',
    '    # 而这条路在这个环境里根本拿不到 token，只会弹窗 —— 让它直接失败。',
    '    env = dict(os.environ)',
    '    env["GIT_TERMINAL_PROMPT"] = "0"',
    '    env["GCM_INTERACTIVE"] = "never"',
    '    env["GCM_BROWSER"] = "false"',
    '    sys.stderr.write("（环境变量没有 OKA_GITHUB_TOKEN，非交互取一次；不会弹窗）" + chr(10))',
    '    out = subprocess.run(',
    '        ["git", "credential", "fill"],',
    '        input="protocol=https',
    'host=github.com',
    '",',
    '        capture_output=True, text=True, env=env, timeout=60).stdout',
    '    for line in out.splitlines():',
    '        if line.startswith("password="):',
    '            return line[len("password="):]',
    '    # 不再重试、不再弹窗：给用户一条能自己跑的命令',
    '    sys.stderr.write(',
    '        "✗ 取不到 GitHub token，推送中止（不重试、不弹窗）。" + chr(10) +',
    '        "  手动推送：" + chr(10) +',
    '        "    set OKA_GITHUB_TOKEN=<你的 token>" + chr(10) +',
    '        "    python3 devkit/push-via-api.py" + chr(10))',
    '    raise SystemExit(3)',
]
NEW_S = L.join(NEW)

n = d.count(OLD_S)
print("旧块命中 %d 次" % n)
if n != 1:
    sys.stderr.write("✗ 锚点不唯一\n")
    raise SystemExit(1)
d = d.replace(OLD_S, NEW_S, 1)
open(P, "w", encoding="utf-8", newline="").write(d)
ast.parse(d)
print("✓ 已加守卫，语法 OK")