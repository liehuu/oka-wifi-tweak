#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""把本地 HEAD 推到远端 main，走 GitHub REST API（不碰 git 网络栈）。

为什么不直接用 git push：本机凭据助手是 GitCredentialManager，非交互 shell
里调它必然弹「Connect to GitHub」授权窗（用户已四次被它搞烦）。API 通道用
token + curl，不经过凭据助手，不弹窗。

走过的坑（都已修，逐条记在这里免得再犯）：
  1. 代理二选一：我的 Git Bash 环境里 WorkBuddy 注入的本地代理对
     api.github.com 返 502 → 必须 --noproxy 直连；用户的 PowerShell 里
     直连不通，但他的系统代理 127.0.0.1:10808 能上 → 必须 --proxy。
     写成死任何一边都会在另一边失败。用环境变量 OKA_GH_PROXY 二选一。
  2. 中文 Windows 的 GBK：subprocess.run(text=True) 默认用 locale 编码解
     子进程输出，GitHub 返回的 UTF-8 中文解不动 → UnicodeDecodeError。
     必须显式 encoding="utf-8", errors="replace"。
  3. Windows 命令行长度：payload 不能用 `-d <json>`，web 资源编进来后
     单个 body 180KB+，顶穿 CreateProcess 上限 → WinError 206
     （报错长得像"找不到文件"，实际是命令行太长）。用 --data-binary @文件。
  4. 多 commit 领先 / 同树等价：远端 commit 可能是 API 创建的（与本地
     同树不同 sha），它不在本地历史里，is-ancestor 判不出来。base 判定
     统一为「在本地找树 == remote_tree 的等价点」。
  5. rev-list 必须用本地等价点当起点：remote 这个对象本地根本没有，
     git rev-list remote..local 会 exit 128。
  6. 网络层偶发失败（schannel handshake / connection reset）必须有重试，
     但只重试网络层与 5xx，不重试 4xx（认证错重试无益）。
  7. 临时文件清理必须 try/finally：重试循环 break 会提前离开，写在循环里
     必然漏。

用法：
  set OKA_GITHUB_TOKEN=ghp_...
  set OKA_GH_PROXY=http://127.0.0.1:10808     # 需要走代理时才设
  python devkit/push-via-api.py [--dry-run]
"""
import base64
import json
import os
import subprocess
import sys
import tempfile
import time

API = "https://api.github.com"
OWNER = "liehuu"
REPO = "oka-wifi-tweak"
L = chr(10)
DRY_RUN = "--dry-run" in sys.argv


def sh(*args):
    """跑 git 命令并返回 stdout。

    ★ 必须 strip：git rev-parse 的输出带尾部换行，直接拼 '^{tree}' 会得到
      'sha\n^{tree}'，git 报 exit 128 且错误信息完全看不出是换行问题
      （我这次就被它咬了一口）。在源头统一 strip，调用方不必各自记得。
    """
    p = subprocess.run(list(args), capture_output=True, text=True, check=True,
                       encoding="utf-8", errors="replace")
    return p.stdout.strip()


def get_token():
    """只从环境变量读，绝不调 git credential fill。

    本机凭据助手是 GCM（GUI 程序），非交互 shell 里调它必然弹「Connect to
    GitHub」授权窗。GIT_TERMINAL_PROMPT=0 管不了它 —— 那只约束 git 自己的
    终端提示。用户已四次被这个弹窗搞烦，所以这条路整个删掉。
    """
    t = os.environ.get("OKA_GITHUB_TOKEN")
    if t:
        return t
    # setx 只对之后新启的进程生效，已开着的终端及其子进程读不到。
    # 所以回落读注册表 User 级 —— 这样用户 setx 一次，脚本在哪里都能用，
    # 不必每次重开终端。用 powershell 只读一个变量、不动网络、不弹窗。
    try:
        p = subprocess.run(
            ["powershell", "-NoProfile", "-Command",
             "[Environment]::GetEnvironmentVariable('OKA_GITHUB_TOKEN','User')"],
            capture_output=True, text=True, timeout=60,
            encoding="utf-8", errors="replace")
        t = (p.stdout or "").strip()
    except (OSError, subprocess.SubprocessError):
        t = ""
    if t:
        sys.stderr.write("（token 取自注册表 User 级环境变量）" + L)
        return t
    sys.stderr.write(
        "X 取不到 token：环境变量没有，注册表 User 级也没有。" + L
        + "  配一次即可：setx OKA_GITHUB_TOKEN ghp_..." + L
        + "  （setx 后需重开终端；本脚本已会自动读注册表，不必重开）" + L)
    raise SystemExit(3)


def _curl_base(method):
    px = os.environ.get("OKA_GH_PROXY")
    base = ["curl", "-sS", "--max-time", "60", "-X", method]
    if px:
        base += ["--proxy", px]
    else:
        base += ["--noproxy", "api.github.com"]
    return base


def api(method, path, token, payload=None):
    """调一次 GitHub API。见模块 docstring 的坑 2/3/6/7。"""
    body_file = None
    cmd = _curl_base(method) + [
        "-H", "Authorization: Bearer " + token,
        "-H", "Accept: application/vnd.github+json",
        "-w", L + "HTTPSTATUS:%{http_code}",
    ]
    if payload is not None:
        body_file = tempfile.NamedTemporaryFile(
            "w", suffix=".json", delete=False, encoding="utf-8")
        body_file.write(json.dumps(payload))
        body_file.close()
        cmd += ["-H", "Content-Type: application/json",
                "--data-binary", "@" + body_file.name]
    else:
        cmd += ["-H", "Content-Type: application/json"]
    # path 一律写 /git/... 这种仓库内路径；这里统一补 /repos/{owner}/{repo}。
    # ★ 不补的后果：拼出 https://api.github.com/git/refs/heads/main，
    #   GitHub 回 404 —— 而 /repos/{owner}/{repo} 本身是 200，仓库也在、
    #   token 也有 repo scope，于是 404 看起来毫无来路。
    #   我重写这版时就漏了前缀，白跑一轮。
    cmd.append("%s/repos/%s/%s%s" % (API, OWNER, REPO, path))

    try:
        return _api_call(cmd)
    finally:
        # 三条出口（成功 / 失败 / 重试中途退出）都要删，所以放 finally
        if body_file is not None:
            try:
                os.unlink(body_file.name)
            except OSError:
                pass


def _api_call(cmd):
    code = 0
    body = ""
    last = ""
    # 5 次而不是 3 次：v1.6.33 实测同一批 3 个请求连续撞 schannel handshake
    # / connection reset，3 次全用完还没碰上好的窗口。抖动窗口比预想的密。
    for a in range(5):
        try:
            p = subprocess.run(cmd, capture_output=True, text=True,
                               encoding="utf-8", errors="replace")
        except OSError as e:
            last, code, body = str(e), 0, ""
            time.sleep([2, 4, 8, 12, 20][a])
            continue
        out = p.stdout or ""
        body, _, tail = out.rpartition("HTTPSTATUS:")
        try:
            code = int(tail.strip())
        except ValueError:
            code = 0
        frag = (p.stderr or "").strip()
        # 只重试网络层（拿不到状态码 / 5xx）；4xx 直接走原分支
        if code == 0 or code >= 500:
            last = frag or ("HTTP %s" % code)
            sys.stderr.write("  (第 %d 次网络层失败：%s，重试)"
                             % (a + 1, last[:90]) + L)
            time.sleep([2, 4, 8, 12, 20][a])
            continue
        break
    if code == 0 or code >= 500:
        sys.stderr.write("curl 失败（试了 5 次）：%s%s" % (last[:300], L))
        raise SystemExit("curl 无法完成请求（网络层），不是 API 拒绝")
    if code >= 400:
        raise SystemExit("API -> %s: %s" % (code, body[:400]))
    return json.loads(body) if body.strip() else None


def is_ancestor(anc, desc):
    return subprocess.run(
        ["git", "merge-base", "--is-ancestor", anc, desc],
        capture_output=True).returncode == 0


def find_diff_base(remote, remote_tree, local, parent):
    """远端 main 在本地的等价点。坑 4：API 创建的远端 commit 不在本地历史里。

    返回 (diff_base, 说明)；找不到返回 (None, 原因)。
    """
    if is_ancestor(remote, local):
        return remote, "远端 main 是本地祖先（FF）"
    for c in sh("git", "rev-list", "-60", local).splitlines():
        if sh("git", "rev-parse", "%s^{tree}" % c) == remote_tree:
            return c, "本地 %s 与远端 main 同树（等价点）" % c[:12]
    return None, ("本地 parent=%s，且在最近 60 个 commit 里找不到与远端同树的点"
                  % parent[:12])


def dry_run():
    """离线跑通 main() 的 git 侧逻辑，不发一个网络请求。

    能抓到：NameError、rev-list 参数错（remote vs diff_base）、cat-file
    失败、tree 校验不过 —— 这些都不需要网络，却曾经每次都要拿用户的真
    token 跑真网络才暴露（这一轮连踩四五个，全是 git 侧的）。
    """
    print("[dry-run] 离线自检 git 侧逻辑，不发网络请求")
    local = sh("git", "rev-parse", "HEAD")
    parent = sh("git", "rev-parse", "HEAD^")
    remote = parent          # 用 HEAD^ 冒充远端：等价点必然命中它
    remote_tree = sh("git", "rev-parse", "%s^{tree}" % remote)
    local_tree = sh("git", "rev-parse", "%s^{tree}" % local)

    diff_base, why = find_diff_base(remote, remote_tree, local, parent)
    print("  形态：%s" % why)
    if diff_base is None:
        raise SystemExit("dry-run: base 判定失败：%s" % why)

    names = sh("git", "diff", "--name-only", diff_base, local).splitlines()
    if not names:
        raise SystemExit("dry-run: 无改动文件")
    print("  diff %d 个文件：" % len(names))
    for p in names:
        r = subprocess.run(["git", "cat-file", "blob", "%s:%s" % (local, p)],
                           capture_output=True, timeout=60)
        if r.returncode != 0:
            raise SystemExit("dry-run: cat-file 失败 %s" % p)
        print("    %s (%d bytes)" % (p, len(r.stdout)))

    cnt = sh("git", "rev-list", "--count",
             "%s..%s" % (diff_base, local)).strip()
    print("  squash 计数（本地等价点口径）：%s" % cnt)
    print("  local tree = %s" % local_tree)
    print("[dry-run] git 侧全部跑通")
    return 0


def main():
    if DRY_RUN:
        return dry_run()

    token = get_token()
    local = sh("git", "rev-parse", "HEAD")
    parent = sh("git", "rev-parse", "HEAD^")
    remote = api("GET", "/git/refs/heads/main", token)["object"]["sha"]
    remote_tree = api("GET", "/git/commits/%s" % remote, token)["tree"]["sha"]
    local_tree = sh("git", "rev-parse", "%s^{tree}" % local)

    diff_base, why = find_diff_base(remote, remote_tree, local, parent)
    print("  形态：%s" % why)
    if diff_base is None:
        raise SystemExit("非 FF：%s —— 本脚本拒绝 force 形态" % why)
    if diff_base != remote:
        n = sh("git", "rev-list", "--count",
               "%s..%s" % (diff_base, local)).strip()
        print("  领先 %s 个 commit → 压成 1 个上推" % n)

    names = sh("git", "diff", "--name-only", diff_base, local).splitlines()
    if not names:
        raise SystemExit("本地无改动文件")

    entries = {e["path"]: e for e in
               api("GET", "/git/trees/%s?recursive=1" % remote_tree, token)["tree"]
               if e["type"] == "blob"}
    new_entries = []
    for path in names:
        raw = subprocess.run(
            ["git", "cat-file", "blob", "%s:%s" % (local, path)],
            capture_output=True, timeout=60).stdout
        blob = api("POST", "/git/blobs", token,
                   {"content": base64.b64encode(raw).decode(),
                    "encoding": "base64"})
        e = entries.get(path)
        mode = e["mode"] if e else "100644"
        if e and e.get("sha") == blob["sha"]:
            continue
        new_entries.append({"path": path, "mode": mode,
                            "type": "blob", "sha": blob["sha"]})
        print("  blob %s (%d bytes, mode %s)" % (path, len(raw), mode))
    if not new_entries:
        raise SystemExit("内容无变化（远端已是最新）")

    tree = api("POST", "/git/trees", token,
               {"base_tree": remote_tree, "tree": new_entries})
    if tree["sha"] != local_tree:
        raise SystemExit("tree 不一致：重建=%s 本地=%s —— 不落 ref"
                         % (tree["sha"], local_tree))
    print("  tree 一致：%s" % tree["sha"])

    fmt = "%an%n%ae%n%aI%n%cn%n%ce%n%cI%n%B"
    an, ae, ad, cn, ce, cd, msg = \
        sh("git", "log", "-1", "--format=" + fmt, local).split(L, 6)
    if diff_base != remote:
        cnt = sh("git", "rev-list", "--count",
                 "%s..%s" % (diff_base, local)).strip()
        msg = ("[squash %s commits via API] " % cnt) + msg
    commit = api("POST", "/git/commits", token, {
        "message": msg, "tree": tree["sha"], "parents": [remote],
        "author": {"name": an, "email": ae, "date": ad},
        "committer": {"name": cn, "email": ce, "date": cd},
    })
    print("  commit 一致：%s" % commit["sha"])
    if commit["tree"]["sha"] != local_tree:
        raise SystemExit("commit.tree 不一致")

    ref = api("PATCH", "/git/refs/heads/main", token, {"sha": commit["sha"]})
    print("  refs/heads/main -> %s（force=false）" % ref["object"]["sha"])
    print("PUSH_VIA_API_OK local=%s remote=%s" % (local, ref["object"]["sha"]))
    return 0


if __name__ == "__main__":
    sys.exit(main() or 0)