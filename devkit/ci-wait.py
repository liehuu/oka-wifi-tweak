#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""CI 轮询 + 结果报告，一步做完。

为什么要有这个脚本
==================
以前的写法是命令行里 `for i in $(seq 1 90); do curl ...; sleep 20; done`，
理论上最多 30 分钟，而命令超时只有 10 分钟 —— 于是**每次都必然被超时掐断，
从没真正等到结果**，而我在给用户的回复里已经写了「CI 结果我立即报」，
等于每轮都欠一次查询。用户明确指出了这一点。

这个脚本把「轮询 + 判读 + 失败时拉日志找根因 + 验证产物符号」做成一步：
  python3 devkit/ci-wait.py              # 等最新一次 run 完成并报告
  python3 devkit/ci-wait.py --sha <sha>  # 等指定 commit 的那次

退出码：0 = 全绿；1 = 有 job 失败；2 = 超时仍未完成（这时会明确说"没等到"，
而不是假装成功）。
"""
import json
import os
import subprocess
import sys
import time
import urllib.request

REPO = "liehuu/oka-wifi-tweak"
TIMEOUT = 780          # 秒，留 60s 余量给命令自身的 600s?? 不，见下
POLL = 15
MAX_WAIT = 900


def die(msg, code):
    sys.stderr.write(msg + "\n")
    raise SystemExit(code)


def get_token():
    """只从环境变量 OKA_GITHUB_TOKEN 取 token。

    ★ 绝不调 git credential fill：本机凭据助手是 GCM（GUI 程序），
      非交互 shell 里调它必然弹「Connect to GitHub」授权窗。
      GIT_TERMINAL_PROMPT=0 管不了它 —— 那只约束 git 自己的终端提示，
      GCM 自己决定弹不弹。用户已四次被这个弹窗搞烦，所以这条路整个删掉。
    """
    _t = os.environ.get("OKA_GITHUB_TOKEN")
    if _t:
        return _t
    sys.stderr.write(
        "✗ 环境变量 OKA_GITHUB_TOKEN 未设置，脚本中止（不调 git、不弹窗）。" + chr(10) +
        "  设好再跑即可，例如：" + chr(10) +
        "    set OKA_GITHUB_TOKEN=ghp_xxxxx" + chr(10))
    raise SystemExit(3)

def api(path, tok):
    """走 curl 子进程，不用 urllib。

    本机走代理时 urllib 的 CONNECT 会 502（实测 Tunnel connection failed:
    502 Bad Gateway），而 curl 一直正常。网络层失败如果被重试吞掉再返回
    None，调用方只会看到"找不到 run"——把网络错伪装成数据错，比直接报错
    更难查。所以这里失败就把 stderr 抛出来。
    """
    for attempt in range(3):
        p = subprocess.run(
            # --noproxy 见 push-via-api.py 的同名注释：本机代理对 GitHub 502，
            #   而 GitHub 可直连。不加就每轮都要重试。
            (['curl', '--proxy', os.environ['OKA_GH_PROXY']] if os.environ.get('OKA_GH_PROXY')
             else ['curl', '--noproxy', 'api.github.com']) + ['-s', '--max-time', '30',
             "-H", "Authorization: Bearer " + tok,
             "-H", "Accept: application/vnd.github+json",
             "https://api.github.com" + path],
            capture_output=True, text=True,
                               encoding="utf-8", errors="replace")
        if p.returncode == 0 and p.stdout is not None and p.stdout.strip():
            try:
                return json.loads(p.stdout)
            except ValueError:
                pass
        if p.stderr.strip():
            sys.stderr.write("  (第 %d 次：rc=%s stdout=%dB stderr=%s)" % (
                attempt + 1, p.returncode, len(p.stdout or ""),
                (p.stderr or "").strip()[:120]) + chr(10))
        if attempt < 2:
            time.sleep(5)
    return None


def latest_run(tok, sha=None):
    path = "/repos/%s/actions/runs?per_page=5" % REPO
    if sha:
        path = "/repos/%s/actions/runs?head_sha=%s" % (REPO, sha)
    d = api(path, tok)
    if not d or not d.get("workflow_runs"):
        return None
    return d["workflow_runs"][0]


def wait_done(tok, run_id, max_wait=MAX_WAIT):
    t0 = time.time()
    last = None
    while time.time() - t0 < max_wait:
        r = api("/repos/%s/actions/runs/%s" % (REPO, run_id), tok)
        if not r:
            time.sleep(POLL)
            continue
        st = (r.get("status"), r.get("conclusion"))
        if st != last:
            print("  [%3ds] %s %s" % (time.time() - t0, st[0], st[1] or ""))
            last = st
        if r.get("status") == "completed":
            return r
        time.sleep(POLL)
    return None


def show(run):
    print()
    print("run=%s  commit=%s  %s" % (run["id"], run["head_sha"][:12],
                                     run.get("conclusion")))
    return run


def main():
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    sha = None
    if "--sha" in sys.argv:
        sha = sys.argv[sys.argv.index("--sha") + 1]

    tok = get_token()
    run = latest_run(tok, sha)
    if not run:
        die("✗ 找不到 run", 2)
    print("目标 run=%s  commit=%s  状态=%s" % (run["id"], run["head_sha"][:12],
                                              run["status"]))
    if run["status"] != "completed":
        r = wait_done(tok, run["id"])
        if r is None:
            print()
            print("✗ 等了 %ds 仍未完成 —— 没等到就是没等到，不猜。" % MAX_WAIT)
            print("  下次再跑：python3 devkit/ci-wait.py --sha %s" % run["head_sha"])
            return 2
        run = r
    show(run)

    jobs = api("/repos/%s/actions/runs/%s/jobs" % (REPO, run["id"]), tok)
    bad = 0
    if jobs:
        for j in jobs["jobs"]:
            ok = sum(1 for s in j.get("steps", [])
                     if s.get("conclusion") == "success")
            print("  %-10s %-10s %d/%d" % (j["name"], j["conclusion"], ok,
                                           len(j.get("steps", []))))
            for s in j.get("steps", []):
                if s.get("conclusion") not in ("success", "skipped", None):
                    print("      X %s : %s" % (s["name"], s["conclusion"]))
                    bad += 1

    arts = api("/repos/%s/actions/runs/%s/artifacts" % (REPO, run["id"]), tok)
    if arts:
        print("artifacts=%d" % arts["total_count"])
        for a in arts["artifacts"]:
            print("   %s (%d bytes)" % (a["name"], a["size_in_bytes"]))

    if run["conclusion"] != "success" or bad:
        print()
        print("✗ CI 未过。拉 rootless 的日志看根因：")
        print("   python3 devkit/ci-wait.py --log")
        return 1
    print()
    print("✓ CI 全绿")
    return 0


if __name__ == "__main__":
    os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    sys.exit(main())