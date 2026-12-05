#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.51：搜索框改用「rect 漂移自补偿」，不读任何滚动量。

设备读数给出的真相
==================
scroller=none  xf=-/-  scroll py=0 de=0 body=0
含义：DOM 里没有任何元素 scrollTop>0、html/body 都没有 transform、三个
document 滚动源全是 0。这个组合只有一个解释：fixed 在这个 WKWebView 里
失效了（Native scrollview 承担滚动），v1.6.49 的 heal() 切成 absolute 后
去读滚动量 —— 读不到，top 恒为 10，absolute 是相对文档的，页面下滚元素
就跟着跑。用户连续四轮反馈「跟着往下走」，就是这个。

新方案：漂移自补偿
=================
完全不读 scrollTop / pageYOffset / 任何滚动源，只用：
    drift = 本次 getBoundingClientRect().top - 上次的值
每次滚动后把 style.top 减去 drift。
  · fixed 活得很好 -> rect.top 恒定 -> drift=0 -> 什么都不做
  · fixed 失效 -> drift 就是滚动量 -> 补偿后元素回到视口顶部
无论滚动发生在 document、内部容器、还是 Native scrollview，都成立。
监听换用 visualViewport（Native 滚动时它仍会报）+ scroll capture。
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


# ① 重写 heal：漂移自补偿
print("=== ① 漂移自补偿 ===")
rep('''    var _mode = 'fixed';
    var _TARGET_TOP = 10;
    function heal(e) {
      var rect = 0;
      try { rect = el.getBoundingClientRect().top; } catch (err) { return; }
      if (_mode === 'fixed') {
        if (Math.abs(rect - _TARGET_TOP) < 2) { return; }
        _mode = 'absolute';
        el.style.position = 'absolute';
      }
      var y = 0;
      var t = (e && e.target) || null;
      if (t && t !== document && t !== window &&
          t !== document.documentElement && t !== document.body &&
          typeof t.scrollTop === 'number') {
        y = t.scrollTop;
      } else {
        y = readScrollTop();
      }
      el.style.top = (y + _TARGET_TOP) + 'px';
    }
    window.addEventListener('scroll', heal, true);
    heal();''',
    '''    // ★ v1.6.51 漂移自补偿 —— 不读任何滚动量。
    //   v1.6.49 读 pageYOffset/documentElement.scrollTop/body.scrollTop/
    //   滚动事件 target.scrollTop，四个来源在真机上全是 0（角标实测）。
    //   读不到就补偿不了，absolute 元素钉在文档顶部，视觉上"跟着往下走"。
    //   新做法只看 rect.top 的变化量：drift 就是滚动量，从 style.top 里
    //   减掉即抵消。fixed 正常时 drift=0，天然不误伤。
    var _TARGET_TOP = 10;
    var _lastTop = null;
    function heal() {
      var r = 0;
      try { r = el.getBoundingClientRect().top; } catch (err) { return; }
      if (_lastTop !== null) {
        var drift = r - _lastTop;
        if (drift > 0.5 || drift < -0.5) {
          var cur = parseFloat(el.style.top);
          if (isNaN(cur)) { cur = _TARGET_TOP; }
          el.style.top = (cur - drift) + 'px';
        }
      }
      var r2 = 0;
      try { r2 = el.getBoundingClientRect().top; } catch (err) { r2 = r; }
      _lastTop = r2;
    }
    window.addEventListener('scroll', heal, true);
    // Native scrollview 滚动时 DOM 的 scroll 事件可能不触发，补 visualViewport
    try {
      if (window.visualViewport) {
        window.visualViewport.addEventListener('scroll', heal);
        window.visualViewport.addEventListener('resize', heal);
      }
    } (e) {}
    heal();''',
    "漂移自补偿")

# ② 角标补 visualViewport 与 _reload 读数
print("=== ② 角标补读数 ===")
rep("""      txt += ' | xf=' + computedXf(document.documentElement) + '/' + computedXf(document.body);""",
    """      txt += ' | xf=' + computedXf(document.documentElement) + '/' + computedXf(document.body);
      // v1.6.51：这两个读数直接回答「Native scrollview 是否在滚」与
      //   「原版 _reload 到底存不存在」—— 后两者是删除拦截没挂上的根因候选。
      try {
        txt += ' | vv=' + (window.visualViewport ? Math.round(window.visualViewport.offsetTop) : 'n/a');
      } catch (e) {}
      txt += ' | _reload=' + (typeof window._reload === 'function' ? 'exists' : 'MISSING');""",
    "角标补读数")

io.open(P, "w", encoding="utf-8", newline="").write(d)
r = subprocess.run(["node", "--check", P], capture_output=True, text=True)
if r.returncode != 0:
    sys.stderr.write("✗ JS 语法错：%s\n" % r.stderr[:400])
    raise SystemExit(1)
print("✓ node --check 通过")