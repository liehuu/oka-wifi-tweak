#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.35 补：进度类通知不写历史。

上一版给下载进度加了 key，但不够：bump() 里也调 pushHist（见那里的注释，
是为了让 ×N 计数进历史），所以同一个 key 的第 2、3…N 次仍然入史，只是
count 在涨。一个 17MB 文件有几十个进度回调，历史里还是几十条。

正确修法：引入「不入史」类别。
  · 进度通知（正在读取 x%、正在读取目录）—— 只更新浮层，**不写历史**。
    用户要回看的是"这个文件最终成功了还是失败"，不是它 83% 时长什么样。
  · 结果通知（已保存 / 下载失败 / 文件过大）—— 照旧入史。

实现：OkaToast.show 增加第 4 个参数 noshow\_in\_hist；pushHist 由
add()/bump() 内部判断。showResult 也跟着加一个可选参数。
"""
import io
import subprocess
import sys

L = chr(10)
P = "web/oka-wifi.js"
d = io.open(P, encoding="utf-8", newline="").read()


def rep(old, new, tag, cnt=1):
    global d
    n = d.count(old)
    print("  %-26s 命中 %d 次" % (tag, n))
    if n != cnt:
        sys.stderr.write("✗ %s 期望 %d 次\n" % (tag, cnt))
        raise SystemExit(1)
    d = d.replace(old, new, cnt)
    print("  ✓ 已改")


# ① OkaToast.show 增加第 4 参，内部把标记带到 record 上
print("=== ① OkaToast.show / add() 支持不入史 ===")
rep('''      show: function (level, html, key) {
        add(level, html, key || (level + '|' + html));
      }''',
    '''      // 第四参数 noHist：进度类通知传 true，只刷浮层、不进历史。
      // ★ v1.6.35：用户反馈"下载一个文件，通知历史堆 5 条"。根因是每次
      //   进度回调都调 showResult → pushHist，而每次 html 都不同（0%/83%/
      //   100%），key 去重形同虚设。给 key 只是减少条数（bump 也入史），
      //   真正的修法是让进度根本不入史 —— 回看时用户要的是"成没成功"。
      show: function (level, html, key, noHist) {
        add(level, html, key || (level + '|' + html), noHist);
      }''',
    "show 加 noHist")

# ② add() 函数体：接收 noHist，传给 pushHist 的判断
rep('''    function add(level, html, key) {
      var found = null;''',
    '''    function add(level, html, key, noHist) {
      var found = null;''',
    "add 签名")

# ③ pushHist 调用点加判断（add 与 bump 两处）
print("=== ③ pushHist 加 noHist 判断 ===")
rep('''      var rec = { key: key, level: level, html: html, count: 1,
                  el: $n, timer: null };
      items.push(rec);
      $('#oka-toasts .oka-toasts-list').prepend($n);
      armTimer(rec);
      refreshBar();
      pushHist(level, text, 1);''',
    '''      var rec = { key: key, level: level, html: text, count: 1,
                  el: $n, timer: null, noHist: !!noHist };
      items.push(rec);
      $('#oka-toasts .oka-toasts-list').prepend($n);
      armTimer(rec);
      refreshBar();
      if (!rec.noHist) { pushHist(level, text, 1); }''',
    "add 的判断")

rep('''      // ★ v1.6.31 历史必须在这里记：只有 bump 知道"这条已经存在，
      //   本次是第 count 次"。放在 show() 外面会把一条 ×3 的通知写成
      //   3 条历史记录，回看时数字对不上。
      pushHist(level, html, it.count);''',
    '''      // ★ v1.6.31 历史必须在这里记：只有 bump 知道"这条已经存在，
      //   本次是第 count 次"。放在 show() 外面会把一条 ×3 的通知写成
      //   3 条历史记录，回看时数字对不上。
      // v1.6.35：noHist 的（进度类）不入史 —— 否则同 key 的第 2..N 次
      // 仍会进来，只是 count 在涨，历史照样被几十条进度灌满。
      if (!it.noHist) { pushHist(level, html, it.count); }''',
    "bump 的判断")

# bump 签名要带上 noHist（level/html 已经在参数里）
rep('''    function bump(it, level, html) {''',
    '''    function bump(it, level, html, noHist) {
      if (noHist !== undefined) { it.noHist = !!noHist; }''',
    "bump 签名")

# ④ showResult 透传第四个参数
print("=== ④ showResult 透传 ===")
rep('''  function showResult(level, html, key) {
    OkaToast.show(level, html, key);
  }''',
    '''  function showResult(level, html, key, noHist) {
    OkaToast.show(level, html, key, noHist);
  }''',
    "showResult 透传")

# ⑤ 下载进度三处 + 列目录一处，最后一参传 true
print("=== ⑤ 进度调用点标记 noHist ===")
rep("""        var dk = 'download|' + d.path;
    showResult('info', '<strong>正在读取</strong> ' + esc(name) +
      (known !== null ? ' · ' + fmtSize(known) : '') + ' …', dk);""",
    """        var dk = 'download|' + d.path;
    showResult('info', '<strong>正在读取</strong> ' + esc(name) +
      (known !== null ? ' · ' + fmtSize(known) : '') + ' …', dk, true);""",
    "下载起始")

rep("""        showResult('info', '<strong>正在读取</strong> ' + esc(name) +
          ' · 已收到 ' + fmtSize(loaded) + ' …', dk);""",
    """        showResult('info', '<strong>正在读取</strong> ' + esc(name) +
          ' · 已收到 ' + fmtSize(loaded) + ' …', dk, true);""",
    "无 total 进度")

rep("""      showResult('info', '<strong>正在读取</strong> ' + esc(name) +
        ' · ' + pct + '%（' + fmtSize(loaded) + ' / ' + fmtSize(total) + '）', dk);""",
    """      showResult('info', '<strong>正在读取</strong> ' + esc(name) +
        ' · ' + pct + '%%（' + fmtSize(loaded) + ' / ' + fmtSize(total) + '）', dk, true);""",
    "有 total 进度")

rep("""    showResult('info', '<strong>正在读取目录</strong> ' + esc(rootRel),
      'list|' + rootRel);""",
    """    showResult('info', '<strong>正在读取目录</strong> ' + esc(rootRel),
      'list|' + rootRel, true);""",
    "列目录")

io.open(P, "w", encoding="utf-8", newline="").write(d)
r = subprocess.run(["node", "--check", P], capture_output=True, text=True)
if r.returncode != 0:
    sys.stderr.write("✗ JS 语法错：%s\n" % r.stderr[:300])
    raise SystemExit(1)
print()
print("✓ node --check 通过")