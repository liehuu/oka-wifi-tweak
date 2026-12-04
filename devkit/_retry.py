#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""push-via-api.py 的 api() 加网络层重试。

实测（用户 PowerShell 环境）：同一条代理、同一个域，
ci-wait.py 的请求成功（HTTP 200，拿到 CI 全绿数据），
push-via-api.py 的请求却报：
    curl: (35) schannel: failed to receive handshake, SSL/TLS connection failed
→ 这不是配置错误，是偶发的 TLS 握手失败（本地代理 10808 分流时的抖动）。

偶发失败必须有重试，否则「就差一步」的推送被一次抖动整体带崩。
但重试必须有限、且分清敌友：
  · 重试：网络层失败（curl 退出码非 0、HTTP 5xx）—— 这类重试大概率能成
  · 不重试：HTTP 4xx（401 token 无效 / 404 / 422）—— 重试一百次也没用，
    只会让用户对着同一个错误干等
  · 上限 3 次，间隔 2s/5s，写死不放开（用户已被"无限重试"搞烦过）
"""
import ast
import io
import sys

L = chr(10)
P = "devkit/push-via-api.py"
d = io.open(P, encoding="utf-8", newline="").read()

old = '''    try:
        p = subprocess.run(cmd, capture_output=True, text=True,
                           encoding="utf-8", errors="replace")
    finally:'''
new = '''    # 网络层重试：最多 3 次，间隔 2s / 5s。只治偶发抖动，不治认证错。
    last = None
    for attempt in range(3):
        try:
            p = subprocess.run(cmd, capture_output=True, text=True,
                               encoding="utf-8", errors="replace")
        except OSError as e:
            last = e
            time.sleep([2, 5, 5][attempt])
            continue
        out = p.stdout or ""
        body, _, tail = out.rpartition("HTTPSTATUS:")
        try:
            code = int(tail.strip())
        except ValueError:
            code = 0
        # 网络层失败（curl 非零退出 / 拿不到状态码 / 5xx）-> 重试
        if code == 0 or code >= 500:
            last = p.stderr.strip() or ("HTTP %s" % code)
            sys.stderr.write("  (第 %d 次网络层失败：%s，重试)" % (attempt + 1, last[:90]) + L)
            time.sleep([2, 5, 5][attempt])
            continue
        # 4xx/2xx：认证错重试无意义，直接走原有分支
        break
    else:
        pass
    if last is not None and (code == 0 or code >= 500):
        sys.stderr.write("curl 失败（试了 3 次）：%s%s" % (str(last)[:300], L))
        sys.exit("curl 无法完成请求（网络层），不是 API 拒绝")
    try:'''
n = d.count(old)
print("api() try/finally 锚点命中 %d 次" % n)
if n != 1:
    sys.stderr.write("✗ 锚点不唯一\n")
    raise SystemExit(1)
d = d.replace(old, new, 1)

if "import time" + L not in d:
    d = d.replace("import json" + L, "import json" + L + "import time" + L, 1)
    print("已加 import time")

ast.parse(d)
io.open(P, "w", encoding="utf-8", newline="").write(d)
print("✓ 已加网络层重试，语法 OK")