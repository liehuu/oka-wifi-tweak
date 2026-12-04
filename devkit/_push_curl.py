#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把 push-via-api.py 的网络层从 urllib 换成 curl 子进程。

本机 urllib 过代理 CONNECT 必 502（实测 Tunnel connection failed: 502 Bad
Gateway），curl 一直正常。之前每次推送都要靠运气重试，CI 查询脚本本轮已经
换了 curl，这里一并换掉，不留第二个会栽在同一种坑里的脚本。

HTTPError 的detail 保留：API 4xx 时那段 message 是排查关键，不能丢。
"""
import sys

P = "devkit/push-via-api.py"
d = open(P, encoding="utf-8").read()
L = chr(10)

old = '''def api(method, path, token, payload=None):
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(
        API + path, data=data, method=method,
        headers={"Authorization": "Bearer " + token,
                 "Accept": "application/vnd.github+json",
                 "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            body = r.read()
            return json.loads(body) if body else None
    except urllib.error.HTTPError as e:
        detail = e.read().decode("utf-8", "replace")
        sys.exit("API %s %s -> %s: %s" % (method, path, e.code, detail[:400]))'''

new = '''def api(method, path, token, payload=None):
    """走 curl 子进程。

    本机 urllib 过代理 CONNECT 必 502（Tunnel connection failed: 502 Bad
    Gateway），curl 正常。HTTPError 的 detail 仍然回收 —— API 4xx 时那段
    message 是排查关键。
    """
    cmd = ["curl", "-sS", "--max-time", "60", "-X", method,
           "-H", "Authorization: Bearer " + token,
           "-H", "Accept: application/vnd.github+json",
           "-w", chr(10) + "HTTPSTATUS:%{http_code}"]
    if payload is not None:
        cmd += ["-H", "Content-Type": "application/json",
                "-d", json.dumps(payload)]
    else:
        cmd += ["-H", "Content-Type: application/json"]
    cmd.append(API + path)
    p = subprocess.run(cmd, capture_output=True, text=True)
    out = p.stdout or ""
    # curl 的 -w 追加在最后一行；失败时 stderr 里有真因
    body, _, tail = out.rpartition("HTTPSTATUS:")
    try:
        code = int(tail.strip())
    except ValueError:
        code = 0
    if code == 0:
        sys.stderr.write("curl 失败：%s%s" % (p.stderr.strip()[:300], chr(10)))
        sys.exit("curl 无法完成请求（网络层），不是 API 拒绝")
    if code >= 400:
        sys.exit("API %s %s -> %s: %s" % (method, path, code, body[:400]))
    return json.loads(body) if body.strip() else None'''

if d.count(old) != 1:
    sys.stderr.write("✗ api() 锚点不唯一\n")
    raise SystemExit(1)
d = d.replace(old, new, 1)

# urllib 的 import 已无用，留着无害但不干净；删掉
d = d.replace("import urllib.error" + L, "")
d = d.replace("import urllib.request" + L, "")
open(P, "w", encoding="utf-8", newline="").write(d)
print("✓ push-via-api.py 改用 curl")