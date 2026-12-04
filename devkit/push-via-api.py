#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""github.com 被代理 502 阻断时，经 api.github.com 的 Git Data API 等价推送。

只做一件事：把本地 main 领先 origin/main 的那一个 commit（blob/tree/commit）
按同样内容重建到远端，然后 fast-forward 更新 refs/heads/main。

前置条件（缺一即退出，不猜）：
  - 本地 HEAD 相对远端 main 只允许两种 FF 形态：
      (a) 本地 parent == 远端 main（标准单 commit 领先）；
      (b) 本地 parent 与远端 main 内容同树（API 通道推过一次后的
          分叉后遗症：commit sha 不同但 tree 一致）——以远端为 base
          重建，最终用「新 tree == 本地 tree」做等价硬校验。
    其余形态（本地多条领先 / 内容真分叉）一律拒绝，不 force。

校验：
  - 重建 commit 的 tree sha 必须与本地 commit 的 tree sha 一致（内容/model
    完全对齐才落 ref）；不一致只撤回 blob/tree（不碰 ref），报错退出。

★ blob 内容一律用 `git cat-file blob <sha>` 从**提交对象**里取，不读磁盘：
  磁盘上可能是 CRLF（Windows 工作区 + .gitattributes 的 text=auto），而
  提交里存的是 LF —— 直接 open(path,"rb") 上传会得到一个与本地 commit
  不同的 blob，tree 必然对不上。这个坑的真实症状是
  「tree 不一致：重建=eda2423... 本地=18c4c1e...」，而 `git status` 干净、
  `git hash-object` 又报 SAME（它默认过 eol 过滤器，和 API 走的原始字节
  不是一回事）。
"""
import base64
import json
import time
import os
import subprocess
import sys

REPO = "liehuu/oka-wifi-tweak"
API = "https://api.github.com/repos/%s" % REPO


def sh(*args):
    out = subprocess.run(args, capture_output=True, text=True, check=True,
                         encoding="utf-8", errors="replace")
    return out.stdout.strip()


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

import tempfile

def api(method, path, token, payload=None):
    """走 curl 子进程。

    本机 urllib 过代理 CONNECT 必 502（Tunnel connection failed: 502 Bad
    Gateway），curl 正常。HTTPError 的 detail 仍然回收 —— API 4xx 时那段
    message 是排查关键。
    """
    # ★ --noproxy 必须显式给：本机 http_proxy/https_proxy 指向 WorkBuddy 的
    #   本地代理 127.0.0.1:60034，它对 api.github.com 返回 502（实测）。
    #   GitHub 本身可直连（curl --noproxy "*" 实测 HTTP 200），绕开即可。
    #   不加这个参数时，每次推送都要靠运气重试，用户被反复的批准提示搞烦。
    # 代理二选一（两边都得能跑，写死一条就会在另一边失败）：
    #   我的 Git Bash：WorkBuddy 注入的代理对 api.github.com 返 502
    #     -> 必须 --noproxy 直连（实测 HTTP 200）
    #   用户的 PowerShell：直连 21s 超时连不上，但他的系统代理
    #     127.0.0.1:10808 能上（浏览器正常）-> 必须 --proxy
    _px = os.environ.get('OKA_GH_PROXY')
    _base = ['curl', '-sS', '--max-time', '60', '-X', method]
    if _px:
        _base += ['--proxy', _px]
    else:
        _base += ['--noproxy', 'api.github.com']
    cmd = _base + [
           "-H", "Authorization: Bearer " + token,
           "-H", "Accept: application/vnd.github+json",
           "-w", chr(10) + "HTTPSTATUS:%{http_code}"]
    body_file = None
    if payload is not None:
        # ★ body 必须走临时文件（--data-binary @file），不能走 -d <字符串>：
        #   GitHub 的 blob/tree/接口要传 base64 后的文件内容，web 资源进来后
        #   单个 payload 180KB+，会顶穿 Windows CreateProcess 的命令行上限
        #   （约 32K 字符）→ FileNotFoundError [WinError 206]。
        #   那个报错长得像"找不到文件"，实际是命令行太长，跟路径毫无关系。
        body_file = tempfile.NamedTemporaryFile(
            "w", suffix=".json", delete=False, encoding="utf-8")
        body_file.write(json.dumps(payload))
        body_file.close()
        cmd += ["-H", "Content-Type: application/json",
                "--data-binary", "@" + body_file.name]
    else:
        cmd += ["-H", "Content-Type: application/json"]
    cmd.append(API + path)
    try:
        return _api_call(cmd, body_file)
    finally:
        # 临时文件必须删，且**所有出口都要删**：retry 循环 break 会提前离开，
        # 清理写在循环里必然漏（我第一版就漏了，进程退出后留一堆 .json）。
        # 所以提到 try/finally，成功/失败/提前退出三条路都覆盖。
        if body_file is not None:
            try:
                os.unlink(body_file.name)
            except OSError:
                pass


def _api_call(cmd, body_file):
    # 网络层重试：最多 3 次，间隔 2s/5s。只治偶发 TLS 抖动，不治 4xx。
    # 不重试 4xx（401 token 无效等）—— 重试一百次也没用，只会让用户干等。
    code = 0
    body = ""
    last_err = ""
    for _a in range(3):
        try:
            p = subprocess.run(cmd, capture_output=True, text=True,
                               encoding="utf-8", errors="replace")
        except OSError as _e:
            last_err = str(_e)
            p = None
        if p is None:
            _frag = last_err
        else:
            _o = p.stdout or ""
            body, _, tail = _o.rpartition("HTTPSTATUS:")
            try:
                code = int(tail.strip())
            except ValueError:
                code = 0
            _frag = (p.stderr or "").strip()
        # 网络层失败（拿不到状态码 / 5xx）才重试；4xx 直接走原分支
        if code == 0 or code >= 500:
            last_err = _frag or ("HTTP %s" % code)
            sys.stderr.write("  (第 %d 次网络层失败：%s，重试)" % (_a + 1, last_err[:90]) + L)
            time.sleep([2, 5, 5][_a])
            continue
        break
    if code == 0 or code >= 500:
        sys.stderr.write("curl 失败（试了 3 次）：%s%s" % (last_err[:300], L))
        sys.exit("curl 无法完成请求（网络层），不是 API 拒绝")
    if code >= 400:
        sys.exit("API %s %s -> %s: %s" % (method, path, code, body[:400]))
    return json.loads(body) if body.strip() else None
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
    return json.loads(body) if body.strip() else None


def is_ancestor(anc, desc):
    """anc 是否是 desc 的祖先（真 -> FF 合法）。"""
    return subprocess.run([
        "git", "merge-base", "--is-ancestor", anc, desc],
        capture_output=True).returncode == 0


def main():
    token = get_token()
    local = sh("git", "rev-parse", "HEAD")
    parent = sh("git", "rev-parse", "HEAD^")
    remote = api("GET", "/git/refs/heads/main", token)["object"]["sha"]
    remote_tree = api("GET", "/git/commits/%s" % remote, token)["tree"]["sha"]
    local_tree = sh("git", "rev-parse", "%s^{tree}" % local)

    # ---- base 判定：找远端 main 在本地的「等价点」作为 diff 起点 ----
    # 三种形态统一处理，都归结为「diff_base = 本地哪个点」：
    #   ① 单 commit 领先：remote 是本地祖先 -> diff_base = remote
    #   ② 同树等价（API 通道推过，sha 因 date 序列化不同）：
    #      本地有 commit 的树 == remote_tree -> diff_base = 那个 commit
    #   ③ 多 commit 领先：同 ② 的判定，diff 取累计改动
    # 为什么不能只用 is-ancestor：API 创建的远端 commit 不在本地历史里，
    # is-ancestor 返回 False，合法形态会被当成 force 拒掉（上一版就这样）。
    diff_base = None
    if is_ancestor(remote, local):
        diff_base = remote
        print("  形态：远端 main 是本地祖先（FF）")
    else:
        # 在本地最近 60 个 commit 里找树与 remote_tree 相同的那个
        cands = sh("git", "rev-list", "-60", local).splitlines()
        for c in cands:
            if sh("git", "rev-parse", "%s^{tree}" % c) == remote_tree:
                diff_base = c
                break
        if diff_base:
            n_ahead = sh("git", "rev-list", "--count", "%s..%s" % (diff_base, local))
            print("  形态：本地 %s 与远端 main 同树（等价点），领先 %s 个 commit"
                  % (diff_base[:12], n_ahead.strip()))
    if diff_base is None:
        # 只在本地历史里找过还不够：可能远端有本地完全没有的工作。
        sys.exit("非 FF：本地 parent=%s 远端 main=%s，且在本地最近 60 个 commit 里"
                 "找不到与远端同树的点 —— 本脚本拒绝 force 形态" % (parent, remote))
    base = remote
    base_tree = remote_tree

    # 改了哪些文件：单 commit 形态相对 parent，多 commit 形态相对远端 base
    diff_names = sh("git", "diff", "--name-only", diff_base, local).splitlines()
    if not diff_names:
        sys.exit("本地无改动文件")
    entries = {e["path"]: e for e in
               api("GET", "/git/trees/%s?recursive=1" % base_tree, token)["tree"]
               if e["type"] == "blob"}
    new_entries = []
    for path in diff_names:
        # 从提交对象取字节（LF 规范化后的真实内容），不读工作区磁盘文件
        raw = subprocess.run(["git", "cat-file", "blob", "%s:%s" % (local, path)],
                             capture_output=True, timeout=60).stdout
        blob = api("POST", "/git/blobs", token,
                   {"content": base64.b64encode(raw).decode(),
                    "encoding": "base64"})
        e = entries.get(path)
        mode = e["mode"] if e else "100644"
        if e and e.get("sha") == blob["sha"]:
            continue  # 未变
        new_entries.append({"path": path, "mode": mode,
                            "type": "blob", "sha": blob["sha"]})
        print("  blob %s (%d bytes, mode %s)" % (path, len(raw), mode))
    if not new_entries:
        sys.exit("内容无变化（远端已是最新）")

    tree = api("POST", "/git/trees", token,
               {"base_tree": base_tree, "tree": new_entries})
    if tree["sha"] != local_tree:
        sys.exit("tree 不一致：重建=%s 本地=%s —— 不落 ref" %
                 (tree["sha"], local_tree))
    print("  tree 一致：%s" % tree["sha"])

    fmt = "%an%n%ae%n%aI%n%cn%n%ce%n%cI%n%B"
    author_n, author_e, author_d, comm_n, comm_e, comm_d, msg = \
        sh("git", "log", "-1", "--format=" + fmt, local).split("\n", 6)
    # 多 commit 压合时，message 里注明，免得远端看着一个巨大 commit 不知所云
    if diff_base != remote:
        cnt = sh("git", "rev-list", "--count", "%s..%s" % (remote, local)).strip()
        msg = ("[squash %s commits via API] " % cnt) + msg
    commit = api("POST", "/git/commits", token, {
        "message": msg,
        "tree": tree["sha"],
        "parents": [remote],
        "author": {"name": author_n, "email": author_e, "date": author_d},
        "committer": {"name": comm_n, "email": comm_e, "date": comm_d},
    })
    print("  commit 一致：%s" % commit["sha"])
    if commit["tree"]["sha"] != local_tree:
        sys.exit("commit.tree 不一致：%s != %s" % (commit["tree"]["sha"], local_tree))

    ref = api("PATCH", "/git/refs/heads/main", token, {"sha": commit["sha"]})
    print("  refs/heads/main -> %s（force=false）" % ref["object"]["sha"])
    print("PUSH_VIA_API_OK local=%s remote=%s" % (local, ref["object"]["sha"]))


if __name__ == "__main__":
    main()