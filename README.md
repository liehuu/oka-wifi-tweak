# Oka WiFi 传输增强（com.oka.wifitweak）

针对 **Oka Files / Blinker 1.7.5**（`com.blinker.documents`）的越狱插件，实现八组功能（功能 4 桌面动态图标 v1.6.10 已移除，编号保留不变；功能 6 为 v1.6.11 新增，v1.6.12 修复其挂载不生效，v1.6.13 修复胶囊点击无响应，v1.6.14 修复首次点击必提示「没找到传输服务」并加点击反馈动画，v1.6.15 修复连接后胶囊状态在已连接/待连接之间来回跳；**功能 7 / 8 为 v1.6.16 新增的两项通用增强**：不再一进 App 就抢占音频会话（其它 App 的播放不再被打断）、点压缩包 / ipa 时先弹「是否解压」确认且解压后原文件保留；**v1.6.18 按真机复测结果给功能 8 补上引擎层收口**——v1.6.16/v1.6.17 五条 UI 钩在真机上一条都没触发（自证 extPrompt/extNoPath/keepHits 全 0），取证确认点选分发者不是 FilesBrowserController 而是 Blinker 分类的 FilesGridViewController、删原文件的根因是 BNArchive 解压引擎实例 ivar `unlinkOnSuccess`（不是 NSFileManager 调用），两层都改到根因上）；**v1.6.19 装机再测后把「是否解压」提示改挂系统 Foundation 类**——v1.6.18 的 `/oka-xfer` 实锤 `engStart=2` / `engMain=2`（解压 operation 确实跑了）却 `engGrid=0` / `extPrompt=0`，三轮真机复测同一形态：所有 Blinker 主程序类上的钩一次都没触发，系统类与独立框架的钩却都活着 → 设备上的主程序 build 与分析样本不同，按 mangled 类名挂的钩全挂空，改挂唯一必经且类名恒定的 `-[NSOperationQueue addOperation:]`）：

| # | 功能 | 效果 |
|---|---|---|
| 1 | 桌面长按快捷开启 | 长按图标出现「开启 WiFi 传输」，点一下直接启动服务，地址自动复制到剪贴板并弹窗提示。不用进 App、不用点按钮 |
| 2 | 蜂窝 / 热点可开启 | 用手机流量或个人热点时，WiFi 传输页面的「开始」按钮正常出现，可正常开启；且显示的地址是手机在热点网段的真实 IP（`172.20.10.1` 这类），不再是 `unknown` |
| 3 | 电脑网页端增强（v1.1.8） | 保留原 `Upload Files` 按钮；**整个页面就是放置区**（没有独立拖放框），把单个/多个文件、整个文件夹拖进网页任意位置即可上传（拖入时全屏提示 + 成功/失败汇总 + 失败重试）；**复用原版行末「移动」按钮与原弹窗**，增强为目录浏览 + 可勾选批量移动 + 结果反馈。v1.1.2：**文件夹置顶**、**顶部紧凑**、**任务面板默认折叠**；v1.1.5：文件夹琥珀黄 + 行内重命名按钮；**v1.1.6：删除按钮挪到最右、重命名在它左边；文件名左侧整片区域点一下即选中；每行新增下载按钮，文件直接下载、整个文件夹自动打成 ZIP；点行不再下载**；**v1.1.7：点文件夹行进入目录、点文件行在线预览 txt / pdf / mp4 / 图片 / 音频；目录 ZIP 显式带顶层文件夹；图标列按文件类型显示不同图标**；**v1.1.8：下载改 Blob 保存，不再触发 Chrome「已阻止不安全的下载」；PDF 预览可用；目录下载不再引发 IDM 弹一堆窗口**；**v1.1.9：彻底删掉导航式下载（「等二三十秒 + 已阻止不安全的下载 + IDM 接管」的根因）；每行显示最后修改时间**；**v1.2.0：每行新增「复制下载链接」，把真实下载地址发给别人，对方浏览器 / IDM / 迅雷直接下载** |
| 4 | 桌面动态图标（v1.6.6 引入，**v1.6.10 已移除**） | 曾实现「WiFi 传输开着时桌面 App 图标自动红染绿、关时回默认原图标」。v1.6.6–v1.6.9.2 六个版本持续修注入链路，真机始终未生效（用户 2026-11-28 最终反馈「没生效」）。v1.6.10 整体移除：dylib 切换链、安装期 helper、共源常量头与全部正向闸门已删，构建改负向闸门防回流；装 / 卸 deb 都会顺手清理旧版可能注入的残留（见「功能 4」节）。**功能 1 / 2 / 3 / 5 不受影响** |
| 5 | 服务假死自愈（v1.6.7） | 开着 WiFi 传输放着不管，监听 socket 可能被系统回收而「假死」：实例 `isRunning` 仍报 YES、宿主显示「已连接」，但电脑网页打不开。v1.6.7 起每 45s 用**本地回环 connect 实测**端口（不读恒 YES 的 `isRunning`），回前台时也顺手探一次；确认死了就自动重放一次「关开」（同一条 hook 路，suspend=NO / 密码头 / 端口 fallback 全量补齐），90s 内不重复。可用 `ServiceHeal` 偏好关掉 |
| 6 | 导航栏 WiFi 传输开关（v1.6.11 起，v1.6.12 修复挂载，v1.6.13 修复点击无响应，v1.6.14 修复首次点击 + 点击反馈动画，v1.6.15 修复连接后状态来回跳） | 文件列表页导航栏、左侧三条横线（侧边栏图标）右边的空白区加一颗胶囊开关，实时显示传输状态（**未开启 / 待连接 / 已连接 / 已停止**），点一下即开、再点即关。状态取自 GCDWebServer 的真实运行态与活跃连接数（`_activeConnections`），不是猜的；显示侧带滞回（单次采样不翻转）。详见「功能 6」节 |
| 7 | 不再抢占音频会话（v1.6.16，**v1.6.20 修真机「App 里没声音」**） | 进 App 不再打断其它 App 正在播放的音频。**v1.6.20 起改为「激活真的发生 + 类别强制 Ambient」**：Ambient 与别人混音、尊重静音键，所以宿主自己也能出声、别人正在播的不断。v1.6.16–v1.6.19 是「`setActive:YES` 直接假装成功不激活」——别人不被打断了，但 App 里放音乐也没声（过度拦截）。四个 category 入口全部降级（含之前漏挂的 `setCategory:withOptions:error:`）。详见「功能 7」节 |
| 8 | 点压缩包先问「是否解压」，解压保留原件（v1.6.16，v1.6.17 补点文件总入口，v1.6.18 引擎层收口，v1.6.19 改挂系统层队列钩，**v1.6.20 压 App 自带 autoUnlink + 修 zip 不弹窗**） | 点压缩包 / ipa 不再默默自动解压：先弹确认框，取消即什么都不做；确认后解压且**原文件保留**。**v1.6.19 起提示挂 `-[NSOperationQueue addOperation:]`**（系统 Foundation 类，不依赖任何 Blinker 主程序类名）——v1.6.18 的真机自证实锤所有 `_TtC7Blinker*` 类钩挂空，设备 build 与分析样本不同；operation 尚未入队时不调原实现 = 真「什么都不做」，不会像拦 `start` / `main` 那样让队列挂死。原文件保住仍由**三层防线**保证：引擎层强制 `unlinkOnSuccess=NO` + keep-set 拦删除通道 + 守删启发式兜底。用户显式删除不受影响。`ArchivePrompt` / `KeepArchive` 可关。详见「功能 8」节 |

> **v1.1.9：下载慢/被拦的真正根因已清除，并新增「最后修改时间」列。**
>
> **① 下载「要等二三十秒、还要手动点保留」**：v1.1.8 虽然主路径换了 Blob，但仍留了两处
> `window.location = 'download?...'` 兜底（文件超过 512 MB、取字节失败）。实测（同一服务、
> 同一页面代码，只换访问来源做 A/B）证明：在 `http://<局域网IP>` 这种 `isSecureContext=false`
> 的源上，**导航式下载必然被拦**——25 秒内连下载事件都不产生，而 `blob:` + `<a download>`
> 在同样环境下 8 MB 文件秒存、字节完整。注意 v1.1.8 的验证全跑在 `127.0.0.1`，而 Chrome 把
> localhost 视为安全上下文，所以那条拦截路径**一次都没被走到** —— 验证全绿但真机仍失败。
> 现在导航式下载已**全文件禁止**（构建期用 python3 剥注释后全文检查，注释里提到不算违规）。
> 取不到字节时明确报错，不再偷偷换一条会弹窗的路；同时给原版图标按钮摘掉
> `.button-download` / `.button-open` 类，断掉原版 `$(".button-download").click(...)` 里那条
> `window.location` 绑定，作为第二道防线。
>
> **② 新增「最后修改时间」列**：原版 `list` 只返回 `path` / `name` / `size`，没有时间字段，
> 所以插件侧注册第 8 个只读接口 `GET /oka-stat?path=<dir>`，一次返回整个目录的
> `{相对path: unix秒}`（键与原版 `path` 逐字节一致，目录补尾斜杠）。前端渲染在文件大小右侧，
> 灰字等宽数字，窄屏自动隐藏。三个必须钉死的实现细节：写入必须幂等（本列由 MutationObserver
> 与 600ms 定时器反复调用，写 `textContent` 本身会产生 mutation，无条件赋值就是自激死循环）；
> 插入锚在 `.column-size` 之后（否则排到删除按钮右边被挤出屏幕）；在原版 done 之后才刷新
> （原版在那时才执行 `_path = path` 并重建行，抢跑会取到上一个目录的时间）。
> 老插件没有这个接口时 404，整列消失，其余功能不受影响。
>
> **③ 顺带更正一处长期错误的注释**：`isAttachment:NO` 的实际效果是**不发 `Content-Disposition` 头**，
> 不是「发 `inline`」。binary 里 `inline` 出现 0 次（`GCDWebServer.framework`），上游源码是
> `if (attachment) { ...forAdditionalHeader:@"Content-Disposition" }`，NO 时整段跳过。
> 代码行为一直是对的，只是描述错了。

> **v1.2.0：每行可「复制下载链接」，把真实地址发给别人。**
>
> 之前只能在网页上点下载按钮，文件本身没有可分享的地址。现在每个**文件**行多一个链接图标
> （位置：下载按钮右边、移动按钮左边），点一下把
> `http://<手机IP>:<端口>/download?path=<文件相对路径>` 复制到剪贴板，并直接把这条地址显示在
> 反馈条里（复制失败时降级成一个可全选的手动复制输入框，不静默）。三个设计取舍：
>
> **① 分享用的是原版 `/download`，不是我自己加的 `/oka-raw`。** 两者的差别只在
> `Content-Disposition`：`download` 是 `isAttachment:YES`（发 `attachment`），`oka-raw` 是
> `isAttachment:NO`（不发该头）。分享出去的目的是让对方**存盘**——浏览器右键另存、IDM、迅雷、
> aria2 都是见到 `attachment` 才接管；反过来把 `oka-raw` 发出去，对方浏览器会**内联打开**
> 而不是下载，用途不对（`oka-raw` 的定位始终只是「页面内部把字节读进内存」）。所以这条功能
> **服务端零改动**，完全复用原版契约，插件没装也不影响别人用这条链接。
>
> **② 地址必须是绝对地址，且端口不能写死。** 页面自身所有请求都用相对路径（页面就在服务根目录下），
> 但分享给别人的链接里相对路径没有意义。这里用 `location.origin` 拼——端口是 App 每次启动决定的
> （不一定是 8080），host 也会随蜂窝 / 热点修复而变，而 `location` 就是浏览器**实际访问成功**的那个
> 地址，是唯一能自证的来源。写死 `8080` 或猜一个 IP，都是迟早失效的假设。
>
> **③ 复制走 `document.execCommand('copy')`，不用 `navigator.clipboard`。** 后者是 Secure Context
> 限定 API：真机访问的是 `http://192.168.x.x:8080`，实测 `isSecureContext=false` 时
> **`navigator.clipboard` 整个是 `undefined`**（不是「调用被拒」，是对象不存在）。另外
> `clipboard.writeText` 是异步的，而这里需要**同步**的成败结论来决定提示「已复制」还是「请手动复制」
> ——写成「先 return true、异步失败再改提示」，失败时用户已经看到「已复制」了，等于骗人。
> 实测（真实点击 + `Ctrl+V` 粘贴回读，不是只看返回值）`execCommand('copy')` 在非安全源上确实
> 能写进剪贴板，所以两种源统一用它。复制用的 `textarea` 用 `position:fixed` + 负偏移挪出视口，
> **不能用 `display:none`**（隐藏元素无法 `select()`，复制到的是空内容）。
>
> **目录行不出这个按钮**：原版 `downloadFile:` 对目录直接返回 `400 "…" is a directory"`，
> 给一个点开就空欢喜的链接不如不给；目录打包是浏览器端做的，没法变成一个服务端地址。
> 点这个按钮时会 `stopPropagation`，否则会顺带触发 v1.1.7 的行级文件预览。

> **v1.1.8：修掉下载被浏览器拦、PDF 预览失败、目录下载弹一堆 IDM 窗。** 三个问题同一个根因：
> 服务端 `/download` 的响应固定带 `Content-Disposition: attachment`（`GCDWebUploader.m` 里是
> `responseWithFile:isAttachment:YES`）。于是 ① `window.location = 'download?...'` 这种**导航式下载**
> 在 `http://172.20.10.1:8080` 明文局域网源上被 Chrome 判为「已阻止不安全的下载」，且要先读完才判定
> 类型 → 表现为「点了半天没动静，还得手动点保留」；② IDM 的浏览器集成见到 `attachment` 就抢，
> 预览拿到的字节不完整 → PDF 报「未能加载 PDF 文档」；③ 目录 ZIP 是逐文件请求，每个响应都是
> `attachment`，IDM 逐个接管 → **点一次下载文件夹弹出 N 个窗口**。
> 修法是服务端新增 **`GET /oka-raw`**，用 `isAttachment:NO` 返回同一份文件（**不发 `Content-Disposition` 头**），
> 前端所有「把字节读进页面」的路径（预览 / 目录打包 / Blob 下载）全部改走它；文件下载不再导航，
> 改为 XHR 取字节 + `Blob` + `<a download>` 落盘（`blob:` 是页面自己产生的数据，不经过「不安全下载」
> 判定）；PDF 容器从 `<iframe>` 换成 `<embed type="application/pdf">` 并带加载失败兜底。
> `/download` 行为一字不动，插件没装上时前端探测到 404 会自动回退到旧路径，功能不丢。

> **v1.1.7：四项网页改进。** ① **点文件夹所在行恢复进入文件夹**（v1.1.6 把行级 handler 整个删掉，连文件夹都进不去了），点文件所在行改为**在线预览**；
> ② **目录 ZIP 显式写入顶层文件夹条目**：v1.1.6 只写了 `Docs/a.txt` 这类带前缀的文件条目，部分解压工具不建隐式目录，解压出来是散装文件，现在 ZIP 第一条就是 `Docs/`；
> ③ **点文件所在行即可预览** `txt / log / json / pdf / mp4 / mp3 / png` 等，前端用原生 XHR 取回 `download` 的字节后用 Blob URL 渲染（弹窗默认隐藏、关闭即释放），不改服务端、不影响上传与移动；
> ④ **图标列按文件类型换字形**：原版对所有文件都用同一个下载箭头，看不出类型、还和每行下载按钮撞车，现在图片 / 视频 / 音频 / 压缩包 / 文档 / 文本各用各的图标并分色，目录仍是琥珀黄文件夹。
> 预览是**只读**的；「编辑完保存回手机」仍需服务端新增覆盖写回接口，见下方可行性结论。

> **v1.1.6：网页交互三项（按真机反馈改）。** ① 行末按钮重排：**删除在最右、重命名紧挨左边**，
> 并在原版「移动」按钮**左边**新增一个下载按钮；② **文件名左边所有区域（复选框列 + 图标列）
> 点击即选中**，原版「点文件图标就下载」的绑定在捕获阶段拦掉，图标只作视觉标识；
> ③ **取消点行下载**：点名称所在行不再有动作，下载统一走每行新增的按钮。
> 目录下载由浏览器端递归 `GET list` + 逐文件 `GET download` + 零依赖 ZIP 打包完成
> （服务端 `download?path=<目录>` 会返回 400，见下）。原上传 / 移动 / 排序 / 折叠面板全部保留。

> **v1.1.5：网页交互三项（按真机反馈改，其中「点行即下载」已在 v1.1.6 取消）。** ① 文件夹与文件不再「颜色太相似」：
> 目录行用 Windows 资源管理器式琥珀黄（图标按钮、文件夹图标、名称、行首色条），文件保持中性蓝灰；
> ② 原来点名称那一列会触发原版 jeditable 的重命名（名称列最宽，感觉就是「点行 = 重命名」），
> v1.1.5 曾改成**点行 = 文件下载 / 文件夹进入**（v1.1.6 一度改为点行无动作 + 独立下载按钮，v1.1.7 已恢复为目录进入 / 文件预览）；
> ③ **重命名改为每行一个按钮**，点开内联输入框，Enter 提交 / Esc 取消，提交仍走原版
> `POST move {oldPath, newPath: 当前目录 + 新名}`。原 `Upload Files`、移动弹窗、拖放上传、
> 排序、紧凑布局、折叠任务面板与 v1.1.4 的选择重置全部保留。

> **v1.1.4：修复「操作后勾选残留」。** 勾选 A 删除/移动后，下次勾选 B 点移动，
> 「已选择项目」里不会再带上 A。列表每次重建（删除/移动/上传/新建/切目录/刷新）都会重置选择，
> 打开移动弹窗时也会剔除已不存在的幽灵项；关闭弹窗同样视为一次操作结束。
> 复现方式：把 v1.1.3 的 JS 换回来跑同一批浏览器用例，8 条断言失败（删除后计数仍为 1，
> 关弹窗后累积到 3 项）；v1.1.4 下 106/106 全过。

> **v1.1.3：诊断日志已全部移除。** 插件运行时不再输出任何 `NSLog` / `[OkaWiFi] ...` 行；
> 功能 1 / 2 / 3 完全不变，该版前端资源与 v1.1.2 逐字节相同（v1.1.4 又改了 JS，见上）。
> 判断插件是否生效请直接看功能表现（长按菜单、蜂窝下能开启且地址正常、网页增强），
> 不要再去抓 syslog。构建闸门会从 `Tweak.xm` 源码和编译出的 dylib 原始字节两侧反查
> `LOG(` / `NSLog` / `[OkaWiFi]`，防止日志回流。

---

## 一、逆向依据（不是猜的）

### 1. 开关逻辑本身没有网络类型限制

`-[BNHttpServerPage changeWifiTransferStateAction:]`（`0x100013480`）是薄壳，真实现 `0x100013a14`：

```asm
ldr  x20, [x20, #0x8]        ; self.httpServer
ldr  x8,  [x20]              ; vtable
ldr  x8,  [x8, #0xe0]        ; isRunning
blr  x8
tbz  w21, #0, 0x100013ba8    ; 未运行 → 启动分支
```

启动分支里只做三件事：`connectionView.hidden = NO`、`startBtn.setTitle(...)`、`httpServer.start(block)`。**整段没有任何 reachability / WWAN 判断。**

### 2. "只有 WiFi 才能开"的真正来源

`-[BNHttpServerPage reachabilityChangedWithNote:]`（`0x1000132a4`）→ 内部闭包 `0x100012ddc`：

```asm
0x100012ed4  ldr   w8, [x22, #0x58]        ; SCNetworkReachabilityFlags
0x100012ed8  tbz   w8, #1, 0x1000130c0     ; !Reachable        → 不可用
0x100012f00  tbnz  w8, #0x12, 0x1000130c0  ; ★ IsWWAN(0x40000) → 不可用
0x100012f04  cbz   w9, 0x1000130c0         ; !usable           → 不可用
```

不可用分支 `0x1000130c0` 做的是：状态文字 `ON/OFF/Waiting`、`connectionView.hidden = YES`、`qrCodeView.alpha = 0`、**`startBtn.hidden = YES`**。

> 也就是说：蜂窝下被限制的只是**开始按钮被隐藏了，用户点不到**；服务器本身完全能启动。这就是为什么功能 2 只需要「把按钮放出来」+「保证 flag 判定不被拦」。

### 3. 热点下地址是空白的真正原因

`GCDWebServer` 的 `_GCDWebServerGetPrimaryIPAddress`（`0x17ff4`）整段逻辑：

```c
getifaddrs(&ifaddr);
for (ifa = ifaddr; ifa; ifa = ifa->ifa_next) {
    if (strcmp(ifa->ifa_name, "en0")) continue;      // ★ 唯一条件，硬编码 en0
    if (!(ifa->ifa_flags & IFF_UP)) continue;
    if (sa->sa_family != AF_INET && != AF_INET6) continue;
    return GCDWebServerStringFromSockAddr(...);
}
return nil;
```

而 `-[GCDWebServer(Extensions) serverURL]`（`0xee44`）：

```asm
bl   _GCDWebServerGetPrimaryIPAddress
cbz  x0, 0xef3c        ; ← 拿到 nil 就直接返回 nil（连 port 都不拼）
```

热点下接口名是 `bridge100`、蜂窝是 `pdp_ip0`，**都不是 `en0`** → 函数返回 nil → `serverURL` 返回 nil → `Helper.uploaderUrl` 返回常量 `"unknown"`，地址栏、二维码、复制按钮全都用它（v1.0.2 静态逆向确认，见「功能 2b」）。

> 这就是为什么单破解 WWAN 判定还不够：**必须在同一份补丁里修正 IP 获取**，否则「能开启但看不到地址」，等于没用。

### 4. 顺带确认的运行时事实

- Swift 类在 ObjC 运行时注册的名字是 **mangled 形式**：`_TtC7Blinker16BNHttpServerPage`（直接从 `class_ro_t.name` 读出来的）。用 `NSClassFromString(@"Blinker.BNHttpServerPage")` **取不到**，代码里做了 mangled → Swift 名 → 后缀遍历三级兜底。
- `BNFileSharingHelper` 自己的 `uploaderUrl` / `uploaderRunning` / `stopUploader` 是**纯 Swift 方法，没有 ObjC 导出**，但它们内部对 `ivar uploader @0x08`（`GCDWebUploader : GCDWebServer`）发送 `serverURL` / `isRunning` / `stop` 三个 **ObjC selector** —— `__objc_selrefs` 槽 `0xCA50` / `0xCA58` / `0xCA60` 已逐个解出确认。所以 hook 点要放在 `GCDWebServer` 上。
- `BNHttpServerPage` 的 `changeWifiTransferStateAction:` 里有大量 Swift 强制解包，`0x100013e24` 起全是 `brk #1`。outlet 缺一个就崩，所以「无界面创建页面」时逐个校验 6 个 outlet 全部非空才继续。
- `Info.plist` 没有 `UIApplicationShortcutItems`，也不能改（破坏签名）→ 用运行时 `UIApplication.sharedApplication.shortcutItems` 注入动态菜单项。
- `AppDelegate` **没有**实现 `application:performActionForShortcutItem:completionHandler:` → 由插件 `class_addMethod` 补上。
- `AppDelegate` 类名同样是 mangled：`_TtC7Blinker11AppDelegate`。

---

## 二、实现要点

### 功能 2a —— 解除蜂窝限制（两层）

**层 1（根因）** `MSHookFunction` 挂 `SCNetworkReachabilityGetFlags`，**只清 `IsWWAN` 这一位**：

```c
f &= ~(1u << 18);   // kSCNetworkReachabilityFlagsIsWWAN
```

按 `0x100012ee4~0x100012f04` 的汇编推演，判定链是：
```
w9  = !TransientConnection
w10 = ConnectionRequired ? w9 : 1
w9  = (OnDemand|OnTraffic) ? w10 : w9
if (IsWWAN) -> 不可用;  if (!w9) -> 不可用
```
蜂窝下实际 flags = `Reachable(0x2) | IsWWAN(0x40000)`，`TransientConnection` 并不置位，`w9` 本来就是 1。清掉 bit18 后整条判定直接走「可用」。

> 刻意**不改** `TransientConnection` / `ConnectionRequired` 等其它位 —— 那些位会被 App 的 SMB、网盘、下载等其它联网逻辑共用，乱改只会引入副作用。

**层 2（兜底）** hook `-reachabilityChangedWithNote:` 与 `-viewDidLoad`，跑完原逻辑后强制 `startBtn.hidden = NO`、`connectionView.hidden = NO`。即便某系统版本 flag 语义有差异，按钮也一定可点。

### 功能 2b —— 热点下 `unknown` 地址修正

#### 真正的根因（v1.0.2 静态逆向确认）

`unknown` **不是 App 渲染出的占位文案，而是 `BNFileSharingService.Helper.uploaderUrl` 的默认值**。
反汇编 `BNFileSharingService.framework` 的共享实现 `0x713C`：

```asm
0x715C  mov  x19, #0x6e75             ; "un"
0x7160  movk x19, #0x6e6b, lsl #16   ; "kn"
0x7164  movk x19, #0x776f, lsl #32   ; "ow"
0x7168  movk x19, #0x6e,   lsl #48   ; "n"   → Swift 小字符串 "unknown"
0x71D8  ldr  x20, #0xca50             ; __objc_selrefs 槽 -> "serverURL"
0x71EC  bl   objc_msgSend(uploader, serverURL)     ; 返回 NSURL?
0x7240  (serverURL == nil) → 直接返回 x19 = "unknown"
0x7268  bl   _$s10Foundation3URLVSgWOb             ; Foundation.URL? 转换
```

同 framework 的 `0xCA58 → isRunning`、`0xCA60 → stop` 也一并确认。完整链路：

```
_GCDWebServerGetPrimaryIPAddress 硬编码 strcmp(ifa_name,"en0")
  → 热点下没有 en0 → 返回 nil
  → -[GCDWebServer serverURL] 在 0xEE94 cbz 后 0xEF3C 返回 nil
  → Helper.uploaderUrl 返回常量 "unknown"
  → 「服务器地址」文字 / 二维码 / 复制按钮全部用它
```

**前两版一直在改 UI 控件（`ipAddress.text`），没打中源头**：Swift `weak` outlet 能否读到、控件用的是 `text` 还是 `attributedText`、App 何时刷新文案，全是不确定因素。

#### 主力修复：hook `-[GCDWebServer serverURL]`

`serverURL` 是 ObjC 方法，`method_setImplementation` 一定命中（`GCDWebUploader` 继承 `GCDWebServer`），不依赖 `MSHookFunction` 对 C 函数是否打桩成功。原 URL 的 host 是合法 IP 时原样返回，**WiFi 下零副作用**；URL 为 nil 或 host 非法时，用 `getifaddrs` 选出的本机 IP 拼一个新 NSURL 返回。端口与运行状态直接从实例取，不用猜、不用扫：

| 取值 | 来源（按优先级） |
|---|---|
| 端口 | `[self port]`（`GCDWebServer` 公开 `NSUInteger`）→ `[url port]` → `gServerPort` → 8080 |
| 是否运行 | `[self isRunning]`（Helper 自己也在用这个 selector）|

地址文字、二维码、复制按钮**一次性全部正确**；`my_stop` 会清掉端口/运行状态，停服后不会凭空造地址。
判定以界面显示为准（v1.1.3 起不再输出日志）。

#### 保留的两层兜底

1. `_GCDWebServerGetPrimaryIPAddress` hook：只采信 `inet_pton` 能解析的 IP（v1.0.1 的修正）。这层失效不影响 v1.0.2 的 `serverURL` 主力修复。
2. UI 层写回（v1.0.1）：`changeWifiTransferStateAction:` / `viewDidLoad` / reachability 之后延迟检查 `ipAddress.text` 并校正。**v1.0.2 起降为兜底**，且放宽了端口门槛——connect 探测只用于优先拿真实端口，只要 `port` / `isRunning` 有证据，探测不到也允许写回，避免把「传输本来就正常」的场景硬卡死。

本机 IP 按接口名打分（`getifaddrs`）：

| 接口 | 分数 | 说明 |
|---|---|---|
| `bridge*` | 100 | 个人热点，电脑连的就是这个网段 |
| `en*` | 90 | Wi-Fi |
| `pdp_ip*` | 80 | 蜂窝 |
| 其它 | 10 | 兜底 |
| `lo0` / `utun*` / `ipsec*` / `awdl*` / `llw*` | 排除 | 回环、VPN 隧道、AirDrop，电脑连不上 |

### 功能 1 —— 桌面长按

1. hook `application:didFinishLaunchingWithOptions:`，在原实现跑完后合并注入 `UIApplicationShortcutItem`（type = `com.oka.wifi.start`，标题「开启 WiFi 传输」，图标 `wifi`）。
2. `class_addMethod` 补 `application:performActionForShortcutItem:completionHandler:`。
3. 点击后：
   - 先在当前视图层级里 DFS 找现成的 `BNHttpServerPage`；
   - 找不到就 `[[BNHttpServerPage alloc] init]` 造一个**不显示**的实例（`RetainObject` 保活），只校验 `httpServer` 非空（其余 6 个是 Swift `weak` outlet，页面没上屏时必然为 nil，不能拿来当校验条件）；
   - 若服务未运行 → 调 `changeWifiTransferStateAction:` 启动；
   - **不再挂后台保活**（产物里已无音频保活链：早期文档提过「`AVAudioSession` Playback + 循环播放 App 自带的 `Happy Dreams.mp3`，音量 0」，现行构建不装载任何这类代码，且有负向闸门 `devkit/check-keepalive.py` 防回流）。如实说明限度：无保活时切后台若进程被系统挂起，端口会断、电脑网页打——回到前台即恢复；开着传输放着不管时的假死由功能 5 自愈兜底；
   - 等 1.5s 读 App 自己写进 `ipAddress.text` 的 URL（`Helper` 是纯 Swift 类，ObjC runtime 反射不到 `uploader`）；读不到再用「本机 IP + 端口」兜底，复制到剪贴板并弹窗显示。

### 功能 4 —— 桌面动态图标（v1.6.6 引入，**v1.6.10 移除**）

**已移除，不再装载任何代码。** v1.6.6 曾实现「WiFi 传输开着时桌面 App 图标自动红染绿、关时回默认原图标」，方案分两半：**注入方**是安装期 helper（`devkit/iconinject.m`，root，postinst 调用）把宿主 `.app` 里默认主图标按像素规则染成绿色，连同 `CFBundleIcons → CFBundleAlternateIcons` 声明与两张 PNG 一起落盘（dylib 跑在 App 沙箱里写不了 `.app`，只能由安装期完成）；**切换方**是 dylib 里的 `OkaSetAppIcon`，只在四个同步点（启动成功 / 停服 / 冷启动 / 回前台）调公开 API `setAlternateIconName:completionHandler:`，关态回 `nil`（= 默认原图），所以「未启用」与「已关闭」桌面同图、不破坏 App 签名。红→绿映射判定 `r ≥ 89 且 r > g×1.7 且 r > b×1.7`、映射 `G'=R×1.06、R'=R×0.12、B'=R×0.10`，曾是可单测纯函数（随功能一并删除）。

**为什么移除**：v1.6.6 → v1.6.9.2 六个版本持续修注入链路——v1.6.7 修状态行与面板行序、v1.6.9.2 修装机形态门控口径（旧口径把「App Store 原版但无 `iTunesMetadata.plist`」的宿主误判成非原版、注入被白白跳过）——用户真机始终反馈「没生效」，2026-11-28 决定移除。v1.6.10 起：dylib 切换链（`OkaSetAppIcon` / 四同步点 / 面板三态行）、helper 三件套（`iconinject.m` / `iconinject-core.h` / `selftest-iconinject.c`）、共源常量头 `oka-icon-common.h`、正向闸门（`check-icon-switch.py` / `selftest-icon-gate.py`）全部删除；`build.sh` 换成负向闸门防回流——源码层 `check-no-icon-gate.py`（剥注释后查 12 个禁用标识符）+ 反证 `selftest-noicongate.py`（1 良性 + 7 破坏 + 还原），产物层 dylib 二进制不得再含 5 个图标符号、旧 6 个文件不得回流 `devkit/`、`mkdeb.sh` 必须含残留清理三字面量。

**旧版注入残留怎么清（v1.6.10 安装 / 卸载钩子的新职责）**：v1.6.6–v1.6.9.2 的 helper 往宿主 `.app` 写过三处——Info.plist 顶层 `OkaIconInjected` 装态标记键、`.app` 内 `OkaIconGreen@2x.png` / `OkaIconGreen@3x.png` 两张备选图标、`CFBundleIcons → CFBundleAlternateIcons` 里的 `OkaIconGreen` 声明。v1.6.10 的 postinst（安装）与 prerm（卸载）都会遍历宿主 `.app`：`plutil -remove OkaIconInjected` + `rm` 两张 PNG，幂等（没注入过的设备走一遍是空操作）、任何失败都不阻断 dpkg（plutil 不可用时静默跳过并明示）。**唯一删不掉的是嵌套键**：`CFBundleIcons → CFBundleAlternateIcons` 是嵌套路径，`plutil` 的 keypath 删除不支持它，只能留一份**惰性声明**——没有人再调 `setAlternateIconName` 时，它对 iOS 无任何行为影响。桌面图标若未立即恢复，手动跑一次 `uicache` 或重启设备。

**沉淀下来、不随功能 4 移除的设置面板修正**（v1.6.6–v1.6.9.1 真机实测得来，今天仍在生效）：

- **⚙️ 设置按钮改名**：原「🔒 密码」改名「⚙️ 设置」（功能早已不止密码）；浮动按钮从右下角挪到页面右上角——右下会遮挡 WebDAV 传输页签（用户实测反馈）。
- **浮动按钮偏移钉死 ≥ 56**：v1.6.6 的 `constant:8.0` 让按钮压在 WiFi 页顶部提示标签的文字上，两代真机复测（8 → 40 仍糊、再降到 56 才错开提示区），闸门常量下限钉到 56（40.0 直接红）。
- **「长按快捷菜单：开/关」行是面板第一个动作，「取消」垫尾**——用户实测 v1.6.6 里这行被夹在密码字段和取消之间看漏，误以为开关被删了。
- **只读信息走 message，动作栈收敛为 4 行交互行**（长按快捷菜单 / 关闭密码 / 保存 / 取消）：v1.6.6 → v1.6.7 → v1.6.8 三代实测收敛出一条不变式——**动作行总数一旦超过末 4 行，超出的行从栈顶开始整行消失**（键盘弹起时高发；两代反馈截图密码框均获焦、键盘占掉约 290pt 高度预算）。message 是纯文本、可控高、实测从不丢；构建版本行（`OKA_BUILD_TAG`）就住在这里——用户报「开关不见了」时第一件事是核对设备实跑构建（旧 dylib 残留 / App 装完没杀，都会让新代码不生效而面板外观看不出差别）。
- **present 前 `endEditing:` 收键盘 + 延时 0.35s，completion 里再 `resignFirstResponder`**：v1.6.9 修「面板弹出后宿主密码框键盘仍占位、挤掉底部动作行」；v1.6.9.1 装机复测发现 `UIAlertController` present 完成后会**自动让自己的密码 field 成为 first responder**、键盘重起——0.35s 只等掉了宿主的，没防住 alert 自己的自动获焦，于是 present completion 同一帧再收一次。已知限度：用户之后**主动点面板密码框**输入时键盘仍会遮住底部动作行（`UIAlertController` 固有限度），收起键盘或点面板外区域即恢复。

### 功能 5 —— 服务假死自愈（v1.6.7）

**用户实测症状**：开着 WiFi 传输过一会儿电脑网页打不开；App 没被杀；WiFi 传输页连接状态从「已连接」变「等待中」；**关掉再打开开关，电脑立刻能访问、状态回「已连接」**。即服务层假死，而 App 的 ON/OFF 开关与宿主 UI 都不体现死态。

**为什么不能拿 `isRunning` 当探活判据**：假死时（监听 socket 被系统回收 / Wi-Fi 漫游后僵住）实例 `isRunning` 仍恒 YES，宿主也照常显示 ON——拿它探活等于没探。必须 `CFSocketConnectToAddress` 连 `127.0.0.1` 的本地回环实测（0.5s 超时，只碰本机不外联）。

**自愈走与用户手动「关开」完全相同的路**：`objc_msgSend` 给同一实例发 `stop` + `startWithOptions:error:`，自然经过 `my_startWithOptions` hook，`suspend=NO`、密码头、固定端口 fallback（`use != base` 退一步）全部自动重放——不另起一条私路，也不出现「状态位置成成功但服务没起来」的脱节。

**三个触发面**：`applicationDidBecomeActive:` 回前台顺手探一次（用户回来第一件事就是刷新网页）；启动时挂 45s 周期定时器（兜「没人切前后台、一直挂着」）；防抖 90s（连续假死通常是路由器踢客户端 / 系统限制，无限重拉只会耗电刷日志还掩盖真问题）。

**反例判据全部可失败**（`devkit/check-service-heal.py` + `selftest-service-heal.py` 10 个破坏样本 + 1 个良性）：探活改用 `isRunning` / 自愈只改状态位不重放 / 删防抖 / 删任一触发面 / 删 `dispatch_resume`（timer 创建了永不触发）/ 实例或 options 不落袋（重放丢密码头，网页端 401）/ `CFSocketCreate` 删 callout 参数 / `ServiceHeal` 偏好读不到，每一条都必须让闸门红。

### 功能 6 —— 导航栏 WiFi 传输开关（v1.6.11）

**要解决的问题**：原来要开 / 关 WiFi 传输，得先进 WiFi 传输页（或长按桌面图标）。文件列表页是用户停留时间最长的一页，却完全看不到传输状态——用户只能靠「电脑那头能不能打开」来判断。

**挂在哪一页、凭什么确定是这一页**：截图里那一页是 `_TtC7Blinker22FilesBrowserController`（Swift 类的 ObjC 注册名，就是 mangled 形式；用 `Blinker.FilesBrowserController` 调 `NSClassFromString` 会返回 Nil，hook 静默不生效）。这个判断不是靠「看起来像」，而是把它 ivar 表与截图逐项对齐：`hbgrMenuBarButtonItem`（左侧三条横线）、`selectBarButtonItem` / `searchBarButtonItem` / `moreAboutViewOptionsBarButtonItem`（右侧三个图标）、`pathBarContainerView`（「我的本地文件」那一行）、`toolbarViewModeButton`（右侧白色圆角胶囊）。

**① 状态怎么展示**：一颗胶囊 = 状态圆点 + 三个汉字，四个状态一一对应真实数据源：

| 状态 | 圆点 | 判定依据 |
|---|---|---|
| 未开启 | 白（α 0.55） | 服务没在跑（`gServerRunning` 为假或端口为 0），且本次 App 生命周期内没开过 |
| 待连接 | 黄 | 服务在跑、回环探活通过，且 `_activeConnections` 为 0 已超过宽限期（没有电脑连着） |
| 已连接 | 绿 | 服务在跑、探活通过，且 `_activeConnections > 0`，或**宽限期内**刚见过连接（滞回，见下） |
| 已停止 | 橙 | 服务对外报在跑，但 `CFSocketConnectToAddress` 连 `127.0.0.1` 连续失败满阈值 = 假死（与功能 5 同一套探活） |

「已连接」取的是 `GCDWebServer` 的 `_activeConnections`（用 `class_getInstanceVariable` 直读 ivar，并校验类型编码是 `q`）。这里**如实写明限度**：它是「连着的客户端数」，不是「正在传文件的字节速率」——GCDWebServer 没有就绪的速率口径，硬编一个就是假指标。另外读不到 ivar（GCDWebServer 换实现）时返回 `-1` 表示未知，**不返回 0**：返回 0 会把「不知道」渲染成「待连接」，等于给用户一个假状态。

**⑤ 显示侧有滞回，单次采样不翻转（v1.6.15）**：`_activeConnections` 是瞬时值——浏览器 keep-alive 空闲关一条、刷新重建一条，任一采样撞上空档，按瞬时值判就会把「已连接」打回「待连接」；探活侧同理，单次回环 connect 繁忙超时就判「已停止」、下次成功又画回来。用户实测的「连接后胶囊在已连接/待连接之间自动来回切换」就是这两个口径对瞬时的如实反映。修法（`OkaXferConnState` / `OkaXferDisplayState`）：**已连接带 25s latch 宽限**——见到一次连接，宽限期内计数回到 0 仍显示已连接；**连续 2 次探活失败**才判已停止；latch 时间戳只在**不探活**的快路径刷新（探自己的回环 connect 可能把计数瞬时抬高，不能拿它当用户的连接刷新 latch）。开关决策（`OkaXferToggle`）与 `/oka-xfer` 诊断仍走权威口径 `OkaXferStateNow`——「屏上别抖」与「现在到底开没开」是两件事，不混用。真实断开后最迟 25s 落回待连接；服务器真死时最迟约 4s 判已停止。

**② 开关交互怎么实现**：整颗胶囊挂一个 `UITapGestureRecognizer`（不是只有 7pt 的圆点——那样点中是碰运气）。点击按当前状态分两路：未开启 / 已停止 → 开；待连接 / 已连接 → 关。

开启路径**没有**复用长按菜单的 `StartWiFiTransfer`：那个函数开头有一段「已经开着就别再点」的启发式判据（`existing.length || portLive`），`existing` 读的是页面 `ipAddress` 里的文字，而 App 关掉传输后常常不清这段文字——于是开关点了没反应。那段判据对长按菜单是对的（避免误中断正在传的文件），对这个开关是错的，所以自己走：状态由 `gServerRunning` + 回环探活给出，比页面文字权威。启动是异步的，1.5s 后核一次（不用 0.8s：那时经常还没起来，会误报失败弹窗）；真失败也不弹错，状态自然停在未开启 / 已停止，用户再点一次即可。

**关闭路径有一个硬约束**：App 的 `-[BNHttpServerPage changeWifiTransferStateAction:]`（真实现 `0x100013a14`）**开、停两条分支**都对 weak outlet 做「load 完立刻 `cbz → brk #1`」的强制解包，七个 `brk` 连成一片（`0x100013e24..e40`）。页面没真正上屏时这些 outlet 是 nil，调下去就是**硬崩**——不是 ObjC 异常，`@try` 兜不住。所以调 App 入口前必须先过 `OkaXferOutletsReady`（逐个确认 `connectionView` / `qrCodeView` / `startBtn` / `ipAddress` 都非 nil）；不齐时降级为只对服务实例发 `stop` / `startWithOptions:error:`，绝不进那段代码。这也意味着：开关**不依赖**用户曾经打开过 WiFi 传输页。

**③ 布局与对齐**：三级挂载，按页面实际结构逐级回退——这是 v1.6.12 的修正，v1.6.11 只有第一级且判据写错（见下「为什么第一版没出现」）：

| 路径 | 条件 | 落点 |
|---|---|---|
| A | `navigationController.topViewController == vc`（本页就是导航栏渲染的那一页） | 追加到 `leftBarButtonItems`（**不是替换**），落在汉堡右侧空白区，不动右侧三个图标，也不碰 `titleView` |
| B | 本页是别人的子控制器 / item 轮不到渲染，但导航栏在屏上 | 直接 `addSubview` 到 `navigationBar`，`centerX` 对齐 + `centerY` 对齐（这一页标题在下面灰色路径条里，蓝栏中段本就是空的） |
| C | 连可见导航栏都没有（自绘顶栏 / 全屏页） | 挂到 `vc.view`，`trailing` 让开右侧图标区 90pt、`top` 贴 safeArea 下 4pt |

高度 27pt。A 路径的垂直居中交给 `UIBarButtonItem`；B/C 路径用 `centerYAnchor` / `topAnchor` 显式约束（不写死 y），所以不同机型、不同导航栏高度下都对齐。左右内边距各 9pt、圆点 7pt、圆点与文字间距 6pt、文字区固定 40pt。

B/C 路径有一个必须配套的动作：胶囊不归导航栏管，页面切走不会自己消失。所以补了 `viewWillDisappear:`（本类原本**没有**实现它，走 `class_addMethod` 补，不能 `HookInstanceMethod`——那会沿继承链改到 `UIViewController`，污染全 App 每个页面），离开时摘掉；补实现后还要**向 super 转发**，否则等于屏蔽掉 `UIViewController` 自己的默认行为。

**④ 为什么和现有状态栏风格一致**：胶囊圆角取高度的一半（`27/2`），与右侧 `toolbarViewModeButton` 的白色圆角容器是同一套语言；底色 `white 0.18`、文字 12pt semibold 白色，落在蓝色导航栏上对比度够、又不抢右侧图标的权重。**四个状态文案统一三个字**（未开启 / 待连接 / 已连接 / 已停止）：文字等长 + 文字区固定宽度，状态切换时胶囊宽度不变，导航栏不会因为文字变长而左右跳一下。

**为什么两个 hook 都要挂**：App 在进出选择模式时会整套重设 `leftBarButtonItems`，只挂 `viewDidLoad` 的话，用户进出一次选择模式开关就永久消失。所以 `viewDidLoad` 与 `viewWillAppear:` 都挂，且都做**幂等**（按类识别已有项、命中就早退），否则每进一次页面就多叠一颗。

**已知限度**：「已连接」是连接数不是传输速率（见上）；「已停止」需要一次回环连接才能判定，探活走后台队列并按 2s 节流，所以状态最多晚约 1~2 秒；胶囊不显示 IP 与端口（那是 WiFi 传输页的职责，塞进导航栏会挤掉标题）。

**为什么第一版没出现（v1.6.11 的实际故障）**：v1.6.11 的挂载函数第一行是

```objc
if (!vc.navigationController) return;   // ← 这条判据本身是错的
```

当时的理由写在注释里：「`navigationItem` 是懒建的，非 nil 不代表有导航栏；判据取 `navigationController` 才是真条件」。**理由错在**：子控制器（`parent` 链上的子页）读 `navigationController` 同样返回非 nil —— 这是个便利访问器，会沿 `parentViewController` 往上找。于是这一页若只是父容器的子控制器，守卫照样放行，item 被塞进一份**永远不会被渲染**的 `navigationItem`（导航栏只读 `topViewController` 的 item）。

后果正是用户看到的那三种「什么都不发生」：不显示、不崩溃、不留日志。而且它连「加错地方」都算不上——item 确实加上了，只是没有一个 UIKit 对象会去读它。

真正决定「item 会不会被画」的是 `nav.topViewController == vc`，不是非 nil。所以 v1.6.12 把判据换成这个，并补了 B/C 两条不依赖 `navigationItem` 的挂法：判不成栈顶时仍能让胶囊出现在蓝栏上。

**同时补上了自证通道**：加 `GET /oka-xfer`，返回 `route`（走的是 A/B/C 哪条）、`host`（宿主类名）、`calls`（装挂被调了几次，0 = hook 根本没跑）、`taps`（胶囊被点了几次，0 = 手势没触发）、`ctlAlive` / `ctlInWindow`（胶囊是否还活着、是否真的在视图树上）、`frame`（实际几何）、`hidden` / `alpha`、`state`、`serverRunning`、`port`、`conns`（`_activeConnections` 原始值，-1 = 读不到）与 `grace`（距上次见到连接的秒数，负数 = latch 未启用）。理由是这次的教训：挂错了**没有任何痕迹可查**，用户只能说「没出现」，而本机既没有 clang（无法编译验证）也没有越狱设备（无法真机复现），只能靠静态反汇编推断，推错一次就是一个版本。有了这个接口，下次出问题打开 `http://<地址>/oka-xfer` 就能看到事实，不必再猜。**v1.6.16 起新增两组自证字段**：音频组 `audBlk`（激活被拦几次）/ `audPass`（放行几次）/ `audCat`（类别被改写几次）/ `audFrame`（/ `audOn` / `audAllow`）——进 App 仍然停掉别的音频时看这里：`audBlk` 一直 0 = 钩子没挂上或宿主走了别的会话路径；解压组 `extPrompt`（确认框弹了几次）/ `extOK` / `extCancel` / `extNoPath`（拿到入口但读不到原文件路径的次数）/ `keepHits`（keep-set 拦下删除几次）/ `keepLive`（当前 keep-set 内条目数）/ `extOn` / `keepOn`）——解压后原文件还在不在，看 `keepHits` 是否随解压增长。**v1.6.18 起再加一组装机自证**：`ver`（构建号，装机后**先核对它是不是 `v1.6.20`**——分不清「没生效」与「装的是旧版」等于没法排错）/ `engStart` / `engMain` / `engUnlinkOff`（引擎层收口是否活着）/ `engGrid`（点选钩是否被调用）/ `guardHits`（守删启发式拦下几次），**v1.6.19 再加系统层十三字段** `qHook / qSeen / qExtract / qPrompt / qOK / qCancel / qNoVC / qGrace / clsFBC / clsGrid / clsExt / engUnlinkSeen / startUnconfirmed`，逐字段判据见「功能 8」节。v1.6.15 起 `conns` / `grace` 专治「状态来回跳」：`grace` 为正且持续增大 = 滞回正在按设计兜着瞬时抖动；`conns` 一直在 0 而 `grace` 被反复刷新 = 有东西在冒充连接（探活自计数或宿主自身周期连接），那不再是显示层的问题。

**闸门**：`devkit/check-navswitch.py`（17 条判据，全部落在函数体内并检查调用形态与顺序——不写「标识符存在」这类永真判据）+ `devkit/selftest-navswitch.py`（34 个破坏样本，每条都要求**对应判据键精确变红**；只断言「返回 1」会放过「A 判据误拦了 B 的样本、B 其实从未被验证」这种假绿）。另有 3 个良性扰动样本，防判据过严。v1.6.13 起每条样本还要过「剥注释后必须真的变了」的锚点校验（防注入打在注释行上、样本变假）；产物层同向判据在 `build.sh`：dylib 必须含 mangled 类名与四个状态文案。

其中一条破坏样本就是 **v1.6.11 的真身**（「守卫退回只判 `navigationController` 非 nil」）。它当年能过闸门，因为闸门就是这么写的——现在留作永久反证：判据一放松回那个形态，立刻变红。

**v1.6.13：修「胶囊看得见但点不动」**——用户装完 v1.6.12 后反馈「胶囊能看到了，但是他不能点击进行开启，只能看状态」。状态显示、挂载、布局全部正常，只有点击这一路是死的，而且**不崩、不报错、什么都不发生**。

根因在 UIKit 的 target-action 约定，而我当年写下的注释把它写反了：原实现「为了让构造函数干净一点」，单独造了一个 `OkaXferTapTarget` 承载体做手势 target——我在注释里写「UIGestureRecognizer 会强引用 target」，**这句是错的**。真实约定是 `Control objects do not (and should not) retain their targets.`，识别器对 target 是**弱引用**。于是那个承载体只是 `OkaXferMakeControl` 里的局部变量，函数返回、autoreleasepool 排空即释放；用户每点一下，识别器去调一个已经不复存在的对象，弱引用归零——什么都不发生，也不崩。状态显示走 ticker 另一条链路，与手势无关，所以只有「点」是死的。

修法：target 直接用胶囊自身（ctl）。胶囊被 superview / `UIBarButtonItem.customView` 强引用，生命周期与视图树一致，不存在「先死」。承载体类整个删掉——少一个抽象，少一个能犯错的环节。同时把根因和 Apple 文档那句话都写进 `Tweak.xm` 的注释，防止下一个人再照着错注释写。

顺手做了两件事防止「下次还得靠猜」：

- `/oka-xfer` 新增 `taps` 字段（点击计数）。以后再遇到「点不动」：`taps` 恒 0 = 触摸没到胶囊；`taps` 在涨而 `state` 不变 = 进了手势回调，是 `OkaXferToggle` 那段的问题。两种故障从此不用猜。
- selftest 加**锚点守卫**：这次跑自测时发现「胶囊没有任何手势」这个破坏样本居然 PASS。逐层查下去，判据本身是红的（手工删掉那行调用立刻变红），问题在自测的注入机制——`replace(old, new, 1)` 只替换**第一处**匹配，而那条锚点串恰好也是 `Tweak.xm` 里一段根因注释的子串，替换全打在注释上，真实代码原封不动。闸门 PASS 是正确行为，但**样本什么都没测到**——它会报告「未拦住」，而真实场景里闸门拦得住，这比漏报更能把人带偏（本仓库第三次踩「注释被当代码」：v1.1.8 的 `window.location`、v1.6.3 的 hover 闸门、v1.6.12 的诊断日志闸门，这次是它的镜像——**闸门对的时候注入器也会被注释打成假的**）。现在每条样本注入后都要过一道「剥注释后必须真的变了」的校验，锚点落在注释里直接判样本构造失败，同时 ⑪a/⑪b 两个样本的锚点改成带上下文的唯一串。反向验证过：把锚点改回会撞注释的样子，校验立刻报「样本是假的」并 exit 1。

**v1.6.14：修「第一次点胶囊必然提示没找到传输服务」+ 点击反馈动画**——用户装完 v1.6.13 后反馈（原话）：「点击胶囊为什么提示，''没找到传输服务，请在 App 的 WiFi传输页手动开启一次。''手动开启一次后才能正常点击胶囊开启或者关闭了。虽然点击胶囊能开启了，但是能不能有个动画效果，比如胶囊闪一下，让我知道点击胶囊成功了。」

第一件事是**真缺陷**，不是用户不会用：点胶囊走 `OkaXferStart()`，它有两条路——① `OkaXferCallAppToggle()`（经 `OkaXferResolvePage` 找到传输页、过 `OkaXferOutletsReady` 四 outlet 守卫后调 App 自己的 `changeWifiTransferStateAction:`）；② `OkaXferInstanceStart()`（直接对落袋的服务实例发 `startWithOptions:error:`）。**用户从没在 App 的 WiFi 传输页开过传输时，这两条必然同时失败**：屏幕上没有传输页 → 只能造无界面页 → 无界面页的 outlet 是 Swift weak 槽，`MakeHeadlessPage` 的注释写明「页面没上屏时它们是 nil 是正常的」→ 守卫必 NO；而服务实例还从没被创建过，`gServerInstance` 就是 nil。用户「去 App 手动开一次就能用了」= 手动开过之后两条路才都通（传输页上过屏、outlet 连上；实例也落了袋）——**那不是用户该做的补救，是我们的漏洞**。

修法是在 `OkaXferStart` 末尾补第三条兜底：`StartWiFiTransfer(NO)`，即长按菜单从 v1.0 就在用的同一条启动链。选它有三个理由：它内部自己 `FindPage → MakeHeadlessPage`（httpServer 由 `MakeHeadlessPage` 校验、页面塞 `gRetained` 保活，这条路径生产验证了十几个版本）；`fromShortcut=NO` 不弹结果 alert，与胶囊的交互一致；它开头那段「已经开着就别再点」（`existing.length || portLive`）只在**开过之后**才可能为真，而走到这里的定义恰恰是「从没开过」，不存在被误判成「已在运行」而空转。**没有**把 `OkaXferOutletsReady` 从启动分支上摘掉——那个守卫守的是真崩（反汇编 `0x100013e24..e40` 七个 `brk #1`），它真正的适用面是停止分支；摘掉它等于用一个静默失败换一个硬崩。兜底前还留了一道 `LookupClass` 验类：App 换版把传输页类改名时如实返回 NO，让原来那句提示照旧出现，不把「真找不到」粉饰成「已处理」。

第二件事是体验：点胶囊时胶囊自己闪一下（`okaFlashFeedback`：背景 alpha 0.18→0.55 + 缩放 1.06，0.12s 后 0.18s 收回，`UIViewAnimationOptionBeginFromCurrentState` 防连点重入）。开关动作是异步的（App 内部进全局队列、1.5s 后才核验），不闪用户就只知道「点了」、不知道「成没成」，反应是连点。反馈动画只动胶囊自身的 `backgroundColor` / `transform`——`okaApplyState` 每秒被 ticker 调一次，它只改 `_dot.backgroundColor` 与 `_label.text`，两边不碰同一批属性，闪一下就与状态渲染无关（ticker 1s 一拍、动画总长 0.3s，必然重叠，这一点是设计前提不是巧合）。

闸门跟着长了两条判据（`check-navswitch.py` 14 → 16 条，破坏样本 23 → 29 个）：

- `tapFeedback`：点击处理必须真的调 `[self okaFlashFeedback]`；反馈必须是动画（`animateWithDuration`，瞬间赋值不算反馈）；**动画块里不得碰状态渲染的属性**（`_dot` / `_label` / text / `okaApplyState` / xferState）——那是与每秒一次状态渲染抢属性；每个 `animateWithDuration` 都要带 `BeginFromCurrentState`（连点跳回起点会抖）。四个破坏样本逐一精确变红。
- `startChain`：`OkaXferStart` 必须三条路齐全，且**兜底排在最后**——兜底内部不过 outlet 守卫，排到前面等于每次点开关都先碰一次可能 brk 的分支。两个破坏样本（删兜底 / 兜底提前）。

**v1.6.15：修「连接后胶囊在已连接/待连接之间自动来回切换」**——用户装完 v1.6.14 后反馈（原话）：「连接后，胶囊那里会在已连接和待连接或者待连接和已停止之间自动来回切换，这个查一下是什么原因。」

三个候选根因都定位了，滞回修法对三者同时成立（详解见「功能 6」第 ⑤ 条）：

1. **H1 连接数的瞬时性**。`_activeConnections` 是瞬时值而不是「有没有电脑连着」：浏览器 keep-alive 空闲关一条、刷新时旧 socket 关、新 socket 建，两件事之间有空档，ticker 每秒采样一次，撞上空档就把「已连接」打回「待连接」——用户看到的就是来回跳。
2. **H2 探活自计数**。我们自己每 2s 做的那次 `OkaPortAlive` 回环 connect，**可能**把 `_activeConnections` 瞬时抬到 1（本机没有 GCDWebServer 二进制可反汇编证实，设计必须对两种行为都成立）。若拿它刷新「已连接」latch，用户明明断开半天胶囊仍显示已连接。
3. **H3 探活误判**。`OkaXferRefreshAsync` 里**单次**探活失败即把状态画成已停止，下次成功又画回来。回环 connect 有 0.5s 超时，繁忙 / accept 队列满时单次超时就会误判——这就是「待连接/已停止之间自动来回切换」。

修法（`OkaXferConnState` / `OkaXferDisplayState`，注释里按 H1/H2/H3 编号）：

- **已连接带 25s latch 宽限**：见到一次连接记下时刻，宽限期内计数回到 0 仍显示已连接（治 H1）。权威状态（未开启 / 已停止）仍即时返回，不等宽限。
- **连续 2 次探活失败才判已停止**，成功即清零（治 H3）。服务器真死时最迟约 4s（两次探活间隔 2s）判出来，比单次判慢两拍，但不再误跳。
- **latch 时间戳只在不探活的快路径刷新**：探活完成路径允许*读* latch（否则它一拍和 ticker 一拍互相打脸），但永不*写*（治 H2）。
- 滞回参数：`kOkaXferConnGrace = 25.0`、`kOkaXferProbeFailsMax = 2`，都是常量，调值不算回归（良性扰动样本守着这条）。
- `/oka-xfer` 补 `conns`（原始连接数）与 `grace`（距上次见到连接的秒数，负数 = latch 未启用）两个自证字段：屏上的「已连接」不再等于「此刻有连接」，下次再遇到跳变，这两个字段负责把「根因在显示层」与「根因在宿主」分开。

闸门再加一条判据 `stateHysteresis`（17 条判据、34 个破坏样本），五个破坏样本逐一精确变红：快路径退回瞬时口径（H1）/ 失败阈值退化成 1（H3）/ 探活路径刷新 latch（H2）/ 显示口径绕开 latch（写了滞回却没接上）/ 权威分支不清滞回状态（服务没跑还带着旧 latch 账）。

**v1.6.12 首轮构建为什么全红（两处自己打自己）**：修完挂载逻辑推上去，三个 job 全部 failure，而且**闸门全绿、卡在编译**。两个原因，都不是编译错误：

1. **诊断日志闸门把自己的注释当调用。** 那条判据当时是 `build.sh` 里的一行裸 shell：`grep -n 'NSLog' Tweak.xm`。而我这次在 `OkaXferDiagResponse` 上方写了一整段说明——「产物里禁止 NSLog / os_log，写日志会让整个构建失败」——文档里提到这个名字，裸 grep 就当代码命中，直接 `exit 1`。同一个坑本仓库踩过两次（v1.1.8 的 `window.location`、v1.6.3 的 hover 闸门 6 条假红），教训写过两遍还是自己踩。现改为 `devkit/check-nolog.py`：**先剥注释再查**，剥离器自身先做单元自证（自证失败 exit 2 不放行——剥离器坏了却继续判，等于所有判据一起变瞎）。
2. **同一条判据承诺了 `os_log` 却从来没查。** 注释从 v1.1.3 起就写着「禁止 NSLog / os_log」，代码只查 `NSLog`。一条不出现的规则就是永远通过的规则——现已补上 `os_log` 一族与 `LOG(` 宏。

顺带修掉一个**真实缺陷**（不是构建问题，是产物问题）：`#define OKA_BUILD_TAG` 忘了从 `v1.6.11` 改成 `v1.6.12`，产物里编进去的仍是旧版本号，而设置面板「插件版本」行显示的正是它。功能是新的、版本号是旧的，比不显示更误导人（按 README 排错表核对版本会得出「没更新」的错误结论）。现已加判据：源码的 `OKA_BUILD_TAG` 必须等于 `v${VERSION}`，且该串必须真的出现在 dylib 里。

### 功能 7 —— 不再抢占音频会话（v1.6.16）

用户反馈（原话）：「我主要是用它传文件，不想一进它，其他app播放的音频就停止」。

**根因（实证，不是猜的）**：App 的 `Info.plist` 带 `UIBackgroundModes: audio`；启动链上 GAD 广告 SDK / BNAudio（EZAudio）会走 `AVAudioSession setCategory:Playback + setActive:YES`。别的 App 的音乐被打断，不是因为接了音箱或蓝牙，就是这个音频会话被激活——iOS 的音频会话是全局抢占式的。

**实现（钩在 ObjC 方法层，最贴近根因、不破坏签名）**：

1. `dlopen("/System/Library/Frameworks/AVFAudio.framework/AVFAudio")` 后取 `AVAudioSession` 类，注册四个实例方法钩，**不做 gate**——App 换版把初始化链挪走时钩子照样挂上，不会「恰好在某个版本上失效」。
2. **v1.6.20 起：激活真的发生，但类别强制 Ambient**。v1.6.16–v1.6.19 是「`setActive:YES` 直接 `return YES` 假装成功、不真正激活」——别的 App 的音频确实没被打断，但**宿主自己的播放器也拿不到激活的会话，于是 App 里放什么都是静音的**（用户实测「在 xhub 里打开音乐也没有声音」）。用「把功能关掉」实现「不打断」，属于过度拦截。现在改为：照常调原实现让激活发生，但在激活前把类别压成 `Ambient`。Ambient 与其它 App 混音、尊重静音键 —— 宿主能出声，别人正在播的也不会断。
3. 四个 category 入口全部降级（v1.6.20 补齐第四个）：`setCategory:` / `setCategory:mode:` / `setCategory:mode:options:`，以及**之前漏挂的 `setCategory:withOptions:error:`**（宿主二进制里确实有这个 selref，从这条路设 Playback 会绕过降级）。把 `Playback` / `SoloAmbient` / `PlayAndRecord` 改写为 `Ambient`。
4. 计数器只走串行队列 `OkaSyncQueue` 写，诊断读帧也走同一队列（ARC 下跨线程裸读字典有 use-after-free 风险，这是自查出的真缺陷，不是假想）。

**局限（如实）**：`Ambient` 类别本身按系统规定会被静音键静音（这是「安静」的代价，也是防止打扰的必要条件）；若宿主确实需要在静音键打开时也出声（例如音乐播放器主动播放），把 `AllowHostAudio` 设 `YES` 放行（默认 NO）。`UIBackgroundModes: audio` 是 App 自己的声明，本插件不动它——只是保证会话类别是混音型的。`BlockAudio` 设 `false` 可整体关掉本功能（回到「跟着宿主抢会话」的原版行为）。

### 功能 8 —— 点压缩包先问「是否解压」（v1.6.16 引入；**v1.6.22 撤除「保留原文件」整套逻辑**）

> **v1.6.22 重要更正**：用户实测澄清 —— **原版本来就不删原文件**。v1.6.16 起的 keep-set / 守删启发式 / `unlinkOnSuccess` 压制 / 六个删除通道拦截，全是在解决一个不存在的问题，还给 App 带来误伤风险（拦删除可能影响其它流程）。**整套已撤除（约 290 行）**，只保留「弹窗确认」这一件事。
>
> **v1.6.24 已针对 ipa→zip 自动改名做处理（先看下面 v1.6.23 的分析，再看这一条的执行）**：
> 反汇编定位到 Blinker 主程序 0x10016b900 处一句 -[NSFileManager xxxItemAtPath:toPath:error:]（两个路径 + error 出参），其前在拼 pathExtension / '.'，其后立刻拼 "Copy and renamed to: " 日志串 —— **这就是自动改名的执行点**。
> 做法：在 NSFileManager 的 move/copy × Path/URL 四个方法上挂钩，认出「同目录 && 目标是 .zip && 源不是 .zip && 源是普通文件」签名后，**不做 move/copy，改为 link()** —— .zip 成为同一 inode 的第二个名字：原名保住、App 拿 .zip 解压照样读得到、解压后 App 删 .zip 时原名自动存活。不直接拦的原因：直接 return YES 假装成功会让 App 拿一个不存在的 .zip 去解压而失败。link() 失败则退回原 move/copy，绝不比原来更糟。
> 新增自证：zipRenameSeen（识别签名出现次数）/ zipRenameLinkOK（原名已保住）/
>  zipRenameFallback（link 失败退回）。plist 开关 NoZipRename（默认开）。
>
> **v1.6.25 实测跟进**：用户装机验证 v1.6.24 后反馈 —「点 ipa 后会新生成一个同名的 zip，但 **ipa 文件还在**」。这正是 link() 方案的预期形态：原名保住了，但多出一个 .zip 名字。
> 本版在解压完成后把它清掉：`MZAsyncExtractionOperation` 的 `main()` 返回即解压任务干完，此时 `unlink` 那个 .zip 绝对安全 — unlink 只删**一个名字**，inode 要等所有 fd 关闭才释放，而 ipa 是同一 inode 的另一个硬链接，无论解压器是否还开着 fd 都不受影响。且只清登记过的路径，绝不碰用户自己的 zip。
> 新增自证 `zipCleanup`：期望 `zipCleanup == zipRenameLinkOK`（link 出来的都清干净了）；小于它说明还有 .zip 留在目录（解压 operation 没走 my_mzMain，或用户提前退了 App）。
>
>（以下是 v1.6.23 的原始分析）
 `Blinker.LocalFileViewController` 的 mime 检测流程里。二进制证据：`Copy and renamed to: ` / `Open_archive_by_mime` / `Archive type mime: ` 紧跟在 `isOpenFromOtherApp` / `isOpenInsideSandbox` / `cloudDirectoryPickerNavigationViewController` 之后，属同一模块。它发生在**任何 UI 钩之前**，触发入口在插件挂得到的清单之外。要拦只能改 binary patch —— 那会破坏签名、影响 App 正常的 mime 分流（视频/文本也靠这条），风险不可接受。
>
>（原 v1.6.22 的表述）
用户实测确认：**弹窗出现时 ipa 已经变成 zip 了** —— 改名发生在弹窗之前，而触发它的入口在本插件挂不到的那段代码里（`engGrid` 恒 0 已证 Blinker 类钩不触发）。下一版处理。
>
> 已删自证字段：`keepHits` / `keepLive` / `keepOff` / `engUnlinkOff` / `engUnlinkSeen` / `guardHits` / `delCalls` / `delHits` / `autoUnlinkStomped` / `autoUnlinkWasOn`。保留：`extPrompt` / `extOK` / `extCancel` / `extNoPath` / `qHook` / `qSeen` / `qExtract` / `qPrompt` / `qOK` / `qCancel` / `qNoVC` / `qGrace` / `qBatchDrop` / `clsFBC` / `clsGrid` / `clsExt` / `startUnconfirmed` / `engStart` / `engMain` / `engGrid` / `ver`。

用户反馈（原话）：「还有像压缩文件，ipa文件等，我点击时，他就会自动解压，我不需要，因为一般它解压了就把我原文件删了。给我个是否解压的提示即可，而且解压了也不要删除我的原文件」。

**解压入口（五个，全部经反汇编实证；类型编码来自 `__objc_methtype` 直读，不是猜的）**：

| 入口 | 类型编码 | 场景 |
|---|---|---|
| `-[FBC handleArchiveAction:]` | `v24@0:8@16` | v1.6.17 曾以为是「点文件总入口」，**v1.6.18 取证推翻**：它只被更多菜单构造器引用，点文件行不经过它（仍保留钩，无害且兜更多菜单形态） |
| `-[FilesGridViewController collectionView:didSelectItemAtIndexPath:]` | `v24@0:8@16@24` | **点压缩包文件行的真正分发者**（v1.6.18 补；Blinker 分类提供，网格/列表两种展示统一走它） |
| `-[FBC handleExtractHereAction:]` | `v24@0:8@16` | 更多菜单「解压到当前目录」 |
| `-[FBC handleExtractToAction:]` | `v24@0:8@16` | 更多菜单「解压到…」（先选目录） |
| `-[FBC handleExtractionAction:toDir:]` | `v32@0:8@16@24` | 真正干活的工人方法 |
| `-[FSC fileExtractToAction:]` | `v24@0:8@16` | 目录选择器选完后的动作 |

上述 UI 层入口最终都汇入 `BNArchive.framework` 的解压操作（`MZAsyncExtractionOperation`）——v1.6.18 起引擎层才是删原文件的根因落点，见下。

> **v1.6.19 口径更正**：上面这张表是**本地分析 IPA** 的静态取证结果，用来定位「若设备 build 与我们分析的样本一致，点选会怎么走」。三轮真机自证已经证明**用户设备上的 Blinker 主程序 build 与它不一致**（所有 `_TtC7Blinker*` 类钩计数恒 0）。所以 v1.6.19 起这张表只作为历史取证保留，**弹窗不再依赖其中任何一行**：唯一必经路径是系统层 `-[NSOperationQueue addOperation:]`（下表 clsFBC / clsGrid / clsExt 三个字段就是用来一次性判定「设备 build 与分析样本是否一致」的）。Blinker 类钩全部保留（无害，且提供类名命中自证），但不再是弹窗的必经路径。

`Blinker3` 是 ObjC 分类，方法运行期并入 `_TtC7Blinker22FilesBrowserController` 类表；FSC = `FilesPathSelectionCordinator`。

**v1.6.18 的真机教训（比 v1.6.17 更深一层）**：v1.6.17 集齐五个入口、本地闸门全绿、CI 全绿，用户装机后实测**「没有弹窗，而且照样解压后删除文件」**，`/oka-xfer` 自证 `extPrompt:0 / extNoPath:0 / keepHits:0`——三条 UI 钩一次都没触发。取证（从 Mach-O 的 selref 引用图得来，不是推测）：

- **点选分发者根本不是 FilesBrowserController**。宿主的文件浏览有网格 / 列表两种展示，点选统一走 `-[FilesGridViewController collectionView:didSelectItemAtIndexPath:]`（`_TtC7Blinker23FilesGridViewController` 的 Blinker 分类提供），FBC 自身**没有任何 didSelect 方法**。v1.6.17 补的 `handleArchiveAction:` 只被**更多菜单构造器**引用，点文件行根本不经过它。→ v1.6.18 增加网格点选钩，并按 cell 的 `fileName` 扩展名判定——是压缩包才弹窗，非压缩包 / 拿不到名字原样放行（点图片视频绝不能被打扰）。
- **删原文件的根因在解压引擎，不在 NSFileManager**。App 内嵌 `BNArchive.framework`，所有解压入口最终都建 `_TtC9BNArchive26MZAsyncExtractionOperation`（NSOperation 子类）跑解压；**解压成功那一刻引擎按实例 ivar `unlinkOnSuccess` 直接删原文件**——那是 Swift 侧 `NSUserDefaults` 扩展（ObjC 无 setter，只能按运行期偏移写）。删除发生在 keep-set 假设的通道之外，所以 v1.6.16/v1.6.17 的拦删除设计整层落空。→ v1.6.18 挂了引擎 `MZAsyncOperation` 的 `start` 与提取操作的 `main`，**只置开关、不拦流程**（拦住会让 NSOperation 永停 ready、队列挂死，症状比删原文件更糟）：把 `unlinkOnSuccess` 按 `ivar_getOffset` 置 NO。
- **守删启发式兜底**：keep-set 拿不到路径的删除（网格点选那条路），由 `OkaGuardShouldBlock` 判定——确认过解压后 180s 内 + 删除目标是压缩包扩展名 + 非用户显式删除（bypass 30s 有效）→ 四个删除通道假装删除成功。用户自己显式删除不受影响。

**v1.6.19 的真机教训（第三层：连"改到根因上"都不够——样本本身不对）**：v1.6.18 装机后用户实测**「还是一样，不弹是否解压」**，`/oka-xfer` 给出决定性数据：`ver:"v1.6.18"`（新版确实装了）、`engStart:2 / engMain:2`（BNArchive 解压 operation 真的跑了两次）、`engUnlinkOff:0`、`engGrid:0`、`extPrompt:0`、`extOK:0`、`keepHits:0`、`guardHits:0`。把这三组事实摆在一起，结论只有一条：

- **系统类 / 独立框架的钩活着，Blinker 主程序的钩全挂空**。`AVAudioSession`（系统类，`audBlk:1` 证明在跑）与 `BNArchive`（独立 framework，`engStart/engMain` 证明在跑）都是正常命中；而所有 `_TtC7Blinker*` 上的 UI 钩（`engGrid`）**一次都没被调用**。这说明**用户设备上的 Blinker 主程序 build 与我本地分析的 IPA 不是同一个**——按 mangled 类名挂的钩，类找不到就是彻底静默，连报错都没有。三轮复测（v1.6.16 / v1.6.17 / v1.6.18）一直是这个形态，不是偶发。
- **`engUnlinkOff:0` 是自证 bug，不是功能失败**。v1.6.18 写的是 `if (*raw) { *raw = 0; count++; }`——只在原值是 YES 时才计数。`unlinkOnSuccess` 默认就是 NO，所以这个计数**永远 0**，把「置成功了」和「压根没找到 ivar」混成同一个读数。v1.6.19 改为**无条件写 0**，另加 `engUnlinkSeen` 单独计「找到 ivar 几次」——一次分清这两种情况。
- **对策：挂系统 Foundation 类，不再赌宿主类名**。`BNArchive.framework` 的 `__objc_selrefs` 里有 `addOperation:`，且有 `NSOperationQueue` / `MZOperationQueueManager.action: NSOperationQueue?` / `operations` / `operationCount` / `setMaxConcurrentOperationCount:` 等符号——解压 operation 必经 `-[NSOperationQueue addOperation:]`。这个类名**恒定**，且 operation 尚未入队时**不调原实现**就是真「什么都不做」（不会像拦 `start` / `main` 那样让 NSOperation 永停 ready、队列挂死）。取消即丢弃、原文件原地不动；确认才批量入队。
- **`startUnconfirmed` 是留给下一轮的旁路探针**：若 `addOperation:` 钩从未命中却仍进了 `start`（`gQAddSeen == 0` 时 `gQStartUnconfirmed++`），说明该 build 直接 `[op start]` 绕过队列——下一轮装机一次定位，不必再猜。

**这一轮的元教训**：v1.6.16 修"入口清单漏了真实入口"、v1.6.17 修"点选分发者搞错了类"、v1.6.18 修"删原文件的根因在另一个 framework 的 ivar 里"——三次都改到了"我认为的根因"上。v1.6.19 才承认第四种可能：**我分析的样本和用户装的不是同一个 build**。前三次的静态取证没有错，但它们描述的是我手上那份 IPA。这类失效没法靠"再读一遍反汇编"发现，只能靠**自证字段**（类名命中计数）来暴露——所以在按 mangled 类名挂钩注定不可靠的前提下，选择**不依赖宿主类名**的系统类挂点，才是能收敛的做法。

**v1.6.20 的真机数据（en1.6.19 之后，第三轮）**：这次拿到了好消息和坏消息各一半。

- **好消息：弹窗真的成了**。`qHook:1 / qSeen:70 / qExtract:3 / qPrompt:1 / qOK:1` —— 系统层 `NSOperationQueue` 方案完全生效（70 次入队里认出 3 次解压、弹了 1 次、用户点了解压）。上一轮"挂 Blinker 类名"方向彻底放弃是对的。
- **坏消息一：ipa 解压完原文件还是被删**。`keepLive:0 / keepHits:0 / guardHits:0`，而 `engUnlinkSeen:6 / engUnlinkOff:0` 说明 `unlinkOnSuccess` **六次都成功写成了 NO、且原来就是 NO** —— 所以删文件的**不是**那个开关，是别的路。
- **坏消息二：声音反了**。别人的音乐不被打断了（达成），但**在 App 里放音乐也没声** —— 因为我用 `return YES` 假装成功，session 从来没真正激活过。
- **坏消息三：zip 不弹窗，ipa 弹**。两者都走 `handleArchiveAction:`，差别在于「同批宽限」判据只看时间不看文件：你点完 ipa 解压后 120s 内点 zip，被当成同一批直接放行。

四个修正（见上各节）：**音频改「真激活 + Ambient」**、**压 App 自己的 `Compressing.Setting.AutoUnlink` 开关**（比拦删除更靠前）、**守删窗口独立成 `gOkaDeletionGuardUntil`**（不再与同批宽限混用）、**补 `removefile`/`removefileat` 通道 + 全通道 `delCalls` 计数**。

**这里最重要的方法论教训**：`keepHits:0 / guardHits:0` 我第一眼读成"删除通道没走到"，据此判断"有第五个通道"。**这个推论是错的** —— 那两个计数只在**拦下时**自增，通道被调用而没拦住时同样是 0。也就是说，我拿"命中计数"去证明"是否被调用"，本身就是观测设计错误。新增 `delCalls`（调用级）才把这件事变成可判定的。与 memory 里「监控器要自报健康度」同源：**只报"命中"不报"经过"，等于没有观测**。

**原文件身份 = 两个 ivar 互补快照**（FBC 的 ivars 表共 66 项，两个都在）：

- `currentFileWithMoreAction`（offset 24）：更多菜单打开时的快照，由 `beginToShowMoreViewOptionsAction` 钩无条件读档；
- **`prominentFile`（offset 16）：点文件行时 App 自己写的当前文件**，由 `handleArchiveAction:` 及各解压钩命中时当场补读（`OkaSnapshotProminentFile`）。

**v1.6.16 的真机教训（v1.6.17 修复的原因）**：v1.6.16 只快照了第一个 ivar、只 hook 了后四个入口。用户实测「点 ipa / zip 直接解压、原文件被删、没有任何提示」——根因是**点文件行走的是 `handleArchiveAction:`，这条路根本不经过更多菜单**：既没弹窗（钩子没挂它），keep-set 也是空的（`currentFileWithMoreAction` 从不更新），删除三通道无路径可拦。两个判据盲点各有归属：hook 清单漏了一个真实入口（闸门 X1 已从「四入口」扩到「五入口」），快照源漏了一个 ivar（新增闸门 X9 `extProminent` 钉 `OkaSnapshotProminentFile` 必须读 `prominentFile`）。快照值统一经 `OkaPathFromFileObject` 归一（支持 NSString / NSURL / path 选择器；iOS 15 class_ro 布局：ivars 字段在偏移 48、带 3 位 tag）。

**确认弹窗**：五个入口命中后先弹 `UIAlertController`（标题 = 文件名，消息 = 「解压后保留原文件」），两个动作：**解压** / **取消**。取消即什么都不做，原文件原地不动。

**确认弹窗的第二条路（v1.6.19，系统层，也是现在的主路）**：上面五个入口依赖宿主类名，v1.6.18 实测证明设备 build 上全部挂空。v1.6.19 改挂 `-[NSOperationQueue addOperation:]`：

- **判定目标**：`[op isKindOfClass:MZAsyncExtractionOperation]` 才拦，其余一律原样放行（漏判会让 App 里所有异步 operation 全废，比原始 bug 更糟）。
- **取消**：**不调原实现**，operation 从未入队 → 解压不发生、原文件原地不动。这是「点取消 = 真什么都不做」的唯一可靠实现。
- **确认**：遍历 `gQPendingOps` 批量入队（同一次点击可能建多个 operation），并把能猜到的原文件路径塞进 keep-set。
- **不重复弹窗**：`gQPromptShowing` 门控保证同一批只弹一次；确认后 `kOkaExtConfirmGrace` 宽限内的后续 operation 直接放行；取消后 `kOkaQBatchWindow`（2s）内的同批 operation 一并丢弃，不会连环弹。
- **弹不出来怎么办**：取不到顶层 VC 时 `qNoVC++` 并**如实放行**（`OkaQDecide(YES)`）——绝不静默吞掉用户要的解压。

**原文件保住（三层防线）**：

1. **引擎层（v1.6.18，根因落点）**：钩 `MZAsyncOperation` 的 `start` 与提取操作的 `main`，把实例 ivar `unlinkOnSuccess` 按 `ivar_getOffset` 置 NO——解压成功后引擎就不再执行「删原文件」那一步。这是删原文件的真正根因开关；只置开关不拦流程，解压本身照跑。
2. **keep-set**：确认解压时把原文件路径放进 `gOkaKeep`（`NSMutableDictionary` path→expireAt，TTL 300s，命中续期）。App 删原文件的代码路径无论走哪条，删除三通道都会被 keep-set 拦下并**假装删除成功**（返回 YES / 0），解压流程不会因为「删不掉」而报错或回滚：
   - `-[NSFileManager removeItemAtPath:error:]` 与 `removeItemAtURL:error:`（Swift `FileManager` 的桥接落点）；
   - libc `unlink` / `unlinkat`（`dlsym` + `MSHookFunction` 兜底）。
3. **守删启发式（v1.6.18）**：keep-set 拿不到路径的删除（网格点选那条路根本没进更多菜单，快照是空的），由 `OkaGuardShouldBlock` 兜底——确认过解压后 180s 内 + 删除目标是压缩包扩展名（ipa/zip/rar/7z/tar/gz…）+ 不是用户显式删除（bypass 30s 有效）→ 四个删除通道假装删除成功。防的是「顺手删另一个刚解压完的包」这类误伤：用户显式删除不受影响（删前先撤 keep + bypass）。
4. **宽限续期**：解压走「选择目标目录」弹窗时链路可能超过 300s，宽限放行（120s 内再次交互）会再续一次 keep，不会漏保。

用户**显式**删除（`-[Blinker3 handleDeleteAction:]` / FSC `fileDeleteAction:`）先 `OkaKeepRemove` 撤 keep 再走原版，并记 30s bypass——插件不拦用户自己要删的文件，也不让启发式把它误拦。

**为什么拦「删除通道」而不是业务方法，以及 v1.6.18 为什么又能碰 `unlinkOnSuccess`**：App 的解压与删除走 Swift，其中删原文件那一步由解压引擎按 `NSUserDefaults` extension（ObjC 无 setter）读 `unlinkOnSuccess` 执行——既不能 hook 那个 Swift 方法，也不能拦它读的 defaults。v1.6.18 的做法是**运行期按 `class_getInstanceVariable` + `ivar_getOffset` 定位引擎实例上的这个 ivar 并写 NO**（不硬编码偏移，换编译选项也不静默失效）。这带来一个**如实局限**：keep 期内（300s）对 keep-set 内路径的任何删除都会被拦，包括别的流程（例如「移动到别处后清理源」）；启发式窗口（180s）内对压缩包扩展名的删除也会被拦——这正是保留原文件的目的。TTL / 窗口到点后自动恢复正常删除语义。另有 120s 宽限：解压过程中用户没有再次交互时，宽限内到达的删除放行（否则解压自己的中间文件也会被拦死）。

**开关**：`ArchivePrompt`（默认 YES）关掉后**所有**确认入口直接走原版（恢复「点开就解压」的旧行为）——包括 v1.6.19 的系统层队列钩（`my_qAddOperation` 首行就判这个开关，关着时直接原样放行）、网格点选钩（注册时被 gate 住，关着时不挂载）与五个 UI 入口；`KeepArchive`（默认 YES）关掉后不再置引擎开关、不再拦删除通道（恢复「解压即删原文件」）。

**自证字段**（`GET /oka-xfer`）：`extPrompt`（确认框弹了几次）/ `extOK` / `extCancel` / `extNoPath`（拿到入口但读不到原文件路径的次数，此时如实放行）/ `keepHits`（keep-set 拦下删除几次）/ `keepLive`（当前 keep-set 内条目数）/ `extOn` / `keepOn`。判据：解压后原文件没保住 → `keepHits` 没随解压增长；点开还是自动解压 → `extPrompt` 恒 0 = 钩子没生效。

**v1.6.18 新增的六组自证字段**（装机后先核对这些，再谈功能好坏）：

| 字段 | 含义 | 判据 |
|---|---|---|
| `ver` | 当前构建号（`OKA_BUILD_TAG`） | **先看它**：不是 `v1.6.20` = 装的是旧版，后面全部字段都不用看 |
| `engStart` | 引擎 `start` 钩被调次数 | 点过压缩包仍 0 = 框架名 / 类名对不上（App 换版了） |
| `engMain` | 提取操作 `main` 钩被调次数 | 与 `engStart` 同步增长 = 引擎钩活着 |
| `engUnlinkOff` | `unlinkOnSuccess` **原本是 YES 被改掉**的次数 | v1.6.19 起这是「真的救过一次」的读数；恒 0 不代表失败，要看 `engUnlinkSeen` |
| `engGrid` | 网格点选钩被调次数 | 点压缩包它是 0 = 点选不走这条路（展示样式变了） |
| `guardHits` | 守删启发式拦下删除几次 | 解压后原文件还在但它为 0（且 `keepHits` 也是 0）= 两层都没接住，把这组值记下来反馈 |

**v1.6.19 新增的十三组自证字段**（这一版弹窗走系统层，判读顺序就是从 `qHook` 到 `qCancel` 一路往下）：

| 字段 | 含义 | 判据（装机后逐条看） |
|---|---|---|
| `qHook` | `-[NSOperationQueue addOperation:]` 钩注册成功（原实现指针非空） | **0 = 钩根本没挂上**（被别的插件抢先 / 系统类取不到），后面全部无意义 |
| `qSeen` | `addOperation:` 被调用总次数 | 恒 0 而 `engStart` 在涨 = 该 build 直接 `[op start]`，绕过队列（见 `startUnconfirmed`） |
| `qExtract` | 认出的目标是解压 operation 的次数 | 0 而 `qSeen` 在涨 = 类名对不上，operation 认不出来 |
| `qPrompt` | 确认框弹了几次 | **点压缩包它是 0 = 没弹窗**，问题在 `qExtract` 或 VC 取不到（看 `qNoVC`） |
| `qOK` | 点了「解压」几次 | 应随确认增长；不涨 = 确认分支没接上 |
| `qCancel` | 点了「取消」几次 | 应随取消增长；涨了但照样解压 = 取消分支又调了原实现（v1.6.19 闸门 S6 钉这个） |
| `qNoVC` | 拿不到顶层 VC、兜底放行几次 | >0 表示弹窗弹不出来（此时**如实放行**，不静默吞掉用户要的解压） |
| `qGrace` | 确认宽限内直接放行几次 | 正常会涨（同批 operation 不重复弹窗）；远大于 `qOK` = 宽限太长 |
| `clsFBC` | `NSClassFromString(FBC mangled)` 命中 | **一次判定设备 build 与我分析的样本是否一致**：`clsFBC/clsGrid` 为 0 而 `clsExt` 为 1 = 主程序不同版本，正是 v1.6.19 的成因 |
| `clsGrid` | `FilesGridViewController` mangled 名命中 | 同上；0 = 设备上没有这个类（点选钩注定挂空） |
| `clsExt` | `MZAsyncExtractionOperation` mangled 名命中 | 1 = 解压框架与我分析的一致（系统层方案的前提） |
| `engUnlinkSeen` | 找到 `unlinkOnSuccess` ivar 的次数 | **>0 而 `engUnlinkOff` 为 0 = 开关本来就是 NO**（正常）；两者都 0 = ivar 名/框架变了，写不到 |
| `startUnconfirmed` | `start` 触发时 `addOperation:` 钩从未命中 | >0 = 该 build 绕过队列直接 start —— 下一版改挂 `start` 前缀即可一次定位 |

> **v1.6.23 修 v1.6.21 漏掉的同一处 bug**：v1.6.21 只给 UI 五钩加了「同一文件」判定，**系统层 `my_qAddOperation` 这条路漏了** —— 它的宽限判据仍只看时间，结果是「只要解压过一次就不再弹」。现在两处判据一致：时间窗内 **且同一文件**才宽限放行；拿不到 operation 路径时**不**放行（放行就等于一次之后永不弹）。

**判读顺序（照这个走，不要跳）**：`ver` → `qHook` → `qSeen` → `qExtract` → `qPrompt` → `qOK/qCancel`；分不清「设备 build 是否和我分析的一致」时看 `clsFBC/clsGrid/clsExt`。

**v1.6.20 新增的三组自证字段**（专治「原文件还是被删」这种看不见的问题）：

| 字段 | 含义 | 判据 |
|---|---|---|
| `delCalls` | 五个删除通道（NSFileManager 两个 remove + unlink/unlinkat + removefile/removefileat）被调用的**总次数**，含没拦住的 | **这是本次最关键的字段**：`delCalls>0` 而 `delHits` 为 0 = 通道走到了但判据没命中（路径不在 keep-set / 扩展名不在集合 / 窗口已过）；`delCalls=0` = 删除**根本没经过这五个通道**，还有第六通道，把值反馈回来我继续挖 |
| `delHits` | 上述通道被**拦下**的次数 | 与 `delCalls` 的差值就是漏掉的量。旧版只有 `keepHits`/`guardHits`，两者只在「拦下时」自增 —— 0 不代表没调用，这正是 v1.6.19 排错时被误导的地方 |
| `autoUnlinkStomped` | App 自己的「解压后删原件」开关（`Compressing.Setting.AutoUnlink`）是否**执行过压制** | v1.6.21 起「走到即 true」。v1.6.20 只在原值为 YES 时置 true，把「本来就 NO」和「压根没压到」混成一个读数 |
| `autoUnlinkWasOn` | 压制**之前**那个开关是否真的开着 | `true` = 真救了一次（原本会删）。两个都看才能分清「压了但没救到」与「压不到」 |
| `qBatchDrop` | 同批收尾被丢弃的次数 | 预期行为（用户取消后同一文件的后续 operation）。`qExtract - qPrompt` 的差值应该 ≈ 它 + `qGrace`；对不上 = 还有别的静默路径 |

**为什么 v1.6.19 会误判**：`keepHits:0 / guardHits:0` 看起来像「删除通道没走到」，但这两计数只在**拦下时**自增；通道被调用而没拦住时同样是 0。所以要判「哪条路删的」，必须先有 `delCalls` 这种**调用级**计数。这条教训与「监控器要自报健康度」同源：**只报"命中"不报"经过"，等于没有观测**。

v1.6.17 装机复测的完整症状就是这套字段诊断出来的：`extPrompt/extNoPath/keepHits` 全 0（UI 钩没被触发）而 `audBlk:1`（tweak 明明活着）——钩子没挂错，是**路就走错了**。

### 功能 3 —— 电脑网页端增强（v1.1.1 定型，v1.1.2 ~ v1.2.0 持续增强）

**约束**：不能改 App 包内 `GCDWebUploader.bundle/Contents/Resources/` 的任何文件，那会破坏代码签名。所以采用「构建期把前端资源编进 dylib + 运行时注入 HTML」。

**注入点是从二进制确认的，不是猜的**：

```
0x1D1E4  dictionaryWithObjects:forKeys:count:  (w4 = 6)
0x26D40  6 个 key：device / title / header / prologue / epilogue / footer
0x1D210  ldr x1, #0x2fbc8   ; SEL "responseWithHTMLTemplate:variables:"
         mov x2, x26        ; template path
         mov x3, x27        ; variables 字典
         bl  objc_msgSend
```

`index.html` 第 92 行有 `%epilogue%`，正好在文件列表面板之后、footer 之前。插件 hook `+[GCDWebServerDataResponse(Extensions) responseWithHTMLTemplate:variables:]`（同时 hook 内部的 `-initWithHTMLTemplate:variables:` 兜底），把 `variables[@"epilogue"]` 追加一段 `<style>` + `<script>` + DOM。只有带 `epilogue` key 或模板是 `index.html` 的响应会被改，App 其它 HTML 响应不受影响；双 hook 同时命中时用 `OKA-WIFI-INJECTED` 标记保证只注入一次。

**服务端接口的实测结论**（`xhub/work/webapi-dis.py`，capstone 反汇编 `GCDWebServer`）：

| 接口 | 参数 | 行为 |
|---|---|---|
| `GET list?path=` | 目录（`/` 结尾） | JSON 数组；目录项 `path` 以 `/` 结尾，文件项不带；服务端已按 `localizedStandardCompare:` 排序，但**不区分目录/文件**，所以会穿插 |
| `GET download?path=` | 文件路径 | `GCDWebServerFileResponse ... isAttachment:YES`；**`path` 指向目录时直接 `400 Bad Request`（`"%@" is a directory`）** |
| `POST upload` | `path` = **已存在的目标目录** + multipart `files[]` | 目标路径过 `_uniquePathForPath`：同名文件自动改成 `name (1).ext`，**不覆盖** |
| `POST create` | `path` = 新目录完整路径（不带尾斜杠） | `withIntermediateDirectories:NO` → 父目录必须已存在、目标不能已存在，不递归 |
| `POST move` | `oldPath` / `newPath`（完整目标路径） | `newAbsolutePath` 同样过 `_uniquePathForPath`：目标已存在时自动改名，不覆盖也不报错 |
| `POST delete` | `path` | 原页面逻辑，不改 |

**原版只有以上 6 个接口**（另有用 `GCDWebUploader.m` 源码交叉核对）：没有「把文件内容 inline 读出来」、
`Content-Disposition: inline` 预览、覆盖写回、服务端打包 ZIP 之类的隐藏接口。

> **v1.1.8 补了第 7 个**：插件在 `-[GCDWebUploader initWithUploadDirectory:]` 之后注册
> `GET /oka-raw?path=`，用 `responseWithFile:isAttachment:NO` 返回同一份文件。
> **注意 `isAttachment:NO` 的实际效果是「不发 `Content-Disposition` 头」，不是发 `inline`** ——
> 这一点在 v1.1.9 用二进制与上游源码双重核对过：`GCDWebServer.framework` 里 `inline` 出现
> **0 次**，`Content-Disposition` 只出现 1 次且值为 `attachment; filename="%@"; filename*=UTF-8''%@`；
> 上游 `GCDWebServerFileResponse.m` 是 `if (attachment) { ... forAdditionalHeader:@"Content-Disposition" }`，
> NO 时整段跳过。行为上正是我们要的：没有这个头，IDM 不当下载任务接管，Chrome 也不走
> 「不安全下载」判定（它就是一次普通 XHR 响应）。v1.1.8 的注释曾把这里写成 `inline`，已更正。
> 它不是原版接口，是插件自己加的；只服务本插件前端，
> `/download` 的语义与行为完全不变。见下面 v1.1.8 一节。
>
> **v1.1.9 补了第 8 个**：`GET /oka-stat?path=<dir>`，返回该目录下所有条目的最后修改时间，
> 形如 `{"sub/a.txt": 1762..., "sub/": 1762...}`（键与原版 `list` 的 `path` 字段逐字节一致，
> 目录补尾斜杠；值为 unix 秒）。列表的时间列就靠它。它也是**只读**，与 `/oka-raw`
> 共用同一份路径围栏（`OkaResolveInRoot`），围栏逻辑只有一份实现。
> **为什么不直接给 `list` 加字段**：那个 JSON 结构是原版页面的契约，改它属于变更原版接口语义；
> 新开一个只读接口，出问题不注册即可，原版行为一字不动。
>
> 覆盖写回、服务端打包 ZIP 仍然没有 —— 目录 ZIP 依旧在浏览器端拼。
> 因此「网页里编辑文件再保存回手机」仍不可行。
>
> **v1.2.0 没有新增第 9 个接口**，「复制下载链接」分享的就是原版 `GET /download?path=`。
> 这是刻意的：分享的用途是让对方**存盘**，而 `download` 的 `isAttachment:YES` 正是
> 「浏览器右键另存 / IDM / 迅雷 / aria2 才会接管」的那个头；换成 `/oka-raw`（不发该头）
> 对方浏览器会内联打开而不是下载。所以分享复用原版契约，只有页面内部取字节才走 `/oka-raw`。
> 好处是插件侧零服务端改动，别人拿到这条链接也不需要装插件。

路径都经 `_GCDWebServerNormalizePath` 规范化。因为 `create` **不递归**，文件夹上传必须把目录按深度升序**逐级创建**，再逐个上传文件到对应子目录；重复拖入同名文件夹时，`create` 会失败，此时用 `list` 反查同名目录是否真的已存在，存在就当"目录已就绪"继续走，不吞掉真实失败。

#### v1.1.8：下载被拦 / PDF 预览失败 / 目录下载弹 IDM 多窗口

| 反馈 | 根因 | 改法 |
|---|---|---|
| 点下载按钮要反应半天，还报「已阻止不安全的下载」，得手动点保留 | `downloadItem()` 用 `window.location = 'download?path=...'` 做**顶层导航下载**。`/download` 的响应是 `responseWithFile:isAttachment:YES`，在 `http://172.20.10.1:8080` 这种**明文局域网源**上会被 Chrome 安全下载策略拦下（要求用户确认「保留」）；而且 Chrome 要先把响应读完才能判定类型，所以小文件也要等，大文件更慢 | 改为「XHR 取字节 → `Blob` → `<a download>` 点击」。`blob:` 是页面自身产生的数据，不经过「不安全下载」判定；进度由本页掌控。超过 `DOWNLOAD_BLOB_MAX`（512 MB）或取字节失败时，才退回导航式下载并明确提示如何在地址栏放行 |
| PDF 点预览报「未能加载 PDF 文档」，但 IDM 弹了下载窗 | 两层原因叠加：① 预览用 XHR 打 `/download`，响应带 `attachment`，**IDM 的浏览器集成会抢走它**，页面拿到的字节不完整；② 容器是 `<iframe src="blob:...">`，Chromium 内嵌 PDF 依赖内置阅读器插件，被禁用 / 被扩展接管时就报这句 | 字节改走 `/oka-raw`（不带 `Content-Disposition`，IDM 不再视为下载任务）；容器换成 `<embed type="application/pdf">`，并显式给 `width` / `height`（`<embed>` 是 replaced element，只靠 CSS 会出现 0 高度空白）；挂 `error` 监听，失败时换成说明 + 「在新标签页打开」按钮，不留空白 |
| 点下载文件夹，IDM 弹出很多个窗口，每个文件一个 | 目录 ZIP 是**逐文件**发 XHR 取字节。每个 `/download` 响应都带 `Content-Disposition: attachment`，IDM 把每一条都当成一次独立下载任务接管 → N 个文件弹 N 个窗 | 逐文件取字节改走 `/oka-raw`（不带 `Content-Disposition`），IDM 不再接管；一个目录只产生一次 Blob 落盘 |

**为什么会这样**：`GCDWebUploader.m` 的 `downloadFile:` 结尾是

```objc
return [GCDWebServerFileResponse responseWithFile:absolutePath isAttachment:YES];
```

`isAttachment:YES` 会让 GCDWebServer 输出 `Content-Disposition: attachment; filename="..."`。
这一个响应头同时触发了 Chrome 的下载安全策略与 IDM 的浏览器集成，三个问题都是它的下游症状。

**服务端为什么新增接口而不是改 `/download`**：`/download` 是原版页面「点文件名下载」在用的接口，
也可能是别的客户端 / 脚本依赖的语义；把它改成 `inline` 属于破坏性变更（Safari / 手机浏览器上 PDF
会直接打开而不是存盘）。新开一个 `/oka-raw` 只服务本插件的前端，原路径行为一字不动。

`/oka-raw` 的路径围栏用「等于根目录 **或** 以 `根 + '/'` 开头」判断，不用 `hasPrefix:root` 裸判 ——
根是 `/a/b` 时 `/a/bc` 也满足裸 `hasPrefix`，越界读就成立了。归一走
`stringByStandardizingPath`（**注意**：`standardizingPath` 是 Swift 属性名，ObjC 里没有这个 selector）。

**前端如何兼容旧包**：`/oka-raw` 不存在时服务端返回 404，前端会先用 `/download` 重试一次来区分
「接口缺失」与「文件真的不存在」——只有 `/download` 能拿到时才把 `rawUsable` 钉成 `false` 永久降级。
一见 404 就降级的写法有隐性 bug：用户点一个已删除的文件，会让之后所有预览都退化成慢路径。

#### v1.1.7：点目录进入 / 点文件预览 / 目录 ZIP 保留顶层文件夹 / 按类型换图标

| 反馈 | 根因 | 改法 |
|---|---|---|
| 点击文件夹所在行应该能进入文件夹，现在都进不去了 | v1.1.6 为取消「点行即下载」把**整个行级 click handler** 删掉，目录进入也一起没了 | 恢复 `$(document).on('click', '#listing tr.row-file', onRowAction)`：目录行调原版 `window._reload(d.path)`，文件行调 `openPreview(d)`。左侧热区在捕获阶段 `stopPropagation`，各按钮在自己 handler 里阻止冒泡，都不受影响；原版 `.button-delete` 没有 `stopPropagation`，所以 `onRowAction` 里显式排除 `button / a / input / select / textarea / .btn / .oka-rename-input` |
| 下载文件夹得到的是文件夹里的各个文件，没有那个文件夹 | v1.1.6 的 ZIP 只有 `Docs/notes.txt` 这类**带前缀的文件条目**，没有显式写入 `Docs/` 这条 0 字节目录条目；部分解压工具不创建隐式目录 | `downloadDirectoryAsZip()` 把 `acc.dirs` 初始化为 `[rootRel]`，ZIP 第一条就是顶层文件夹。完成汇总里的子目录数用 `acc.dirs.length - 1`，不把顶层算进去 |
| 能否点文件所在行直接打开 txt / pdf / mp4，起码预览一下 | 服务端 `download` 是 `isAttachment:YES`，直接在标签页打开只会下载；但**前端可以把字节取回页面内存**再渲染 | 原生 XHR 读 `download?path=` → `Uint8Array` → `Blob` → `URL.createObjectURL`：文本走 `<pre>`、图片/视频/音频走 `<img>/<video>/<audio>`；按**扩展名优先**判类型（服务端对 `.log` 常给 `application/octet-stream`），MIME 兜底。弹窗默认隐藏、关闭时清空 body + revoke Blob URL；超过 200 MB 或扩展名不认识就只给「下载原文件」，不把大文件读进内存。**（v1.1.8 已把取字节路径换成 `/oka-raw`、PDF 容器换成 `<embed>`，见上一节）** |

**v1.1.8 起预览的字节来源改为 `GET /oka-raw`**（v1.1.7 用的是 `GET download`）：
两者返回同一份文件，但 `/download` 带 `Content-Disposition: attachment`，会被 IDM 的浏览器集成抢走，
导致预览字节不完整（PDF 尤甚）。`/oka-raw` 不发送 `Content-Disposition`，不会被当成下载任务。
前端仍用原生 `XMLHttpRequest`，与被包装过的 `$.ajax` 完全隔离，不会触发排序或清空选中。
PDF 容器在 v1.1.8 从 `<iframe>` 换成 `<embed type="application/pdf">`。
左侧热区、每行下载按钮、上传 / 移动 / 重命名 / 排序 / 折叠面板全部保持原样。

**类型判定顺序**（`previewKind(ext, mime)`）：扩展名优先，服务端 `Content-Type` 兜底。
先看扩展名是因为 GCDWebServer 对 `.log` / `.bin` 这类常用 `application/octet-stream`，
只看 MIME 会把文本误判成「不支持」。反过来，扩展名不认识时靠 MIME 兜底 ——
判定发生在 `xhr.readyState === 2`（响应头已到、正文未读）这一刻：能判出类型就继续读，
判不出就立刻 `abort`，不会为了显示一句「不支持」把几百 MB 二进制读进内存。
`Content-Length` 大于 200 MB 同样在响应头阶段就拦掉。

#### v1.1.7：图标列按文件类型换字形

| 现象 | 根因 | 改法 |
|---|---|---|
| 文件图标是个下载箭头，不合适，能不能按类型换 | 原版 `template-listing` 对**所有**文件都用 `glyphicon-download-alt`，只对目录用 `glyphicon-folder-open`。满屏都是下载箭头，且 v1.1.6 新增的**每行下载按钮**也是同一个字形，两者在视觉上撞车 | `decorateRows()` 里按扩展名换字形（`applyRowIcon` / `iconKind` / `ICON_CLASS`）：图片 `picture`、视频 `film`、音频 `music`、压缩包 `compressed`、文档 `book`、文本与未知 `file`。目录保持原版 `folder-open`（CSS 已给琥珀黄） |

只用 Bootstrap 3 自带字形（Abel 字体里逐个确认存在，见 `bootstrap.css` 的 `glyphicon-*:before`），
**不引外部图标库、不新增任何网络请求**。扩展名比较统一转小写，`x.HEIC` 与 `x.heic` 同类；
表里查不到的扩展名、以及完全没有扩展名的文件一律退回 `glyphicon-file`，不会出现空白方块。
图标列配色改用 `.column-icon` 作用域圈死（图片绿 / 视频紫 / 音频橙 / 压缩包褐 / 文档红），
并把原先那条 `.glyphicon-download-alt` 通配染色规则删掉 —— 否则它会把真正的下载按钮一起染色。

#### 交付前自检修正（同一版本内）

按「全项目自检」要求复查后修掉的问题，均已补进静态闸门与反向注入用例：

| 问题 | 影响 | 修正 |
|---|---|---|
| 目录 ZIP 部分失败时，成功文件数写成 `entries.length - acc.dirs.length - failures.length` | `entries` 已包含目录条目与成功文件，这样算会得到「成功数 − 失败数」，报出的成功数偏小甚至为负 | 改为 `acc.files.length - failures.length` |
| `openPreview()` 先用 `previewKind(ext, '')` 判 `kind === 'other'` 就返回 | `previewKind` 的 MIME 兜底成了死代码：未知扩展名但服务端返回 `text/*` / `image/*` 的文件永远无法预览 | 删掉提前返回，类型判定统一移到 `fetchPreview()` 的响应头阶段，判不出才 abort 并回报 `code='unsupported'` |
| `dirAlreadyExists()` 与移动弹窗目录浏览用 `$.ajax` 发 `list` | 走的是被包装的 `$.ajax`，每次都会触发 `resetSelectionOnReload()`：在移动弹窗里点一下目标目录，刚勾好的多选项就被清空 | 新增原生 XHR 的 `listDir()`，插件内部 list 一律走它 |
| `doMove()` 用 `withSlash($('#move-input').val())` | `withSlash('')` 返回 `/`，用户清空输入框再点移动，文件会被**静默搬到根目录**（原版是空输入直接不提交） | 提交前校验：空值拒绝、必须以 `/` 开头，不通过就只在弹窗里提示，不发请求 |
| `onRowAction()` 只排除按钮元素 | 行末那几个 40px 按钮**格子的空白处**仍会冒泡上来，点删除按钮旁边一点就跳页 / 开预览 | 追加排除 `td.column-move / td.column-delete / td.oka-download-cell / td.oka-rename-cell` |
| `renderPreviewBody()` 的 `el` 为 null 时无兜底 | 理论上会留下一个空白弹窗 | 补 `else` 分支，清空 body 并显示「不支持预览」提示 |

#### v1.1.6：行末按钮重排 / 左侧选中热区 / 每行下载（按真机反馈改）

| 反馈 | 根因 | 改法 |
|---|---|---|
| 删除按钮要在最右，重命名放在它左边 | v1.1.5 用 `tr.appendChild()` 把重命名 td 追加到行尾，结果它排到了 `.column-delete` **右边** | `decorateRows()` 改为 `tr.insertBefore(rtd, delCell)`；下载按钮用 `tr.insertBefore(dtd, moveCell)` 插在移动按钮左边。最终列顺序：**复选框 · 图标 · 名称 · 大小 · 最后修改时间（v1.1.9） · 下载 · 复制链接（v1.2.0，仅文件行） · 移动 · 重命名 · 删除** |
| 选中太麻烦，必须点开头的小方块；希望文件名左边整片都能点中 | 复选框 td 只有 34px；图标列里的原版按钮还绑着「点一下就下载 / 进入目录」的 handler，点了反而触发下载 | 给 `.oka-check` 与 `.column-icon` 两个 td 加 `oka-select-zone`，在 `document` **捕获阶段**用 `onSelectZoneCapture` 统一 `toggleRowSelection()`；`e.stopPropagation()` 顺带拦掉原版 `$(".button-download").click(...)` / `$(".button-open").click(...)`。CSS 再给图标按钮 `pointer-events:none`，点击必然落到 td。复选框本身放行给原生 `change`，避免双重 toggle 抵消 |
| 取消点行下载，改成每行一个下载按钮，文件夹也要能下载 | v1.1.5 的行级 click handler 里 `openRow(d)` 会触发 `download?path=` | 删掉整个行级 click handler 与 `openRow()`，点名称区域不再有动作；新增 `.oka-download` 按钮 → `downloadItem(d)`：文件走原版 `download?path=`，目录走前端 ZIP 打包 |

**文件夹为什么只能前端打包**：`GCDWebUploader.m` 的 `downloadFile:` 里

```objc
if (isDirectory) {
  return [GCDWebServerErrorResponse responseWithClientError:
          kGCDWebServerHTTPStatusCode_BadRequest message:@"\"%@\" is a directory", relativePath];
}
```

一个 `download?path=<目录>` 请求必然 400，服务端也没有打包接口。所以目录下载在浏览器端做：
原生 `XMLHttpRequest` 递归 `GET list` 展开目录树（带深度上限与防环 `seen`）→ 逐文件
`GET /oka-raw`（v1.1.7 及更早是 `GET download`，见 v1.1.8 一节：`download` 的 `attachment`
响应头会让 IDM 把每个文件都当成一次下载任务，弹出一堆窗口）
取 `ArrayBuffer` → 零依赖的 store 模式 ZIP（CRC32 + local headers + central directory + EOCD，
文件名置 UTF-8 标志 `0x0800`）→ `Blob` + `<a download>` 触发 `<目录名>.zip`。空子目录也会写成
以 `/` 结尾的 0 字节条目。打包进度与成功/失败汇总复用原页面 `#alerts`；某个文件失败不会
丢弃其它已取到的文件，结果条会明确列出失败项。

**全程不经过 `$.ajax`**：本插件为了排序与选择重置包装过 `$.ajax`，若目录递归借它读 `list`，
每读一层就会触发一次 `resetSelectionOnReload()`，把用户当前勾选项悄悄清空，还会干扰上传队列。
ZIP 下载使用独立的 `zipping` 标志，不占用 `tasks` / `running`，`Upload Files` 与拖放上传完全不受影响。

**附带结论：「点行打开文件 → 编辑 → 保存回手机」当前做不到**，仅靠现有 6 个接口不行：

- `GET download` 是 `isAttachment:YES`，只能下载，没有 inline 读取接口；
- `POST upload` 同名文件走 `_uniquePathForPath` 自动改名，保存回去只会得到 `xxx (1).txt` 副本，不会覆盖原文件；
- `POST move` 也不能覆盖（同样自动改名），且没有「写入内容」的接口。

要做成真正的在线编辑，必须**在插件侧新增原生接口**：hook `GCDWebServer` 注册
`GET /open?path=`（读文件内容按文本返回）与 `POST /save?path=`（原子覆盖写回），并处理
路径规范化、扩展名白名单、文本/二进制判定、备份与并发锁。这属于改服务端能力，
风险与工作量都明显大于本版前端改动，本版未实施；当前可用的替代流程是
「下载 → 电脑编辑 → 重新上传」，但会得到副本而非原文件。

> **v1.1.7 补充：**「点行**只读预览**」已经实现（上面的 Blob URL 方案），
> txt / pdf / mp4 / 图片 / 音频都能在网页里直接看 / 听 / 播；但「编辑完保存回手机」
> 仍然需要上面的 `/save` 覆盖写回接口，本版依旧不支持。

#### v1.1.5：文件夹配色与行点击语义（按真机反馈改）

| 反馈 | 根因 | 改法 |
|---|---|---|
| 文件夹和文件的颜色太相似，看着分不清 | 原版 `template-listing` 里两者都只是 `btn-default` + 灰色 glyphicon，名称文字同色同字号 | 列表重建时给目录行加 `oka-dir-row`、文件行加 `oka-file-row`；CSS 把目录的图标按钮底色、文件夹 glyph、名称文字、行首色条统一成 Windows 式琥珀黄，文件保持中性蓝灰。选中态带 `!important`，优先级更高，不会被配色盖住 |
| 点文件 / 文件夹所在行是重命名，想改成点行就下载 / 进入 | `jquery.jeditable.js` 第 125 行把 `click` **直接 bind** 在 `.column-name` 里的 `<p class="edit">` 上，handler 还 `e.stopPropagation()`；名称列又是最宽的一列，于是「点行」几乎必然落在它上面，连行级事件都收不到 | 不改 `index.js`、不改 bundle 模板（会破坏 App 签名）：在 `MutationObserver` 回调（microtask，晚于原版 `_reload` 里同步执行的 `$(".edit").editable(...)`）把 `<p class="edit">` **整个替换**成 `<p class="oka-name">`，绑在旧元素上的 jeditable handler 随元素一起失效。当时把行点击改成了文件下载 / 文件夹进入（**v1.1.6 已按反馈整体删除**，改为点行无动作 + 每行独立下载按钮） |
| 把重命名改成每行一个按钮 | — | 每行末尾追加一个 `.oka-rename` 按钮（pencil glyph），点它才 `startRename()`：名称换成内联 `<input>`，Enter 提交 / Esc 取消 / 失焦提交，用 `settled` 标志防重复 POST。提交语义与原版 jeditable 完全一致：`POST move {oldPath: 当前 path, newPath: _path + 新名}`，成功后 `_reload(_path)` 并在原 `#alerts` 反馈成功或失败 |

**为什么用「替换元素」而不是在捕获阶段拦 click**：jeditable 的 handler 绑在元素本身，
且自己 `stopPropagation()`；在 `document` 捕获阶段拦会连行级点击一起吞掉。替换 DOM 元素是
唯一能同时做到「点名称不再重命名」和「行级手势留给上层决定」的做法，而且不碰 App 包内任何文件。
（v1.1.7 起点名称是进入目录 / 预览文件，这个替换依然是必需的前提。）

多选入口没丢：行首复选框、工具栏「全选 / 取消选择」以及原版行末「移动」按钮照常可用；
**v1.1.6 起文件名左边整片区域（复选框列 + 图标列）点击都切换选中**，点名称区域不切换选中；v1.1.7 起点名称区域有进入 / 预览动作，但依然不切换选中。

#### v1.1.4：修复「操作后勾选残留」（按真机反馈）

| 现象 | 根因 | 修法 |
|---|---|---|
| 勾选 A 删除或移动后，下次勾选 B 点移动，「已选择项目」里仍有 A | `selected` 存的是完整 path，而列表重建后没清空：原版「删除」按钮走原版 `_reload`，我们的包装只排序、不清选择；移动后旧 path 匹配不到新行 —— DOM 上看不到勾选，集合里却还留着（幽灵项） | ① 每次 `GET list` 响应到达（删除/移动/上传/新建/切目录/刷新都走）就重置选择；② 打开移动弹窗时只认当前列表里真实存在的行，幽灵项顺手剔除；③ 关闭移动弹窗也视为操作结束，一并清空 |

三条路径都写了浏览器回归用例（删除后 / 关弹窗后 / 提交移动后）。把 v1.1.3 的 JS 换回来跑，
8 条断言失败：删除后计数仍是 1、批次里出现 `2.log`；关弹窗后甚至累积成
`2.log + 10.log + a.txt`。换回 v1.1.4 后 106/106 全过。

#### v1.1.3：移除诊断日志（按使用者要求）

| 原来 | 现在 |
|---|---|
| 构造函数、hook、地址修正等共 55 处 `LOG()`，向 syslog 打 `[OkaWiFi] ...` | 全部删除；`LOG` 宏、`NSLog` 调用、`[OkaWiFi]` 字面量一并从源码和产物里消失 |

功能语句逐句保留（返回的 URL、flags 改写、hook 注册、弹窗、前端注入都没动）。
代价是**不能再靠日志确认插件是否加载**——改为看功能：长按图标有没有出现「开启 WiFi 传输」、
蜂窝下按钮与地址是否正常、电脑网页有没有注入标记。构建期 `devkit/build.sh` 的
「诊断日志负向闸门」双向查：**产物侧**从 dylib 原始字节反查 `NSLog` 与 `[OkaWiFi]`；
**源码侧**由 `devkit/check-nolog.py` 在剥注释后查 `NSLog(` / `os_log` 一族 / `LOG(` 宏
（v1.6.12 起；原先是裸 `grep 'NSLog'`，注释里提到这个名字就会误拦）。任一方向命中直接构建失败。

#### v1.1.2 三项补齐（按真机使用反馈改的）

| 反馈 | 原因 | 改法 |
|---|---|---|
| 文件夹和文件穿插着排，看着乱 | 原版 `_reload()` 拿到 `GET list` 的数组后**按索引直接 append 行，自己不排序**；服务端给的是文件系统顺序 | 在 `$.ajax` 的 jqXHR 上注册**第一个** `done` 回调，对数组**原地 `sort`**：目录组在前、文件组在后，组内按名称自然序（`localeCompare` 带 `numeric:true`，`2.log` 排在 `10.log` 前）。原版随后注册的 `.done` 拿到的是同一个数组对象，渲染出来就是有序的。**必须在 IIFE 顶层包装**，因为原版 ready 回调里就会调 `_reload("/")`；注入脚本在 epilogue（第 92 行），晚于 index.js（第 53 行）但早于 DOMContentLoaded，能覆盖首屏。只认「每项都是 `{path,name,size}` 的数组」这一结构特征，不枚举 URL 白名单，不会误伤 upload/create/move 的对象响应 |
| 顶部「xhub」那几个字太占地方，文件都显示在很下面 | Bootstrap 3 的 `.page-header` 是 `margin:40px 0 20px` + 36px `h1`，`index.css` 又给 `.btn-toolbar` 加了 `margin-top:30px`，合计约 100px | JS 在 `body` 上加 `oka-compact`，CSS 用 `body.oka-compact .container > ...` 作用域收紧：标题保留但降到 20px 一行，标题区/工具栏/面板边距一并压缩。**不全局覆盖 Bootstrap 原类**，关掉 `EnableWebEnhance` 页面自然回到原版 |
| 上传任务那个框太占地方 | v1.1.0/1.1.1 有任务时就展开整块明细列表 | 任务面板**默认折叠**：只显示一条头部（汇总 + 「展开」按钮 + 清除/重试/停止三个操作），明细区 `display:none`，要看逐项进度再点「展开」。每批上传开始都回到折叠；结果条仍在原 `#alerts`，折叠状态下反馈与重试都可用 |

#### v1.1.1 的交互定型（按真机使用反馈改的）

v1.1.0 曾单独放了一块占大半个页面的虚线拖放框，又另起了一个「移动选中项」按钮和弹窗。这两处都不合理，v1.1.1 全部去掉：

| v1.1.0 | v1.1.1 |
|---|---|
| 独立拖放框，常驻占版面 | **整个页面本身就是放置区**，不新增任何常驻可见区块；只有拖入时才浮出全屏「松开即可上传」提示 |
| 独立的「移动选中项」按钮 + 独立弹窗 | **复用原版行末 `.button-move` 与原版 `#move-modal`**，把「只能手填地址」替换成目录浏览 + 批量选中 + 结果反馈 |
| 独立结果容器 | 结果条插进原页面的 `#alerts`，与原版告警同款 |
| 常驻上传任务面板 | 任务面板默认 `display:none`，只有真正开始上传才出现；「全选 / 取消选择」塞进原 `.btn-toolbar` 同一行 |

**前端（`web/oka-wifi.js` / `web/oka-wifi.css`）**：

- 原 `Upload Files` 按钮、`#fileupload` 的 `change` 流程、`#move-input`、`#move-confirm`（按钮换绑，元素仍是原版那个）、`_reload()`、`#listing` 渲染**全部保留**；
- 拖放在 `document` 的**捕获阶段**接管：`preventDefault` + `stopPropagation` 既阻止浏览器打开文件，也阻止事件冒泡到 jQuery File Upload 绑在 `$(document)` 上的 `dropZone` handler，避免双份上传；改成自己的上传管线，因为原 `add` 回调把 `formData.path` 写死为 `_path`，无法给子目录指定路径；
- 用 `DataTransferItem.webkitGetAsEntry()` 递归展开文件夹（`readEntries` 单次最多 100 条，循环读到空为止）；浏览器不给 entry API 时降级为 `dataTransfer.files`（单/多文件，无目录结构）；
- 上传用 `XMLHttpRequest` + `FormData`，`xhr.upload.onprogress` 更新逐项进度条；串行执行，任务面板显示等待/进行中/完成/失败/跳过与汇总，支持「重试失败项」和「停止剩余」，结束调用原 `_reload(_path)` 刷新；
- 列表多选只用 `MutationObserver` 往新行**前面追加一个复选框 td**，不动原渲染；
- **移动入口接管**：原版 `.button-move` 是每次 `_reload` 直接绑到按钮上的，冒泡阶段拦不住，所以在 `document` 的**捕获阶段** `stopPropagation()`，改为打开同一个 `#move-modal`。原版 `#move-confirm` 的直接 `.click()` handler 用 `.off('click')` 摘掉，换成批量 `POST move`；`#move-input` 的 Enter → `$("#move-confirm").click()` 原样复用，目录浏览点一下就把路径写进这个输入框，也可以继续手填。未勾选时只移动你点的那一项，勾选多个则整批移动。完成后结果留在弹窗内并刷新列表，确认按钮保持禁用直到下次打开，避免重复提交。

**构建期**：`devkit/gen-webassets.py` 把 JS/CSS 按 UTF-8 字节转成 C 字符串常量写到 `.build/OkaWebAssets.h`（非可打印字节用固定 3 位八进制，避免 `\xNN` 吞后续十六进制字符），并做**往返解码自检**；`build.sh` 用 `-I .build` 编进 dylib，再用功能指纹闸门确认注入点 selector 与 v1.1.1 新组件标记都真的在产物里，**外加一条负向闸门**：v1.1.0 的独立拖放框 / 独立弹窗 class/id 只要还出现在产物字节里就直接 `exit 1`，防止旧交互回流。

---

## 三、编译

**不需要 Theos。** 构建是一台装了 Xcode 的 macOS（或 GitHub Actions 的 `macos-latest`）上跑三条命令：

```bash
sh devkit/build.sh arm64e iphoneos-arm64e 1.2.0   # RootHide / roothide
sh devkit/build.sh arm64  iphoneos-arm64  1.2.0   # rootless（Dopamine / palera1n）
sh devkit/build.sh arm64  iphoneos-arm    1.2.0   # 传统 rootful
```

产物在 `.build/out/com.oka.wifitweak_<ver>_<arch>.deb`。

### 为什么不用 Theos

实测 `Setup Theos`（clone 主仓库 + 全部 submodule + 下载 iOS SDK）要 **680 秒**，
而本工程**没有任何 `%hook` / Logos 语法**——全部 hook 走 ObjC runtime
（`method_setImplementation` / `class_addMethod`）加一处 `MSHookFunction`
（对 C 函数打点）。所以 `logos.pl` 用不上，Theos 的 makefile 体系也用不上。
整套 Theos 只为跑一次 `dpkg-deb` 不值得。零 Theos 全流程约 **20 秒**。

替换链路：

| 环节 | Theos 方案 | 本工程方案 |
|---|---|---|
| 编译 | `make`（logos.pl → clang） | `xcrun clang -target ... -dynamiclib` |
| 签名 | ldid | `codesign --force --sign -` |
| 打包 | `dpkg-deb -b` | `devkit/mkdeb.sh`（纯 Python 拼 ar 归档） |
| substrate.h | `$THEOS/vendor/include/` | 仓库自带 `devkit/include/substrate.h` |

### 零 Theos 下踩过的坑（都是 Theos 环境替你掩盖的）

1. **`<substrate.h>` 找不到。** 这个头是 Theos 提供的。零 Theos 直接
   `fatal error: 'substrate.h' file not found`。→ 仓库自带最小声明（只声明
   `MSHookFunction`）+ 编译时 `-I devkit/include`。

2. **架构闸门假通过。** 旧写法 `lipo -info | grep -q arm64`：arm64e 的输出是
   `... is architecture: arm64e`，**包含** `arm64` 子串 → grep 直接过。
   于是「arm64e 变体被误编成 arm64」这个最致命的错误查不出来（症状是装上了
   但 dylib 不被加载，系统不报错）。→ 改用 `lipo -archs` + 整词相等 + 单切片校验。

3. **`-fobjc-exceptions` 与 `<dispatch/dispatch.h>`。** Theos 有 `prefix.pch`
   兜底，`xcrun clang` 单文件直接编没有，`@try/@catch` 与 `dispatch_after` 会报错。

3.6. **闸门清单比现实短，就是漏掉真实入口（v1.6.17）。** v1.6.16 的解压闸门 X1 只列了「更多菜单」四个入口，全部通过、CI 全绿、本地 13 个破坏样本全中——用户真机一点 ipa 照旧直解压直删。根因是**点文件行**走 `handleArchiveAction:`，这条路从来没出现在任何判据里。教训与 memory 里的老原则同源：**认结构用结构特征，不枚举合法值白名单——清单永远比现实短**。这次从两个方向堵：入口扩到五个（含点文件总入口），快照补 ivar `prominentFile`（点文件行的当前文件只在这里），并给两者各配破坏样本（漏注册 / ivar 名写错都必须变红）。

3.7. **「清单补齐 + 全套闸门 + CI 全绿」之后仍然可以全错——v1.6.17 装机实测失效（v1.6.18 修复的原因）。** v1.6.17 集齐五个入口、X1~X9 九条判据全绿、16 个破坏样本全中、CI 三 job 全绿，用户装机后照旧「没有弹窗，而且照样解压后删除文件」。自证数据 `extPrompt:0 / extNoPath:0 / keepHits:0` + `audBlk:1` 给出了关键事实：**tweak 活着（音频钩在跑），但三条 UI 钩一次都没被调用**——不是钩子写错，是**路就走错了**。两个根因都不是「再补一个入口」能堵住的形态：

   - **入口清单的枚举方式错了**：v1.6.16/v1.6.17 都假设点选经过 FilesBrowserController（从 ObjC 分类能看到的 didSelect 全在它上面），真实的分发者是 Blinker 分类的 `FilesGridViewController`——FBC 自身**没有任何 didSelect 方法**。想当然 + selref 引用图没做，就得出的清单再长也是错的。v1.6.18 的入口是拿 `__objc_catlist` 映射 + ADRP/ADD/LDR 精确解码 selref 交叉引用逐个确认的。
   - **删除的根因在另一个 framework 的实例 ivar 里**：`BNArchive.framework` 的解压操作在成功那一刻按 `unlinkOnSuccess` 删原文件，不过插件拦的任何通道。NSFileManager / unlink 拦得再全，对这条路零覆盖。v1.6.18 改为运行期写引擎 ivar（`ivar_getOffset`，不硬编码）。

   另有一条**判据自身的教训**：修 v1.6.18 反证套件时发现「挂错类」的破坏样本（把类名尾笔改成 `...OperationX`）拦不住——闸门用的是子串包含（`want in group(1)`），加个尾巴仍然是它的子串，判据恒真。已改成 LookupClass 首参**整串全等**。与 3.6 同源：**枚举 / 子串判据永远比现实宽，能恒真的检查等于没有检查**。

3.8. **样本本身和用户设备不是同一个 build——前三次「改到根因上」都还在这层假设里（v1.6.19）。** v1.6.18 装机后用户反馈「还是一样，不弹是否解压」，`/oka-xfer` 给出 `ver:"v1.6.18"` + `engStart:2 / engMain:2` + `engGrid:0 / extPrompt:0`。把这三个摆在一起只有一种解释：**系统类（`AVAudioSession`，`audBlk:1`）和独立 framework（`BNArchive`，`engStart/engMain`）的钩都活着，而所有 `_TtC7Blinker*` 主程序类的钩一次都没被调用**——用户装的 Blinker 主程序和我的分析样本不是同一个 build。按 mangled 类名挂钩，类不存在就是彻底静默，一句报错都没有。

   这一条的残酷处在于**它无法通过"再读一遍反汇编"发现**：前三次的静态取证每一处都成立，但描述的是我手头那份 IPA。三个版本的修复方向（补入口 → 换分发者 → 挖 ivar 根因）都预设了"我在分析的就是用户跑的那份"。真正把它暴露出来的是**自证字段**——`engGrid` 恒 0 而 `engStart` 在涨，两个读数矛盾，才逼出「不是钩写错，是类根本不在」这个结论。

   对策不是继续猜类名，而是**选一个不依赖宿主类名的挂点**：`-[NSOperationQueue addOperation:]`（系统 Foundation 类，类名恒定），并且新加 `clsFBC / clsGrid / clsExt` 三个类名命中自证字段，下次一眼就能看出"设备 build 与我分析的是否一致"。同时补 `startUnconfirmed`：若队列钩从未命中却仍进了 `start`，说明该 build 直接 `[op start]` 绕过队列——下一轮换挂点即可，不必再猜。
4. **结构体成员名是判据级事实，凭印象写必炸（v1.6.16）。** `OkaFrameDesc`
   里写 `info.dli_sbase` 描述 dladdr 帧，本机没有 clang 编不出来，**CI macOS
   runner 首跑三个 job 全红**：`no member named 'dli_sbase' in 'struct dl_info'`。
   `struct dl_info` 的真实成员只有 `dli_fname` / `dli_fbase` / `dli_sname` /
   `dli_saddr` 四个。教训与用户 memory 里的老原则同源：**字段名 / 签名 / ABI
   只能由权威来源判定，不能由生成者的声明或印象判定**——本地静态审查漏掉的
   这一类（编译期才现形），就是 CI 存在的意义。修法：`dli_sname` 非空用
   `dli_saddr` 算符号内偏移，为空退化到 image 基址 `dli_fbase`；并全局 grep
   过 `dli_*` 六处引用确认只剩合法字段。

**同族第二次（v1.6.18 首轮 CI）**：v1.6.18 新加的 `OkaForceNoUnlink` 里
`(uint8_t *)(void *)op` 裸转 `id`→`void *`，ARC 下是 compile error
（`requires a bridged cast`）——本机没有 clang，静态审查全绿、本地闸门
全绿，CI 三 job 编译全红。修法 `(__bridge void *)`（本工程 842/881/1620/
2342 四处早有此写法，新代码漏抄）。**这一类「只有 macOS clang 能判」的
缺陷，本地唯一防线是源码闸门**：check-v1618-engine.py 的 X12 已加
「id→void* 必须 (__bridge void *)」判据与对应破坏样本，下次再漏本地就红。

5. **`DEBIAN/` 绝不能进 `data.tar`。** dpkg 只从 `control.tar` 读控制文件。
   若 `data.tar` 里带 `./DEBIAN/postinst`，会解到根目录的 `/DEBIAN`——
   rootless 上 `/` 只读 → 解包失败 → **整个包装不上**。（已由 `mkdeb.sh` 剪枝 + 闸门守住。）

6. **rootless 的 `data.tar` 不能同时出现 `./Library/...` 和 `./var/jb/...`。**
   原本无条件 `mkdir "$STAGE/Library/..."`，rootless 变体就会多出一整棵空的
   `./Library` 树。空目录也是 tar 成员，不会因为"里面没文件"自动消失；
   rootless 上解它写 `/` → 只读 → 装不上。→ 只建 `$DEST`，并加路径前缀闸门。

7. **tar 必须 `GNU_FORMAT`。** Python 3.8+ `tarfile.open(mode='w')` 默认
   `PAX_FORMAT`，遇小数秒 mtime 会在**每个成员前**插 `typeflag='x'` 扩展头，
   dpkg 报 `unsupported PAX tar header type 'x'`。→ 锁 `GNU_FORMAT` + mtime 取整。

8. **dylib 必须 755 且带 `LC_CODE_SIGNATURE`。** 644 或无签名的 dylib 会被
   ellekit / RootHide 加载器静默跳过，表现是「装了完全没反应」而 dpkg 不报错。

9. **`$CPU，` 在 macOS 上会 `unbound variable`。** 这是 CI run `42346759489`
   的真实失败：编译和 codesign 都成功了，卡在 `build.sh` 的一行 `echo`。

   ```sh
   echo "✓ 架构精确匹配（$CPU，单切片）"     # ✗ 炸
   echo "✓ 架构精确匹配（${CPU}，单切片）"   # ✓ 好
   ```

   bash 3.2（macOS 自带）用 `legal_variable_char()` → BSD libc 的 `isalnum()`
   判断变量名边界，UTF-8 locale 下把中文全角标点的首字节 `0xEF` 判成「字母」，
   于是变量名被解析成 `CPU\xEF`；`set -u` 一查没有这个变量就退出。
   报错文本里 `0xEF` 不可打印，显示成 `CPU: unbound variable`，
   看起来就像变量名本来就叫 `CPU`，极难定位。
   **本机 bash 5 / dash 的变量名解析是严格 ASCII，本地跑不出来**，
   只有 macOS 会炸。→ 一律写 `${VAR}`；并加 `devkit/check-shell.py` 静态兜住。

10. **YAML 里不能内嵌带缩进的 Python heredoc。** 曾经把 deb 校验写在
   `run: |` 的 `<<'PY'` 里，两个要求互斥：
   YAML block scalar 以「第一个非空行的缩进」为基准，内容顶格会让块立即结束
   （`ScannerError`）；而 Python heredoc 体带缩进又必然
   `IndentationError`。→ 校验逻辑外置成 `devkit/verify-deb.py`，
   workflow 里只留一行调用，本地也能直接跑。

### 闸门（全部硬失败，不是警告）

| 脚本 | 作用 | 在哪跑 |
|---|---|---|
| `devkit/check-shell.py` | 拦 `$VAR` 后紧跟非 ASCII、bash 4+ 专有语法（`declare -A`、`${v,,}`、`&>>`、`\|&`、`mapfile`、`wait -n`）、以及 GNU-only 的 `sed -i` / `--in-place`（R8，v1.6.6 run 44 的 BSD sed rename 事故后新增） | CI 独立步骤；本地可跑 |
| `devkit/selftest-shell.py` | **证明上面这个 shell 闸门会失败**：7 个用例（GNU `sed -i` 三种变体 + `$CPU，` 形态必须被 R8/R1 精确拦下；`sub_file` 双兼容替换 / `${CPU}` / 管道 sed 必须放过），仓库文件 sha256 前后比对 | CI 的 Shell compatibility gate；本地可跑 |
| `devkit/verify-deb.py --check-macho` | 编译后立刻读 Mach-O 头的 `cputype/cpusubtype` 做**整数比较**，并检查 `LC_CODE_SIGNATURE` | `build.sh` 内；CI 同代码 |
| `devkit/verify-deb.py <deb> <scheme> <arch>` | 校验 deb 的 ar 结构、Architecture、载荷路径、DEBIAN 隔离、PAX 头、架构、签名、权限；v1.6.10 起 C12 为**负向**：deb 里不得有 `oka-iconinject`（任何 scheme 前缀）、dylib 二进制不得含图标链路符号（`OkaIconGreen` / `OkaIconInjected` / `CFBundleAlternateIcons` / `setAlternateIconName`），外加 postinst 与 prerm **存在性**（v1.6.10 起它们负责清理旧版注入残留；C9 只查 mode，文件整个缺失时静默通过）；**v1.6.13 起 C13**：装期脚本**零 fork 扫描**——postinst / prerm 不得出现外部 `grep`（v1.6.10 起逐 app fork grep 就是「安装慢」的根因），且必须真有 `while IFS= read -r` 逐行扫描（防止有人把清理任务整段删掉来「通过闸门」——那种绿比红更坏）。两个方向都反向验证过：把 grep 装回去 → 判据一红；把扫描删干净 → 判据二红 | CI 的 Verify deb 步骤；本地可跑 |
| `devkit/selftest-verify.py` | **证明上面这个校验器会失败**：31 个用例（正向 5 / 反向 26），用代码拼出的 Mach-O 与 deb，含「arm64e 冒充 arm64」「缺签名」「PAX」「权限错」「helper 回流进包」「dylib 残留图标符号」「缺 prerm/postinst」等 | CI 独立步骤；本地可跑 |
| `devkit/gen-webassets.py` | 生成内联前端资源头；含危险字面量检查（`</script`、`%key%` 形状）与**往返解码自检**（生成后把 C 字面量解回字节，与源文件 sha256 比对，落盘复读再比一次） | `build.sh` 内；CI 独立步骤也跑一次 |
| `devkit/selftest-webassets.py` | **证明上面这个资源闸门会失败**：7 个用例，含注入 `</script`、注入 `%epilogue%`、删文件、空文件、篡改 C 转义应被解码检出、还原后复跑干净 | CI 的 Web assets gate；本地可跑 |
| `devkit/check-shortcut-clear.py` | v1.6.4 快捷菜单自清：关开关必须主动摘除自己那条（写在 return 之前、带 hadOurs 守卫）、保留他人项、didFinishLaunching hook 无条件挂载 | `build.sh` 内；CI 的 Shortcut clear gate 同代码 |
| `devkit/selftest-shortcut-gate.py` | 上面那个闸门的反证：7 个破坏注入 + 1 个良性样本 | CI 的 Shortcut clear gate；本地可跑 |
| `devkit/check-hover-css.py` | v1.6.3 行悬停 CSS 的性质判据（真上色 / 色差 ≥1.20 / 悬停≠选中 / 选中更深） | `build.sh` 内；CI 的 Hover highlight gate 同代码 |
| `devkit/selftest-hover-gate.py` | 上面那个闸门的反证：9 个破坏注入 | CI 的 Hover highlight gate；本地可跑 |
| `devkit/check-no-icon-gate.py` | v1.6.10 桌面动态图标负向闸门（功能已整体移除，防回流）：Tweak.xm 剥注释后不得出现 12 个禁用标识符——`OkaSetAppIcon` / `OkaIconSwitchReady` / `OkaHostIsAppStore` / `gEnableSwitchIcon` / `OKA_ICON_NAME_GREEN` / `OKA_ICON_KEY_INJECTED` / `setAlternateIconName` / `CFBundleAlternateIcons` / `oka-iconinject` / `iconinject-core.h` / `oka-icon-common.h` / 偏好键 `"IconSwitch"` | `build.sh` 内；CI 的 No-icon gate 同代码 |
| `devkit/selftest-noicongate.py` | 上面那个闸门的反证：1 个良性样本 + 7 个破坏注入（函数定义回流 / 调用点回流 / 注入判定回流 / 装态判定回流 / 开关变量回流 / selector 回流 / 偏好键回流）逐个必须 FAIL + 还原后复跑 PASS | CI 的 No-icon gate；本地可跑 |
| `devkit/check-service-heal.py` | v1.6.7 服务假死自愈：探活必须本地回环 connect 且**不许读 `isRunning`**（恒 YES，探了等于没探）；自愈必须重放 `startWithOptions:error:` 原路（不许只改状态位）；防抖 90s；三个触发面齐备（回前台 / 45s 定时器含 `dispatch_resume` / 启动即挂）；实例与 options 在 `my_startWithOptions` 落袋；`ServiceHeal` 偏好可读；自愈段无 NSLog；声明先于使用 | `build.sh` 内；CI 的 Service heal gate 同代码 |
| `devkit/selftest-service-heal.py` | 上面那个闸门的反证：10 个破坏样本（每个精确触发一个判据键）+ 1 个良性注释变更。注入锚点按**函数体作用域**替换（v1.6.11 起开关自己也会发一次同样的 start 重放，全文替换会误改开关那一处，把判据摊薄） | CI 的 Service heal gate；本地可跑 |
| `devkit/check-navswitch.py` | 导航栏 WiFi 传输开关闸门，17 条判据：查类必须用 `FILESBROWSER_CLASS_MANGLED` 且值为 mangled 形式；挂 item 前必须判 `navigationController.topViewController == vc`（**不是判非 nil**——子控制器沿 parent 链也非 nil，v1.6.11 就栽在这里）；必须有「非 item 的回退挂法」且回退助手体里真有 `addSubview`、调用点不在恒假条件里；必须有可查询的自证接口 `OkaXferDiagResponse`（**查定义**而非查调用点）并注册成 `GET /oka-xfer`；非 item 挂法必须有 `viewWillDisappear:` 清理且真注册；调 App 入口前必须过 `OkaXferOutletsReady`（四个 outlet 齐全、守卫在调用之前、`!` 早退真实存在，且每处调用点所在函数在受守卫名单内）；幂等要求「按类识别 → 命中即 return」，B/C 路径还要求清掉不属于本页的胶囊；四状态文案从源码实际赋值里取长度比对；`viewDidLoad` 与 `viewWillAppear:` 两个 selector 都必须真注册；`_activeConnections` 必须直读 ivar 并校验类型编码；`if (!iv)` 必须返回 -1；定时器回调必须有 `if (!gXferControl) return;`；手势必须挂在胶囊自身而非 `_dot`；**v1.6.14 起**：点击处理必须调 `[self okaFlashFeedback]` 且反馈必须是动画（动画块里不得碰 `_dot` / `_label` / text / `okaApplyState` / xferState 这些状态渲染属性，否则与每秒一次的 ticker 抢属性；每个 `animateWithDuration` 都要带 `BeginFromCurrentState`）；`OkaXferStart` 必须三条启动路齐全且兜底排在最后（删兜底回退 = 首次点击必弹「没找到传输服务」，兜底提前 = 不过守卫先碰可能 brk 的分支）；**v1.6.15 起**：`stateHysteresis`——`OkaXferDisplayState` 必须经 `OkaXferConnState(n, YES)` 走 latch、权威分支返回前必须清空滞回状态、`gXferConnSeenAt` 的写入点必须唯一且只在 `OkaXferDisplayState`（防探活自计数刷新 latch）、`OkaXferRefreshAsync` 快路径必须走 `OkaXferDisplayState` 而不许用瞬时口径、探活失败必须 `++gXferProbeFails` 先与 `kOkaXferProbeFailsMax` 比较再允许画已停止、探活成功路径必须清零且读连接数走 latch | `build.sh` 内；CI 的 Nav switch gate 同代码 |
| `devkit/selftest-navswitch.py` | 上面那个闸门的反证：34 个破坏样本，每个都要求**对应判据键精确变红**（只断言"返回 1"会放过「A 误拦 B 的样本、B 从未被验证」的假绿）+ 3 个良性扰动（注释 / 改变量名 / 调大 latch 宽限）证明判据不过严 + 还原复跑 + 磁盘 sha256 前后一致 | CI 的 Nav switch gate；本地可跑 |
| `devkit/check-nolog.py` | v1.1.3 诊断日志负向闸门，**v1.6.12 重写**：查 `NSLog(` / `os_log` 一族 / `LOG(` 宏三类调用，全部跑在**剥注释后**的源码上，并先对剥注释器自证（自证失败 exit 2，不放行）。原来这段是 `build.sh` 里的裸 `grep 'NSLog'`，两个缺陷：连注释算命中（v1.6.12 首轮 CI 三个 job 全 red 的**直接原因**）、注释从 v1.1.3 起就写着「禁止 NSLog / os_log」却只查 NSLog | `build.sh` 内；CI 的 Diagnostic log gate 同代码 |
| `devkit/selftest-nolog.py` | 上面那个闸门的反证：5 个良性（注释 / 字符串里提到 `NSLog`、`os_log`、`LOG(` 都不许误报）+ 6 个破坏（真写调用必须红，且**断言报出的行号与命中词**——只判 exit 码的话，剥离器把整段代码剥没了也会"通过"）+ 1 个剥离器退化（把 `strip_comments` 换成恒等函数，必须 exit 2 而不是放行） | CI 的 Diagnostic log gate；本地可跑 |
| （`build.sh` 4-0c3 段）版本号一致性 | `OKA_BUILD_TAG` 必须等于 `v${VERSION}`，且该串必须真的编进 dylib。设置面板「插件版本」行显示的正是它，README 排错表也让人按它核对装的是哪一版。v1.6.12 首轮就是漏改这一行，产物里仍是 `v1.6.11`——功能是新的、版本号是旧的，比不显示更误导人 | `build.sh` 内（无独立脚本，因为它要读 `$VERSION`） |
| `devkit/check-dylib-fingerprint.py` | v1.6.11 产物层指纹：dylib 里必须有 mangled 类名、`okaApplyState` selector 与四个状态文案。**中文文案按 UTF-16LE 找**——ObjC 的 `@"未开启"` 在 Mach-O 里就是 UTF-16LE，用 `grep -a 未开启`（UTF-8 字节）必然找不到；而 macOS 自带 BSD grep 没有 `-P` 不能按字节匹配。要求 `okaApplyState` 存在是为了排除「文案写进死数组、没人渲染」 | `build.sh` 内 |
| `devkit/selftest-dylib-fingerprint.py` | 上面那个指纹判据的反证，用构造的假 dylib（不需要 iOS SDK）：2 良性（UTF-16LE / UTF-8 两种编码）+ 6 破坏（缺一个文案 / 近形字替换 / 缺 selector / 缺 mangled 名 / 空文件 / 文件不存在），每个破坏样本的失败理由必须各不相同 | CI 的 Nav switch gate；本地可跑 |
| `devkit/check-v1616-audio.py` | v1.6.16 音频拦截闸门，5 条判据：四个 `AVAudioSession` 钩必须真注册（`setActive:` / `setActive:withOptions:` / `setCategory:` / `setCategory:mode:`）且注册前 `dlopen` AVFAudio、注册**不得**包在 `if (gEnableBlockAudio)` 里（gate 会让钩子在「恰好关着」时消失，下一次打开即失效）；`setActive:YES` 必须 `return YES` 假装成功、且原实现仍在放行分支被调用（拦死了放行就是死代码）；放行判据必须读 `AllowHostAudio`；Playback / SoloAmbient / PlayAndRecord 必须在两个 setCategory 钩的函数体里被改写为 `Ambient`；两个偏好键必须读进全局。反证见 `selftest-v1616.py` | `build.sh` 4-0e 段，随 Build 步骤执行（无同名独立 CI step，Build 绿即判据全跑过） |
| `devkit/check-v1616-archive.py` | v1.6.16 起解压确认 + 原件保留闸门，9 条判据：**五入口**（v1.6.17 加点文件总入口 `handleArchiveAction:`）必须真注册且按**结构判据**认类（`my_archive` / `my_extractHere` / `my_fscExtractTo` 的类变量必须回溯到 `FILESBROWSER_CLASS_MANGLED` / `_TtC7Blinker28FilesPathSelectionCordinator`，不是裸 `find` 字符串）；必须有确认弹窗（`UIAlertController` + 「解压」action + `Cancel` 样式）；`OkaKeepAdd(path)` 必须**先于** `if (p) p();`（放进 keep-set 再放行解压，顺序反了会漏保）；删除三通道必须齐（NSFileManager 两个 remove + `dlsym` 取 unlink/unlinkat）且四个函数体都判 `OkaKeepHit`；两个显式删除钩必须先 `OkaKeepRemove` 再走原版（拦用户自己要删 = 插件的 bug）；两个偏好键必须读进全局；`OkaKeepHit` 命中必须写 TTL 续期、宽限放行必须含 `OkaKeepAdd`（续期缺失 = 长链路解压漏保）；**v1.6.17 起 X9 `extProminent`**：`my_archive` 必须调 `OkaSnapshotProminentFile`、后者必须读 ivar `prominentFile`（点文件行的当前文件只在这里，漏了 = 弹了也白弹） | `build.sh` 4-0e 段，随 Build 步骤执行 |
| `devkit/selftest-v1616.py` | 上面两条闸门的反证：16 个破坏样本每个都要求**对应判据键精确变红**（如「拦截返回 NO」「unlink 符号名写错」「解压挂到错误的控制器上」「keep 续期删掉」「漏注册 handleArchiveAction:」「快照 ivar 名写错」），+ 4 个良性扰动不误报 + 磁盘 sha256 前后一致。实测 16/16 精确命中 | `build.sh` 4-0e 段，随 Build 步骤执行；本地可跑 |
| `devkit/check-v1618-engine.py` | v1.6.18 引擎层收口闸门，8 条判据（X10~X17）：引擎 `MZAsyncOperation` 的 `start` 与提取操作的 `main`、网格点选 `collectionView:didSelectItemAtIndexPath:` 三处必须真注册（selector 字符串逐个核对，写错立刻红）；三个注册的类变量必须回溯到 LookupClass 首参**整串全等**的正确 mangled 名——**子串包含判据恒真**（把类名尾笔改成 `...OperationX` 仍含正确名前缀，这是修 v1.6.18 反证套件时实测出来的缺口，已改全等）；`OkaForceNoUnlink` 必须按 `ivar_getOffset` 写 ivar `"unlinkOnSuccess"` = 0 且 start / main 两个钩都调它（漏一个入口原文件照删）；网格点选钩必须按 `cell.fileName` 扩展名判定压缩包才走确认弹窗、非压缩包 / 拿不到名字原样放行（点图片视频不能被打扰）；扩展名集合必须含 ipa/zip/tar/rar/7z；`OkaGuardShouldBlock` 必须串起 `OkaLooksLikeArchivePath` + `kOkaGuardWindow` + `gExtConfirmedAt` 且四个删除通道都调它（keep-set 空的路唯一兜底）；显式删除两钩必须记 bypass；`/oka-xfer` 必须带 `ver`（值 = `OKA_BUILD_TAG`）+ engStart/engMain/engUnlinkOff/engGrid/guardHits 五个计数 | `build.sh` 4-0f 段；CI 的 Engine closure gate (v1.6.18) 同代码 |
| `devkit/selftest-v1618.py` | 上面那个闸门的反证：15 个破坏样本每个都要求**对应判据键精确变红**（含「start 钩挂错类 / 网格钩挂错类」两个**子串陷阱样本**——类名尾笔加 X，真实笔误形态 + v1.6.18 hotfix 补的「id 转 void* 漏 __bridge」ARC 事故样本）+ 4 个良性注释扰动不误报 + 还原复跑磁盘 sha256 前后一致。实测 15/15 精确命中 | CI 的 Engine closure gate (v1.6.18)；本地可跑 |
| `devkit/check-v1619-system.py` | v1.6.19 系统层解压确认闸门，12 条判据（S1~S12）：`OKA_BUILD_TAG` **整串全等** `v1.6.19` 且 `ver` 取宏；`my_qAddOperation` 必须注册到 `[NSOperationQueue class]` + `@selector(addOperation:)` + `&orig_qAddOperation`（**完整调用形态正则全等**——挂错类/selector 就是 v1.6.18 三轮挂空的原样复发）；`qHook` 必须基于 orig 指针三元式（恒 1 = 自证变摆设）；只拦 `MZAsyncExtractionOperation`、非目标**原样 orig 放行 + return**（漏判会让 App 所有异步 operation 全废）；`OkaQShowPrompt` 取不到 VC 必须 `OkaQDecide(YES)` 兜底 + `gQNoVC++`，且真有 present 与「解压/取消」两按钮；确认分支必须 `for batch` + 批量 orig + `OkaKeepAdd` + 设 `gExtConfirmedAt`，且 **orig 调用数恰好 1 且在 for 之后**（重复入队会崩、套进 `dispatch_sync` 会死锁）；取消分支**绝不**调 orig + 记 `gQDeclinedAt`（调了就是「点取消照样解压照删」的原始 bug）；`gQPendingOps` 收集 queue+op、`gQPromptShowing` 门控只弹一次、决策后 `removeAllObjects` + 复位、`kOkaQBatchWindow` 同批丢弃；确认宽限 `kOkaExtConfirmGrace` 内 orig 放行 + `gQGrace++`；`OkaForceNoUnlink` **无条件** `*raw = 0`（独立成行，不在 if 里，且禁止 `if (*raw)` 形态）+ `gEngUnlinkSeenCount++` + 保留 `if (old)` 计数 + `ivar_getOffset` + `(__bridge void *)`；`my_mzStart` 里 `gQAddSeen == 0` 时 `gQStartUnconfirmed++`；13 个 `/oka-xfer` 字段**值映射到正确计数变量**（张冠李戴 = 自证彻底失真）；新增函数体不得出现裸 `(void *)op` | `build.sh` 4-0g 段；CI 的 System queue gate (v1.6.19) 同代码 |
| `devkit/selftest-v1619.py` | 上面那个闸门的反证：32 个破坏样本每个都要求**对应判据键精确变红**（含「注册挂错系统类尾笔加 X」「取消分支又调 orig」「orig 套进 for 之前」「unlink 回到 if(*raw) 条件写」四类真实事故形态）+ **12 条判据全覆盖检查**（一条没有破坏样本的规则 = 永远通过的规则，直接判失败）+ 5 个良性注释扰动不误报 + 还原复跑磁盘 sha256 前后一致。另要求每个样本**锚点恰好命中 1 次**且**注入后字节确实变了**（锚点重复会误改别处，样本失效）。实测 32/32 精确命中 | CI 的 System queue gate (v1.6.19)；本地可跑 |
| `devkit/check-keepalive.py` + `selftest-keepalive.py` | v1.6.16 起外置的**音频保活负向闸门**（v1.6.0 起产物已无保活链，防回流）：只盯四个保活专属指纹——`AVAudioPlayer` / `setNumberOfLoops:` / `setVolume:` / `Happy Dreams.mp3`。**不**把 `AVAudioSession` 类名列入禁用（功能 7 拦音频必须引用它，v1.6.16 之前那版笼统清单会误杀新功能——假 FAIL 比漏报更能把人带偏）。反证：干净放过 + 4 指纹逐个变红 + AVAudioSession 类名按新口径放过 | `build.sh` dylib 产出后段，随 Build 步骤执行 |
| `node --check web/oka-wifi.js` | 用真实 JS 解析器验语法（不是正则数括号）；runner 缺 node 时**明确报错**，不静默跳过 | CI 的 Web assets gate；本地可跑 |（不是正则数括号）；runner 缺 node 时**明确报错**，不静默跳过 | CI 的 Web assets gate |

`build.sh` 里还有一层**网页交互指纹闸门**（v1.1.5 起逐版扩充）：要求 JS 里出现一组关键符号名
（`toggleRowSelection` / `decorateRows` / `downloadItem` / `zipDirectory` / `oka-mtime-cell` /
`shareURL` / `copyText` / `copyShareLink` …），少一个就硬失败。它防的是「改代码时把某个功能块
整段删掉、语法仍然合法、`node --check` 依然通过」这种静默退化。v1.2.0 又加了一条 **4a-4 闸门**，
专钉这次新增功能的三条不可妥协性质：① 分享链接必须是 `download?path=`（用 `/oka-raw` 分享会让
对方内联打开而非存盘）；② 复制必须走 `document.execCommand('copy')`（非安全源下
`navigator.clipboard` 不存在）；③ 复制用的 textarea **不能** `display:none`（`select()` 选不中，
复制到空内容）。

`verify-deb.py` 用纯标准库自己解析 Mach-O，不调 `lipo`/`otool`：
`lipo -info` 输出的是句子，`grep -q arm64` 对 `arm64e` 必然假通过（坑 2），
而且 `lipo` 只有 macOS 有，判据等于只在 CI 生效。`--check-macho` 与 CI 的
deb 校验共用同一份代码，不会出现「本地过了 CI 挂」或「CI 过了真机不加载」。

所有闸门都做过**反向注入三段式**：注入缺陷 → 必须报错且不产出坏包 →
还原 → 复跑干净。`selftest-verify.py` 把这件事固化成可重复执行的测试。

### GitHub Actions

推上去自动跑三变体矩阵（`rootful` / `rootless` / `roothide`），
`.github/workflows/build.yml`。手动触发可指定版本号。

手动装：

```bash
scp .build/out/*.deb root@<设备IP>:/tmp/
ssh root@<设备IP>
dpkg -i /tmp/com.oka.wifitweak_*.deb
killall -9 Blinker
```

**注意架构**：`arm64e` 与 `arm64` 是不同的 cpusubtype，混了会「装上了但不加载」。
arm64e 设备（A12 及以上 + RootHide）用 `roothide` 那条命令，
产物 `Architecture: iphoneos-arm64e`，纯 `./Library/...` 结构（jbroot 内，与 rootful 同构，
**没有** `/var/jb` 前缀）。

### legacy/

`legacy/` 下是旧的 Theos 方案（`Makefile` / `build-theos.sh` / `control`），
已弃用，仅作参考保留。**不要把 `Makefile` 放回根目录**——它会让人以为还在用 Theos。

---

## 四、验证步骤

v1.1.3 起插件**不输出任何系统日志**，所以判据一律看功能表现，不要再抓 syslog。

装好后按顺序看：

1. **插件是否加载** —— 回桌面长按 App 图标，快捷菜单里应出现「开启 WiFi 传输」。
   菜单出现即说明 dylib 已注入、构造函数已跑完。没有菜单 → 检查 `OkaWiFi.plist`
   的 Bundles 过滤与 `dpkg -L` 里 dylib 路径是否匹配越狱类型（rootless 要在 `/var/jb` 下），
   装完重启 App。
2. **功能 1** —— 点「开启 WiFi 传输」，稍等 1~2 秒应弹出结果窗，地址已复制到剪贴板；
   电脑浏览器打开该地址能连上。
3. **功能 2** —— 关 WiFi、开个人热点，进 App 的 WiFi 传输页点「开启 WiFi 传输」：
   按钮可见、状态 Connected、二维码有内容，服务器地址是 `http://172.20.10.1:8080/`
   （不再是 `unknown`）；电脑浏览器能打开。
4. **功能 3** —— 电脑浏览器打开 `http://<手机IP>:8080`：
   - 默认外观与原版几乎一致：没有独立拖放框、没有多出来的面板；顶部设备名是一行小字，
     文件列表明显比原版靠上；原按钮那行多了「全选 / 取消选择」，列表每行前面多了复选框；
     `Upload Files` 按钮照常可用。
   - 从文件管理器拖 1 个文件 / 多个文件 / 整个文件夹到页面**任意位置**：拖入时浮出全屏
     「松开即可上传」提示 → 任务面板只出现**一条折叠小条**（汇总 + 展开 + 清除/重试/停止），
     点「展开」才看逐项进度 → 原 `#alerts` 位置显示成功/失败数 → 列表自动刷新。
     文件夹在手机上保留完整目录结构。
   - 勾选多项 → 点**任意一行的原版「移动」按钮** → 仍是原版弹窗，但多了「本次移动 N 项」
     和目录浏览 → 选目录或填 `#move-input` → 点「移动」：弹窗内显示成功/失败汇总，
     列表刷新，文件出现在目标目录。
   - 排序：文件夹全部排在文件上方，组内按名称自然序（`2.log` 在 `10.log` 前）；
     新建文件/文件夹后点 Refresh 仍保持有序。
   - 选择重置：勾选一个文件 → 点删除（或打开移动弹窗后直接关掉）→ 再勾另一个点移动，
     「本次移动」里应当**只有新勾选的这一个**，不带上次的文件。点删除后列表里的勾选也应全部消失。
   - 文件夹配色：目录行的图标按钮是**琥珀黄底 + 黄色文件夹图标**，名称是琥珀色加粗，
     行首有一条黄色竖线；文件行仍是灰色图标 + 普通深色名称，一眼可分。
   - 行末按钮顺序（左 → 右）：复选框 · 图标 · 名称 · 大小 · **最后修改时间** ·
     **下载** · **复制链接** · 移动 · **重命名** · **删除**；
     删除在最右、重命名紧挨其左，下载仍在移动按钮左边（中间夹了复制链接）；
     **复制链接只在文件行出现，文件夹行没有**。
   - 选中热区：点文件名**左边任意位置**（复选框列空白、图标列的图标本身）都会勾选/取消该行；
     点图标**不再下载也不再进入目录**；点行首小方块仍只切换一次（已选计数 ±1，不是 0 或 ±2）。
   - 点行手势：点文件名所在行**不应该有任何反应**（不下载、不进入目录、不重命名）；
     点名称**不再进入重命名编辑框**。
   - 下载按钮：点文件行 → 浏览器下载该文件；点文件夹行 → `#alerts` 显示打包进度，随后得到
     `<文件夹名>.zip`，解压后目录结构与手机上一致（含空子目录、中文名不乱码）。
   - 行内重命名：点某行**删除按钮左边的铅笔按钮** → 名称变成输入框且自动全选 → 改名字按 Enter
     → 页面 `#alerts` 显示「重命名成功」，列表刷新后显示新名字；按 Esc 或名字不变则什么都不做。
   - 复制下载链接：点文件行**下载按钮右边的链接图标** → `#alerts` 显示「下载链接已复制」并带出
     `http://<手机IP>:<端口>/download?path=<文件名>` → 在地址栏 `Ctrl+V` 粘出来的应是同一条地址
     → 回车后浏览器（或 IDM）直接把它当附件下载、能存盘。**端口必须与手机页面上显示的地址一致**，
     不能是写死的 8080。点**文件夹行**不应有链接图标（原版 `/download` 对目录返回 400）。
     点这个图标**不会**顺带打开文件预览弹窗。
   - 回归：拖放上传、批量移动仍与前面几条一致；目录下载**不会**清掉已勾选的项目。
   - 浏览器「查看网页源代码」：`<body>` 里有且仅有一处 `<!-- OKA-WIFI-INJECTED -->`，
     源码里不应出现独立拖放框或第二个移动弹窗。

排错对照（v1.1.3 起判据全部看功能表现 / 网页源码）：

| 现象 | 原因 | 处理 |
|---|---|---|
| 长按图标没有快捷菜单 | 插件没被注入 | 检查 `OkaWiFi.plist` 的 Bundles 过滤、确认 `dpkg -L` 里 dylib 路径与越狱类型匹配（rootless 要在 `/var/jb` 下）；装完重启 App |
| 菜单有，但蜂窝下按钮仍不出现 / 地址仍 `unknown` | 类名/符号没找到（App 版本不是 1.7.5） | 本工程的类名与偏移都按 1.7.5 反汇编得出；换版本需重新定位 `PAGE_CLASS_MANGLED` 等常量 |
| 长按没菜单项 | `didFinishLaunching` 没被 hook 到 | 确认不是从后台恢复（此时不会重走 didFinishLaunching，重启 App 即可）；确认 AppDelegate 类名 |
| 点了崩溃（`brk`） | Swift 强解包 trap（`brk #1`） | 代码已按「只有 `httpServer` 必须为真」判断，其余 6 个 outlet 是 Swift `weak`，页面没上屏时本来就该是 nil。若仍崩，抓 crash log 里 `0x100013e2x` 附近的 pc 定位到具体强解包点 |
| 能开但地址显示 `unknown` | `serverURL` hook 没生效 / 类没找到 | 直接看功能：地址文字、二维码、复制按钮应一起正确。v1.0.2 的主力是 hook `-[GCDWebServer serverURL]`；应急可直接在电脑浏览器开 `http://172.20.10.1:8080` |
| 开着连上过、切一会儿后台再回来网页打不开 | 进程被挂起 / 假死 | 无音频保活链（现行构建刻意不挂，防止抢占音频），切后台被挂起后端口即断，回前台即恢复；开着不动时的假死由 v1.6.7 自愈兜底（45s 探活 + 90s 防抖）。还打不开就走上一行的自愈排查 |
| 蜂窝下按钮还是不出现 | flags 没被改写 | 确认 prefs 的 `EnableCellular` 未被关掉；确认 App 是 1.7.5；重启 App 再试（层 2 兜底是 `viewDidLoad` / reachability 后强制显示按钮） |
| 快捷菜单点了没反应 | `gServerPort` 未清零，被误判成「已在运行」 | 已 hook `-[GCDWebServer stop]` 清零；若 App 走别的停服路径会误判，重启 App 再试 |
| 操作过一次后再点移动，仍带着上次勾选的文件 | 选中集合没随列表重建清空（v1.1.4 已修） | 确认装的是 1.1.4；控制台执行 `document.querySelectorAll('#listing .oka-checkbox:checked').length` 应为 0 |
| 点名称还是进入重命名编辑框 | `decorateRows()` 没把 `.edit` 换掉（v1.1.5 已修） | 控制台执行 `document.querySelectorAll('#listing p.edit').length`，应为 **0**；为 1 说明装的是 v1.1.4 或更早，确认包版本后强刷（Ctrl+F5） |
| 点文件夹行进不去 / 点文件行不预览 | 装的是 v1.1.6（该版把行级 handler 整个删了） | 确认包版本是 1.1.7 后强刷（Ctrl+F5）；控制台查 `document.querySelector('#oka-preview-modal')` 应存在，点 `.oka-name` 应打开预览或进入目录 |
| 点文件图标还是会下载 / 进入目录 | 捕获阶段拦截或 `pointer-events:none` 没生效 | 控制台确认 `.column-icon` 带 `oka-select-zone`、`getComputedStyle(图标按钮).pointerEvents === 'none'`；两者都对仍下载就强刷排除缓存 |
| 点文件名左边空白不选中 | `onSelectZoneCapture` 没注册 | 网页源码搜 `onSelectZoneCapture`，控制台确认 `window.__okaWiFiLoaded` 为真 |
| 找不到重命名按钮 / 它不在删除左边 | `.oka-rename` 没注入，或装的是 v1.1.5（旧版 append 到了删除右边） | 控制台查 `document.querySelectorAll('#listing .oka-rename').length` 应等于行数；每行 `lastElementChild.className` 应为 `column-delete` |
| 文件夹下载得到的 zip 少文件 / 打不开 | 某个 `GET download` 失败，或浏览器不支持 `Blob` / `TextEncoder` | 先看 `#alerts` 里的「目录下载部分失败」清单；空子目录以 `/` 结尾的 0 字节条目保留。中文名乱码时确认解压软件支持 ZIP 的 UTF-8 标志位 |
| 文件夹 ZIP 解压后是一堆散装文件，没有外层文件夹 | 装的是 v1.1.6（ZIP 里没有顶层目录条目，部分解压工具不建隐式目录） | 确认包版本是 1.1.7；用解压软件查看 ZIP 内第一条应是 `文件夹名/`。v1.1.6 的包只能自己建一个同名目录再解压进去 |
| 点文件行弹出预览但视频 / 音频播不了 | 该编码浏览器不支持（如 `mov` / `flac`），或文件过大被拒 | 预览弹窗右下角「下载原文件」到电脑播放；超过 200 MB 会直接提示用下载按钮，不会读进内存 |
| 点文件行提示「此文件类型暂不支持在线预览」 | 扩展名不在白名单（如 `.zip` / `.bin`） | 用弹窗里的「下载原文件」；可预览类型：txt/log/json/xml/csv/md 等文本、pdf、png/jpg/gif/bmp/webp/svg、mp4/m4v/webm/mov、mp3/m4a/wav/aac/ogg/flac |
| 文件夹还是和文件一个颜色 | `oka-dir-row` 或注入的 CSS 没生效 | 控制台看目录行是否有 `oka-dir-row` class；为真但颜色没变就强刷（Ctrl+F5）排除缓存 |
| 文件行没有「复制链接」按钮 | 装的是 v1.1.9 或更早；或该行是文件夹（**目录行按设计不渲染**，原版 `/download` 对目录返回 400） | 控制台查 `document.querySelectorAll('#listing tr.row-file .oka-share').length` 应等于**文件**行数（不含目录行）；为 0 说明包版本不够 |
| 点「复制链接」提示复制失败 | 当前浏览器不支持 `execCommand('copy')`，或页面没获得焦点 / 点击不是真实手势 | 按提示在反馈条里全选手动复制（那条输入框就是兜底）；确认是真实点击而非脚本触发。地址本身一定是对的——失败时给出的字符串就是 `shareURL()` 的返回值 |
| 复制出来的链接对方打不开 | 对方不在同一局域网，或本机传输已关闭 / 换了网段 | 这条地址是**内网地址**（`192.168.x.x` / `172.20.10.x`），只对同一 WiFi / 热点下的设备有效；手机切了 WiFi 或重启过 App 端口会变，重新复制一次即可 |
| 复制出来的链接端口不对 / 是写死的 8080 | 不是本插件的行为（端口取自 `location`，代码里没有字面量 `8080`） | 若看到非 `location` 来的端口，说明装的不是 v1.2.0；正常情况端口必然与手机页面顶部显示的地址一致 |
| 系统日志里还能看到 `[OkaWiFi]` | 装的不是 v1.1.3（或更早） | v1.1.3 起源码和产物里都不会有 `NSLog` / `[OkaWiFi]`；确认装的是 1.1.3 的包并重启 App |
| CI 的 Build 步骤报 `sed: rename(): No such file or directory` | 脚本里写了 GNU-only 的 `sed -i`（v1.6.6 mkdeb.sh 引入过） | macOS 自带 BSD sed 的 `-i` 必须带 backup 后缀，脚本形式直接被当后缀、rename 失败；本地 Git Bash（GNU sed）跑得通所以看不出。改成 `sed + 临时文件 + mv`（参考 `mkdeb.sh` 的 `sub_file`），并跑 `python3 devkit/check-shell.py .`（R8） |
| CI 报 `✗ dylib 缺 未开启`，但构建日志里前面明明写着「v1.6.11 导航栏开关：11 条判据 + 18/18 破坏反证通过」 | 产物指纹判据用了 `grep -a 未开启` 按 UTF-8 搜。ObjC 的 `@"未开启"` 在 Mach-O 里是 **UTF-16LE**（每个 ASCII 也带 `0x00` 高位），UTF-8 字节序列永远搜不到；而 macOS 自带 BSD grep 又没有 `-P` | **这是判据错了，不是产物缺东西。** 用 `devkit/check-dylib-fingerprint.py`（按 UTF-16LE / UTF-8 两种编码找）。记住本工程的老教训：假 FAIL 比漏报更能把人带偏，先问「是代码错了还是判据错了」 |
| CI 报 `tree 不一致：重建=eda2423... 本地=18c4c1e...` 而 `git status` 是干净的 | `push-via-api.py` 早期版本用 `open(path,"rb")` 读磁盘再上传，而工作区文件是 CRLF（`.gitattributes` 的 `text=auto`）、提交里存 LF | blob 必须从提交对象取：`git cat-file blob <sha>:<path>`。**注意 `git hash-object` 会过 eol 过滤器报 SAME**，与 API 走的原始字节不是一回事，容易误判成「文件没问题」。已修 |
| CI 的 Verify deb 步骤报 `IndentationError` 或 YAML `ScannerError` | 在 `run: \|` 里内嵌了 Python heredoc | 这两个错误互斥、无解：YAML 要缩进、Python 要顶格。校验逻辑必须外置成 `.py` 文件 |
| 蜂窝/热点下能开启，但服务器地址显示 `unknown` | `Helper.uploaderUrl` 在 `serverURL == nil` 时返回 Swift 常量 `"unknown"`（framework `0x713C` 的 `mov/movk` 立即数已确认）。前两版改 UI 控件没打中源头 | **v1.0.2 直接 hook `-[GCDWebServer serverURL]`** 返回正确 NSURL。应急仍可用电脑浏览器直接开 `http://172.20.10.1:8080` |
| 服务没在跑时地址保持空白 / `unknown` | 故意不写假地址 | 这是正确状态；v1.0.2 起端口由 `[self port]` 直取，探测不到也会采信 |
| 网页里没有复选框 / 拖了没反应 | 模板注入没生效（v1.1.1 默认外观本就与原版几乎一致，**不要拿「有没有新增面板」当判据**） | 浏览器「查看网页源代码」搜 `OKA-WIFI-INJECTED`，控制台确认 `window.__okaWiFiLoaded` 为真；再看 `#listing tr.row-file` 行首有没有 `.oka-checkbox`。源码有但页面没变 → 强刷（Ctrl+F5）排除缓存；源码没有 → 说明 `GCDWebServerDataResponse` 类没找到，确认 App 内 framework 已加载 |
| 文件夹和文件还是穿插着排 | 列表排序没生效 | 先在控制台确认 `window.__okaWiFiLoaded` 为真，再在网页源码里搜 `sortListingInPlace`；都没有说明注入层根本没加载。**首屏就乱**通常是包装 `$.ajax` 的时机被改到了 `$(document).ready()` 里（必须留在 IIFE 顶层，才能赶在原版 ready 里的 `_reload("/")` 之前）。若只有某个目录乱，把该目录 `GET list` 的原始 JSON 发来——排序只认「每项都有 `path`/`name` 字符串」的数组，结构不符会原样放过 |
| 顶部还是很空 / 上传任务框还是占地方 | `body.oka-compact` 没加上，或注入的 CSS 被缓存了 | 控制台看 `document.body.classList.contains('oka-compact')`；为真但样式没变就强刷（Ctrl+F5）。任务面板的折叠由 `setTasksExpanded(false)` 控制，若上传后明细直接展开，检查 `startUpload()` 里那行是否被删；也可直接点头部「展开 / 收起」验证切换是否可用 |
| 页面源码里出现两次 `OKA-WIFI-INJECTED` | 幂等标记失效（类方法 + 实例方法双 hook 都注入了） | 正常情况下 `OkaAugmentVariables` 会在第二次命中时直接返回原 variables。若重复，检查 `rangeOfString:@"OKA-WIFI-INJECTED"` 是否被改掉 |
| 拖入文件夹后只剩顶层文件、子目录丢了 | `create` 用 `withIntermediateDirectories:NO`，父目录不存在时整条链会失败 | 任务面板会显示每个目录的失败原因。代码已按深度升序逐级创建并对「目录已存在」做 `list` 反查；若仍失败，把任务面板的失败明细发来 |
| 导航栏上没有那颗 WiFi 开关胶囊 | 页面不是文件列表页（在 WiFi 传输页 / 设置页时按设计不挂）；或装的是 v1.6.10 及更早（该功能 v1.6.11 才有）；**或装的是 v1.6.11——那一版的守卫判据写错了，见下一行** | 先回到「我的本地文件」那一页（导航栏左侧是三条横线的那页）再看。仍在 → 打开 App 设置面板核对「插件版本」行必须是 `v1.6.18`；旧实例残留时重装并重启 App |
| **v1.6.11 装完开关完全没出现**（不崩溃、不报错、什么都没有） | `OkaInstallXferSwitch` 的守卫是 `if (!vc.navigationController) return;`。子控制器读 `navigationController` 同样返回非 nil（它会沿 `parentViewController` 往上找），于是守卫放行，item 被塞进一份**永远不会被渲染**的 `navigationItem` —— 导航栏只读 `topViewController` 的 item | 这是 v1.6.11 的已知缺陷，v1.6.12 已修：判据改为 `nav.topViewController == vc`，并补了「挂 navigationBar 本体」「挂 vc.view」两条回退。**验证方法**：连上 WiFi 传输后打开 `http://<地址>/oka-xfer`，看 `route` 字段——`A-navitem` / `B-navbar` / `C-view` 哪个生效一目了然；`calls: 0` 说明 hook 根本没跑 |
| 开关胶囊点了没反应（能看状态、就是点不开） | **v1.6.12 及更早的手势 target 是局部变量**：为了「让构造函数干净一点」单独造了个 `OkaXferTapTarget` 承载体，而 UIKit 的约定是控件**不保留** target（识别器只有弱引用），承载体出函数即释放 → 点击时目标已死，**不崩、不报错、什么都不发生**（状态显示走 ticker 另一条链路，所以只有「点」是死的） | v1.6.13 已修（target 改为胶囊自身，承载体类整个删掉）。**先用 `taps` 字段区分**：连上 WiFi 传输后打开 `http://<地址>/oka-xfer`，`taps` 一直 0 = 触摸没到胶囊（还是旧版或热区被挡住）；`taps` 在涨而 `state` 不变 = 手势到了、开关逻辑没成。若 `taps` 在涨、`state` 不变且**弹「没找到传输服务」**：那是 v1.6.13 及更早的已知缺陷——从没在 App 的 WiFi 传输页开过时启动链两条路全断（详见「功能 6」v1.6.14 小节），v1.6.14 已补第三条兜底，升版即修；兜底前留了验类，App 传输页类真找不到时仍会弹这句 |
| **第一次点胶囊就提示「没找到传输服务，请在 App 的 WiFi 传输页手动开启一次」**（去 App 手动开一次后胶囊才能正常开关） | v1.6.13 及更早的已知缺陷：从未开过传输时，启动链两条路必然同时失败——屏幕上没有传输页，无界面页的四个 Swift weak outlet 全是 nil、`OkaXferOutletsReady` 必 NO；服务实例也没创建过，`gServerInstance` 为 nil。「手动开一次就能用」只是因为开过之后这两条路才通 | **v1.6.14 已修**：`OkaXferStart` 补第三条兜底（长按菜单同一条启动链 `StartWiFiTransfer(NO)`），从未开过也能直接点开；`OkaXferOutletsReady` 守卫没动（守的是七个 `brk #1` 硬崩），只是启动分支不再被它赌死 |
| 胶囊显示「已停止」 | 服务对外报在跑但本地回环 connect 失败 = 假死（与功能 5 同一套探活口径），不是显示错误 | 点一下开关（先关后开），或直接依赖 v1.6.7 的自愈（90s 防抖）；若反复出现，多为路由器踢客户端 / Wi-Fi 漫游，考虑固定 IP 或用热点 |
| 胶囊一直显示「待连接」，但电脑上网页已经打开过 | v1.6.15 起「已连接」带 25s latch 宽限：网页**开着**时会跳到已连接并保持；浏览器关掉 / keep-alive 到期后连接归零，最迟 25s 落回待连接。若网页开着仍恒显待连接：`_activeConnections` 的口径是「已建立的 HTTP 连接」，浏览器请求结束、进入 keep-alive 空闲或页面关闭后会归零，它不等于「有电脑连着」（这是如实反映，README「功能 6」已写明限度） | 已是 v1.6.15 还恒显待连接时，打开 `http://<地址>/oka-xfer` 看 `conns` / `grace` 自证：`conns > 0` 而屏上待连接 = 显示层没接上 latch（对照 `stateHysteresis` 判据）；`conns` 恒 0 = 连接确实不在（浏览器已关 / 从未建立），不是插件的错 |
| **一进 App，别的 App 放的音乐就停** | 宿主的 `UIBackgroundModes: audio` + 启动链（GAD 广告 SDK / BNAudio）激活了 `AVAudioSession` | v1.6.16 起四个钩子拦在方法层：`setActive:YES` 假装成功不真激活、Playback/SoloAmbient/PlayAndRecord 一律改写为 Ambient。若宿主自己要播的声音也不响了（自带播放器 / 视频页），把 `AllowHostAudio` 设 YES 放行（默认拦）。连上传输后看 `http://<地址>/oka-xfer`：`audBlk` 一直 0 = 钩子没生效 |
| 点压缩包 / ipa 就默默自动解压，解压完原文件还没了 | 点文件行（网格/列表展示）实际走 Blinker 分类的 `-[FilesGridViewController collectionView:didSelectItemAtIndexPath:]`——**不是** v1.6.16/v1.6.17 以为的 FBC 方法；更多菜单走 `Blinker3` 四个解压 selector；删原文件发生在解压成功那一刻，由 `BNArchive` 解压引擎按实例 ivar `unlinkOnSuccess` 执行，不过 NSFileManager / libc 删除通道 | **v1.6.19 起弹窗挂系统层**：`-[NSOperationQueue addOperation:]`（类名恒定，不依赖任何 Blinker 主程序类），取消即 operation 不入队、原文件原地不动；原文件保住仍是三层防线（引擎 `unlinkOnSuccess=NO` + keep-set 拦删除通道 + 守删启发式）。`ArchivePrompt=false` 恢复旧行为、`KeepArchive=false` 恢复「删原件」。**装的是旧版还直解压？** 打开 `http://<地址>/oka-xfer` 按序核对：① `ver` 不是 `v1.6.20` → 升级；② `qHook=0` → 队列钩没挂上（被别的插件抢先）；③ `qSeen` 恒 0 而 `engStart` 在涨 → 该 build 绕过队列直接 start（看 `startUnconfirmed`）；④ `qExtract=0` 而 `qSeen` 在涨 → operation 认不出来；⑤ `qPrompt=0` 而 `qExtract>0` → 弹窗没弹（看 `qNoVC`）；⑥ 分不清设备 build 与我分析样本是否一致 → 看 `clsFBC/clsGrid/clsExt`；⑦ **不是每次都弹窗** → 看 `qBatchDrop`：它涨说明同批收尾被丢弃（v1.6.21 起只在**同一文件**时丢，换文件一定重弹）；⑧ **原文件还是被删** → 看 `delCalls`/`delHits`/`autoUnlinkStomped`/`autoUnlinkWasOn`：`delCalls>0 & delHits=0` = 通道走到了没拦住；`delCalls=0` = 删除根本没经过这五个通道（把值反馈，我继续挖第六通道）；`autoUnlinkStomped=false` 且 `delCalls` 在涨 = App 的 autoUnlink 开关压不动 |
| 点了胶囊没有「闪一下」的反馈 | v1.6.14 起点按即播 `okaFlashFeedback`（背景增亮 + 轻微放大 0.3s 收回）。没有即装的是 v1.6.13 及更早 —— 该版本无此动画 | 核对面板「插件版本」行；反馈动画只动胶囊自身背景 / 缩放，不碰状态圆点与文字，不会与每秒一次的状态渲染互相覆盖 |
| **连接后胶囊在已连接/待连接（或待连接/已停止）之间自动来回切换** | v1.6.14 及更早用瞬时口径，三个根因：H1 `_activeConnections` 是瞬时值，浏览器 keep-alive 空档的单帧采样就把「已连接」打回「待连接」；H2 自己的探活回环 connect 可能自计数（冒充连接）；H3 单次探活失败即判「已停止」，下次成功又画回来。详见 README「功能 6」第 ⑤ 条 | **v1.6.15 已修**：已连接 25s latch 宽限（H1）+ 连续 2 次探活失败才判已停止（H3）+ latch 时间戳只在快路径刷新（H2）。真实断开最迟 25s 落回待连接、服务器真死最迟约 4s 判已停止——这两件事**不应该**再自动来回。若仍在跳，打开 `http://<地址>/oka-xfer`：`grace` 持续被刷新而 `conns` 恒 0 = 有东西在冒充连接（宿主自身在周期 stop/start 服务），把这俩值记下来反馈，那不是显示层能修的 |
| 进出一次选择模式后开关消失 | 只挂 `viewDidLoad` 没挂 `viewWillAppear:`（`build.sh` 的 `bothHooks` 判据就是钉这个） | 确认装的是 v1.6.15 且构建未跳过闸门；跑 `python3 devkit/check-navswitch.py Tweak.xm` 应全绿 |
| **CI 编译成败都停在「诊断日志负向闸门」，报 `Tweak.xm 仍有诊断日志调用`，但源码里明明没写调用** | 这条判据在 v1.6.12 之前是 `build.sh` 里的裸 `grep -n 'NSLog'`，**连注释一起算命中**。只要在源码里写一句「产物里禁止 NSLog」的说明，整个构建就被自己的文档打停（v1.6.12 首轮 CI 三个 job 全 red 就是这么来的） | v1.6.12 已改为 `devkit/check-nolog.py`：先剥注释再查，并补上注释里早就承诺、实际没查的 `os_log` 一族与 `LOG(` 宏。**自查**：`python3 devkit/check-nolog.py Tweak.xm` 应通过；`python3 devkit/selftest-nolog.py Tweak.xm` 应输出「5 良性 + 6 破坏 + 1 剥离器退化」 |
| 点开关后 App 直接闪退（无弹窗、无异常） | 绕过了 `OkaXferOutletsReady` 守卫，撞上 App 里七个 `brk #1`（`0x100013e24..e40`）——那是硬崩，`@try` 兜不住 | 跑 `python3 devkit/check-navswitch.py Tweak.xm`：`outletGuard` 变红就是这个原因。守卫必须覆盖 `connectionView` / `qrCodeView` / `startBtn` / `ipAddress` 四个 outlet，且排在调用之前 |
| 拖放后出现两份上传 / 进度条乱跳 | 捕获阶段的 `stopPropagation` 没挡住 jQuery File Upload 在 `$(document)` 上的 drop handler | 检查是否有其它插件/浏览器扩展改写了 drag/drop；本插件的 `onDrop` 必须同时 `preventDefault()` 与 `stopPropagation()` |
| 点行末「移动」按钮还是原版那个只有路径输入框的弹窗 | 捕获阶段接管没生效（v1.1.1 仍复用原版 `#move-modal`，**弹窗长得很像原版是正常的**，判据是里面有没有「本次移动 N 项」和目录浏览） | 先在浏览器控制台确认 `window.__okaWiFiLoaded` 为真；再看源码里有没有 `onMoveButtonCapture`。若原版 handler 仍执行，会出现「弹窗立刻自动关闭 + 只发 1 个 POST move」——这是 `.off('click')` 没摘掉 `#move-confirm` 旧绑定的特征 |
| 移动完成后按钮点不动 | 故意设计：结果留在弹窗里给用户看，确认按钮保持禁用以防重复提交 | 关掉弹窗，重新点任意一行的「移动」按钮即可恢复 |
| 移动/上传后出现 `name (1).ext` 之类的副本 | 服务端 `move` 与 `upload` 都走 `_uniquePathForPath`，目标已存在时**自动改名，不覆盖也不报错** | 这是 `GCDWebUploader.m` 的真实行为，不是插件 bug；移动前确认目标目录没有同名项 |
| 批量移动全部报失败 | 目标目录不存在，或路径手填错了 | 弹窗里逐项列出失败原因。目录浏览只列 `GET list` 里真实存在的目录；手动输入路径时先确认它存在 |
| 卸载插件后长按菜单出现「开启WiFi传输」的空壳 | 菜单项由 iOS 按 App 的 bundle id 持久化，只卸载插件不会让它消失（点击也没效果：回调是插件补的） | 先在上面把开关切成「关」（或让它自动清成关）再卸载。桌面图标侧：v1.6.10 起装/卸本插件都会清理旧版注入残留，静态绿 PNG 与标记键不会残留 |
| 从 v1.6.6–v1.6.9.2 升级到 v1.6.10 后桌面还是绿的 / 多一个绿色图标 | 旧版 helper 往宿主 `.app` 注入过红染绿备选图标（Info.plist 声明 + 两张 PNG） | v1.6.10 的 postinst 安装时已自动清（`plutil -remove OkaIconInjected` + `rm` 两张 `OkaIconGreen` PNG）；没恢复就手动跑一次 uicache 或重启设备。`CFBundleAlternateIcons` 里的 `OkaIconGreen` 声明是嵌套键、plutil 删不掉，为**惰性声明**——没有再调 `setAlternateIconName` 的代码，对 iOS 无行为影响 |
| **安装 / 卸载 deb 特别慢**（v1.6.10–v1.6.12，装得越久越明显；设备上 App 装得越多越慢） | 与包体无关（这期间 deb 反而从 72KB 变小到 65–71KB）。真正的分水岭是 **v1.6.10**：清理桌面图标残留的逻辑进了 `postinst` / `prerm`——**对每个已装 App 都 fork 一次 `grep -aq` 读它的 `Info.plist`**。iOS 上起一个外部进程典型 5–15ms，设备上 100+ 个 App 就是 0.5–2 秒起，而 Sileo/Zebra 的装后脚本是**前台同步**执行的，用户直接看到「安装卡住」；本机仿真树实测（100 个 App）fork 版净耗时 43 秒量级、零 fork 版降到 100ms 内。卸载同样慢（prerm 里同一段） | v1.6.13 已修：`grep` 换成 shell 内建 `while read` + `case` 逐行扫，命中即 break，**一个进程都不 fork**，行为与原版逐行等价（grep 是行匹配，`|| [ -n "$__line" ]` 保证末行无换行结尾时不漏扫——实测与 `grep` 找的是同一份宿主）。升到 v1.6.13 即恢复 |
| 设置面板的浮动按钮又压住底部 WebDAV 页签了 | 按钮约束回退到了 bottomAnchor | 确认装的是 v1.6.9；按钮应锚在页面右上角 `btn.topAnchor`。有导航栏的页面走导航栏右侧 ⚙️，本就不占内容区 |
| 设置面板的浮动按钮压住页面顶部提示标签的文字了 | 偏移常量退回 < 56 | v1.6.8 起钉死 `constant ≥ 56`（真机复测 40 仍稍微压字）；确认装的是 v1.6.9 |
| 设置面板里「长按快捷菜单」开关不见了 | ① 设备实跑的不是新构建（旧 dylib 残留 / App 装完没杀）；② 装过别的方案（rootful+rootless 双装）导致加载的是旧副本；③ v1.6.7/v1.6.8 的渲染层缺陷：动作行超过末 4 行时超出行从栈顶整行消失（键盘弹起时高发） | 第一现场看面板 message 里的「插件版本」行：不是 v1.6.9 就先 `dpkg -l | grep com.oka.wifitweak` 核对已安装包，只保留一个；然后确认 `<App>.app` 上级的 dylib 路径只剩一份（rootful `/Library/MobileSubstrate/DynamicLibraries/`、rootless/roothide `/var/jb/Library/MobileSubstrate/DynamicLibraries/`），respring 后**从多任务划掉 App 重开**。版本行显示 v1.6.9.1 仍缺行才是代码问题，带版本号反馈；v1.6.9 起只读信息（图标三态 + 版本）已改走 message、动作栈只剩 4 行，该形态已修；v1.6.9.1 修掉「面板弹出后 alert 自动获焦重起键盘挤掉底部动作行」，若**手动点密码框**时底部行被键盘遮住，收键盘即恢复（`UIAlertController` 固有限度） |
| 开着 WiFi 传输过一会儿网页打不开，连接状态变「等待中」，关开开关就恢复 | 服务端假死：监听 socket 被系统回收 / Wi-Fi 漫游后僵住，`isRunning` 仍报 YES | v1.6.7 起 45s 周期 + 回前台自动探活自愈（本地回环实测，90s 防抖）。可 `plist` 写 `ServiceHeal=false` 关闭自愈观察旧行为 |


---

## 五、已知限制（如实说明）

1. **编译环境是 macOS，本机（Windows）无法验证真实编译。** 代码做了静态审查（括号平衡、函数定义顺序、函数指针签名与赋值、ARC 桥接配对、格式串类型）。本机已用「桩替换 `xcrun`」把 `build.sh` 三个变体从编译一路跑到打包全部 `exit=0`，并在本地用 `verify-deb.py` 把三个 deb 的 C1~C13 全部跑通；`shell` 语法、打包链路、校验判据的正反方向都已实测（v1.6.13 另跑了装期脚本仿真树：100 个 App 的容器树下新旧写法行为一致、宿主识别正确、退出码 0）。但**真正的 `clang` 编译与 `codesign` 只能在 macOS 上发生**——桩产出的 dylib 不是可运行代码，本地 deb 也**不能装到手机上**。唯一可交付产物必须来自 CI。v1.6.16 的 `dli_sbase`（不存在的 `dl_info` 成员）就是这么被抓出来的：本机全绿、CI 三 job 全红——「本机通过」从来不是「产物可用」的证据。
2. **没有后台保活，切后台端口可能失效。** 早期设想的「`AVAudioSession` Playback + 静音音频循环钉住进程」方案现行构建**不装载**（负向闸门 `devkit/check-keepalive.py` 防回流：源码与 dylib 都不得再出现 `AVAudioPlayer` / `setNumberOfLoops:` / `setVolume:` / `Happy Dreams.mp3` 四个保活专属指纹）。代价如实说明：切后台后进程若被系统挂起，端口即断、电脑网页打不开，回前台即恢复；开着传输放着不管时的假死由功能 5（v1.6.7 起 45s 回环探活 + 自动重放）兜底。
3. **`_GCDWebServerGetPrimaryIPAddress` 靠符号名 hook。** 若 App 换 GCDWebServer 版本或静态链接，符号可能找不到。这层失效**不影响 v1.0.2 的主力修复**（`serverURL` 是 ObjC 方法 hook）；只有 `GCDWebServer` 类本身找不到时才会退化到 UI 层写回。功能 2a 与功能 1 始终不受影响。
4. **地址优先级是启发式。** `bridge* > en* > pdp_ip*` 覆盖了绝大多数场景；若你同时开了 VPN 且 VPN 也建了 `bridge` 接口，可能选错；此时界面上显示的地址会不是热点网段，只能从地址本身判断（v1.1.3 起不再输出接口打分日志）。
5. **端口是 App 自己定的，插件不改。** v1.0.2 直接从 `[self port]` 读真实端口（`GCDWebServer` 公开属性）、`isRunning` 读运行状态，`stop` 时清零；不再靠猜 8080，也不再依赖 `startWithPort:` 是否被命中。端口 LISTEN 探测只保留为 UI 兜底层的补充手段。
6. **网页增强依赖电脑浏览器的 `DataTransferItem.webkitGetAsEntry()`。** Chrome / Edge / Safari 支持整个文件夹递归；不提供该 API 的浏览器会自动降级为「单文件 / 多文件」拖放上传，文件夹结构无法保留（点 `Upload Files` 选文件始终可用）。另外服务端 `create` 不递归、也不允许目标已存在，所以文件夹上传是**串行**的：先逐级建目录，再逐个传文件，大文件夹会比一次多文件选择慢。
7. **注入层依赖 `responseWithHTMLTemplate:variables:` 这条渲染路径。** 已在 1.7.5 的 `GCDWebServer` 二进制里反汇编确认（6 个 variables key 的字典 + `0x1D210` 的类方法调用）。若 App 升级换了 GCDWebServer 版本、改走别的 HTML 渲染方法，注入会静默不生效——但功能 1 / 2 完全不受影响，网页也会保持原版可用状态。
8. **「点行打开文件 → 编辑 → 保存回手机」仍不支持编辑保存；v1.1.7 起支持只读预览。** 原版服务端只有 6 个接口：`download` 是附件下载（指向目录直接 400）、`upload` 同名自动改名不覆盖，没有 inline 读取与覆盖写回。v1.1.8 由插件侧注册了第 7 个接口 `GET /oka-raw`（只读取字节，仅限上传根内，响应不带 `Content-Disposition`），v1.1.9 又加了第 8 个只读接口 `GET /oka-stat`（取目录内各条目的修改时间，供列表时间列），预览与目录 ZIP 的字节都改从这里取；**它们只读，仍然没有覆盖写回**。v1.2.0 的「复制下载链接」**没有新增任何接口**，分享的地址就是原版 `GET /download?path=`（带 `Content-Disposition: attachment`，对方浏览器 / IDM 可直接存盘、支持断点续传）——只有页面内部取字节才走 `/oka-raw`。要真正实现在线编辑，还得再注册一个 `/save` 之类能写回的 handler，属于新增写能力，未实施。目录下载因此走浏览器端 ZIP 打包（v1.1.7 起显式带顶层文件夹），超大目录会受浏览器内存限制；单个文件预览上限 200 MB，超过只给下载按钮。
9. **桌面动态图标（功能 4）已于 v1.6.10 移除，只剩旧版注入残留的清理。** v1.6.6–v1.6.9.2 的 helper 往宿主 `.app` 写过的三处里，Info.plist 顶层 `OkaIconInjected` 标记键与两张 `OkaIconGreen` PNG 由 v1.6.10 的 postinst / prerm 自动清（幂等、不阻断 dpkg）；**唯一删不掉的是 `CFBundleIcons → CFBundleAlternateIcons` 里的 `OkaIconGreen` 声明**（嵌套键 plutil 无法按 keypath 删），只能留惰性声明——没有再调 `setAlternateIconName` 的代码，无行为影响。桌面未恢复时手动 uicache 或重启设备。

---

## 六、文件清单

```
wifitweak/
├── Tweak.xm                    # 全部实现（约 3180 行，含逐条逆向依据注释；v1.6.10 已移除动态图标链，v1.6.11 新增导航栏开关）
├── OkaWiFi.plist               # CydiaSubstrate 过滤：只注入 com.blinker.documents
├── web/                        # 网页端增强前端资源（v1.1.7 起含点目录进入 / 文件预览 / 顶层文件夹 ZIP；v1.1.9 加时间列；v1.2.0 加复制下载链接）
│   ├── oka-wifi.js             # 列表排序 / 全页拖放 / 文件夹递归 / 折叠任务面板 / 复用原版移动弹窗 / 行交互 / ZIP 打包 / 时间列 / 复制下载链接
│   └── oka-wifi.css            # oka- 前缀样式 + 顶部紧凑布局 + 文件夹琥珀黄 + 选中热区 + 行内按钮 + 时间列 + 链接反馈条
├── devkit/
│   ├── build.sh                # 零 Theos 编译：资源内联 + xcrun clang + codesign + 闸门（含 v1.6.10 负向闸门：图标符号不得回流 dylib、旧文件不得回流 devkit/；v1.6.11 导航栏开关闸门 + 产物指纹；v1.6.12 诊断日志闸门改独立脚本 + 剥注释）
│   ├── mkdeb.sh                # 纯 Python 拼 ar 归档（不依赖 dpkg-deb）；postinst/prerm 清理旧版桌面动态图标注入残留（幂等，不阻断 dpkg）
│   ├── push-via-api.py         # github.com 被代理 502 时的等价推送通道（Git Data API，重建 tree sha 与本地一致才落 ref）
│   ├── gen-webassets.py        # JS/CSS -> .build/OkaWebAssets.h（含往返解码自检）
│   ├── selftest-webassets.py   # 上面这个资源闸门的自测：7 用例，证明它会失败
│   ├── check-shell.py          # 静态闸门：bash 3.2 兼容性（本地也能跑）
│   ├── selftest-shell.py       # 上面这个闸门的反证：7 用例（R8/R1 破坏 + 良性）
│   ├── check-shortcut-clear.py # v1.6.4 快捷菜单自清闸门（源码判据）
│   ├── selftest-shortcut-gate.py # 上面这个闸门的反证：7 破坏注入 + 1 良性样本
│   ├── check-hover-css.py      # v1.6.3 行悬停 CSS 闸门
│   ├── selftest-hover-gate.py  # 上面这个闸门的反证
│   ├── check-no-icon-gate.py   # v1.6.10 桌面动态图标负向闸门（源码剥注释，12 个禁用标识符，防功能回流）
│   ├── selftest-noicongate.py  # 上面那个闸门的反证：1 良性 + 7 破坏注入 + 还原复跑
│   ├── check-service-heal.py   # v1.6.7 服务假死自愈闸门（回环探活不读 isRunning / 原路重放 / 防抖 / 三触发面）
│   ├── selftest-service-heal.py # 上面这个闸门的反证：10 破坏样本 + 1 良性样本
│   ├── check-navswitch.py      # 导航栏 WiFi 传输开关闸门（挂载类/栈顶判据/回退挂法/自证接口/离开清理/outlet 守卫/幂等/文案等长/双 hook/真实连接数/定时器守卫/热区）
│   ├── selftest-navswitch.py   # 上面这个闸门的反证：34 破坏样本（精确命中判据键）+ 3 良性扰动
│   ├── check-nolog.py          # v1.6.12 诊断日志闸门（剥注释后查 NSLog / os_log 一族 / LOG 宏；剥离器先自证）
│   ├── selftest-nolog.py       # 上面这个闸门的反证：5 良性误报防护 + 6 破坏（断言行号与命中词）+ 1 剥离器退化
│   ├── check-dylib-fingerprint.py    # v1.6.11 dylib 指纹（mangled 类名 + okaApplyState + 四状态文案，中文按 UTF-16LE 找）
│   ├── selftest-dylib-fingerprint.py # 上面这个指纹判据的反证：2 良性 + 6 破坏（假 dylib，无需 SDK）
│   ├── verify-deb.py           # deb / 裸 dylib 校验（纯标准库，自己读 Mach-O）
│   ├── selftest-verify.py      # 上面这个校验器的自测：29 用例（正向 5 / 反向 24），证明它会失败
│   └── include/
│       └── substrate.h         # 最小 MSHookFunction 声明（Theos 的 vendor/include 替代）
├── .github/workflows/build.yml # 三变体矩阵 CI（不内嵌 Python heredoc）
├── legacy/                     # 旧 Theos 方案，已弃用仅作参考
│   ├── Makefile
│   ├── build-theos.sh
│   └── control
├── .gitattributes              # 锁 LF（Makefile recipe 行尾 CRLF 会让 make 报 missing separator）
├── .gitignore                  # 含 .build/ 与 .verify/
└── README.md                   # 本文件
```

### 构建产物

```
.build/
├── OkaWebAssets.h             # gen-webassets.py 生成的内联前端资源（.gitignore 忽略）
├── OkaWiFi.dylib               # 编译出的中间产物（已签名）
├── stage-<cpu>/                # 打包暂存目录
└── out/
    └── com.oka.wifitweak_<ver>_<arch>.deb   # 最终产物
```

### 可选：偏好设置

插件会读 `/var/mobile/Library/Preferences/com.oka.wifitweak.plist`，十个开关，缺省全开（v1.6.16 起多四个；唯一例外是 `AllowHostAudio` 默认 `false`——默认拦宿主音频、不让它抢会话，宿主自己的播放器不响时再手动开）：

```xml
<dict>
    <key>EnableShortcut</key>    <true/>   <!-- 功能 1：长按菜单 -->
    <key>EnableCellular</key>    <true/>   <!-- 功能 2a：蜂窝/热点可开 -->
    <key>EnableIPFix</key>       <true/>   <!-- 功能 2b：热点 IP 修正 -->
    <key>EnableWebEnhance</key>  <true/>   <!-- 功能 3：网页拖放上传 / 批量移动 -->
    <key>CopyURLOnShortcut</key> <true/>   <!-- 开启后复制地址到剪贴板 -->
    <key>ServiceHeal</key>       <true/>   <!-- 功能 5：服务假死自愈（回环探活 + 自动重放，v1.6.7） -->
    <key>BlockAudio</key>        <true/>   <!-- 功能 7：不抢占音频会话（进 App 不停别的 App 的音频，v1.6.16） -->
    <key>AllowHostAudio</key>    <false/>  <!-- 功能 7：放行宿主自己的音频（默认拦；宿主播放器不响时设 YES） -->
<key>ArchivePrompt</key>     <true/>   <!-- 功能 8：点压缩包先问是否解压（v1.6.16，v1.6.19 起挂系统层 NSOperationQueue） -->
   <key>KeepArchive</key>      <true/>   <!-- 功能 8：解压后保留原文件、引擎 unlinkOnSuccess=NO + 拦删除通道（v1.6.16，v1.6.18 引擎层收口） -->
</dict>
```

把 `EnableWebEnhance` 设为 `false` 可让网页回到原版（原 `Upload Files`、原 `Move Item` 弹窗照常可用）。

`IconSwitch` 是 v1.6.6–v1.6.9.2 桌面动态图标的开关，**v1.6.10 起已随功能废止**；旧 plist 里残留该键无任何效果（功能 4 的全部代码与 helper 已移除）。

**长按菜单项与卸载（v1.6.5）**：「开启WiFi传输」是运行时注入的**动态快捷项**，由 iOS 按 App 的 bundle id 持久化在 App 数据容器里 —— 只卸载插件而 App 不写回，它不会消失（点击也没有效果：点击回调是插件补上的，插件没了就没人处理）。

- **重装自动清（v1.6.5 起，零操作）**：插件装过又卸载后，你再装回本插件，第一次启动 App 时它会发现自己那条是「残留」（系统里有这条，但你从没表达过开关选择 —— 既没在 App 里设置过、也没手动建过 plist），于是**自动摘除它，并把长按菜单开关置为关**。装回 → 启动一次 → 残留项消失，全程不用动任何文件。只用过 v1.6.4 要手动关开关的时代，过去了。
- **长按菜单开关在哪**：WiFi 传输页**右上角的 ⚙️ 按钮**（有导航栏时是导航栏右侧的 ⚙️ 角标）→ 设置面板里有一行「长按快捷菜单：开/关（点我切换）」，点一下即时生效（不用重启 App）。这个开关存在 App 自己的偏好里，和上面说的自动清共用同一个存储，谁都不会覆盖谁。
- 想卸载插件：先在上面把开关切成「关」（或让它自动清成关），再卸载 —— 系统里不会留下空壳菜单项。插件的 prerm 还会顺手清理旧版（v1.6.6–v1.6.9.2）桌面动态图标注入残留（`plutil -remove OkaIconInjected` + 删两张 `OkaIconGreen` PNG），幂等且失败不拦 dpkg。
- v1.6.3 及以前，关开关不会写回任何数据（`if (!gEnableShortcut) return r;`），只能删掉 App 重装（会丢 App 内的数据），或不管它（空菜单项，不崩溃、不后台运行）。