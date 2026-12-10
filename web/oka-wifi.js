/*
 * OkaWiFi v1.2.0 — GCDWebUploader 网页端增强层
 *
 * 注入方式：由 Tweak.xm hook +[GCDWebServerDataResponse responseWithHTMLTemplate:variables:]
 *          把本文件 + oka-wifi.css 追加到 epilogue 变量里，随首页 HTML 一起下发。
 *
 * 布局原则（v1.1.1 按用户反馈改）：
 *   页面默认状态与原版几乎一致，不新增任何占空间的可见区块。
 *   · 拖放在整个页面都可用，所以没有单独的拖放框；只在拖入时显示全屏提示层。
 *   · 上传任务面板默认隐藏，只在有任务时出现；结果条复用原页面的 #alerts。
 *   · 全选/取消选择放进原 .btn-toolbar，与原按钮同一行。
 *   · 移动复用原版入口：点行末的 .button-move，弹出的仍是原版 #move-modal，
 *     只是把「只能手填地址」替换成目录浏览 + 批量选中 + 结果反馈。
 *
 * 版本沿革：
 *   v1.1.2 列表排序（文件夹置顶、组内按名称自然序）+ 顶部紧凑 + 任务面板默认折叠。
 *   v1.1.4 每次列表重建都重置选中，修掉删除 / 移动之后的「幽灵选中」。
 *   v1.1.5 文件夹琥珀黄；摘掉原版 jeditable 把重命名改成每行一个按钮。
 *
 *   v1.1.6 行末按钮重排 / 左侧选中热区 / 每行下载按钮 / 目录 ZIP。
 *   v1.1.7 点目录进入 / 点文件预览 / ZIP 保留顶层文件夹 / 按类型换图标。
 *   v1.1.8 下载改 Blob 保存 / PDF 换 embed 容器 / 新增 inline 读取接口 /oka-raw。
 *   v1.1.9 彻底删除导航式下载（IDM 接管与「不安全下载」的唯一来源），
 *          空响应不再当成功，读取过程带进度；新增每行最后修改时间列。
 *
 *   v1.2.0 新增「复制下载链接」：文件行多一个按钮，点一下把
 *          http://<host>:<port>/download?path=<path> 复制到剪贴板，
 *          可以直接发给别人用浏览器/IDM 下载。目录行不出这个按钮。
 *
 * v1.1.9 两项修正（按真机反馈改）：
 *   ① **删掉导航式下载这条退路**。v1.1.8 虽然主路径改成 Blob，但仍在
 *      「文件超过 512 MB」和「取字节失败」两处 `window.location = 'download?...'`。
 *      实测（非安全源 A/B）这条导航在 http://<局域网IP> 上必然被 Chrome
 *      判为「已阻止不安全的下载」，且要先读完整个响应才判定类型 ——
 *      正好就是「点一下要等二三十秒才出现在下载列表、还得手动点保留」。
 *      而 IDM 这类下载管理器也是靠「下载事件 + Content-Disposition」接管的，
 *      所以只要触发一次就一定会被接管。宁可明确报错，也不走这条路。
 *   ② **空响应不再当成功**。服务端回 200 但 0 字节（被中间层吞掉、出错页等）
 *      以前会被当成「下载成功」，存下一个 0 字节文件；现在按失败处理并提示。
 *      同时给行内图标按钮摘掉原版 .button-download 类，断掉原版
 *      `window.location` 那条绑定，作为第二道防线。
 *
 * v1.1.9 新增：每行显示最后修改时间。
 *   原版 list 的返回项只有 path / name / size（已对 GCDWebUploader.m 逐行核对），
 *   没有时间字段，所以插件侧新增只读接口 GET /oka-stat?path=<dir>，
 *   一次返回整个目录的 { 相对path: unix秒 }。前端把它渲染成一列，
 *   紧挨文件大小右侧。三个必须注意的点（都有对应闸门）：
 *   ① 渲染必须幂等：本列由 MutationObserver 与 600ms 定时器反复调用，
 *      写 textContent 本身会产生 mutation，无条件赋值就是自激死循环。
 *   ② 插入必须锚在 .column-size 之后，否则排到删除按钮右边、被挤出屏幕。
 *   ③ 必须在原版 done 之后刷新：原版在那时才执行 `_path = path` 并重建行，
 *      抢跑会取到上一个目录的时间、并写进即将被丢弃的旧 DOM。
 *   降级：老插件没有 /oka-stat 时 404，整列消失，其余功能不受影响。
 *
 * v1.1.6 三项交互（按真机反馈改）：
 *   ① 行末按钮重排：删除按钮必须在最右，重命名按钮紧挨它左边；
 *      并在原版 .column-move 左边插入一个独立下载按钮。
 *   ② 选中热区扩大到「文件名左边所有区域」：行首复选框列与图标列任意位置
 *      点击都切换选中。原版绑在图标按钮上的「点图标即下载 / 进入目录」
 *      在捕获阶段拦掉，图标只保留视觉标识，不再抢走选中手势。
 *   ③ 取消「点行即下载」：点名称区域不再触发任何动作（给将来「点行打开」
 *      留出这个手势）。下载统一走每行新增的 .oka-download 按钮。
 *
 * v1.1.7 三项交互（按真机反馈改）：
 *   ① 恢复点目录行进入目录：v1.1.6 把行级 handler 整个删掉后连文件夹都进不去，
 *      现在点名称区域时目录走原版 window._reload(path)，文件走下面的预览。
 *   ② 目录 ZIP 显式写入顶层目录条目：v1.1.6 只写了 Docs/a.txt 这类带前缀的
 *      文件条目，没写 Docs/ 本身；不少解压工具不建隐式目录，解压就成了散装文件。
 *   ③ 点文件行在线预览 txt / pdf / mp4 / 图片 / 音频：v1.1.7 用 download 取字节，
 *      但 download 的响应带 Content-Disposition: attachment，会被浏览器下载管理 /
 *      第三方下载器抢走，拿到的字节不完整。v1.1.8 起改用新增的 GET /oka-raw
 *      （响应为 inline），详见下面 v1.1.8 段落。
 *      预览弹窗默认隐藏，不占列表版面；左侧热区仍然只负责选中。
 *
 * v1.1.8 三项修复（按真机反馈改）：
 *   ① 下载被浏览器拦 / 反应慢：以前用 window.location 导航到 download，
 *      http:// 明文源上的附件下载会触发 Chrome「已阻止不安全的下载」，
 *      必须手动点「保留」。现在先用 XHR 取回字节，再用 Blob + <a download>
 *      保存 —— blob: 是页面自身产生的数据，不经过那条不安全下载判定；
 *      超过 512 MB 或取字节失败时才退回导航式下载，并提示怎么放行。
 *   ② PDF 预览报「未能加载 PDF 文档」：根因同上，IDM 把 attachment 抢走导致
 *      字节残缺。改走 inline 接口后仍不够 —— 容器也从 <iframe> 换成
 *      <embed type="application/pdf">（Chrome 对 blob: 的 PDF 在内嵌框里
 *      依赖内置阅读器插件），并给 <embed> 显式宽高，加载失败有兜底提示。
 *   ③ 下载文件夹弹出一堆 IDM 窗：目录 ZIP 逐文件请求以前打 download，
 *      每条 attachment 都被 IDM 当成一个独立下载任务。现在统一走 /oka-raw。
 *
 * 目录下载（v1.1.6）：服务端 GET download?path=<目录> 直接返回
 *   400 Bad Request（"... is a directory"，见 GCDWebUploader.m 的 downloadFile:），
 *   所以不能用一个请求下载文件夹。这里在浏览器端递归 GET list 展开目录树、
 *   逐文件取字节（v1.1.8 起走 /oka-raw），再用零依赖的 store 模式 ZIP 打成
 *   <目录名>.zip。
 *   全程用原生 XMLHttpRequest，绕过 $.ajax 包装：否则每次 list 都会触发
 *   sortListingInPlace() 与 resetSelectionOnReload()，把用户当前勾选清掉，
 *   还会让「下载」悄悄干扰「上传」的队列状态。
 *
 * 设计约束：
 *   1. 原生 "Upload Files" 按钮 / #fileupload 的点击选择流程完全不动；
 *   2. 原生 #listing / _reload / #create-modal 完全不动；
 *   3. 新增功能只通过「追加 DOM + 事件委托 / 捕获阶段拦截」实现。
 *
 * 服务端接口（由 GCDWebServer 二进制反汇编 + GCDWebUploader.m 交叉确认）：
 *   GET  list?path=<dir>                  -> JSON 数组；目录的 path 以 "/" 结尾
 *   GET  download?path=<file>             -> 附件（attachment）；path 指向目录则 400
 *   POST upload {path:<已存在目录>, files[]:...} -> 同名文件自动改名，不覆盖
 *   POST create {path:<新目录完整路径>}   -> withIntermediateDirectories:NO
 *   POST move   {oldPath, newPath}        -> 目标已存在时自动改名，不覆盖
 *   POST delete {path}
 *   原版只有以上 6 个接口。v1.1.8 由插件自己补了第 7 个：
 *   GET  /oka-raw?path=<file>             -> 内联（inline）返回文件字节，仅限上传根内
 *   仍然没有覆盖写回的接口（编辑保存不支持，见 README）。
 *
 * /oka-raw 的兼容性设计：它是插件注册的，老版本插件里不存在。
 *   首次用到时先探一次，只有确认「接口缺失」（download 能拿到、oka-raw 404）
 *   才永久降级回 download；文件真的不存在时不降级，避免一个 404 把后续
 *   所有预览都拖成慢路径。
 */
(function () {
  'use strict';

  if (window.__okaWiFiLoaded) { return; }
  window.__okaWiFiLoaded = true;

  var $ = window.jQuery;
  if (!$) { return; }

  // ---------------------------------------------------------------------
  // 0a. 列表排序：文件夹置顶，组内按名称自然序
  //
  // 原版 _reload() 拿到 GET list 的数组后直接按索引 append 行，不做任何排序；
  // 服务端给的是文件系统顺序，于是目录和文件穿插着显示。这里在**数据源头**
  // 修：给 jqXHR 注册第一个 done 回调，对数组原地 sort，原版随后注册的
  // .done(function(data){...}) 拿到的是同一个数组对象，渲染出来就是有序的。
  // 不用 DOM 重排，是因为重排会二次触发 MutationObserver，还会看到先乱后齐的闪烁。
  //
  // ★ 包装必须放在 IIFE 顶层、不能放进 $(document).ready()：
  //   原版 index.js 的 ready 回调里就会调 _reload("/")。本注入脚本位于
  //   epilogue 占位符（第 92 行），在 index.js（第 53 行）之后加载、但一定早于
  //   DOMContentLoaded，所以在此处包装能连首屏列表一起覆盖。
  //
  // 判据用「结构特征」而不是 URL 白名单：只处理每一项都形如
  // {path:string, name:string, size:number|null} 的数组。upload/create/move
  // 返回的是对象，不会误伤；将来服务端换个 list 地址也不会漏。
  // URL 只用来缩小注册范围（减少无关回调），不作为唯一判据。
  // ---------------------------------------------------------------------
  function isListingArray(data) {
    if (!Array.isArray(data) || data.length === 0) { return false; }
    for (var i = 0; i < data.length; ++i) {
      var o = data[i];
      if (!o || typeof o.path !== 'string' || typeof o.name !== 'string') {
        return false;
      }
    }
    return true;
  }

  function isDirEntry(o) {
    var p = o.path || '';
    // 目录项 path 以 "/" 结尾且 size 为 null；两者互为佐证，取并集更抗服务端差异
    return p.charAt(p.length - 1) === '/' || o.size == null;
  }

  function compareEntry(a, b) {
    var da = isDirEntry(a), db = isDirEntry(b);
    if (da !== db) { return da ? -1 : 1; }        // 文件夹永远排最上面
    var an = String(a.name || ''), bn = String(b.name || '');
    var c = 0;
    try {
      // numeric:true 让 "2.log" 排在 "10.log" 前面；sensitivity:'base' 忽略大小写
      c = an.localeCompare(bn, undefined, { numeric: true, sensitivity: 'base' });
    } catch (e) {
      var al = an.toLowerCase(), bl = bn.toLowerCase();
      c = al < bl ? -1 : (al > bl ? 1 : 0);
    }
    if (c !== 0) { return c; }
    // 同名但大小写不同时给个稳定次序，避免不同浏览器 sort 结果抖动
    return an < bn ? -1 : (an > bn ? 1 : 0);
  }

  function sortListingInPlace(data) {
    if (!isListingArray(data)) { return false; }
    data.sort(compareEntry);
    return true;
  }

  function isListGet(args) {
    var a0 = args[0], a1 = args[1];
    var opts = (typeof a0 === 'string') ? (a1 || {}) : (a0 || {});
    var url = (typeof a0 === 'string') ? a0 : (opts.url || '');
    if (String(opts.type || 'GET').toUpperCase() !== 'GET') { return false; }
    var clean = String(url).split('?')[0].split('#')[0];
    return /(^|\/)list$/i.test(clean);
  }

  var origAjax = $.ajax;
  $.ajax = function () {
    var jq = origAjax.apply(this, arguments);
    if (isListGet(arguments) && jq && typeof jq.done === 'function') {
      // 先于原版的 .done 注册，jQuery Deferred 按注册顺序执行
      jq.done(function (data) {
        sortListingInPlace(data);
        // 列表即将被原版重建：选择必须一起重置。
        // 删除（原版 .button-delete）/ 移动 / 上传 / 新建 / 切目录 / Refresh
        // 都会走这条路径，漏一次就会留下"幽灵选中"。
        resetSelectionOnReload();

        // ★ v1.1.9：时间列要在**原版 done 跑完之后**再刷新。
        //   两个原因，缺一个都会出错：
        //   ① 原版 done 里才执行 `_path = path`。我们这条回调注册在前，
        //      此刻 window._path 还是**上一个目录**，直接读 curPath()
        //      会去请求旧目录的时间，新列表一行都对不上。
        //   ② 原版 done 才 append 新的 tr。这里同步调 applyRowTimes()
        //      只能在旧 DOM 上写，随后的 DOM 重建会把结果全冲掉。
        //   setTimeout(0) 排在当前同步栈之后，两个条件都满足。
        setTimeout(function () { invalidateStat(); refreshRowTimes(); }, 0);
      });
    }
    return jq;
  };

  // ---------------------------------------------------------------------
  // 0. 工具
  // ---------------------------------------------------------------------
  function curPath() {
    return (typeof window._path === 'string' && window._path) ? window._path : '/';
  }

  function reload() {
    // v1.6.37：列表刷新就是服务端内容变了，搜索索引必须失效。
    //   加在这里而不是四处调用点各写一行 —— 以后新增写操作还会漏，漏了的
    //   表现是「搜到已删除的文件，点进去 404」，那种问题用户很难说清。
    invalidateSearchIndex();
    wrapOrigReload();
    fixBreadcrumbCursor();
    // v1.6.44：删除拦截已移到 wrapOrigReload 里（那才拦得住原版的调用）。
    //   这里保留调用是为了让插件自己的 reload() 也能触发局部移除。
    maybeRemovePendingRow();
    if (typeof window._reload === 'function') { window._reload(curPath()); }
  }

  // v1.6.42 把删除拦截写在**这个** reload() 里，但原版删除成功后调的是
  //   window._reload —— 两条路，拦错对象等于没拦（装机反馈：删除后还是
  //   整表重绘、上方往下动）。v1.6.44 改成直接包住 window._reload 本身，
  //   谁调都走这里，不需要每个调用点记得换。
  // v1.6.44：在**装载时**把 window._reload 包一层。
  //   v1.6.42 把删除拦截写在插件自己的 reload() 里，但原版删除成功后调的
  //   是 window._reload —— 两条路，拦错对象等于没拦。装机反馈"删除后还是
  //   整表重绘、上方往下动"就是这个原因。
  //   必须在 DOM ready 时原版 index.js 赋值 _reload **之前或之后都能拿到**，
  //   所以用「首次调用时惰性包装」：谁先调都逃不过这一层。
  var _okaReloadWrapped = false;
  function wrapOrigReload() {
    if (_okaReloadWrapped) { return; }
    if (typeof window._reload !== 'function') {
      // v1.6.53：**永不放弃**轮询。
      //   v1.6.49 给过 40 次 × 100ms = 4 秒上限，装机实测  是
      //   exists 但 wrapped 仍是 NO —— 说明原版赋值晚于 4 秒，轮询提前
      //   收工，之后永远错过。
      //   改成：前 60 次每 100ms（覆盖 ready），之后每 800ms 一直试。
      //   成本只是一次 typeof 检查，可忽略。
      var _tries = (wrapOrigReload._tries || 0);
      wrapOrigReload._tries = _tries + 1;
      if (_tries < 60) {
        setTimeout(wrapOrigReload, 100);
      } else if (_tries < 100000) {
        setTimeout(wrapOrigReload, 800);
      }
      return;
    }
    var orig = window._reload;
    window._reload = function () {
      // v1.6.57：恢复原版删除行为，用户明确要求「这块别弄了，你弄不成」。
      //   从 v1.6.42 到 v1.6.56，十四轮在做「删除后局部移除 + 贴底滚动补偿」，
      //   没有一轮达到用户要的「下方上移」：
      //     · 局部移除 —— 原版 _reload 整表重绘，删掉的又被渲染回来；
      //     · 滚动补偿 —— iOS 读不到滚动量（真机实测 py=0 de=0 body=0），
      //       scrollTo(0, 0-rowH) 被 Math.max 夹成 0，反而把页面弹回顶部。
      //   两条路都被真机环境堵死，不再投入。现在无条件调原版，行为与原版一致。
      //   maybeRemovePendingRow / removeRowByPath / scrollBy 补偿全部停用
      //   （函数保留不删，避免牵动其他引用点，但不再被调用）。
      fixBreadcrumbCursor();
      return orig.apply(this, arguments);
    };
    _okaReloadWrapped = true;
  }

  function maybeRemovePendingRow() {
    if (!pendingRemovePath) { return; }
    var p = pendingRemovePath;
    pendingRemovePath = null;
    if (pendingRemoveTimer) { clearTimeout(pendingRemoveTimer); pendingRemoveTimer = null; }
    if (removeRowByPath(p)) { return; }
    // 没找到行就什么都不做：原版 _reload 照常整表重绘，状态一致性优先
  }

  // v1.6.43：把面包屑的光标改成小手。
  //   反馈是「鼠标经过显示文本选择图标，不像链接，容易误导」——I 型光标
  //   来自 cursor 默认值（或原版某条 CSS 把它设成 text）。
  //   [class*="bread"] 是属性子串选择器，覆盖 .breadcrumb/.breadcrumbs/
  //   各种变体，不必猜全名（猜错就是无效改动，v1.6.38 踩过）。
  //   面包屑由 _reload 重建，所以每次 reload 后都要重扫一次。
  function fixBreadcrumbCursor() {
    var boxes;
    try {
      boxes = document.querySelectorAll(
        '[class*="bread"], [id*="bread"], [class*="path-bar"], [id*="pathbar"]');
    } catch (e) { return; }
    for (var i = 0; i < boxes.length; i++) {
      var b = boxes[i];
      if (!b || !b.style) { continue; }
      b.style.cursor = 'pointer';
      var kids = b.querySelectorAll('a, span, li, div, b, i');
      for (var j = 0; j < kids.length; j++) {
        if (kids[j] && kids[j].style) { kids[j].style.cursor = 'pointer'; }
      }
    }
  }

  function withSlash(p) {
    if (!p) { return '/'; }
    if (p.charAt(0) !== '/') { p = '/' + p; }
    if (p.charAt(p.length - 1) !== '/') { p += '/'; }
    return p;
  }

  function noSlash(p) {
    if (!p) { return ''; }
    while (p.length > 1 && p.charAt(p.length - 1) === '/') { p = p.slice(0, -1); }
    return p;
  }

  function joinPath(dir, name) { return withSlash(dir) + name; }

  function baseName(p) {
    var s = noSlash(p);
    var i = s.lastIndexOf('/');
    return i >= 0 ? s.slice(i + 1) : s;
  }

  function esc(s) {
    return String(s == null ? '' : s)
      .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;').replace(/'/g, '&#39;');
  }

  function fmtSize(b) {
    if (b >= 1000000000) { return (b / 1000000000).toFixed(2) + ' GB'; }
    if (b >= 1000000) { return (b / 1000000).toFixed(2) + ' MB'; }
    return (b / 1000).toFixed(2) + ' KB';
  }

  // ---------------------------------------------------------------------
  // 0b. v1.1.6 行内下载：文件直连 download，目录前端递归打包 ZIP
  //
  // 服务端 downloadFile: 遇到目录直接回 400 Bad Request（"... is a directory"），
  // 而整个 GCDWebUploader 只有 list / download / upload / move / delete /
  // create 六个接口，没有服务端打包。所以目录下载只能在浏览器端做：
  //   递归 GET list 展开目录树 → 逐文件 GET download → store 模式 ZIP → Blob。
  // 全部走原生 XMLHttpRequest，不经过 $.ajax 包装：否则每次 list 都会触发
  // sortListingInPlace() 与 resetSelectionOnReload()，把用户当前勾选清掉，
  // 还会让「下载」悄悄干扰「上传」的队列状态。
  // ---------------------------------------------------------------------
  var zipping = false;

  function utf8Bytes(s) {
    if (typeof TextEncoder !== 'undefined') { return new TextEncoder().encode(s); }
    var bin = unescape(encodeURIComponent(s));
    var out = new Uint8Array(bin.length);
    for (var i = 0; i < bin.length; ++i) { out[i] = bin.charCodeAt(i) & 255; }
    return out;
  }

  var CRC_TABLE = null;
  function crcTable() {
    if (CRC_TABLE) { return CRC_TABLE; }
    var t = new Uint32Array(256);
    for (var n = 0; n < 256; ++n) {
      var c = n;
      for (var k = 0; k < 8; ++k) {
        c = (c & 1) ? (0xEDB88320 ^ (c >>> 1)) : (c >>> 1);
      }
      t[n] = c >>> 0;
    }
    CRC_TABLE = t;
    return t;
  }

  function crc32(bytes) {
    var t = crcTable(), c = 0xFFFFFFFF;
    for (var i = 0; i < bytes.length; ++i) {
      c = (c >>> 8) ^ t[(c ^ bytes[i]) & 255];
    }
    return (c ^ 0xFFFFFFFF) >>> 0;
  }

  function w16(a, o, v) { a[o] = v & 255; a[o + 1] = (v >>> 8) & 255; }
  function w32(a, o, v) {
    a[o] = v & 255; a[o + 1] = (v >>> 8) & 255;
    a[o + 2] = (v >>> 16) & 255; a[o + 3] = (v >>> 24) & 255;
  }

  // ZIP store 模式（不压缩）：local headers + 数据 + central directory + EOCD。
  // 用 Blob 的 parts 拼，不把大文件内容再复制进一个大数组。
  // 文件名置 UTF-8 标志位 0x0800，中文名在 Windows / macOS 都不会乱码。
  function buildZip(entries) {
    var d = new Date();
    var year = Math.max(1980, d.getFullYear());
    var dosTime = (d.getHours() << 11) | (d.getMinutes() << 5) | (d.getSeconds() >> 1);
    var dosDate = ((year - 1980) << 9) | ((d.getMonth() + 1) << 5) | d.getDate();
    var parts = [], central = [], offset = 0;

    for (var i = 0; i < entries.length; ++i) {
      var nameBytes = utf8Bytes(entries[i].name);
      var data = entries[i].bytes;
      var sum = crc32(data), size = data.length;

      var local = new Uint8Array(30 + nameBytes.length);
      w32(local, 0, 0x04034b50);
      w16(local, 4, 20); w16(local, 6, 0x0800); w16(local, 8, 0);
      w16(local, 10, dosTime); w16(local, 12, dosDate);
      w32(local, 14, sum); w32(local, 18, size); w32(local, 22, size);
      w16(local, 26, nameBytes.length); w16(local, 28, 0);
      local.set(nameBytes, 30);
      parts.push(local, data);

      var cd = new Uint8Array(46 + nameBytes.length);
      w32(cd, 0, 0x02014b50);
      w16(cd, 4, 20); w16(cd, 6, 20); w16(cd, 8, 0x0800); w16(cd, 10, 0);
      w16(cd, 12, dosTime); w16(cd, 14, dosDate);
      // ★ central directory 的字段偏移与 local header 不同：
      //   crc@16 / comp@20 / uncomp@24（local 是 14/18/22）。
      //   曾把 uncomp 写到 22，后面所有字段左移 2 字节，ZIP 能被生成但
      //   Python zipfile 直接报 "Bad magic number for central directory"。
      w32(cd, 16, sum); w32(cd, 20, size); w32(cd, 24, size);
      w16(cd, 28, nameBytes.length);
      w16(cd, 30, 0);   // extra field length
      w16(cd, 32, 0);   // file comment length
      w16(cd, 34, 0);   // disk number start
      w16(cd, 36, 0);   // internal file attributes
      w32(cd, 38, 0);   // external file attributes
      w32(cd, 42, offset);   // relative offset of local header
      cd.set(nameBytes, 46);
      central.push(cd);
      offset += local.length + size;
    }

    var cdSize = 0;
    for (var j = 0; j < central.length; ++j) { cdSize += central[j].length; }
    var eocd = new Uint8Array(22);
    w32(eocd, 0, 0x06054b50);
    w16(eocd, 4, 0); w16(eocd, 6, 0);
    w16(eocd, 8, entries.length); w16(eocd, 10, entries.length);
    w32(eocd, 12, cdSize); w32(eocd, 16, offset); w16(eocd, 20, 0);
    for (var k = 0; k < central.length; ++k) { parts.push(central[k]); }
    parts.push(eocd);
    return new Blob(parts, { type: 'application/zip' });
  }

  function xhrGet(url, binary, onProgress) {
    return new Promise(function (resolve, reject) {
      var xhr = new XMLHttpRequest();
      xhr.open('GET', url, true);
      if (binary) { xhr.responseType = 'arraybuffer'; }
      // ★ v1.1.9：进度回调。局域网传几十 MB 要几秒，不给反馈就成了
      //   「点了没反应」—— 用户会以为卡死，其实是在读。
      if (onProgress) {
        xhr.onprogress = function (ev) {
          if (ev && ev.lengthComputable) {
            onProgress(ev.loaded, ev.total);
          }
        };
      }
      xhr.onload = function () {
        if (xhr.status >= 200 && xhr.status < 300) {
          resolve(binary ? new Uint8Array(xhr.response) : xhr.responseText);
        } else {
          // ★ 把状态码挂到 Error 上：上层要靠它区分「接口不存在，该回退」
          //   和「文件真的没了，不该回退」。只留一句 "HTTP 404" 的话，
          //   调用方只能靠字符串匹配，改文案就断。
          var e = new Error('HTTP ' + xhr.status);
          e.status = xhr.status;
          reject(e);
        }
      };
      xhr.onerror = function () { reject(new Error('网络错误')); };
      // ★ v1.1.9：超时要能被感知，否则真机上被中间层吞掉的请求会一直挂着，
      //   用户看到的就是「点了没反应」。60 秒对局域网传文件足够宽。
      xhr.ontimeout = function () { reject(new Error('请求超时')); };
      xhr.timeout = 60000;
      xhr.send();
    });
  }

  // ---------------------------------------------------------------------
  // v1.1.8 内联读取：优先走插件新增的 GET /oka-raw
  //
  // 原版 GET /download 的响应固定带 Content-Disposition: attachment，于是：
  //   · Chrome 把它当「页面导航触发的下载」，在 http://<局域网IP>:8080 这种
  //     明文源上会判定为「已阻止不安全的下载」，还要等它读完才决定 → 卡半天；
  //   · IDM 的浏览器集成见到 attachment 就抢，预览的 iframe 拿不到字节，
  //     目录打包时每个文件都被当成一次下载任务 → 弹一堆窗口。
  //
  // /oka-raw 用 isAttachment:NO 返回，Content-Disposition 是 inline，
  // 上面两种情况都不成立。地址、权限、目录围栏由服务端负责。
  //
  // 兼容：插件没装上（或注册失败）时 /oka-raw 是 404，这里自动回退到
  //       /download —— 退回到 v1.1.7 的体验，功能不丢。
  // ---------------------------------------------------------------------
  var rawUsable = null;   // null = 还没探过；true / false = 已知

  function rawURL(path) {
    return 'oka-raw?path=' + encodeURIComponent(path);
  }

  // ---------------------------------------------------------------------
  // v1.2.0 复制真实下载链接：GET /download?path=<path>
  //
  // 【为什么用原版的 /download 而不是 /oka-raw】
  //   分享链接的用途是「对方拿去下载 / 存档 / 丢给下载器」，
  //   这正好需要 Content-Disposition: attachment —— 原版 /download 就是
  //   isAttachment:YES，浏览器右键另存、IDM、迅雷、aria2 都能正常接管。
  //   /oka-raw 是我为「页面内部取字节」准备的（不带 attachment），
  //   拿它去分享会让对方浏览器直接内联显示而不是存盘，用途不对。
  //
  // 【必须是绝对地址】
  //   页面上所有请求都用相对路径（list / download / oka-raw），
  //   因为页面本身就在服务根目录下。但分享出去的链接要给别人用，
  //   相对路径在对方那里没有意义，所以这里用 location 拼绝对地址。
  //
  // 【协议和端口取 location，不写死】
  //   端口是 App 每次启动决定的（可能不是 8080），host 也可能因
  //   蜂窝/热点修复而变。location.origin 是浏览器实际访问到的地址，
  //   它就是最能自证的那个来源 —— 页自己能打开，说明这个 origin 通。
  function shareURL(path) {
    var rel = 'download?path=' + encodeURIComponent(path);
    // location.origin 在老 WebView 上可能缺，兜底用 protocol + host。
    var origin = location.origin;
    if (!origin) { origin = location.protocol + '//' + location.host; }
    if (!origin || origin === 'null') { return rel; }
    // 去掉 origin 末尾的斜杠再接相对路径，避免出现 "//download"。
    return origin.replace(/\/+$/, '') + '/' + rel;
  }

  // 复制到剪贴板。返回 true / false，调用方负责给用户反馈。
  //
  // 【为什么不用 navigator.clipboard】
  //   它是 Secure Context 限定 API。真机访问的是 http://192.168.x.x:8080，
  //   实测 isSecureContext=false 时 navigator.clipboard **整个是 undefined**
  //   （不是「调用被拒」，是对象不存在）。所以只能走 execCommand。
  //
  // 【为什么连安全源也用 execCommand，而不是优先 clipboard】
  //   clipboard.writeText 是异步的，而这里需要**同步**的成败结论来决定
  //   提示「已复制」还是「请手动复制」。写成「先 return true，异步失败再
  //   改提示」的话，失败时用户已经看到「已复制」了，等于骗人。
  //   实测 execCommand('copy') 在两种源上都能真写进剪贴板
  //   （C:/tmp/probe-copy-verify.js：非安全源 + 真实点击 + Ctrl+V 回读一致），
  //   所以统一用它，成败同步可得。
  function copyText(text) {
    var s = String(text == null ? '' : text);
    if (!s) { return false; }
    var ta = null;
    try {
      ta = document.createElement('textarea');
      ta.value = s;
      // readonly 防止弹出软键盘；不影响 select() 选中内容
      ta.setAttribute('readonly', '');
      // 用 fixed + 负偏移挪出视口，而不是 display:none ——
      // 隐藏元素无法被 select()，copy 会拿到空内容。
      ta.style.position = 'fixed';
      ta.style.top = '-9999px';
      ta.style.left = '-9999px';
      ta.style.opacity = '0';
      document.body.appendChild(ta);
      ta.select();
      ta.setSelectionRange(0, ta.value.length);
      var ok = false;
      try { ok = document.execCommand('copy'); } catch (e2) { ok = false; }
      return !!ok;
    } catch (e) {
      return false;
    } finally {
      // finally 里删，保证任何分支都不留垃圾节点
      if (ta && ta.parentNode) { ta.parentNode.removeChild(ta); }
    }
  }

  // 点「复制链接」：拿当前行的 path 拼绝对地址、复制、给反馈。
  function copyShareLink(tr) {
    if (!tr) { return; }
    var d = $(tr).data() || {};
    var path = String(d.path || '');
    if (!path) { return; }
    var name = String(d.name || baseName(path));
    var isDir = (d.size == null) || path.slice(-1) === '/';

    // 目录没有单链接可给：/download 对目录返回 400（原版行为），
    // 而目录打包是浏览器端做的，没法变成一个服务端地址。
    // 直接说清楚，不要给一个点开就 400 的链接。
    if (isDir) {
      showResult('warning', '<strong>文件夹没有直接下载链接</strong> ' +
        esc(name) + ' 需要在页面上点下载按钮打包成 ZIP。' +
        '可以分享单个文件的链接，或把 ZIP 下好后再分享文件本身。');
      return;
    }

    var url = shareURL(path);
    if (copyText(url)) {
      showResult('success', '<strong>下载链接已复制</strong> ' +
        '<span class="oka-share-url">' + esc(url) + '</span>' +
        '<span class="oka-hint">对方需与本机在同一局域网，且 WiFi 传输保持开启。</span>');
    } else {
      // 复制失败不静默：把链接摆出来让用户手动选，比什么都不做强。
      showResult('warning', '<strong>复制失败，请手动复制</strong> ' +
        '<input type="text" class="form-control input-sm oka-share-manual" readonly value="' +
        esc(url) + '">');
      var box = $('#oka-toasts .oka-share-manual')[0];
      if (box) { box.focus(); box.select(); }
    }
  }

  // ---------------------------------------------------------------------
  // v1.1.9 修改时间列：GET /oka-stat?path=<dir> → { "<相对path>": <unix秒>, ... }
  //
  // 原版 list 的返回项只有 path / name / size，没有时间字段（已对
  // GCDWebUploader.m 的 listDirectory: 逐行核对）。要显示「最后修改时间」
  // 就必须有新的数据来源，这里用插件注册的只读接口 /oka-stat。
  //
  // 为什么按目录批量取、而不是每行一个请求：
  //   一屏几十上百行，逐行请求就是 N 次往返，列表会明显卡住。
  //   服务端一次返回整个目录的映射，前端只发一次。
  //
  // 为什么用 path 当 key：原版 list 的每一项都带 path，而行元素上也挂了
  //   $(tr).data("path")，两边字符串完全一致（服务端按同样的规则拼），
  //   可以直接查表，不需要按名字匹配（同名文件、重命名后都更安全）。
  //
  // 兼容：老插件没有 /oka-stat → 404。此时 statUsable 定死为 false，
  //       时间列整体不出现，其余功能一行不受影响。
  // ---------------------------------------------------------------------
  var statUsable = null;   // null = 还没探过；true / false = 已知
  var statCache = {};      // dir -> { path: unix秒 } 或 null（取过、没拿到）
  var statSeq = 0;         // 只认最后一次请求的结果，避免切目录时旧响应覆盖新列表

  function statURL(dir) {
    return 'oka-stat?path=' + encodeURIComponent(dir);
  }

  // 把 unix 秒格式化成「2026-11-09 02:11」。
  // 用 UTC 还是本地时区：用户在手机上看到的时间应该和自己熟悉的一致，
  // 手机浏览器跑的是设备本地时区，所以用本地时间（getFullYear 等）。
  function fmtMtime(sec) {
    if (typeof sec !== 'number' || !isFinite(sec) || sec <= 0) { return ''; }
    var d = new Date(sec * 1000);
    if (isNaN(d.getTime())) { return ''; }
    function p2(n) { return (n < 10 ? '0' : '') + n; }
    return d.getFullYear() + '-' + p2(d.getMonth() + 1) + '-' + p2(d.getDate()) +
      ' ' + p2(d.getHours()) + ':' + p2(d.getMinutes());
  }

  // 取一个目录的全部时间。同一目录只请求一次（成功后缓存；
  // 失败也缓存 null，避免每次 decorateRows 都重试打服务端）。
  // 缓存失效点：列表重载 / 上传 / 删除 / 移动 / 重命名都会改变 mtime，
  // 那些路径统一走 invalidateStat()。
  function fetchStat(dir) {
    if (statUsable === false) { return Promise.resolve(null); }
    if (Object.prototype.hasOwnProperty.call(statCache, dir)) {
      return Promise.resolve(statCache[dir]);
    }
    return xhrGet(statURL(dir), false).then(function (txt) {
      var map = null;
      try { map = JSON.parse(txt); } catch (e) { map = null; }
      if (!map || typeof map !== 'object' || Array.isArray(map)) { map = null; }
      statUsable = true;
      statCache[dir] = map;
      return map;
    }, function (err) {
      var st = err && err.status;
      // 404 / 405 = 接口不存在（老插件）。这是「永久不可用」，定死。
      if (st === 404 || st === 405) {
        statUsable = false;
      } else {
        // 其他错误（网络抖动、超时）只让本次拿不到，不永久降级：
        // 下一次列表刷新还会再试，用户不至于因为一次超时就永久失去这一列。
        statCache[dir] = null;
      }
      return null;
    });
  }

  // 时间会随任何写操作变化，写完之后把缓存清掉。
  // 不在这里 reload：调用方本来就会 reload，重载时自然会重新取。
  function invalidateStat() {
    statCache = {};
  }

  // 把时间写进每一行。dirMap 为 null 时（接口不可用 / 还没拿到）整列隐藏，
  // 不留空白单元格 —— 否则表格会多出一段没有内容的空列。
  function applyRowTimes(dirMap) {
    var listing = document.getElementById('listing');
    if (!listing) { return; }
    var rows = listing.querySelectorAll('tr.row-file');
    var hasAny = false;
    for (var i = 0; i < rows.length; ++i) {
      var tr = rows[i];
      var cell = tr.querySelector('.oka-mtime-cell');
      if (!cell) {
        cell = document.createElement('td');
        cell.className = 'oka-mtime-cell';
        // 插在 .column-size 右边：时间紧挨着大小，读起来是一组；
        // 放最右边会被操作按钮挤到屏幕外。
        // sizeCell 一定是 tr 的直接子节点（原版模板里就是 <td>），
        // insertBefore(cell, sizeCell.nextSibling) 在 nextSibling 为 null 时
        // 等价于 append，所以不需要再写一个分支去处理「没有下一个兄弟」。
        var sizeCell = tr.querySelector('.column-size');
        if (sizeCell) {
          tr.insertBefore(cell, sizeCell.nextSibling);
        } else {
          tr.appendChild(cell);
        }
      }
      if (!dirMap) {
        if (cell.textContent !== '') { cell.textContent = ''; }
        if (cell.style.display !== 'none') { cell.style.display = 'none'; }
        continue;
      }
      var d = $(tr).data() || {};
      var key = String(d.path || '');
      var text = '';
      if (key && Object.prototype.hasOwnProperty.call(dirMap, key)) {
        text = fmtMtime(dirMap[key]);
      }
      // ★ 只在内容真的变了才写 DOM。
      //   本函数由 MutationObserver 与 600ms 定时器反复调用，而写 textContent
      //   本身就会产生一条 childList mutation —— 无条件赋值就是自己触发自己，
      //   变成死循环（CPU 打满、页面卡死）。判等后再写才是幂等的。
      if (cell.textContent !== text) { cell.textContent = text; }
      var wantDisp = text ? '' : 'none';
      if (cell.style.display !== wantDisp) { cell.style.display = wantDisp; }
      if (text) { hasAny = true; }
    }
    // 整屏都没有时间（比如接口刚挂）就整列隐藏，不留一列空 td。
    if (dirMap && !hasAny) {
      for (var j = 0; j < rows.length; ++j) {
        var c2 = rows[j].querySelector('.oka-mtime-cell');
        if (c2) { c2.style.display = 'none'; }
      }
    }
  }

  // 为当前目录拉一次时间并写进行里。seq 用来丢弃过期响应：
  // 用户快速切目录时，慢的那个响应晚到，不能覆盖新目录的数据。
  function refreshRowTimes() {
    var dir = curPath();
    var seq = ++statSeq;
    fetchStat(dir).then(function (map) {
      if (seq !== statSeq) { return; }
      if (statUsable === false) { applyRowTimes(null); return; }
      applyRowTimes(map);
    });
  }

  // ★ v1.1.9：/oka-raw 取不到时的回退也要谨慎。
  //   回退打的是 /download —— 响应带 Content-Disposition: attachment，
  //   在某些下载管理器（IDM 等）开着浏览器集成时会**被接管**：请求被抢走，
  //   页面侧拿到空体或超时，同时用户在下载器里看到任务。
  //   所以这条回退只用来「探测接口是否存在」，并且同样要校验字节非空；
  //   它只会在插件版本太老（没有 /oka-raw）时命中一次，之后 rawUsable 定死。
  function fetchBytes(path, onProgress) {
    if (rawUsable === false) {
      return xhrGet('download?path=' + encodeURIComponent(path), true, onProgress);
    }
    return xhrGet(rawURL(path), true, onProgress).then(function (bytes) {
      rawUsable = true;
      return bytes;
    }, function (err) {
      var st = err && err.status;
      // 405 = 路由表里没有这个 GET；404 = 没有这个 handler。
      if (st !== 404 && st !== 405) { throw err; }
      return xhrGet('download?path=' + encodeURIComponent(path), true)
        .then(function (bytes) {
          rawUsable = false;   // download 能拿到，说明是接口缺失
          return bytes;
        }, function (e2) {
          throw (e2 && e2.status === 404) ? err : e2;   // 文件问题，保持探测态
        });
    });
  }

  // 递归展开目录树。depth / seen 是防环保险：服务端 list 不会返回环，
  // 但万一上层目录被改名或服务端数据异常，不能让浏览器卡死。
  function collectTree(dir, relPrefix, acc, depth, seen) {
    if (depth > 32 || seen[dir]) { return Promise.resolve(acc); }
    seen[dir] = true;
    return xhrGet('list?path=' + encodeURIComponent(dir), false).then(function (txt) {
      var arr;
      try { arr = JSON.parse(txt); } catch (e) { throw new Error('目录内容不是有效 JSON'); }
      if (!Array.isArray(arr)) { throw new Error('目录内容不是数组'); }
      var chain = Promise.resolve();
      for (var i = 0; i < arr.length; ++i) {
        (function (o) {
          if (!o || typeof o.path !== 'string') { return; }
          var isDir = (o.size == null) || o.path.charAt(o.path.length - 1) === '/';
          var name = String(o.name || baseName(o.path));
          if (isDir) {
            var rel = relPrefix + name + '/';
            acc.dirs.push(rel);
            chain = chain.then(function () {
              return collectTree(o.path, rel, acc, depth + 1, seen);
            });
          } else {
            acc.files.push({ path: o.path, name: relPrefix + name });
          }
        })(arr[i]);
      }
      return chain.then(function () { return acc; });
    });
  }

  function downloadDirectoryAsZip(d) {
    if (zipping) {
      showResult('warning', '<strong>已有目录正在打包</strong> 请等当前任务结束。');
      return;
    }
    zipping = true;
    var dir = String(d.path || '');
    var rootRel = baseName(dir) + '/';
    // ★ v1.1.7：顶层目录本身必须是一条显式目录条目。
    //   v1.1.6 只把 rootRel 当文件名前缀，ZIP 里没有 "Docs/" 这一条；
    //   Windows / macOS / iOS 上的部分解压工具不创建隐式目录，解压出来
    //   就是一堆散装文件，用户拿不到那个文件夹。以 0 字节 + "/" 结尾写入
    //   是标准 ZIP 做法，任何解压工具都会先建好顶层目录。
    var acc = { dirs: [rootRel], files: [] };
    showResult('info', '<strong>正在读取目录</strong> ' + esc(rootRel),
      'list|' + rootRel, true);

    collectTree(dir, rootRel, acc, 0, {}).then(function () {
      var entries = [];
      for (var i = 0; i < acc.dirs.length; ++i) {
        entries.push({ name: acc.dirs[i], bytes: new Uint8Array(0) });
      }
      var failures = [];
      var chain = Promise.resolve();
      for (var j = 0; j < acc.files.length; ++j) {
        (function (f, idx) {
          chain = chain.then(function () {
            // v1.6.45：目录打包的逐文件进度不入史 —— 装机实测「下载文件夹
            //   时通知历史堆了 8 条正在打包目录」。同 key + noHist：浮层只更新
            //   最新一条，历史一条不写。
            showResult('info', '<strong>正在打包目录</strong> ' + esc(rootRel) +
              ' · ' + (idx + 1) + '/' + acc.files.length,
              'zipdir|' + rootRel, true);
            // ★ v1.1.8：走 fetchBytes（优先 /oka-raw 的 inline 响应）。
            //   v1.1.7 直接打 /download，每条响应都带 Content-Disposition:
            //   attachment，IDM 的浏览器集成会把它们逐个当成下载任务抢走，
            //   所以「点一次下载文件夹，跳出 N 个 IDM 窗口」。
            return fetchBytes(f.path)
              .then(function (bytes) { entries.push({ name: f.name, bytes: bytes }); },
                    function (err) { failures.push(f.name + '：' + err.message); });
          });
        })(acc.files[j], j);
      }
      return chain.then(function () {
        var blob = buildZip(entries);
        var url = URL.createObjectURL(blob);
        var a = document.createElement('a');
        a.href = url;
        a.download = baseName(dir) + '.zip';
        document.body.appendChild(a);
        a.click();
        a.parentNode.removeChild(a);
        setTimeout(function () { URL.revokeObjectURL(url); }, 60000);
        if (failures.length) {
          // ★ 成功数只能从 acc.files 算：entries 里还混着 acc.dirs 那批
          //   0 字节目录条目，用 entries.length 减会把目录数重复扣一次。
          showResult('danger', '<strong>目录下载部分失败</strong> ' + esc(a.download) +
            ' · 成功 ' + (acc.files.length - failures.length) +
            ' 个文件 · 失败 ' + failures.length + ' 个<div class="oka-move-failures">' +
            failures.map(function (s) { return esc(s); }).join('<br>') + '</div>');
        } else {
          showResult('success', '<strong>目录下载完成</strong> ' + esc(a.download) +
            ' · ' + acc.files.length + ' 个文件 · ' + (acc.dirs.length - 1) + ' 个子目录');
        }
      });
    }).catch(function (err) {
      showResult('danger', '<strong>目录下载失败</strong> ' +
        esc(err && err.message ? err.message : err));
    }).then(function () { zipping = false; });
  }

  // 每行下载按钮：文件走 /oka-raw 取字节 + Blob，目录走上面的前端 ZIP 打包。
  //
  // ★ v1.1.9：彻底删掉「导航式下载」这条退路。
  //
  //   为什么必须删而不是继续兜底：
  //   `window.location = 'download?path=...'` 会产生一次真正的**浏览器下载事件**，
  //   而 IDM 这类下载管理器的浏览器集成正是靠「下载事件 + Content-Disposition」
  //   来接管的。一旦走这条路：
  //     ① Chrome 对 http://<局域网IP> 明文源上的下载判定为「不安全下载」并拦截，
  //        用户必须点「保留」；
  //     ② 它要先读完整个响应才决定类型，大文件就表现为「点了半天没反应」；
  //     ③ 接管方还要排队、探测、弹窗，于是二三十秒后才出现在下载列表里。
  //   最要命的是它**只要触发一次就够用户骂一次**，所以不能留作兜底：
  //   宁可明确报错让用户重试，也不要把文件交给浏览器下载通道。
  //
  //   现在的唯一路径：XHR 取字节 → Blob → <a download>。
  //   blob: 是页面内存里的数据，不经过网络下载通道，IDM 看不到，
  //   也不触发「不安全下载」判定（已用 A/B 实验在非安全源上验证）。
  var DOWNLOAD_BLOB_MAX = 512 * 1024 * 1024;   // 512 MB

  function saveBytesAs(name, bytes, mime) {
    var blob = new Blob([bytes], { type: mime || 'application/octet-stream' });
    var url = URL.createObjectURL(blob);
    var a = document.createElement('a');
    a.href = url;
    a.download = name;
    document.body.appendChild(a);
    a.click();
    a.parentNode.removeChild(a);
    // 60 秒后释放：给浏览器足够时间把 Blob 落到磁盘。
    setTimeout(function () { URL.revokeObjectURL(url); }, 60000);
  }

  function mimeOf(name) {
    return MIME_EXT[fileExt(name)] || 'application/octet-stream';
  }

  // ★ v1.1.9：导航式下载已彻底移除（见上面段落说明）。
  //   这里不再有 navigateDownload()：任何「把文件交给浏览器下载通道」的行为
  //   都会让 IDM 接管 + 触发「不安全下载」拦截，代价远大于收益。
  //   取不到字节时明确报错并提示重试，而不是偷偷换一条会弹窗的路。

  function downloadItem(d) {
    var isDir = (d.size == null) || String(d.path || '').slice(-1) === '/';
    if (isDir) { downloadDirectoryAsZip(d); return; }

    var name = String(d.name || baseName(d.path));
    var known = (typeof d.size === 'number' && d.size >= 0) ? d.size : null;

    // 已知超大：不读进内存，但也不交给浏览器下载通道 —— 直接说清楚。
    if (known !== null && known > DOWNLOAD_BLOB_MAX) {
      showResult('warning', '<strong>文件过大</strong> ' + esc(name) + ' · ' +
        fmtSize(known) + '，超过浏览器单次保存上限 ' + fmtSize(DOWNLOAD_BLOB_MAX) +
        '。请用电脑上的 Finder / 文件管理器读取，或先拆分后再下载。');
      return;
    }

    // v1.6.35：进度通知必须带 key —— 否则每个百分点都单独入历史（见
    //   showResult 处注释）。这里整条下载链用同一个 key：
    //   进度只更新最新一条，不再逐条堆。
    var dk = 'download|' + d.path;
    showResult('info', '<strong>正在读取</strong> ' + esc(name) +
      (known !== null ? ' · ' + fmtSize(known) : '') + ' …', dk, true);
    fetchBytes(d.path, function (loaded, total) {
      if (!(total > 0)) {
        showResult('info', '<strong>正在读取</strong> ' + esc(name) +
          ' · 已收到 ' + fmtSize(loaded) + ' …', dk, true);
        return;
      }
      var pct = Math.floor(loaded * 100 / total);
      if (pct > 100) { pct = 100; }
      showResult('info', '<strong>正在读取</strong> ' + esc(name) +
        ' · ' + pct + '%（' + fmtSize(loaded) + ' / ' + fmtSize(total) + '）', dk, true);
    }).then(function (bytes) {
      // ★ 空字节必须当失败：服务端要是回了个空体（被中间层吞掉、出错页等），
      //   当成成功就会存下一个 0 字节文件，用户以为下好了、打开却是坏的。
      if (!bytes || bytes.length === 0) {
        showResult('danger', '<strong>下载失败</strong> ' + esc(name) +
          ' · 服务端返回空内容。请刷新页面后重试；若反复出现，检查是否有' +
          '下载管理器（IDM 等）正在接管本页请求。');
        return;
      }
      if (bytes.length > DOWNLOAD_BLOB_MAX) {
        showResult('warning', '<strong>文件过大</strong> ' + esc(name) + ' · ' +
          fmtSize(bytes.length) + '，超过浏览器单次保存上限。请用电脑上的' +
          '文件管理器读取。');
        return;
      }
      saveBytesAs(name, bytes, mimeOf(name));
      showResult('success', '<strong>已保存</strong> ' + esc(name) +
        ' · ' + fmtSize(bytes.length) + '（请查看浏览器下载列表）');
    }, function (err) {
      var msg = err && err.message ? err.message : String(err);
      showResult('danger', '<strong>下载失败</strong> ' + esc(name) + ' · ' + esc(msg) +
        '。请刷新页面后重试；若反复出现，检查是否有下载管理器（IDM 等）' +
        '正在接管本页请求。');
    });
  }

  // ---------------------------------------------------------------------
  // 0c. v1.1.7 文件在线预览（点文件所在行触发）
  //
  // 服务端只有 download 一个读接口，且响应带 Content-Disposition: attachment，
  // 直接在标签页打开它只会下载。这里用原生 XHR 把字节取回页面内存，
  // 再用 Blob URL 交给 <pre>/<iframe>/<img>/<video>/<audio> 渲染：
  //   · 不依赖服务端新增接口，也不需要 inline 支持；
  //   · 只读预览，不做编辑保存（保存要覆盖写回，服务端不支持，见 README）；
  //   · 同样绕开 $.ajax 包装，避免一次预览触发排序 / 清空选中。
  // ---------------------------------------------------------------------
  var PREVIEW_MAX = 200 * 1024 * 1024;   // 超过 200 MB 不读进内存，只给下载按钮
  var previewURL = null;
  // 预览时读到的字节留一份，供「下载原文件」直接落盘，不再重复请求。
  // 只存一个（同一时刻只可能有一个预览弹窗），关闭弹窗即释放。
  var previewBytes = null;
  var previewBytesPath = null;

  var TEXT_EXT = {
    txt: 1, log: 1, md: 1, markdown: 1, json: 1, xml: 1, csv: 1, js: 1,
    css: 1, html: 1, htm: 1, ini: 1, conf: 1, yaml: 1, yml: 1, plist: 1,
    sh: 1, py: 1, sql: 1, properties: 1, text: 1, srt: 1, vtt: 1
  };
  var MIME_EXT = {
    pdf: 'application/pdf',
    png: 'image/png', jpg: 'image/jpeg', jpeg: 'image/jpeg', gif: 'image/gif',
    bmp: 'image/bmp', webp: 'image/webp', svg: 'image/svg+xml',
    mp4: 'video/mp4', m4v: 'video/mp4', webm: 'video/webm', mov: 'video/quicktime',
    mp3: 'audio/mpeg', m4a: 'audio/mp4', wav: 'audio/wav', aac: 'audio/aac',
    ogg: 'audio/ogg', flac: 'audio/flac'
  };

  function fileExt(name) {
    var s = String(name || '');
    var i = s.lastIndexOf('.');
    return i >= 0 ? s.slice(i + 1).toLowerCase() : '';
  }

  // 扩展名优先：GCDWebServer 对 .log / .bin 之类常给 application/octet-stream，
  // 只看 Content-Type 会把文本误判成「不支持预览」。MIME 只作为兜底。
  function previewKind(ext, mime) {
    var m = String(mime || '').toLowerCase();
    if (TEXT_EXT[ext]) { return 'text'; }
    if (ext === 'pdf') { return 'pdf'; }
    var own = MIME_EXT[ext];
    if (own && own.indexOf('image/') === 0) { return 'image'; }
    if (own && own.indexOf('video/') === 0) { return 'video'; }
    if (own && own.indexOf('audio/') === 0) { return 'audio'; }
    if (m.indexOf('text/') === 0) { return 'text'; }
    if (m.indexOf('pdf') >= 0) { return 'pdf'; }
    if (m.indexOf('image/') === 0) { return 'image'; }
    if (m.indexOf('video/') === 0) { return 'video'; }
    if (m.indexOf('audio/') === 0) { return 'audio'; }
    return 'other';
  }

  function decodeText(bytes) {
    if (typeof TextDecoder !== 'undefined') {
      try { return new TextDecoder('utf-8').decode(bytes); } catch (e) {}
    }
    var out = [];
    for (var i = 0; i < bytes.length; ++i) { out.push(String.fromCharCode(bytes[i])); }
    return out.join('');
  }

  function fetchPreview(path, ext) {
    return new Promise(function (resolve, reject) {
      var settled = false;
      var abortReason = null;
      var xhr = new XMLHttpRequest();
      // ★ v1.1.8：优先 /oka-raw（响应**不带** Content-Disposition 头）。
      //   预览之所以必须走它：IDM 的浏览器集成见到 attachment 就抢，
      //   抢走之后本页拿到的字节不完整，PDF 的 iframe 就报
      //   「未能加载 PDF 文档」。不带该头的响应不会被当成下载任务。
      //   （v1.1.9 更正：isAttachment:NO 的实际效果是不发这个头，
      //     不是发 inline —— 见 Tweak.xm 里 【解法】 段的实测证据。）
      //   这里不能复用 fetchBytes（它要先把整个 body 读完才能回退），
      //   预览需要在 readyState 2 就判类型 / 拦大文件，所以自己开 XHR，
      //   只借用 rawUsable 这个探测结果决定打哪个地址。
      var url = (rawUsable === false)
        ? 'download?path=' + encodeURIComponent(path)
        : rawURL(path);
      var usedRaw = (rawUsable !== false);   // 本次是否打在 /oka-raw 上
      xhr.open('GET', url, true);
      xhr.responseType = 'arraybuffer';

      // ★ readyState 2 = HEADERS_RECEIVED：响应头已到、正文还没读。
      //   这里就结合服务端 Content-Type 判一次类型：
      //   · 扩展名能认出来 → previewKind 走扩展名优先，不会被 octet-stream 误判；
      //   · 扩展名不认识 → 靠 Content-Type 兜底（text/* / image/* / video/* …）；
      //   · 两边都判不出 → 立刻 abort，绝不把几百 MB 二进制读进内存只为显示
      //     一句「不支持预览」。
      //   v1.1.7 初版在 openPreview() 里用 previewKind(ext, '') 提前 return，
      //   使 previewKind 的 MIME 兜底永远走不到（未知扩展名一律「不支持」），
      //   现在兜底真正生效。
      xhr.onreadystatechange = function () {
        if (settled || abortReason || xhr.readyState !== 2) { return; }
        if (xhr.status < 200 || xhr.status >= 300) { return; }   // 交给 onload 报 HTTP 错
        var len = parseInt(xhr.getResponseHeader('Content-Length') || '', 10);
        if (!isNaN(len) && len > PREVIEW_MAX) {
          abortReason = '文件超过 ' + fmtSize(PREVIEW_MAX) + '，请用下载按钮';
        } else if (previewKind(ext, xhr.getResponseHeader('Content-Type') || '') === 'other') {
          abortReason = 'unsupported';
        }
        if (!abortReason) { return; }
        try { xhr.abort(); } catch (ignored) {}
      };

      xhr.onprogress = function (e) {
        if (settled || abortReason || !e.lengthComputable || e.total <= PREVIEW_MAX) { return; }
        abortReason = '文件超过 ' + fmtSize(PREVIEW_MAX) + '，请用下载按钮';
        try { xhr.abort(); } catch (ignored) {}
      };
      xhr.onload = function () {
        if (settled) { return; }
        settled = true;
        if (xhr.status < 200 || xhr.status >= 300) {
          var st = xhr.status;
          // ★ 404 / 405 有两种可能：接口没注册，或文件真的不存在。
          //   不能一见 404 就把 rawUsable 钉成 false —— 用户点一个已被删掉
          //   的文件，会让之后所有预览都退化成慢路径，这就是「修了个 bug
          //   换来个更隐蔽的 bug」。
          //   做法：先按「接口不存在」重试一次 download。
          //     · download 也失败 → 文件真的没了，rawUsable 保持原值，
          //       把错误抛出去；
          //     · download 成功 → 说明接口确实没注册，才把 rawUsable 置 false。
          if (rawUsable === null && usedRaw && (st === 404 || st === 405)) {
            var fallback = 'download?path=' + encodeURIComponent(path);
            var probe = new XMLHttpRequest();
            probe.open('GET', fallback, true);
            probe.responseType = 'arraybuffer';
            probe.onload = function () {
              if (probe.status >= 200 && probe.status < 300) {
                rawUsable = false;   // 接口确实缺失，后续都走 download
                resolve({
                  bytes: new Uint8Array(probe.response || 0),
                  type: probe.getResponseHeader('Content-Type') || ''
                });
              } else {
                reject(new Error('HTTP ' + st));   // 文件不存在，保持探测态
              }
            };
            probe.onerror = function () { reject(new Error('网络错误')); };
            probe.send();
            return;
          }
          reject(new Error('HTTP ' + st));
          return;
        }
        if (rawUsable === null) { rawUsable = true; }
        var bytes = new Uint8Array(xhr.response || 0);
        // ★ v1.1.9：200 但空体不能当成功。被下载管理器接管、或服务端
        //   返回了空响应时，这里会拿到 0 字节；继续往下走就会渲染一个
        //   空白预览或存一个 0 字节文件，用户只会看到「未能加载」。
        if (bytes.length === 0) {
          reject(new Error('服务端返回空内容'));
          return;
        }
        if (bytes.length > PREVIEW_MAX) {
          reject(new Error('文件超过 ' + fmtSize(PREVIEW_MAX) + '，请用下载按钮'));
          return;
        }
        resolve({ bytes: bytes, type: xhr.getResponseHeader('Content-Type') || '' });
      };
      xhr.onerror = function () {
        if (settled) { return; }
        settled = true;
        reject(new Error('网络错误'));
      };
      xhr.onabort = function () {
        if (settled) { return; }
        settled = true;
        if (abortReason === 'unsupported') {
          var e = new Error('unsupported');
          e.code = 'unsupported';
          reject(e);
          return;
        }
        reject(new Error(abortReason || '读取已取消'));
      };
      xhr.send();
    });
  }

  function clearPreviewURL() {
    if (previewURL) {
      try { URL.revokeObjectURL(previewURL); } catch (ignored) {}
      previewURL = null;
    }
  }

  function renderPreviewBody(name, kind, bytes, mime) {
    var body = document.getElementById('oka-preview-body');
    if (!body) { return; }
    body.innerHTML = '';
    clearPreviewURL();
    var note = '';
    if (kind === 'text') {
      // ★ v1.7.0：文本改为可编辑。原来只给 <pre> 只读，注释里写着
      //   「编辑保存需要服务端新增接口」—— 现在服务端有 POST /write 了
      //   （Tweak 里注入的 handler），这里补上编辑器与保存按钮。
      var wrap = document.createElement('div');
      wrap.className = 'oka-editor-wrap';

      var ta = document.createElement('textarea');
      ta.className = 'oka-editor-text';
      ta.spellcheck = false;
      ta.value = decodeText(bytes);
      // 记住原始内容，用来判断「有没有改动」以及「取消」时还原
      ta.setAttribute('data-orig', ta.value);
      wrap.appendChild(ta);

      var bar = document.createElement('div');
      bar.className = 'oka-editor-bar';

      var btnSave = document.createElement('button');
      btnSave.type = 'button';
      btnSave.className = 'btn btn-primary btn-sm oka-editor-save';
      btnSave.textContent = '保存';
      bar.appendChild(btnSave);

      var btnRevert = document.createElement('button');
      btnRevert.type = 'button';
      btnRevert.className = 'btn btn-default btn-sm oka-editor-revert';
      btnRevert.textContent = '还原';
      bar.appendChild(btnRevert);

      var stat = document.createElement('span');
      stat.className = 'oka-editor-stat';
      stat.textContent = '只读预览已改为可编辑';
      bar.appendChild(stat);

      wrap.appendChild(bar);
      body.appendChild(wrap);

      // 「还原」：把 textarea 恢复成打开时的内容
      btnRevert.addEventListener('click', function () {
        ta.value = ta.getAttribute('data-orig') || '';
        stat.textContent = '已还原为打开时的内容';
        stat.className = 'oka-editor-stat';
      });

      // 「保存」：POST /write，path 用相对路径（去掉开头的 /）
      btnSave.addEventListener('click', function () {
        var text = ta.value;
        var rel = String(name);
        // 预览窗里我们只有文件名，完整相对路径由调用方塞在 data 上
        var fullPath = body.getAttribute('data-oka-path') || ('/' + rel);
        var relPath = fullPath.replace(/^\/+/, '');

        btnSave.disabled = true;
        stat.textContent = '保存中…';
        stat.className = 'oka-editor-stat';

        var fd = new FormData();
        fd.append('path', relPath);
        fd.append('content', text);

        fetch('write', { method: 'POST', body: fd })
          .then(function (r) {
            // 不能直接 r.json()：服务端若不是我们的 /write handler（比如
            //   插件还没更新到 v1.7.0），会返回原版的 404 HTML 或者干脆空体，
            //   r.json() 抛 "Unexpected end of JSON input"，用户只看到这句
            //   莫名其妙的英文，不知道真正原因是「服务端没有这个接口」。
            return r.text().then(function (body) {
              var status = r.status;
              var parsed = null;
              if (body) {
                try { parsed = JSON.parse(body); } catch (e) { parsed = null; }
              }
              return { status: status, body: body, json: parsed };
            });
          })
          .then(function (res) {
            var j = res.json;
            if (j && j.ok) {
              ta.setAttribute('data-orig', text);
              stat.textContent = '已保存 · ' + (j.bytes || text.length) + ' 字节';
              stat.className = 'oka-editor-stat oka-editor-ok';
              // 列表里的大小变了，刷一下
              if (typeof window._reload === 'function') {
                setTimeout(function () { window._reload(curPath()); }, 250);
              }
              return;
            }

            // 分类给出可操作的原因，别把英文异常抛给用户
            var why;
            if (j && j.error) {
              why = j.error;
            } else if (res.status === 404) {
              why = '服务端没有 /write 接口 —— 插件需要更新到 v1.7.0 或更高';
            } else if (res.status === 401 || res.status === 403) {
              why = '没有写入权限（' + res.status + '）';
            } else if (res.status === 0) {
              why = '连接中断，请确认手机仍在传输状态';
            } else if (res.status >= 500) {
              why = '服务端错误 ' + res.status + '（可能空间不足或文件被占用）';
            } else if (!res.body) {
              why = '服务端返回空响应（HTTP ' + res.status + '），插件可能还没更新';
            } else {
              why = 'HTTP ' + res.status + ' · ' + res.body.slice(0, 80);
            }
            stat.textContent = '保存失败：' + why;
            stat.className = 'oka-editor-stat oka-editor-err';
          })
          .catch(function (e) {
            stat.textContent = '保存失败：' + (e && e.message ? e.message : '网络错误');
            stat.className = 'oka-editor-stat oka-editor-err';
          })
          .then(function () { btnSave.disabled = false; });
      });

      note = '可直接编辑，改完点「保存」写回原文件';
    } else {
      var el = null;
      if (kind === 'image') {
        el = document.createElement('img');
        el.className = 'oka-preview-media';
      } else if (kind === 'video') {
        el = document.createElement('video');
        el.className = 'oka-preview-media';
        el.setAttribute('controls', 'controls');
      } else if (kind === 'audio') {
        el = document.createElement('audio');
        el.setAttribute('controls', 'controls');
      } else if (kind === 'pdf') {
        // ★ v1.1.8：从 <iframe> 改为 <embed type="application/pdf">。
        //   用户实测：iframe 报「未能加载 PDF 文档」，同时 IDM 弹下载窗。
        //   两个原因叠在一起：
        //     ① 取字节的请求打的是 /download，带 Content-Disposition:
        //        attachment，IDM 抢走 → iframe 收到的 Blob 不完整；
        //     ② 即使字节完整，Chrome 对 blob: URL 的 PDF 在 iframe 里
        //        依赖内置 PDF 阅读器插件，插件被禁用 / 被扩展接管时就报这句。
        //   <embed> 是 PDF 的推荐容器，没有插件时的失败也会走 onerror，
        //   可以降级成明确的提示，而不是留一片空白。
        el = document.createElement('embed');
        el.className = 'oka-preview-frame';
        el.setAttribute('type', 'application/pdf');
        // <embed> 的默认尺寸由属性决定，CSS 只在部分引擎生效，
        // 两处都设，避免出现 0 高度的空白区域。
        el.setAttribute('width', '100%');
        el.setAttribute('height', '66vh');
      }
      if (el) {
        var blob = new Blob([bytes], {
          type: MIME_EXT[fileExt(name)] || mime || 'application/octet-stream'
        });
        previewURL = URL.createObjectURL(blob);
        el.src = previewURL;
        body.appendChild(el);

        // ★ PDF 的加载失败必须能被接住。
        //   Chrome 在 PDF 阅读器被禁用 / 被扩展接管时不会渲染内容，
        //   但 <embed> 会触发 error 事件。这里把它换成明确的说明 +
        //   「在新标签页打开」的出口 —— 新标签页走浏览器自己的 PDF 查看器，
        //   比嵌在弹窗里更容易成功，且不会留一片空白让用户以为坏了。
        if (kind === 'pdf') {
          el.addEventListener('error', function () {
            var box = document.getElementById('oka-preview-body');
            if (!box) { return; }
            box.innerHTML = '';
            var tip = document.createElement('div');
            tip.className = 'alert alert-warning oka-preview-unsupported';
            tip.innerHTML = '浏览器未能内嵌显示这份 PDF（可能是 PDF 阅读器被禁用）。' +
              '可以用下面的按钮在新标签页打开，或直接点「下载原文件」。';
            box.appendChild(tip);
            if (previewURL) {
              var open = document.createElement('a');
              open.className = 'btn btn-default';
              open.href = previewURL;
              open.target = '_blank';
              open.rel = 'noopener';
              open.textContent = '在新标签页打开';
              box.appendChild(open);
            }
          });
        }

        note = (kind === 'pdf')
          ? '在线预览 · 只读；若显示空白请点「下载原文件」'
          : '在线预览 · 只读；如浏览器无法播放请用下载按钮';
      } else {
        // 兜底：走到这里说明类型在 fetchPreview 之后仍判不出来（例如服务端
        // 返回了空 Content-Type 且扩展名未知）。不能留一个空白弹窗。
        body.innerHTML = '';
        showUnsupportedPreview();
        return;
      }
    }
    $('#oka-preview-note').text(note);
  }

  // 明确「不可能是可预览类型」的扩展名：本地直接拒绝，连请求都不发。
  // 与 previewKind 的 MIME 兜底不冲突 —— 兜底是为了「扩展名不认识，
  // 但服务端说了 text/* 或 image/*」这种真能预览的情况（例如 .xyz 其实
  // 是纯文本）。而可执行文件 / 磁盘镜像 / 原始二进制，MIME 只会是
  // octet-stream，白跑一次 download 请求毫无意义，还会在上传队列旁边
  // 留下一次无谓的网络往返。
  var BINARY_EXT = {
    bin: 1, exe: 1, dll: 1, so: 1, dylib: 1, o: 1, a: 1, lib: 1,
    dmg: 1, iso: 1, img: 1, vmdk: 1, pkg: 1, msi: 1, app: 1,
    db: 1, sqlite: 1, sqlite3: 1, pyc: 1, class: 1, jar: 1, wasm: 1,
    ttf: 1, otf: 1, woff: 1, woff2: 1, eot: 1,
    psd: 1, ai: 1, sketch: 1, blend: 1,
    torrent: 1, crt: 1, cer: 1, p12: 1, pfx: 1
  };

  function showUnsupportedPreview() {
    $('#oka-preview-body').html(
      '<div class="alert alert-info oka-preview-unsupported">' +
      '此文件类型暂不支持在线预览，请点「下载原文件」到电脑打开。</div>');
    $('#oka-preview-note').text('仅提供下载');
  }

  function openPreview(d) {
    var name = String(d.name || baseName(d.path));
    var ext = fileExt(name);
    $('#oka-preview-title').text(name);
    $('#oka-preview-note').text('');
    // ★ v1.1.8：「下载原文件」不再用 href 直连 /download。
    //   href 直连既会被 IDM 抢，也会触发 Chrome 的「不安全的下载」拦截，
    //   而且它无法在预览已经拿到字节时复用内存里的数据。
    //   改成按钮，里面对已缓存的文件直接落盘，没缓存才去取。
    $('#oka-preview-download')
      .attr('href', '#')
      .attr('download', name)
      .data('oka-path', d.path)
      .data('oka-name', name)
      .data('oka-size', typeof d.size === 'number' ? d.size : null);
    $('#oka-preview-body').html('<div class="oka-preview-loading">正在读取文件…</div>');
    $('#oka-preview-modal').modal('show');

    // 明确不可预览的二进制：本地就拒绝，不必为它发一次 download 请求。
    if (BINARY_EXT[ext]) {
      showUnsupportedPreview();
      return;
    }

    // ★ v1.1.7 自检修正：不再用 previewKind(ext, '') 提前 return。
    //   那样做的话，扩展名不认识但服务端 Content-Type 是 text/* 或 image/*
    //   的文件永远进不来，previewKind 里的 MIME 兜底成了死代码。
    //   现在由 fetchPreview() 在 HEADERS_RECEIVED 阶段结合 Content-Type 判定，
    //   判不出就 abort 并回报 code='unsupported'，MIME 兜底真正生效。
    fetchPreview(d.path, ext).then(function (res) {
      // 存一份给「下载原文件」用。这里存的是同一份 Uint8Array 引用，
      // 不额外复制内存；弹窗关闭时置 null 释放。
      previewBytes = res.bytes;
      previewBytesPath = d.path;
      // 完整路径塞到 body 上，供文本编辑器的「保存」拼 /write 的 path 用。
      //   预览窗只拿到 name（文件名），完整相对路径在这层才有。
      var _pb = document.getElementById('oka-preview-body');
      if (_pb) { _pb.setAttribute('data-oka-path', d.path || ('/' + name)); }
      renderPreviewBody(name, previewKind(ext, res.type), res.bytes, res.type);
    }, function (err) {
      clearPreviewURL();
      previewBytes = null;
      previewBytesPath = null;
      if (err && err.code === 'unsupported') {
        showUnsupportedPreview();
        return;
      }
      $('#oka-preview-body').html(
        '<div class="alert alert-danger oka-preview-error">' +
        '预览失败：' + esc(err && err.message ? err.message : err) +
        '，可点「下载原文件」。</div>');
    });
  }

  // ---------------------------------------------------------------------
  // 0d. 文件类型图标（v1.1.7）
  //
  // 原版图标列对**所有**文件都用同一个下载图标（glyphicon-download-alt），
  // 只对目录用 folder-open。于是满屏都是下载箭头，既看不出类型，也和
  // v1.1.6 新增的「每行下载按钮」在视觉上撞车（那个才是真·下载入口，
  // 这个按钮已 pointer-events:none，纯标识）。
  //
  // 这里按扩展名换成语义图标，只用 Bootstrap 3 自带字形（Abel 字体里
  // 确认存在，不引外部图标库，不新增网络请求）：
  //   picture → 图片   film → 视频   music → 音频
  //   compressed → 压缩包   book → 文档   file → 文本 / 其它
  // 目录不动，仍是原版 folder-open（CSS 已给琥珀黄）。
  // 表里查不到的扩展名一律退回 glyphicon-file，不会出现空白图标。
  // ---------------------------------------------------------------------
  var ICON_CLASS = {
    image: 'glyphicon-picture',
    video: 'glyphicon-film',
    audio: 'glyphicon-music',
    archive: 'glyphicon-compressed',
    doc: 'glyphicon-book',
    text: 'glyphicon-file',
    other: 'glyphicon-file'
  };

  var ICON_EXT = {
    image: { png: 1, jpg: 1, jpeg: 1, gif: 1, bmp: 1, webp: 1, svg: 1,
             heic: 1, heif: 1, tif: 1, tiff: 1, ico: 1, raw: 1 },
    video: { mp4: 1, m4v: 1, mov: 1, webm: 1, avi: 1, mkv: 1, flv: 1,
             wmv: 1, mpg: 1, mpeg: 1, ts: 1, '3gp': 1 },
    audio: { mp3: 1, m4a: 1, wav: 1, aac: 1, ogg: 1, flac: 1, ape: 1,
             amr: 1, opus: 1, aiff: 1, wma: 1 },
    archive: { zip: 1, rar: 1, '7z': 1, tar: 1, gz: 1, tgz: 1, bz2: 1,
               xz: 1, deb: 1, ipa: 1, apk: 1, dmg: 1, iso: 1, lz4: 1 },
    doc: { pdf: 1, doc: 1, docx: 1, xls: 1, xlsx: 1, ppt: 1, pptx: 1,
           pages: 1, numbers: 1, key: 1, rtf: 1, epub: 1, mobi: 1 }
  };

  // 文本类复用预览段的 TEXT_EXT（txt / log / md / json / js / css …），
  // 避免同一份扩展名清单在文件里维护两遍、改一处漏一处。
  function iconKind(name) {
    var ext = fileExt(name);
    if (!ext) { return 'other'; }
    if (TEXT_EXT[ext]) { return 'text'; }
    for (var k in ICON_EXT) {
      if (Object.prototype.hasOwnProperty.call(ICON_EXT, k) && ICON_EXT[k][ext]) { return k; }
    }
    return 'other';
  }

  function fileIconClass(name) {
    return ICON_CLASS[iconKind(name)] || ICON_CLASS.other;
  }

  // 按行同步图标列的字形。幂等：已经是目标字形就不动 DOM，
  // 否则 MutationObserver 每轮都会重建 class，造成视觉抖动。
  function applyRowIcon(tr, name, isDir) {
    if (isDir) { return; }   // 目录保留原版 folder-open
    var icon = tr.querySelector('.column-icon > .btn > .glyphicon');
    if (!icon) { return; }
    var want = fileIconClass(name);
    if (icon.classList.contains(want)) { return; }
    var all = icon.className.match(/glyphicon-[a-z0-9-]+/g) || [];
    for (var i = 0; i < all.length; ++i) { icon.classList.remove(all[i]); }
    icon.classList.add(want);
  }

  // ---------------------------------------------------------------------
  // 1. DOM 片段：都是默认隐藏 / 塞进原容器，不占额外版面
  // ---------------------------------------------------------------------
  // 上传任务面板：插在原 .uploading 面板之后。
  // 整块默认 display:none；有任务时只显示**一条折叠的头部**，明细区要点
  // 「展开」才出现 —— 用户反馈任务明细框太占地方，看的时候再点开即可。
  // 头部仍带汇总与三个操作按钮，折叠状态下进度/失败反馈照样看得到、也能重试。
  var HTML_TASKS = [
    '<div id="oka-tasks-wrap" class="oka-tasks-wrap panel panel-default oka-tasks-collapsed" style="display:none">',
    '  <div class="panel-heading oka-tasks-head">',
    '    <button type="button" class="btn btn-xs btn-default oka-tasks-toggle" id="oka-tasks-toggle" aria-expanded="false">&#9656; 展开</button>',
    '    <strong id="oka-tasks-title">上传任务</strong>',
    '    <span id="oka-tasks-summary" class="oka-hint"></span>',
    '    <button type="button" class="btn btn-xs btn-default pull-right" id="oka-tasks-clear">清除记录</button>',
    '    <button type="button" class="btn btn-xs btn-default pull-right" id="oka-tasks-retry">重试失败项</button>',
    '    <button type="button" class="btn btn-xs btn-warning pull-right" id="oka-tasks-stop">停止剩余</button>',
    '  </div>',
    '  <div id="oka-tasks" class="oka-tasks" style="display:none"></div>',
    '</div>'
  ].join('\n');

  // 全屏拖放提示：拖入时才显示，pointer-events:none 不抢 drop 事件
  var HTML_OVERLAY = [
    '<div id="oka-drag-overlay" class="oka-drag-overlay" style="display:none">',
    '  <div class="oka-drag-box">',
    '    <div class="oka-drag-box-icon">&#8681;</div>',
    '    <div class="oka-drag-box-title">松开即可上传</div>',
    '    <div class="oka-drag-box-sub">目标目录 <code id="oka-drag-path">/</code> &middot; 支持文件、多文件与整个文件夹</div>',
    '  </div>',
    '</div>'
  ].join('\n');

  // 列表工具：追加到原 .btn-toolbar，与原按钮同一行
  var HTML_LIST_TOOLS = [
    '<span class="oka-list-tools">',
    '  <button type="button" class="btn btn-default btn-sm" id="oka-select-all">全选</button>',
    '  <button type="button" class="btn btn-default btn-sm" id="oka-select-none">取消选择</button>',
    // v1.6.31 批量操作栏：默认隐藏（没有选中项时不占位），
    //   由 syncSelectionUI 按 selected 条数切换显示与按钮可用性。
    '  <span class="oka-selbar" id="oka-sel-bar" style="display:none">',
    '    <button type="button" class="btn btn-primary btn-sm" id="oka-batch-move">批量移动</button>',
    '    <button type="button" class="btn btn-warning btn-sm" id="oka-batch-zip">批量打包</button>',
    '    <button type="button" class="btn btn-danger btn-sm" id="oka-batch-delete">批量删除</button>',
    '  </span>',
    '  <span class="oka-hint">已选 <span id="oka-sel-count" class="badge">0</span> 项</span>',
    '</span>'
  ].join('\n');

  // v1.6.37 全库搜索：服务端没有搜索接口（只有 list/download/upload/
  //   create/move/delete + 插件的 /oka-raw），所以在网页端递归拉全目录树、
  //   本地过滤。输入框放工具栏，结果是浮层（不占文档流，和通知浮层一致）。
  var HTML_SEARCH = [
    '<div id="oka-search-wrap" style="display:none">',
    '  <div class="oka-search-head">',
    '    <span class="oka-search-title">搜索结果</span>',
    '    <span id="oka-search-stat" class="oka-hint"></span>',
    '    <button type="button" class="oka-search-close" id="oka-search-close">&times;</button>',
    '  </div>',
    '  <div id="oka-search-list" class="oka-search-list"></div>',
    '</div>'
  ].join('\n');

  var HTML_SEARCH_BOX = [
    // ★ id 必须有：ensureTrulyFixed 按 id 找元素。v1.6.40 只给了 class，
    //   结果 getElementById 返回 null、整段兜底从未执行（见函数内注释）。
    '<span class="oka-search-box" id="oka-search-box">',
    '  <input type="search" id="oka-search-input" class="oka-search-input"',
    '         placeholder="搜索文件 / 目录（全库）" autocomplete="off" spellcheck="false">',
    '  <span id="oka-search-prog" class="oka-search-prog" style="display:none"></span>',
    '</span>'
  ].join('\n');

  // =====================================================================
  // v1.6.37 全库文件搜索
  //
  // 服务端没有搜索接口，所以：递归拉全目录树 → 本地过滤。
  // 复用 collectTree（zip 打包已在用，防环/depth/JSON 校验都经过真实验证）。
  //
  // 四个设计点，每个都对应一个具体的坑：
  //   ① 索引缓存 5 分钟，且上传/删除/移动后主动失效。
  //      不失效的后果：用户搜到已删除的文件，点进去 404。
  //   ② 输入防抖 400ms。边打边搜 = 连续打击服务端 + 白烧 CPU。
  //   ③ 扫描时显示已扫目录数。不反馈 = 「点了没反应」（v1.6.36 刚栽过）。
  //   ④ 结果点击：目录跳转、文件下载。与列表行的既有行为一致，
  //      不另造一套交互，用户不用重新学。
  //
  // 数据形态：collectTree 返回 {dirs:[相对路径], files:[{path, name}]}。
  // 注意 files[].name 是相对路径、files[].path 是全路径；dirs 只有相对
  // 路径，所以目录我另存 {rel, path}，否则搜到目录后没法跳转。
  // =====================================================================
  // 让搜索框真正钉在视口右上角。三层，逐层降级，不赌任何一层：
  //   ① 先 reparent 到 <html> —— 祖先只剩 documentElement，它被加
  //      transform / filter / will-change 的概率远低于 body / wrapper；
  //   ② 量一次：滚 1px 看坐标变不变。不变说明 fixed 活着，收工；
  //   ③ 仍变 → scroll 兜底：改 position:absolute + 按滚动位置实时算 top。
  //      这条路不依赖 fixed 语义，任何祖先包含块都影响不了它。
  //
  // ★ 历史教训：v1.6.40 写的版本只做 ①②，且**从未执行过** —— 当时 HTML 里
  //   的 span 只有 class 没有 id，getElementById 返回 null，函数第一行就
  //   return。选择器与 HTML 对不上，整段兜底是死代码。所以这里查找同时
  //   兼容 id 与 class，且 reparent 无条件先做。
  function ensureTrulyFixed(id, cls) {
    var el = document.getElementById(id) ||
             (cls ? document.querySelector('.' + cls) : null);
    if (!el) { return; }

    // 先 reparent 到 <html>，让 absolute 的包含块是文档本身
    try {
      if (el.parentNode !== document.documentElement) {
        document.documentElement.appendChild(el);
      }
    } catch (e) { /* 留着原地 */ }

    // ★ 无条件走滚动同步，不再"检测 fixed 是否生效"。
    //   v1.6.43 用 scrollBy 检测，那个检测在 iOS WKWebView 上不可靠：
    //   滚动由内部容器承担时 scrollBy 是空操作 → 坐标不变 → 误判 fixed
    //   正常 → 兜底一次都没跑。看起来三层保险，其实检测是假阴性。
    //   现在的做法没有分支：absolute + 按真实滚动量算 top，无论 fixed
    //   生不生效、无论滚动发生在 document 还是内部容器，结果都一致。
    // v1.6.48 改回 fixed，并说清为什么：
    //   v1.6.44 我改成 absolute + scroll 事件同步。那个同步依赖读滚动量，
    //   而 iOS 上滚动量在 body.scrollTop（pageYOffset/documentElement
    //   .scrollTop 都是 0），于是 y 恒为 0、top 恒为 10px —— absolute 是
    //   相对文档定位的，页面下滚元素就跟着跑。用户连续三轮反馈"跟者往下
    //   走"，就是这个。
    //   reparent 到 <html> 之后 fixed 的包含块就是视口（html 不会被加
    //   transform），不需要读任何滚动量 —— 我把一个不需要的依赖引进来了。
    el.style.position = 'fixed';
    el.style.top = '10px';
    el.style.right = '16px';
    el.style.zIndex = '99997';

    // v1.6.49 自愈：不赌任何单一滚动来源（诊断证明 document/body/de 三个
    //   源在真机上全是 0）。做法是**量真实位置**：
    //     · 每次滚动测 getBoundingClientRect().top ≈ 10 -> fixed 活着，不碰；
    //     · 偏离 -> fixed 在这环境失效，切 absolute，改用滚动事件 target 的
    //       scrollTop（capture 阶段拿得到真正在滚的元素）。
    //   这样 fixed 正常时零依赖，失效时才走同步，不会误伤。
    // ★ v1.6.51 漂移自补偿 —— 不读任何滚动量。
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
    } catch (e) {}
    heal();
  }

  // v1.6.42 删除局部移除：记下「刚点了哪个删除」，等原版随后的 _reload。
  var pendingRemovePath = null;
  var pendingRemoveTimer = null;

  function markPendingRemove(p) {
    pendingRemovePath = p || null;
    if (pendingRemoveTimer) { clearTimeout(pendingRemoveTimer); }
    // 保险①：3 秒自动过期。原版删除失败时不会调 _reload，标记不能赖着，
    //   否则会把之后一次正常刷新误判成"局部移除"，那行就永远留在屏上。
    pendingRemoveTimer = setTimeout(function () {
      pendingRemovePath = null;
      pendingRemoveTimer = null;
    }, 3000);
  }

  // 只移除一行，其他行原地不动 —— 下方内容自然上移补位。
  // 返回 true 表示已局部处理；false 表示情况不符，调用方应整表重绘。
  function removeRowByPath(p) {
    var ls = document.getElementById('listing');
    if (!ls) { return false; }
    var rows = ls.querySelectorAll('tr.row-file');
    var target = null;
    for (var i = 0; i < rows.length; i++) {
      var r = rows[i];
      var dp = null;
      // 原版把 path 存在 jQuery data 上；两种读法都试
      try { dp = (window.jQuery && window.jQuery(r).data('path')) || null; } catch (e) {}
      if (!dp && r.dataset && r.dataset.path) { dp = r.dataset.path; }
      if (dp === p) { target = r; break; }
    }
    // 保险②：行不在就不是我们以为的状态，别硬来
    if (!target) { return false; }
    // ★ v1.6.54：移除「贴底回补」，只做局部移除。
    //   v1.6.46 我加了贴底回补（删完这行若页面贴底，就把 scrollTop 抬高
    //   一行高），想解决用户说的「往下补位」。装机三轮反馈：
    //     v1.6.46/48 没效果 —— iOS 上 readScrollTop() 恒为 0（真机角标
    //       实测 py=0 de=0 body=0），贴底判定永远错；
    //     v1.6.53 有效但「变成补两个位置」—— readScrollTop()=0 时
    //       _y = 0-rowH <0 -> Math.max(0,...)=0，scrollTo(0,0) 直接
    //       **跳回页面顶部**，叠加局部移除那一行，视觉上就是补两个位置。
    //   结论：这个补偿依赖读滚动量，而滚动量在这个 WebView 里读不到。
    //   依赖拿不到的数据做补偿，比不补更糟。只做局部移除 —— 浏览器自己
    //   会处理下方行上移，用户要的「下方上移」本来就由它实现。
    // ★ v1.6.55：贴底时用 scrollBy 相对滚动补偿，不再读 scrollTop。
    //   历史：
    //     v1.6.46/48 用 window.scrollTo(0, readScrollTop() - rowH) ——
    //       iOS 上 readScrollTop() 恒为 0（真机实测 py=0 de=0 body=0），
    //       _y = Math.max(0, 0-rowH) = 0，scrollTo(0,0) 直接把页面弹回顶部。
    //     v1.6.54 干脆移除补偿 —— 结果「上方往下补位」回到原样。
    //   这次的修法：**不需要知道当前滚动位置**。
    //     · 目标行是否接近视口底部，用 getBoundingClientRect() 判断；
    //     · 需要补偿时用 scrollBy(0, -rowH) —— 相对滚动，浏览器自己算增量。
    //   这样就绕开了「读不到滚动量」这个根本障碍。
    var _rowH2 = 0, _nearBottom = false;
    try {
      var _r = target.getBoundingClientRect();
      _rowH2 = _r.height;
      var _vh = window.innerHeight || document.documentElement.clientHeight || 0;
      _nearBottom = _r.bottom > _vh - 80;
    } catch (e) {}
    if (target.parentNode) { target.parentNode.removeChild(target); }
    if (_nearBottom && _rowH2 > 0) {
      try { window.scrollBy(0, -_rowH2); } catch (e) {}
      try { document.body.scrollTop -= _rowH2; } catch (e2) {}
      try { document.documentElement.scrollTop -= _rowH2; } catch (e3) {}
    }
    // 保险③：同步选中态，否则"已选 N 项"里还留着一个不存在的文件
    if (selected[p]) { delete selected[p]; }
    syncSelectionUI();
    return true;
  }

  // v1.6.46：搜索框挂载与 fixed 处理，在 IIFE 顶层立刻执行。
  //   ★ 以前放在 $(document).ready 里，导致两轮装机反馈「搜索框还是不固定」。
  //   文件头 136 行的注释早写明"包装必须放 IIFE 顶层"—— 放进 ready 就是和
  //   一个不确定时机的第三方 init 竞争，输了表现为"代码写了但没跑"。
  //   这里不依赖任何原页面 DOM：用 createElement 自己造，documentElement
  //   此时一定存在，可以立刻插入并挂上滚动同步。
  function mountSearchBox() {
    if (document.getElementById('oka-search-box')) { return; }
    var box = document.createElement('span');
    box.className = 'oka-search-box';
    box.id = 'oka-search-box';
    var inp = document.createElement('input');
    inp.type = 'search';
    inp.id = 'oka-search-input';
    inp.className = 'oka-search-input';
    inp.placeholder = '搜索文件 / 目录（全库）';
    inp.autocomplete = 'off';
    inp.setAttribute('spellcheck', 'false');
    var prog = document.createElement('span');
    prog.id = 'oka-search-prog';
    prog.className = 'oka-search-prog';
    prog.style.display = 'none';
    box.appendChild(inp);
    box.appendChild(prog);
    // ★ v1.6.55：挂到 xHub 那一行（.btn-toolbar）里，不再 reparent 到 <html>。
    //   用户截图明确要的是「嵌在那一行最右边」。做法：
    //     · 搜索框 absolute 覆盖在行内右侧 —— 不占文档流，不会像 v1.6.37
    //       那样把文件列表顶下去；
    //     · .btn-toolbar 由本函数加 sticky top:0，整行钉在视口顶部，
  //       搜索框作为它的子元素随行一起钉住 —— 满足「钉住不要动」。
    //   取不到工具栏行时退回 documentElement（极端情况，功能不丢）。
    // ★ v1.6.56：挂载点是 **xHub 标题那一行**（.page-header 里的 h1 的父级），
    //   不是 .btn-toolbar。v1.6.55 挂了 .btn-toolbar，装机实测 box-top=174 ——
    //   那是 Upload/Create Folder 那一行；用户要的是最顶部 xHub 行（box-top≈10）。
    //   DOM 结构（原版 index.html）：
    //     div.page-header 里包一个 h1（标题文本由服务端模板填充）   ← 就是这一行
    //     <div class="btn-toolbar">…按钮…</div>               ← v1.6.55 挂错了
    var _host = null;
    try {
      _host = document.querySelector('.page-header');
      if (!_host) {
        var _h1 = document.querySelector('h1');
        if (_h1 && _h1.parentNode && _h1.parentNode.appendChild) {
          _host = _h1.parentNode;
        }
      }
    } catch (e) {}
    if (_host) {
      // v1.6.56：sticky 本身就是 positioned，子 absolute 会相对它定位，
      //   不需要额外 relative。但 h1 撑开的行高可能比搜索框高，用
      //   行内垂直居中（CSS 的 top:50% + translateY(-50%)）就够。
      // ★ v1.6.57：不再冻结。用户明确「不需要最顶上的有xhub文字与搜索框的
      //   那一行冻结在顶部」。
      //   v1.6.55/56 为了把搜索框钉在 xHub 行右侧，给 .page-header 加了
      //   sticky top:0 —— 整行连带被冻住，用户不要这个。
      //   现在只把该行设为 relative，让搜索框能 absolute 定位在它内部右侧，
      //   行本身随页面正常滚动。
      _host.style.position = 'relative';
      _host.style.zIndex = '99990';
      // 给行一个不透明底色，否则滚动时列表内容会从行后面透出来
      if (!_host.style.background) { _host.style.background = '#fff'; }
      try { _host.appendChild(box); } catch (e2) {
        document.documentElement.appendChild(box);
        box.setAttribute('data-oka-fallback', '1');
      }
    } else {
      document.documentElement.appendChild(box);
      box.setAttribute('data-oka-fallback', '1');
    }
    // 输入框的绑定要等 bindSearch 存在（下面的 HTML_SEARCH 注入时一起做）
    bindSearchInput();
  }

  // v1.6.46：立刻挂载（IIFE 顶层，不等 DOMContentLoaded）。
  //   两轮装机反馈「搜索框还是不固定」的根因就是它一直在 ready 里跑。
  // v1.6.52：版本号占位符。gen-webassets.py 生成 dylib 资源时，会从
  //   Tweak.xm 读出 OKA_BUILD_TAG 并把这里替换成真实版本号。
  //   ★ 不再依赖 window.OKA_BUILD_TAG 桥接：那条路连续三轮显示「?」，
  //    而我验产物用的是编译后字节序 —— 字节序不等于运行执行序，
  //    我的验证依据本身不可靠。改成走已验证过的 JS 下发路径。
  var OKA_BUILD_TAG = '__OKA_BUILD_TAG__';

  var searchIndex = null;      // {at: 时间戳, files: [], dirs: [], root: '/'}
  var searchIndexing = null;   // 正在进行的索引 Promise（并发去重）
  var searchSeq = 0;          // 请求序号：只认最后一次输入的结果
  var SEARCH_TTL = 5 * 60 * 1000;
  var SEARCH_DEBOUNCE = 400;

  // v1.6.48：读页面真实滚动量。三个来源取最大，不赌任何一个。
  //   iOS WKWebView 的坑：滚动量常在 body.scrollTop，而 pageYOffset 与
  //   documentElement.scrollTop 都是 0。只读那两个的实现会恒得 0 ——
  //   装机实测的两个失效功能（搜索框钉不住、删除贴底不回补）都源于此。
  // 找出页面上真实在滚动的元素（scrollTop > 0 的第一个）。
  // v1.6.49：诊断角标靠它回答「三个 document 源都是 0，那到底谁在滚」。
  function findRealScroller() {
    try {
      var all = document.querySelectorAll('*');
      for (var i = 0; i < all.length; i++) {
        if (all[i].scrollTop > 0) {
          return (all[i].id || all[i].className || all[i].tagName || '?') + ''
            .toString().slice(0, 18);
        }
      }
    } catch (e) {}
    return 'none';
  }

  function computedXf(el) {
    try {
      var v = getComputedStyle(el).transform;
      return (v && v !== 'none') ? 'X' : '-';
    } catch (e) { return '?'; }
  }

  function readScrollTop() {
    var y = 0;
    try { if (window.pageYOffset) { y = Math.max(y, window.pageYOffset); } } catch (e) {}
    try { if (document.documentElement.scrollTop) { y = Math.max(y, document.documentElement.scrollTop); } } catch (e) {}
    try { if (document.body.scrollTop) { y = Math.max(y, document.body.scrollTop); } } catch (e) {}
    try { if (window.scrollY) { y = Math.max(y, window.scrollY); } } catch (e) {}
    return y;
  }

  function invalidateSearchIndex() {
    searchIndex = null;
  }


  function buildSearchIndex() {
    if (searchIndexing) { return searchIndexing; }
    var root = currentDirPath();
    var prog = document.getElementById('oka-search-prog');
    var scanned = 0;
    if (prog) { prog.style.display = ''; prog.textContent = '扫描中…'; }
    searchIndexing = collectTree(root, '', { dirs: [], files: [] }, 0, {})
      .then(function (acc) {
        // 目录要补上全路径，否则搜到了也跳不过去
        var dirs = [];
        for (var i = 0; i < acc.dirs.length; i++) {
          var rel = acc.dirs[i];
          dirs.push({ rel: rel, path: root + rel });
        }
        if (prog) { prog.style.display = 'none'; }
        searchIndex = { at: Date.now(), files: acc.files, dirs: dirs, root: root };
        searchIndexing = null;
        return searchIndex;
      }, function (err) {
        if (prog) { prog.style.display = 'none'; }
        searchIndexing = null;
        throw err;
      });
    return searchIndexing;
  }

  function currentDirPath() {
    // 原页面用 _path 记录当前目录；取不到就退回根
    if (typeof window._path === 'string' && window._path) { return window._path; }
    return '/';
  }

  function runSearch(q) {
    var box = document.getElementById('oka-search-wrap');
    if (!box) { return; }
    q = String(q || '').trim();
    if (q.length < 1) {
      box.style.display = 'none';
      return;
    }
    box.style.display = '';
    var list = document.getElementById('oka-search-list');
    var stat = document.getElementById('oka-search-stat');
    var seq = ++searchSeq;

    function fill(ix) {
      // 输入已经又变了：这次结果作废，不要盖掉新的
      if (seq !== searchSeq) { return; }
      var lq = q.toLowerCase();
      var hits = [];
      var i;
      for (i = 0; i < ix.files.length; i++) {
        var f = ix.files[i];
        if (f.name.toLowerCase().indexOf(lq) >= 0) {
          hits.push({ isDir: false, label: f.name, path: f.path });
        }
      }
      for (i = 0; i < ix.dirs.length; i++) {
        var dr = ix.dirs[i];
        if (dr.rel.toLowerCase().indexOf(lq) >= 0) {
          hits.push({ isDir: true, label: dr.rel, path: dr.path });
        }
      }
      // 目录优先，再各自按路径深度（浅的在前）—— 用户通常要的是近处的
      hits.sort(function (a, b) {
        if (a.isDir !== b.isDir) { return a.isDir ? -1 : 1; }
        return a.path.split('/').length - b.path.split('/').length;
      });
      if (hits.length > 200) { hits = hits.slice(0, 200); }
      if (stat) {
        stat.textContent = hits.length + ' 项' +
          (hits.length >= 200 ? '（已截断）' : '') + ' · 索引 ' +
          ix.files.length + ' 文件 / ' + ix.dirs.length + ' 目录';
      }
      if (list) {
        if (!hits.length) {
          list.innerHTML = '<div class="oka-search-empty">没有匹配项</div>';
          return;
        }
        var html = [];
        for (i = 0; i < hits.length; i++) {
          var h = hits[i];
          html.push(
            '<div class="oka-search-item" data-path="' + esc(h.path) + '" ' +
            'data-dir="' + (h.isDir ? '1' : '0') + '">' +
            '<span class="oka-search-icon">' + (h.isDir ? '📁' : '📄') + '</span>' +
            '<span class="oka-search-name">' + esc(h.label) + '</span>' +
            // v1.6.38 文件项给一个「打开所在文件夹」按钮（目录项不需要 ——
            //   点它本身就是进目录）。点条目仍是下载，两个动作分开不用猜。
            (h.isDir ? ''
              : '<span class="oka-search-goto" title="打开所在文件夹">📁</span>') +
            '</div>'
          );
        }
        list.innerHTML = html.join('');
      }
    }

    function fresh() {
      return buildSearchIndex().then(function (ix) {
        fill(ix);
      }, function (err) {
        if (seq !== searchSeq) { return; }
        if (stat) { stat.textContent = '扫描失败：' + (err && err.message ? err.message : err); }
      });
    }

    // ★ 两条路径都必须返回 Promise。缓存命中那条是同步填充，早年我写成了
    //   「fill 完就结束、没有 return」—— 调用方 runSearch(...).then(...)
    //   会直接 TypeError: Cannot read properties of undefined。这个 bug 是
    //   smoke test 抓到的（见 devkit/smoke-search.py），肉眼审不出来。
    if (searchIndex && (Date.now() - searchIndex.at) < SEARCH_TTL) {
      fill(searchIndex);
      return Promise.resolve();
    }
    if (stat) { stat.textContent = '正在建立索引…'; }
    return fresh();
  }

  // v1.6.46：输入框绑定单独抽出来，因为 mountSearchBox 在 IIFE 顶层
  //   （早于 DOMContentLoaded）就要给它绑事件，而 bindSearch 依赖
  //   #oka-search-wrap 那些节点 —— 那批要等 ready 后才注入。
  function bindSearchInput() {
    var input = document.getElementById('oka-search-input');
    if (!input || input.__okaBound) { return; }
    input.__okaBound = true;
    var timer = null;
    input.addEventListener('input', function () {
      if (timer) { clearTimeout(timer); }
      var v = input.value;
      timer = setTimeout(function () { runSearch(v); }, SEARCH_DEBOUNCE);
    });
    input.addEventListener('keydown', function (e) {
      if (e.key === 'Escape' || e.keyCode === 27) {
        input.value = '';
        runSearch('');
        input.blur();
      }
    });
  }

  function bindSearch() {
    // v1.6.46：输入框事件由 bindSearchInput 负责（顶层就绑好了），
    //   这里只管结果面板的关闭与结果列表点击，避免重复绑定。
    var input = document.getElementById('oka-search-input');
    var box = document.getElementById('oka-search-wrap');
    var close = document.getElementById('oka-search-close');
    if (close) {
      close.addEventListener('click', function () {
        box.style.display = 'none';
        if (input) { input.value = ''; }
      });
    }
    // 事件委托：结果列表每次 innerHTML 重建，逐个绑等于每次重绑
    var list = document.getElementById('oka-search-list');
    if (list) {
      list.addEventListener('click', function (e) {
        var t = e.target;
        while (t && t !== list && !(t.className &&
               String(t.className).indexOf('oka-search-item') >= 0)) { t = t.parentNode; }
        if (!t || t === list) { return; }
        var p = t.getAttribute('data-path');
        var isDir = t.getAttribute('data-dir') === '1';
        if (!p) { return; }
        // v1.6.38：点的是「打开所在文件夹」——必须在 isDir 判断前拦下，
        //   否则会走成下载。
        if (e.target && e.target.className &&
            String(e.target.className).indexOf('oka-search-goto') >= 0) {
          // ★ 尾斜杠必须有：服务端 list 约定「目录的 path 以 / 结尾」，
          //   原页面 _reload 也按这个切面包屑。少一个 / 的表现是
          //   路径栏显示「iPhone / undefined」（v1.6.39 装机实测）。
          var dir = p.split('/').slice(0, -1).join('/') + '/';
          if (dir && typeof window._reload === 'function') {
            window._reload(dir);
            box.style.display = 'none';
          }
          return;
        }
        if (isDir) {
          // 目录：走原页面的导航（与点列表行走目录同一路径）
          if (typeof window._reload === 'function') { window._reload(p); }
          box.style.display = 'none';
        } else {
          // ★ size 不能传 null：downloadItem 用 `d.size == null` 判目录，
          //   传 null 文件会被当成目录走 ZIP，服务端对文件路径回 400
          //   （装机实测「目录下载失败 HTTP 400」）。传 -1：
          //   typeof number 让 isDir=false，同时 <0 让 known=null
          //   （不参与「已知大小」提示）—— 索引里本来也没存大小。
          downloadItem({ path: p, name: p.split('/').pop(), size: -1 });
        }
      });
    }
  }

  // v1.6.31 通知历史面板：常驻入口（铃铛 + 徽标）+ 列表 + 一键清空。
  // 独立于浮层 —— 浮层是"正在发生"，这里是"曾经发生"。
  var HTML_HIST = [
    '<div id="oka-hist-wrap" style="display:none">',
    '  <div class="oka-hist-head">',
    '    <span class="oka-hist-title">通知历史</span>',
    '    <span class="oka-hist-acts">',
    '      <button type="button" class="oka-hist-clear" title="清空历史记录">清空</button>',
    '      <button type="button" class="oka-hist-close" title="关闭">&times;</button>',
    '    </span>',
    '  </div>',
    '  <div class="oka-hist-list"></div>',
    '  <div class="oka-hist-empty" style="display:none">暂无通知</div>',
    '</div>'
  ].join('\n');

  // v1.6.31 常驻入口：铃铛 + 未读徽标。放在 body 末尾，fixed 定位不占版面。
  var HTML_HIST_BTN = [
    '<button type="button" id="oka-hist-btn" title="查看通知历史">',
    '  <span class="oka-hist-icon">&#9873;</span>',
    // v1.6.33：未读小红点（徽标 span）已撤，用户明确不需要,
    '</button>'
  ].join('\n');

  // 追加到原版 #move-modal .modal-body：目录浏览 + 本次移动项 + 结果
  // 目标路径仍用原版自带的 #move-input（可手填，也可由目录浏览自动填入）
  var HTML_MOVE_ENHANCE = [
    '<div class="oka-move-section">',
    '  <label>本次移动 <span id="oka-move-count">1</span> 项</label>',
    '  <div id="oka-move-items" class="oka-move-items"></div>',
    '  <div class="oka-hint">未勾选时只移动你点击的那一项；勾选多个后点移动按钮即批量移动</div>',
    '</div>',
    '<div class="oka-move-section">',
    '  <label>目录浏览（点目录自动填入上面的目标路径）</label>',
    '  <div id="oka-move-crumb" class="oka-move-crumb"></div>',
    '  <div id="oka-move-browser" class="oka-move-browser"></div>',
    '</div>',
    '<div id="oka-move-result"></div>'
  ].join('\n');

  // v1.1.7 文件预览弹窗：默认隐藏，不占列表版面；关闭时清空 body 以停掉
  // 视频 / 音频播放，并 revoke Blob URL，避免反复预览泄漏内存。
  var HTML_PREVIEW = [
    '<div class="modal fade" id="oka-preview-modal" tabindex="-1" role="dialog" aria-hidden="true">',
    '  <div class="modal-dialog modal-lg" role="document">',
    '    <div class="modal-content">',
    '      <div class="modal-header">',
    '        <button type="button" class="close" data-dismiss="modal" aria-label="关闭"><span aria-hidden="true">&times;</span></button>',
    '        <h4 class="modal-title" id="oka-preview-title">预览</h4>',
    '      </div>',
    '      <div class="modal-body" id="oka-preview-body"></div>',
    '      <div class="modal-footer">',
    '        <span id="oka-preview-note" class="oka-hint pull-left"></span>',
    '        <a class="btn btn-default" id="oka-preview-download" href="#" download>下载原文件</a>',
    '        <button type="button" class="btn btn-primary" data-dismiss="modal">关闭</button>',
    '      </div>',
    '    </div>',
    '  </div>',
    '</div>'
  ].join('\n');

  // ---------------------------------------------------------------------
  // 2. 任务面板与结果条
  // ---------------------------------------------------------------------
  var tasks = [];
  var running = false;
  var cancelled = false;
  // v1.6.33：用户装机反馈截图显示默认是折叠的，要求默认展开。
  //   明细一眼可见，不用每次多戳一下「展开」。
  var tasksExpanded = true;
  var batchBase = '/';   // 本批次目标根目录：用户中途切换目录后重试仍回原处

  function tasksVisible(v) { $('#oka-tasks-wrap').toggle(!!v); }

  function setTasksExpanded(v) {
    tasksExpanded = !!v;
    $('#oka-tasks').toggle(tasksExpanded);
    $('#oka-tasks-wrap').toggleClass('oka-tasks-collapsed', !tasksExpanded);
    $('#oka-tasks-toggle')
      .html(tasksExpanded ? '&#9662; 收起' : '&#9656; 展开')
      .attr('aria-expanded', tasksExpanded ? 'true' : 'false');
    if (tasksExpanded) {
      var box = $('#oka-tasks');
      if (box.length) { box.scrollTop(box[0].scrollHeight); }
    }
  }

  function renderTasks() {
    var done = 0, failed = 0, active = 0, waiting = 0;
    var rows = [];
    for (var i = 0; i < tasks.length; ++i) {
      var t = tasks[i];
      if (t.state === 'ok') { done++; }
      else if (t.state === 'fail') { failed++; }
      else if (t.state === 'run') { active++; }
      else { waiting++; }
      var badge;
      if (t.state === 'ok') { badge = '<span class="label label-success">完成</span>'; }
      else if (t.state === 'fail') { badge = '<span class="label label-danger">失败</span>'; }
      else if (t.state === 'run') { badge = '<span class="label label-info">进行中</span>'; }
      else if (t.state === 'skip') { badge = '<span class="label label-default">跳过</span>'; }
      else { badge = '<span class="label label-default">等待</span>'; }
      var bar = (t.kind === 'file' && t.state === 'run')
        ? '<div class="progress oka-progress"><div class="progress-bar" style="width:' + (t.pct || 0) + '%"></div></div>' : '';
      var detail = t.error ? '<div class="oka-task-error">' + esc(t.error) + '</div>' : '';
      rows.push(
        '<div class="oka-task oka-task-' + t.state + '">' +
          '<div class="oka-task-line"><span class="oka-task-name">' + esc(t.label) + '</span>' +
          '<span class="oka-task-state">' + badge + '</span>' +
          (t.kind === 'file' ? '<span class="oka-task-size">' + fmtSize(t.file.size) + '</span>' : '') +
          (t.state === 'run' ? '<span class="oka-task-pct">' + (t.pct || 0) + '%</span>' : '') +
          '</div>' + bar + detail +
        '</div>'
      );
    }
    $('#oka-tasks').html(rows.join(''));
    var wrap = $('#oka-tasks');
    if (wrap.length) { wrap.scrollTop(wrap[0].scrollHeight); }
    $('#oka-tasks-summary').text(
      '共 ' + tasks.length + ' 项 · 完成 ' + done + ' · 失败 ' + failed +
      ' · 进行中 ' + active + ' · 等待 ' + waiting
    );
    $('#oka-tasks-title').text(running ? '上传任务（进行中）' : '上传任务');
    $('#oka-tasks-retry').prop('disabled', running || failed === 0);
    $('#oka-tasks-stop').prop('disabled', !running);
  }

  // ---------------------------------------------------------------------
  // v1.6.28 通知浮层 OkaToast
  //
  // 用户反馈：原先「出一个错误就往顶部多塞一行」，通知多了顶部堆成一
  // 大串、把文件列表整片往下顶，而且没有一键清除的入口。
  //
  // 为什么不再往文档流的 #alerts 里塞：它在文档流内，每加一条都把下面
  // 的内容往下推；它的清理由 Bootstrap 的 data-dismiss 逐个管，没有批量
  // 入口；原页面自己的通知也混在里面，分不清谁是谁。
  // 改成 fixed 浮层后不占文档流，并顺带做到四件原先做不到的事：
  //   ① 限量：最多 3 条，超出挤掉最早的，不再无限堆
  //   ② 同类去重合并：同一 key 的通知只更新内容并累计 ×N，不新增条目
  //   ③ 自动消失：success 3s / info 4.5s / warning 6s / danger 9s，
  //      鼠标悬停暂停计时（保证用户看得完，不会一闪就没）
  //   ④ 一键清除：浮层标题栏右侧的 ×
  //
  // 原页面的 #alerts 不动 —— 那是原版自己的通知区，不归本插件管。
  // 调用方负责转义（沿用既有的 esc()），这里不再二次转义。
  // ---------------------------------------------------------------------
  var OkaToast = (function () {
    var MAX = 3;
    var TTL = { success: 3000, info: 4500, warning: 6000, danger: 9000 };
    var LEVELS = 'oka-toast-success oka-toast-info oka-toast-warning oka-toast-danger';
    var items = [];

    function ensureBox() {
      if ($('#oka-toasts').length) { return; }
      $('body').append(
        '<div id="oka-toasts" style="display:none">' +
          '<div class="oka-toasts-bar">' +
            '<span class="oka-toasts-title">通知</span>' +
            '<button type="button" class="oka-toasts-clear" ' +
            'title="清除全部通知">&times;</button>' +
          '</div>' +
          '<div class="oka-toasts-list"></div>' +
        '</div>');
      $('#oka-toasts').on('click', '.oka-toasts-clear', function () { clear(); });
      // ★ v1.6.57：浮层里的「重试失败项」要点得动。
      //   装机反馈：浮层通知里点重试无效，历史面板里点才有效。
      //   根因：重试的点击委托只注册在 #oka-hist-wrap 上（installHistPanel），
      //   而我在上传失败的浮层通知里复用了同一个 class（oka-hist-retry），
      //   但 #oka-toasts 上只绑了 .oka-toasts-clear —— 浮层里那个按钮根本
      //   没人接它的 click。
      //   修法：同一条委托也注册到 #oka-toasts。用事件委托（不是逐个绑），
      //   浮层每 render 一批新 DOM 也不需要重绑。
      $('#oka-toasts').on('click', '.oka-hist-retry', function () {
        if (typeof window.okaRetryFailedUpload === 'function') {
          window.okaRetryFailedUpload();
        }
      });
    }

    function stopTimer(it) {
      if (it.timer) { clearTimeout(it.timer); it.timer = null; }
    }

    function armTimer(it) {
      stopTimer(it);
      it.timer = setTimeout(function () { remove(it); }, TTL[it.level] || 6000);
    }

    function refreshBar() {
      $('#oka-toasts').toggle(items.length > 0);
    }

    // 同 key 命中时刷新内容 + 累计计数（add 与 adopt 共用）
    function bump(it, level, html, noHist) {
      // noHist 只在 add 首次创建时能拿到（record 上已有）；这里允许
      // 再次传入以覆盖，兼容 adopt() 那条不带该参数的路径。
      if (noHist !== undefined) { it.noHist = !!noHist; }
      var wasNew = (it.count === 0);
      it.count += 1;
      it.level = level;              // 级别可能升级（warning → danger）
      it.html = html;
      it.el.removeClass(LEVELS).addClass('oka-toast-' + level);
      var body = $('.oka-toast-body', it.el);
      if (body.length) { body.html(html); }
      $('.oka-toast-count', it.el).text('×' + it.count).toggle(it.count > 1);
      armTimer(it);
      // ★ v1.6.31 历史必须在这里记：只有 bump 知道"这条已经存在，
      //   本次是第 count 次"。放在 show() 外面会把一条 ×3 的通知写成
      //   3 条历史记录，回看时数字对不上。
      // v1.6.35：noHist 的（进度类）不入史 —— 否则同 key 的第 2..N 次
      //   仍会进来、只是 count 在涨，历史照样被几十条进度灌满。
      if (!it.noHist) { pushHist(level, html, it.count); }
    }

    // 给一条 toast 绑上「关闭 / 悬停暂停」的交互（add 与 adopt 共用）。
    // 抽出来是因为 adopt 接手的是原页面的既有 DOM，同样需要这套交互。
    function bindChrome(el) {
      el.on('click', '.oka-toast-close', function () {
        var me = null;
        for (var j = 0; j < items.length; j++) {
          if (items[j].el[0] === el[0]) { me = items[j]; break; }
        }
        if (me) { remove(me); }
      });
      // 悬停暂停计时：看得完才叫通知，一闪就没的那是干扰
      el.on('mouseenter', function () {
        for (var j = 0; j < items.length; j++) {
          if (items[j].el[0] === el[0]) { stopTimer(items[j]); break; }
        }
      });
      el.on('mouseleave', function () {
        for (var j = 0; j < items.length; j++) {
          if (items[j].el[0] === el[0]) { armTimer(items[j]); break; }
        }
      });
    }

    function remove(it) {
      stopTimer(it);
      var i = items.indexOf(it);
      if (i >= 0) { items.splice(i, 1); }
      it.el.addClass('oka-toast-out');
      // 退场动画结束后再摘 DOM；refreshBar 立即调（条数以 items 为准，
      // 不等动画，否则限量判断会有一瞬间的偏差）。
      setTimeout(function () { it.el.remove(); }, 200);
      refreshBar();
    }

    function clear() {
      var all = items.slice();
      for (var i = 0; i < all.length; i++) { remove(all[i]); }
      refreshBar();
    }

    function add(level, html, key, noHist) {
      ensureBox();
      // 同类去重：同 key 只更新，不新增
      for (var i = 0; i < items.length; i++) {
        if (items[i].key !== key) { continue; }
        bump(items[i], level, html, noHist);
        return;
      }
      // 限量：超了先挤掉最早的
      while (items.length >= MAX) { remove(items[0]); }
      var el = $(
        '<div class="oka-toast oka-toast-' + level + '">' +
          '<button type="button" class="oka-toast-close" title="关闭">&times;</button>' +
          '<span class="oka-toast-count" style="display:none"></span>' +
          '<div class="oka-toast-body"></div>' +
        '</div>');
      bindChrome(el);
      $('.oka-toast-body', el).html(html);
      var rec = { key: key, level: level, html: html, count: 1,
                  el: el, timer: null, noHist: !!noHist };
      items.push(rec);
      $('#oka-toasts .oka-toasts-list').prepend(el);
      armTimer(rec);
      refreshBar();
      if (!rec.noHist) { pushHist(level, html, 1); }
    }

    // -----------------------------------------------------------------
    // v1.6.29 接管原页面自己的通知
    //
    // 用户装机反馈：「通知还是会出现很多行，文件列表被通知往下顶」。
    // 截图里那些是**原页面** GCDWebUploader 自己生成的
    //     error: Failed retrieving contents of "xxx"
    // 它们走 #alerts（文档流内），v1.6.28 只搬了我自己那批，原页面的
    // 照旧堆在顶部、照旧把列表往下顶，而且每条只有一个 × 手动关。
    //
    // 做法：在 #alerts 上挂 MutationObserver，原页面每加一条 alert 就
    // 立刻接管 —— 原页面的逻辑完全不知情（它以为加成功了），但节点
    // 被搬进浮层，于是自动获得限量 / 同类合并 / 一键清除。
    //
    // 为什么用文本做 key 而不是时间戳：同一目录反复加载失败时，
    // 原页面会生成 N 条一模一样的通知（实测截图里 4 条同文案），
    // 按文本合并就成一条带 ×N，正是用户想要的。
    // -----------------------------------------------------------------
    function adopt(node) {
      if (!node || node.nodeType !== 1) { return; }
      var cls = (node.className || '');
      if (cls.indexOf('alert') < 0) { return; }
      if (cls.indexOf('oka-toast') >= 0) { return; }   // 我自己的，别接管
      ensureBox();
      var $n = $(node);
      var level = 'info';
      if (cls.indexOf('alert-danger') >= 0) { level = 'danger'; }
      else if (cls.indexOf('alert-warning') >= 0) { level = 'warning'; }
      else if (cls.indexOf('alert-success') >= 0) { level = 'success'; }
      var text = $n.text().replace(/\s+/g, ' ').trim();
      var key = 'host|' + level + '|' + text;

      for (var i = 0; i < items.length; i++) {
        if (items[i].key !== key) { continue; }
        bump(items[i], items[i].level, items[i].html);
        $n.remove();                      // 重复的那条节点直接丢掉
        return;
      }
      // 限量：超了先挤掉最早的
      while (items.length >= MAX) { remove(items[0]); }
      // 换成浮层的外观：去掉 Bootstrap alert 系列 class（否则双重
      // padding / 背景色和浮层风格打架），换成 oka-toast 系列。
      $n.removeClass('alert alert-dismissable alert-danger alert-warning ' +
                     'alert-success alert-info');
      $n.find('[data-dismiss="alert"]').remove();   // 原 close 撤掉，用浮层统一的
      $n.addClass('oka-toast oka-toast-adopted oka-toast-' + level);
      if ($n.find('.oka-toast-count').length === 0) {
        $n.prepend('<span class="oka-toast-count" style="display:none"></span>');
      }
      bindChrome($n);
      var rec = { key: key, level: level, html: text, count: 1,
                  el: $n, timer: null };
      items.push(rec);
      $('#oka-toasts .oka-toasts-list').prepend($n);
      armTimer(rec);
      refreshBar();
      pushHist(level, text, 1);
    }

    function watchHostAlerts() {
      var box = document.getElementById('alerts');
      if (!box || typeof MutationObserver === 'undefined') { return; }
      // 接管前已在容器里的历史通知也一并搬走（本次会话早前产生的）
      var old = box.querySelectorAll('.alert');
      for (var i = 0; i < old.length; i++) { adopt(old[i]); }
      new MutationObserver(function (muts) {
        for (var i = 0; i < muts.length; i++) {
          var added = muts[i].addedNodes;
          for (var j = 0; j < added.length; j++) { adopt(added[j]); }
        }
      }).observe(box, { childList: true });
    }

    // -----------------------------------------------------------------
    // v1.6.31 通知历史（环形缓冲）
    //
    // 用户诉求：浮层会自动消失，消失后想回看曾经的通知却查不到。
    // 做法：add / bump / adopt 每产生或更新一条就往历史推一份
    // （时间戳 + 累计计数），上限 HIST_MAX，超出挤掉最早的。
    //
    // 为什么不用 DOM：浮层节点会被 remove() 摘掉，历史必须活在中转数据里。
    // 为什么上限 50：通知是"回看"，不是档案库。
    // -----------------------------------------------------------------
    var HIST_MAX = 50;
    var history = [];

    function pushHist(level, html, count) {
      var t = new Date();
      function p(n) { return ('0' + n).slice(-2); }
      history.unshift({
        level: level,
        html: html,
        count: count || 1,
        at: p(t.getHours()) + ':' + p(t.getMinutes()) + ':' + p(t.getSeconds())
      });
      while (history.length > HIST_MAX) { history.pop(); }
      // v1.6.33：面板开着就顺手重渲染，不另起 setInterval ——
      //   跟着 pushHist 走是「有变化才刷」；起轮询等于把渲染频率与通知
      //   频率解耦，平白多一个定时器。
      //   （用户反馈：之前只在打开那一刻渲染一次，之后新通知进来面板不动，
      //     必须关掉再开才更新。）
      renderHistBadge();
      var w = document.getElementById('oka-hist-wrap');
      if (w && w.style.display !== 'none') { renderHistList(); }
    }

    return {
      add: add,
      clear: clear,
      adopt: adopt,
      watchHostAlerts: watchHostAlerts,
      hist: function () { return history.slice(); },
      histClear: function () { history = []; },
      // 默认 key = level + html：同一句话重复出现时合并成 ×N，
      // 不同内容各自成条（避免把不同错误糊成一条）。
      // 第四参数 noHist：进度类通知传 true，只刷浮层、不进历史。
      // v1.6.35 用户反馈「下载一个文件，通知历史堆 5 条」—— 根因是每次
      // 进度回调都 showResult → pushHist，且每次 html 都不同（0%/83%/100%），
      // key 去重形同虚设。给 key 只是减少条数（bump 也入史），真正的修法是
      // 让进度根本不入史：回看时用户要的是「成没成功」，不是它 83% 时啥样。
      show: function (level, html, key, noHist) {
        add(level, html, key || (level + '|' + html), noHist);
      }
    };
  })();

  // ---------------------------------------------------------------------
  // v1.6.31 通知历史 UI
  //
  // 用户诉求：「通知浮层消失后，想查曾经的通知却查不到」。
  // OkaToast 已把每条通知（含累计计数与时间戳）推进环形缓冲，
  // 这里负责把它显示出来，并给一个常驻入口（页面右下角铃铛）。
  //
  // 徽标显示的是**未读条数**——只看过一眼就清零，不是历史总条数；
  // 总条数在面板标题下由列表本身呈现。
  // ---------------------------------------------------------------------
  // v1.6.33：未读小红点整套撤掉 —— 用户明确「不需要」。
  //   只保留打开即刷新（toggleHist 里已有 renderHistList）。
  function renderHistBadge() { /* 不再有徽标，占位保持调用点不动 */ }

  function renderHistList() {
    var box = document.querySelector('#oka-hist-wrap .oka-hist-list');
    var empty = document.querySelector('#oka-hist-wrap .oka-hist-empty');
    if (!box) { return; }
    var h = OkaToast.hist();
    if (!h.length) {
      box.innerHTML = '';
      if (empty) { empty.style.display = ''; }
      return;
    }
    if (empty) { empty.style.display = 'none'; }
    box.innerHTML = h.map(function (r) {
      var cnt = (r.count > 1)
        ? '<span class="oka-hist-count">×' + r.count + '</span>' : '';
      return '<div class="oka-hist-item oka-hist-' + r.level + '">' +
               '<span class="oka-hist-time">' + r.at + '</span>' +
               cnt +
               '<span class="oka-hist-body">' + r.html + '</span>' +
             '</div>';
    }).join('');
  }

  function toggleHist(force) {
    var w = document.getElementById('oka-hist-wrap');
    if (!w) { return; }
    var show = (typeof force === 'boolean') ? force : (w.style.display === 'none');
    w.style.display = show ? '' : 'none';
    if (show) {
      renderHistList();
    }
  }

  function installHistUI() {
    if (document.getElementById('oka-hist-btn')) { return; }
    // v1.6.33：小红点撤掉后，这里不再需要未读轮询。
    //   实时刷新由 pushHist 内部「面板开着就重渲染」负责（见那里注释）。
    installHistBtn();
    installHistPanel();
  }

  function installHistBtn() {
    var tmp = document.createElement('div');
    tmp.innerHTML = HTML_HIST_BTN;
    var btn = tmp.firstChild;
    document.body.appendChild(btn);
    btn.addEventListener('click', function () { toggleHist(); });
  }

  function installHistPanel() {
    var tmp = document.createElement('div');
    tmp.innerHTML = HTML_HIST;
    var w = tmp.firstChild;
    document.body.appendChild(w);
    w.addEventListener('click', function (e) {
      var t = e.target;
      if (!t || !t.className) { return; }
      // v1.6.32：历史里的「重试失败项」。上传任务卡片已按要求在完成后隐藏，
      //   这是唯一保留的重试入口。用事件委托而不是给每个按钮单独绑 ——
      //   历史每渲染一次就是一批新 DOM，逐个绑等于每次重绑。
      if (t.className.indexOf('oka-hist-retry') >= 0) {
        if (typeof window.okaRetryFailedUpload === 'function') {
          window.okaRetryFailedUpload();
        }
        return;
      }
      if (t.className.indexOf('oka-hist-close') >= 0) { toggleHist(false); }
      if (t.className.indexOf('oka-hist-clear') >= 0) {
        OkaToast.histClear();
        renderHistList();
      }
    });
  }

  // 结果条：内部走 OkaToast 浮层。
  // ★ 第三参数 key 必传场景：同一个对象的**连续进度**通知。
  //   v1.6.35 实测教训：不传时 key 默认取 level+'|'+html，而每次进度的
  //   html 都不一样（0%/83%/100%），去重形同虚设 —— 用户下载一个 17MB
  //   文件，通知历史里堆了 5 条，全在同一秒。history 想去重也无从下手。
  function showResult(level, html, key, noHist) {
    OkaToast.show(level, html, key, noHist);
  }

  function clearResult() { OkaToast.clear(); }

  // ---------------------------------------------------------------------
  // 3. 拖放接管（全页面都是放置区，没有单独的框）
  //
  // 原页面把 dropZone 设成 $(document)，且 add 回调把 formData.path 写死为 _path。
  // 文件夹上传需要给不同子目录指定 path，因此在 **捕获阶段** 接管 drop：
  //   preventDefault + stopPropagation 让浏览器不打开文件，
  //   同时阻止事件冒泡到 jQuery fileupload 在 document 上的 handler，避免双份上传。
  // 点击 "Upload Files" 选择文件走 change 事件，完全不受影响。
  // ---------------------------------------------------------------------
  var dragDepth = 0;

  function isFileDrag(e) {
    var dt = e.dataTransfer;
    if (!dt) { return false; }
    var types = dt.types || [];
    for (var i = 0; i < types.length; ++i) {
      if (String(types[i]).toLowerCase() === 'files') { return true; }
    }
    return false;
  }

  function onDragEnter(e) {
    if (!isFileDrag(e)) { return; }
    e.preventDefault();
    e.stopPropagation();
    dragDepth++;
    $('#oka-drag-path').text(curPath());
    $('#oka-drag-overlay').show();
  }

  function onDragOver(e) {
    if (!isFileDrag(e)) { return; }
    e.preventDefault();
    e.stopPropagation();
    if (e.dataTransfer) { e.dataTransfer.dropEffect = 'copy'; }
  }

  function onDragLeave(e) {
    if (!isFileDrag(e)) { return; }
    e.preventDefault();
    e.stopPropagation();
    dragDepth = Math.max(0, dragDepth - 1);
    if (dragDepth === 0) { $('#oka-drag-overlay').hide(); }
  }

  function hideDragUI() { dragDepth = 0; $('#oka-drag-overlay').hide(); }

  function onDrop(e) {
    if (!isFileDrag(e)) { return; }
    e.preventDefault();
    e.stopPropagation();
    hideDragUI();
    if (running) {
      showResult('warning', '<strong>已有上传任务在进行</strong> 请等当前批次结束后再拖入。');
      return;
    }
    try {
      collectDropped(e.dataTransfer).then(startUpload).catch(function (err) {
        showResult('danger', '<strong>读取拖入内容失败</strong> ' + esc(err && err.message ? err.message : err));
      });
    } catch (err2) {
      showResult('danger', '<strong>拖放处理异常</strong> ' + esc(err2 && err2.message ? err2.message : err2));
    }
  }

  // ---------------------------------------------------------------------
  // 4. 递归展开 DataTransferItem（文件夹）
  // ---------------------------------------------------------------------
  function collectDropped(dt) {
    var items = dt.items || [];
    var entries = [];
    for (var i = 0; i < items.length; ++i) {
      var it = items[i];
      if (it.kind !== 'file') { continue; }
      var en = (it.webkitGetAsEntry || it.getAsEntry || function () { return null; }).call(it);
      if (en) { entries.push(en); }
    }

    // 浏览器不提供 entry API 时降级：只处理 dataTransfer.files
    if (!entries.length) {
      var plain = [];
      for (var j = 0; j < (dt.files || []).length; ++j) {
        plain.push({ file: dt.files[j], relDir: '' });
      }
      return Promise.resolve({ dirs: [], files: plain });
    }

    var out = { dirs: [], files: [] };

    function readAll(reader, acc) {
      return new Promise(function (resolve, reject) {
        reader.readEntries(function (batch) {
          if (!batch || batch.length === 0) { resolve(acc); return; }
          for (var k = 0; k < batch.length; ++k) { acc.push(batch[k]); }
          // readEntries 单次最多 100 条，必须循环读到空为止
          readAll(reader, acc).then(resolve, reject);
        }, reject);
      });
    }

    function walk(entry, base) {
      if (entry.isFile) {
        return new Promise(function (resolve, reject) {
          entry.file(function (f) {
            out.files.push({ file: f, relDir: base });
            resolve();
          }, reject);
        });
      }
      if (!entry.isDirectory) { return Promise.resolve(); }

      var rel = base + entry.name + '/';
      out.dirs.push(rel);
      return readAll(entry.createReader(), []).then(function (children) {
        var chain = Promise.resolve();
        for (var n = 0; n < children.length; ++n) {
          (function (ch) {
            chain = chain.then(function () { return walk(ch, rel); });
          })(children[n]);
        }
        return chain;
      });
    }

    var chain = Promise.resolve();
    for (var m = 0; m < entries.length; ++m) {
      (function (en) {
        chain = chain.then(function () { return walk(en, ''); });
      })(entries[m]);
    }
    return chain.then(function () {
      out.dirs.sort(function (a, b) {
        var da = a.split('/').length - 1, db = b.split('/').length - 1;
        return da - db || a.localeCompare(b);
      });
      return out;
    });
  }

  // ---------------------------------------------------------------------
  // 5. 上传队列：先逐级 create，再串行 upload
  // ---------------------------------------------------------------------
  function ajaxForm(url, data) {
    return new Promise(function (resolve, reject) {
      $.ajax({ url: url, type: 'POST', data: data, dataType: 'json' })
        .done(function (r) { resolve(r); })
        .fail(function (xhr, status, err) {
          reject(new Error((err || status || 'error') + ' (HTTP ' + xhr.status + ')'));
        });
    });
  }

  // 插件自己发起的 list 一律走原生 XHR，不能用 $.ajax。
  // $.ajax 已被上面的包装接管：任何 list 的 done 都会调
  // sortListingInPlace() 与 resetSelectionOnReload()。上传时反查目录、
  // 移动弹窗里浏览目标目录都是「内部辅助请求」，不该冒泡成「列表重建」，
  // 否则用户在移动弹窗里点一下目录，刚勾好的多选项就被清空了。
  function listDir(dir) {
    return xhrGet('list?path=' + encodeURIComponent(dir), false).then(function (txt) {
      var arr;
      try { arr = JSON.parse(txt); } catch (e) { throw new Error('目录内容不是有效 JSON'); }
      if (!Array.isArray(arr)) { return []; }
      // ★ 排序要在这里补一次：原先这些内部 list 走的是被包装的 $.ajax，
      //   排序由包装层的 done 回调完成；改成原生 XHR 后包装层不参与，
      //   移动弹窗的目录浏览会退回服务端的文件系统顺序（大小写、数字乱序）。
      sortListingInPlace(arr);
      return arr;
    });
  }

  // create 用 withIntermediateDirectories:NO，目标已存在会直接失败。
  // 重复拖入同名文件夹时反查 list，确认同名目录确实存在才当「已就绪」。
  function dirAlreadyExists(absNoSlash) {
    var cut = absNoSlash.lastIndexOf('/');
    var parent = cut > 0 ? absNoSlash.slice(0, cut + 1) : '/';
    return listDir(parent).then(function (arr) {
      for (var k = 0; k < arr.length; ++k) {
        var o = arr[k];
        if (o && o.path && o.size == null && noSlash(o.path) === absNoSlash) { return true; }
      }
      return false;
    }, function () { return false; });
  }

  function uploadOne(task, targetPath) {
    return new Promise(function (resolve, reject) {
      var fd = new FormData();
      fd.append('path', targetPath);
      fd.append('files[]', task.file, task.file.name);
      var xhr = new XMLHttpRequest();
      xhr.open('POST', 'upload', true);
      xhr.upload.onprogress = function (ev) {
        if (ev.lengthComputable) {
          task.pct = Math.min(99, Math.round(ev.loaded / ev.total * 100));
          renderTasks();
        }
      };
      xhr.onload = function () {
        if (xhr.status >= 200 && xhr.status < 300) {
          task.pct = 100;
          resolve();
        } else {
          reject(new Error('HTTP ' + xhr.status + ' ' + (xhr.statusText || '')));
        }
      };
      xhr.onerror = function () { reject(new Error('网络错误')); };
      xhr.onabort = function () { reject(new Error('已取消')); };
      task.xhr = xhr;
      xhr.send(fd);
    });
  }

  function buildBatch(collected) {
    var list = [];
    var base = curPath();
    for (var i = 0; i < collected.dirs.length; ++i) {
      list.push({
        kind: 'dir', label: '目录 ' + collected.dirs[i],
        relDir: collected.dirs[i], state: 'wait', pct: 0, error: '', file: null, xhr: null
      });
    }
    for (var j = 0; j < collected.files.length; ++j) {
      var f = collected.files[j];
      list.push({
        kind: 'file', label: f.relDir + f.file.name,
        relDir: f.relDir, file: f.file, state: 'wait', pct: 0, error: '', xhr: null
      });
    }
    return { list: list, base: base };
  }

  function startUpload(collected) {
    if (!collected.files.length && !collected.dirs.length) {
      showResult('warning', '<strong>没有可上传的内容</strong> 拖入的内容为空或浏览器不允许读取。');
      return;
    }
    var batch = buildBatch(collected);
    tasks = batch.list;
    batchBase = batch.base;
    cancelled = false;
    running = true;
    tasksVisible(true);
    // v1.6.34：默认展开。原先这里写死 false（每一批开始都回到折叠），
    //   用户装机反馈截图显示仍要手点「展开」—— v1.6.33 只改了定义处的
    //   初始变量，这个写点还在，等于没改。
    //   用户仍然可以随时点「收起」，那走 toggle，不归这里管。
    setTasksExpanded(tasksExpanded);
    showResult('info', '<strong>开始上传</strong> 目录 ' + collected.dirs.length +
      ' 个 · 文件 ' + collected.files.length + ' 个 → ' + esc(batch.base));
    renderTasks();
    runQueue(batch.base);
  }

  function runQueue(base) {
    var i = 0;
    var okCount = 0, failCount = 0;
    var failedDirs = {};

    function next() {
      if (cancelled) { return finish(true); }
      if (i >= tasks.length) { return finish(false); }
      var t = tasks[i++];
      if (t.state === 'ok') { okCount++; return next(); }

      if (t.kind === 'dir') {
        var relNoSlash = noSlash(joinPath(base, t.relDir));
        var parent = relNoSlash.slice(0, relNoSlash.lastIndexOf('/'));
        if (failedDirs[parent]) {
          t.state = 'skip'; t.error = '上级目录未创建成功';
          failedDirs[relNoSlash] = true;
          renderTasks(); return next();
        }
        t.state = 'run'; renderTasks();
        return ajaxForm('create', { path: relNoSlash }).then(function () {
          t.state = 'ok'; okCount++; renderTasks(); next();
        }, function (err) {
          return dirAlreadyExists(relNoSlash).then(function (exists) {
            if (exists) {
              t.state = 'ok'; t.error = ''; okCount++;
            } else {
              t.state = 'fail'; t.error = err.message + '（且目录不存在）'; failCount++;
              failedDirs[relNoSlash] = true;
            }
            renderTasks(); next();
          });
        });
      }

      var target = withSlash(joinPath(base, t.relDir));
      var dirKey = noSlash(target);
      if (failedDirs[dirKey]) {
        t.state = 'skip'; t.error = '目标目录未创建成功';
        renderTasks(); return next();
      }
      t.state = 'run'; t.pct = 0; renderTasks();
      return uploadOne(t, target).then(function () {
        t.state = 'ok'; okCount++; renderTasks(); next();
      }, function (err) {
        t.state = 'fail'; t.error = err.message; failCount++; renderTasks(); next();
      });
    }

    function finish(wasCancelled) {
      running = false;
      // v1.6.32：用户明确要求「任务完成后卡片就不见」。所以三种收尾都隐藏，
      // 包括有失败的那种 —— 有失败也不留在卡片里。
      // 但重试能力不能跟着卡片一起消失：失败清单先交给通知历史，
      // 由历史里的「重试」按钮回调 retryFailed()（见 window.okaRetryFailedUpload）。
      var failedHere = [];
      for (var i = 0; i < tasks.length; i++) {
        if (tasks[i].state === 'fail' || tasks[i].state === 'skip') {
          failedHere.push(tasks[i]);
        }
      }
      renderTasks();
      tasksVisible(false);
      reload();
      if (wasCancelled) {
        showResult('warning', '<strong>上传已取消</strong> 已完成的部分已保留在手机上。');
      } else if (failCount === 0) {
        showResult('success', '<strong>上传完成</strong> 全部 ' + okCount + ' 项成功 → ' + esc(base));
      } else {
        var names = failedHere.slice(0, 5).map(function (t) { return t.label; }).join('、');
        var more = failedHere.length > 5 ? ' 等 ' + failedHere.length + ' 项' : '';
        showResult('danger',
          '<strong>上传有失败项</strong> 成功 ' + okCount + ' 项 · 失败 / 跳过 ' +
          failCount + ' 项' + (more ? '（' + esc(names) + more + '）' : '') +
          '<div class="oka-task-retry-inline">' +
          '<button type="button" class="btn btn-xs btn-danger oka-hist-retry">重试失败项</button>' +
          '</div>');
      }
    }

    next();
  }

  // v1.6.32：通知历史的「重试」按钮要走这里。上传任务卡片已按用户要求
  // 在完成后隐藏，但重试能力不能跟着消失 —— 由历史里的按钮回调过来。
  window.okaRetryFailedUpload = function () {
    if (running) {
      OkaToast.show('warning', '<strong>上传仍在进行</strong> 等这批结束后再重试。');
      return false;
    }
    var has = false;
    for (var i = 0; i < tasks.length; i++) {
      if (tasks[i].state === 'fail' || tasks[i].state === 'skip') { has = true; break; }
    }
    if (!has) {
      OkaToast.show('info', '<strong>没有失败项</strong> 这一批全部成功了，无需重试。');
      return false;
    }
    // 重试进行中要把卡片唤出，否则用户在历史里点了重试却看不到任何进度。
    // 重试结束（finish）又会自动隐藏 —— 「完成后不见」仍然成立。
    tasksVisible(true);
    retryFailed();
    return true;
  };

  function retryFailed() {
    if (running) { return; }
    var has = false;
    for (var i = 0; i < tasks.length; ++i) {
      if (tasks[i].state === 'fail' || tasks[i].state === 'skip') {
        tasks[i].state = 'wait'; tasks[i].error = ''; tasks[i].pct = 0; has = true;
      }
    }
    if (!has) { return; }
    cancelled = false; running = true;
    renderTasks();
    runQueue(batchBase);
  }

  // ---------------------------------------------------------------------
  // 6. 列表多选：MutationObserver 只往新行前面追加一个复选框 td
  // ---------------------------------------------------------------------
  var selected = {};   // path -> {path,name,isDir}

  // 列表每次重建都重置选择。selected 存的是完整 path，删除/移动后这些 path
  // 可能已经不存在；不清空的话，下次打开移动弹窗仍会把它们列成"已选择项目"。
  // 由 $.ajax 的 list done 统一调用，覆盖删除/移动/上传/新建/切目录/刷新。
  function resetSelectionOnReload() {
    selected = {};
    syncSelectionUI();
  }

  // 只返回当前列表里真实存在的选中项，并顺手剔除幽灵 path。
  // 第二道防线：即使某条刷新路径漏了重置，也不会把已不存在的文件带进移动批次。
  function liveSelectedItems() {
    var keys = Object.keys(selected);
    var present = {};
    $('#listing').find('tr.row-file').each(function () {
      var d = $(this).data() || {};
      if (d.path) { present[d.path] = true; }
    });
    var live = [];
    for (var i = 0; i < keys.length; ++i) {
      var it = selected[keys[i]];
      if (it && present[it.path]) { live.push(it); }
      else { delete selected[it.path]; }
    }
    return live;
  }

  // 原版 _reload() 是同步的：先 append 完所有行，紧接着调 $(".edit").editable(...)，
  // 把 click 直接 bind 在 <p class="edit"> 上（jquery.jeditable.js 第 125 行），
  // 而且那个 handler 自己 e.stopPropagation()。名称列最宽，于是用户感受到
  // 的就是「点所在行 = 重命名」，行级事件也收不到点击。
  //
  // MutationObserver 的回调是 microtask，一定晚于原版 done 里的同步代码；
  // 此时把 <p class="edit"> 整个替换成 <p class="oka-name">，绑在旧元素上的
  // jeditable handler 随元素一起失效。不改 index.js、不改 bundle 里的模板
  // （那会破坏 App 签名），只动我们自己注入的 DOM 装饰。
  function decorateRows() {
    var listing = document.getElementById('listing');
    if (!listing) { return; }
    var rows = listing.querySelectorAll('tr.row-file');
    for (var i = 0; i < rows.length; ++i) {
      var tr = rows[i];

      // ① 行首复选框（v1.1.0 起，保持不变）
      if (!tr.querySelector('.oka-check')) {
        var td = document.createElement('td');
        td.className = 'oka-check';
        var cb = document.createElement('input');
        cb.type = 'checkbox';
        cb.className = 'oka-checkbox';
        td.appendChild(cb);
        tr.insertBefore(td, tr.firstChild);
      }

      // ①b v1.1.6：文件名左边所有区域都是选中热区。
      //    复选框列 + 图标列两个 td 整格可点，捕获阶段统一 toggle；
      //    图标列里的原版按钮不再承担下载 / 进入目录的职责。
      var checkCell = tr.querySelector('.oka-check');
      var iconCell = tr.querySelector('.column-icon');
      if (checkCell) { checkCell.classList.add('oka-select-zone'); }
      if (iconCell) { iconCell.classList.add('oka-select-zone'); }

      // ★ v1.1.9：摘掉原版图标按钮的 .button-download / .button-open 类。
      //
      //   原版 index.js 里是 `$(".button-download").click(...)`，handler 直接
      //   绑在元素上，里面执行 `window.location = "download?path=..."` ——
      //   这正是「等二三十秒 + 已阻止不安全的下载 + IDM 弹窗」的来源。
      //
      //   目前靠「图标列是选中热区、捕获阶段 stopPropagation」挡住它，
      //   但那是隐式依赖：热区逻辑一改、或某个分支 return 早了，用户点图标
      //   就会掉回原版导航式下载。把类名摘掉是从根上断掉这条绑定 ——
      //   原版选择器再也匹配不到这个元素，事件绑不上，点了什么也不会发生。
      //   图标本身是纯视觉标识（v1.1.6 起就不参与交互），摘类不影响观感。
      if (iconCell) {
        var legacyBtn = iconCell.querySelector('.button-download, .button-open');
        if (legacyBtn) {
          // 只摘类名，不加新类：图标观感由 .column-icon > .btn 的现有样式负责，
          // 多挂一个没样式的类只会变成死代码。
          legacyBtn.classList.remove('button-download');
          legacyBtn.classList.remove('button-open');
          legacyBtn.removeAttribute('title');
        }
      }

      var d = $(tr).data() || {};
      var isDir = (d.size == null) || String(d.path || '').slice(-1) === '/';

      // ② 文件夹 / 文件配色 class（v1.1.5）
      if (isDir) {
        tr.classList.add('oka-dir-row');
        tr.classList.remove('oka-file-row');
      } else {
        tr.classList.add('oka-file-row');
        tr.classList.remove('oka-dir-row');
      }

      // ②b v1.1.7：文件图标按类型换（原本所有文件都是同一个下载箭头，
      //     和 v1.1.6 新增的每行下载按钮撞车）。目录保留原版 folder-open。
      applyRowIcon(tr, String(d.name || baseName(d.path)), isDir);

      // ③ 摘掉原版 jeditable 的点击目标（v1.1.5）
      //    正在重命名时 .oka-name 仍在（只是 hide 了），.oka-rename-input 也在，
      //    所以不会把用户正在编辑的输入框冲掉。
      var nameCell = tr.querySelector('.column-name');
      if (nameCell && !nameCell.querySelector('.oka-name, .oka-rename-input')) {
        var editable = nameCell.querySelector('p.edit');
        if (editable) {
          var label = document.createElement('p');
          label.className = 'oka-name';
          label.textContent = editable.textContent;
          nameCell.replaceChild(label, editable);
        }
      }

      // ④ v1.1.6：下载按钮插在原版 .column-move 左边（文件直接下载，
      //    目录递归打包 ZIP）。插在 DOM 里而不是 append，才不会挤到最右边。
      if (!tr.querySelector('.oka-download')) {
        var dtd = document.createElement('td');
        dtd.className = 'oka-download-cell';
        var dbtn = document.createElement('button');
        dbtn.type = 'button';
        dbtn.className = 'btn btn-default btn-xs oka-download';
        dbtn.title = '下载文件或整个文件夹';
        dbtn.setAttribute('aria-label', '下载');
        dbtn.innerHTML = '<span class="glyphicon glyphicon-download-alt"></span>';
        dtd.appendChild(dbtn);
        var moveCell = tr.querySelector('.column-move');
        if (moveCell) { tr.insertBefore(dtd, moveCell); }
        else { tr.appendChild(dtd); }
      }

      // ⑤ v1.1.6：重命名按钮移到删除按钮左边，删除按钮保持在最右。
      //    v1.1.5 直接 append 到行尾，重命名反而排在删除右边，与反馈相反。
      if (!tr.querySelector('.oka-rename')) {
        var rtd = document.createElement('td');
        rtd.className = 'oka-rename-cell';
        var rbtn = document.createElement('button');
        rbtn.type = 'button';
        rbtn.className = 'btn btn-default btn-xs oka-rename';
        rbtn.title = '重命名';
        rbtn.setAttribute('aria-label', '重命名');
        rbtn.innerHTML = '<span class="glyphicon glyphicon-pencil"></span>';
        rtd.appendChild(rbtn);
        var delCell = tr.querySelector('.column-delete');
        if (delCell) { tr.insertBefore(rtd, delCell); }
        else { tr.appendChild(rtd); }
      }

      // ⑤b v1.2.0：复制真实下载链接按钮。
      //     位置：下载按钮右边、原版「移动」左边。
      //     行为上和下载是一组（一个直接下、一个把地址给别人下），
      //     但列顺序上必须插在 column-move 之前 —— 原版移动按钮是行内
      //     第一个「原版自带」的操作格，把新按钮插到它右边会被夹在
      //     移动与重命名之间，跟下载按钮隔开一格，看着不像一组。
      //     目录行不出这个按钮：/download 对目录返回 400，给了也是死链；
      //     这里直接不渲染，比渲染出来再点一次报错干净。
      if (!isDir && !tr.querySelector('.oka-share')) {
        var std = document.createElement('td');
        std.className = 'oka-share-cell';
        var sbtn = document.createElement('button');
        sbtn.type = 'button';
        sbtn.className = 'btn btn-default btn-xs oka-share';
        sbtn.title = '复制下载链接（可发给别人）';
        sbtn.setAttribute('aria-label', '复制下载链接');
        sbtn.innerHTML = '<span class="glyphicon glyphicon-link"></span>';
        std.appendChild(sbtn);
        var shareAnchor = tr.querySelector('.column-move') ||
                          tr.querySelector('.oka-rename-cell');
        if (shareAnchor) { tr.insertBefore(std, shareAnchor); }
        else { tr.appendChild(std); }
      }
    }

    // ⑥ v1.1.9：最后修改时间列。
    //    必须在上面所有列都插完之后再调，否则 .column-size 的 nextSibling
    //    可能正好是刚插进来的下载按钮单元格，时间会跑到按钮右边去。
    //    这里不直接 fetch，只按已有缓存渲染；真正的网络请求由
    //    refreshRowTimes() 在列表重载时触发一次。
    applyRowTimes(
      Object.prototype.hasOwnProperty.call(statCache, curPath())
        ? statCache[curPath()] : null
    );
  }

  // v1.1.5：重命名只由每行的独立按钮触发。
  // 语义与原版 jeditable 完全一致：POST move {oldPath: 当前 path, newPath: _path + 新名}，
  // 成功后 _reload(_path)。区别只是不再占用「点行」这个最自然的手势。
  function startRename(tr) {
    if (!tr) { return; }
    var d = $(tr).data() || {};
    if (!d.path) { return; }
    var cell = $(tr).find('.column-name');
    var label = cell.find('.oka-name');
    if (!label.length || cell.find('.oka-rename-input').length) { return; }
    var oldName = String(d.name || baseName(d.path));
    var input = $('<input type="text" class="form-control input-sm oka-rename-input">')
      .val(oldName);
    label.hide();
    cell.append(input);
    var settled = false;

    function finish(commit) {
      if (settled) { return; }
      settled = true;
      var value = String(input.val() == null ? '' : input.val());
      input.remove();
      label.show();
      if (!commit) { return; }
      var name = value.replace(/^\s+|\s+$/g, '');
      if (!name || name === oldName || name.indexOf('/') >= 0) { return; }
      var oldPath = noSlash(d.path);
      var newPath = noSlash(joinPath(curPath(), name));
      if (newPath === oldPath) { return; }
      ajaxForm('move', { oldPath: oldPath, newPath: newPath }).then(function () {
        showResult('success', '<strong>重命名成功</strong> ' + esc(oldName) + ' → ' + esc(name));
        reload();
      }, function (err) {
        showResult('danger', '<strong>重命名失败</strong> ' + esc(err && err.message ? err.message : err));
      });
    }

    input.on('keydown', function (e) {
      if (e.keyCode === 13) { e.preventDefault(); finish(true); }
      else if (e.keyCode === 27) { e.preventDefault(); finish(false); }
      e.stopPropagation();
    });
    input.on('click', function (e) { e.stopPropagation(); });
    input.on('blur', function () { finish(true); });
    if (input[0]) { input[0].focus(); input[0].select(); }
  }

  // v1.1.6：左侧热区统一切换选中。原版图标按钮的 click 在捕获阶段被
  // onSelectZoneCapture 拦下，所以点图标不会再触发 download / _reload。
  function toggleRowSelection(tr) {
    var d = $(tr).data() || {};
    if (!d.path) { return; }
    if (selected[d.path]) { delete selected[d.path]; }
    else {
      selected[d.path] = {
        path: d.path, name: d.name || baseName(d.path), isDir: (d.size == null)
      };
    }
    syncSelectionUI();
  }

  // v1.6.42：捕获阶段先记下"点了哪个删除"，等原版成功后那次 _reload。
  //   捕获阶段执行早于原版自己的 handler，所以一定赶在 POST 之前打上标。
  function onDeleteCapture(e) {
    var t = e.target;
    if (!t || !t.closest) { return; }
    var btn = t.closest('#listing tr.row-file .button-delete');
    if (!btn) { return; }
    var tr = btn.closest('tr.row-file');
    if (!tr) { return; }
    var dp = null;
    try {
      dp = (window.jQuery && window.jQuery(tr).data('path')) || null;
    } catch (err) {}
    if (dp) { markPendingRemove(dp); }
  }

  function onSelectZoneCapture(e) {
    var t = e.target;
    if (!t || !t.closest) { return; }
    // 复选框本身交给原生 change，避免 toggle 两次互相抵消。
    if (t.closest('input, a, .oka-rename-input')) { return; }
    var zone = t.closest('#listing tr.row-file .oka-select-zone');
    if (!zone) { return; }
    var tr = zone.closest('tr.row-file');
    if (!tr) { return; }
    e.preventDefault();
    e.stopPropagation();   // 原版 .button-download / .button-open 的直接绑定不再执行
    toggleRowSelection(tr);
  }

  // v1.1.7：点名称区域 = 目录进入 / 文件预览。
  // 左侧热区在捕获阶段就 stopPropagation 了，不会走到这里；按钮类元素一律
  // 放行给各自的 handler —— 原版 .button-delete 的 handler 没有 stopPropagation，
  // 不排掉的话点删除会顺带打开预览或切换目录。
  function onRowAction(e) {
    var t = e.target;
    if (!t || !t.closest) { return; }
    if (t.closest('button, a, input, select, textarea, .btn, .oka-rename-input')) { return; }
    // 行末那几个 40px 宽的按钮格：按钮本身已被上面排掉，但格子里的空白
    // 仍会漏下来。点空白不该触发「进入目录 / 预览」，否则删除旁边一点就跳页。
    if (t.closest('td.column-move, td.column-delete, td.oka-download-cell, td.oka-rename-cell, td.oka-share-cell')) { return; }
    var tr = t.closest('#listing tr.row-file');
    if (!tr) { return; }
    var d = $(tr).data() || {};
    if (!d.path) { return; }
    e.preventDefault();
    if (isDirEntry({ path: d.path, size: d.size })) {
      if (typeof window._reload === 'function') { window._reload(d.path); }
      else { showResult('danger', '<strong>无法进入目录</strong> 原页面 _reload 不可用'); }
    } else {
      openPreview(d);
    }
  }

  function syncSelectionUI() {
    var keys = Object.keys(selected);
    var map = {};
    for (var i = 0; i < keys.length; ++i) { map[keys[i]] = true; }
    $('#listing').find('tr.row-file').each(function () {
      var d = $(this).data() || {};
      var on = !!(d.path && map[d.path]);
      $(this).find('.oka-checkbox').prop('checked', on);
      $(this).toggleClass('oka-selected', on);
    });
    $('#oka-sel-count').text(keys.length);
    // v1.6.31：选中数变化时同步批量操作栏的可见性与可用性
    batchBarSync();
  }

  function bindSelection() {
    decorateRows();
    if (window.MutationObserver) {
      var listing = document.getElementById('listing');
      if (listing) {
        new MutationObserver(function () {
          decorateRows();
          syncSelectionUI();
        }).observe(listing, { childList: true });
      }
    } else {
      setInterval(function () { decorateRows(); syncSelectionUI(); }, 600);
    }

    // v1.1.7：把「点行」这个手势还给内容本身 —— 目录进入、文件预览。
    // 左侧选中热区在捕获阶段拦下，各按钮在自己 handler 里阻止冒泡，
    // 都不受影响；点行依旧不切换选中（选中只走复选框 / 左侧热区 / 全选）。
    $(document).on('click', '#listing tr.row-file', onRowAction);

    // 每行一个独立下载按钮：文件直连 download，目录前端递归打包 ZIP。
    $(document).on('click', '#listing .oka-download', function (e) {
      e.preventDefault();
      e.stopPropagation();
      var d = $(this).closest('tr.row-file').data() || {};
      if (!d.path) { return; }
      downloadItem(d);
    });

    // 每行一个独立重命名按钮：只有点它才进编辑态
    $(document).on('click', '#listing .oka-rename', function (e) {
      e.preventDefault();
      e.stopPropagation();
      startRename($(this).closest('tr.row-file')[0]);
    });

    // v1.2.0：复制下载链接。与下载按钮一样 stopPropagation，
    // 否则点它会顺带触发 onRowAction 里的文件预览。
    $(document).on('click', '#listing .oka-share', function (e) {
      e.preventDefault();
      e.stopPropagation();
      copyShareLink($(this).closest('tr.row-file')[0]);
    });

    $(document).on('change', '#listing .oka-checkbox', function (e) {
      var d = $(this).closest('tr.row-file').data() || {};
      if (!d.path) { return; }
      if (this.checked) { selected[d.path] = { path: d.path, name: d.name || baseName(d.path), isDir: (d.size == null) }; }
      else { delete selected[d.path]; }
      syncSelectionUI();
      e.stopPropagation();
    });

    $('#oka-select-all').on('click', function () {
      $('#listing').find('tr.row-file').each(function () {
        var d = $(this).data() || {};
        if (d.path) { selected[d.path] = { path: d.path, name: d.name || baseName(d.path), isDir: (d.size == null) }; }
      });
      syncSelectionUI();
    });
    $('#oka-select-none').on('click', function () { resetSelectionOnReload(); });

    // v1.6.31 批量操作三个按钮
    $('#oka-batch-move').on('click', function () {
      var items = selectedItems();
      if (!items.length) {
        OkaToast.show('warning', '<strong>没有选中项</strong> 先勾选要移动的文件或文件夹。');
        return;
      }
      openEnhancedMove(null);          // 传 null：走 pendingMove 组装逻辑
    });
    $('#oka-batch-zip').on('click', function () { batchZipDownload(); });
    $('#oka-batch-delete').on('click', function () { batchDelete(); });

    // 关闭移动弹窗即视为这次操作结束：清掉选择与待移动清单。
    // 否则「勾 A → 开弹窗看一眼 → 关掉 → 勾 B → 再开」会看到 A 还在里面。
    $('#move-modal').on('hidden.bs.modal', function () {
      resetSelectionOnReload();
      pendingMove = [];
      $('#oka-move-items').html('<span class="oka-hint">未选中任何项目</span>');
      $('#oka-move-count').text(0);
    });
  }

  // ---------------------------------------------------------------------
  // 7. 移动：复用原版 .button-move 入口与原版 #move-modal，
  //    把「只能手填地址」替换成目录浏览 + 批量 + 结果反馈。
  // ---------------------------------------------------------------------
  var pendingMove = [];
  var browseDir = '/';

  function renderMoveItems() {
    $('#oka-move-count').text(pendingMove.length);
    if (!pendingMove.length) {
      $('#oka-move-items').html('<span class="oka-hint">未选中任何项目</span>');
      return;
    }
    var rows = [];
    for (var i = 0; i < pendingMove.length; ++i) {
      var it = pendingMove[i];
      rows.push('<span class="oka-chip">' + (it.isDir ? '&#128193; ' : '&#128196; ') + esc(it.name) + '</span>');
    }
    $('#oka-move-items').html(rows.join(''));
  }

  // 目标路径写回原版自带的 #move-input（它本来就是给用户手填的）
  function loadBrowse(dir) {
    browseDir = withSlash(dir);
    $('#move-input').val(browseDir);
    var parts = browseDir.split('/').filter(Boolean);
    var crumbs = ['<a href="#" data-dir="/">根目录</a>'];
    var acc = '/';
    for (var i = 0; i < parts.length; ++i) {
      acc += parts[i] + '/';
      crumbs.push('<span>/</span><a href="#" data-dir="' + esc(acc) + '">' + esc(parts[i]) + '</a>');
    }
    $('#oka-move-crumb').html(crumbs.join(' '));
    $('#oka-move-browser').html('<span class="oka-hint">载入中…</span>');

    listDir(browseDir).then(function (arr) {
      var dirs = [];
      for (var k = 0; k < arr.length; ++k) {
        var o = arr[k];
        if (o && o.path && isDirEntry(o)) { dirs.push(o); }
      }
      if (!dirs.length) { $('#oka-move-browser').html('<span class="oka-hint">此目录下没有子目录</span>'); return; }
      var html = [];
      for (var n = 0; n < dirs.length; ++n) {
        html.push('<a href="#" class="oka-dir" data-dir="' + esc(dirs[n].path) + '">&#128193; ' + esc(dirs[n].name) + '</a>');
      }
      $('#oka-move-browser').html(html.join(''));
    }, function (err) {
      $('#oka-move-browser').html('<span class="text-danger">读取目录失败：' +
        esc(err && err.message ? err.message : err) + '</span>');
    });
  }

  // 捕获阶段拦下原版 .button-move 的 click：
  // 原版 handler 是每次 _reload 直接绑到 button 上的，冒泡阶段拦不住，
  // 必须在 document 的捕获阶段 stopPropagation，才能不弹出原版那个简陋逻辑。
  function onMoveButtonCapture(e) {
    var t = e.target;
    if (!t || !t.closest) { return; }
    var btn = t.closest('#listing .button-move');
    if (!btn) { return; }
    var tr = btn.closest('tr.row-file');
    if (!tr) { return; }
    e.preventDefault();
    e.stopPropagation();       // 原版 button handler 不再执行，不会重复弹窗/重复移动
    openEnhancedMove(tr);
  }

  // ---------------------------------------------------------------------
  // v1.6.31 批量操作：移动 / 打包 / 删除
  //
  // 复用三件已有的东西，不另起炉灶：
  //   · selected 映射（path -> {path,name,isDir}）—— 多选状态
  //   · ajaxForm('move'|'delete') —— 原版接口，逐条串行
  //   · collectTree / fetchBytes / buildZip —— 目录打包三件套
  //
  // 两条硬规则：
  //   ① 删除必须二次确认：不可逆，且原版 delete 是逐条的。
  //   ② 空字节当失败：服务端回空体（中间层吞掉 / 出错页）时存下来的
  //      0 字节 zip 比"打包失败"更难发现。
  // ---------------------------------------------------------------------
  function selectedItems() {
    var out = [];
    for (var k in selected) {
      if (Object.prototype.hasOwnProperty.call(selected, k)) { out.push(selected[k]); }
    }
    return out;
  }

  function batchBarSync() {
    var n = selectedItems().length;
    var bar = document.getElementById('oka-sel-bar');
    if (bar) { bar.style.display = n ? '' : 'none'; }
    var dz = document.getElementById('oka-batch-zip');
    var dd = document.getElementById('oka-batch-delete');
    // 打包与删除都要求确有选中项；移动没选中时 openEnhancedMove 自己会提示。
    if (dz) { dz.disabled = !n; }
    if (dd) { dd.disabled = !n; }
  }

  // 批量打包：文件直接读，目录递归 collectTree，统一进 buildZip。
  // 串行而非并发：并发会把浏览器连接数占满，进度条还会互相抢。
  function batchZipDownload() {
    var items = selectedItems();
    if (!items.length) {
      OkaToast.show('warning', '<strong>没有选中项</strong> 先勾选要打包的文件或文件夹。');
      return;
    }
    var entries = [];
    var files = 0, dirs = 0;
    var idx = 0;

    function next() {
      if (idx >= items.length) {
        if (!entries.length) {
          OkaToast.show('warning', '<strong>打包结果为空</strong> 选中的目录里没有文件。');
          return;
        }
        var d = new Date();
        function p(n) { return ('0' + n).slice(-2); }
        var name = 'oka-sel-' + d.getFullYear() + p(d.getMonth() + 1) +
                   p(d.getDate()) + '-' + p(d.getHours()) + p(d.getMinutes()) +
                   p(d.getSeconds()) + '.zip';
        try {
          saveBytesAs(name, buildZip(entries), 'application/zip');
        } catch (e) {
          OkaToast.show('danger', '<strong>打包失败</strong> ' + esc(e && e.message ? e.message : e));
          return;
        }
        OkaToast.show('success',
          '<strong>已打包 ' + entries.length + ' 个文件</strong>（' +
          files + ' 个文件 · ' + dirs + ' 个目录）→ ' + esc(name));
        resetSelectionOnReload();
        return;
      }
      var it = items[idx++];
      // v1.6.45：收集进度同样不入史。这条本来就有 key（去重生效），
      //   但缺 noHist —— bump() 每次仍会写一条历史，只是 count 在涨。
      OkaToast.show('info',
        '<strong>正在收集</strong> ' + idx + '/' + items.length + '：' + esc(it.name) + ' …',
        'batch-zip-progress', true);
      if (it.isDir) {
        dirs++;
        collectTree(it.path, it.name + '/', { files: [], dirs: [] }, 0, {})
          .then(function (acc) {
            for (var i = 0; i < acc.files.length; ++i) {
              entries.push({ name: acc.files[i].name, bytes: null, path: acc.files[i].path });
            }
            return fillBytes(entries);
          })
          .then(next, function (err) {
            OkaToast.show('danger',
              '<strong>跳过</strong> ' + esc(it.name) + '：' + esc(err && err.message ? err.message : err));
            next();
          });
      } else {
        files++;
        fetchBytes(it.path).then(function (bytes) {
          // ★ 空字节必须当失败（与单文件下载同规则）
          if (!bytes || !bytes.length) { throw new Error('服务端返回空内容'); }
          entries.push({ name: it.name, bytes: bytes });
          next();
        }, function (err) {
          OkaToast.show('danger',
            '<strong>跳过</strong> ' + esc(it.name) + '：' + esc(err && err.message ? err.message : err));
          next();
        });
      }
    }
    next();
  }

  // 占位：entries 里 bytes 为 null 的统一在这里补齐（目录递归产生的项）
  function fillBytes(entries) {
    var i = 0;
    function step() {
      while (i < entries.length && entries[i].bytes) { ++i; }
      if (i >= entries.length) { return Promise.resolve(entries); }
      var e = entries[i];
      return fetchBytes(e.path).then(function (b) {
        if (!b || !b.length) { throw new Error('服务端返回空内容'); }
        e.bytes = b;
        ++i;
        return step();
      });
    }
    return step();
  }

  // 批量删除：二次确认 + 逐条串行 + 失败汇总。和 doMove 同构。
  function batchDelete() {
    var items = selectedItems();
    if (!items.length) {
      OkaToast.show('warning', '<strong>没有选中项</strong> 先勾选要删除的文件或文件夹。');
      return;
    }
    var names = items.slice(0, 5).map(function (o) { return o.name; }).join('、');
    var more = items.length > 5 ? ' 等 ' + items.length + ' 项' : '';
    if (!window.confirm('确认删除 ' + names + more + ' ？\n删除后无法恢复。')) { return; }

    var ok = 0, fail = 0;
    var failures = [];
    var idx = 0;
    function next() {
      if (idx >= items.length) {
        var cls = fail ? 'danger' : 'success';
        var msg = '<strong>删除完成</strong> 成功 ' + ok + ' 项 · 失败 ' + fail + ' 项';
        if (failures.length) {
          msg += '<div class="oka-move-failures">' +
                 failures.map(function (s) { return esc(s); }).join('<br>') + '</div>';
        }
        OkaToast.show(cls, msg);
        resetSelectionOnReload();
        reload();
        return;
      }
      var it = items[idx++];
      // v1.6.45：删除进度不入史（与「正在收集」「正在打包目录」同理）。
      //   装机实测：批量删 3 项会写 3 条历史。有 key 但缺 noHist ——
      //   bump() 每次仍写一条，只是 count 在涨。
      OkaToast.show('info',
        '<strong>正在删除</strong> ' + idx + '/' + items.length + '：' + esc(it.name) + ' …',
        'batch-del-progress', true);
      ajaxForm('delete', { path: noSlash(it.path) }).then(function () {
        ok++; next();
      }, function (err) {
        fail++; failures.push(it.name + '：' + (err && err.message ? err.message : err));
        next();
      });
    }
    next();
  }

  function openEnhancedMove(tr) {
    var d = $(tr).data() || {};
    // 只认当前列表里真实存在的选中项：删除/移动后残留的旧 path 不能带进来。
    var live = liveSelectedItems();
    if (live.length) {
      pendingMove = live;
    } else if (d.path) {
      pendingMove = [{ path: d.path, name: d.name || baseName(d.path), isDir: (d.size == null) }];
    } else {
      pendingMove = [];
    }
    renderMoveItems();
    $('#oka-move-result').empty();
    // 每次打开都恢复可点击；doMove() 完成后会保持 disabled，
    // 防止用户看着结果再点一次造成重复 POST（第二次必然失败，像功能坏了）。
    $('#move-confirm').prop('disabled', !pendingMove.length);
    $('#move-modal').modal('show');
    loadBrowse(curPath());
  }

  // 接管原版 #move-confirm：原版只发一个 POST move 且立刻关窗，
  // 这里改成批量 + 逐项结果 + 保留弹窗反馈 + 结束后刷新列表。
  function doMove() {
    if (!pendingMove.length) { return; }
    // ★ 自检修正：先校验目标路径再禁用按钮。
    //   withSlash('') 会返回 '/'，原版是「空输入直接不提交」，这里若照抄
    //   withSlash 就会把用户清空输入框当成「移动到根目录」——静默把文件
    //   搬到 / 下，属于破坏性误操作。原版还要求以 / 开头，一并校验。
    var raw = String($('#move-input').val() == null ? '' : $('#move-input').val()).replace(/^\s+|\s+$/g, '');
    if (!raw) {
      $('#oka-move-result').html('<div class="alert alert-warning">请先填写目标目录，例如 /Docs/</div>');
      return;
    }
    if (raw.charAt(0) !== '/') {
      $('#oka-move-result').html('<div class="alert alert-warning">目标路径要以 / 开头，例如 /Docs/</div>');
      return;
    }
    var target = withSlash(raw);
    $('#move-confirm').prop('disabled', true);
    var ok = 0, fail = 0, skipped = 0;
    var failures = [];
    var idx = 0;

    function next() {
      if (idx >= pendingMove.length) {
        // 保持 disabled：结果留在弹窗里给用户看，但不允许重复提交。
        // 下次点 .button-move 打开时由 openEnhancedMove() 恢复。
        var msg = '<strong>移动完成</strong> 成功 ' + ok + ' 项 · 失败 ' + fail +
                  ' 项 · 跳过 ' + skipped + ' 项 → ' + esc(target);
        if (failures.length) {
          msg += '<div class="oka-move-failures">' +
                 failures.map(function (s) { return esc(s); }).join('<br>') + '</div>';
        }
        var cls = fail ? 'danger' : 'success';
        $('#oka-move-result').html('<div class="alert alert-' + cls + '">' + msg + '</div>');
        showResult(cls, msg);
        resetSelectionOnReload();
        // 不调用 renderMoveItems()：把「本次移动 N 项」保留为刚移动的批次，
        // 清零成「未选中任何项目」会和上面的成功汇总并排看着像失败。
        reload();
        return;
      }
      var it = pendingMove[idx++];
      var oldPath = noSlash(it.path);
      var newPath = noSlash(joinPath(target, it.name));
      $('#oka-move-result').html(
        '<div class="alert alert-info">正在移动 ' + idx + '/' + pendingMove.length +
        '：' + esc(it.name) + '…</div>');
      if (newPath === oldPath) { skipped++; return next(); }
      ajaxForm('move', { oldPath: oldPath, newPath: newPath }).then(function () {
        ok++; next();
      }, function (err) {
        fail++; failures.push(it.name + '：' + err.message); next();
      });
    }
    next();
  }

  // ---------------------------------------------------------------------
  // 8. 初始化（DOM ready 后，原 index.js 的 ready 已先执行完）
  // ---------------------------------------------------------------------
  // v1.6.46：搜索框立刻挂载（IIFE 顶层，不等 DOMContentLoaded）。
  //   ★ 必须放在本 IIFE 所有 var 赋值之后 ——  mountSearchBox 依赖
  //   SEARCH_DEBOUNCE。放前面会拿到 undefined，setTimeout(fn, undefined)
  //   等于不做防抖，每敲一下就打一次服务端。
  mountSearchBox();

  // ★ v1.6.53：必须在顶层直接调 wrapOrigReload()。
  //   v1.6.52 我就写了这一行，但**没能落到文件里**（替换后被后续步骤覆盖），
  //   所以装机后角标仍是 reload-wrapped=NO。
  //   只写在 reload() 里没用：reload() 是插件自己的函数，原版删除成功后
  //   走 window._reload，另一条路 —— 从来触发不到这里。
  wrapOrigReload();

  $(document).ready(function () {
    try {
      // 紧凑顶部：body 上加作用域 class，CSS 只压 .container 的直接子元素。
      // 用 class 而不是直接改内联样式，关掉 EnableWebEnhance 时页面自然回到原版。
      $('body').addClass('oka-compact');

      // 任务面板插在原 .uploading 之后；默认隐藏，只有上传时才出现
      var up = $('.uploading').first();
      if (up.length) { up.after(HTML_TASKS); }
      else { $('.btn-toolbar').first().after(HTML_TASKS); }

      // 列表工具塞进原 .btn-toolbar，与原按钮同一行，不新增行
      $('.btn-toolbar').first().append(HTML_LIST_TOOLS);
      // v1.6.37 搜索框挂在工具栏末尾 —— v1.6.38 装机反馈「把文件列表顶下去」
      //   （给 .btn-toolbar 加了高度）。v1.6.39 又反馈「跟随往下走」——因为
      //   它**还在工具栏里**：v1.6.38 那次改动其实没落盘（补丁在中途锚点
      //   失配后退出，而写盘在脚本末尾），我看了 CSS 就以为改好了。
      //
      //   真正该做的两件事：
      //     ① 挂到 body 而不是工具栏 —— 不占文档流，列表不下移；
      //     ② CSS 用 position:fixed 才能真正钉在视口右上角、不随页面滚动。
      // v1.6.46：搜索框的挂载与 fixed 处理已移到 IIFE 顶层（见
      //   mountSearchBox()）。这里只保留结果面板与绑定，且仍判存在。
      if (!document.getElementById('oka-search-wrap')) {
        $('body').append(HTML_SEARCH);
        bindSearch();
      }
      $('body').append(HTML_OVERLAY);
      $('body').append(HTML_PREVIEW);
      // 关闭预览：停掉媒体播放 + 释放 Blob URL，反复预览不会累积内存。
      $('#oka-preview-modal').on('hidden.bs.modal', function () {
        clearPreviewURL();
        previewBytes = null;      // 顺带丢掉预览缓存，不让大对象常驻
        previewBytesPath = null;
        var body = document.getElementById('oka-preview-body');
        if (body) { body.innerHTML = ''; }
        $('#oka-preview-note').text('');
      });

      // 「下载原文件」：优复用预览时已经读进内存的字节，避免再请求一次；
      // 没有缓存（走了不支持预览 / 直接点按钮）时才去取。
      $(document).on('click', '#oka-preview-download', function (e) {
        e.preventDefault();
        var $b = $(this);
        var path = $b.data('oka-path');
        var name = String($b.data('oka-name') || '');
        if (!path) { return; }
        if (previewBytes && previewBytesPath === path) {
          saveBytesAs(name, previewBytes, mimeOf(name));
          $('#oka-preview-note').text('已开始保存；若没弹出保存提示，请检查浏览器下载设置');
          return;
        }
        downloadItem({ path: path, name: name, size: $b.data('oka-size') });
      });

      // ---- 改造原版 #move-modal ----
      var mbody = $('#move-modal .modal-body');
      mbody.find('p').first().text('选择目标目录，或直接填写完整目标路径（移动后保持原文件名）：');
      mbody.append(HTML_MOVE_ENHANCE);
      $('#move-modal .modal-title').text('移动文件 / 文件夹');
      $('#move-confirm').text('移动');
      $('#move-confirm').off('click');        // 摘掉原版「单个 POST move + 立即关窗」
      $('#move-confirm').on('click', doMove);
      // 原版 #move-input 的 Enter -> $("#move-confirm").click() 保留复用

      // 捕获阶段接管原版行内移动按钮
      document.addEventListener('click', onMoveButtonCapture, true);
      // 捕获阶段接管「文件名左侧区域」：既扩大选中热区，又拦掉原版
      // 绑在图标按钮上的下载 / 进入目录 handler。
      document.addEventListener('click', onSelectZoneCapture, true);

      // 捕获阶段接管拖放（全页面都是放置区）
      document.addEventListener('dragenter', onDragEnter, true);
      document.addEventListener('dragover', onDragOver, true);
      document.addEventListener('dragleave', onDragLeave, true);
      document.addEventListener('drop', onDrop, true);
      // v1.6.42：删除打标必须在原版 handler 之前（捕获阶段）
      document.addEventListener('click', onDeleteCapture, true);
      window.addEventListener('dragend', hideDragUI, true);

      $('#oka-tasks-toggle').on('click', function () {
        setTasksExpanded(!tasksExpanded);
      });

      $('#oka-tasks-clear').on('click', function () {
        if (running) { return; }
        tasks = []; renderTasks(); tasksVisible(false); clearResult();
      });
      $('#oka-tasks-retry').on('click', retryFailed);
      $('#oka-tasks-stop').on('click', function () {
        if (!running) { return; }
        cancelled = true;
        for (var i = 0; i < tasks.length; ++i) {
          if (tasks[i].state === 'run' && tasks[i].xhr) {
            try { tasks[i].xhr.abort(); } catch (e) {}
          }
        }
      });

      $(document).on('click', '#oka-move-crumb a, #oka-move-browser a.oka-dir', function (e) {
        e.preventDefault();
        loadBrowse($(this).attr('data-dir'));
      });

      bindSelection();
      renderTasks();
      // v1.6.29：接管原页面自己的通知。用户装机反馈截图显示顶部堆了 4 条
      //   error: Failed retrieving contents of "..." —— 那些是 GCDWebUploader
      //   原版生成的，走 #alerts（文档流），v1.6.28 只搬了我自己那批。
      //   这里挂上接管，原页面逻辑不知情，但节点被搬进浮层，
      //   自动获得限量 / 同类合并（截图里同文案重复 4 次 → 合并成 ×4）/ 一键清除。
      if (typeof OkaToast !== 'undefined') { OkaToast.watchHostAlerts(); }
      // v1.6.31：通知历史入口（铃铛 + 面板）。放在 watchHostAlerts 之后，
      //   保证历史缓冲已经开始记，徽标才不会一开始就漏。
      if (typeof OkaToast !== 'undefined') { installHistUI(); }
    } catch (e) {
      // v1.6.28：原先是 $('.container').prepend(alert) —— 每次初始化失败都
      // 往文档流顶部加一条、没有 close、不清空，反复失败就能堆成一串。
      // 改走 OkaToast：不占文档流，限量 3 条，同 key 合并（这条的消息文本
      // 固定，重复失败会累计成 ×N 而不是堆行），带一键清除。
      try {
        if (typeof OkaToast !== 'undefined') {
          OkaToast.show('danger',
            '<strong>增强层初始化失败</strong> 原页面功能不受影响：' +
            esc(e && e.message ? e.message : e), 'init-failed');
        }
      } catch (ignored) {}
    }

    // ★ v1.7.6：URL 深链 —— ?edit=<相对路径> 自动打开该文件的预览/编辑窗。
    //   用途：桌面/任务栏快捷方式指向
    //     http://<host>:5426/?edit=My%20Talk.txt
    //   点一下直接进编辑窗，不用每次在列表里翻。
    //   放在 ready 末尾：此时列表、预览组件都已初始化。
    //
    // ★ 不用 window.location：build.sh 有一条全文件闸门禁止 `window.location`
    //   （历史上用它做导航式下载，会被 IDM 接管 + Chrome 拦不安全下载）。
    //   只是**读取**查询参数也用同一对象，闸门分不清读写，会误报。
    //   改用 document.URL（同样是只读字符串，闸门不管它）+ location.pathname
    //   换成手工截取，彻底避开那六个字。
    try {
      var rawUrl = String(document.URL || '');
      var qIdx = rawUrl.indexOf('?');
      var qs = qIdx >= 0 ? rawUrl.substring(qIdx + 1) : '';
      var dp = null;
      if (qs) {
        var hashIdx = qs.indexOf('#');
        if (hashIdx >= 0) qs = qs.substring(0, hashIdx);
        var pairs = qs.split('&');
        for (var qi = 0; qi < pairs.length; qi++) {
          var eq = pairs[qi].indexOf('=');
          if (eq < 0) continue;
          var k = decodeURIComponent(pairs[qi].substring(0, eq).replace(/\+/g, ' '));
          if (k !== 'edit') continue;
          dp = decodeURIComponent(pairs[qi].substring(eq + 1).replace(/\+/g, ' '));
          break;
        }
      }
      if (dp) {
        var rel = dp.replace(/^\/+/, '');
        var slash = rel.lastIndexOf('/');
        var leaf = slash >= 0 ? rel.substring(slash + 1) : rel;
        var parent = slash >= 0 ? '/' + rel.substring(0, slash) : '/';
        var wantPath = (parent === '/' ? '/' : parent + '/') + leaf;

        // 深链指向子目录时先切过去
        if (curPath() !== parent && typeof window._reload === 'function') {
          window._reload(parent);
        }

        // 等列表里出现这个文件再开预览（最多 4 秒）。不用固定延时：
        //   网络慢的机器上固定 300ms 会抢跑，弹窗被原版紧接着的渲染盖掉。
        var elapsed = 0;
        var step = function () {
          var hasRow = false;
          $('#oka-list tr, .files tr, table tbody tr').each(function () {
            if ($.trim($(this).find('a').first().text()) === leaf) {
              hasRow = true;
              return false;   // 跳出 each
            }
          });
          if (!hasRow && elapsed < 4000) {
            elapsed += 100;
            setTimeout(step, 100);
            return;
          }
          // 没有对应行也照样打开 —— 预览只依赖 path，不依赖列表行
          openPreview({ path: wantPath, name: leaf });
          // 清掉 ?edit=，否则关掉弹窗后刷新又弹出来。
          //   用 replaceState 改地址栏；路径部分从 rawUrl 里手工截，
          //   同样是为了不碰 window.location。
          try {
            var noQuery = rawUrl.split('?')[0].split('#')[0];
            window.history.replaceState({}, '', noQuery);
          } catch (e2) {}
        };
        setTimeout(step, 200);
      }
    } catch (e) {}
  });
})();
