#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check-notify.py 的反证：每条判据都要有一个能让它变红的破坏样本。

原则：一个不能失败的判据不是判据，是装饰。
反向三段式：注入成功（文件真改了）→ 该报的报了 → 还原后复跑干净。
"""
import hashlib
import os
import shutil
import subprocess
import sys
import tempfile

JS = "web/oka-wifi.js"
BS = chr(92)
CSS = "web/oka-wifi.css"
GATE = "devkit/check-notify.py"

# (名称, 文件, 锚点原文, 破坏后)
CASES = [
    ("N1 fixed → static（又变文档流）", CSS,
     "#oka-toasts {\n  position: fixed;",
     "#oka-toasts {\n  position: static;"),

    ("N1 去掉 pointer-events:none（挡页面点击）", CSS,
     "  font-size: 13px;\n  pointer-events: none;\n}",
     "  font-size: 13px;\n}"),



    ("N3 去掉累计计数", JS,
     '      it.count += 1;',
     '      /* 不计数 */;'),

    ("N4 去掉自动消失计时", JS,
     "      it.timer = setTimeout(function () { remove(it); }, TTL[it.level] || 6000);",
     "      /* 不自动消失 */"),

    ("N4 去掉 mouseenter 暂停", JS,
     "      el.on('mouseenter', function () {",
     "      el.on('oka-no-enter', function () {"),

    ("N5 去掉 JS 一键清除绑定", JS,
     "oka-toasts-clear', function () { clear(); });",
     "oka-toasts-clear-x', function () { clear(); });"),
    ("N5 去掉 CSS 清除按钮规则", CSS,
     '#oka-toasts .oka-toasts-clear {',
     '#oka-toasts .oka-toasts-clear-x {'),

    ("N6 showResult 改回文档流", JS,
     "    OkaToast.show(level, html, key, noHist);\n  }",
     "    $('#alerts').prepend('<div>' + html + '</div>');\n  }"),

    ("N7 初始化失败改回 prepend alert", JS,
     "            '<strong>增强层初始化失败</strong> 原页面功能不受影响：' +",
     "            $('.container').first().prepend(\n            '<div class=\"alert alert-warning\">初始化失败</div>');\n            '<strong>增强层初始化失败</strong> 原页面功能不受影响：' +"),

    ("N9 死规则复活", CSS,
     '   让人以为结果条还在文档流里）。 */',
     '   让人以为结果条还在文档流里）。 */\n.oka-result-alert { margin-top: 14px; margin-bottom: 0; }'),

    # ---- N10 接管原页面通知 ----
    # 撤掉 MutationObserver：原页面通知重新堆在文档流里
    ("N10 接管不启动（watchHostAlerts 内无 Observer）", JS,
     '      new MutationObserver(function (muts) {',
     '            /* 不建 Observer */'),
    # 不设 host| 前缀的 key：同一错误刷出 N 条
    ("N10 接管 key 不用 host| 前缀", JS,
     "      var key = 'host|' + level + '|' + text;",
     '      var key = Math.random();'),
    # 不撤原 close：两套关闭机制并存
    ("N10 接管不撤原 close 按钮", JS,
     '      $n.find(\'[data-dismiss="alert"]\').remove();',
     '      /* 不撤 */'),
    # watchHostAlerts 从未被调用
    # v1.6.58：样本必须**同时删两处**调用。
    #   v1.6.58 之前只有 ready 内一处，样本删它就够；后来我在 IIFE 顶层
    #   加了兜底（防 ready 没跑到的路径），全局 in 判据就拦不住只删 ready
    #   的破坏了 —— 样本「未拦截」而闸门其实有洞。
    #   顺序替换：先 ready 内那处，再顶层那处。
    ("N10 两处调用都不启动", JS,
     "if (typeof OkaToast !== 'undefined') { OkaToast.watchHostAlerts(); }",
     '/* 不启动接管 1 */'),
    ("N10 顶层兜底也不启动", JS,
     "  OkaToast.watchHostAlerts();",
     '  /* 不启动接管 2 */'),

    # ---- N11 批量操作 ----
    ("N11 删掉批量删除按钮", JS,
     '    \'    <button type="button" class="btn btn-danger btn-sm" id="oka-batch-delete">批量删除</button>\',',
     '    \'    <button type="button" class="btn btn-danger btn-sm" id="oka-batch-del-x">批量删除</button>\','),
    ("N11 批量删除去掉二次确认", JS,
     "window.confirm(", "window._nope("),
    ("N11 批量删除去掉失败汇总", JS,
     "        fail++; failures.push(it.name + '：' + (err && err.message ? err.message : err));",
     "        fail++; /* 不汇总 */ it.name + '：' + (err && err.message ? err.message : err));"),

    # ---- N12 通知历史 ----
    ("N12 删掉 pushHist", JS,
     "    function pushHist(level, html, count) {", "    function pushHistX(level, html, count) {"),
    ("N12 历史去掉环形上限", JS,
     "      while (history.length > HIST_MAX) { history.pop(); }",
     "      /* 无上限 */"),
    ("N12 bump 里不记历史", JS,
     "      if (!it.noHist) { pushHist(level, html, it.count); }",
     "      /* 不记 */"),
    # ---- N15 v1.6.35 进度通知不写历史 ----
    ("N15 下载起始进度改成入史", JS,
     "      (known !== null ? ' · ' + fmtSize(known) : '') + ' …', dk, true);",
     "      (known !== null ? ' · ' + fmtSize(known) : '') + ' …', dk);"),

    # ---- N13 上传卡片完成即隐藏 ----
    ("N13 finish 不隐藏卡片", JS,
     '      renderTasks();\n      tasksVisible(false);',
     '      renderTasks();\n      /* 不隐藏 */;' ),
    ("N13 失败通知不带重试按钮", JS,
     '          \'<button type="button" class="btn btn-xs btn-danger oka-hist-retry">重试失败项</button>\' +',
     "          '<!-- 无重试按钮 -->' +" ),
    ("N13 重试前不唤出卡片", JS,
     '    tasksVisible(true);\n    retryFailed();',
     '    /* 不唤出 */\n    retryFailed();' ),

    # ---- N14 v1.6.33 ----
    # ---- N14b v1.6.34 批次开始的写点 ----
    ("N14b 批次开始又强制折叠", JS,
     '    setTasksExpanded(tasksExpanded);',
     '    setTasksExpanded(false);'),

    ("N14 任务明细默认改回折叠", JS,
     '  var tasksExpanded = true;',
     '  var tasksExpanded = false;'),
    ("N14 历史面板不再实时刷新", JS,
     "      renderHistBadge();\n      var w = document.getElementById('oka-hist-wrap');\n      if (w && w.style.display !== 'none') { renderHistList(); }",
     "      renderHistBadge();\n      var w = document.getElementById('oka-hist-wrap');\n      if (w && w.style.display !== 'none') { /* 不刷 */ }"),

    ("N8 空容器常驻", JS,
     "      $('#oka-toasts').toggle(items.length > 0);",
     "      $('#oka-toasts').show();"),
]

BENIGN = [
    ("加一条提到通知的注释", JS,
     "  // v1.6.28 通知浮层 OkaToast",
     "  // v1.6.29 又加一句无关注释\n  // v1.6.28 通知浮层 OkaToast"),
]


def run_gate():
    p = subprocess.run([sys.executable, GATE], capture_output=True, text=True)
    return p.returncode, (p.stdout + p.stderr)


def main():
    before = hashlib.sha256(open(JS, "rb").read() + open(CSS, "rb").read()).hexdigest()
    ok = True

    # ---- 良性：不得误报 ----
    print("=== 良性样本（不得误报）===")
    for name, path, old, new in BENIGN:
        d = open(path, encoding="utf-8").read()
        if d.count(old) != 1:
            print("  ✗ %-34s 锚点命中 %d 次（样本失效）" % (name, d.count(old)))
            ok = False
            continue
        open(path, "w", encoding="utf-8", newline="").write(d.replace(old, new, 1))
        rc, out = run_gate()
        if rc == 0:
            print("  ✓ %-34s 不误报" % name)
        else:
            print("  ✗ %-34s 误报：%s" % (name, out.strip().split("\n")[0][:70]))
            ok = False
        open(path, "w", encoding="utf-8", newline="").write(d.replace(new, old, 1))

    # ---- 破坏：必须变红 ----
    print()
    print("=== 破坏样本（必须变红）===")
    for name, path, old, new in CASES:
        d = open(path, encoding="utf-8").read()
        if d.count(old) != 1:
            print("  ✗ %-34s 锚点命中 %d 次（样本失效，先修样本）"
                  % (name, d.count(old)))
            ok = False
            continue
        open(path, "w", encoding="utf-8", newline="").write(d.replace(old, new, 1))
        rc, out = run_gate()
        if rc != 0:
            key = [l for l in out.split("\n") if "✗" in l]
            print("  ✓ %-34s → %s" % (name, key[0].strip()[:56] if key else "变红"))
        else:
            print("  ✗ %-34s → 未被拦截！" % name)
            ok = False
        open(path, "w", encoding="utf-8", newline="").write(d.replace(new, old, 1))

    # ---- 还原校验 ----
    after = hashlib.sha256(open(JS, "rb").read() + open(CSS, "rb").read()).hexdigest()
    print()
    if after != before:
        print("✗ 磁盘文件被改动（sha256 前后不一致）")
        return 1
    print("✓ 还原后复跑（字节未变：%s…）" % after[:16])
    rc, out = run_gate()
    print("  %s" % out.strip().split("\n")[0][:80])
    print()
    if not ok or rc != 0:
        print("✗ 有样本行为不符合预期")
        return 1
    print("✓ 通知浮层反证完成：%d 破坏样本全部精确命中、%d 良性不误报、还原干净"
          % (len(CASES), len(BENIGN)))
    return 0


if __name__ == "__main__":
    os.chdir(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
    sys.exit(main())