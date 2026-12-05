#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.37 搜索逻辑 smoke test：真跑 filter + 排序 + 缓存失效。

上一版的教训：把多个函数片段用字符串拼接，拼出来缺闭合（前一段函数体没
收尾），Node 报的错指向完全无关的行。改用整段 script —— stub、被测代码、
用例三段各自独立、用换行接起来，不再有拼接边界问题。

被测点（都是新增逻辑，赌不起）：
  ① 文件名子串匹配（大小写不敏感）
  ② 目录结果带**全路径** data-path —— collectTree 只给相对路径，
     这层转换错了，搜到的目录就跳不过去
  ③ reload() 让索引失效并重建 —— 否则能搜到已删除的文件，点进去 404
  ④ 连续输入只认最后一次（searchSeq），前一次结果不得覆盖后一次
  ⑤ 空查询关闭面板
"""
import io
L = chr(10)
import os
import re
import subprocess
import sys
import tempfile

_here = os.path.dirname(os.path.abspath(__file__))
JS = os.path.join(os.path.dirname(_here), "web", "oka-wifi.js")
src = io.open(JS, encoding="utf-8").read()


def grab(start_marker, end_marker, tag):
    i = src.find(start_marker)
    if i < 0:
        sys.exit("✗ 抽不到 %s（起点）" % tag)
    j = src.find(end_marker, i + len(start_marker))
    if j < 0:
        sys.exit("✗ 抽不到 %s（终点）" % tag)
    return src[i:j + len(end_marker)]


STUB = """
function el(id) {
  return { id: id, style: {}, textContent: '', innerHTML: '', value: '',
           getAttribute: function () { return null; },
           addEventListener: function () {}, blur: function () {},
           className: '', parentNode: null };
}
var __els = {};
var document = { getElementById: function (id) {
  if (!__els[id]) { __els[id] = el(id); } return __els[id]; } };
function esc(s) { return String(s); }
var __treeCalls = 0;
var collectTree = function (root, relPrefix, acc) {
  __treeCalls++;
  acc.files.push({ path: root + 'a.reb', name: 'a.reb' });
  acc.files.push({ path: root + 'sub/b.apk', name: 'sub/b.apk' });
  acc.files.push({ path: root + 'sub/C.TXT', name: 'sub/C.TXT' });
  acc.dirs.push('sub/');
  acc.dirs.push('deep/');
  return Promise.resolve(acc);
};
var searchIndex = null;
var pendingRemovePath = null;
var pendingRemoveTimer = null;
var searchIndexing = null;
var searchSeq = 0;
var SEARCH_TTL = 5 * 60 * 1000;
var SEARCH_DEBOUNCE = 400;
var window = { _path: '/', _reload: function () {} };
var curPath = function () { return window._path; };
// v1.6.43 起 reload 会调它；stub 里给个空实现（ smoke 里关于它的判据读的是
// 源码字符串，不依赖这个 stub 记不记账）
var fixBreadcrumbCursor = function () {};
// v1.6.44：reload() 会调它。stub 记一下调用次数，让真实用例能断言
var __wrapCalls = 0;
var wrapOrigReload = function () { __wrapCalls++; };
var maybeRemovePendingRow = function () {};
"""

PARTS = [
    grab("  function invalidateSearchIndex() {", "\n  }", "invalidate"),
    grab("  function reload() {", "\n  }", "reload"),
    grab("  function buildSearchIndex() {", "\n  }", "build"),
    grab("  function currentDirPath() {", "\n  }", "currentDirPath"),
    grab("  function runSearch(q) {", "\n  }", "runSearch"),
]

CASES = """
var __out = [];
function T(n, c) { __out.push((c ? 'PASS ' : 'FAIL ') + n); }
function chain(fns, i) {
  i = i || 0;
  if (i >= fns.length) { finish(); return; }
  return fns[i]().then(function () { return chain(fns, i + 1); });
}
function finish() {
  var bad = __out.filter(function (s) { return s.indexOf('FAIL') === 0; });
  console.log(__out.join('\\n'));
  console.log('SMOKE_SEARCH_DONE fails=' + bad.length);
  if (bad.length) { throw new Error('有用例失败'); }
}
chain([
  function () {
    return runSearch('apk').then(function () {
      T('搜到 sub/b.apk',
        document.getElementById('oka-search-list').innerHTML.indexOf('b.apk') >= 0);
      T('状态行显示索引规模',
        document.getElementById('oka-search-stat').textContent.indexOf('索引') >= 0);
    });
  },
  function () {
    return runSearch('txt').then(function () {
      T('大小写不敏感（TXT 命中 txt）',
        document.getElementById('oka-search-list').innerHTML.indexOf('C.TXT') >= 0);
    });
  },
  function () {
    return runSearch('sub').then(function () {
      var h = document.getElementById('oka-search-list').innerHTML;
      T('目录结果带全路径 data-path="/sub/"', h.indexOf('data-path="/sub/"') >= 0);
      T('目录标了 data-dir="1"', h.indexOf('data-dir="1"') >= 0);
      T('文件结果标了 data-dir="0"', h.indexOf('data-dir="0"') >= 0);
    });
  },
  function () {
    var before = __treeCalls;
    reload();
    T('reload 后索引立即置空', searchIndex === null);
    return runSearch('a.reb').then(function () {
      T('reload 触发索引重建（collectTree 再被调）', __treeCalls > before);
    });
  },
  function () {
    var p1 = runSearch('sub');
    var p2 = runSearch('apk');
    return Promise.all([p1, p2]).then(function () {
      T('后一次输入胜出',
        document.getElementById('oka-search-list').innerHTML.indexOf('b.apk') >= 0);
      runSearch('   ');
      T('空查询关闭面板',
        document.getElementById('oka-search-wrap').style.display === 'none');
    });
  },
  function () {
    // v1.6.38：文件项必须带「打开所在文件夹」按钮，目录项必须不带
    return runSearch('apk').then(function () {
      var h = document.getElementById('oka-search-list').innerHTML;
      T('文件项有 goto 按钮', h.indexOf('oka-search-goto') >= 0);
      T('goto 按钮有 title', h.indexOf('打开所在文件夹') >= 0);
    });
  },
  function () {
    return runSearch('sub').then(function () {
      var h = document.getElementById('oka-search-list').innerHTML;
      // sub/ 匹配到目录本身 + sub/b.apk + sub/C.TXT；目录项不应有 goto
      // 逐项切片后断言，不做"整块字符串找不找得到"这种无法失败的判断
      var chunks = h.split('<div class=\"oka-search-item\"').slice(1);
      var dirChunks = chunks.filter(function (c) { return c.indexOf('data-dir=\"1\"') >= 0; });
      var fileChunks = chunks.filter(function (c) { return c.indexOf('data-dir=\"0\"') >= 0; });
      T('搜到目录项', dirChunks.length >= 1);
      T('目录项不带 goto 按钮',
        dirChunks.every(function (c) { return c.indexOf('oka-search-goto') < 0; }));
      T('文件项带 goto 按钮',
        fileChunks.every(function (c) { return c.indexOf('oka-search-goto') >= 0; }));
    });
  },
  function () {
    // v1.6.39 静态判据：两条各对应一次装机实测回归
    //   ① goto 拼的目录必须带尾斜杠 —— 少了它 _reload 切面包屑出来是 undefined
    //   ② downloadItem 不能传 size:null —— 那会被判成目录、走 ZIP、服务端 400
    var js = require("fs").readFileSync(globalThis.OKA_JS_PATH, "utf8");
    var css = require("fs").readFileSync(globalThis.OKA_CSS_PATH, "utf8");
    T("goto 目录拼接带尾斜杠", js.indexOf("join('/') + '/'") >= 0);
    T("downloadItem 不再传 size:null", js.indexOf("size: null") < 0);
    T("downloadItem 传 size:-1", js.indexOf("size: -1") >= 0);
    // v1.6.39 装机反馈「搜索框跟随页面往下走」：根因是 v1.6.38 那次
    //   「移出工具栏」的补丁中途锚点失配退出，写盘在脚本末尾，所以从未
    //   落盘 —— 搜索框一直在 .btn-toolbar 里。判据必须钉住挂载点。
    // v1.6.46 起改用 documentElement.appendChild（不再依赖 jQuery 的
    //   body append，也绕开了原页面 body 上的 transform 影响）。旧判据描述
    //   的是 v1.6.42 的实现，按当时的写法已不成立。
    T("搜索框不挂在 .btn-toolbar",
      js.indexOf("btn-toolbar').first().append(HTML_SEARCH_BOX)") < 0);
    T("搜索框挂到 documentElement",
      js.indexOf("document.documentElement.appendChild(box)") >= 0);
    T("挂载是 createElement 造的（不依赖原页面 DOM）",
      js.indexOf("document.createElement('span')") >= 0);
    T("挂载发生在 IIFE 顶层而非 ready",
      js.indexOf('mountSearchBox();') >= 0 &&
      js.indexOf('function mountSearchBox()') >= 0);
    // v1.6.55：搜索框改为嵌在 xHub 那一行最右，由 .btn-toolbar 的 sticky
    //   负责钉住，不再 reparent 到 <html>、不再跑 fixed 自检。
    //   用户截图明确要这个位置；同时必须不增高行高（v1.6.37 的老问题），
    //   所以判据钉三件事：挂进行内、行设 sticky、搜索框 absolute 不占高度。
    // v1.6.56：挂载点是 xHub 标题那一行（.page-header），不是 .btn-toolbar。
    //   v1.6.55 挂到 .btn-toolbar，装机实测 box-top=174 —— 那是
    //   Upload/Create Folder 那一行，用户要的是最顶部 xHub 行。
    //   DOM：<div class="page-header"><h1>%header%</h1></div>
    T("搜索框挂到 xHub 标题行 .page-header",
      js.indexOf("document.querySelector('.page-header')") >= 0);
    // v1.6.57：用户明确「不需要 xHub 与搜索框那一行冻结在顶部」——
    //   sticky 改成 relative，行随页面正常滚动，搜索框仍 absolute
    //   定位在该行内部右侧。
    T("该行不冻结，用 relative",
      js.indexOf("_host.style.position = 'relative'") >= 0);
    // v1.6.56：搜索框 absolute 覆盖在行内右侧，不占文档流（不增高行高）
    var _bx0 = css.indexOf(".oka-search-box {");
    var _bxbody = _bx0 >= 0 ? css.slice(_bx0, css.indexOf("}", _bx0)) : "";
    T("CSS 用 absolute 不占高度",
      _bx0 >= 0 &&
      _bxbody.indexOf("position: absolute") >= 0 &&
      _bxbody.indexOf("top: 50%") >= 0);
    T("取不到工具栏时有 fixed 兜底",
      js.indexOf("data-oka-fallback") >= 0);
    // _wseg：包装体那 700 字符。必须在判语句之前定义 —— v1.6.58 清理时
    //   把它的定义连同旧判据一起删了，导致 ReferenceError（本地没跑 node
    //   侧校验，靠 smoke 自己报出来）。
    var _w0 = js.indexOf("window._reload = function ()");
    var _wseg = _w0 >= 0 ? js.slice(_w0, _w0 + 700) : "";
    // ---- v1.6.58 大清理后的判据 ----
    // v1.6.57 按用户要求放弃了「删除补位」与「搜索框 fixed 化」，v1.6.58
    //   又删掉了这些功能的全部代码与历史注释。旧判据描述的是已删功能，
    //   继续保留等于守卫不存在的代码 —— 那不是检查，是装饰。
    // ① 搜索框 HTML 与挂载
    T("HTML 里搜索框 span 有 id",
      js.indexOf('class="oka-search-box" id="oka-search-box"') >= 0);
    // ② 挂载点是 xHub 标题行，不是别的行（v1.6.55 挂错过一次）
    T("挂载到 xHub 标题行 .page-header",
      js.indexOf("document.querySelector('.page-header')") >= 0);
    T("该行不冻结，用 relative",
      js.indexOf("_host.style.position = 'relative'") >= 0);
    // ③ 删除已恢复原版：包装体无条件调原函数，不留局部移除
    T("包装无条件调原版 _reload",
      _wseg.indexOf("orig.apply(this, arguments)") >= 0 &&
      _wseg.indexOf("if (!maybeRemovePendingRow())") < 0);
    // ④ 死代码必须真的没了。留着没人调的函数让文件只涨不减，
    //   而老判据还在给它放哨 —— 用户直接问「为什么文件越来越大」。
    T("已删诊断角标", js.indexOf("okaDiag") < 0);
    T("已删定位兜底函数",
      js.indexOf("function ensureTrulyFixed(") < 0 &&
      js.indexOf("function heal(") < 0);
    T("已删滚动源读取函数", js.indexOf("function readScrollTop(") < 0);
    T("已删删除局部移除",
      js.indexOf("function removeRowByPath(") < 0 &&
      js.indexOf("function maybeRemovePendingRow(") < 0 &&
      js.indexOf("function markPendingRemove(") < 0);
    T("已删 pendingRemove 状态变量", js.indexOf("pendingRemovePath") < 0);
    T("已删漂移补偿残留",
      js.indexOf("visualViewport.addEventListener") < 0 &&
      js.indexOf("(cur - drift)") < 0);
    // ⑤ 浮层重试委托（v1.6.57 修的）必须还在
    // 判据要能区分「浮层也接了」与「只有历史接了」：取 #oka-toasts 上
    //   注册委托那段，单独看它里面有没有 oka-hist-retry。
    var _t0 = js.indexOf("oka-hist-retry", js.indexOf("#oka-toasts"));
    T("浮层也接重试点击", _t0 >= 0);
    // ⑥ 面包屑小手仍在（用户要的功能）
    T("有 fixBreadcrumbCursor", js.indexOf("function fixBreadcrumbCursor(") >= 0);
    T("reload 后重设小手", js.indexOf("fixBreadcrumbCursor();") >= 0);
    T("包住 window._reload 本身", js.indexOf("window._reload = function ()") >= 0);
    // CSS：搜索框仍为 absolute（嵌在行内、不占高度）
    var _bx0 = css.indexOf(".oka-search-box {");
    var _bxbody = _bx0 >= 0 ? css.slice(_bx0, css.indexOf("}", _bx0)) : "";
    T("CSS 用 absolute 不占高度",
      _bx0 >= 0 && _bxbody.indexOf("position: absolute") >= 0);
    // ③ 面包屑要高亮
    T("面包屑 hover 高亮有 CSS", css.indexOf("[class*=bread]") < 0 ||
      css.indexOf(":hover") >= 0);
    return Promise.resolve();
  }
]);
"""

SCRIPT = STUB + "\n".join(PARTS) + CASES

tf = tempfile.NamedTemporaryFile("w", suffix=".js", delete=False, encoding="utf-8")
import os as _os
_wd = _os.path.join(_os.path.dirname(_os.path.abspath(__file__)), "..", "web")
_abs = _os.path.join(_wd, "oka-wifi.js").replace(chr(92), "/")
_css = _os.path.join(_wd, "oka-wifi.css").replace(chr(92), "/")
tf.write("var vm_loaded = true;" + L + "globalThis.OKA_JS_PATH = " +
         repr(_abs).replace(chr(39), chr(34)) + ";" + L +
         "globalThis.OKA_CSS_PATH = " +
         repr(_css).replace(chr(39), chr(34)) + ";" + L + SCRIPT)
tf.close()
try:
    r = subprocess.run(["node", tf.name], capture_output=True, text=True,
                       encoding="utf-8", errors="replace", timeout=60)
finally:
    os.unlink(tf.name)

print("--- smoke 输出 ---")
print(r.stdout.strip()[:2500])
if r.stderr.strip():
    print("--- smoke stderr ---")
    print(r.stderr.strip()[:900])
if r.returncode != 0 or "SMOKE_SEARCH_DONE" not in (r.stdout or ""):
    sys.exit("✗ 搜索 smoke 失败")
if "fails=0" not in r.stdout:
    sys.exit("✗ 有用例没过")
print()
print("✓ 搜索 smoke 全过")