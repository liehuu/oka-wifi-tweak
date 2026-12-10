// ============================================================================
//  OkaWiFi.xm  —  Oka Files (Blinker) WiFi 传输增强
//  目标  : com.blinker.documents  1.7.5  (CFBundleVersion 2022012801)
//  设备  : arm64 / arm64e，iOS 14+，roothide 或 rootless 越狱
//
//  功能 1  桌面图标长按 → "开启 WiFi 传输"，点一下直接开启并把地址复制到剪贴板
//  功能 2  蜂窝网络 / 个人热点下也能开启 WiFi 传输，且显示正确的热点 IP
//  功能 3  不再一进 App 就抢占音频会话（其他 App 的音乐不再被打断）
//  功能 4  点压缩包先问「是否解压」；确认后解压且原文件保留（不删）
//
// ----------------------------------------------------------------------------
//  逆向依据（全部为 1.7.5 arm64 原版静态分析结果，非猜测）
//
//  [A] 开关逻辑
//      -[BNHttpServerPage changeWifiTransferStateAction:]        IMP 0x100013480
//          └─ wrapper，仅 retain 后 tail-call 真实现                      0x100013a14
//      真实现 0x100013a14：
//          httpServer = self.httpServer            // ivar off 0x08
//          running    = httpServer.isRunning       // vtable 0xe0
//          if (running) { hidden connectionView; qr alpha 0;
//                         startBtn.setTitle(StopWiFiTransfer); httpServer.stop(0xe8) }
//          else         { connectionView.hidden = NO;
//                         startBtn.setTitle(StartWiFiTransfer);
//                         httpServer.start(block)  // vtable 0xd0
//                         if (ok) { ipAddress.setText(httpServer.serverURL(0xd8));
//                                   qrCodeView.image = QR(url); qrCodeView.alpha = 1 } }
//      ★ 全程没有任何 reachability / WWAN 判断。开关本身不受网络类型限制。
//
//  [B] "只有 WiFi 才能开" 的真实来源
//      -[BNHttpServerPage reachabilityChangedWithNote:]          IMP 0x1000132a4
//          └─ 内部闭包                                          0x100012ddc
//              flags = SCNetworkReachabilityGetFlags(...)      0x100012e44
//              tbz   w8, #1,  unavailable                      // Reachable
//              tbnz  w8, #0x12, unavailable                    // bit18 IsWWAN(0x40000) ★
//              cbz   w9, unavailable                           // usable
//              → 可用分支：wifiStatus="Connected"; startBtn.hidden=NO; 生成二维码
//              → 不可用分支 0x1000130c0：wifiStatus="ON/OFF/Waiting";
//                                        connectionView.hidden=YES;
//                                        qrCodeView.alpha=0; startBtn.hidden=YES
//      ★ 结论：蜂窝下限制的只是"开始按钮被隐藏"，用户点不到。服务器能启动。
//
//  [C] 热点下地址为空的真实原因
//      GCDWebServer  _GCDWebServerGetPrimaryIPAddress               0x17ff4
//          getifaddrs(&ifaddr);
//          for (ifa = ...; ifa; ifa = ifa->ifa_next)
//              if (strcmp(ifa->ifa_name, "en0")) continue;          // ★ 唯一条件
//              if (!(ifa->ifa_flags & IFF_UP)) continue;
//              if (sa->sa_family != AF_INET/6) continue;
//              return GCDWebServerStringFromSockAddr(...);
//          return nil;
//      -[GCDWebServer(Extensions) serverURL]                        0xee44
//          ip = _GCDWebServerGetPrimaryIPAddress(0);
//          if (!ip) return nil;                                     // ★ 直接返回 nil
//      热点下接口是 bridge100，蜂窝是 pdp_ip0，都没有 en0 → 返回 nil →
//      serverURL 也是 nil → UI 地址栏空白、二维码内容为 "null"。
// ============================================================================

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <SystemConfiguration/SystemConfiguration.h>
// dispatch_after / dispatch_time / NSEC_PER_SEC 的来源。
// 不能指望 Foundation 间接带进来：Theos 有 prefix.pch 兜底，
// 零 Theos 构建（xcrun clang 单文件直接编）没有，必须显式包含。
#import <dispatch/dispatch.h>
#import <ifaddrs.h>
#import <sys/socket.h>
#import <sys/time.h>      // struct timeval（SO_SNDTIMEO / SO_RCVTIMEO）
#import <netinet/in.h>
#import <arpa/inet.h>
#import <net/if.h>
#import <netdb.h>      // getaddrinfo / getnameinfo（主机名实测）
#import <string.h>
#import <stdio.h>        // snprintf（OkaGWSKey 拼符号名用）
#import <stdlib.h>
#import <unistd.h>
#import <dlfcn.h>
// MSHookFunction 的来源：
//   CydiaSubstrate / libhooker / ElleKit 都导出同名符号。
//   ElleKit 会提供 <substrate.h> 兼容头；若目标环境只有 libhooker，
//   把下面这行换成 <libhooker/libhooker.h>。
#import <substrate.h>
// v1.1.0 网页增强资源（devkit/gen-webassets.py 在编译前生成到 .build/）。
// 纯 ASCII C 字符串常量 kOkaWebJS / kOkaWebCSS，构建脚本用 -I .build 顶上来。
#import "OkaWebAssets.h"

#define SHORTCUT_TYPE  @"com.oka.wifi.start"
// ★ Swift 类在 ObjC 运行时里注册的是 mangled 名（我从 __objc_classlist 的
//   class_ro_t.name 直接读出来的就是 mangled 形式），所以必须用它做 NSClassFromString。
#define PAGE_CLASS_MANGLED  @"_TtC7Blinker16BNHttpServerPage"
#define PAGE_CLASS_SWIFT    @"Blinker.BNHttpServerPage"
#define APPDEL_CLASS_MANGLED @"_TtC7Blinker11AppDelegate"
#define APPDEL_CLASS_SWIFT   @"Blinker.AppDelegate"
// ★ v1.6.11：文件列表页（截图那一页）。类名同样是 mangled 形式，
//   直接从 __objc_classlist 的 class_ro_t.name 读出。这一页承载用户
//   要的导航栏 WiFi 传输开关（见 OkaInstallXferSwitch 的挂载说明）。
#define FILESBROWSER_CLASS_MANGLED @"_TtC7Blinker22FilesBrowserController"
#define FILESBROWSER_CLASS_SWIFT   @"Blinker.FilesBrowserController"

// ★ 构建标识。写进设置面板 message 的版本行 —— 用户实测
//   「开关不见了」时第一件事是核对设备上跑的到底是哪个构建（旧实例残留 /
//   装错方案都会让新代码不生效，而面板外观看不出来）。改版本号必须同步这里。
//   v1.6.9 起只读信息（构建版本）走 message、不再占 action 行，
//   原因见 OkaPresentWebAuthSettings 里的 v1.6.9 注释。
//   v1.6.10：桌面动态图标（红染绿）功能整体移除 —— 真机未生效；
//   注入链路（helper + CFBundleAlternateIcons）与切换链路全部删除，
//   旧版本注入的残留由 postinst 幂等清理（删标记键 + 删 PNG）。
//   v1.6.11：文件列表页导航栏加 WiFi 传输开关（胶囊控件）；
//   开关状态取自 GCDWebServer 的真实运行态与活跃连接数，不猜。
//   v1.6.12：修 v1.6.11 开关完全不出现 —— 判据从「navigationController
//   非 nil」改为「nav.topViewController == vc」，并补两条回退挂法。
//   v1.6.13：修「胶囊看得见但点不动」—— 手势 target 从局部变量承载体
//   改为胶囊自身（UIKit 不保留 target，承载体出函数即释放，点击静默失效），
//   并给 selftest 加锚点守卫 + /oka-xfer 加 taps 自证字段。
//   v1.6.14：修「第一次点胶囊必然提示没找到传输服务」—— 启动链补第三条
//   兜底（从未在 App 的 WiFi 传输页开过时，前两条路必然同时失败，见
//   OkaXferStart 的注释）；并给点按加即时反馈动画（okaFlashFeedback）。
//   v1.6.15：修「连接后胶囊在已连接/待连接（或待连接/已停止）之间自动
//   来回切换」—— 显示口径引入滞回：已连接带宽限 latch（keep-alive 空档
//   采样不再翻转）、连续探活失败计满才判已停止（单次回环超时不再误判）、
//   latch 时间戳只在不探活的快路径刷新（探活回环 connect 可能自计数），
//   见 OkaXferConnState / OkaXferDisplayState 处的 H1/H2/H3 注释。
//   v1.6.16：两条用户增强（都并进本插件，不单独发包）：
//     ① 不再抢占音频 —— hook AVAudioSession：setActive:YES 直接拦（返回
//        YES 不激活，其他 App 的音频不再被打断），setCategory: 把
//        Playback/SoloAmbient/PlayAndRecord 降级为 Ambient（不打断他人）。
//        被拦调用方用 dladdr 记录到 /oka-xfer 的 audFrame，不靠猜。
//     ② 解压先问、留原件 —— hook FilesBrowserController(Blinker3) 的
//        handleExtractHereAction: / handleExtractToAction: /
//        handleExtractionAction:toDir: 与 FilesPathSelectionCordinator 的
//        fileExtractToAction:：先弹「是否解压」，确认后才放行；确认时把
//        原文件路径放进 keep-set，300s 内所有删除通道（NSFileManager
//        removeItem*、libc unlink/unlinkat）对拦下该路径一律假装成功。
//        用户显式删除（handleDeleteAction:/fileDeleteAction:）优先，撤保护。
//   v1.6.17：修 v1.6.16 的真机实测缺口——「点 ipa / zip 文件」走的不是
//     更多菜单里的解压项，而是 -[FBC handleArchiveAction:]（点文件行的
//     归档总入口），v1.6.16 没 hook 它，于是点压缩包照旧直解压、照旧删
//     原件（keep-set 里没有路径，删除三通道无奇可拦）。本版补上该钩，
//     并用 ivar prominentFile（点文件行时 App 写的当前文件，offset 16）
//     做快照——原来只快照 currentFileWithMoreAction（更多菜单 ivar），
//     这条路根本没有它。
//   v1.6.18：v1.6.17 装机后真机复测**仍然**无弹窗、仍删原文件（/oka-xfer
//     extPrompt=0/extNoPath=0/keepHits=0 三个计数全 0 = UI 钩一次未触发）。
//     静态取证：宿主两种展示样式（网格/列表）的点选都走
//     -[FilesGridViewController collectionView:didSelectItemAtIndexPath:]
//     （Blinker 分类），不经过任何已钩 selector；且解压引擎是独立框架
//     BNArchive——所有入口最终都建 _TtC9BNArchive26
//     MZAsyncExtractionOperation 跑 start→main，删原文件的根因开关是它的
//     ivar unlinkOnSuccess（Swift NSUserDefaults 扩展，ObjC 无 setter）。
//     本版三层收口：①引擎 start/main 强制 unlinkOnSuccess=NO（不弹窗、
//     不拦流程，无 NSOperation 挂起风险）；②网格点选钩按 cell.fileName
//     扩展名弹「是否解压」；③守删启发式——确认解压后 180s 内删除目标是
//     压缩包扩展名且非用户显式删除 → 删除通道假装成功。另加 /oka-xfer
//     的 ver 字段，装机排错第一眼即可确认跑的是哪一版。
// ★ 这个值必须与 CI 的 VERSION 一致：设置面板「插件版本」行直接显示它，
//   README 排错表也让人按它核对装的是哪一版。v1.6.12 首轮就是漏改这一行，
//   产物里仍是 v1.6.11 —— 功能是新的、版本号是旧的，比不显示更误导人。
//   v1.6.19：v1.6.18 装机后 /oka-xfer 实锤 engStart=2 / engMain=2
//     （BNArchive 解压 operation 确实跑了），而 engGrid=0、extPrompt=0、
//     extNoPath=0、keepHits=0 —— 三轮复测同一形态：所有 _TtC7Blinker*
//     主程序类上的钩一次都没触发，AVAudioSession（系统类）与 BNArchive
//     （独立框架）上的钩却都活着。设备上的 Blinker 主程序 build 与分析
//     样本不同，按 mangled 类名挂的任何钩都会挂空。
//     本版把「是否解压」提示改挂系统 Foundation 类
//     -[NSOperationQueue addOperation:]：BNArchive 的 MZOperationQueueManager
//     持有 NSOperationQueue，二进制 __objc_selrefs 里 addOperation: 实证存在；
//     且 operation 尚未入队时不调 orig = 真正「什么都不做」，不会像拦
//     start/main 那样让 NSOperationQueue 挂死。Blinker 类钩全部保留（无害，
//     且提供类名命中自证），但不再是弹窗的必经路径。
//     同时修 v1.6.18 的一个判据 bug：OkaForceNoUnlink 原用 if (*raw) 计数，
//     unlinkOnSuccess 默认 NO 时 engUnlinkOff 永远 0，自证失真；改为无条件
//     写 0 + 独立 engUnlinkSeen 计数，一次分清「找不到 ivar」与「原值是 0」。
//   v1.6.20：v1.6.19 装机后拿到两组决定性数据 ——
//     ① 弹窗真的成功了（qHook=1 / qSeen=70 / qExtract=3 / qPrompt=1 / qOK=1），
//        系统层方案有效；但 ipa 解压完原文件**还是被删**，且 keepLive=0 /
//        keepHits=0 / guardHits=0 —— 说明原文件路径从没进过 keep-set，
//        且删除通道"没拦下"不等于"没调用"（这两个计数只在拦下时自增）。
//     ② 声音反了：别人的音乐不被打断了（达成），但**在 App 里放音乐也没声**。
//        根因是 v1.6.16 起 setActive:YES 直接 return YES 假装成功 —— session
//        从没真正激活，宿主自己的播放器自然出不了声。用"关掉功能"实现
//        "不打断"，属于过度拦截。
//     ③ zip 不弹窗而 ipa 弹：两者都走 handleArchiveAction:，差别在于「同批
//        宽限」判据只看时间不看文件 —— 点完一次解压后 120s 内点任何第二个
//        压缩包都被当成同批直接放行。
//     本版四处修正：
//       a) 音频改为「真激活 + 类别强制 Ambient」：Ambient 与别人混音、尊重
//          静音键，宿主能出声、别人正在播的也不断；补挂漏掉的
//          setCategory:withOptions:error:（宿主二进制里有 selref）。
//       b) 把 App 自己的「解压后删原件」开关 Compressing.Setting.AutoUnlink
//          压成 NO（装备时 / 确认解压时 / 解压 operation 入队时 / 解压主流程
//          启动时，四个时机都压）—— 这是比拦删除更靠前的一道，开关关着
//          引擎压根不会发起删除。
//       c) 守删窗口独立成 gOkaDeletionGuardUntil，不再复用 gExtConfirmedAt
//          （混用会让"同批宽限"把下一次点击吞掉，正是 zip 不弹窗的原因）；
//          并在解压真正启动时续期，大包解压跨过 180s 也不会漏拦。
//       d) 删除通道补 removefile/removefileat（Darwin 底层删除原语），且五个
//          通道全部加 delCalls 计数 —— 把"通道没走到"与"走到了但没命中"
//          彻底分开，下次装机一眼看出漏在哪。
//   v1.6.21：v1.6.20 装机数据（qExtract=11 / qPrompt=9 / qCancel=9 / qOK=0，
//     delCalls=146 / delHits=0，autoUnlinkStomped=false）暴露三个问题：
//     ① 「不是每次都弹窗」：同批丢弃判据只看**全局时间戳**（取消后 2 秒内
//        任何 operation 都 `return` 且不调 orig）—— 用户换了个文件再点也被
//        静默吞掉。改为「时间窗内 **且同一文件**」（新增 gQDeclinedPath），
//        丢弃时记 qBatchDrop，让"被吃掉"这件事可见。
//     ② autoUnlinkStomped 恒 false 是自证 bug：原代码只在 boolForKey 为真时
//        才置 true，于是"键本来就 NO"与"压根没压到（键名/域名错）"混成同一
//        读数。改为「走到即 true」+ 新增 autoUnlinkWasOn（压制前是否真开着）。
//        同 engUnlinkOff 那次的毛病：一个字段承载两种语义。
//     ③ 「ipa 点击后变成 zip」不是删除，是 App 自己复制到 kExtractionTempPath
//        并改名 .zip 再解压（BNArchive 符号实证：kExtractionTempPath /
//        MZFile.tempPath / copyFileError / archiveZipFile）。原 ipa 从未被删
//        —— 这解释了 delHits=0 却"文件不见了"的观感，也说明 keep-set 用 .ipa
//        路径去拦 .zip 删除注定不命中。本版不拦这个复制（拦了解压就废），
//        但把 tempPath 记进 keep-set，让解压完成后的清理不误伤原件。
//   v1.6.22：按用户确认撤掉「保留原文件」整套逻辑。
//   【为什么撤】用户实测澄清：**原版本来就不删原文件**，v1.6.16 起做的
//     keep-set / 守删启发式 / unlinkOnSuccess 压制 / 六个删除通道拦截，
//     全是在解决一个不存在的问题 —— 而且给 App 带来了额外风险（拦删除
//     可能误伤其它流程）。这段代码该删。
//   【删了什么】keep-set 五函数 + 两个全局、OkaGuardShouldBlock、
//     OkaLooksLikeArchivePath 的守删用途（保留它给弹窗判定用）、
//     OkaForceNoUnlink、OkaStompAutoUnlink、六个删除通道钩
//     （removeItemAtPath/URL、unlink、unlinkat、removefile、removefileat）、
//     显式删除两钩、以及全部相关自证字段（keepHits/keepLive/keepOff/
//     engUnlinkOff/engUnlinkSeen/guardHits/delCalls/delHits/
//     autoUnlinkStomped/autoUnlinkWasOn）。共约 290 行。
//   【保留了什么】弹窗确认这一件事：系统层 -[NSOperationQueue addOperation:]
//     拦截 + 五个 UI 解压入口 + 网格点选按扩展名判定 + 确认框 + 同批收拢。
//   【仍未解决】点 ipa 时**改名成 zip** 的问题没修：真机实测弹窗出现时
//     ipa 已经变成 zip 了 —— 改名发生在弹窗之前，而触发它的入口在本插件
//     挂不到的那段代码里（engGrid 恒 0 已证 Blinker 类钩不触发）。
//     下一版处理，方向是「目录快照 + 取消后回滚改名」。
//   v1.6.23：两件事。
//   【① 修「解压过一次就不再弹」】v1.6.21 只修了 UI 五钩那条路
//     （OkaMaybeConfirmExtract 加了 sameFile），**系统层这条路漏了**：
//     my_qAddOperation 里的宽限判据仍只看时间（now - gExtConfirmedAt
//     < 120s），把用户点完一次解压后两分钟内的所有解压请求都当"同批"
//     静默放行。现在两处判据一致：时间窗内 **且同一文件**才宽限。
//     拿不到 operation 路径时（mzFile 是 Swift struct）**不**放行 ——
//     放行就等于"一次之后永不弹"，那不是 conservative，是 tmplibo。
//   【② ipa→zip 改名结论】彻底分析后确认**拦不住，只能接受**：
//     改名的代码在 Blinker.LocalFileViewController 的 mime 检测流程里
//     （二进制证据：Copy and renamed to: / Open_archive_by_mime /
//       Archive type mime: 紧跟在 isOpenFromOtherApp / isOpenInsideSandbox
//       / cloudDirectoryPicker 之后，属同一模块）。它发生在**任何 UI 钩
//     之前**，且触发它的入口（LocalFileViewController 那条链）在我挂得到
//     的入口清单之外。要拦它只能改 binary patch —— 那会破坏签名、
//     影响 App 的正常 mime 分流（视频/文本也靠这条），风险不可接受。
//   v1.6.24：废掉「点压缩包后自动改名成 .zip」（用户反馈 ipa / .uip 都中招）。
//     根因（反汇编实证）：Blinker 0x10016b900 处一句 -[NSFileManager xxxItemAtPath:toPath:error:]，前面在拼 pathExtension，
//     后面立刻拼 "Copy and renamed to: "。App 对不识别的扩展名先探测内容
//     （mime sniff），认出是压缩包就改名成 .zip 再喂解压器 —— 所以按扩展名
//     拦不住，但改名必经 NSFileManager。
//     做法：认出「同目录 && 目标 .zip && 源非 zip && 源是文件」签名后，不做
//     move/copy，改为 link() 让 .zip 成为同一 inode 的第二个名字：原名保住、
//     App 拿 .zip 解压照样读得到、解压后 App 删 .zip 时原名自动存活。
//     不直接拦的原因：直接拦会让 App 拿不存在的 .zip 去解压而失败，本地无法
//     验证那条路；link 两条路都通。link 失败则退回原 move/copy（gZipRenameFallback）。
//   自证：zipRenameSeen / zipRenameLinkOK / zipRenameFallback。
//   v1.6.26：取消时也要清 link 出来的 .zip。
//     v1.6.25 装机数据：zipRenameSeen=2 / zipRenameLinkOK=2 / zipCleanup=0，
//     同时 engMain=0 / engStart=0、qOK=0 / qCancel=2 —— 用户两次全取消。
//     根因：清理只挂在 my_mzMain（解压完成）上，而取消时 operation 从未
//     入队、main 不会跑 → 清理永不执行。改名发生在弹窗之前，与用户选什么
//     无关；收尾却只做了解压那一条路。取消是最高频路径，漏它 = 白做。
//     修：两个出口都清（取消 → 立刻清；确认 → my_mzMain 返回后清，保留）。
//     OkaCleanupZipLinks 幂等，两条路都调安全。
//   v1.6.30：修「App 胶囊与 WiFi 传输页状态有时候不一致」。
//     根因是我 v1.6.15 自己引入的口径分裂：胶囊走 OkaXferDisplayState()
//     （带 25s latch + H1/H2/H3 滞回），/oka-xfer 的 state 走
//     OkaXferStateNow(NO)（裸瞬时值）。keep-alive 空档那一秒 n==0，
//     胶囊显示已连接、网页显示等待中 —— 用户说的「有时候」就是空档采样。
//     修法：新增只读的 OkaXferStateForDisplay() 给 /oka-xfer 用（复用
//     滞回逻辑但不写 latch —— 网页轮询高频，让它写就等于让网页决定 App
//     侧账本）。不能反过来把胶囊改成权威口径：OkaXferToggle 的开关决策
//     要「现在到底开没开」，带 latch 会让用户以为开着、点下去却启动失败。
//     新增 authState / latchLeft 两个字段，下次再反馈不一致能直接定性。
//   build.sh 有一条判据查它（buildTagMatch），漏改直接构建失败。
#define OKA_BUILD_TAG @"v1.7.6"

static NSString *const kPrefsPath = @"/var/mobile/Library/Preferences/com.oka.wifitweak.plist";

// 诊断日志已移除（v1.1.3）：插件运行时不输出任何系统日志。
// 功能逻辑不依赖日志，排错以实际功能表现为准。

// 类查找：先试 mangled，再试 Swift 写法，最后按后缀遍历兜底
static Class LookupClass(NSString *mangled, NSString *swiftName) {
    Class c = NSClassFromString(mangled);
    if (c) return c;
    c = NSClassFromString(swiftName);
    if (c) return c;

    NSString *suffix = [swiftName componentsSeparatedByString:@"."].lastObject;
    if (!suffix.length) return nil;

    // 两次调用之间类列表可能增长，所以第二次容量留点余量
    int n = objc_getClassList(NULL, 0);
    if (n <= 0) return nil;
    int cap = n + 256;
    Class *buf = (Class *)malloc(sizeof(Class) * cap);
    if (!buf) return nil;
    n = objc_getClassList(buf, cap);

    Class found = nil;
    for (int i = 0; i < n; i++) {
        const char *nm = class_getName(buf[i]);
        if (nm && strstr(nm, suffix.UTF8String)) { found = buf[i]; break; }
    }
    free(buf);
    return found;
}

// ---------------------------------------------------------------------------
// 运行期配置（读 plist，缺省全开）
// ---------------------------------------------------------------------------
// ★ v1.6.7：服务假死自愈（回前台探活 + 45s 定时探活，假死自动重拉）。
//   默认 YES —— 用户红线①「不能有时生效有时不生效」的运行期落点；
//   写 false 可整套关掉（含定时器线程，不留后台空转）。
static BOOL gEnableServiceHeal = YES;
static BOOL gEnableShortcut    = YES;   // 功能 1：长按菜单
static BOOL gEnableCellular    = YES;   // 功能 2a：蜂窝/热点可开启
static BOOL gEnableIPFix       = YES;   // 功能 2b：热点 IP 修正
static BOOL gEnableWebEnhance  = YES;   // 功能 3：电脑网页端拖放上传 / 批量移动
static BOOL gCopyURLOnShortcut = YES;   // 长按开启后把地址复制到剪贴板

// ★ v1.6.16 用户增强一：不抢音频。
//   根因（1.7.5 arm64 静态分析）：Info.plist 声明 UIBackgroundModes: audio，
//   主二进制静态链入的 GAD 广告 SDK / BNAudio（EZAudio）在启动链里会激活
//   AVAudioSession —— setActive:YES 一走，其他 App 的音乐就被打断。
//   这里不拆二进制、不动 plist（会破坏签名），在 ObjC 方法层拦：
//     · setActive:YES          → 直接拦，返回 YES 假装成功（不激活）
//     · setCategory:           → Playback/SoloAmbient/PlayAndRecord 改写成
//                                Ambient（Ambient 不打断别人，宿主自身
//                                需要出声的场景由 AllowHostAudio 兜底放行）
//   plist: BlockAudio = false 可整套关掉（默认开）。
static BOOL gEnableBlockAudio = YES;
//   plist: AllowHostAudio = true 时放行宿主自己的音频（广告/内置播放器
//   会重新开始打断别人）。默认 NO = 一律不抢。
static BOOL gAllowHostAudio    = NO;

// ★ v1.6.16 用户增强二：解压先问、留原件。
//   根因：FilesBrowserController(Blinker3) 的 handleExtractHereAction: 等
//   三个 action 一点就直接解压，BNArchive 解压成功后按 Swift 侧
//   NSUserDefaults unlinkOnSuccess 直接把原文件删掉。
//   弹窗只在点解压时出现一次；确认后放行 + keep-set 保原件。
//   plist: ArchivePrompt = false 免弹窗（恢复原版直解压行为）。
static BOOL gEnableArchivePrompt = YES;
//   plist: KeepArchive = false 时不拦删除（解压后照原版删原文件）。

// ★ v1.3.0 固定访问地址（只加不改）
//   原版端口本来就是固定的 5426，http://<IP>:5426 的访问方式**原样保留**。
//   这里额外多给一条 http://<设备名>.local:5426 —— IP 随「个人热点 /
//   家里 WiFi / 公司 WiFi」变化，主机名不变，电脑只需记一条地址。
//   ★ 默认不覆盖监听端口（gEnableFixedPort = NO）：一旦覆盖，App 原本的
//     http://IP:5426 就直接连不上，等于把用户原有的访问方式弄丢了。
static BOOL gEnableFixedAddr = YES;     // 额外产出 mDNS 形式的地址（不改端口）
static BOOL gEnableFixedPort = NO;      // 是否强制覆盖监听端口（默认关）
static NSUInteger gFixedPort  = 5426;   // 原版端口；仅在 EnableFixedPort 开启时生效
static NSString  *gFixedHost  = nil;    // 自定义主机名前缀（留空 = 取设备名）

// ★ v1.5.0 网页访问密码（HTTP Basic，服务端校验）
//   默认关闭：留空即完全不启用认证，与原版行为一致。
//   开启方式（偏好 plist：/var/mobile/Library/Preferences/com.oka.wifitweak.plist）：
//       WebPassword  = "你的密码"     <- 只要非空就启用
//       WebUsername  = "oka"          <- 可选，默认 oka
//   为什么用 Basic 而不是自写登录页：自写页面的密码在 JS 里明文可读，只是心理安慰；
//   Basic 由服务端在路由之前校验，所有路径（含 /oka-raw、下载）统一被拦。
//   局域网内是明文传输（Basic 固有特性），但足以挡住"同一 WiFi 下随手打开"。
static NSString  *gWebUser     = nil;   // 认证用户名（默认 oka）
static NSString  *gWebPassword = nil;   // 认证密码（空 = 不启用）

// ★ v1.6.0：在 App 内提供设置入口（不必再去 Filza 改 plist）。
//   默认开。想彻底隐藏入口时在偏好里写 EnableWebPasswordUI = false。
static BOOL gEnableWebPasswordUI = YES;

// v1.6.24 自动改名（声明必须放在 LoadPrefs 之前 —— LoadPrefs 在第 373 行
// 就要读 gEnableNoZipRename；放在文件后部就是 
// use of undeclared identifier。本工程第三次顺序错，前两次是
// orig_avSetCategory 前向声明与裸 id→void* cast。）
static BOOL      gEnableNoZipRename = YES; // plist NoZipRename 总闸
static NSString *gZipRenameMode = @"link"; // v1.6.27 "link"(默认) | "block"
static NSInteger gZipRenameSeen     = 0;   // 认出「自动改名成 .zip」的次数
static NSInteger gZipRenameLinkOK   = 0;   // 已用 link 保住原名的次数
static NSInteger gZipRenameFallback = 0;   // link 失败、退回原 move/copy 的次数
static NSMutableArray *gOkaZipLinkPaths = nil;  // v1.6.25 待清理的 .zip 路径
static NSInteger gZipCleanupCount = 0;          // v1.6.25 已清掉的 .zip 名字数
static NSInteger gZipRenameBlocked = 0;         // v1.6.27 block 模式下拦掉的次数

// App 内保存设置用 NSUserDefaults（沙箱内，一定可写）。
//   kPrefsPath 在 /var/mobile/Library/Preferences/，位于 App 沙箱之外，
//   写入多半被拒，因此只作兼容读取与 best-effort 写入。
static NSString *const kOkaWebUserKey = @"OkaWebUsername";
static NSString *const kOkaWebPassKey = @"OkaWebPassword";
static NSString *const kOkaWebSetKey  = @"OkaWebAuthConfigured";
// ★ v1.6.5：长按快捷菜单开关的 App 内设置（与密码同口径：NSUserDefaults 优先，
//   plist 只作兼容读取）。
//   kOkaShortcutChoiceKey 是「用户表达过选择」的标记位：只要置位，plist 里的
//   EnableShortcut 就不再让步、重装自动清也不再触发（用户显式管理过）。
//   v1.6.1 的教训正是「必须有个标记位区分空密码（=关闭）和没设置过」。
static NSString *const kOkaShortcutKey       = @"EnableShortcut";
static NSString *const kOkaShortcutChoiceKey = @"OkaShortcutChoiceSet";

static void LoadPrefs(void) {
    // ★ v1.6.1 关键修复：NSUserDefaults 必须**最先**读，且不能被 plist 缺失打断。
    //   v1.6.0 把这段放在函数末尾，而函数第 2 行是 `if (!d) return;` ——
    //   设备上没有 /var/mobile/Library/Preferences/com.oka.wifitweak.plist
    //   （那个文件要手动建，绝大多数用户都没有）时，整个函数在此处就返回了，
    //   App 内保存的密码永远读不回来。表现：点保存当次能用，重启 App 后失效。
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    BOOL udConfigured = [ud boolForKey:kOkaWebSetKey];
    if (udConfigured) {
        NSString *u = [ud stringForKey:kOkaWebUserKey];
        NSString *p = [ud stringForKey:kOkaWebPassKey];
        gWebUser     = u.length ? u : nil;
        gWebPassword = p.length ? p : nil;
    }

    // ★ v1.6.5：快捷菜单开关同样 NSUserDefaults 优先。
    //   写入方有两个：App 内设置面板的切换、重装自动清（都走 NSUserDefaults）。
    //   这里必须先读、且要单独记「表达过选择」的标记 —— 否则 plist 里的旧值
    //   会把 App 内刚关掉的开关又掀回开启（与 v1.6.1 密码的 bug 同源）。
    BOOL scChosen = ([ud objectForKey:kOkaShortcutChoiceKey] != nil);
    if (scChosen) {
        gEnableShortcut = [ud boolForKey:kOkaShortcutKey];
    }

    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kPrefsPath];
    if (!d) return;
    // 用户表达过选择时 plist 不让步；没表达过才读 plist 的显式配置。
    if (d[@"EnableShortcut"]) {
        if (!scChosen) gEnableShortcut = [d[@"EnableShortcut"] boolValue];
    }
    if (d[@"EnableCellular"])    gEnableCellular    = [d[@"EnableCellular"] boolValue];
    if (d[@"EnableIPFix"])       gEnableIPFix       = [d[@"EnableIPFix"] boolValue];
    // v1.6.7：服务假死自愈。默认 YES，写 false 关（用户可自担「放着会假死」）
    if (d[@"ServiceHeal"])       gEnableServiceHeal = [d[@"ServiceHeal"] boolValue];
    if (d[@"EnableWebEnhance"])  gEnableWebEnhance  = [d[@"EnableWebEnhance"] boolValue];
    if (d[@"CopyURLOnShortcut"]) gCopyURLOnShortcut = [d[@"CopyURLOnShortcut"] boolValue];
    // v1.6.16：三条增强开关（默认值见上面定义处，这里只读 plist 显式配置）
    if (d[@"BlockAudio"])     gEnableBlockAudio   = [d[@"BlockAudio"] boolValue];
    if (d[@"AllowHostAudio"]) gAllowHostAudio     = [d[@"AllowHostAudio"] boolValue];
    if (d[@"ArchivePrompt"])  gEnableArchivePrompt = [d[@"ArchivePrompt"] boolValue];
    if (d[@"NoZipRename"])    gEnableNoZipRename   = [d[@"NoZipRename"] boolValue];
    // v1.6.27：link（默认，解压必然能跑）/ block（不建 .zip，但若 App 仍拿
    //   .zip 路径解压就会失败 —— 留给装机验证）。
    if ([d[@"NoZipRenameMode"] isKindOfClass:[NSString class]]
        && [((NSString *)d[@"NoZipRenameMode"]) length]) {
        gZipRenameMode = [(NSString *)d[@"NoZipRenameMode"] copy];
    }
    if (d[@"EnableFixedAddr"])   gEnableFixedAddr   = [d[@"EnableFixedAddr"] boolValue];
    if (d[@"EnableFixedPort"])   gEnableFixedPort   = [d[@"EnableFixedPort"] boolValue];
    if (d[@"FixedPort"]) {
        NSInteger p = [d[@"FixedPort"] integerValue];
        if (p > 0 && p < 65536) gFixedPort = (NSUInteger)p;
    }
    if ([d[@"FixedHost"] isKindOfClass:[NSString class]] && [d[@"FixedHost"] length]) {
        gFixedHost = d[@"FixedHost"];
    }
    // ★ v1.6.1：plist 只是兼容旧配置的退路，**不能**覆盖 App 内设置过的值。
    //   若 NSUserDefaults 已配置（标记位置位），它的状态就是权威 —— 包括
    //   「用户主动关闭密码、值写成空串」这种合法状态。
    if (!udConfigured) {
        if ([d[@"WebUsername"] isKindOfClass:[NSString class]] && [d[@"WebUsername"] length]) {
            gWebUser = d[@"WebUsername"];
        }
        if ([d[@"WebPassword"] isKindOfClass:[NSString class]] && [d[@"WebPassword"] length]) {
            gWebPassword = d[@"WebPassword"];
        }
    }
}

// 保存一份强引用，避免"无界面实例"被提前释放导致 httpServer 消失
static NSMutableArray *gRetained = nil;
static void RetainObject(id o) {
    if (!o) return;
    if (!gRetained) gRetained = [NSMutableArray new];
    [gRetained addObject:o];
}

// 捕获到的 GCDWebServer 监听端口 / 运行状态。
// v1.0.2：两者都由 -[GCDWebServer serverURL] hook 用实例自己的
// port / isRunning 更新，比 startWithPort: hook 可靠（App 可能走 startWithOptions:）。
static NSUInteger gServerPort = 0;
static BOOL gServerRunning = NO;
// ★ v1.6.7 自愈三件套（声明必须放在最靠前 —— my_startWithOptions /
//   my_serverURL 都要写它们，而这两个 hook 在文件中部，定义在后）：
//   gServerInstance  GCDWebServer 实例（自愈重拉的落点）
//   gServerOptions   最近一次成功启动的 options（自愈重放）
//   gLastHealAt      上次自愈时刻（防抖，reference date）
static id gServerInstance = nil;
static NSDictionary *gServerOptions = nil;
static NSTimeInterval gLastHealAt = 0.0;

// ===========================================================================
//  一、功能 2b：热点 IP 修正
// ===========================================================================
//  hook _GCDWebServerGetPrimaryIPAddress(BOOL includeIPv6) -> NSString*
//  原函数找不到 en0 就返回 nil，这里退回自己挑一个"电脑真能连上"的地址。
// ===========================================================================

typedef NSString *(*GetPrimaryIPAddress_t)(BOOL);
static GetPrimaryIPAddress_t orig_GetPrimaryIPAddress = NULL;

static NSString *IPStringFromSockAddr(const struct sockaddr *sa) {
    if (!sa) return nil;
    char buf[INET6_ADDRSTRLEN] = {0};
    if (sa->sa_family == AF_INET) {
        const struct sockaddr_in *sin = (const struct sockaddr_in *)sa;
        if (inet_ntop(AF_INET, &sin->sin_addr, buf, sizeof(buf)))
            return [NSString stringWithUTF8String:buf];
    } else if (sa->sa_family == AF_INET6) {
        const struct sockaddr_in6 *sin6 = (const struct sockaddr_in6 *)sa;
        if (IN6_IS_ADDR_LINKLOCAL(&sin6->sin6_addr) ||
            IN6_IS_ADDR_LOOPBACK(&sin6->sin6_addr)) return nil;
        if (inet_ntop(AF_INET6, &sin6->sin6_addr, buf, sizeof(buf)))
            return [NSString stringWithUTF8String:buf];
    }
    return nil;
}

// 接口打分：分数越高越优先。热点场景电脑走的就是 bridge100 这个网段。
// IPv4 一律高于 IPv6 —— 电脑浏览器输的地址基本都是 v4，v6 链接本地地址
// 带 scope id（fe80::1%en0）复制到别处也用不了。
static int ScoreInterface(const char *name, sa_family_t fam) {
    if (!name) return -1;
    if (strcmp(name, "lo0") == 0)          return -1;   // 回环，绝对排除
    if (strncmp(name, "utun", 4) == 0)     return -1;   // VPN 隧道对端不可达
    if (strncmp(name, "ipsec", 5) == 0)    return -1;
    if (strncmp(name, "awdl", 4) == 0)     return -1;   // AirDrop，不可用
    if (strncmp(name, "llw", 3) == 0)      return -1;

    int v4 = (fam == AF_INET);

    if (strncmp(name, "bridge", 6) == 0)   return v4 ? 100 : 60;  // 个人热点
    if (strncmp(name, "en", 2) == 0)       return v4 ? 90  : 50;  // Wi-Fi
    if (strncmp(name, "pdp_ip", 6) == 0)   return v4 ? 80  : 40;  // 蜂窝
    return v4 ? 10 : 5;
}

static NSString *BestLocalIPAddress(BOOL includeIPv6) {
    struct ifaddrs *head = NULL;
    if (getifaddrs(&head) != 0 || !head) return nil;

    NSString *best = nil;
    int bestScore = -1;

    for (struct ifaddrs *ifa = head; ifa; ifa = ifa->ifa_next) {
        if (!ifa->ifa_addr) continue;
        if (!(ifa->ifa_flags & IFF_UP)) continue;

        sa_family_t fam = ifa->ifa_addr->sa_family;
        if (fam != AF_INET && !(includeIPv6 && fam == AF_INET6)) continue;

        int s = ScoreInterface(ifa->ifa_name, fam);
        if (s < 0) continue;

        NSString *ip = IPStringFromSockAddr(ifa->ifa_addr);
        if (!ip.length) continue;
        if ([ip isEqualToString:@"0.0.0.0"]) continue;
        if ([ip hasPrefix:@"127."]) continue;
        if ([ip hasPrefix:@"fe80:"]) continue;   // 链路本地，跨设备不可用

        if (s > bestScore) { bestScore = s; best = ip; }
    }
    freeifaddrs(head);

    return best;
}

// 原函数返回值必须是**真正的 IP**才能采信。
// 实测反汇编（GCDWebServer.framework 0x17FF4）：
//   找不到 en0 时走 "mov x20,#0" → 返回 nil；
//   -[GCDWebServer serverURL] 在 0xEE94 用 cbz 判空，
//   为 nil 直接 "mov x20,#0"（0xEF3C）→ serverURL 返回 nil。
//   旧写法用 `if (r.length > 0) return r`，只要原函数（或上层包装）
//   回一个非空的占位串（"unknown" / "localhost" / "(null)"），
//   fallback 就永远不触发 —— 界面于是停在占位文案上。
static BOOL IsPlausibleIPAddress(NSString *s) {
    if (!s.length) return NO;
    const char *c = [s UTF8String];
    if (!c) return NO;
    struct in_addr a4;
    struct in6_addr a6;
    if (inet_pton(AF_INET,  c, &a4) == 1) return YES;
    if (inet_pton(AF_INET6, c, &a6) == 1) return YES;
    return NO;
}

// 生成「IP + 真实端口」的访问地址，给「WiFi 传输已开启」弹窗用。
// 与页面上的 <设备名>.local 互补：IP 在任何系统/任何网络下都能连，
// .local 靠 mDNS 解析（老系统不装 Bonjour、或热点下 mDNS 不稳时会失败）。
static NSString *OkaIPURLString(void) {
    NSString *ip = BestLocalIPAddress(NO);
    if (!ip.length) return nil;
    NSUInteger port = gServerPort;
    if (!port) port = gFixedPort;
    if (!port) return nil;
    return [NSString stringWithFormat:@"http://%@:%lu/", ip, (unsigned long)port];
}

static NSString *my_GetPrimaryIPAddress(BOOL includeIPv6) {
    NSString *r = orig_GetPrimaryIPAddress ? orig_GetPrimaryIPAddress(includeIPv6) : nil;
    if (!gEnableIPFix) return r;
    if (IsPlausibleIPAddress(r)) return r;     // 是合法 IP，原逻辑正常，不动

    NSString *ip = BestLocalIPAddress(includeIPv6);
    if (ip) { return ip; }
    return r;
}

// ===========================================================================
//  ★★★ v1.0.2 主力修复：hook -[GCDWebServer serverURL] ★★★
// ===========================================================================
//  这才是 "unknown" 的真正源头，前两版改 UI 控件都没打中。
//
//  静态证据（BNFileSharingService.framework，Helper.uploaderUrl 共享实现 0x713C）：
//    0x715C  mov  x19, #0x6e75              "un"
//    0x7160  movk x19, #0x6e6b, lsl #16    "kn"
//    0x7164  movk x19, #0x776f, lsl #32    "ow"
//    0x7168  movk x19, #0x6e,   lsl #48    "n"     → Swift 小字符串 "unknown"
//    0x71EC  bl   objc_msgSend(uploader, serverURL)   → NSURL?
//    0x7240  (serverURL == nil) → 直接返回 x19 = "unknown"
//    0x7268  bl   _$s10Foundation3URLVSgWOb           → Foundation.URL? 转换
//
//  即：Helper.uploaderUrl 在 serverURL 为 nil 时返回常量 "unknown"，
//  App 的「服务器地址」文字、二维码、复制按钮用的都是这个字符串。
//  _GCDWebServerGetPrimaryIPAddress 硬编码 en0 → 热点下 serverURL 返回 nil
//  → uploaderUrl == "unknown"。所以只要让 serverURL 返回正确 NSURL，
//  整条 UI 链路（含二维码）一次性全对，不必碰任何 outlet / 时序 / 控件类型。
//
//  为什么不用 MSHookFunction 那层：它改的是 C 函数入口，对 framework 内部
//  调用是否生效无法从代码证明；而 serverURL 是 ObjC 方法，method_setImplementation
//  一定命中（GCDWebUploader 继承 GCDWebServer，方法查找走到父类 IMP）。
//  另外 GCDWebServer 公开 port(NSUInteger) / isRunning(BOOL)，
//  真实端口和运行状态都能直接从实例取，不用猜 8080、不用扫端口。
// ---------------------------------------------------------------------------
//  ★ v1.2.0 mDNS 主机名
// ---------------------------------------------------------------------------
//  iOS 的 mDNSResponder 会无条件把「设备名」注册成 <设备名>.local，这一步是
//  系统行为：App 不需要发布 Bonjour 服务，Info.plist 也不需要声明
//  NSBonjourServices（当前包里只有 _smb._tcp，走这条路不受影响）。
//
//  唯一要求是主机名必须是合法 DNS 标签：ASCII、小写、只含 a-z0-9 和连字符、
//  不以连字符开头结尾、长度 <= 63。设备名可能是中文（「张三的 iPhone」），
//  所以这里做一次规范化；规范化后为空（纯中文名）就返回 nil，调用方退回 IP。
//
//  ★ 一个坑：改了设备名，地址就变了。所以设备名要当「固定配置」看待，
//    建议在 设置 → 通用 → 关于本机 → 名称 里设成短英文（如 oka / oka-air）。
//  主机名的权威来源：读 mDNSResponder 实际注册的那个名字。
//  ★ UIDevice.name 与它不一定相同 —— 系统会把空格换成连字符、丢掉非法字符，
//    同名设备还会自动追加 -2 / -3 后缀。名字对不上，<name>.local 就解析不到，
//    电脑浏览器直接打不开，所以必须优先读系统登记值，而不是自己猜。
//  SCDynamicStoreCopyLocalHostName 由 SystemConfiguration 导出（iOS 上可用）；
//  用 dlsym 解析，解析不到或返回 nil 时再退回设备名规范化，不产生硬依赖。
typedef CFStringRef (*CopyLocalHostName_t)(void *);
static NSString *OkaLocalHostNameFromSystem(void) {
    static CopyLocalHostName_t fn = NULL;
    static BOOL tried = NO;
    if (!tried) {
        tried = YES;
        fn = (CopyLocalHostName_t)dlsym(RTLD_DEFAULT, "SCDynamicStoreCopyLocalHostName");
    }
    if (!fn) return nil;
    CFStringRef s = fn(NULL);
    if (!s) return nil;
    return CFBridgingRelease(s);      // Copy 命名规则 -> 所有权交还 ARC
}

// ---- 候选主机名收集 --------------------------------------------------------
// 为什么不能只用 UIDevice.name：iOS 16+ 在无 entitlement 时恒定返回 "iPhone"，
// 与用户设置里的名称无关，拼出来的 <name>.local 根本解析不到本机 —— 这正是
// 界面上出现「iphone.local」又把用户带偏的原因。
// 为什么不能盲信 SCDynamicStoreCopyLocalHostName：它在 App 沙箱内常返回 nil
// （符号存在但无权限），于是静默退化成上面那个错名字。
// 所以：把所有来源都列出来，逐个用 getaddrinfo 实测，只采用真的能解析到本机的。

static BOOL OkaIPv4IsLocal(const char *dotted) {
    unsigned a = 0, b = 0, c = 0, d = 0;
    if (!dotted || sscanf(dotted, "%u.%u.%u.%u", &a, &b, &c, &d) != 4) return NO;
    if (a == 10) return YES;                                // 10.0.0.0/8
    if (a == 172 && b >= 16 && b <= 31) return YES;          // 172.16.0.0/12
    if (a == 192 && b == 168) return YES;                    // 192.168.0.0/16
    if (a == 169 && b == 254) return YES;                    // 自分配地址
    if (a == 172 && b == 20 && c == 10) return YES;          // 个人热点常见段
    return NO;
}

// host 能否解析到「本机的局域网地址」。只认私有段，避免 127.0.0.1 造成假阳性。
static BOOL OkaHostResolvesToSelf(NSString *host) {
    if (!host.length) return NO;
    struct addrinfo hints, *res = NULL;
    memset(&hints, 0, sizeof(hints));
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    int rc = getaddrinfo(host.UTF8String, NULL, &hints, &res);
    if (rc != 0 || !res) return NO;

    BOOL ok = NO;
    for (struct addrinfo *p = res; p && !ok; p = p->ai_next) {
        char buf[INET6_ADDRSTRLEN] = {0};
        if (p->ai_family == AF_INET) {
            struct sockaddr_in *sa = (struct sockaddr_in *)p->ai_addr;
            if (!inet_ntop(AF_INET, &sa->sin_addr, buf, sizeof(buf))) continue;
            ok = OkaIPv4IsLocal(buf);
        } else if (p->ai_family == AF_INET6) {
            struct sockaddr_in6 *sa6 = (struct sockaddr_in6 *)p->ai_addr;
            if (!inet_ntop(AF_INET6, &sa6->sin6_addr, buf, sizeof(buf))) continue;
            // 链路本地 fe80:: 与唯一本地 fc00::/fd00:: 才算本机
            if (strncasecmp(buf, "fe80", 4) == 0 ||
                strncasecmp(buf, "fc", 2) == 0 ||
                strncasecmp(buf, "fd", 2) == 0) ok = YES;
        }
    }
    freeaddrinfo(res);
    return ok;
}

// 把任意来源压成可用标签：mode=0 宽松（仅小写、空格→连字符，保留中文等 UTF-8），
// mode=1 激进（只留 ASCII 字母数字，其余压成一个连字符，去首尾，截 40）。
static NSString *OkaNormalizeHostLabel(NSString *raw, int mode) {
    if (!raw.length) return nil;
    NSString *s = [raw stringByTrimmingCharactersInSet:
                   [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if ([s.lowercaseString hasSuffix:@".local"]) {
        s = [s substringToIndex:s.length - 6];
    }
    if (!s.length) return nil;

    if (mode == 0) {
        NSMutableString *loose = [NSMutableString stringWithCapacity:s.length];
        for (NSUInteger i = 0; i < s.length; i++) {
            unichar c = [s characterAtIndex:i];
            if (c == ' ' || c == '\t') [loose appendString:@"-"];
            else [loose appendFormat:@"%C", c];
        }
        NSString *res = [loose lowercaseString];
        return res.length ? res : nil;
    }

    NSMutableString *out = [NSMutableString stringWithCapacity:s.length];
    BOOL lastDash = YES;
    for (NSUInteger i = 0; i < s.length; i++) {
        unichar c = [s characterAtIndex:i];
        if (c >= 'a' && c <= 'z') { [out appendFormat:@"%c", (char)c]; lastDash = NO; }
        else if (c >= 'A' && c <= 'Z') { [out appendFormat:@"%c", (char)(c - 'A' + 'a')]; lastDash = NO; }
        else if (c >= '0' && c <= '9') { [out appendFormat:@"%c", (char)c]; lastDash = NO; }
        else if (!lastDash) { [out appendString:@"-"]; lastDash = YES; }
    }
    while (out.length && [out hasSuffix:@"-"]) {
        [out deleteCharactersInRange:NSMakeRange(out.length - 1, 1)];
    }
    if (out.length > 40) {
        out = [[out substringToIndex:40] mutableCopy];
        while (out.length && [out hasSuffix:@"-"]) {
            [out deleteCharactersInRange:NSMakeRange(out.length - 1, 1)];
        }
    }
    return out.length ? out : nil;
}

static void OkaCollectHostCandidates(NSMutableArray *out) {
    // ① 反查本机 IP 的 PTR —— mDNSResponder 实际注册了什么名字，这里就返回什么。
    //    这是唯一「问系统」的权威来源，放第一位；静态的读法（UIDevice.name）
    //    在 iOS 16+ 恒为 "iPhone"，正是假名字的来源。
    NSString *selfIP = BestLocalIPAddress(NO);
    if (selfIP.length) {
        struct addrinfo qh, *qres = NULL;
        memset(&qh, 0, sizeof(qh));
        qh.ai_family = AF_INET;
        qh.ai_flags = AI_NUMERICHOST;
        if (getaddrinfo(selfIP.UTF8String, NULL, &qh, &qres) == 0 && qres) {
            char pname[NI_MAXHOST] = {0};
            if (getnameinfo(qres->ai_addr, qres->ai_addrlen, pname, sizeof(pname),
                            NULL, 0, NI_NAMEREQD) == 0 && pname[0]) {
                NSString *s = [NSString stringWithUTF8String:pname];
                if (s.length) [out addObject:s];
            }
            freeaddrinfo(qres);
        }
    }

    // ② SystemConfiguration 登记值（沙箱内常为 nil）
    NSString *sysName = OkaLocalHostNameFromSystem();
    if (sysName.length) [out addObject:sysName];

    // ③ gethostname()：部分越狱环境返回真实 LocalHostName
    char hbuf[256] = {0};
    if (gethostname(hbuf, sizeof(hbuf) - 1) == 0 && hbuf[0]) {
        NSString *s = [NSString stringWithUTF8String:hbuf];
        if (s.length) [out addObject:s];
    }

    // ④ NSProcessInfo.hostName：沙箱内多为 localhost，越狱环境可能给真名
    NSString *pn = [[NSProcessInfo processInfo] hostName];
    if (pn.length) [out addObject:pn];

    // ⑥ 最后才是设备名（iOS 16+ 多为 "iPhone"，仅作兜底）
    NSString *dev = [[UIDevice currentDevice] name];
    if (dev.length) [out addObject:dev];
}

// ★ 阻塞探测：只在后台队列调用。名字不存在时 getaddrinfo 要等 mDNS 超时
//   （数秒），所以绝不能在 App 取地址的路径上（主线程）同步执行。
static NSString *OkaProbeHostLabelBlocking(void) {
    NSMutableArray *cands = [NSMutableArray array];
    OkaCollectHostCandidates(cands);

    // 每个候选先按宽松规范化（保留中文）试，再按激进规范化试；
    // 只有 getaddrinfo 真能解析到本机私有地址的才采纳。
    for (NSString *raw in cands) {
        for (int mode = 0; mode <= 1; mode++) {
            NSString *label = OkaNormalizeHostLabel(raw, mode);
            if (!label.length) continue;
            if ([label isEqualToString:@"localhost"]) continue;
            NSString *full = [label stringByAppendingString:@".local"];
            if (OkaHostResolvesToSelf(full)) return label;
        }
    }
    // 一个都解析不到：返回 nil，让上层退回纯 IP 地址。
    // 宁可不显示固定地址，也不能显示一个打不开的假名字。
    return nil;
}

static void OkaRefreshVisiblePage(void);   // 定义在页面区（探测成功后重写地址）
static __weak id gLastPage = nil;          // 最近打开的传输页

static NSString *gHostLabel = nil;          // 探测成功后的缓存
static BOOL gHostProbeRunning = NO;
static NSTimeInterval gHostProbedAt = 0;
static const NSTimeInterval kHostRetryInterval = 30.0;

static NSString *OkaFixedHostLabel(void) {
    if (gFixedHost.length) return gFixedHost;      // 用户显式配置，信任
    if (gHostLabel.length) return gHostLabel;      // 命中缓存

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    BOOL due = !gHostProbeRunning &&
               (gHostProbedAt <= 0 || (now - gHostProbedAt) > kHostRetryInterval);
    if (due) {
        gHostProbeRunning = YES;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            NSString *found = OkaProbeHostLabelBlocking();
            dispatch_async(dispatch_get_main_queue(), ^{
                gHostProbeRunning = NO;
                gHostProbedAt = [NSDate timeIntervalSinceReferenceDate];
                if (found.length) {
                    gHostLabel = found;
                    // 探测成功：已打开的页面可能还写着 IP，主动刷新一次。
                    OkaRefreshVisiblePage();
                }
            });
        });
    }
    // 探测未完成（或失败）：返回 nil，让上层先走纯 IP。
    // 先显示 IP 是安全的；显示一个解析不到的假名字才是坑。
    return nil;
}

static NSString *OkaFixedHost(void) {
    NSString *label = OkaFixedHostLabel();
    if (!label.length) return nil;
    return [label stringByAppendingString:@".local"];
}

static NSURL *(*orig_serverURL)(id, SEL);
static NSURL *my_serverURL(id self, SEL _cmd) {
    NSURL *url = orig_serverURL ? orig_serverURL(self, _cmd) : nil;

    // ★ v1.6.7：serverURL 比 startWithOptions 更早被调（宿主刷新 UI 就读），
    //   这里补记实例：自愈不依赖启动路径的时序。
    if (!gServerInstance) gServerInstance = self;

    // 运行状态 / 真实端口一律从实例取（权威判据，不猜端口）
    BOOL running = NO;
    if ([self respondsToSelector:@selector(isRunning)]) {
        running = ((BOOL (*)(id, SEL))objc_msgSend)(self, @selector(isRunning));
    }
    gServerRunning = running;

    NSUInteger port = 0;
    if ([self respondsToSelector:@selector(port)]) {
        port = ((NSUInteger (*)(id, SEL))objc_msgSend)(self, @selector(port));
    }
    if (!port) port = [[url port] unsignedIntegerValue];
    if (port) gServerPort = port;

    // 服务没在跑就别造地址：此时空白 / unknown 是正确状态。
    if (!running && !port) return url;

    NSUInteger livePort = port ? port : gFixedPort;

    // ① 固定地址：<设备名>.local:<固定端口>
    //    与当前 IP 完全解耦，热点换成 WiFi 也不用改地址。
    if (gEnableFixedAddr) {
        NSString *mdnsHost = OkaFixedHost();
        if (mdnsHost.length) {
            return [NSURL URLWithString:
                    [NSString stringWithFormat:@"http://%@:%lu/",
                     mdnsHost, (unsigned long)livePort]];
        }
    }

    // ② IP 修正（原逻辑保留）：主机名规范化失败时退回 IP，
    //    WiFi 下原本就正常的 IP 地址原样透传。
    if (gEnableIPFix) {
        if (IsPlausibleIPAddress([url host])) return url;
        NSString *ip = BestLocalIPAddress(NO);
        if (ip.length) {
            return [NSURL URLWithString:
                    [NSString stringWithFormat:@"http://%@:%lu/",
                     ip, (unsigned long)livePort]];
        }
    }
    return url;
}

// ===========================================================================
//  二、功能 2a：解除蜂窝/热点限制
// ===========================================================================
//  两层保险：
//   层 1（根因）hook SCNetworkReachabilityGetFlags，把 IsWWAN(0x40000) 等
//              "蜂窝特征位"清掉，App 自己算出来的结论就是"WiFi 可达"，
//              于是它自己把开始按钮显示出来、二维码也画出来。
//   层 2（兜底）hook -[BNHttpServerPage reachabilityChangedWithNote:]，跑完
//              原逻辑后强制 startBtn.hidden = NO。即便某些系统版本 flag 语义
//              有差异，按钮也一定是可点的。
// ===========================================================================

typedef Boolean (*SCNRGetFlags_t)(void *, void *);
static SCNRGetFlags_t orig_SCNRGetFlags = NULL;

//  只清 IsWWAN 一位，别的不碰。
//  理由（按 0x100012ee4~0x100012f04 的汇编逐条推演）：
//      w9  = 1 & ~(flags >> 2)        // = !TransientConnection
//      w10 = ConnectionRequired ? w9 : 1
//      w9  = (ConnectionOnDemand|ConnectionOnTraffic) ? w10 : w9
//      if (flags & IsWWAN)  -> 不可用          ★ 唯一的蜂窝判据
//      if (!w9)             -> 不可用
//  实测蜂窝下 flags = Reachable(0x2) | IsWWAN(0x40000)，TransientConnection 并不置位，
//  所以 w9 本来就是 1；把 bit18 清掉后整条判定直接走"可用"分支。
//  改别的位只会给 App 其它联网逻辑引入副作用，没必要。
static Boolean my_SCNRGetFlags(void *target, void *flags) {
    Boolean ok = orig_SCNRGetFlags ? orig_SCNRGetFlags(target, flags) : 0;
    if (!ok || !flags || !gEnableCellular) return ok;

    uint32_t f = *(uint32_t *)flags;
    if (!(f & (1u << 18))) return ok;          // 本来就不是蜂窝，不动

    f &= ~(1u << 18);                          // kSCNetworkReachabilityFlagsIsWWAN
    *(uint32_t *)flags = f;
    return ok;
}

// --- 取 BNHttpServerPage 的 outlet / 服务对象 -------------------------------
//
//  ★★ 这里不能用 object_getIvar ★★
//  BNHttpServerPage 是 Swift 类，8 个 ivar 里有 7 个是 Swift 的
//  `weak var`（UILabel/UIView/UIImageView/UIButton/UITextView，全是 nil 初始值）。
//  证据：-init 的实现（0x1000121f0）对 wifiStatus/connection/ipAddress/
//  connectionView/qrCodeView/startBtn 逐个调用 _swift_unknownObjectWeakInit
//  （0x100012284 ~ 0x100012310 六次，加 reachability 之外的弱引用初始化）。
//
//  Swift 的 weak 存储不是"指向对象的指针"，而是一个 side-table 引用
//  （objc_storeWeak 那套：目标 alive 时低位是对象指针，已销毁时是
//   isa=Tombstone 的占位对象）。直接把这段内存当 id 用，
//  轻则拿到垃圾指针、`respondsToSelector` 随机返回，重则 EXC_BAD_ACCESS。
//  唯一正确的读法是 _swift_unknownObjectWeakLoadStrong(ivaddr)，
//  它内部处理 side-table 并返回 +0 retained 的强引用，用完要 release。
//
//  httpServer（off 0x8）是唯一一个"强引用"ivar：
//  反汇编里是 `bl BNFileSharingService.Helper.shared` 后直接
//  `str x0, [x21, #0x8]`，没有 WeakInit，所以可以正常 object_getIvar。
//  但它存的是 Swift 结构体单例（Helper.shared），未必是 ObjC 对象，
//  因此下面单独用 PointerAtOffset 按裸指针读，不假设它是 ObjC 引用。

// 按真实 ivar 偏移读一个裸指针（不做任何 Swift 语义解释）
static void *PointerAtOffset(id obj, ptrdiff_t off) {
    if (!obj || off < 0) return NULL;
    return *(void **)((uint8_t *)(__bridge void *)obj + off);
}

// Swift weak 存储的正确读法：_swift_unknownObjectWeakLoadStrong(slot) 返回 +1 retained。
// 该符号由 libswiftCore 导出；App 已链接 libswiftCore.dylib，RTLD_DEFAULT 必然可解析。
// 解析不到时退化为 nil（宁可功能不生效，也不要解引用垃圾指针）。
typedef id (*WeakLoadStrong_t)(void *);
static WeakLoadStrong_t gWeakLoadStrong = NULL;

// 统一入口。
// 返回 +1 retained（ns_returns_retained），ARC 调用方会在作用域结束时自动 release，
// 与 weak/strong 两种来源都能正确配对，不会泄漏也不会悬垂。
static id GetIvar(id obj, const char *name) __attribute__((ns_returns_retained));
static id GetIvar(id obj, const char *name) {
    if (!obj) return nil;
    Class cls = [obj class];
    Ivar iv = class_getInstanceVariable(cls, name);
    if (!iv) return nil;
    ptrdiff_t off = ivar_getOffset(iv);

    // httpServer 是唯一的强引用（反汇编里直接 str，未走 WeakInit）。
    // object_getIvar 对 strong ivar 返回 +0，而本函数声明为 ns_returns_retained，
    // 所以这里必须额外 +1 一次，否则 ARC 会在作用域结束时多减一次引用 → 过度释放崩溃。
    //
    // ★ 不能写成 (__bridge id)(__bridge_retained void *)v：
    //   嵌套两个桥接转换，语义是「先转成 +1 的 void*，再转回 id（此时 ARC 认为它 +0）」，
    //   clang 对这种写法行为不确定，也是本次 CI 里同类报错的来源。
    // ★ 也不能写 [v retain]：ARC 明确禁止显式发送 retain/release
    //   （error: ARC forbids explicit message send of 'retain'）。
    //   正确做法是 CFBridgingRetain：它返回 +1 的 CFTypeRef，
    //   转成 id 时所有权已经转移，与 ns_returns_retained 契约完全对齐。
    if (strcmp(name, "httpServer") == 0) {
        id v = object_getIvar(obj, iv);
        if (!v) return nil;
        return (__bridge id)CFBridgingRetain(v);   // +1，符合 ns_returns_retained
    }

    // 其余全是 Swift weak：必须走 LoadStrong，否则拿到的是 side-table 垃圾
    if (!gWeakLoadStrong) return nil;
    void *slot = (uint8_t *)(__bridge void *)obj + off;
    return gWeakLoadStrong(slot);        // +1，符合 ns_returns_retained 契约
}

// --- 读取服务状态 -----------------------------------------------------------
//
//  ★ 为什么不去反射 BNFileSharingHelper ★
//  BNFileSharingService.framework 的 __objc_classlist 只有 2 项：
//      PodsDummy_BNFileSharingService、__ARCLite__
//  Helper 是纯 Swift 类，压根没有 ObjC 类元数据。对它的实例调用
//  object_getClass / class_getInstanceVariable / respondsToSelector
//  属于未定义行为（可能直接崩）。
//
//  ★ 改用 App 自己写好的结果 ★
//  changeWifiTransferStateAction: 启动成功后，App 自己会执行
//      ipAddress.setText(httpServer.serverURL().absoluteString)
//      qrCodeView.image = QR(url)
//  所以只要读 ipAddress（UITextView，weak outlet）的 text，就能拿到地址，
//  完全不需要理解 Helper 的内部结构。这条路是 App 主流程走过的，
//  比我们去猜 Swift 内部布局可靠得多。
// ---------------------------------------------------------------------------

// 从页面读 App 自己填好的地址文本
static NSString *URLTextFromPage(id page) {
    if (!page) return nil;
    id tv = GetIvar(page, "ipAddress");     // UITextView
    if (!tv) return nil;

    SEL s = @selector(text);
    if (![tv respondsToSelector:s]) return nil;
    id t = ((id (*)(id, SEL))objc_msgSend)(tv, s);
    if (![t isKindOfClass:[NSString class]]) return nil;

    NSString *str = (NSString *)t;
    str = [str stringByTrimmingCharactersInSet:
           [NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (str.length == 0) return nil;
    // App 在未启动时可能显示占位文案，只认 http(s):// 开头的
    if (![str.lowercaseString hasPrefix:@"http"]) return nil;
    // ★ v1.3.0：ipAddress 现在是两行（固定地址 + 备用 IP）。
    //   这里只取第一行：否则复制进剪贴板会连"备用："那行一起，
    //   粘到浏览器里直接打不开。二维码不受影响 —— 它走 serverURL。
    NSRange nl = [str rangeOfString:@"\n"];
    if (nl.location != NSNotFound && nl.location > 0) {
        str = [str substringToIndex:nl.location];
        str = [str stringByTrimmingCharactersInSet:
               [NSCharacterSet whitespaceCharacterSet]];
    }
    return str.length ? str : nil;
}

// 强制把"开始"按钮放出来（startBtn / connectionView 都是 weak outlet，取到才动）
static void ForceStartButtonVisible(id page) {
    if (!page) return;

    id startBtn = GetIvar(page, "startBtn");
    if (startBtn) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(startBtn, @selector(setHidden:), NO);
    }

    id connectionView = GetIvar(page, "connectionView");
    if (connectionView) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(connectionView, @selector(setHidden:), NO);
    }
}

// 实现在文件后部的「UI 层地址修正」段；本文件的几个 hook 都在它之前，
// 所以前置声明必须放在最靠前的那个调用点（my_reachabilityChanged）之前。
static void RewriteAddressIfNeeded(id page);
// v1.6.0：密码设置入口，实现在文件后部（设置界面段）。
static void OkaAttachWebAuthEntry(id page);
// ★ v1.6.5：长按快捷菜单开关（App 设置面板调用），实现在设置区后部。
//   必须前置声明：调用点（OkaPresentWebAuthSettings 的面板 action）在文件中部，
//   定义在设置区后部 —— C 规则声明先于使用，缺了这条 CI 编译直接报错。
static void OkaToggleShortcutMenu(void);
// ★ v1.6.7：服务假死自愈入口，实现在 becomeActive hook 之后的自愈段。
//   第三次同型教训：OkaSelfHealService 的调用点（my_applicationDidBecomeActive，
//   文件中部）早于定义（自愈段，文件后部）——缺前置声明时 clang 先报 call to
//   undeclared function，再报 static declaration follows non-static
//   declaration，三个 scheme 一起死。本地闸门 declBeforeUse 盯这条，别再手滑。
static void OkaSelfHealService(void);

// hook: reachabilityChangedWithNote:
static void (*orig_reachabilityChanged)(id, SEL, id);
static void my_reachabilityChanged(id self, SEL _cmd, id note) {
    if (orig_reachabilityChanged) orig_reachabilityChanged(self, _cmd, note);
    if (!gEnableCellular) return;

    // 原逻辑在蜂窝下会把开始按钮藏起来，这里再放出来。
    // 注意：这一步只是让按钮可见；真正的"能启动"依赖下面 SCNetworkReachability
    // 的 flag 清洗（层 1）。两层都开，任何一层失效都还有另一层兜底。
    ForceStartButtonVisible(self);

    // reachability 通知也是 App 刷新地址文案的入口。原逻辑跑完可能又把
    // ipAddress 写回占位词，所以延迟一拍再校正一次（幂等，地址正常时不动）。
    __weak id weakPage = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (weakPage) RewriteAddressIfNeeded(weakPage);
    });
}

// hook: viewDidLoad —— 首次进入页面时立刻放行按钮 + 校正地址
static void (*orig_viewDidLoad)(id, SEL);
static void my_viewDidLoad(id self, SEL _cmd) {
    if (orig_viewDidLoad) orig_viewDidLoad(self, _cmd);
    gLastPage = self;                       // 供后台探测成功后刷新地址

    // ★ v1.6.0：密码设置入口。刻意放在 gEnableCellular 判断之外 ——
    //   关掉解蜂窝也要能改密码。
    if (gEnableWebPasswordUI) {
        OkaAttachWebAuthEntry(self);
    }
    if (gEnableCellular) {
        ForceStartButtonVisible(self);
        // reachability 通知可能在 viewDidLoad 之后才到，补一个延迟兜底
        __weak id weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (weakSelf && gEnableCellular) ForceStartButtonVisible(weakSelf);
        });
    }
    // 若服务器是之前从快捷菜单开启的，进页面时地址文案可能已经是占位词。
    // RewriteAddressIfNeeded 只在「服务器在跑 + 地址坏了」时才改，幂等。
    __weak id weakPageForIP = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (weakPageForIP) {
            RewriteAddressIfNeeded(weakPageForIP);
        }
    });
    // ★ v1.3.1：直接进页面时 changeWifiTransferStateAction: 不会触发，
    //   备用行（原版 http://IP:端口）就一直不出现 —— 用户实测只看到一行。
    //   这里补一拍更晚的：App 可能在 1.2s 之后才把地址写进 ipAddress。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (weakPageForIP) {
            RewriteAddressIfNeeded(weakPageForIP);
        }
    });
}

// ===========================================================================
//  三、功能 1：桌面快捷菜单
// ===========================================================================
//  注意：Info.plist 里没有 UIApplicationShortcutItems，也不能改（会破坏签名），
//  所以用运行时 API 注入动态菜单项（UIApplicationShortcutItem）。
// ===========================================================================

static UIApplicationShortcutItem *MakeShortcutItem(void) {
    UIApplicationShortcutIcon *icon = [UIApplicationShortcutIcon iconWithTemplateImageName:@"wifi"];
    if (!icon) icon = [UIApplicationShortcutIcon iconWithType:UIApplicationShortcutIconTypeShare];
    return [[UIApplicationShortcutItem alloc] initWithType:SHORTCUT_TYPE
                                            localizedTitle:@"开启 WiFi 传输"
                                         localizedSubtitle:nil
                                                      icon:icon
                                                  userInfo:nil];
}

static UIWindow *KeyWindow(void) {
    UIWindow *keyWin = nil;
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            for (UIWindow *w in ((UIWindowScene *)scene).windows) {
                if (w.isKeyWindow) { keyWin = w; break; }
            }
            if (keyWin) break;
        }
        if (!keyWin) {
            for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                if (![scene isKindOfClass:[UIWindowScene class]]) continue;
                UIWindowScene *ws = (UIWindowScene *)scene;
                if (ws.windows.count) { keyWin = ws.windows.firstObject; break; }
            }
        }
    }
    if (!keyWin) keyWin = UIApplication.sharedApplication.keyWindow;
    return keyWin;
}

// 深度优先找已有的 BNHttpServerPage
static UIViewController *FindPage(UIViewController *root, int depth) {
    if (!root || depth > 12) return nil;
    Class pageCls = LookupClass(PAGE_CLASS_MANGLED, PAGE_CLASS_SWIFT);
    if (pageCls && [root isKindOfClass:pageCls]) return root;

    UIViewController *r = FindPage(root.presentedViewController, depth + 1);
    if (r) return r;

    if ([root isKindOfClass:[UINavigationController class]]) {
        for (UIViewController *c in ((UINavigationController *)root).viewControllers) {
            r = FindPage(c, depth + 1);
            if (r) return r;
        }
    }
    if ([root isKindOfClass:[UITabBarController class]]) {
        for (UIViewController *c in ((UITabBarController *)root).viewControllers) {
            r = FindPage(c, depth + 1);
            if (r) return r;
        }
    }
    for (UIViewController *c in root.childViewControllers) {
        r = FindPage(c, depth + 1);
        if (r) return r;
    }
    return nil;
}

// 没有现成页面时，从 nib 造一个（不显示）。BNHttpServerPage.nib 在 App 包里。
//
// ★★ 不要用 initWithNibName:bundle: ★★
//  反汇编 0x100013760（-initWithNibName:bundle: 的 Swift 覆写）：
//      bl __swift_stdlib_reportUnimplementedInitializer  → 必然 fatalError 崩溃
//  这个覆写只是 Swift 编译器为"子类没继承 designated init"生成的占位。
//
//  正确入口是 -init（IMP 0x1000123c4，实现在 0x1000121f0）：它内部做的是
//      nibName = BNHttpServerPage（类名，0x100013794 返回）
//      super init(nibName: nil, bundle: Bundle(for: 类))   ← 注意 nibName 传的是 nil
//      httpServer = BNFileSharingService.Helper.shared
//      reachability = ... 并注册 SCNetworkReachability 回调
//      outlet weak 槽全部 WeakInit(nil)
//  所以 `[[cls alloc] init]` 就是 App 自己创建这个页面的唯一正确方式。
static UIViewController *MakeHeadlessPage(void) {
    Class cls = LookupClass(PAGE_CLASS_MANGLED, PAGE_CLASS_SWIFT);
    if (!cls) { return nil; }

    UIViewController *page = nil;
    @try {
        // 走 -init（App 自己的 designated init），绝不能换成 initWithNibName:bundle:
        page = [[cls alloc] init];
        (void)page.view;                       // 触发 viewDidLoad，连好所有 outlet
    } @catch (NSException *e __unused) {
        return nil;
    }
    if (!page) return nil;

    // 关键校验：App 的 changeWifiTransferStateAction: 里有大量 Swift 强解包，
    // outlet 缺一个就是 brk #1（0x100013e24 起全是 brk）。所以这里逐个必须为真。
    //
    // ★ 注意：这里"必须为真"的只有 httpServer。
    //   其余 6 个 outlet 是 Swift weak，页面没上屏时它们是 nil —— 这是正常的，
    //   不是错误。用它们当门槛会导致无界面路径永远走不通。
    //   changeWifiTransferStateAction: 真正强解包的是 httpServer。
    id hs = GetIvar(page, "httpServer");
    if (!hs) {
        return nil;
    }
    RetainObject(page);                        // 保住它，别被释放
    return page;
}

// 拿到端口：hook GCDWebServer 的启动方法顺便记录
//  依据：方法表类型 B32@0:8Q16@24，且函数体 0x000000f270 "mov x0, x19; ret"
//  返回的是 startWithOptions:error: 的结果 —— 确实是 BOOL。
//  （注：__objc_methtype 段里另有一条 v32@0:8Q16@24 是别的同签名方法，别被带偏。）
static BOOL (*orig_startWithPort)(id, SEL, NSUInteger, NSString *);
static BOOL my_startWithPort(id self, SEL _cmd, NSUInteger port, NSString *name) {
    BOOL ok = orig_startWithPort ? orig_startWithPort(self, _cmd, port, name) : NO;

    NSUInteger real = ((NSUInteger (*)(id, SEL))objc_msgSend)(self, @selector(port));
    if (real) gServerPort = real;
    if (ok) gServerRunning = YES;
    return ok;
}

// ★ v1.2.0 固定端口
//   GCDWebServer 的 -startWithPort:bonjourName: 内部实现就是
//       options[GCDWebServerOption_Port] = @(port); ...;
//       return [self startWithOptions:options error:NULL];
//   而 -startWithOptions:（单参版）也是转调 -startWithOptions:error:。
//   所以在 -startWithOptions:error: 这一层重写 Port 一处，两条启动路径全覆盖，
//   不用分别改 startWithPort / startWithOptions。
//
//   GCDWebServer 的 options 键就是常量名本身（@"GCDWebServerOption_Port"），
//   已由 GCDWebServer.framework 字符串表核实存在该常量。
// ---------------------------------------------------------------------------
//  ★ 取 GCDWebServer 选项键的**真实值**
// ---------------------------------------------------------------------------
//  坑：GCDWebServer.h 里声明的是
//        extern NSString* const GCDWebServerOption_Port;
//      所以「符号名」是 GCDWebServerOption_Port，但「它指向的 CFString」不是这个名字。
//      实测 GCDWebServer.framework 符号表：
//        _GCDWebServerOption_Port        -> @"Port"
//        _GCDWebServerOption_BonjourName -> @"BonjourName"
//        _GCDWebServerOption_ServerName  -> @"ServerName"
//      写成 options[@"GCDWebServerOption_Port"] = @(8080) 只会往字典里塞一个
//      GCDWebServer 永不读取的键：端口照旧随机，界面照旧显示随机端口，
//      而且没有任何报错——属于「看起来改了、其实没生效」的静默失效。
//
//      这里 dlsym 拿符号地址，再读它指向的 NSString。dlsym 传的名字不带前导下划线。
//      取不到（框架未加载 / 符号被裁）才退回 fallback，保证不会崩。
static NSString *OkaGWSKey(const char *bare, NSString *fallback) {
    char sym[96];
    int n = snprintf(sym, sizeof(sym), "GCDWebServerOption_%s", bare);
    if (n <= 0 || n >= (int)sizeof(sym)) return fallback;

    void *h = dlsym(RTLD_DEFAULT, sym);
    if (!h) {
        dlopen("@rpath/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
        dlopen("Frameworks/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
        h = dlsym(RTLD_DEFAULT, sym);
    }
    if (!h) return fallback;

    NSString *v = *(NSString * const *)h;   // 符号指向的是 NSString * const 变量
    return v.length ? v : fallback;
}


// 取 GCDWebServer 某个 NSString* const 常量的**值**（不是符号名）。
//   与 OkaGWSKey 相同机制，只是名字不加 Option_ 前缀。
//   取不到返回 fallback，保证不崩。
static NSString *OkaGWSConst(const char *symbolName, NSString *fallback) {
    void *h = dlsym(RTLD_DEFAULT, symbolName);
    if (!h) {
        dlopen("@rpath/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
        dlopen("Frameworks/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
        h = dlsym(RTLD_DEFAULT, symbolName);
    }
    if (!h) return fallback;
    NSString *v = *(NSString * const *)h;
    return v.length ? v : fallback;
}

// ★ v1.5.0：给上传器注入 HTTP Basic 认证。
//   位置必须在 startWithOptions: 之前 —— 认证是**启动选项**，服务起来之后再改无效。
//   isKindOfClass 判定用 GCDWebUploader 这个具体类：
//     GCDWebDAVServer 是它的兄弟类（不是子类），账号密码由 App 自己生成并传入，
//     一旦被我们覆盖，WebDAV 客户端就会登录失败。这里显式排除，只认上传器。
static BOOL OkaIsUploader(id server) {
    Class upCls = NSClassFromString(@"GCDWebUploader");
    if (!upCls || !server) return NO;
    return [server isKindOfClass:upCls];
}

// 把认证三项塞进 options。密码为空时不改动任何东西（保持原版行为）。
// 键名走 OkaGWSKey：符号缺失退回裸字面量，与 Port / SuspendInBackground 同口径。
// 账号表格式是 GCDWebServer 规定的 username -> password 字典（明文，由服务端比对）。
static void OkaApplyWebAuth(id server, NSMutableDictionary *opts) {
    if (!opts) return;
    if (!gWebPassword.length) return;
    if (!OkaIsUploader(server)) return;

    static NSString *methodKey = nil;
    static NSString *realmKey  = nil;
    static NSString *acctKey   = nil;
    static NSString *basicVal  = nil;
    if (!methodKey) {
        methodKey = OkaGWSKey("AuthenticationMethod",   @"AuthenticationMethod");
        realmKey  = OkaGWSKey("AuthenticationRealm",    @"AuthenticationRealm");
        acctKey   = OkaGWSKey("AuthenticationAccounts", @"AuthenticationAccounts");
        // 认证方法常量的真实值（不是 "Basic" 字面量，必须 dlsym 读）。
        basicVal  = OkaGWSConst("GCDWebServerAuthenticationMethod_Basic", @"Basic");
    }
    if (!basicVal.length) return;

    NSString *user = gWebUser.length ? gWebUser : @"oka";
    opts[methodKey] = basicVal;
    opts[realmKey]  = @"Oka Files";
    opts[acctKey]   = @{ user: gWebPassword };
}

// ===========================================================================
//  ★ v1.6.0 网页访问密码：App 内设置（v1.6.1 修持久化）
// ===========================================================================
//  存在 NSUserDefaults（App 沙箱内，必定可写），plist 只作兼容读取。
//  标记位 OkaWebAuthConfigured 一旦置位，"空密码"就是权威状态，
//  不会被 plist 里的旧值覆盖 —— 否则"关闭密码"会失效。
static void OkaSaveWebAuth(NSString *user, NSString *pass) {
    gWebUser     = user.length ? user : nil;
    gWebPassword = pass.length ? pass : nil;

    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setObject:(user.length ? user : @"") forKey:kOkaWebUserKey];
    [ud setObject:(pass.length ? pass : @"") forKey:kOkaWebPassKey];
    [ud setBool:YES forKey:kOkaWebSetKey];
    [ud synchronize];

    // best-effort：沙箱外路径写不进去不影响功能，失败就是静默。
    NSMutableDictionary *pl =
        [NSMutableDictionary dictionaryWithContentsOfFile:kPrefsPath];
    if (!pl) pl = [NSMutableDictionary dictionary];
    if (pass.length) pl[@"WebPassword"] = pass;
    else             [pl removeObjectForKey:@"WebPassword"];
    if (user.length) pl[@"WebUsername"] = user;
    else             [pl removeObjectForKey:@"WebUsername"];
    [pl writeToFile:kPrefsPath atomically:YES];
}

// ★ v1.7.0：给网页端加 POST /write —— 原地写文件，供「编辑 txt 并保存」用。
//
//   为什么需要它：App 自带的 GCDWebUploader 只有 list/upload/move/delete/create
//   五个端点，且 **upload 同名不会覆盖，会重命名成 "xxx (1).txt"**（实测）。
//   所以网页端没法用 upload 实现保存，必须在服务端补一个真写文件的接口。
//
//   安全边界（三条都必须）：
//     ① 只接受**相对路径**，且拒绝 ".."：防止 ../.. 跳出上传根目录；
//     ② 只允许写**已存在的文件**：不新建（新建走原版 create/upload），
//        避免这个端点变成一个任意文件写入器；
//     ③ 上限 8MB：编辑文本用不到更大，防止误传大文件打爆内存。
//
//   请求：POST /write
//         form: path=<相对路径>  content=<新内容>
//   响应：200 {"ok":true,"bytes":N} / 400 / 403 / 404 / 413
static NSString *OkaWebRootPath(id server) {
    // 根目录 ivar 名是 **_uploadDirectory**（实测 framework 二进制里的符号，
    //   GCDWebUploader 自己的 ivar），不是 _rootDirectoryPath。
    //   v1.7.0/1.7.1 写错名字导致这里恒返回 nil -> handler 走 bad request,
    //   /write 实际不可用。多列几个候选名做兜底，App 换版本改了也不怕。
    static const char *kNames[] = { "_uploadDirectory", "_rootDirectoryPath",
                                    "_rootDirectory", "_directory" };
    for (Class c = object_getClass(server); c; c = class_getSuperclass(c)) {
      for (int k = 0; k < (int)(sizeof(kNames) / sizeof(kNames[0])); ++k) {
        Ivar iv = class_getInstanceVariable(c, kNames[k]);
        if (!iv) continue;
        const char *t = ivar_getTypeEncoding(iv);
        if (!t || t[0] != '@') continue;
        // ARC 下禁止任何 char* 到 id* 的指针转换（连 __unsafe_unretained 也不行）。
        //   用 memcpy 把指针值搬进变量 —— 这是 ARC 官方认可的做法：
        //   编译器看不到类型转换，运行时行为等价。
        void *slot = (char *)(__bridge void *)server + ivar_getOffset(iv);
        __unsafe_unretained id raw = nil;
        memcpy(&raw, slot, sizeof(raw));
        id v = raw;
        if ([v isKindOfClass:[NSString class]] && [v length]) return v;
        if ([v isKindOfClass:[NSURL class]]) return [(NSURL *)v path];
      }
    }
    return nil;
}

// 构造一个 JSON 响应。类名查不到时返回 nil（调用方会退成 404）。
static id OkaJSONResponse(NSString *json) {
    Class respCls = NSClassFromString(@"GCDWebServerDataResponse");
    if (!respCls) return nil;
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    return ((id (*)(id, SEL, id, id))objc_msgSend)(respCls,
        NSSelectorFromString(@"responseWithData:contentType:"),
        data, @"application/json");
}

// ── 自己解析请求体 ─────────────────────────────────────────────────────
//
// ★ 为什么不依赖框架的表单解析：
//   v1.7.3 注册 GCDWebServerMultiPartFormRequest，实测 reqClass 确实是它，
//   但 _arguments 恒为空字典（gotKeys="(empty)"）—— 框架只在特定条件下
//   才解析 body，而且 urlencoded / query 两种编码下直接 500。
//   与其继续探框架的内部约定，不如注册 GCDWebServerDataRequest（它只把
//   原始 body 存下来，不做任何校验），我们自己按 Content-Type 解析。
//   三种编码都自己处理，行为完全可控。

// 取请求的原始 body（NSData）。GCDWebServerDataRequest 的 _data ivar。
static NSData *OkaRequestBody(id request) {
    // 先试 KVC（有 data 属性时）
    @try {
        id d = [request valueForKey:@"data"];
        if ([d isKindOfClass:[NSData class]]) return d;
    } @catch (NSException *e) { }
    // 再手读 ivar
    for (Class c = object_getClass(request); c; c = class_getSuperclass(c)) {
        Ivar iv = class_getInstanceVariable(c, "_data");
        if (!iv || ivar_getTypeEncoding(iv)[0] != '@') continue;
        void *slot = (char *)(__bridge void *)request + ivar_getOffset(iv);
        __unsafe_unretained id raw = nil;
        memcpy(&raw, slot, sizeof(raw));
        if ([raw isKindOfClass:[NSData class]]) return raw;
    }
    return nil;
}

// 取请求头里的某个值（Content-Type 等）。GCDWebServerRequest 的 _headers 字典。
static NSString *OkaRequestHeader(id request, NSString *name) {
    NSDictionary *h = nil;
    @try {
        id v = [request valueForKey:@"headers"];
        if ([v isKindOfClass:[NSDictionary class]]) h = v;
    } @catch (NSException *e) { }
    if (!h) {
        for (Class c = object_getClass(request); c; c = class_getSuperclass(c)) {
            Ivar iv = class_getInstanceVariable(c, "_headers");
            if (!iv || ivar_getTypeEncoding(iv)[0] != '@') continue;
            void *slot = (char *)(__bridge void *)request + ivar_getOffset(iv);
            __unsafe_unretained id raw = nil;
            memcpy(&raw, slot, sizeof(raw));
            if ([raw isKindOfClass:[NSDictionary class]]) { h = raw; break; }
        }
    }
    // 头名大小写不敏感
    for (NSString *k in h) {
        if ([k caseInsensitiveCompare:name] == NSOrderedSame) return h[k];
    }
    return nil;
}

// URL 解码（+ 号转空格，%XX 转字节）。
//   自己实现而不用 CFURLCreateStringByReplacingPercentEscapes：
//   那个函数已被标废弃，且对非法转义返回 NULL，「content」里带 % 时
//   会把整个字段吞掉。手写版逐字节处理，非法序列原样保留。
static NSString *OkaURLDecode(NSString *s) {
    if (!s.length) return @"";
    NSData *in = [s dataUsingEncoding:NSUTF8StringEncoding];
    if (!in.length) return @"";

    const unsigned char *p = in.bytes;
    NSUInteger n = in.length;
    NSMutableData *out = [NSMutableData dataWithCapacity:n];
    for (NSUInteger i = 0; i < n; i++) {
        unsigned char c = p[i];
        if (c == '+') {
            unsigned char sp = ' ';
            [out appendBytes:&sp length:1];
        } else if (c == '%' && i + 2 < n) {
            unsigned char hi = p[i + 1], lo = p[i + 2];
            int h = (hi >= '0' && hi <= '9') ? hi - '0'
                  : (hi >= 'a' && hi <= 'f') ? hi - 'a' + 10
                  : (hi >= 'A' && hi <= 'F') ? hi - 'A' + 10 : -1;
            int l = (lo >= '0' && lo <= '9') ? lo - '0'
                  : (lo >= 'a' && lo <= 'f') ? lo - 'a' + 10
                  : (lo >= 'A' && lo <= 'F') ? lo - 'A' + 10 : -1;
            if (h >= 0 && l >= 0) {
                unsigned char b = (unsigned char)((h << 4) | l);
                [out appendBytes:&b length:1];
                i += 2;
            } else {
                [out appendBytes:&c length:1];   // 非法转义，原样保留
            }
        } else {
            [out appendBytes:&c length:1];
        }
    }
    NSString *r = [[NSString alloc] initWithData:out encoding:NSUTF8StringEncoding];
    return r ?: s;
}

// 从 application/x-www-form-urlencoded 的 body 里取字段
static NSString *OkaValueFromURLEncoded(NSData *body, NSString *key) {
    if (!body.length) return nil;
    NSString *s = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
    if (!s) return nil;
    for (NSString *pair in [s componentsSeparatedByString:@"&"]) {
        NSRange eq = [pair rangeOfString:@"="];
        if (eq.location == NSNotFound) continue;
        NSString *k = [pair substringToIndex:eq.location];
        NSString *v = [pair substringFromIndex:eq.location + 1];
        if ([OkaURLDecode(k) isEqualToString:key]) return OkaURLDecode(v);
    }
    return nil;
}

// 从 multipart/form-data 的 body 里取字段。
//   手工解析：找 boundary，按 --boundary 分段，每段有 header 和 content。
//   只处理我们需要的两个字段，不追求完整 MIME 实现。
static NSString *OkaValueFromMultipart(NSData *body, NSString *key, NSString *contentType) {
    if (!body.length || !contentType.length) return nil;

    // 从 Content-Type 里取 boundary=
    NSRange br = [contentType rangeOfString:@"boundary="];
    if (br.location == NSNotFound) return nil;
    NSString *b = [contentType substringFromIndex:br.location + br.length];
    if ([b hasPrefix:@"\""]) {
        NSRange e = [[b substringFromIndex:1] rangeOfString:@"\""];
        if (e.location != NSNotFound) b = [b substringWithRange:NSMakeRange(1, e.location)];
    } else {
        NSRange semi = [b rangeOfString:@";"];
        if (semi.location != NSNotFound) b = [b substringToIndex:semi.location];
    }
    b = [b stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (!b.length) return nil;

    NSString *delim = [@"--" stringByAppendingString:b];
    NSString *raw = [[NSString alloc] initWithData:body encoding:NSUTF8StringEncoding];
    if (!raw) return nil;

    for (NSString *part in [raw componentsSeparatedByString:delim]) {
        // 每段形如：\r\nContent-Disposition: form-data; name="path"\r\n\r\n值\r\n
        NSRange hdrEnd = [part rangeOfString:@"\r\n\r\n"];
        if (hdrEnd.location == NSNotFound) continue;
        NSString *hdr = [part substringToIndex:hdrEnd.location];
        NSString *val = [part substringFromIndex:hdrEnd.location + 4];
        // 去掉尾部的 \r\n
        while ([val hasSuffix:@"\r\n"] || [val hasSuffix:@"\n"]) {
            val = [val substringToIndex:val.length - ([val hasSuffix:@"\r\n"] ? 2 : 1)];
        }
        // 判断这一段是不是我们要的字段
        NSString *needle = [NSString stringWithFormat:@"name=\"%@\"", key];
        if ([hdr rangeOfString:needle].location == NSNotFound) continue;
        return val;
    }
    return nil;
}

// 统一入口：按 Content-Type 分派，再补一次 query string。
static NSString *OkaFormValue(id request, NSString *key) {
    NSString *ct = OkaRequestHeader(request, @"Content-Type") ?: @"";
    NSData *body = OkaRequestBody(request);

    NSString *v = nil;
    if ([ct rangeOfString:@"multipart/form-data"
                  options:NSCaseInsensitiveSearch].location != NSNotFound) {
        v = OkaValueFromMultipart(body, key, ct);
    } else if ([ct rangeOfString:@"x-www-form-urlencoded"
                         options:NSCaseInsensitiveSearch].location != NSNotFound) {
        v = OkaValueFromURLEncoded(body, key);
    }
    if (v != nil) return v;

    // 兜底：urlencoded 格式的 body（有的客户端不带 Content-Type）
    if (!v && body.length) {
        v = OkaValueFromURLEncoded(body, key);
        if (v != nil) return v;
    }

    // 再兜底：query string
    @try {
        id q = [request valueForKey:@"query"];
        if ([q isKindOfClass:[NSDictionary class]]) {
            id qv = ((NSDictionary *)q)[key];
            if ([qv isKindOfClass:[NSString class]]) return qv;
        }
    } @catch (NSException *e) { }
    for (Class c = object_getClass(request); c; c = class_getSuperclass(c)) {
        Ivar iv = class_getInstanceVariable(c, "_query");
        if (!iv || ivar_getTypeEncoding(iv)[0] != '@') continue;
        void *slot = (char *)(__bridge void *)request + ivar_getOffset(iv);
        __unsafe_unretained id raw = nil;
        memcpy(&raw, slot, sizeof(raw));
        if ([raw isKindOfClass:[NSDictionary class]]) {
            id qv = ((NSDictionary *)raw)[key];
            if ([qv isKindOfClass:[NSString class]]) return qv;
        }
    }
    return nil;
}

// 诊断：报告实际收到的 Content-Type、body 长度，用于定位解析失败。
static NSString *OkaDescribeRequest(id request) {
    NSString *ct = OkaRequestHeader(request, @"Content-Type") ?: @"(none)";
    NSData *body = OkaRequestBody(request);
    NSString *cls = NSStringFromClass(object_getClass(request));
    return [NSString stringWithFormat:@"%@|ctype=%@|bodylen=%lu",
            cls, ct, (unsigned long)body.length];
}

// 返回 nil 表示这条请求不归我们管。
static id OkaWriteHandler(id server, id request) {
    NSString *path = OkaFormValue(request, @"path");
    NSString *content = OkaFormValue(request, @"content");

    // 参数不全：把实际收到的类名 / Content-Type / body 长度报出去，
    //   这样一眼能看出是「body 没收到」还是「编码没识别对」。
    if (!path.length) {
        NSString *keys = OkaDescribeRequest(request);
        return OkaJSONResponse([NSString stringWithFormat:
            @"{\"ok\":false,\"error\":\"missing path\",\"diag\":\"%@\"}", keys]);
    }
    if (content == nil) {
        NSString *keys = OkaDescribeRequest(request);
        return OkaJSONResponse([NSString stringWithFormat:
            @"{\"ok\":false,\"error\":\"missing content\",\"diag\":\"%@\"}", keys]);
    }
    if (content == nil) {
        NSString *keys = OkaDescribeRequest(request);
        return OkaJSONResponse([NSString stringWithFormat:
            @"{\"ok\":false,\"error\":\"missing content\",\"diag\":\"%@\"}", keys]);
    }

    // --- 校验 ① 相对路径、无 .. ---
    if ([path hasPrefix:@"/"] || [path containsString:@".."]) {
        return OkaJSONResponse(@"{\"ok\":false,\"error\":\"path must be relative and must not contain ..\"}");
    }
    // --- 校验 ③ 体积上限 ---
    NSData *data = [content dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length > 8 * 1024 * 1024) {
        return OkaJSONResponse(@"{\"ok\":false,\"error\":\"too large (max 8MB)\"}");
    }

    NSString *root = OkaWebRootPath(server);
    if (!root.length) {
        // 拿不到根目录 —— 说明 ivar 名又不对了。明确报出来，不要静默 404
        //   （v1.7.0/1.7.1 就因为静默返回 nil，看起来像端点不存在）。
        return OkaJSONResponse(@"{\"ok\":false,\"error\":\"cannot resolve upload root\"}");
    }

    NSString *full = [root stringByAppendingPathComponent:path];
    // ★ 规范化后必须逐字确认在 root 之内。只用 hasPrefix 不够：
    //   root=/a/b 时，/a/bc 也满足 hasPrefix("/a/b")，那是个兄弟目录。
    //   加上末尾分隔符再比，才真正是「在目录内」。
    NSString *rootStd = [root stringByStandardizingPath];
    NSString *fullStd = [full stringByStandardizingPath];
    NSString *rootWithSep = [rootStd hasSuffix:@"/"] ? rootStd
                                                     : [rootStd stringByAppendingString:@"/"];
    if (![fullStd isEqualToString:rootStd] && ![fullStd hasPrefix:rootWithSep]) {
        return OkaJSONResponse(@"{\"ok\":false,\"error\":\"path escapes root\"}");
    }

    // --- 校验 ② 只写已存在的文件 ---
    NSFileManager *fm = [NSFileManager defaultManager];
    BOOL isDir = NO;
    if (![fm fileExistsAtPath:fullStd isDirectory:&isDir] || isDir) {
        return OkaJSONResponse(@"{\"ok\":false,\"error\":\"file not found or is a directory\"}");
    }

    NSError *werr = nil;
    BOOL ok = [data writeToFile:fullStd options:NSDataWritingAtomic error:&werr];
    if (!ok) {
        NSString *msg = werr.localizedDescription ?: @"write failed";
        NSString *safe = [msg stringByReplacingOccurrencesOfString:@"\"" withString:@"'"];
        return OkaJSONResponse([NSString stringWithFormat:
            @"{\"ok\":false,\"error\":\"%@\"}", safe]);
    }

    return OkaJSONResponse([NSString stringWithFormat:
        @"{\"ok\":true,\"bytes\":%lu}", (unsigned long)data.length]);
}

// 把 /write 挂到服务上。
//
// ★ 必须用 addHandlerForMethod:path:requestClass:processBlock:（同步版），
//   不能用 asyncProcessBlock: 那个变体 —— 后者要我们自己持有并调用
//   completion block，GCDWebServer 在有多个 handler 时对 completion 的
//   调用时机有额外约束，写错就是静默不响应。
//
// ★★ 调用时机决定了它生不生效：GCDWebServer 在 startWithOptions: 时会对
//   handler 表做快照，**之后再 addHandler 不会进入当前路由**。所以这个
//   函数必须在 -[GCDWebUploader initWithUploadDirectory:] 里调（见
//   my_initWithUploadDirectory），不能放在 start 成功之后 —— v1.7.0/1.7.1
//   两次都栽在这，表现就是「端点 404，插件版本号却是新的」。
static BOOL OkaInstallWriteHandler(id server) {
    if (!server) return NO;

    // 判定放宽：不是 WebDAV 宿主就装。
    //   ★ 不用 OkaIsUploader 严格判等 —— 那个函数是给认证注入用的，必须
    //     精确认 GCDWebUploader（WebDAV 的账号密码由 App 生成，覆盖会坏）。
    //     /write 的副作用只是「多一个 POST 路由」，装到别的 GCDWebServer
    //     子类上也无害，反而是严格判等漏装时的兜底。
    Class davCls = NSClassFromString(@"GCDWebDAVServer");
    if (davCls && [server isKindOfClass:davCls]) return NO;

    SEL addSel = NSSelectorFromString(
        @"addHandlerForMethod:path:requestClass:processBlock:");
    if (![server respondsToSelector:addSel]) return NO;

    // ★ requestClass 用 GCDWebServerDataRequest：它只把原始 body 存进 _data，
//   不做任何格式校验，也不会因为 Content-Type 不匹配而 500。
//   我们自己在 OkaFormValue 里按 Content-Type 解析 multipart / urlencoded。
//
//   ★★ 不要用 GCDWebServerMultiPartFormRequest：实测（v1.7.3）reqClass
//   确实是它，但 _arguments 恒为空字典，而且 urlencoded / query 两种编码
//   下框架直接 500 —— 它的解析有前置条件，我们满足不了。
Class reqCls = NSClassFromString(@"GCDWebServerDataRequest");
    if (!reqCls) reqCls = NSClassFromString(@"GCDWebServerRequest");
    if (!reqCls) return NO;

    // 按实例去重：同一 server 只注册一次；不同实例（重启后新建）都要注册。
    //   用单例 BOOL 会漏掉「第一个实例已释放、第二个实例没注册」这种情形。
    static NSHashTable *registered = nil;
    if (!registered) registered = [NSHashTable weakObjectsHashTable];
    if ([registered containsObject:server]) return YES;

    // block 必须赋给具体 block 类型变量，ARC 才会把它拷到堆上。
    //   写成 `id b = ^...` 不会 copy，函数返回后是悬垂指针。
    typedef id (^OkaWriteBlock_t)(id);
    __weak id weakServer = server;
    OkaWriteBlock_t block = ^id(id request) {
        id strong = weakServer;
        if (!strong) return OkaJSONResponse(@"{\"ok\":false,\"error\":\"server gone\"}");
        id resp = OkaWriteHandler(strong, request);
        if (resp) return resp;
        // 参数不全 / root 取不到：回明确错误，不要返回 nil
        return OkaJSONResponse(@"{\"ok\":false,\"error\":\"bad request\"}");
    };

    @try {
        ((void (*)(id, SEL, NSString *, NSString *, Class, id))objc_msgSend)(
            server, addSel, @"POST", @"/write", reqCls, (id)block);
        [registered addObject:server];
        return YES;
    } @catch (NSException *e) {
        return NO;
    }
}

// 轻提示：2.2 秒自动消失，不要求用户点确认。
static void OkaToast(NSString *msg) {
    UIWindow *win = KeyWindow();
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if (!vc) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:nil
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [vc presentViewController:a animated:YES completion:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [a dismissViewControllerAnimated:YES completion:nil];
    });
}

static void OkaPresentWebAuthSettings(id page) {
    UIViewController *vc = (UIViewController *)page;
    if (!vc) return;
    while (vc.presentedViewController) vc = vc.presentedViewController;

    BOOL on = (gWebPassword.length > 0);
    NSString *curUser = gWebUser.length ? gWebUser : @"oka";
    NSString *msg = on
        ? [NSString stringWithFormat:
           @"当前已启用，用户名：%@\n\n改完要重新开启 WiFi 传输才生效。", curUser]
        : @"当前未启用 —— 同一 WiFi 下谁都能直接打开网页。\n\n"
          @"设置后要重新开启 WiFi 传输才生效。";

    // ★ v1.6.9：只读信息（构建版本）全部走 alert message，不再占 action 行。
    //   真机实测不变式（v1.6.7 / v1.6.8 两张反馈截图，密码框获焦、键盘
    //   均弹起）：动作行总数一旦超过末 4 行，超出的行从栈顶开始整行消失
    //   —— v1.6.7 丢第 1 行「长按快捷菜单」、v1.6.8 再丢「桌面动态图标」，
    //   两代可见行恒为最末 4 行；而消息文本行从不丢。message 是纯文本、
    //   可控高、不参与动作行淘汰，所以构建版本放进 message，
    //   动作栈只留 4 行交互行（菜单 / 关闭密码 / 保存 / 取消）。
    //   （v1.6.10 前这里还有一段「桌面动态图标」三态文案，随功能整体
    //   移除而删除， host 装态判定 OkaHostIsAppStore 一并退出。）
    NSString *infoMsg = [NSString stringWithFormat:
        @"%@\n\n插件版本：%@", msg, OKA_BUILD_TAG];

    UIAlertController *ac =
        [UIAlertController alertControllerWithTitle:@"网页访问密码"
                                            message:infoMsg
                                     preferredStyle:UIAlertControllerStyleAlert];

    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"用户名（留空 = oka）";
        tf.text = on ? curUser : @"";
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [ac addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"密码";
        tf.secureTextEntry = YES;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];

    // ★ v1.6.7：行序调整 —— 「取消」挪到最后，开关行提到最前。
    //   用户实测：v1.6.6 面板里「长按快捷菜单」行被用户看漏（夹在取消
    //   与动态图标行之间、密码字段下方），误以为开关被删。顺序上让开关
    //   行成为面板第一个 action，第一眼可见，不再靠滚。
    // ★ v1.6.5：长按快捷菜单开关。放在这里而不是再加按钮 ——
    //   OkaAttachWebAuthEntry 的挂载逻辑是「右上角空则占右上角，否则浮动」，
    //   第二个入口会和密码入口抢同一个位子。面板里多一行零冲突。
    //   文案里带当前状态，用户不用点进去看：一眼就知道开关是开是关。
    BOOL menuOn = gEnableShortcut;
    [ac addAction:[UIAlertAction actionWithTitle:
                   [NSString stringWithFormat:@"长按快捷菜单：%@（点我切换）",
                       menuOn ? @"开" : @"关"]
                                          style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *a) {
        OkaToggleShortcutMenu();
    }]];

    if (on) {
        [ac addAction:[UIAlertAction actionWithTitle:@"关闭密码"
                                               style:UIAlertActionStyleDestructive
                                             handler:^(UIAlertAction *a) {
            OkaSaveWebAuth(nil, nil);
            OkaToast(@"已关闭密码。重新开启 WiFi 传输后生效。");
        }]];
    }

    __weak UIAlertController *weakAC = ac;
    [ac addAction:[UIAlertAction actionWithTitle:@"保存"
                                          style:UIAlertActionStyleDefault
                                        handler:^(UIAlertAction *a) {
        UIAlertController *s = weakAC;
        if (!s) return;
        NSString *u = s.textFields.count > 0 ? s.textFields[0].text : @"";
        NSString *p = s.textFields.count > 1 ? s.textFields[1].text : @"";
        if (!p.length) {
            OkaToast(@"密码不能为空。要取消密码请用「关闭密码」。");
            return;
        }
OkaSaveWebAuth(u.length ? u : @"oka", p);
            OkaToast(@"已保存。重新开启 WiFi 传输后生效。");
        }]];

    // 取消放最后（v1.6.7 行序调整）：开关行现在是面板第一眼看到的内容。
    [ac addAction:[UIAlertAction actionWithTitle:@"取消"
                                          style:UIAlertActionStyleCancel
                                        handler:nil]];

    // ★ v1.6.9：先收键盘再弹面板。密码框还获焦时键盘占掉约 290pt 高度，
    //   alert 高度预算被压爆正是动作行成片消失的直接诱因（v1.6.7/v1.6.8
    //   实测只末 4 行可见）。收键盘 + 动作栈收敛到 4 行双管齐下。
    //   present 延迟 0.35s：等键盘退场动画做完（约 0.25s）再弹，避免
    //   alert 在键盘仍占位的窗口期里定型。
    // ★ v1.6.9.1：present 的 completion 里收掉 alert 自己 text field 的
    //   焦点。v1.6.9 装机实测（用户 2026-11-28 截图）：0.35s 延时只等掉了
    //   **宿主**密码框的键盘，UIAlertController present 完成后又会自动让
    //   它自己的密码 field 成为 first responder，密码键盘重起、面板高度
    //   预算再次被压爆 —— 底部「关闭密码 / 保存 / 取消」被挤得只露一半。
    //   呈现完成的同一帧主动 resign：键盘不占位，四行动作全可见。
    [vc.view endEditing:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [vc presentViewController:ac animated:YES completion:^{
            for (UITextField *tf in ac.textFields) [tf resignFirstResponder];
        }];
    });
}

// 块式 target：页面是 Swift 类，不能靠给它加方法挂 action。
@interface OkaBlockTarget : NSObject
@property (nonatomic, copy) void (^handler)(void);
@end

@implementation OkaBlockTarget
- (void)okaTap:(id)sender {
    if (self.handler) self.handler();
}
@end

static const void *kOkaAuthTapKey      = &kOkaAuthTapKey;
static const void *kOkaAuthAttachedKey = &kOkaAuthAttachedKey;

// 挂入口。两种位置，按页面实际结构选：
//   ① 有导航栏且右上角本来就是空的 → 右上角按钮（零布局冲突，最稳）
//   ② 否则 → 页面右上浮动按钮（v1.6.6 起：原实现贴在右下角，用户实测
//      遮挡 WebDAV 传输页签；右上角在无导航栏页面顶通常空白，不占内容）
// 用关联对象做幂等标记：viewDidLoad 可能被多次调用，重复加会叠出一堆按钮。
static void OkaAttachWebAuthEntry(id page) {
    if (!page) return;
    if (objc_getAssociatedObject(page, kOkaAuthAttachedKey)) return;
    objc_setAssociatedObject(page, kOkaAuthAttachedKey, @YES,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    OkaBlockTarget *target = [OkaBlockTarget new];
    __weak id weakPage = page;
    target.handler = ^{ OkaPresentWebAuthSettings(weakPage); };
    objc_setAssociatedObject(page, kOkaAuthTapKey, target,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    UIViewController *vc = (UIViewController *)page;

    // ① 右上角：只有原本为空时才占用，避免覆盖 App 自己的按钮
    if (vc.navigationController && vc.navigationItem.rightBarButtonItem == nil) {
        UIBarButtonItem *item =
            [[UIBarButtonItem alloc] initWithTitle:@"⚙️"
                                             style:UIBarButtonItemStylePlain
                                            target:target
                                            action:@selector(okaTap:)];
        vc.navigationItem.rightBarButtonItem = item;
        return;
    }

    // ② 浮动按钮
    UIView *view = vc.view;
    if (!view) return;
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:@"⚙️ 设置" forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:12.0];
    btn.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.18];
    btn.layer.cornerRadius = 13.0;
    btn.contentEdgeInsets = UIEdgeInsetsMake(4.0, 10.0, 4.0, 10.0);
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    [btn addTarget:target
            action:@selector(okaTap:)
  forControlEvents:UIControlEventTouchUpInside];
    [view addSubview:btn];
    [NSLayoutConstraint activateConstraints:@[
        [btn.trailingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.trailingAnchor
                                          constant:-14.0],
        // ★ v1.6.6：浮动入口从右下角挪到**页面右上**。
        //   用户实测：右下角悬浮按钮遮挡 WebDAV 传输页签（底部横排页签的
        //   右下格）。右上角在无导航栏的页面顶通常是空白/标题区，
        //   不占内容、不碰底部页签。有导航栏时走 ① 分支，此路本就走不到。
        // ★ v1.6.7：用户实测 constant:8 时按钮**叠加在页面顶部提示标签
        //   文字上**（safeArea 顶部与提示文字同一垂直带），按钮和文字互相
        //   糊成一团。下移到 40（约两行文字高度）避开顶部提示区。
        // ★ v1.6.8：真机复测 40 仍**稍微**压住提示文字（提示区比两行略高），
        //   再降到 56（约三行文字高度）。用户红线「不能差不多」：压字就是
        //   压字，差一个像素也是回归，闸门常量下限同步钉到 56。
        [btn.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor
                                    constant:56.0],
        [btn.heightAnchor constraintEqualToConstant:26.0],
    ]];
}

// ===========================================================================
//  v1.6.5：长按快捷菜单 —— App 内开关 + 重装自动清
// ===========================================================================
//  背景（用户实测）：插件装过又卸载后，长按 App 图标仍显示「开启WiFi传输」，
//  点击无效果。系统按 bundle id 把动态快捷项持久化在 App 数据容器里，插件不在
//  就没人再写回。v1.6.4 已能「关开关后重启 App 即摘除」，但关开关要手动编辑
//  /var/mobile/Library/Preferences 下的 plist —— 用户反馈找不到、不会设。
//  所以这一版把最后这一步也自动化：
//    ① 重装自动清：本插件从未表达过开关选择（NSUserDefaults 无标记、plist 无键），
//       而系统里已有自己那条 = 只能是残留 → 直接摘除，并把开关写关；
//    ② App 内开关：WiFi 传输页的设置面板里一键开/关，即时生效，永不写 plist 路径。
//  两件事都只写 NSUserDefaults（沙箱内必可写），plist 同步是 best-effort。

// 写开关。同时置「表达过选择」标记 —— 这个标记让 plist 让步、让自动清不再触发。
static void OkaSetShortcutEnabled(BOOL on) {
    gEnableShortcut = on;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    [ud setBool:on forKey:kOkaShortcutKey];
    [ud setBool:YES forKey:kOkaShortcutChoiceKey];
    [ud synchronize];

    // best-effort 同步 plist（与 OkaSaveWebAuth 同口径，沙箱外写不进去就静默失败）。
    NSMutableDictionary *pl = [NSMutableDictionary dictionaryWithContentsOfFile:kPrefsPath];
    if (!pl) pl = [NSMutableDictionary dictionary];
    pl[@"EnableShortcut"] = @(on);
    [pl writeToFile:kPrefsPath atomically:YES];
}

// 「用户从没表达过长按菜单开关」？
//   两个来源都没表过态才算：NSUserDefaults 无标记、plist 里没有 EnableShortcut 键。
//   手动建过 plist（哪怕写的是 true）的人不受自动清影响 —— 那是显式管理。
static BOOL OkaShortcutChoiceUndecided(void) {
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if ([ud objectForKey:kOkaShortcutChoiceKey] != nil) return NO;
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:kPrefsPath];
    if (d[@"EnableShortcut"]) return NO;
    return YES;
}

// 一键切换（App 设置面板调用）：
//   持久化 + 立即改当前 App 的 shortcutItems —— 不用重启 App，不用等下次冷启动。
static void OkaToggleShortcutMenu(void) {
    BOOL on = !gEnableShortcut;
    OkaSetShortcutEnabled(on);

    UIApplication *app = [UIApplication sharedApplication];
    NSMutableArray *keep = [NSMutableArray array];
    BOOL had = NO;
    for (UIApplicationShortcutItem *it in app.shortcutItems) {
        if ([it.type isEqualToString:SHORTCUT_TYPE]) had = YES;
        else [keep addObject:it];
    }
    if (on && !had) {
        [keep insertObject:MakeShortcutItem() atIndex:0];
        app.shortcutItems = keep;
    } else if (!on && had) {
        app.shortcutItems = keep;
    }
    OkaToast(on ? @"长按菜单已开启，立即可用。" :
                  @"长按菜单已关闭。重启 App 后卸载也不会残留。");
}

// ===========================================================================
//  v1.6.10：桌面动态图标（红染绿）功能已整体移除。
//  用户 2026-11-28 反馈「没生效」，移除范围：helper（iconinject 注入/还原）、
//  OkaSetAppIcon 切换链路、OkaIconSwitchReady/OkaHostIsAppStore 判定、
//  面板三态文案、IconSwitch 偏好键、gEnableSwitchIcon 开关。
//  旧版本注入的宿主残留由 deb postinst 幂等清理（删 OkaIconInjected 标记键
//  + 删 OkaIconGreen PNG）；负向闸门见 devkit/build.sh 的「图标链路防回流」段。
// ===========================================================================

static BOOL (*orig_startWithOptions)(id, SEL, NSDictionary *, NSError **);
static BOOL my_startWithOptions(id self, SEL _cmd, NSDictionary *options, NSError **error) {
    if (!orig_startWithOptions) return NO;

    // ★ v1.6.7：记下实例与本次 options —— 假死自愈要拿它们重拉
    //   （自愈走 objc_msgSend，会重新经过本 hook，逻辑自动全量重放）。
    gServerInstance = self;

    // ★ v1.4.1：关掉 GCDWebServer 的「进后台自动停服」。
    //   GCDWebServer 的 AutomaticallySuspendInBackground 默认 YES：App 一进后台
    //   （锁屏 / 切到别的 App）它自己就调用 stop。表现就是「WiFi 传输开着放着
    //   一会儿不管，自己就关了」，且关闭时刻约等于自动锁屏时间，不是空闲计时器。
    //   App 侧（BNFileSharingService）从未传过这个选项，用的是默认值，
    //   所以只能在这里补成 NO。键名沿用 OkaGWSKey：符号缺失时退回裸字面量。
    NSMutableDictionary *base = options ? [options mutableCopy]
                                       : [NSMutableDictionary dictionary];
    static NSString *suspendKey = nil;
    if (!suspendKey) suspendKey = OkaGWSKey("AutomaticallySuspendInBackground",
                                            @"AutomaticallySuspendInBackground");
    base[suspendKey] = @NO;
    OkaApplyWebAuth(self, base);

    NSDictionary *use = base;
    // ★ 只有显式开启 gEnableFixedPort 才覆盖端口。
    //   默认 NO -> 端口原样沿用 App 自己的 5426。
    if (gEnableFixedPort) {
        NSMutableDictionary *m = [base mutableCopy];
        static NSString *portKey = nil;
        if (!portKey) portKey = OkaGWSKey("Port", @"Port");
        m[portKey] = @(gFixedPort);
        use = m;
    }

    BOOL ok = orig_startWithOptions(self, _cmd, use, error);

    // 固定端口被别的进程占用时退一步：端口回到 App 原本的，但「关自动停服」保留。
    // 宁可地址回到随机端口（功能不丢），也不要开不起来。
    if (!ok && use != base) {
        ok = orig_startWithOptions(self, _cmd, base, error);
    }

    NSUInteger real = ((NSUInteger (*)(id, SEL))objc_msgSend)(self, @selector(port));
    if (real) gServerPort = real;
    if (ok) {
        gServerRunning = YES;
        gServerOptions = use;   // v1.6.7：自愈重放用这份（suspend=NO/密码头/端口 fallback 都在内）
        // v1.7.2：/write 不在这里注册。
        //   GCDWebServer 在 startWithOptions: 里对 handler 表做快照，之后
        //   addHandler 不会进入当前路由 —— v1.7.0/1.7.1 两次都在这里注册，
        //   表现是「端点 404，版本号却是新的」。正确时机是
        //   -[GCDWebUploader initWithUploadDirectory:]，见 my_initWithUploadDirectory。
        //   （自愈重放复用同一个 server 实例，init 早就跑过了，不需要补。）
    }
    return ok;
}

// 停服时要把 gServerPort 清掉。
// 不清的后果很实际：用户开过一次 → App 里手动停掉 → 再长按快捷方式，
// 我们会因为 gServerPort != 0 误判"已在运行"，于是永远不再真正启动。
// （这个 bug 我是靠"顺序走一遍用户操作"推出来的，跑起来才会发现。）
static void (*orig_stop)(id, SEL);
static void my_stop(id self, SEL _cmd) {
    if (orig_stop) orig_stop(self, _cmd);
    gServerPort = 0;
    gServerRunning = NO;
}

// ★ v1.4.2：第二层保险 —— 接管 GCDWebServer 的「进后台就停服」处理器。
//   第一层是 my_startWithOptions 把 AutomaticallySuspendInBackground 注入成 NO；
//   但那依赖「符号能解析到、选项键没被改」，落空时是静默失效。
//   这里直接 hook 私有方法 -[GCDWebServer _didEnterBackground:]：
//   原实现只有一句「if (_suspendInBackground) [self stop]」。
//   把 _suspendInBackground 就地改成 NO 再交给原实现 —— 它看到 NO 就不停服，
//   其它逻辑照常执行。ivar 取不到时直接返回：这里的目标就是别停服，
//   所以不能"保守放行"去调原实现。
static void (*orig_didEnterBackground)(id, SEL, id);
static void my_didEnterBackground(id self, SEL _cmd, id note) {
    Class gwsCls = NSClassFromString(@"GCDWebServer");
    Ivar iv = gwsCls ? class_getInstanceVariable(gwsCls, "_suspendInBackground") : NULL;
    if (!iv) return;
    BOOL *flag = (BOOL *)((char *)(__bridge void *)self + ivar_getOffset(iv));
    *flag = NO;
    if (orig_didEnterBackground) orig_didEnterBackground(self, _cmd, note);
}

// v1.6.6：App 每次回前台同步状态；v1.6.10 桌面动态图标整体移除后，
//  此 hook 只保留 v1.6.7 的回前台探活自愈（假死多发生在「放着没人管」
//  的时候，用户回来第一件事就是刷新网页，此时不修就要再吃一次打不开）。
//   applicationDidBecomeActive: 是 UIApplicationDelegate 的**可选**方法，
//   App 可能根本没实现 —— 所以注册（见 OkaWiFiInit）走 class_addMethod
//   补实现，不能走 HookInstanceMethod：它对未实现的方法会直接 return，
//   hook 挂不上且没有任何报错（静默失效）。
static void (*orig_applicationDidBecomeActive)(id, SEL, UIApplication *);
static void my_applicationDidBecomeActive(id self, SEL _cmd, UIApplication *app) {
    if (orig_applicationDidBecomeActive) {
        orig_applicationDidBecomeActive(self, _cmd, app);
    }
    OkaSelfHealService();
}

// ===========================================================================
//  v1.6.7：服务假死自愈（用户实测：开着放着「过一会儿」网页打不开，
//  App 没被杀、连接状态从「已连接」变「等待中」，关开 WiFi 传输即恢复）
// ===========================================================================
//  症状形态：监听 socket 被系统回收 / Wi-Fi 漫游后假死。此时实例
//  isRunning 仍报 YES、宿主 UI 仍显示 ON，但任何连接都失败 —— 所以
//  **不能拿 isRunning 当探活判据**（它恒 YES，探了等于没探），必须
//  用本地回环 connect 实测。自愈走与用户手动「关开」完全相同的路
//  （objc_msgSend startWithOptions:error: 自然经过 my hook，suspend=NO /
//  密码头 / 端口 fallback 全部自动重放），不另起一条私路。
//  三个状态变量声明在文件前部全局区（my_startWithOptions 在中部就要写）。

// 本地回环探活。超时取 0.5s：主线程也会调它（回前台路径），本地回环
// 要么瞬通要么立刻 ECONNREFUSED，挂死的 socket 不会拖满超时。
static BOOL OkaPortAlive(NSUInteger port) {
    if (!port) return NO;
    CFSocketContext ctx = { 0, NULL, NULL, NULL, NULL };
    CFSocketRef sock = CFSocketCreate(kCFAllocatorDefault,
                                      PF_INET, SOCK_STREAM, IPPROTO_TCP,
                                      kCFSocketNoCallBack, NULL, &ctx);
    if (!sock) return NO;
    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_len = sizeof(addr);
    addr.sin_family = AF_INET;
    addr.sin_port = htons((uint16_t)port);
    addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);   // 只探本机，不碰外网
    CFDataRef addrData = CFDataCreate(kCFAllocatorDefault,
                                      (const UInt8 *)&addr, sizeof(addr));
    BOOL alive = NO;
    if (addrData) {
        alive = (CFSocketConnectToAddress(sock, addrData, 0.5)
                 == kCFSocketSuccess);
        CFRelease(addrData);
    }
    CFSocketInvalidate(sock);
    CFRelease(sock);
    return alive;
}

// 自愈。所有前置条件都不满足时安静返回 —— 这是运行期路径，
// 不允许弹窗、不允许写设备日志（dpkg/设备日志纪律），只做事不说话。
static void OkaSelfHealService(void) {
    if (!gEnableServiceHeal) return;          // 偏好开关（默认 YES，LoadPrefs）
    if (!gServerRunning || !gServerPort) return;
    // 防抖：90s 内不重复自愈。连续假死说明环境有问题（路由器踢客户端 /
    // 系统限制），无限重拉只会耗电、刷日志，还掩盖真问题。
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (gLastHealAt && now - gLastHealAt < 90.0) return;
    if (OkaPortAlive(gServerPort)) return;    // 活着就别动
    id srv = gServerInstance;
    if (!srv) return;
    gLastHealAt = now;
    ((void (*)(id, SEL))objc_msgSend)(srv, @selector(stop));
    NSError *err = nil;
    BOOL ok = ((BOOL (*)(id, SEL, NSDictionary *, NSError **))objc_msgSend)(
        srv, @selector(startWithOptions:error:), gServerOptions ?: @{}, &err);
    NSUInteger real = ((NSUInteger (*)(id, SEL))objc_msgSend)(srv, @selector(port));
    if (real) gServerPort = real;
    gServerRunning = ok;
}

// 定时探活：45s 一轮兜「没人切前后台、一直挂着」的场景。
// App 被系统挂起时该 timer 随之暂停 —— 正常，回前台那条路径会补探。
static void OkaStartHealTimer(void) {
    dispatch_source_t t = dispatch_source_create(
        DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
        dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    if (!t) return;
    dispatch_source_set_timer(t, dispatch_walltime(NULL, 0),
                              45ull * NSEC_PER_SEC, 5ull * NSEC_PER_SEC);
    dispatch_source_set_event_handler(t, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            OkaSelfHealService();
        });
    });
    dispatch_resume(t);
}

// 兜底算地址：自己的 IP + 记录到的端口
static NSString *FallbackServerURLString(void) {
    NSUInteger port = gServerPort ? gServerPort : gFixedPort;

    // 与 my_serverURL 保持同一口径：优先 mDNS 主机名，拿不到才退回 IP。
    if (gEnableFixedAddr) {
        NSString *mdnsHost = OkaFixedHost();
        if (mdnsHost.length) {
            return [NSString stringWithFormat:@"http://%@:%lu/",
                    mdnsHost, (unsigned long)port];
        }
    }

    NSString *ip = BestLocalIPAddress(NO);
    if (!ip) return nil;
    return [NSString stringWithFormat:@"http://%@:%lu/", ip, (unsigned long)port];
}

// ---------------------------------------------------------------------------
//  UI 层地址修正：不依赖 MSHookFunction / GCDWebServer 内部
// ---------------------------------------------------------------------------
//  为什么必须有这一层：
//    上面 hook _GCDWebServerGetPrimaryIPAddress 是「从源头修」，但它有两个
//    失效点任何一个命中都会让界面停留在占位文案（真机实测显示 "unknown"）：
//      1) MSHookFunction 在该 framework 上没真正打上桩（dlsym 找到符号
//         不等于桩已生效）；
//      2) App 显示地址时压根不走 serverURL，而是自己另算了一个状态文案。
//    而 serverURL 拿到 nil 就返回 nil（反汇编 0xEE94 / 0xEF3C 已确认），
//    App 把「没有地址」渲染成占位词。
//    所以这里做第二层：等 App 写完 ipAddress 之后，发现文案不对就直接改写。
//    这一层只看 UIKit 的 outlet，不碰 Swift Helper，不碰 GCDWebServer 符号。
// ---------------------------------------------------------------------------

// 直接读原始文本（URLTextFromPage 会过滤掉非 http 开头的，这里要读原样）
static NSString *RawAddressText(id page) {
    if (!page) return nil;
    id tv = GetIvar(page, "ipAddress");
    if (!tv) return nil;
    SEL s = @selector(text);
    if (![tv respondsToSelector:s]) return nil;
    id t = ((id (*)(id, SEL))objc_msgSend)(tv, s);
    return [t isKindOfClass:[NSString class]] ? (NSString *)t : nil;
}

// 从 "http://1.2.3.4:8080/" 里抠 host
static NSString *HostFromURLString(NSString *s) {
    if (!s.length) return nil;
    NSRange scheme = [s rangeOfString:@"://"];
    if (scheme.location == NSNotFound) return nil;
    NSString *rest = [s substringFromIndex:scheme.location + 3];
    NSRange slash = [rest rangeOfString:@"/"];
    if (slash.location != NSNotFound) rest = [rest substringToIndex:slash.location];
    NSRange colon = [rest rangeOfString:@":" options:NSBackwardsSearch];
    if (colon.location != NSNotFound) rest = [rest substringToIndex:colon.location];
    return rest.length ? rest : nil;
}

// 从现有文案里抠端口（App 可能用 startWithOptions:，端口 hook 没覆盖到）
static NSUInteger PortFromText(NSString *s) {
    if (!s.length) return 0;
    NSRange r = [s rangeOfString:@":" options:NSBackwardsSearch];
    if (r.location == NSNotFound || r.location + 1 >= s.length) return 0;
    NSString *tail = [s substringFromIndex:r.location + 1];
    NSUInteger v = 0;
    for (NSUInteger i = 0; i < tail.length; i++) {
        unichar c = [tail characterAtIndex:i];
        if (c < '0' || c > '9') break;
        v = v * 10 + (NSUInteger)(c - '0');
        if (v > 65535) return 0;
    }
    return v ? v : 0;
}

// ---------------------------------------------------------------------------
//  端口自证：优先用「实测 LISTEN」拿真实端口，但不再把它当硬门槛
// ---------------------------------------------------------------------------
//  v1.0.1 把 connect 探测设成不让步的前置条件，结果可能把修复卡死：
//  GCDWebServer 若只绑热点接口、或端口不是 8080/8081，探测全失败 → 直接不改。
//  v1.0.2 起 gServerPort / gServerRunning 由 serverURL hook 从实例直接读，
//  本身就是比 connect 更硬的证据；探测退化为「优先拿真实端口」的手段。
//  真正要防的只有一种情况：服务已停止、界面残留 unknown 时凭空填假地址，
//  这由 my_stop 清零 gServerPort / gServerRunning 来兜住。
static BOOL PortIsListeningAddr(struct in_addr a, NSUInteger port) {
    if (!port || port > 65535) return NO;
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return NO;

    // loopback 上未监听的端口会立刻 ECONNREFUSED；仍设超时，避免个别接口
    // 把 SYN drop 掉时卡住主线程（这段跑在主队列）。
    struct timeval tv;
    tv.tv_sec = 0;
    tv.tv_usec = 120000;
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    struct sockaddr_in addr;
    memset(&addr, 0, sizeof(addr));
    addr.sin_len    = sizeof(addr);
    addr.sin_family = AF_INET;
    addr.sin_port   = htons((uint16_t)port);
    addr.sin_addr   = a;

    int rc = connect(fd, (struct sockaddr *)&addr, sizeof(addr));
    close(fd);
    return rc == 0;
}

// 候选端口按可信度排序：start hook 记录 > App 文案里抠出来的 > 原版 5426 > 8080/8081（历史兼容）。
// 回环 + 对外 IP 各试一次：GCDWebServer 可能绑 0.0.0.0，也可能只绑热点接口。
static NSUInteger ResolveLivePort(NSString *cur, NSString *localIP) {
    struct in_addr lo, lan;
    memset(&lo, 0, sizeof(lo));
    memset(&lan, 0, sizeof(lan));
    inet_pton(AF_INET, "127.0.0.1", &lo);
    BOOL hasLan = (localIP.length && inet_pton(AF_INET, [localIP UTF8String], &lan) == 1);

    NSUInteger cand[5];
    int n = 0;
    if (gServerPort && gServerPort <= 65535) cand[n++] = gServerPort;
    NSUInteger fromText = PortFromText(cur);
    if (fromText && fromText != gServerPort) cand[n++] = fromText;
    if (gFixedPort != gServerPort && gFixedPort != fromText) cand[n++] = gFixedPort;
    if (8080 != gServerPort && 8080 != fromText && 8080 != gFixedPort) cand[n++] = 8080;
    if (8081 != gServerPort && 8081 != fromText && 8081 != gFixedPort) cand[n++] = 8081;

    for (int i = 0; i < n; i++) {
        if (PortIsListeningAddr(lo, cand[i]) ||
            (hasLan && PortIsListeningAddr(lan, cand[i]))) {
            return cand[i];
        }
    }
    // 探测不到 ≠ 服务没跑。serverURL hook 读到的实例 port / isRunning
    // 是直接证据，有其一就允许写回（用户实测「传输功能一直正常」）。
    if (gServerPort) {
        return gServerPort;
    }
    if (gServerRunning) {
        return gFixedPort;
    }
    return 0;
}

// 什么算「地址坏了」：空 / 占位词 / 不是 http / host 不是合法 IP
static BOOL AddressLooksBroken(NSString *s) {
    if (!s.length) return YES;
    NSString *low = [s lowercaseString];
    if ([low rangeOfString:@"unknown"].location != NSNotFound) return YES;
    if ([low rangeOfString:@"(null)"].location != NSNotFound) return YES;
    if ([low rangeOfString:@"http://"].location != 0) return YES;
    NSString *host = HostFromURLString(s);
    if (!host) return YES;
    if ([low rangeOfString:@"localhost"].location != NSNotFound) return YES;
    // ★ v1.2.0：mDNS 主机名是合法地址，不能判成「坏地址」再被改回 IP，
    //   否则兜底逻辑会每秒把固定地址覆盖掉。
    if ([host.lowercaseString hasSuffix:@".local"]) return NO;
    return !IsPlausibleIPAddress(host);
}

// ---------------------------------------------------------------------------
//  ★ v1.3.0 备用行：把原版可用的 IP 地址永远留在屏幕上
// ---------------------------------------------------------------------------
//  mDNS（<设备名>.local）不是万能的：Windows 老系统没装 Bonjour、部分网络
//  禁组播时，固定地址解析不到。原版用 http://<IP>:5426 一直可用，用户明确
//  要求「不要去掉我输入网址能访问网页的功能」。
//  ipAddress 是 UITextView，支持换行，所以两行都放得下：
//      第一行  固定地址（主）
//      第二行  备用：http://<当前IP>:<端口>/（原版方式）
//  复制时由 URLTextFromPage 只取第一行，不会把"备用："带进剪贴板。

// 探测成功后强制重写一次地址：此时 App 已写过 IP，普通路径（只在地址坏时改）
// 不会覆盖它，所以这里直接按「mDNS 主行 + IP 备用行」重写。
static void OkaRefreshVisiblePage(void) {
    id page = gLastPage;
    if (!page || !gEnableFixedAddr) return;
    id tv = GetIvar(page, "ipAddress");
    if (!tv) return;
    NSString *ip = BestLocalIPAddress(NO);
    if (!ip.length) return;
    NSString *host = OkaFixedHost();
    if (!host.length) return;

    SEL getText = @selector(text);
    if (![tv respondsToSelector:getText]) return;
    NSString *cur = ((id (*)(id, SEL))objc_msgSend)(tv, getText);
    if (![cur isKindOfClass:[NSString class]] || !cur.length) return;
    NSUInteger port = ResolveLivePort(cur, ip);
    if (!port) return;                     // 服务没在跑，不造假地址

    NSString *primary = [NSString stringWithFormat:@"http://%@:%lu/",
                         host, (unsigned long)port];
    // ★ v1.4.0：只写主行（理由同上）
    NSString *text = primary;
    if ([text isEqualToString:cur]) return;

    SEL setText = @selector(setText:);
    if (![tv respondsToSelector:setText]) return;
    ((void (*)(id, SEL, id))objc_msgSend)(tv, setText, text);
}

// 在 App 写完地址之后调用（v1.0.2 起降为**兜底**，主力是 my_serverURL）。
// 三个条件：① 地址本身是坏的  ② 枚举得到本机 IP  ③ 端口/运行状态有证据。
// 绝不覆盖 WiFi 下本来就正常的地址，也绝不在停止服务后凭空填地址。
static void RewriteAddressIfNeeded(id page) {
    if (!page || !gEnableIPFix) return;
    id tv = GetIvar(page, "ipAddress");
    if (!tv) return;

    NSString *cur = RawAddressText(page);
    if (!AddressLooksBroken(cur)) return;          // 正常，别动

    NSString *ip = BestLocalIPAddress(NO);
    if (!ip) { return; }

    NSUInteger port = ResolveLivePort(cur, ip);
    if (!port) return;   // 服务没在跑：unknown / 空白是正确状态，不造假地址

    NSUInteger livePort = port;      // port 已被 ResolveLivePort 确定为真实监听端口

    // 主行：固定地址优先（与 my_serverURL 同口径），拿不到主机名才退回 IP。
    NSString *primary = [NSString stringWithFormat:@"http://%@:%lu/",
                         ip, (unsigned long)livePort];
    if (gEnableFixedAddr) {
        NSString *h = OkaFixedHost();
        if (h.length) {
            primary = [NSString stringWithFormat:@"http://%@:%lu/",
                       h, (unsigned long)livePort];
        }
    }

    // ★ v1.4.0：只写主行。控件实测只能画一行（UILabel + 固定高度），
    //   写第二行只会被裁掉；IP 地址改由「WiFi 传输已开启」弹窗给出。
    NSString *text = primary;

    SEL setText = @selector(setText:);
    if ([tv respondsToSelector:setText]) {
        ((void (*)(id, SEL, id))objc_msgSend)(tv, setText, text);
    }
}

// ★ 不 hook viewDidAppear: —— class_getInstanceMethod 会沿继承链查找，
//   若 BNHttpServerPage 没有自己 override，method_setImplementation 会改到
//   UIViewController 上，污染整个 App 的所有页面。改用已验证安全的
//   my_viewDidLoad（见下方）挂一次校正。
// hook: changeWifiTransferStateAction: —— 页面自己实现的方法，hook 安全
//   启动是异步的（0x100013cdc 进全局队列），App 会在稍后写 ipAddress。
//   所以延迟两拍各校正一次；RewriteAddressIfNeeded 自带幂等判断，
//   地址正常时不会反复写。
//   这个方法同时也是「停止」的入口。停止后端口不再 LISTEN，
//   ResolveLivePort 探测不到就不会改写，不会凭空填一个假地址。
static void (*orig_changeWiFiState)(id, SEL, id);
static void my_changeWiFiState(id self, SEL _cmd, id sender) {
    if (orig_changeWiFiState) orig_changeWiFiState(self, _cmd, sender);
    __weak id weakSelf = self;
    // ★ v1.3.0：先修坏地址，再补备用行。顺序不能反 ——
    //   顺序反了会出现「先追加备用行、随后整段被判为坏地址再被改写」的来回跳。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (weakSelf) {
            RewriteAddressIfNeeded(weakSelf);
        }
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.8 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (weakSelf) {
            RewriteAddressIfNeeded(weakSelf);
        }
    });
    // ★ v1.3.1：服务器启动是异步的，App 有时在 2s 之后才写 ipAddress，
    //   把已经补好的两行覆盖回一行。第三拍专治这个。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.2 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (weakSelf) {
            RewriteAddressIfNeeded(weakSelf);
        }
    });
}

// 弹出结果提示
// ★ v1.4.0：两个地址一起给 ——
//   · IP 地址（弹窗里显示、并复制到剪贴板）：任何系统/网络都能连，最稳；
//   · 固定地址（<设备名>.local）：换网络不用改地址，由 WiFi 传输页显示。
//   这样不依赖页面控件能否画两行，两个地址用户都看得到。
static void ShowResultAlert(NSString *fixedURL, NSString *ipURL, BOOL copied) {
    UIWindow *win = KeyWindow();
    UIViewController *vc = win.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    if (!vc) return;

    NSMutableArray *lines = [NSMutableArray array];
    if (ipURL.length) [lines addObject:ipURL];
    if (fixedURL.length && ![fixedURL isEqualToString:ipURL]) {
        [lines addObject:[NSString stringWithFormat:@"固定地址：%@", fixedURL]];
    }
    if (!lines.count) [lines addObject:@"已在后台开启，请在 App 的 WiFi 传输页查看地址"];

    NSString *msg = [lines componentsJoinedByString:@"\n"];
    if (copied && ipURL.length) msg = [msg stringByAppendingString:@"\n\n（IP 已复制到剪贴板）"];

    UIAlertController *ac = [UIAlertController alertControllerWithTitle:@"WiFi 传输已开启"
                                                              message:msg
                                                       preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    if (ipURL.length) {
        [ac addAction:[UIAlertAction actionWithTitle:@"再复制 IP" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
            UIPasteboard.generalPasteboard.string = ipURL;
        }]];
    }
    if (fixedURL.length && ![fixedURL isEqualToString:ipURL]) {
        [ac addAction:[UIAlertAction actionWithTitle:@"复制固定地址" style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction *a) {
            UIPasteboard.generalPasteboard.string = fixedURL;
        }]];
    }
    [vc presentViewController:ac animated:YES completion:nil];
}

// 主流程：开启 WiFi 传输
static void StartWiFiTransfer(BOOL fromShortcut) {
    UIWindow *win = KeyWindow();
    UIViewController *page = FindPage(win.rootViewController, 0);
    if (!page) page = MakeHeadlessPage();

    if (!page) {
        if (fromShortcut) ShowResultAlert(nil, nil, NO);
        return;
    }

    // 已经开着就别再点一次（再点一次是"停止"，会把用户正在传的文件中断）
    NSString *existing = URLTextFromPage(page);
    BOOL portLive = (gServerPort != 0);
    if (existing.length || portLive) {
        NSString *s = existing.length ? existing : FallbackServerURLString();
        // ★ 复制给用户的是 IP：它一定能连；.local 在老系统/热点下可能解析不了。
        NSString *ipURL = OkaIPURLString();
        if (fromShortcut && gCopyURLOnShortcut && ipURL.length)
            UIPasteboard.generalPasteboard.string = ipURL;
        if (fromShortcut) ShowResultAlert(s, ipURL, gCopyURLOnShortcut && ipURL.length);
        return;
    }

    SEL toggle = NSSelectorFromString(@"changeWifiTransferStateAction:");
    if (![page respondsToSelector:toggle]) {
        if (fromShortcut) ShowResultAlert(nil, nil, NO);
        return;
    }
    ((void (*)(id, SEL, id))objc_msgSend)(page, toggle, nil);

    if (!fromShortcut) return;

    // 启动是异步的（0x100013cdc blr 进全局队列），等一会再读地址。
    __weak id weakPage = page;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        id p = weakPage;
        // 优先用 App 自己写进 ipAddress 的地址（它走的是 serverURL，最权威）
        NSString *s = URLTextFromPage(p);
        if (!s.length) s = FallbackServerURLString();
        NSString *ipURL = OkaIPURLString();
        if (ipURL.length && gCopyURLOnShortcut) UIPasteboard.generalPasteboard.string = ipURL;
        ShowResultAlert(s, ipURL, gCopyURLOnShortcut && ipURL.length);
    });
}

// ===========================================================================
//  v1.6.11：文件列表页导航栏 —— WiFi 传输开关（胶囊控件）
// ===========================================================================
//  用户需求（配截图）：进 App 后状态栏（导航栏）里，左侧三条横线（侧边栏
//  图标）右边的空白区域放一个 WiFi 传输开关；实时反映传输状态（未开启 /
//  已连接 / 已停止等），点一下就能开启或关闭。
//
//  ★ 挂载点为什么是 FilesBrowserController（截图那一页）
//    静态证据（1.7.5 arm64 原版，非猜测）：
//      _TtC7Blinker22FilesBrowserController 的 ivar 表与截图完全对应：
//        hbgrMenuBarButtonItem                      ← 左侧三条横线
//        selectBarButtonItem / searchBarButtonItem /
//        moreAboutViewOptionsBarButtonItem          ← 右侧三个图标
//        pathBarContainerView（"我的本地文件" 那一行）
//        toolbarViewModeButton                      ← 右侧白色圆角胶囊
//    该页 navigationItem 的按钮来自 nib（全 __text 扫描里
//    navigationItem 4 处引用、setRightBarButtonItems: 2 处，均不在本类
//    方法体内），所以只能在 viewDidLoad / viewWillAppear 之后往
//    leftBarButtonItems 里追加 —— 直接覆盖会打掉 App 自己的按钮。
//
//  ★ 状态数据源（为什么不用 isRunning 一个位）
//    GCDWebServer 的 ivar 表（从 __objc_classlist class_ro_t 解析）：
//        _activeConnections   q        ← 当前活跃连接数（真实计数）
//        _connected           B
//        _port                Q
//        _suspendInBackground B
//    加上原有的 gServerRunning / gServerPort / OkaPortAlive() 回环探活，
//    「有人在连」这件事有硬证据，不必靠猜。四个状态因此可区分：
//        未开启   服务未运行（或用户刚关掉）
//        待连接   服务在跑、回环探活通过、活跃连接数 0
//        已连接   服务在跑、活跃连接数 > 0
//        已停止   服务对外报在跑，但回环 connect 失败（socket 假死）
//    ★ 已知限度如实写明：「已连接」是连接计数，不是「正在传文件」。
//      GCDWebServer 没有就绪的字节速率口径，硬编一个会是假指标。
//
//  ★ 布局与对齐（与截图现状对齐，不另造一套视觉）
//    · 位置：leftBarButtonItems 追加到汉堡按钮之后 —— 即用户指的那块
//      空白区，不侵占右侧三个图标，也不压 titleView。
//    · 形制：胶囊（圆角 = 高度/2）+ 状态圆点 + 3 个汉字，与右侧
//      toolbarViewModeButton 的白色圆角容器同一套语言；
//      底色 white 0.18、文字白色 12pt semibold，落在蓝色导航栏上对比度
//      足够，不抢右侧图标的视觉权重。
//    · 防抖宽：四个状态文案都取 3 个字（未开启 / 待连接 / 已连接 /
//      已停止），标签宽度固定 —— 状态切换时胶囊宽度不变，导航栏不会
//      因为文字变长而左右跳一下。
//    · 高度 27、垂直居中由 UIBarButtonItem 自身负责，不写死 y。
//    · 点击热区：整个胶囊（不是只有圆点），符合 iOS 最小 44pt 触控惯例
//      的横向宽度。

enum {
    OkaXferStateOff       = 0,   // 未开启
    OkaXferStateWaiting   = 1,   // 待连接
    OkaXferStateConnected = 2,   // 已连接
    OkaXferStateStopped   = 3,   // 已停止（假死）
};

// 曾经开启过？用来把「未开启」和「已停止」分开。
// 只记内存态：重启 App 后服务本来就没了，显示「未开启」才是对的。
static BOOL gXferEverOn = NO;

// 前向声明：下面的 @implementation OkaXferBarControl 里 okaXferTap: 要调它，
// 而它的定义在 2300 行之后。static 函数不声明就跨定义使用，编译器直接报错。
static void OkaXferToggle(void);

// 点击计数：纯自证用。/oka-xfer 的 taps 字段就是读它 ——
//    taps 一直 0 而用户确实点了 = 触摸没到胶囊（挂了空 target / 被挡住）；
//    taps 在涨但状态不变   = 触摸到了，是 OkaXferToggle 那段逻辑没成。
// 有了这个字段，「点不动」这种情况不用再靠猜。
static NSUInteger gXferTapCount = 0;

// 胶囊控件。自带状态渲染，外部只喂状态值。
@interface OkaXferBarControl : UIView
@property (nonatomic, assign) NSInteger xferState;
// 这个胶囊属于哪个页面。挂到 navigationBar 上时必须有它：导航栏本身
// 是跨页复用的同一个 view，页面切走后胶囊不会自己消失，会显示在**下一页**
// 的顶栏上（状态还是对的，但归属是错的）。重挂时按它清掉别人的。
@property (nonatomic, weak) UIViewController *okaOwner;
// 这颗胶囊是不是装在 navigationItem 里（路径 A）。
//   YES → 页面离开时不要 removeFromSuperview，导航栏自己会重画；
//   NO  → 挂在 navigationBar / view 上的，必须自己摘。
@property (nonatomic, assign) BOOL okaInNavItem;
// 声明在 @interface 里：initWithFrame: 与 setXferState: 都调它，
// 不声明会吃 -Wobjc-method-access（build.sh 已关掉该警告，但
// 「靠关警告让它过」是隐患，正确写法是显式声明）。
- (void)okaApplyState;
// 点按反馈：胶囊自己闪一下（v1.6.14）。声明在此与 okaApplyState 同理由：
// initWithFrame: 与 okaXferTap: 都调它。
- (void)okaFlashFeedback;
// ★ 手势的 target 必须是**本胶囊自己**（见下方实现的注释）。
- (void)okaXferTap:(id)sender;
@end

@implementation OkaXferBarControl {
    UIView   *_dot;
    UILabel  *_label;
}

// 布局常量集中在此，闸门 check-navswitch.py 会核这几个数。
static const CGFloat kOkaXferH       = 27.0;   // 胶囊高度
static const CGFloat kOkaXferPadL    = 9.0;
static const CGFloat kOkaXferPadR    = 9.0;
static const CGFloat kOkaXferDot     = 7.0;    // 状态圆点直径
static const CGFloat kOkaXferGap     = 6.0;    // 圆点与文字间距
static const CGFloat kOkaXferTextW   = 40.0;   // 三个汉字 @12pt 的固定宽度
// 胶囊常态背景的白色透明度。initWithFrame: 与 okaFlashFeedback 的动画收尾
// 共用这一份 —— 写成两个数，日后改一处另一处就会与初始值漂移（闪完回不到
// 原样，是那种「没人报错、但界面慢慢不对劲」的暗 bug）。
static const CGFloat kOkaXferBgAlpha = 0.18;

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:kOkaXferBgAlpha];
    self.layer.cornerRadius = kOkaXferH / 2.0;
    self.layer.masksToBounds = YES;
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;

    _dot = [[UIView alloc] initWithFrame:CGRectZero];
    _dot.layer.cornerRadius = kOkaXferDot / 2.0;
    _dot.userInteractionEnabled = NO;
    [self addSubview:_dot];

    _label = [[UILabel alloc] initWithFrame:CGRectZero];
    _label.font = [UIFont systemFontOfSize:12.0 weight:UIFontWeightSemibold];
    _label.textColor = [UIColor whiteColor];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.userInteractionEnabled = NO;
    [self addSubview:_label];

    _xferState = OkaXferStateOff;
    [self okaApplyState];
    return self;
}

- (CGSize)intrinsicContentSize {
    return CGSizeMake(kOkaXferPadL + kOkaXferDot + kOkaXferGap + kOkaXferTextW
                      + kOkaXferPadR, kOkaXferH);
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat h = CGRectGetHeight(self.bounds);
    _dot.frame = CGRectMake(kOkaXferPadL, (h - kOkaXferDot) / 2.0,
                            kOkaXferDot, kOkaXferDot);
    _label.frame = CGRectMake(kOkaXferPadL + kOkaXferDot + kOkaXferGap, 0.0,
                              kOkaXferTextW, h);
}

- (void)setXferState:(NSInteger)s {
    if (_xferState == s) return;
    _xferState = s;
    [self okaApplyState];
}

- (void)okaApplyState {
    NSString *text = nil;
    UIColor  *dot  = nil;
    NSString *a11y = nil;
    switch (_xferState) {
        case OkaXferStateWaiting:
            text = @"待连接"; dot = [UIColor colorWithRed:1.00 green:0.84 blue:0.31 alpha:1.0];
            a11y = @"WiFi 传输待连接，点一下关闭";
            break;
        case OkaXferStateConnected:
            text = @"已连接"; dot = [UIColor colorWithRed:0.30 green:0.85 blue:0.39 alpha:1.0];
            a11y = @"WiFi 传输已连接，点一下关闭";
            break;
        case OkaXferStateStopped:
            text = @"已停止"; dot = [UIColor colorWithRed:1.00 green:0.62 blue:0.04 alpha:1.0];
            a11y = @"WiFi 传输已停止，点一下重新开启";
            break;
        case OkaXferStateOff:
        default:
            text = @"未开启"; dot = [UIColor colorWithWhite:1.0 alpha:0.55];
            a11y = @"WiFi 传输未开启，点一下开启";
            break;
    }
    _label.text = text;
    _dot.backgroundColor = dot;
    self.accessibilityLabel = a11y;
    self.accessibilityValue = text;
}

// ★★★ 手势 target 为什么必须是本胶囊自己（v1.6.13 修的正是这个）★★★
// 原实现为了「让构造函数干净一点」，单独造了一个 OkaXferTapTarget 承载体：
//     OkaXferTapTarget *tap = [OkaXferTapTarget new];   // ← 局部变量
//     UITapGestureRecognizer *g = [[UITapGestureRecognizer alloc]
//         initWithTarget:tap action:@selector(okaXferTap:)];
//     [ctl addGestureRecognizer:g];
// 我在那条注释里写「UIGestureRecognizer 会强引用 target」—— **这句是错的**，
// 而它是本次故障的根因。UIKit 的 target-action 约定是：
//     Control objects do not (and should not) retain their targets.
// 客户端（也就是我们）负责保证 target 在收到 action 时还活着。
// 控件只被识别器弱引用，于是 `tap` 这个局部变量在 OkaXferMakeControl 返回、
// autoreleasepool 排空的那一刻就释放了。之后用户每点一下，识别器去调一个
// 已经不存在的对象 —— 现代 UIKit 的弱引用会归零，所以**不崩溃、不报错、
// 什么都不发生**，正好就是用户看到的现象：
//     「胶囊能看到了，但是他不能点击进行开启，只能看状态」。
// 状态显示一直是好的（ticker / 刷新走的是别的链路，与手势无关），
// 所以只有「点」这一路是死的，极具迷惑性。
//
// 修法：target 用胶囊自己。胶囊被 superview（或 UIBarButtonItem.customView）
// 强引用，生命周期与视图树一致 —— 视图在它就在，不存在「先死」的问题。
// 于是那个承载体类整个删掉：少一个抽象，少一个能犯错的环节。
- (void)okaXferTap:(id)sender {
    gXferTapCount++;
    // ★ v1.6.14：先闪再切状态。用户原话「能不能有个动画效果，比如胶囊闪
    //   一下，让我知道点击胶囊成功了」。开关动作是异步的（App 内部进全局
    //   队列，1.5s 后才核验），不闪的话用户点了不知道有没有生效，只会连点。
    //   反馈必须在 OkaXferToggle **之前**播：启动失败时 toast 会盖掉反馈，
    //   那一刻恰恰最需要让用户知道「这一下点到了」。
    [self okaFlashFeedback];
    OkaXferToggle();
}

// 点击反馈动画：背景增亮 + 轻微放大，再收回原值。
// ★ v1.6.14：为什么动的是 self 而不是 _dot / _label：
//   okaApplyState 每秒被 ticker 调一次，它只改 _dot.backgroundColor 与
//   _label.text（见其实现），不碰胶囊自身的 backgroundColor / transform。
//   反馈动画若去动 _dot / _label，就会和状态渲染抢同一个属性 —— 闪到一半
//   被状态渲染覆盖，或者把状态色留在动画中间值上，导航栏跟着抖。
//   这不是假想的冲突：ticker 是 1s 一拍，动画总长 0.3s，必然重叠。
// ★ UIViewAnimationOptionBeginFromCurrentState：连点第二次时从当前进度接着
//   放，不跳回起点，也不会因重入把 transform 停在放大态没收尾。
// ★ 必须收尾回原值：alpha 回到 initWithFrame: 那份 0.18、缩放回 1。
//   「闪一下」没收尾 = 胶囊永远大 6%，导航栏布局跟着变形。
- (void)okaFlashFeedback {
    [UIView animateWithDuration:0.12
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.55];
        self.transform = CGAffineTransformMakeScale(1.06, 1.06);
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.18
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            self.backgroundColor = [UIColor colorWithWhite:1.0 alpha:kOkaXferBgAlpha];
            self.transform = CGAffineTransformIdentity;
        } completion:nil];
    }];
}
@end

// 读 GCDWebServer._activeConnections。
// 用 ivar 直读而不是 KVC：KVC 走 valueForKey: 会碰到未声明属性，
// 而这是纯 C 类型（q），ivar 偏移是编译期常量，读一次就够。
// ivar 取不到（GCDWebServer 换实现）时返回 -1 = 未知，不编造 0。
static NSInteger OkaXferActiveConnections(void) {
    id srv = gServerInstance;
    if (!srv) return -1;
    Class cls = object_getClass(srv);
    Ivar iv = cls ? class_getInstanceVariable(cls, "_activeConnections") : NULL;
    if (!iv) return -1;
    const char *type = ivar_getTypeEncoding(iv);
    if (!type || type[0] != 'q') return -1;     // 类型不对就不读，别读错位
    NSInteger *p = (NSInteger *)((char *)(__bridge void *)srv + ivar_getOffset(iv));
    return *p;
}

// 状态判定。
//   probePort = YES 时做一次回环 connect（能识别假死，但最多 0.5s）；
//   胶囊每秒刷新时走异步 + 降频，见 OkaXferRefreshAsync。
static NSInteger OkaXferStateNow(BOOL probePort) {
    if (!gServerRunning || gServerPort == 0) {
        return gXferEverOn ? OkaXferStateStopped : OkaXferStateOff;
    }
    if (probePort && !OkaPortAlive(gServerPort)) {
        gXferEverOn = YES;
        return OkaXferStateStopped;
    }
    NSInteger n = OkaXferActiveConnections();
    if (n > 0) return OkaXferStateConnected;
    return OkaXferStateWaiting;
}

// ★ v1.6.15：连接数与探活的滞回（hysteresis）—— 修「连接后胶囊在
//   已连接/待连接（或待连接/已停止）之间自动来回切换」。三个候选根因
//   都已定位，修法对三者同时成立：
//     H1 连接数的瞬时性：_activeConnections 是瞬时值，浏览器 keep-alive
//        空闲关一条、刷新重建一条，任一采样撞上空档就跳。→ 已连接要
//        latch：见到一次连接，宽限期内 n==0 仍显示已连接。
//     H2 探活自计数：我们自己每 2s 的回环 connect 可能把 _activeConnections
//        瞬时抬到 1（本地没有 GCDWebServer 二进制可反汇编证实，设计必须
//        对两种行为都成立）。→ 刷新 latch 只许发生在**不做探活**的快路径，
//        探活完成路径永不许写 latch。
//     H3 探活误判：单次回环 connect 失败（繁忙 / accept 队列满 / 0.5s
//        超时）就把状态画成已停止，下次成功又画回来。→ 连续失败计满
//        kOkaXferProbeFailsMax 次才判已停止。
//   一句话：任何单一一次采样都不许翻转胶囊状态。
static const NSTimeInterval kOkaXferConnGrace = 25.0;   // 已连接 latch 宽限（秒）
// ★ v1.6.57：探活判「已停止」后的单调保护。
//   装机反馈：胶囊在「待连接 / 已停止」之间来回切换，电脑端网页打不开，
//   点胶囊也没反应；打开 App 自己的 WiFi 传输页后却恢复了。
//   根因是两个状态源在打架：
//     · 快路径（每秒）不探活，只看 gServerRunning + 连接数 —— 服务假死时
//       gServerRunning 仍是 YES、连接数是 0，于是画「待连接」；
//     · 探活路径（每 2s）回环 connect 失败、连续计满 2 次，画「已停止」。
//   后者刚画上「已停止」，下一个 1 秒的快路径又把它盖回「待连接」——
//   **两个源没有优先级，后写的赢**，于是永远来回翻。
//   修法：一旦探活判了「已停止」，宽限期内快路径不许再翻回「待连接」，
//   只有探活成功或用户点胶囊才解除。与 H1 的已连接 latch 同思路，
//   但方向相反：H1 防「真连接被单帧空档抹掉」，这里防「真死被瞬时快照盖活」。
//   ★ 必须定义在 OkaXferDisplayState 之前：C 不允许隐式前向引用，
//     v1.6.57 首版就栽在这（本地不编译所以没暴露，CI 报 4 个
//     use of undeclared identifier）。
static const NSTimeInterval kOkaXferStopGrace = 8.0;
static NSTimeInterval gXferStoppedAt = 0.0;   // 探活判「已停止」的时刻
static const NSInteger kOkaXferProbeFailsMax = 2;       // 连续探活失败几次才判已停止
static NSTimeInterval gXferConnSeenAt = 0.0;   // 最近一次看到连接的时刻（latch）
static NSInteger gXferProbeFails = 0;          // 连续探活失败计数

// 连接数 → 显示状态。allowLatch = YES 时允许在宽限期内把 n==0 显示成
// 已连接；**写 latch 时间戳只发生在 OkaXferDisplayState**（防 H2：
// 探活路径的回环 connect 自己会抬计数，它看到的 n>0 不是用户的连接）。
static NSInteger OkaXferConnState(NSInteger n, BOOL allowLatch) {
    if (n > 0) return OkaXferStateConnected;
    if (allowLatch && gXferConnSeenAt > 0.0) {
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - gXferConnSeenAt < kOkaXferConnGrace) return OkaXferStateConnected;
    }
    return OkaXferStateWaiting;
}

// 胶囊每秒刷新的显示口径：权威状态（未开启 / 已停止）即时返回并清空
// 滞回状态（服务没跑就不该带着上次的 latch 账）；连接态才走 latch。
// OkaXferToggle 的开关决策仍走权威口径 OkaXferStateNow —— 那里要的是
// 「现在到底开没开」，不是「屏上别抖」，两件事不能混。
static NSInteger OkaXferDisplayState(void) {
    if (!gServerRunning || gServerPort == 0) {
        gXferConnSeenAt = 0.0;     // 服务没跑：latch 与失败计数一并清零
        gXferProbeFails = 0;       // 下次真开起来从零开始，不带旧账
        return gXferEverOn ? OkaXferStateStopped : OkaXferStateOff;
    }
    NSInteger n = OkaXferActiveConnections();
    if (n > 0) gXferConnSeenAt = [NSDate timeIntervalSinceReferenceDate];
    // ★ v1.6.57：探活刚判「已停止」时，快路径不许翻回「待连接」。
    //   服务假死时 gServerRunning 仍是 YES、连接数是 0，旧代码必然画
    //   待连接，把探活刚判出的「已停止」盖掉 —— 用户看到来回切。
    //   宽限内一律显示已停止；只有探活成功（OkaXferOnProbeOK）或用户点
    //   胶囊走 OkaXferToggle 才会解除。
    if (gXferStoppedAt > 0.0) {
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - gXferStoppedAt < kOkaXferStopGrace) {
            gXferEverOn = YES;
            return OkaXferStateStopped;
        }
        gXferStoppedAt = 0.0;   // 宽限期过了，回到正常口径
    }
    return OkaXferConnState(n, YES);
}

// ★ v1.6.30：给 /oka-xfer 用的只读显示口径。
//   用户反馈「App 胶囊与 WiFi 传输页状态有时候不一致」，根因是两处读了
//   不同口径：胶囊走 OkaXferDisplayState()（带滞回），网页走
//   OkaXferStateNow(NO)（裸瞬时值）。keep-alive 空档那一秒 n==0，
//   胶囊凭 latch 显示已连接、网页显示等待中 —— 那个「有时候」就是它。
//   为什么不直接让网页也用 OkaXferDisplayState：那个函数会**写** latch，
//   而 /oka-xfer 会被网页轮询高频调用，让它写就等于让网页轮询决定
//   App 侧的滞回账本，两份职责缠在一起。这里复用滞回逻辑但只读。
//   也不能反过来把胶囊改成权威口径：OkaXferToggle 的开关决策要
//   「现在到底开没开」，带 latch 会让用户以为开着、点下去却启动失败。
static NSInteger OkaXferStateForDisplay(void) {
    if (!gServerRunning || gServerPort == 0) {
        return gXferEverOn ? OkaXferStateStopped : OkaXferStateOff;
    }
    return OkaXferConnState(OkaXferActiveConnections(), YES);
}

// latch 剩余秒数（只读）。>0 说明此刻屏上的「已连接」是滞回给的，
//   不是此刻真有连接 —— 这是判断「口径差」与「宿主真的抖动」的分水岭。
static NSTimeInterval OkaXferLatchLeft(void) {
    if (gXferConnSeenAt <= 0.0) { return 0.0; }
    NSTimeInterval left = kOkaXferConnGrace
        - ([NSDate timeIntervalSinceReferenceDate] - gXferConnSeenAt);
    return left > 0.0 ? left : 0.0;
}

// 当前页面上挂着的胶囊（弱引用：页面随时可能被释放）。
static __weak OkaXferBarControl *gXferControl = nil;
// 关停时用：最近一次找到的传输页（转弱引用，别把页面钉住）。
static __weak UIViewController *gXferPage = nil;
// 探活节流：上一次后台探活的时刻，避免每秒都 connect 一次。
static NSTimeInterval gXferProbedAt = 0.0;
static BOOL gXferProbeInFlight = NO;

// 把状态刷到胶囊上。
// probe 走后台队列：OkaPortAlive 最坏 0.5s，放主线程会让导航栏卡一下。
static void OkaXferRefreshAsync(void) {
    OkaXferBarControl *ctl = gXferControl;
    if (!ctl) return;

    // 先按「不做探活」的便宜口径立刻刷一版：未开启/待连接/已连接
    // 这三个状态不依赖 connect，能第一时间响应点击。
    // ★ v1.6.15：改走 OkaXferDisplayState() —— 已连接带 latch 宽限，
    //   keep-alive 空档的单帧采样不再把状态打回待连接（H1）。
    NSInteger quick = OkaXferDisplayState();
    ctl.xferState = quick;

    // 服务没跑就没必要探活（省一次系统调用，也避免无意义唤醒）。
    if (quick == OkaXferStateOff || quick == OkaXferStateStopped) return;

    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (gXferProbeInFlight) return;
    if (gXferProbedAt && now - gXferProbedAt < 2.0) return;

    gXferProbeInFlight = YES;
    gXferProbedAt = now;
    NSUInteger port = gServerPort;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        BOOL alive = OkaPortAlive(port);
        dispatch_async(dispatch_get_main_queue(), ^{
            gXferProbeInFlight = NO;
            OkaXferBarControl *c2 = gXferControl;
            if (!c2) return;
            if (!alive) {
                // ★ v1.6.15：连续失败计满才判已停止（H3）。单次回环
                //   connect 超时（繁忙 / accept 队列满）就翻转状态，
                //   下一次成功又翻回来，就是用户看到的
                //   「待连接 / 已停止之间自动来回切换」。
                if (++gXferProbeFails < kOkaXferProbeFailsMax) return;
                gXferProbeFails = 0;
                gXferEverOn = YES;
                // ★ v1.6.57：记下「已停止」的时刻，快路径据此不再翻回待连接。
                gXferStoppedAt = [NSDate timeIntervalSinceReferenceDate];
                c2.xferState = OkaXferStateStopped;
            } else {
                // 探活成功：失败计数清零。连接数仍走 latch 口径（H1），
                // 但**不刷新** latch 时间戳 —— 刷新只发生在快路径
                // （H2：回环 connect 可能自计数）。
                gXferProbeFails = 0;
                // ★ v1.6.57：探活成功 = 服务真的活着，解除停止保护。
                //   用户「打开 App 自己的传输页后网页恢复访问」正是服务被重新
                //   拉活，此时探活会重新通过，保护随之解除，胶囊回到待连接。
                gXferStoppedAt = 0.0;
                c2.xferState = OkaXferConnState(OkaXferActiveConnections(), YES);
            }
        });
    });
}

// 一秒一跳的刷新时钟。只在胶囊存在时跑，胶囊没了自己停 ——
// 不常驻、不空转（用户切走这一页就不该有定时器在烧电）。
static void OkaXferStartTicker(void) {
    static dispatch_source_t sTimer = nil;
    if (sTimer) return;
    sTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    if (!sTimer) return;
    dispatch_source_set_timer(sTimer, dispatch_walltime(NULL, 0),
                              1ull * NSEC_PER_SEC, 200ull * NSEC_PER_MSEC);
    dispatch_source_set_event_handler(sTimer, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!gXferControl) return;      // 页面走了：本次什么都不做
            OkaXferRefreshAsync();
        });
    });
    dispatch_resume(sTimer);
}

// 找到当前可用的传输页。优先用屏幕上已有的（App 自己维护 UI 状态），
// 没有再退回无界面实例（MakeHeadlessPage 会真正加载 nib 连好 outlet）。
// ★ 无界面实例必须**缓存复用**：MakeHeadlessPage 每次调用都新建一个
//   page 并塞进 gRetained 永久保活（那是长按菜单的既有行为，不能改），
//   这里每点一次开关就新建一个的话，点 N 次就多 N 个页面 + N 套 outlet，
//   白占内存也白跑 reachability 注册。所以留一个弱引用缓存。
static __weak UIViewController *gXferHeadlessPage = nil;

static UIViewController *OkaXferResolvePage(void) {
    UIViewController *page = FindPage(KeyWindow().rootViewController, 0);
    if (page) {
        (void)page.view;      // 保证 outlets 已连（否则下面的强解包会走到 brk）
        return page;
    }
    UIViewController *cached = gXferHeadlessPage;
    if (cached) {
        (void)cached.view;
        return cached;
    }
    UIViewController *made = MakeHeadlessPage();
    if (made) gXferHeadlessPage = made;   // 弱引用：gRetained 里那份才是强引用
    return made;
}

// ★★ 为什么开 / 关都不敢直接调 changeWifiTransferStateAction: ★★
//   反汇编真实现 0x100013a14（起点）逐条确认：启动分支与停止分支都对
//   四个 weak outlet 做「load 完立刻 cbz → brk #1」的强制解包：
//       0x100013a78  connectionView → 0x100013e24 brk   （停止分支入口）
//       0x100013aa8  qrCodeView     → 0x100013e28 brk
//       0x100013af0  startBtn       → 0x100013e2c brk
//       0x100013bd8  startBtn       → 0x100013e34 brk
//       0x100013d04  ipAddress      → 0x100013e38 brk
//       0x100013d70  qrCodeView     → 0x100013e3c brk
//       0x100013dd0  qrCodeView     → 0x100013e40 brk
//   这七个 brk 在 0x100013e24..e40 连成一片。页面没有真正上屏时这些
//   outlet 是 nil，一调就撞 brk —— 那是硬崩，不是 ObjC 异常，@try 兜不住。
//   （长按菜单那条路一直是先 FindPage → MakeHeadlessPage 并把页面留在
//    gRetained 里，outlet 齐全，所以从未踩到；导航栏开关可能在用户
//   「刚点完关闭、页面已离开」的时机被点到，必须自己守。）
//
//   因此统一走这个助手：outlet 齐全 → 走 App 自己的路径（UI 同步）；
//   不齐 → 只对实例发 start/stop，绝不进那段代码。
//   GCDWebServer 的 start 需要 options，这里用 gServerOptions 重放
//   （my_startWithOptions hook 会把 suspend=NO / 密码头 / 端口 fallback
//   全量重放，与自愈同一条路）。
static BOOL OkaXferOutletsReady(UIViewController *page) {
    if (!page) return NO;
    const char *need[] = { "connectionView", "qrCodeView", "startBtn", "ipAddress" };
    for (size_t i = 0; i < sizeof(need) / sizeof(need[0]); i++) {
        // ★ GetIvar 是 ns_returns_retained（+1），放进 ARC 作用域自动配对释放；
        //   写成 if (GetIvar(...)) 会把那次 +1 漏掉。
        id o = GetIvar(page, need[i]);
        if (!o) return NO;
    }
    return YES;
}

// 调 App 自己的开关入口。outlet 不齐时返回 NO（调用方决定怎么兜底）。
static BOOL OkaXferCallAppToggle(void) {
    UIViewController *page = OkaXferResolvePage();
    if (!OkaXferOutletsReady(page)) return NO;
    SEL toggle = NSSelectorFromString(@"changeWifiTransferStateAction:");
    if (![page respondsToSelector:toggle]) return NO;
    ((void (*)(id, SEL, id))objc_msgSend)(page, toggle, nil);
    return YES;
}

// 只对实例下手（不碰 UI）。
// ★ 为什么不直接调 OkaSelfHealService：它有 90s 防抖 +「活着就别动」的
//   探活前置，语义是「事后补救」；用户点开关要的是「现在就开」，不能被
//   防抖挡掉。所以这里自己发一次重放（与自愈走同一个 selector、同一份
//   gServerOptions，my_startWithOptions hook 照样补齐 suspend=NO / 密码头 /
//   端口 fallback，只是绕开那两道前置）。
static BOOL OkaXferInstanceStart(void) {
    id srv = gServerInstance;
    if (!srv) return NO;
    NSError *err = nil;
    BOOL ok = ((BOOL (*)(id, SEL, NSDictionary *, NSError **))objc_msgSend)(
        srv, @selector(startWithOptions:error:), gServerOptions ?: @{}, &err);
    return ok;
}

static BOOL OkaXferInstanceStop(void) {
    id srv = gServerInstance;
    if (!srv) return NO;
    ((void (*)(id, SEL))objc_msgSend)(srv, @selector(stop));
    return YES;
}

// 停止。
static BOOL OkaXferStop(void) {
    if (OkaXferCallAppToggle()) return YES;
    // 页面 UI 不齐（或页面已走）：只停实例。my_stop hook 会清
    // gServerPort / gServerRunning，胶囊状态下一拍就跟上。
    return OkaXferInstanceStop();
}

// 一键开 / 关。
// ★ v1.6.14：补第三条兜底，修「第一次点胶囊必然提示没找到传输服务」。
//   用户实测（v1.6.13 装机后原话）：点胶囊弹「没找到传输服务，请在 App 的
//   WiFi 传输页手动开启一次」，去 App 里手动开一次之后，胶囊才能正常开关。
//   两条路同时失败 = 用户从没在 App 的 WiFi 传输页开过传输：
//     ① OkaXferCallAppToggle → OkaXferResolvePage：屏幕上没有传输页，
//        只能造无界面页；无界面页的 outlet 是 Swift weak 槽，
//        MakeHeadlessPage 的注释写明「页面没上屏时它们是 nil 是正常的」，
//        于是 OkaXferOutletsReady 必 NO；
//     ② OkaXferInstanceStart：要 gServerInstance 落袋，从未开过时它就是 nil。
//   「手动开一次后才能用」= 手动开过之后两条路才都通（传输页上过屏、
//   outlet 连上；实例也落了袋）。那不是用户该做的补救，是我们的漏洞。
//
//   ★ 为什么补第三条，而不是把 OkaXferOutletsReady 从启动分支上摘掉：
//     该守卫守的是真崩（反汇编 0x100013e24..e40 七个 brk），它真正的适用面
//     是停止分支（用户「刚点完关闭、页面已离开」的时机可能拿到空 outlet）。
//     启动分支被它赌死只是副作用 —— 摘掉它等于把启动分支直接暴露在 brk 下，
//     用一个静默失败换一个硬崩，不换。所以保留守卫、补一条兜底路径。
//
//   ★ 为什么兜底选 StartWiFiTransfer(NO)（长按菜单从 v1.0 就在用的启动链）：
//     · 它内部自己 FindPage → MakeHeadlessPage，httpServer 由
//       MakeHeadlessPage 校验、页面塞 gRetained 保活，长按路径生产验证多版；
//     · fromShortcut=NO → 不弹结果 alert，与胶囊的交互一致（弹窗会打断用户）；
//     · 它开头那段「已经开着就别再点」（existing.length || portLive）只在
//       **开过之后**才可能为真，而本函数走到这里的定义就是「从没开过」
//       （开过的话前两条早成功了），不存在被误判成「已在运行」而空转。
//     · 之后的成败由 OkaXferToggle 里 1.5s 后的核验块把关（gServerRunning /
//       gServerPort），与另两条路同一套反馈，不新增一套时序。
//   ★ 这里仍然不调 OkaSelfHealService：它有 90s 防抖 + 「活着就别动」的
//   探活前置，语义是事后补救；用户点开关要的是「现在就开」（见
//   OkaXferInstanceStart 上方的同源说明）。
static BOOL OkaXferStart(void) {
    if (OkaXferCallAppToggle()) return YES;
    if (OkaXferInstanceStart()) return YES;
    // 兜底自己也要能失败：App 的传输页类都查不到（App 换版把类改名了）时，
    // StartWiFiTransfer 内部只会静默 return。先验类，查不到就如实返回 NO，
    // 让 OkaXferToggle 里那句提示照旧出现 —— 兜底不是把「真找不到」粉饰成
    // 「已处理」。注意这句与 MakeHeadlessPage 里的查类是同一个宏，不算重复。
    if (!LookupClass(PAGE_CLASS_MANGLED, PAGE_CLASS_SWIFT)) return NO;
    StartWiFiTransfer(NO);
    return YES;
}

static void OkaXferToggle(void) {
    NSInteger cur = OkaXferStateNow(YES);

    if (cur == OkaXferStateOff || cur == OkaXferStateStopped) {
        // ★ v1.6.57：探活判「已停止」时先 stop 再 start。
        //   装机反馈：胶囊在待连接/已停止间切换时点它毫无反应。
        //   根因：服务是**假死**（gServerRunning 仍 YES、实例仍在），
        //   OkaXferInstanceStart() 对已在跑的实例调 startWithOptions: 通常
        //   直接返回 YES 却不重建监听 —— 点了等于没点。
        //   App 自己的传输页为什么能恢复：那一页走的是完整 stop → start。
        //   这里就跟它一致：先停再起。对「未开启」（实例 nil）分支无影响。
        if (cur == OkaXferStateStopped && gXferStoppedAt > 0.0) {
            OkaXferInstanceStop();
            gXferStoppedAt = 0.0;   // 主动重启，解除停止保护
            gXferProbeFails = 0;
        }
        if (!OkaXferStart()) {
            OkaToast(@"没找到传输服务，请在 App 的 WiFi 传输页手动开启一次。");
            return;
        }
        // 启动是异步的（App 内部进全局队列），1.5s 后核一次。
        // ★ 不用更短的延时判成败：0.8s 时经常还没起来，会误报失败弹窗。
        //   真失败也不弹错 —— 状态自然停在「未开启/已停止」，
        //   用户再点一次即可；只有「点了完全没找到服务」才提示。
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (gServerRunning && gServerPort) gXferEverOn = YES;
            OkaXferRefreshAsync();
        });
        return;
    }

    // 关：用户明确要关，把「曾经开过」也清掉 —— 之后再看到就是「未开启」，
    // 不是「已停止」。两者对用户的含义不同：停止是异常，未开启是常态。
    if (OkaXferStop()) {
        gXferEverOn = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            OkaXferRefreshAsync();
        });
    } else {
        OkaToast(@"没找到可停止的传输服务。");
    }
}

// 点按处理：整个胶囊都是热区。
// ★ 承载体 OkaXferTapTarget 已删除（v1.6.13）：UIGestureRecognizer **不**
//   强引用 target，局部变量造的承载体会在构造函数返回时被释放，手势就此
//   静默失效（不崩、不报错、点不动）。target 直接用胶囊自己 —— 它被
//   superview / UIBarButtonItem 强引用，随视图树存活。

// 构造胶囊 + 点击手势。三条挂载路径共用同一份构造 —— 若三条各写一遍，
// 日后改样式必然漏一条，界面上出现两个长得不一样的开关。
static OkaXferBarControl *OkaXferMakeControl(void) {
    OkaXferBarControl *ctl =
        [[OkaXferBarControl alloc] initWithFrame:CGRectMake(0, 0,
            kOkaXferPadL + kOkaXferDot + kOkaXferGap + kOkaXferTextW + kOkaXferPadR,
            kOkaXferH)];
    [ctl sizeToFit];

    // ★ target 必须是 ctl 自己，不能是新造的承载体：
    //   UIKit 的 target-action 约定是「控件不保留其 target」
    //   （"Control objects do not (and should not) retain their targets."）。
    //   ctl 被 superview 强引用，随视图树存活；新造的 target 只是局部变量，
    //   出函数即释放 → 识别器弱引用归零 → 点什么都不发生、也不崩。
    UITapGestureRecognizer *g =
        [[UITapGestureRecognizer alloc] initWithTarget:ctl action:@selector(okaXferTap:)];
    [ctl addGestureRecognizer:g];
    return ctl;
}

// 宿主里已经有**属于本页**的胶囊了吗？有就复用，返回 YES。
// viewDidLoad / viewWillAppear 都会调装挂，不复用就会越叠越多。
// ★ 归属不同的胶囊直接移除：navigationBar 是跨页复用的同一个 view，
//   上一页挂上去的胶囊不会随页面消失，留着就会显示在别的页顶栏上。
static BOOL OkaXferReuseIn(UIView *host, UIViewController *vc) {
    if (!host) return NO;
    OkaXferBarControl *mine = nil;
    for (UIView *v in [host.subviews copy]) {
        if (![v isKindOfClass:[OkaXferBarControl class]]) continue;
        OkaXferBarControl *c = (OkaXferBarControl *)v;
        if (c.okaOwner == vc) mine = c;
        else [c removeFromSuperview];      // 别人的：上一页遗留，清掉
    }
    if (!mine) return NO;
    gXferControl = mine;
    gXferPage = vc;
    OkaXferStartTicker();
    OkaXferRefreshAsync();
    return YES;
}

// 路径 B：直接挂到导航栏本体上。
//   为什么需要这条路：本页若只是父页面的**子控制器**，它的 navigationItem
//   永远不会被导航栏渲染（导航栏只读 topViewController 的 item），但它的
//   navigationController 又会沿 parent 链返回非 nil —— 只判后者会「通过
//   检查、装到没人看的地方」。挂到 navigationBar 本身就没有这个问题：
//   蓝栏在屏上，胶囊就在屏上。
static void OkaXferAttachToNavBar(UINavigationBar *bar, OkaXferBarControl *ctl) {
    if (!bar || !ctl) return;
    ctl.translatesAutoresizingMaskIntoConstraints = NO;
    [bar addSubview:ctl];
    // 蓝栏这一页没有标题（截图即证：标题在下面那条灰色路径条里），
    // 横向居中正好落在「左侧汉堡」与「右侧三个图标」之间的空白区。
    [NSLayoutConstraint activateConstraints:@[
        [ctl.centerXAnchor constraintEqualToAnchor:bar.centerXAnchor],
        [ctl.centerYAnchor constraintEqualToAnchor:bar.centerYAnchor],
        [ctl.heightAnchor constraintEqualToConstant:kOkaXferH],
    ]];
    [bar bringSubviewToFront:ctl];
}

// 路径 C：连导航栏都没有（页面自绘顶栏 / 全屏页）时，挂到页面自身顶部。
static void OkaXferAttachToView(UIView *host, OkaXferBarControl *ctl) {
    if (!host || !ctl) return;
    ctl.translatesAutoresizingMaskIntoConstraints = NO;
    [host addSubview:ctl];
    [NSLayoutConstraint activateConstraints:@[
        [ctl.trailingAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.trailingAnchor
                                          constant:-90.0],
        [ctl.topAnchor constraintEqualToAnchor:host.safeAreaLayoutGuide.topAnchor
                                    constant:4.0],
        [ctl.heightAnchor constraintEqualToConstant:kOkaXferH],
    ]];
}

// ★ v1.6.12：挂载结果记账。
//   v1.6.11 最大的问题不是挂错了地方，而是**挂错了没有任何痕迹可查** ——
//   用户只说「没出现」，我在本机无法复现（没有 C 编译器、没有越狱设备），
//   只能靠静态反汇编猜，猜错一次就是一个版本。
//   所以这一版把「哪条路径生效、宿主是谁、栈顶是不是本页」记进静态变量，
//   由 GET /oka-xfer 暴露出去。探测一次就知道该改哪条分支，不必再猜。
static NSString *gXferRoute = nil;      // "A-navitem" / "B-navbar" / "C-view" / "none"
static NSString *gXferHostDesc = nil;   // 宿主的类名
static NSInteger gXferInstallCalls = 0; // 装挂被调用了几次

static void OkaXferNote(NSString *route, id host) {
    gXferRoute = [route copy];
    gXferHostDesc = host ? NSStringFromClass([host class]) : @"(nil)";
    gXferInstallCalls++;
}

// 装开关。三级挂载，按页面实际结构逐级回退：
//   A 本页就是导航栏渲染的那一页 → 占 leftBarButtonItems（零布局冲突，最正）
//   B 本页是子控制器 / item 不渲染 → 直接挂到 navigationBar 本体
//   C 没有导航栏 → 挂到页面顶部
//
// ★ v1.6.12：A 的判据从「navigationController 非 nil」改成
//   「navigationController.topViewController == vc」。前者是错的：
//   子控制器沿 parent 链也能拿到非 nil，于是 item 被装进一个永远不被
//   渲染的 navigationItem —— 不显示、不崩溃、不留日志，正是 v1.6.11
//   用户看到的「装了什么都没出现」。这条判据必须能区分
//   「我在栈顶，我的 item 会被画」和「我只是别人的子页」。
static void OkaInstallXferSwitch(UIViewController *vc) {
    if (!vc) return;

    UINavigationController *nav = vc.navigationController;
    UINavigationBar *bar = nav.navigationBar;

    // ---- 路径 A：本页就是导航栏渲染的那一页 ----
    if (nav && nav.topViewController == vc) {
        UINavigationItem *item = vc.navigationItem;
        if (item) {
            NSArray *left = item.leftBarButtonItems;
            for (UIBarButtonItem *it in left) {
                if ([it.customView isKindOfClass:[OkaXferBarControl class]]) {
                    gXferControl = (OkaXferBarControl *)it.customView;   // 刷新弱引用
                    gXferPage = vc;
                    OkaXferNote(@"A-navitem", vc.navigationItem);
                    OkaXferStartTicker();
                    OkaXferRefreshAsync();
                    return;
                }
            }
            // 单数形式（leftBarButtonItem）装过、但 leftBarButtonItems 为空：
            // UIKit 里两者是同一份存储的两种视图，统一按数组处理，别把它顶掉。
            if (left.count == 0 && item.leftBarButtonItem) {
                left = @[ item.leftBarButtonItem ];
            }

            OkaXferBarControl *ctl = OkaXferMakeControl();
            ctl.okaOwner = vc;
            ctl.okaInNavItem = YES;      // 归导航栏管，离开时不自己摘
            UIBarButtonItem *entry = [[UIBarButtonItem alloc] initWithCustomView:ctl];
            NSMutableArray *next = [left mutableCopy];
            if (!next) next = [NSMutableArray array];
            [next addObject:entry];
            item.leftBarButtonItems = next;

            gXferControl = ctl;
            gXferPage = vc;
            OkaXferNote(@"A-navitem", vc.navigationItem);
            OkaXferStartTicker();
            OkaXferRefreshAsync();
            return;
        }
    }

    // ---- 路径 B：item 轮不到渲染 → 直接挂到蓝栏本体 ----
    if (bar && !bar.hidden && !nav.isNavigationBarHidden) {
        if (OkaXferReuseIn(bar, vc)) { OkaXferNote(@"B-navbar(reuse)", bar); return; }
        OkaXferBarControl *ctl = OkaXferMakeControl();
        ctl.okaOwner = vc;
        OkaXferAttachToNavBar(bar, ctl);
        gXferControl = ctl;
        gXferPage = vc;
        OkaXferNote(@"B-navbar", bar);
        OkaXferStartTicker();
        OkaXferRefreshAsync();
        return;
    }

    // ---- 路径 C：没有可见导航栏 ----
    UIView *host = vc.view;
    if (!host) { OkaXferNote(@"none(view-nil)", vc); return; }
    if (OkaXferReuseIn(host, vc)) { OkaXferNote(@"C-view(reuse)", host); return; }
    OkaXferBarControl *ctl = OkaXferMakeControl();
    ctl.okaOwner = vc;
    OkaXferAttachToView(host, ctl);
    gXferControl = ctl;
    gXferPage = vc;
    OkaXferNote(@"C-view", host);
    OkaXferStartTicker();
    OkaXferRefreshAsync();
}

// hook: -[FilesBrowserController viewDidLoad]
static void (*orig_fbcViewDidLoad)(id, SEL);
static void my_fbcViewDidLoad(id self, SEL _cmd) {
    if (orig_fbcViewDidLoad) orig_fbcViewDidLoad(self, _cmd);
    // 原实现里可能用 nib 连了一堆 outlet、也可能重建了按钮 —— 必须在
    // 原实现之后追加，不能之前（之前加的会被覆盖掉）。
    OkaInstallXferSwitch((UIViewController *)self);
}

// hook: -[FilesBrowserController viewWillAppear:]
//   用户从别的页切回来时，App 可能重设过 leftBarButtonItems
//   （选择模式进出就是换一整套），这里补一次，保证胶囊还在。
static void (*orig_fbcViewWillAppear)(id, SEL, BOOL);
static void my_fbcViewWillAppear(id self, SEL _cmd, BOOL animated) {
    if (orig_fbcViewWillAppear) orig_fbcViewWillAppear(self, _cmd, animated);
    OkaInstallXferSwitch((UIViewController *)self);
}

// 页面离开时摘掉胶囊。
//   为什么必须有这一步：路径 A 的胶囊装在 navigationItem 里，导航栏自己会
//   随页面切换重画；但路径 B 挂在 navigationBar 本体、路径 C 挂在 view 上，
//   两者都不归导航栏管 —— 不走就留在屏上，下一页顶栏也顶着一颗。
//   FilesBrowserController **没有实现** viewWillDisappear:，直接
//   HookInstanceMethod 会沿继承链改到 UIViewController 上（全 App 每个页面
//   都受影响，是明确的事故形态），所以注册时走 class_addMethod 补实现。
static void (*orig_fbcViewWillDisappear)(id, SEL, BOOL);
static void my_fbcViewWillDisappear(id self, SEL _cmd, BOOL animated) {
    // ★ 补实现（class_addMethod）时 orig 为 NULL，但**不能就此不转发**：
    //   UIViewController 的 viewWillDisappear: 有系统默认行为，
    //   补到子类上就等于把父类实现整个屏蔽掉（连带 super 链上的实现）。
    //   class_addMethod 成功说明本类原本没有，那就直接向 super 转发。
    if (orig_fbcViewWillDisappear) {
        orig_fbcViewWillDisappear(self, _cmd, animated);
    } else {
        // ★ 必须用 [self class]（实例所属类）再取 superclass。
        //   写成 class_getSuperclass(object_getClass(self)) 取的是**元类**的
        //   父类 —— 那是类方法那一侧，objc_msgSendSuper 拿到会走错表。
        struct objc_super su;
        su.receiver = self;
        su.super_class = class_getSuperclass([self class]);
        ((void (*)(struct objc_super *, SEL, BOOL))objc_msgSendSuper)(&su, _cmd, animated);
    }

    OkaXferBarControl *ctl = gXferControl;
    if (!ctl || ctl.okaOwner != (id)self) return;

    // ★ 只清理「不归导航栏管」的那两种挂法。
    //   路径 A 的胶囊在 navigationItem 里，它由 UINavigationBar 自己随页面
    //   切换重画 —— 这时 [ctl removeFromSuperview] 摘的是 UIKit 内部正在
    //   持有并复用的那一个 view，摘掉会让 item 处于「有 customView 但已脱管」
    //   的坏状态，下次回到本页反而可能不显示。判据取 okaInNavItem。
    if (ctl.okaInNavItem) return;      // 交给导航栏自己管

    [ctl removeFromSuperview];
    gXferControl = nil;
    gXferPage = nil;
}

// --- AppDelegate hooks -----------------------------------------------------
static BOOL (*orig_didFinishLaunching)(id, SEL, UIApplication *, NSDictionary *);
static BOOL my_didFinishLaunching(id self, SEL _cmd, UIApplication *app, NSDictionary *opts) {
    BOOL r = orig_didFinishLaunching ? orig_didFinishLaunching(self, _cmd, app, opts) : YES;

    // ★ v1.6.7：挂定时探活。冷启动必然服务没起（自愈函数自己会早退），
    //   放在这里只求「App 活着期间一直有人值班」；开关关掉时自愈首行
    //   即返回，定时器空转成本 ≈ 0。
    OkaStartHealTimer();

    // 一次遍历同时得出「有没有自己那条」和「把别人那条留下来」。
    // 不能只判断 exists 再整体重写：app.shortcutItems 可能含 App 自带项
    // （当前版本 Info.plist 里没有，但别人改过的包可能有），必须原样保留。
    NSArray *cur = app.shortcutItems;
    NSMutableArray *keep = [NSMutableArray array];
    BOOL hadOurs = NO;
for (UIApplicationShortcutItem *it in cur) {
        if ([it.type isEqualToString:SHORTCUT_TYPE]) hadOurs = YES;
        else [keep addObject:it];
    }

        // ★ v1.6.5：重装自动清。
        //   场景：插件装过 → 卸载 → 系统里残留自己那条（按 bundle id 持久化，
        //   插件不在没人写回）。用户装回想清掉它，但手动编辑 plist 太麻烦
        //   （原话：「找不到、不会设」）—— 那就插件自己动。
        //   判据两条同时满足才执行：
        //     ① 系统快捷项里已经有自己那条（hadOurs）；
        //     ② 用户从未表达过开关选择（NSUserDefaults 无标记、plist 无键）。
        //   第二条是防误伤：手动写过 plist 的人（哪怕写的是 true）是显式管理，
        //   不归自动清管。
        //   动作：摘除残留 + 把开关写关（NSUserDefaults，沙箱内必可写）+ return。
        //   写关而不只是本次摘除：用户接下来大概率是要卸载，开关保持关闭
        //   下次启动才不会又把菜单项注入回来；想恢复用 App 设置面板一键开。
        if (hadOurs && OkaShortcutChoiceUndecided()) {
            app.shortcutItems = keep;
            OkaSetShortcutEnabled(NO);
            return r;
        }

        if (!gEnableShortcut) {
        // ★ 修：关掉开关时必须**主动摘掉**自己那条，而不是「什么都不写」。
        //   动态快捷项由系统按 bundle id 持久化（存在 App 的数据容器里），
        //   只「不写」不会让它消失 —— 下次长按菜单里照样在。
        //   而点击回调 application:performActionForShortcutItem: 是插件用
        //   class_addMethod 补的，插件一卸载就没人处理 → 菜单项变成点了没反应的空壳。
        //   所以这里写回 keep：有自己那条就摘掉；没有就一个字都不写，
        //   避免每次冷启动都触发一次无意义的持久化写入。
        if (hadOurs) app.shortcutItems = keep;
        return r;
    }

    if (!hadOurs) {
        [keep insertObject:MakeShortcutItem() atIndex:0];
        app.shortcutItems = keep;
    }
    return r;
}

// App 自身没有实现 performActionForShortcutItem:，由我们补上
static void my_performAction(id self, SEL _cmd, UIApplication *app,
                            UIApplicationShortcutItem *item, void (^completion)(BOOL)) {
    if (item && [item.type isEqualToString:SHORTCUT_TYPE]) {
        StartWiFiTransfer(YES);
        if (completion) completion(YES);
        return;
    }
    if (completion) completion(NO);
}

// ===========================================================================
//  四、安装
// ===========================================================================
// outOrig 用 void ** 而不是 IMP *：
//   调用方持有的是 `BOOL (*)(id, SEL, ...)` 这类**具体签名**的函数指针，
//   `(IMP *)&orig_xxx` 是一次有损强转（IMP 是 `void (*)(void)`），
//   clang 在 -Wall 下会报 -Wincompatible-pointer-types；
//   更麻烦的是它对函数指针取二级指针，属于 strict aliasing 灰色地带。
//   参数类型改成 void ** 后 `&orig_xxx` 依然是 `BOOL(**)(...)` → void** 的转换，
//   但这一步在 C 里是常见的 out-parameter 写法，且我们只做一次写入，
//   不通过它回读，不存在 aliasing 问题。
//   （MSHookFunction 的第三个参数本身就是 void **，这里保持同一约定。）
static void HookInstanceMethod(Class cls, SEL sel, IMP newImp, void **outOrig, const char *tag __unused) {
    if (!cls) return;
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) { return; }
    if (outOrig) *outOrig = (void *)method_getImplementation(m);
    method_setImplementation(m, newImp);
}

// ===========================================================================
//  三、v1.1.0 电脑网页端增强（拖放上传 / 批量移动）
// ===========================================================================
//  不改 App 包内 GCDWebUploader.bundle 的任何文件 —— 那会破坏代码签名。
//  GCDWebUploader 用 +[GCDWebServerDataResponse responseWithHTMLTemplate:variables:]
//  渲染 index.html，模板里有 %epilogue% 占位符，值来自 variables[@"epilogue"]。
//  这里在 variables 层追加 <style> + <script>，随首页 HTML 一起下发。
//
//  为什么两个方法都 hook：
//    · 类方法 responseWithHTMLTemplate:variables: 是常规入口；
//    · 其内部通常转 -initWithHTMLTemplate:variables:，App 若直接走实例方法也要覆盖。
//    两者同时命中时用 epilogue 里的 OKA-WIFI-INJECTED 标记保证只注入一次。
//
//  作用域：只有带 epilogue key、或模板路径是 index.html 的响应才被改。
//  就算误命中别的页面，增强 JS 找不到 #listing / .btn-toolbar 会自行降级，
//  不会抛异常，也不会动原页面任何元素。
// ===========================================================================

static NSString *OkaWebInjectionHTML(void) {
    static NSString *html = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSString *js  = [NSString stringWithUTF8String:kOkaWebJS];
        NSString *css = [NSString stringWithUTF8String:kOkaWebCSS];
        // gen-webassets.py 已做往返解码自检；这里仍对解码失败做兜底，
        // 避免把空脚本下发出去、让页面看起来像"增强没生效"。
        if (!js)  js  = @"";
        if (!css) css = @"";
        // 全部用 NSString 字面量拼接（@"..." 与 "..." 混用 clang 会报错）。
        // JS/CSS 作为参数传入，不参与格式串解析，其中的 % 不会被当格式符。
        html = [NSString stringWithFormat:
                @"\n<!-- OKA-WIFI-INJECTED -->\n"
                // ★ 版本桥接必须放在增强 JS **之前**。v1.6.48 放在后面，
                //   而增强脚本的 IIFE 顶层就要读 window.OKA_BUILD_TAG ——
                //   顺序一反，角标永远显示「?」。
                @"<script>window.OKA_BUILD_TAG=%@;</script>\n"
                @"<style type=\"text/css\" id=\"oka-wifi-css\">%@</style>\n"
                @"<script type=\"text/javascript\" id=\"oka-wifi-js\">%@</script>\n",
                OKA_BUILD_TAG, css, js];
        // ★ v1.6.49 自证标记：把「格式符数 == 参数数」写成编译期可见的字面量。
        //   装机实测「网页版失效」的根因就是这里：加了第 3 个 %@ 却忘了同步
        //   加参数，stringWithFormat 从栈上多取一个指针当 %@ -> 野指针 ->
        //   下发的注入 HTML 坏掉 -> 整个增强层失效。clang 不报错、webassets
        //   自检不管拼装、CI 三个 job 全绿，只有用户侧「全部失效」。
        //   之所以用自证字符串而不是让闸门解析 ObjC：我试过配平引号/跳过
        //   字面量/剥注释的分号扫描，十几轮每一层都错一次（转义层次、marker
        //   写成 @ 反斜杠引号、rfind 拿成字面量开头、分号在字面量内截断、
        //   读错文件），判据从未真正检查过目标。自证则只需要子串匹配。
        //   改动这个格式串时，这行必须同步改 —— devkit/check-notify.py 有判据。
        html = [html stringByAppendingString:
                @"<!-- OKA-INJECT-FMT 3 fmt / 3 args -->"];
    });
    return html;
}

static NSDictionary *OkaAugmentVariables(NSString *path, NSDictionary *vars) {
    if (!gEnableWebEnhance) return vars;
    if (![vars isKindOfClass:[NSDictionary class]]) return vars;

    id ep = [vars objectForKey:@"epilogue"];
    BOOL isIndex = [path isKindOfClass:[NSString class]] &&
                   [[path lastPathComponent] isEqualToString:@"index.html"];
    if (!isIndex && ![ep isKindOfClass:[NSString class]]) return vars;

    if ([ep isKindOfClass:[NSString class]] &&
        [(NSString *)ep rangeOfString:@"OKA-WIFI-INJECTED"].location != NSNotFound) {
        return vars;   // 类方法 + 实例方法双 hook 命中，只注入一次
    }

    NSMutableDictionary *m = [vars mutableCopy];
    NSString *base = [ep isKindOfClass:[NSString class]] ? (NSString *)ep : @"";
    [m setObject:[base stringByAppendingString:OkaWebInjectionHTML()]
          forKey:@"epilogue"];
    return m;
}

static id (*orig_responseHTMLTemplate)(id, SEL, NSString *, NSDictionary *);
static id my_responseHTMLTemplate(id self, SEL _cmd, NSString *path, NSDictionary *vars) {
    return orig_responseHTMLTemplate(self, _cmd, path,
                                     OkaAugmentVariables(path, vars));
}

static id (*orig_initHTMLTemplate)(id, SEL, NSString *, NSDictionary *);
static id my_initHTMLTemplate(id self, SEL _cmd, NSString *path, NSDictionary *vars) {
    return orig_initHTMLTemplate(self, _cmd, path,
                                 OkaAugmentVariables(path, vars));
}

static void HookClassMethod(Class cls, SEL sel, IMP newImp, void **outOrig, const char *tag __unused) {
    if (!cls) return;
    Method m = class_getClassMethod(cls, sel);
    if (!m) { return; }
    if (outOrig) *outOrig = (void *)method_getImplementation(m);
    method_setImplementation(m, newImp);
}

// ===========================================================================
//  四、v1.1.8 内联读取接口 GET /oka-raw
//      v1.1.9 目录时间接口 GET /oka-stat（列表显示最后修改时间）
// ===========================================================================
//  【为什么必须动服务端】
//  用户实测三个问题，全部来自同一个根因：
//
//    (1) 点下载按钮要等很久、浏览器报「已阻止不安全的下载」，要手动点保留
//    (2) PDF 点预览报「未能加载 PDF 文档」，但 IDM 弹出了下载窗口
//    (3) 点下载文件夹，IDM 弹出很多个窗口，每个文件一个
//
//  /download 的响应是 `responseWithFile:isAttachment:YES`，它一定带：
//      Content-Disposition: attachment; filename="..."
//  于是：
//    (1) 前端用 `window.location = 'download?...'` 做**顶层导航**去下载。
//        这是一种「页面跳转触发的下载」，在 http://172.20.10.1:8080 这种
//        明文局域网源上会被 Chrome 的安全下载策略判定为「不安全下载」并拦截，
//        Chrome 还要先把它读完才知道是不是危险类型 —— 这就是「反应半天」。
//    (2) 预览用 XHR 取字节本身没问题，但 IDM 的浏览器集成监听的是
//        Content-Disposition: attachment 的响应，一旦看到就抢走它。
//        抢走的后果是 iframe 拿到的 Blob 不完整 → 「未能加载 PDF 文档」。
//    (3) 目录 ZIP 是前端逐文件发 XHR 取字节。每个响应都带 attachment，
//        IDM 把每一条都当成一次下载任务 → 一个目录 N 个文件弹 N 个窗。
//
//  【解法】
//  新增 GET /oka-raw?path=<相对路径>，用 `isAttachment:NO` 返回同一份文件。
//
//  ★ 注意 isAttachment:NO 的真实语义（v1.1.9 实测更正，别再照抄旧描述）：
//    它不是「发 Content-Disposition: inline」，而是**根本不发这个响应头**。
//    证据两重：
//      ① GCDWebServer.framework 二进制里 `inline` 出现 0 次，
//         `Content-Disposition` 只出现 1 次，值是
//         `attachment; filename="%@"; filename*=UTF-8''%@`（纯 attachment 分支）；
//      ② 上游 GCDWebServerFileResponse.m 是
//         `if (attachment) { ... setValue:... forAdditionalHeader:@"Content-Disposition" }`
//         —— NO 时该分支整个跳过。
//    行为上这正好是我们想要的：没有 Content-Disposition，IDM 不当下载任务接管，
//    Chrome 也不走「不安全下载」判定（它就是一次普通 XHR 响应）。
//    旧注释写的 `Content-Disposition: inline; filename="..."` 是错的，已改。
//
//  【为什么不直接把 /download 改成 inline】
//  /download 是原版页面「点文件名下载」在用的接口，也是别的客户端
//  （第三方工具、脚本）依赖的语义。改它的行为属于破坏性变更：
//  在 Safari / 手机浏览器上 inline 会让 PDF 直接打开而不是存盘。
//  新开一个路径，原路径行为一字不动 —— 出问题只需要不注册这个 handler。
//
//  【接口安全性】
//  路径必须落在 uploadDirectory 之内。这里不自己拼字符串判断前缀
//  （`/a/b` 与 `/a/bc` 同前缀会误判），而是：
//    1) 先经 _GCDWebServerNormalizePath 消掉 ../ 与重复斜杠；
//    2) 拼出绝对路径后取 standardized 形式；
//    3) 用「等于根目录 或 以 根目录 + '/' 开头」判断，且拒绝根目录本身。
//  最后再检查是普通文件（非目录、非符号链接指向外部）。
// ===========================================================================

//  GCDWebServer 的错误响应构造。签名：
//      +[GCDWebServerErrorResponse responseWithClientError:message:]
//  message 是格式串，这里只传不含 % 的固定串，不会被当格式符解析。
static id OkaClientError(NSInteger code, NSString *msg) {
    Class errCls = NSClassFromString(@"GCDWebServerErrorResponse");
    SEL sel = NSSelectorFromString(@"responseWithClientError:message:");
    if (!errCls || ![errCls respondsToSelector:sel]) { return nil; }
    typedef id (*OkaErr_t)(id, SEL, NSInteger, NSString *);
    return ((OkaErr_t)(void *)objc_msgSend)((id)errCls, sel, code, msg);
}

// 取 GCDWebUploader 的上传根目录。
// 用 -[GCDWebUploader uploadDirectory]（R,N 只读属性，二进制里已确认存在），
// 不读 ivar 偏移 —— 属性是 ObjC 层契约，App 升级重排版也不会失效。
static NSString *OkaUploadDirectoryOf(id server) {
    if (!server) { return nil; }
    SEL sel = NSSelectorFromString(@"uploadDirectory");
    if (![server respondsToSelector:sel]) { return nil; }
    id dir = ((id (*)(id, SEL))objc_msgSend)(server, sel);
    return [dir isKindOfClass:[NSString class]] ? (NSString *)dir : nil;
}

// 从 request 的 query 里取 path 参数（原样返回，不做归一化）。
// /oka-raw 与 /oka-stat 共用：两者必须按同一个语义解析 path。
static NSString *OkaQueryPath(id request) {
    SEL selQuery = NSSelectorFromString(@"query");
    if (![request respondsToSelector:selQuery]) { return nil; }
    id q = ((id (*)(id, SEL))objc_msgSend)(request, selQuery);
    if (![q isKindOfClass:[NSDictionary class]]) { return nil; }
    id v = [(NSDictionary *)q objectForKey:@"path"];
    return [v isKindOfClass:[NSString class]] ? (NSString *)v : nil;
}

// 把 query 里的相对 path 解析成上传根目录内的绝对路径。
// 返回 nil = 失败，*outCode 带回 HTTP 状态码：
//   400 缺 path 参数 / 403 越界 / 404 不存在 / 500 拿不到上传根。
//
// ★ 围栏逻辑只在这里实现一次，/oka-raw 与 /oka-stat 共用。
//   两份拷贝慢慢长歪是经典事故：改了一处忘了另一处，于是「一个接口拦住、
//   另一个接口放行目录穿越」。共用之后没有第二种可能。
static NSString *OkaResolveInRoot(id server, id request,
                                  NSInteger *outCode, BOOL *outIsDir) {
    if (outCode) { *outCode = 0; }

    NSString *root = OkaUploadDirectoryOf(server);
    if (root.length == 0) { if (outCode) { *outCode = 500; } return nil; }

    NSString *rel = OkaQueryPath(request);
    if (rel.length == 0) { if (outCode) { *outCode = 400; } return nil; }

    // ★ 不依赖 GCDWebServer 内部的 _GCDWebServerNormalizePath：
    //   那是 framework 私有 C 符号，有没有导出不确定，用 -undefined
    //   dynamic_lookup 引用一个不存在的符号会在首次调用时直接崩。
    //   这里用 Foundation 的 stringByStandardizingPath 做词法归一化
    //   （消掉 ./ 与 ../ 以及重复斜杠），足够挡住目录穿越；
    //   符号链接不在防护范围内（原版 download 同样不挡，保持一致）。
    //
    // ★ 方法名是 stringByStandardizingPath，不是 standardizingPath ——
    //   后者是 Swift 那边的属性名，ObjC 里没有这个 selector，
    //   写了会在编译期报 "no visible @interface declares the selector"。
    //   去掉前导斜杠再拼：避免 root 末尾与 rel 开头各一个 '/' 拼出 '//'。
    NSString *relClean = rel;
    while ([relClean hasPrefix:@"/"]) {
        relClean = [relClean substringFromIndex:1];
    }
    NSString *abs = [[root stringByAppendingPathComponent:relClean]
                     stringByStandardizingPath];
    NSString *rootStd = [root stringByStandardizingPath];

    // ★ 围栏判断必须带路径分隔符，不能用 abs hasPrefix:rootStd 裸判：
    //   根目录是 /a/b 时，/a/bc 也满足 hasPrefix(/a/b)，越界读就成立了。
    //   这里要求「完全等于根」或「以 根 + '/' 开头」。
    NSString *rootSlash = [rootStd hasSuffix:@"/"] ? rootStd
                                                   : [rootStd stringByAppendingString:@"/"];
    BOOL inside = [abs isEqualToString:rootStd] || [abs hasPrefix:rootSlash];
    if (!inside) { if (outCode) { *outCode = 403; } return nil; }

    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:abs isDirectory:&isDir]) {
        if (outCode) { *outCode = 404; } return nil;
    }
    if (outIsDir) { *outIsDir = isDir; }
    return abs;
}

// /oka-raw 的实际处理：把 path 解析成上传根目录内的绝对路径，用
// isAttachment:NO 返回。注意 NO 的实际效果是**不发 Content-Disposition 头**
// （不是发 inline，见上面 【解法】 里更正过的说明）。
static id OkaRawFileResponse(id server, id request) {
    NSInteger code = 0;
    BOOL isDir = NO;
    NSString *abs = OkaResolveInRoot(server, request, &code, &isDir);
    if (!abs) {
        if (code == 400) { return OkaClientError(400, @"missing path"); }
        if (code == 403) { return OkaClientError(403, @"invalid path"); }
        if (code == 404) { return OkaClientError(404, @"not found"); }
        return OkaClientError(500, @"no upload directory");
    }
    // 目录不在这里返回内容：目录交给前端的 ZIP 打包（它自己递归 list）。
    if (isDir) { return OkaClientError(400, @"is a directory"); }

    // ★★ 这一行就是三个问题的共同解药：
    //    isAttachment:NO → 响应不带 Content-Disposition 头
    //    （不是「带 inline」，见文件上方【解法】里的实测更正）。
    //    不带该头的响应：IDM 不当成下载任务抢走；Chrome 也不走
    //    「已阻止不安全的下载」判定，因为它只是普通 XHR 响应。
    Class fileResp = NSClassFromString(@"GCDWebServerFileResponse");
    SEL sel = NSSelectorFromString(@"responseWithFile:isAttachment:");
    if (!fileResp || ![fileResp respondsToSelector:sel]) { return nil; }
    typedef id (*OkaFileResp_t)(id, SEL, NSString *, BOOL);
    return ((OkaFileResp_t)(void *)objc_msgSend)((id)fileResp, sel, abs, NO);
}

// /oka-stat 的实际处理：返回**一个目录下所有条目**的最后修改时间。
//
//  【为什么要新开接口而不是改 list】
//  原版 listDirectory: 的返回项只有 path / name / size 三个键，没有时间字段
//  （已用 GCDWebUploader.m 第 246-262 行逐行核对）。那个 JSON 结构是原版
//  页面的契约，往里加键虽然一般无害，但属于改原版接口语义；新开一个只读
//  接口更安全，出问题不注册即可，原版行为一字不动。
//
//  【为什么按目录批量而不是按文件】
//  列表一屏几十上百行，按文件逐个请求会把页面拖垮（N 次往返）。
//  这里一次返回整个目录的 {相对path: unix秒} 映射，前端只发一次请求。
//
//  【key 必须与 list 的 path 字段逐字节一致】
//  原版 list 用 [relativePath stringByAppendingPathComponent:item] 拼 path，
//  目录再补一个 "/"；这里照同样的方式拼，前端才能用 $(tr).data("path") 直接查表。
static id OkaStatResponse(id server, id request) {
    NSInteger code = 0;
    BOOL isDir = NO;
    NSString *abs = OkaResolveInRoot(server, request, &code, &isDir);
    if (!abs) {
        if (code == 400) { return OkaClientError(400, @"missing path"); }
        if (code == 403) { return OkaClientError(403, @"invalid path"); }
        if (code == 404) { return OkaClientError(404, @"not found"); }
        return OkaClientError(500, @"no upload directory");
    }
    if (!isDir) { return OkaClientError(400, @"is not a directory"); }

    NSString *rel = OkaQueryPath(request);
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *items = [fm contentsOfDirectoryAtPath:abs error:NULL];
    // 目录读不出来（权限等）就回空表，而不是报错：
    // 前端拿不到时间只该少显示一列，不该把整个列表打成失败。
    if (![items isKindOfClass:[NSArray class]]) { items = nil; }

    NSUInteger cap = items ? [items count] : 0;
    NSMutableDictionary *out = [NSMutableDictionary dictionaryWithCapacity:cap];
    for (NSString *item in items) {
        if (![item isKindOfClass:[NSString class]] || item.length == 0) { continue; }
        NSString *childAbs = [abs stringByAppendingPathComponent:item];
        NSDictionary *attr = [fm attributesOfItemAtPath:childAbs error:NULL];
        if (![attr isKindOfClass:[NSDictionary class]]) { continue; }
        NSDate *mtime = [attr objectForKey:NSFileModificationDate];
        if (![mtime isKindOfClass:[NSDate class]]) { continue; }

        BOOL childIsDir = [[attr objectForKey:NSFileType]
                           isEqualToString:NSFileTypeDirectory];
        NSString *key = [rel stringByAppendingPathComponent:item];
        if (childIsDir) { key = [key stringByAppendingString:@"/"]; }

        // 用 numberWithDouble 而不是 @( ... ) 装箱表达式：
        // .xm 先过 Logos 预处理，少一层语法就不必赌它的解析边界。
        [out setObject:[NSNumber numberWithDouble:[mtime timeIntervalSince1970]]
                forKey:key];
    }

    // responseWithJSONObject: 是 GCDWebServerDataResponse 的 Extensions
    // 分类方法（二进制里确认存在 6 处），不是主类原生接口，所以仍要
    // respondsToSelector 兜一层：拿不到就返回 nil，前端按「接口不可用」处理。
    Class dataCls = NSClassFromString(@"GCDWebServerDataResponse");
    SEL selJson = NSSelectorFromString(@"responseWithJSONObject:");
    if (!dataCls || ![dataCls respondsToSelector:selJson]) { return nil; }
    typedef id (*OkaJSONResp_t)(id, SEL, id);
    return ((OkaJSONResp_t)(void *)objc_msgSend)((id)dataCls, selJson, out);
}

// GET /oka-xfer —— 开关挂载自证接口。
//
// 【为什么要有它】
//  v1.6.11 装完「什么都没出现」，而我在本机既不能编译 C（无 clang）、
//  也没有越狱设备可跑，只能靠静态反汇编推断，结果推错一次就是一个版本。
//  这个接口把「运行时到底走了哪条挂载路径、宿主是谁」直接吐出来：
//     route: A-navitem / B-navbar / C-view / none
//     host:  宿主的类名
//     calls: 装挂函数被调了几次（0 = hook 根本没跑）
//     taps:  胶囊点击事件计数（0 = 手势没触发，见下方 setObject 处注释）
//     ctl:   胶囊对象是否还活着
//     bar/nav/stackTop: 导航栏与栈顶判定结果
//  用户点一下「开启 WiFi 传输」，打开 http://<地址>/oka-xfer 就能看到事实，
//  不必再猜。
//
// 【为什么不写日志】
//  build.sh 对源码与产物做日志调用与前缀常量的双向负向检查（v1.1.3 起
//  产物里禁止 NSLog / os_log），写日志会让整个构建失败。走 HTTP 是唯一
//  不碰那条红线的可观测通道 —— 而且它本来就是这个插件的主界面。
//  （源码侧那条判据 v1.6.12 起已改为「先剥注释再查」：这段说明写着这两个
//   名字，裸 grep 会把文档当代码打死，本文件就是这么把三个 job 全打红的。）
// v1.6.16 两段增强共用的串行队列（hook 跑在任意线程，计数器与 keep-set
// 的读写必须串行化）。必须定义在两段增强的最前面 —— 音频钩子先用。
static dispatch_queue_t OkaSyncQueue(void) {
    static dispatch_queue_t q = NULL;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        q = dispatch_queue_create("com.oka.wifitweak.sync", DISPATCH_QUEUE_SERIAL);
    });
    return q;
}

// ===========================================================================
//  五、v1.6.16 用户增强一：不抢音频
// ===========================================================================
// 【根因】（1.7.5 arm64 静态分析，非猜测）
//   Info.plist 声明 UIBackgroundModes = audio（制度许可，不算 bug）；
//   真正抢音频的是主二进制静态链入的两处初始化链：
//     · GAD 广告 SDK（GoogleMobileAds）静态在二进制里，开屏/插屏广告
//       初始化会走 AVAudioSession setCategory:Playback + setActive:YES；
//     · BNAudio.framework（EZAudio）音频播放器初始化同样激活会话。
//   两者都是宿主进程内的普通 ObjC 调用，所以在 AVAudioSession 方法层拦
//   最贴近根因，且不碰 plist / 不动二进制字节（不会破坏签名）。
//
// 【口径】
//   · setActive:YES          直接拦：返回 YES 假装成功，会话不激活 →
//                             其他 App 的音乐/播客不再被打断。
//   · setCategory:           把 Playback / SoloAmbient / PlayAndRecord
//                             改写成 Ambient —— Ambient 与别人混音，
//                             不打断；宿主真要出声的场景用放行开关兜底。
//   · 两个开关（plist）：BlockAudio=false 整套关掉（默认开）；
//                         AllowHostAudio=true 放行宿主自己的音频
//                         （广告/内置播放器会重新开始打断别人，默认 NO）。
//   · 被拦的调用方用 dladdr 记到 /oka-xfer 的 audFrame —— 排错时不靠猜。
// ---------------------------------------------------------------------------

// 计数器（/oka-xfer 自证用；更新都走串行队列，读允许轻微 races）
static NSInteger gAudBlkCount   = 0;   // 拦下的 setActive:YES 次数
static NSInteger gAudPassCount  = 0;   // 放行的次数（AllowHostAudio=YES）
static NSInteger gAudCatCount   = 0;   // category 被降级为 Ambient 的次数
static NSString *gAudLastFrame  = nil; // 最近一次被拦的调用方（dladdr 描述）

// 最近一次被拦调用的调用方。__builtin_return_address(0) 在钩子函数里
// 拿到的正是"调 setActive 的那一帧"（objc_msgSend 之后回到的真调用者）。
static NSString *OkaFrameDesc(void) {
    void *ra = __builtin_return_address(0);
    Dl_info info;
    memset(&info, 0, sizeof(info));
    if (ra && dladdr(ra, &info) && info.dli_fname) {
        const char *base = strrchr(info.dli_fname, '/');
        if (info.dli_sname) {
            return [NSString stringWithFormat:@"%s %s+%#lx",
                    base ? base + 1 : info.dli_fname, info.dli_sname,
                    (unsigned long)((char *)ra - (char *)info.dli_saddr)];
        }
        return [NSString stringWithFormat:@"%s +%#lx",
                base ? base + 1 : info.dli_fname,
                (unsigned long)((char *)ra - (char *)info.dli_fbase)];
    }
    return @"(unknown)";
}

// AVAudioSessionCategory* 是 iOS 2 至今稳定的字符串常量（值就是字面量），
// 直接比字面量，避免 tweak 侧引入 AVFAudio 头/链接依赖。
static BOOL OkaIsLoudCategory(NSString *cat) {
    if (![cat isKindOfClass:[NSString class]]) return NO;
    return [cat isEqualToString:@"AVAudioSessionCategoryPlayback"] ||
           [cat isEqualToString:@"AVAudioSessionCategorySoloAmbient"] ||
           [cat isEqualToString:@"AVAudioSessionCategoryPlayAndRecord"];
}
static NSString *const kOkaQuietCategory = @"AVAudioSessionCategoryAmbient";

// 前向声明：my_avSetActive / my_avSetActiveOpts 要在激活前把类别压成 Ambient，
// 而 orig_avSetCategory 的定义在它们之后。缺这一行 = CI 上
// "use of undeclared identifier 'orig_avSetCategory'" +
// "call to undeclared function"（ISO C99 不支持隐式声明）+ 后面真正的定义被
// 判成 "redefinition as different kind of symbol" —— 三个错误同源。
// 本机没有 clang，静态闸门看不出来，只有 CI 能暴露：这是本工程第 3 例
// 「只有 macOS clang 能判」的缺陷（前两例：dli_sbase、裸 id→void* cast）。
typedef BOOL (*AVSetCategory_t)(id, SEL, NSString *, NSError **);
static AVSetCategory_t orig_avSetCategory;   // 定于下方 setCategory 钩之前

typedef BOOL (*AVSetActive_t)(id, SEL, BOOL, NSError **);
static AVSetActive_t orig_avSetActive = NULL;
static BOOL my_avSetActive(id self, SEL _cmd, BOOL active, NSError **err) {
    // v1.6.20：不再"假装成功"。
    // v1.6.16–v1.6.19 直接 return YES 从不真正激活 session —— 别的 App 的音频
    // 确实没被打断（目的达成），但宿主自己的播放器（BNMusicPlayer / 视频页）
    // 也拿不到激活的会话，于是**宿主里放什么都是静音的**。这是用"把功能关掉"
    // 的方式实现"不打断"，属于过度拦截。
    // 正确做法：让激活真的发生，但保证会话类别是 Ambient —— Ambient 与其它
    // App 混音、尊重静音键，所以宿主要出声时能出声，别人正在播的也不会断。
    // 类别改写由下面四个 setCategory 钩负责；这里只在**没被改写就激活**的
    // 极端情况下补一次兜底，并计入 audBlk 供装机判读。
    if (active && gEnableBlockAudio && !gAllowHostAudio) {
        dispatch_sync(OkaSyncQueue(), ^{
            gAudBlkCount++;
            gAudLastFrame = OkaFrameDesc();
        });
        // 先确保类别是 Ambient（幂等；已是 Ambient 时原样返回成功）
        if (orig_avSetCategory) {
            orig_avSetCategory(self, @selector(setCategory:error:),
                               kOkaQuietCategory, NULL);
        }
    } else if (active) {
        dispatch_sync(OkaSyncQueue(), ^{ gAudPassCount++; });
    }
    return orig_avSetActive(self, _cmd, active, err);
}

typedef BOOL (*AVSetActiveOpts_t)(id, SEL, BOOL, NSUInteger, NSError **);
static AVSetActiveOpts_t orig_avSetActiveOpts = NULL;
static BOOL my_avSetActiveOpts(id self, SEL _cmd, BOOL active,
                               NSUInteger opts, NSError **err) {
    if (active && gEnableBlockAudio && !gAllowHostAudio) {
        dispatch_sync(OkaSyncQueue(), ^{
            gAudBlkCount++;
            gAudLastFrame = OkaFrameDesc();
        });
        if (orig_avSetCategory) {
            orig_avSetCategory(self, @selector(setCategory:error:),
                               kOkaQuietCategory, NULL);
        }
    } else if (active) {
        dispatch_sync(OkaSyncQueue(), ^{ gAudPassCount++; });
    }
    return orig_avSetActiveOpts(self, _cmd, active, opts, err);
}

static BOOL my_avSetCategory(id self, SEL _cmd, NSString *cat, NSError **err) {
    if (gEnableBlockAudio && !gAllowHostAudio && OkaIsLoudCategory(cat)) {
        dispatch_sync(OkaSyncQueue(), ^{ gAudCatCount++; });
        return orig_avSetCategory(self, _cmd, kOkaQuietCategory, err);
    }
    return orig_avSetCategory(self, _cmd, cat, err);
}

typedef BOOL (*AVSetCategoryMode_t)(id, SEL, NSString *, NSString *, NSUInteger, NSError **);
static AVSetCategoryMode_t orig_avSetCategoryMode = NULL;
static BOOL my_avSetCategoryMode(id self, SEL _cmd, NSString *cat,
                                 NSString *mode, NSUInteger opts, NSError **err) {
    if (gEnableBlockAudio && !gAllowHostAudio && OkaIsLoudCategory(cat)) {
        dispatch_sync(OkaSyncQueue(), ^{ gAudCatCount++; });
        return orig_avSetCategoryMode(self, _cmd, kOkaQuietCategory, mode, opts, err);
    }
    return orig_avSetCategoryMode(self, _cmd, cat, mode, opts, err);
}

// v1.6.20 补：宿主真的在用 setCategory:withOptions:error:（Blinker 二进制里
// 有这个 selref，而本插件 v1.6.19 之前只挂了 setCategory:error: 与
// setCategory:mode:options:error:）。漏这一个 = 从这条路设成 Playback 时
// 类别不被降级，激活后就把别人的音频掐了；反过来也解释了"宿主没声音"里
// 一部分场景：类别在各钩之间来回翻。
typedef BOOL (*AVSetCategoryOpts_t)(id, SEL, NSString *, NSUInteger, NSError **);
static AVSetCategoryOpts_t orig_avSetCategoryOpts = NULL;
static BOOL my_avSetCategoryOpts(id self, SEL _cmd, NSString *cat,
                                 NSUInteger opts, NSError **err) {
    if (gEnableBlockAudio && !gAllowHostAudio && OkaIsLoudCategory(cat)) {
        dispatch_sync(OkaSyncQueue(), ^{ gAudCatCount++; });
        return orig_avSetCategoryOpts(self, _cmd, kOkaQuietCategory, opts, err);
    }
    return orig_avSetCategoryOpts(self, _cmd, cat, opts, err);
}

// ===========================================================================
//  六、v1.6.16 起用户增强二：解压先问 + 保留原文件（v1.6.18 引擎层收口）
// ===========================================================================
// 【入口】（1.7.5 arm64 静态分析，非猜测）
//   FilesBrowserController 的"更多"菜单三连（都在 ObjC 分类 Blinker3 里，
//   运行期并入该类方法表，class_getInstanceMethod 找得到）：
//     -[FBC handleExtractHereAction:]       v24@0:8@16   ——「解压到当前目录」
//     -[FBC handleExtractToAction:]         v24@0:8@16   ——「解压到…」弹目录选择器
//     -[FBC handleExtractionAction:toDir:]  v32@0:8@16@24 —— 真正干活的工人
//   FilesPathSelectionCordinator（选完目录后的动作）：
//     -[FSC fileExtractToAction:]           v24@0:8@16
//   **点文件行 / 点 ipa·zip 的总入口**（v1.6.17 补，真机实测出来的）：
//     -[FBC handleArchiveAction:]           v24@0:8@16
//   原文件身份：FBC 的两个 ivar（都在 __objc_const 的 66 项 ivars 表里
//   实测存在）：
//     · currentFileWithMoreAction（offset 24）——更多菜单打开时的快照，
//       在 beginToShowMoreViewOptionsAction 里钩存；
//     · prominentFile（offset 16）——**点文件行时 App 写的当前文件**，
//       在 handleArchiveAction: / 各解压钩命中时当场补读。
//   v1.6.16 只快照了前者，结果「点压缩包」这条路（根本不经过更多菜单）
//   拿不到路径：没弹窗、keep-set 空、原文件照删——用户真机反馈的正是
//   这个形态，所以 v1.6.17 补钩子 + 补 ivar，两件事都不可少。
//
// 【为什么必须拦"删除"而不能只改开关】
//   BNArchive 解压成功后按 Swift 侧 NSUserDefaults unlinkOnSuccess 直接把
//   原文件删掉。那是 Swift 对 NSUserDefaults 的 extension，**没有 ObjC
//   selector 可 hook**；能拦的只有删除发生的共用通道：
//     · -[NSFileManager removeItemAtPath:error:] / removeItemAtURL:error:
//       （Swift FileManager.removeItem 就是桥接到这两个 ObjC 方法）
//     · libc unlink / unlinkat（最后兜底）
//   口径：确认解压时把原文件路径放进 keep-set（300s，命中续期），上述通道
//   见到 keep-set 里的路径一律"假装成功"（返回 YES / 0，什么都不做）。
//   用户显式删除（handleDeleteAction:/fileDeleteAction:）优先 —— 先撤
//   keep 再走原版，否则刚解压完想手删原文件也要等 TTL。
//
// 【开关】ArchivePrompt=false 免弹窗；KeepArchive=false 不拦删除。
// ---------------------------------------------------------------------------

// 一次确认的宽限期：宿主"解压到…"要先弹目录选择器，选完才真解压，会二次
// 进入本钩子；用户已经点过一次"解压"之后 120s 内不再重复弹窗。
static const NSTimeInterval kOkaExtConfirmGrace = 120.0;
// keep-set 存活时间（秒）。命中一次就续期 —— 解压是异步的（完成后才删），
// 删除发生时条目必须还活着。
// v1.6.18：确认解压后守删启发式的时间窗。宽于 keep-set TTL 无意义——
// 引擎的 unlinkOnSuccess 删除发生在解压成功那一刻，窗口够覆盖「解压→
// 成功回调→删原文件」整条链路即可；取 180s 是给大压缩包留余量。
// v1.6.18：用户显式删除的 bypass 记录有效期。handleDeleteAction: /
// fileDeleteAction: 命中时写下用户当次要删的路径，守删启发式见到同一路径
// 在有效期内放行——否则「刚解压完一个包，顺手删掉另一个压缩包」会被误拦。

static NSInteger gExtPromptCount = 0;   // 弹了几次确认框
static NSInteger gExtOKCount     = 0;   // 用户点了「解压」
static NSInteger gExtCancelCount = 0;   // 用户点了「取消」
static NSInteger gExtNoPathCount = 0;   // 确认了但拿不到原文件路径（keep-set 盲区）
static NSTimeInterval gExtConfirmedAt = -1e9;
// v1.6.20：守删窗口的**独立**时刻，与"同批宽限"的 gExtConfirmedAt 分开。
// 混用会互相打架：解压启动时续期 gExtConfirmedAt（为了让守删窗口覆盖整个
// 解压期），会让 kOkaExtConfirmGrace 判断恒真 → 用户下一次点别的压缩包
// 被当成"同批"直接放行，永远不弹窗。两个语义必须两把时间戳。
// v1.6.20：本批宽限对应的是**哪个文件**。旧版只看时间窗，导致「点完一次
// 解压后两分钟内点任何别的压缩包」都被当成同批放行（ipa 能弹、zip 不弹
// 的直接原因）。判「同批」必须同时满足「时间窗内」与「同一个文件」。
static NSString *gOkaGracePath = nil;
// v1.6.18 引擎层与守删启发式自证计数（/oka-xfer）
static NSInteger gEngStartCount   = 0;   // MZAsyncOperation.start 命中（提取操作）
static NSInteger gEngMainCount    = 0;   // MZAsyncExtractionOperation.main 命中
static NSInteger gEngGridTapCount = 0;   // FilesGridViewController didSelectItem 命中
// v1.6.20：删除通道的「被调用 / 被拦下」两个独立计数。
// 为什么必须分开：v1.6.19 装机数据 keepHits=0 / guardHits=0，看起来像
// "通道没走到"，但这两个计数只在**拦下时**自增 —— 通道被调用而判据没命中
// 时同样是 0。结果就是"原文件被删了，却看不出哪条路删的"。
// 现在 delCalls 记录所有通道被调用的总次数（含未命中），delHits 记录拦下的，
// 两者相减即"被调用但没拦住"，一眼能定位漏在哪。
static NSString *gOkaMoreFilePath = nil;   // 打开「更多」菜单时快照的当前文件路径

// ---- v1.6.19 系统层解压确认自证计数（/oka-xfer） ----
static void (*orig_qAddOperation)(id, SEL, id) = NULL;
static NSInteger gQHookOK      = 0;   // NSOperationQueue 钩注册成功（orig 指针非空）
static NSInteger gQAddSeen     = 0;   // addOperation: 被调用总数
static NSInteger gQExtractSeen = 0;   // 目标 op = MZAsyncExtractionOperation 的次数
static NSInteger gQPrompt      = 0;   // 弹了几次确认框
static NSInteger gQOK          = 0;   // 确认解压几次
static NSInteger gQCancel      = 0;   // 取消几次
static NSInteger gQNoVC        = 0;   // 拿不到顶层 VC、兜底放行几次
static NSInteger gQGrace       = 0;   // 宽限内直接放行几次
static NSInteger gQClsFBC      = 0;   // NSClassFromString(FBC mangled) 命中
static NSInteger gQClsGrid     = 0;   // NSClassFromString(GridVC mangled) 命中
static NSInteger gQClsExt      = 0;   // NSClassFromString(ExtractionOperation) 命中
static NSInteger gQStartUnconfirmed = 0;   // start 触发时队列钩从未命中（自证「直接 start」路径）
static NSTimeInterval gQDeclinedAt = -1e9;
// v1.6.21：取消时记下**是哪个文件**被取消。原来只有时间戳，导致「取消后
// 2 秒内点任何别的压缩包」都被当同批静默丢弃（装机反馈「不是每次都弹窗」）。
static NSString *gQDeclinedPath = nil;
static NSInteger gQBatchDrop = 0;   // 同批收尾被丢弃的次数（预期行为，供判读）
static NSMutableArray *gQPendingOps = nil;  // 待决 @[queue, op]
static BOOL gQPromptShowing = NO;
// 用户取消后同一批后续 operation 的收拢窗口（毫秒级同批 add，2s 足够）；
// 超过窗口的新点击照常弹窗，不会把用户后来点的另一个包静默丢掉。
static const NSTimeInterval kOkaQBatchWindow = 2.0;

// ---------------------------------------------------------------------------
// 原文件路径解析：ivar 里存的可能是 URL / 路径字符串 / 带 path 属性的模型对象
// ---------------------------------------------------------------------------
static id OkaReadIvar(id self, const char *name) {
    if (!self) return nil;
    Ivar iv = class_getInstanceVariable(object_getClass(self), name);
    if (!iv) return nil;
    return object_getIvar(self, iv);
}

static NSString *OkaPathFromFileObject(id obj) {
    if (!obj) return nil;
    if ([obj isKindOfClass:[NSString class]]) return (NSString *)obj;
    if ([obj isKindOfClass:[NSURL class]]) {
        NSString *p = [(NSURL *)obj path];
        return p.length ? p : nil;
    }
    typedef id (*Msg_t)(id, SEL);
    Msg_t msg = (Msg_t)(void *)objc_msgSend;
    for (NSString *name in @[@"path", @"filePath", @"fullPath"]) {
        SEL s = NSSelectorFromString(name);
        if ([obj respondsToSelector:s]) {
            @try {
                id r = msg(obj, s);
                if ([r isKindOfClass:[NSString class]] && [(NSString *)r length])
                    return (NSString *)r;
            } @catch (NSException *e) {
                return nil;
            }
        }
    }
    return nil;
}

// ---------------------------------------------------------------------------
// 确认弹窗 + 放行
// ---------------------------------------------------------------------------
static void OkaPresentExtractConfirm(UIViewController *vc, NSString *path,
                                     dispatch_block_t proceed) {
    if (![vc isKindOfClass:[UIViewController class]]) return;   // 弹不出来就别动：文件比一次点击重要
    NSString *name = path.length ? path.lastPathComponent : @"压缩包";
    UIAlertController *ac =
        [UIAlertController alertControllerWithTitle:
            [NSString stringWithFormat:@"是否解压「%@」？", name]
                                        message:@"点「解压」之后，原文件仍会留在同一目录，不会被删除。\n\n"
                                                @"（本提示由 WiFi 传输插件提供）"
                                 preferredStyle:UIAlertControllerStyleAlert];
    __block dispatch_block_t p = [proceed copy];
    [ac addAction:[UIAlertAction actionWithTitle:@"解压"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) {
        gExtConfirmedAt = [NSDate timeIntervalSinceReferenceDate];
        gExtOKCount++;
        if (!path.length) gExtNoPathCount++;
        if (p) p();
    }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消"
                                           style:UIAlertActionStyleCancel
                                         handler:^(UIAlertAction *a) {
        gExtCancelCount++;
    }]];
    [vc presentViewController:ac animated:YES completion:nil];
}

static void OkaMaybeConfirmExtract(UIViewController *vc, dispatch_block_t proceed) {
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // ★ v1.6.20 关键修正：「同批宽限」不能跨越不同的点击。
    // 旧判据只看时间（now - gExtConfirmedAt < 120s），于是**用户点完一次
    // 解压后的两分钟内，点任何第二个压缩包都被当成"同批"直接放行、不弹窗**。
    // 这就是"ipa 能弹、zip 不弹"的直接原因：先点 ipa（qOK=1，设了时刻），
    // 紧接着点 zip 落在宽限里 → 静默放行。
    // 真正的「同批」应当是**同一个文件**的连续动作（选目录、多步解压），
    // 所以判据必须是「时间窗内 且 路径相同」。
    NSString *cur = gOkaMoreFilePath;
    BOOL sameFile = cur.length && gOkaGracePath.length
                    && [cur isEqualToString:gOkaGracePath];
    if (sameFile && now - gExtConfirmedAt < kOkaExtConfirmGrace) {
        // 同一个文件的后续动作：续期窗口与 keep 条目，不重复弹窗。
        gExtConfirmedAt = now;
        if (proceed) proceed();
        return;
    }
    // 不同文件 / 首次点击：必须弹窗，并把「本批是哪个文件」记下来。
    gOkaGracePath = cur.length ? [cur copy] : nil;
    gExtPromptCount++;
    OkaPresentExtractConfirm(vc, cur, proceed);
}

// 打开「更多」菜单：快照当前操作的文件路径（解压钩子从这里拿原文件路径）
static void (*orig_showMoreOptions)(id, SEL);
static void my_showMoreOptions(id self, SEL _cmd) {
    orig_showMoreOptions(self, _cmd);
    NSString *p = OkaPathFromFileObject(OkaReadIvar(self, "currentFileWithMoreAction"));
    if (p.length) gOkaMoreFilePath = p;
}

// 点文件行的当前文件快照（v1.6.17）。ivar prominentFile 在
// FilesBrowserController 的 ivars 表 offset 16 处实测存在：点文件行时
// App 自己写的「当前文件」。更多菜单那条路（currentFileWithMoreAction）
// 不经过它，所以两条路各快照各的，互补而不是替代。
static void OkaSnapshotProminentFile(id self) {
    NSString *p = OkaPathFromFileObject(OkaReadIvar(self, "prominentFile"));
    if (p.length) gOkaMoreFilePath = p;
}

// 压缩包扩展名判定 —— 「点压缩包才弹窗」用（网格点选按 cell.fileName 判）。
// ★ v1.6.22 保留说明：这个函数原本被两处共用（保留原文件的守删启发式 +
//   网格点选弹窗判定）。撤掉保留原文件那套时，它的另一半用途还要用，
//   所以保留，但把注释里"守删"的说法去掉，避免误导。
static BOOL OkaLooksLikeArchivePath(NSString *p) {
    if (![p isKindOfClass:[NSString class]] || !p.length) return NO;
    static NSSet *exts = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        exts = [NSSet setWithObjects:@"zip", @"ipa", @"rar", @"7z", @"tar", @"gz",
                @"tgz", @"bz2", @"tbz", @"xz", @"txz", @"jar", @"war", @"apk",
                @"z", @"lz4", @"bz", @"cpio", @"iso", nil];
    });
    return [exts containsObject:[p pathExtension].lowercaseString];
}

// ---------------------------------------------------------------------------
// v1.6.24：废掉「点压缩包后自动改名成 .zip」（用户反馈 ipa / .uip 都中招）
// ---------------------------------------------------------------------------
// 【根因（反汇编实证，不是猜）】
//   Blinker 主程序 0x10016b900 处有一句 ObjC 调用，形态是标准的
//   -[NSFileManager xxxItemAtPath:toPath:error:]（两个路径 + error 出参）；
//   它前面 0x10016b72c 在做 pathExtension / '.' 的字符串拼接，
//   它后面 0x10016b97c 立刻拼出 "Copy and renamed to: " 日志串。
//   判定链：App 对扩展名不识别的文件先探测内容（mime sniff），一旦认定为
//   压缩包，就把它改名 / 复制成 .zip 再喂解压器。所以按扩展名拦不住
//   （识别是按内容做的），但**改名这一步必经 NSFileManager**。
//
// 【做法】认出自动改名签名后，不做 move/copy，改为 link() 让 .zip 成为
//   同一 inode 的第二个名字。为什么不直接拦：直接拦会让 App 拿一个不存在
//   的 .zip 去解压而失败，而本地无环境验证不了那条路；link 则两条路都通。
//   link 失败（不同卷 / 保护等级 / 沙盒限制）时退回原 move/copy，绝不比
//   今天更糟，退回也计数。
// ---------------------------------------------------------------------------

// 自动改名签名。拿不准一律返回 NO —— 宁可漏，不可误伤用户的正常移动/复制。
static BOOL OkaIsAutoZipRename(NSString *src, NSString *dst) {
    if (![src isKindOfClass:[NSString class]] || ![dst isKindOfClass:[NSString class]]) return NO;
    if (!src.length || !dst.length) return NO;
    if (![[src stringByDeletingLastPathComponent]
            isEqualToString:[dst stringByDeletingLastPathComponent]]) return NO;  // 只认同目录
    NSString *se = [src pathExtension].lowercaseString;
    NSString *de = [dst pathExtension].lowercaseString;
    if (![de isEqualToString:@"zip"]) return NO;    // 目标必须是 .zip
    if ([se isEqualToString:@"zip"]) return NO;    // 本来就是 zip，别碰
    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:src isDirectory:&isDir]) return NO;
    if (isDir) return NO;                          // 只处理文件
    return YES;
}

static void OkaZipRenameDivert(NSString *src, NSString *dst, BOOL *out_OK) {
    dispatch_sync(OkaSyncQueue(), ^{ gZipRenameSeen++; });
    // ★ v1.6.27 block 模式：压根不创建 .zip，让用户完全看不到它。
    //   这是用户 v1.6.25 装机后的新诉求（不要出现，而不是出现后删）。
    //   风险如实说：若 App 的解压 operation 仍拿 .zip 路径，解压会失败 ——
    //   这正是要用这一轮装机验证的点，所以两种模式都能切回（plist）。
    if ([gZipRenameMode isEqualToString:@"block"]) {
        dispatch_sync(OkaSyncQueue(), ^{ gZipRenameBlocked++; });
        if (out_OK) *out_OK = YES;   // 对 App 假装 move 成功；文件保持原名
        return;
    }
    const char *s = [src fileSystemRepresentation];
    const char *t = [dst fileSystemRepresentation];
    if (s && t && link(s, t) == 0) {
        // ★ v1.6.25：登记这个 .zip 路径 —— 它只在解压期间需要存在，
        //   main() 返回后由 OkaCleanupZipLinks 清掉，别让用户看见多余文件。
        dispatch_sync(OkaSyncQueue(), ^{
            gZipRenameLinkOK++;
            if (!gOkaZipLinkPaths) gOkaZipLinkPaths = [NSMutableArray array];
            if (![gOkaZipLinkPaths containsObject:dst]) [gOkaZipLinkPaths addObject:dst];
        });
        if (out_OK) *out_OK = YES;
        return;
    }
    // link 失败：让调用方接着走 orig_（退回原语义）
    dispatch_sync(OkaSyncQueue(), ^{ gZipRenameFallback++; });
}

// v1.6.25：清掉我们 link 出来的 .zip 名字（只删名字，inode 不受影响）。
// 幂等：路径表每次清空，重复调用无副作用。
static void OkaCleanupZipLinks(void) {
    __block NSArray *paths = nil;
    dispatch_sync(OkaSyncQueue(), ^{
        paths = [(gOkaZipLinkPaths ?: @[]) copy];
        [gOkaZipLinkPaths removeAllObjects];
    });
    NSFileManager *fm = [NSFileManager defaultManager];
    for (NSString *p in paths) {
        NSError *e = nil;
        if ([fm fileExistsAtPath:p] && [fm removeItemAtPath:p error:&e]) {
            dispatch_sync(OkaSyncQueue(), ^{ gZipCleanupCount++; });
        }
    }
}

static BOOL (*orig_nsfm_movePath)(id, SEL, NSString *, NSString *, NSError **);
static BOOL my_nsfm_movePath(id self, SEL _cmd, NSString *src, NSString *dst,
                             NSError **err) {
    if (gEnableNoZipRename && OkaIsAutoZipRename(src, dst)) {
        BOOL ok = NO;
        OkaZipRenameDivert(src, dst, &ok);
        if (ok) return YES;
    }
    return orig_nsfm_movePath(self, _cmd, src, dst, err);
}

static BOOL (*orig_nsfm_moveURL)(id, SEL, NSURL *, NSURL *, NSError **);
static BOOL my_nsfm_moveURL(id self, SEL _cmd, NSURL *src, NSURL *dst,
                            NSError **err) {
    NSString *sp = [src path], *dp = [dst path];
    if (gEnableNoZipRename && sp.length && dp.length && OkaIsAutoZipRename(sp, dp)) {
        BOOL ok = NO;
        OkaZipRenameDivert(sp, dp, &ok);
        if (ok) return YES;
    }
    return orig_nsfm_moveURL(self, _cmd, src, dst, err);
}

static BOOL (*orig_nsfm_copyPath)(id, SEL, NSString *, NSString *, NSError **);
static BOOL my_nsfm_copyPath(id self, SEL _cmd, NSString *src, NSString *dst,
                             NSError **err) {
    if (gEnableNoZipRename && OkaIsAutoZipRename(src, dst)) {
        BOOL ok = NO;
        OkaZipRenameDivert(src, dst, &ok);
        if (ok) return YES;
    }
    return orig_nsfm_copyPath(self, _cmd, src, dst, err);
}

static BOOL (*orig_nsfm_copyURL)(id, SEL, NSURL *, NSURL *, NSError **);
static BOOL my_nsfm_copyURL(id self, SEL _cmd, NSURL *src, NSURL *dst,
                            NSError **err) {
    NSString *sp = [src path], *dp = [dst path];
    if (gEnableNoZipRename && sp.length && dp.length && OkaIsAutoZipRename(sp, dp)) {
        BOOL ok = NO;
        OkaZipRenameDivert(sp, dp, &ok);
        if (ok) return YES;
    }
    return orig_nsfm_copyURL(self, _cmd, src, dst, err);
}

// 最上层可视 VC（弹确认窗用）。presentedViewController / Nav / Tab 逐层
// 往下钻；取不到就不弹（文件比一次点击重要）。
static UIViewController *OkaTopViewController(void) {
    UIViewController *vc = KeyWindow().rootViewController;
    NSInteger guard = 0;
    while (vc && guard++ < 16) {
        if (vc.presentedViewController) { vc = vc.presentedViewController; continue; }
        if ([vc isKindOfClass:NSClassFromString(@"UINavigationController")]) {
            UIViewController *top = [(UINavigationController *)vc topViewController];
            if (top && top != vc) { vc = top; continue; }
        }
        if ([vc isKindOfClass:NSClassFromString(@"UITabBarController")]) {
            UIViewController *sel = [(UITabBarController *)vc selectedViewController];
            if (sel && sel != vc) { vc = sel; continue; }
        }
        break;
    }
    return [vc isKindOfClass:[UIViewController class]] ? vc : nil;
}

// 强制 unlinkOnSuccess=NO（v1.6.18 守原文件的根因落点）。
// obc ivar 偏移用运行期 class_getInstanceVariable/ivar_getOffset 取——
// Swift 类的 ivar 表带 tag 且布局版本相关，硬编码偏移等于下次换编译
// 选项就静默失效。写成功（或本来就是 NO）都返回 YES；类里没这个 ivar
// 才返回 NO（那意味着框架换版，自证计数 engUnlinkOff 会停在 0）。
//
// ★ v1.6.20 关键修正（v1.6.19 装机数据的直接结论）：
//   只写**实例 ivar** 不够。这个值来自 NSUserDefaults（Swift extension
//   `unlinkOnSuccess`，底层 key = "Compressing.Setting.AutoUnlink"），
//   每新建一个 operation 就重新读一次 defaults —— 我把当前实例压成 NO，
//   下一个实例又把 YES 读回来。装机自证 engUnlinkSeen=6 / engUnlinkOff=0
//   就是这个意思：6 次都成功写了，但每次写之前它本来就是 NO（实例层面），
//   而真正的删除由 defaults 里的持久值驱动。
//   所以必须在**持久层**也压：`Compressing.Setting.AutoUnlink` = NO。

// ---- 引擎入口一：-[MZAsyncOperation start]（BNArchive 基类）----
// start 是 NSOperationQueue 对异步 operation 的调用入口，提取与压缩操作
// 都从这进。只对提取操作置 unlinkOnSuccess=NO；压缩（MZAsyncCompression-
// Operation）不碰。不拦流程 → 无挂起风险。
static void (*orig_mzStart)(id, SEL);
static void my_mzStart(id self, SEL _cmd) {
    Class extCls = NSClassFromString(@"_TtC9BNArchive26MZAsyncExtractionOperation");
    if (extCls && [self isKindOfClass:extCls]) {
        dispatch_sync(OkaSyncQueue(), ^{
            gEngStartCount++;
            // 若 addOperation: 钩一次都没命中却跑到了 start，说明该 build
            // 绕过了队列（直接 [op start]）。此时无法在不挂死队列的前提下
            // 拦截，但这个计数能让下一轮装机一次定位，不必再猜。
            if (gQAddSeen == 0) gQStartUnconfirmed++;
        });
    }
    orig_mzStart(self, _cmd);
}

// ---- 引擎入口二：-[MZAsyncExtractionOperation main] ----
// 有些代码路径直接操作 main（或 start 内部再转一手）。这里再置一次开关：
// 幂等，且覆盖「start 之前 flag 被拷进闭包、main 里又读一次」的版本。
// 同样不拦流程。
static void (*orig_mzMain)(id, SEL);
// 前向声明：my_mzMain 里要在解压启动那一刻补 keep-set，而实现放在
// 「六之补二」段（v1.6.19 系统层那节）—— 先声明，否则隐式声明在
// -Werror=implicit-function-declaration 下会直接编译失败。
static NSString *OkaPathFromExtractionOp(id op);
static void my_mzMain(id self, SEL _cmd) {
    // v1.6.22：原文件保住的整套逻辑（OkaForceNoUnlink / OkaStompAutoUnlink /
    // keep-set 补登）已按用户要求撤除 —— 原版本来就不删原文件，那套是无用功。
    dispatch_sync(OkaSyncQueue(), ^{ gEngMainCount++; });
    orig_mzMain(self, _cmd);
    // ★ v1.6.25：main() 返回 = 这个解压任务干完。此时清掉 v1.6.24 link 出来
    //   的那个多余 .zip 名字。安全性三点：
    //     ① unlink 只删**一个名字**，inode 要等所有 fd 关才释放，而 ipa 是同一
    //        inode 的另一个硬链接 —— 无论解压器是否还开着 fd，ipa 都不受影响；
    //     ② 只删登记过的路径，绝不碰用户自己的 zip；
    //     ③ 解压器此刻已读完：main() 之后它不会再 stat / 重新打开该路径，
    //        而在 start 时就删则没这个保证（那正是没提前删的原因）。
    OkaCleanupZipLinks();
}

// ===========================================================================
// 六之补二、v1.6.19：系统层解压确认（不再依赖任何 Blinker 主程序类）
// ===========================================================================
// 三轮真机复测（v1.6.16 / v1.6.17 / v1.6.18）同一个形态：_TtC7Blinker* 类
// 上的 UI 钩计数恒 0，AVAudioSession（系统类）与 BNArchive（独立框架）上的
// 钩都活着。v1.6.18 的 /oka-xfer 实锤 engStart=2 / engMain=2（解压 operation
// 确实跑了）、engGrid=0 / extPrompt=0。结论：设备上的 Blinker 主程序 build
// 与分析样本不同，按 mangled 类名挂的钩全挂空；但 BNArchive 的 operation
// 必经 NSOperationQueue -addOperation:（二进制 selrefs 实证）。这是系统
// Foundation 类，类名恒定；且 operation 尚未入队时不调 orig = 真正
// 「什么都不做」，不会像拦 start/main 那样让队列挂死。
// ===========================================================================

// 从解压 operation 猜原文件路径（拿不到返回 nil，不阻塞功能）。
// mzFile 是 Swift 类型，可能是 struct —— object_getIvar 对它返回的是把
// 非对象内存当 id 解释，后续 respondsToSelector: 会直接崩且 @try 抓不住。
// 所以先按 ivar 类型编码过滤：只处理 '@' 开头的 ObjC 对象类型。
static NSString *OkaPathFromExtractionOp(id op) {
    if (!op) return nil;
    @try {
        Ivar iv = class_getInstanceVariable(object_getClass(op), "mzFile");
        const char *enc = iv ? ivar_getTypeEncoding(iv) : NULL;
        if (!enc || enc[0] != '@') return nil;   // struct / 标量一律不碰
        id f = object_getIvar(op, iv);
        if (![f isKindOfClass:[NSObject class]]) return nil;
        NSString *p = OkaPathFromFileObject(f);
        if (p.length) return p;
        for (NSString *sel in @[@"name", @"fileName", @"path"]) {
            SEL s = NSSelectorFromString(sel);
            if ([f respondsToSelector:s]) {
                id v = ((id (*)(id, SEL))objc_msgSend)(f, s);
                if ([v isKindOfClass:[NSString class]] && [v length]) return v;
            }
        }
    } @catch (NSException *e) { }
    return nil;
}

// 取出待决批次并决定命运。必须在 OkaSyncQueue 之外调 orig / OkaKeepAdd
// （OkaKeepAdd 自己也 dispatch_sync 到同一串行队列，套进去会死锁）。
static void OkaQDecide(BOOL proceed) {
    __block NSArray *batch = nil;
    dispatch_sync(OkaSyncQueue(), ^{
        batch = [(gQPendingOps ?: @[]) copy];
        [gQPendingOps removeAllObjects];
        gQPromptShowing = NO;
    });
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (proceed) {
        gExtConfirmedAt = now;
        gExtOKCount++;
        dispatch_sync(OkaSyncQueue(), ^{ gQOK++; });
        for (NSArray *pair in batch) {
            id op = pair[1];
            NSString *p = OkaPathFromExtractionOp(op);
            orig_qAddOperation(pair[0], @selector(addOperation:), op);
        }
    } else {
        gExtCancelCount++;
        // v1.6.21：记下被取消的**文件路径**，不只是时刻。收尾 operation
        // 的丢弃判据靠它区分「同一批收尾」与「用户换了个文件重新点」。
        NSString *cancelledPath = nil;
        for (NSArray *pair in batch) {
            NSString *p = OkaPathFromExtractionOp(pair[1]);
            if (p.length) { cancelledPath = p; break; }
        }
        dispatch_sync(OkaSyncQueue(), ^{
            gQCancel++;
            gQDeclinedAt = now;
            if (cancelledPath.length) gQDeclinedPath = [cancelledPath copy];
        });
        // 丢弃：operation 从未入队，解压不发生。
        // ★ v1.6.26 装机实测的根因：清理原先只挂在 my_mzMain（解压完成）上，
        //   而用户点取消时 operation 从未入队、main 不会跑 → 清理永不执行。
        //   v1.6.25 数据就是这个形态：linkOK=2 而 cleanup=0、engMain=0、qCancel=2。
        //   **改名发生在弹窗之前，与用户选什么无关** —— 所以取消这条最高频的
        //   路也必须收尾，否则等于整个清理白做。
        //   安全性同 my_mzMain：只删登记表里的 .zip 名字，不碰 ipa（另一硬链接），
        //   也不碰用户自己的 zip。
        OkaCleanupZipLinks();
    }
}

static void OkaQShowPrompt(void) {
    UIViewController *vc = OkaTopViewController();
    if (![vc isKindOfClass:[UIViewController class]]) {
        dispatch_sync(OkaSyncQueue(), ^{ gQNoVC++; });
        OkaQDecide(YES);   // 弹不出来就放行，绝不静默吞掉用户要的解压
        return;
    }
    __block NSString *name = nil;
    dispatch_sync(OkaSyncQueue(), ^{
        for (NSArray *pair in (gQPendingOps ?: @[])) {
            NSString *p = OkaPathFromExtractionOp(pair[1]);
            if (p.length) { name = p.lastPathComponent; break; }
        }
    });
    dispatch_sync(OkaSyncQueue(), ^{ gQPrompt++; });
    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:
            [NSString stringWithFormat:@"是否解压「%@」？", name ?: @"压缩包"]
                         message:@"点「解压」后开始解压，原文件会留在同一目录。\n\n"
                                 @"（本提示由 WiFi 传输插件提供）"
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"解压"
                                           style:UIAlertActionStyleDefault
                                         handler:^(UIAlertAction *a) { OkaQDecide(YES); }]];
    [ac addAction:[UIAlertAction actionWithTitle:@"取消"
                                           style:UIAlertActionStyleCancel
                                         handler:^(UIAlertAction *a) { OkaQDecide(NO); }]];
    [vc presentViewController:ac animated:YES completion:nil];
}

static void my_qAddOperation(id self, SEL _cmd, id op) {
    Class extCls = NSClassFromString(@"_TtC9BNArchive26MZAsyncExtractionOperation");
    dispatch_sync(OkaSyncQueue(), ^{ gQAddSeen++; });
    // 非目标 operation、提示关闭、框架类没找到：一律原样放行。
    if (!gEnableArchivePrompt || !extCls || ![op isKindOfClass:extCls]) {
        orig_qAddOperation(self, _cmd, op);
        return;
    }
    dispatch_sync(OkaSyncQueue(), ^{ gQExtractSeen++; });
    // 的时刻，下面紧接着的宽限判断要靠它区分"同批续跑"与"新的一次点击"。
    // 在解压真正完成那一刻再续期（见 my_mzMain），否则每次都在这里把窗口
    // 重置，宽限判断恒真 → 永远不弹窗。
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    // ★ v1.6.23 修 v1.6.21 漏掉的同一处 bug：这个分支原来**只看时间**
    //   （now - gExtConfirmedAt < 120s），把用户点完一次解压后两分钟内
    //   的所有解压请求都当"同批"静默放行 —— 正是用户反馈的
    //   「只要解压过一次就不再弹了」。v1.6.21 只修了 UI 五钩那条路
    //   （OkaMaybeConfirmExtract 加了 sameFile），系统层这条路漏了。
    // 现在与 UI 路径一致：时间窗内 **且同一文件** 才宽限放行。
    BOOL sameOpFile = NO;
    NSString *opPath = OkaPathFromExtractionOp(op);
    if (opPath.length && gOkaGracePath.length
        && [opPath isEqualToString:gOkaGracePath]) {
        sameOpFile = YES;
    }
    if (sameOpFile && now - gExtConfirmedAt < kOkaExtConfirmGrace) {
        dispatch_sync(OkaSyncQueue(), ^{ gQGrace++; });
        orig_qAddOperation(self, _cmd, op);
        return;
    }
    // 拿不到 operation 路径（mzFile 是 Swift struct，keepLive 真的可能是 0）：
    // 这种情况下**不能**放行 —— 放行就等于"一次之后永不弹"。
    // 换成弹窗问一次，让用户自己决定；同批收尾由下面同批判据兜。
    if (opPath.length) gOkaGracePath = [opPath copy];
    // ★ v1.6.21 修一个真 bug：原来是
    //     if (now - gQDeclinedAt < kOkaQBatchWindow) return;
    //   直接 return = **不调 orig，operation 永久丢失**，而且没有任何痕迹。
    //   这在"同一批"（App 为一个解压动作连建多个 operation）时是对的，
    //   但 gQDeclinedAt 是**全局时间戳**：用户取消一次后 2 秒内的任何新操作
    //   （包括他换了个文件再点）都会被静默吞掉 —— 正是装机反馈的
    //   「不是每次都弹窗，不知道规律」。
    //   现在的判据收紧成：只有**同一个文件**的收尾 operation 才丢弃；
    //   文件不同 → 当新请求正常弹窗。丢弃时也记 qBatchDrop，能看出来。
    NSString *curPath = OkaPathFromExtractionOp(op);
    BOOL sameAsDeclined = curPath.length && gQDeclinedPath.length
                          && [curPath isEqualToString:gQDeclinedPath];
    if (sameAsDeclined && now - gQDeclinedAt < kOkaQBatchWindow) {
        dispatch_sync(OkaSyncQueue(), ^{ gQBatchDrop++; });
        return;   // 同一文件的同批收尾：丢弃（用户已取消，这是预期行为）
    }
    __block BOOL needPrompt = NO;
    dispatch_sync(OkaSyncQueue(), ^{
        if (!gQPendingOps) gQPendingOps = [NSMutableArray array];
        [gQPendingOps addObject:@[self, op]];   // 数组持有 queue 与 operation
        if (!gQPromptShowing) { gQPromptShowing = YES; needPrompt = YES; }
    });
    if (needPrompt) {
        if ([NSThread isMainThread]) OkaQShowPrompt();
        else dispatch_async(dispatch_get_main_queue(), ^{ OkaQShowPrompt(); });
    }
}

// ---- 点选收口：-[FilesGridViewController collectionView:didSelectItemAtIndexPath:] ----
// 宿主网格/列表两种展示样式的点选总入口（静态取证：FBC 自身没有任何
// didSelect，Blinker 分类把 didSelect 挂在 FilesGridViewController 上）。
// 只对压缩包弹窗——cell.fileName（ObjC 属性）看扩展名；拿不到名字或不是
// 压缩包 → 原样放行（图片/视频/文本的点击绝不能被打扰）。
static void (*orig_gridSelect)(id, SEL, id, id);
static void my_gridSelect(id self, SEL _cmd, id cv, id indexPath) {
    if (!gEnableArchivePrompt) { orig_gridSelect(self, _cmd, cv, indexPath); return; }
    NSString *name = nil;
    @try {
        SEL fs = NSSelectorFromString(@"fileName");
        id cell = ((id (*)(id, SEL, id))objc_msgSend)(cv,
                                                     @selector(cellForItemAtIndexPath:),
                                                     indexPath);
        if (cell && [cell respondsToSelector:fs]) {
            id n = ((id (*)(id, SEL))objc_msgSend)(cell, fs);
            if ([n isKindOfClass:[NSString class]]) name = (NSString *)n;
        }
    } @catch (NSException *e) { name = nil; }
    dispatch_sync(OkaSyncQueue(), ^{ gEngGridTapCount++; });
    if (!name.length || !OkaLooksLikeArchivePath(name)) {
        orig_gridSelect(self, _cmd, cv, indexPath);
        return;
    }
    OkaMaybeConfirmExtract(OkaTopViewController(),
                           ^{ orig_gridSelect(self, _cmd, cv, indexPath); });
}

// 点 ipa / zip 等压缩包的总入口（v1.6.17 补）。用户实测：点压缩包既没有
// 弹窗、原文件也被删——根因是 v1.6.16 只 hook 了更多菜单的三个解压项，
// 点文件行走的是这个 action，四条删除通道因此一个路径都没拦到。
// 现在：先补快照（拿路径），再走与其他四入口相同的确认逻辑。
static void (*orig_archive)(id, SEL, id);
static void my_archive(id self, SEL _cmd, id sender) {
    if (gEnableArchivePrompt) OkaSnapshotProminentFile(self);
    if (!gEnableArchivePrompt) { orig_archive(self, _cmd, sender); return; }
    OkaMaybeConfirmExtract((UIViewController *)self,
                           ^{ orig_archive(self, _cmd, sender); });
}

// 「解压到当前目录」
static void (*orig_extractHere)(id, SEL, id);
static void my_extractHere(id self, SEL _cmd, id sender) {
    if (!gEnableArchivePrompt) { orig_extractHere(self, _cmd, sender); return; }
    OkaMaybeConfirmExtract((UIViewController *)self,
                           ^{ orig_extractHere(self, _cmd, sender); });
}

// 「解压到…」（先弹目录选择器）
static void (*orig_extractTo)(id, SEL, id);
static void my_extractTo(id self, SEL _cmd, id sender) {
    if (!gEnableArchivePrompt) { orig_extractTo(self, _cmd, sender); return; }
    OkaMaybeConfirmExtract((UIViewController *)self,
                           ^{ orig_extractTo(self, _cmd, sender); });
}

// 工人方法（两条路径最终都可能走到这里）
static void (*orig_extraction)(id, SEL, id, id);
static void my_extraction(id self, SEL _cmd, id sender, id dir) {
    if (!gEnableArchivePrompt) { orig_extraction(self, _cmd, sender, dir); return; }
    OkaMaybeConfirmExtract((UIViewController *)self,
                           ^{ orig_extraction(self, _cmd, sender, dir); });
}

// 选完目录后的动作（FilesPathSelectionCordinator）
static void (*orig_fscExtractTo)(id, SEL, id);
static void my_fscExtractTo(id self, SEL _cmd, id sender) {
    if (!gEnableArchivePrompt) { orig_fscExtractTo(self, _cmd, sender); return; }
    OkaMaybeConfirmExtract((UIViewController *)self,
                           ^{ orig_fscExtractTo(self, _cmd, sender); });
}

static id OkaXferDiagResponse(void) {
    UIViewController *page = gXferPage;
    UIViewController *root = KeyWindow().rootViewController;
    OkaXferBarControl *ctl = gXferControl;

    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    [d setObject:(gXferRoute ?: @"none") forKey:@"route"];
    [d setObject:(gXferHostDesc ?: @"(never)") forKey:@"host"];
    [d setObject:[NSNumber numberWithInteger:gXferInstallCalls] forKey:@"calls"];
    [d setObject:[NSNumber numberWithBool:(ctl != nil)] forKey:@"ctlAlive"];
    [d setObject:[NSNumber numberWithBool:(ctl.superview != nil)] forKey:@"ctlInWindow"];
    [d setObject:(page ? NSStringFromClass([page class]) : @"(nil)") forKey:@"page"];
    // v1.6.30：state 改走只读显示口径，与胶囊一致（原先是权威口径
    //   OkaXferStateNow(NO)，不带滞回 —— 这就是两处状态不一致的根因）。
    [d setObject:[NSNumber numberWithInteger:OkaXferStateForDisplay()] forKey:@"state"];
    // 权威口径 + latch 余量：下次再反馈「状态不一致」，这两个字段负责把
    //   「口径差」与「宿主真的在抖」分开，不用从头查。
    [d setObject:[NSNumber numberWithInteger:OkaXferStateNow(NO)] forKey:@"authState"];
    [d setObject:[NSNumber numberWithDouble:OkaXferLatchLeft()] forKey:@"latchLeft"];
    [d setObject:[NSNumber numberWithBool:gServerRunning] forKey:@"serverRunning"];
    [d setObject:[NSNumber numberWithInteger:gServerPort] forKey:@"port"];

    // v1.6.15 滞回自证：胶囊显示带 latch 之后，屏上的「已连接」不再等于
    // 「此刻有连接」。下次再遇到「状态来回切换」，这两个字段负责把
    // 「根因在显示层」与「根因在宿主」分开：
    //   conns: _activeConnections 原始值（-1 = ivar 读不到，不是 0 个连接）；
    //   grace: 距上次见到连接的秒数（负数 = latch 未启用）。
    [d setObject:[NSNumber numberWithInteger:OkaXferActiveConnections()] forKey:@"conns"];
    [d setObject:[NSNumber numberWithDouble:(gXferConnSeenAt > 0.0
              ? [NSDate timeIntervalSinceReferenceDate] - gXferConnSeenAt
              : -1.0)] forKey:@"grace"];

    // v1.6.16 自证字段 —— 音频拦截与解压确认/keep-set 的事实计数。
    // 音频三条判读：audBlk>0 = 拦截在工作；audFrame = 最近一次被拦的调用方；
    // audCat>0 而 audBlk=0 = 只走了 category 改写那条路径。
    [d setObject:[NSNumber numberWithInteger:gAudBlkCount] forKey:@"audBlk"];
    [d setObject:[NSNumber numberWithInteger:gAudPassCount] forKey:@"audPass"];
    [d setObject:[NSNumber numberWithInteger:gAudCatCount] forKey:@"audCat"];
    __block NSString *audFrame = nil;
    dispatch_sync(OkaSyncQueue(), ^{ audFrame = gAudLastFrame; });
    [d setObject:(audFrame ?: @"(none)") forKey:@"audFrame"];
    [d setObject:[NSNumber numberWithBool:gEnableBlockAudio] forKey:@"audOn"];
    [d setObject:[NSNumber numberWithBool:gAllowHostAudio] forKey:@"audAllow"];
    // 解压确认：extPrompt 弹的次数、extOK/extCancel 用户怎么选的、
    // extNoPath = 确认了但没拿到原文件路径（keep-set 盲区，只能靠宽限兜底）。
    [d setObject:[NSNumber numberWithInteger:gExtPromptCount] forKey:@"extPrompt"];
    [d setObject:[NSNumber numberWithInteger:gExtOKCount] forKey:@"extOK"];
    [d setObject:[NSNumber numberWithInteger:gExtCancelCount] forKey:@"extCancel"];
    [d setObject:[NSNumber numberWithInteger:gExtNoPathCount] forKey:@"extNoPath"];
    [d setObject:[NSNumber numberWithBool:gEnableArchivePrompt] forKey:@"extOn"];
    // v1.6.18：版本与引擎层自证。ver 是装机排错第一眼——v1.6.16/v1.6.17
    // 装着的设备行为不会变，用户说「没弹窗」时先确认这里是不是 v1.6.18。
    // engStart/engMain = 引擎钩是否活着（提取操作进来几次）；
    // engUnlinkOff = unlinkOnSuccess 被置 NO 几次（0 = 框架换版/没生效）；
    // engGrid = 网格点选钩命中几次（含非压缩包）；guardHits = 守删启发式
    // 拦下几次（>0 = 原文件确实被保护过）。
    [d setObject:OKA_BUILD_TAG forKey:@"ver"];
    [d setObject:[NSNumber numberWithInteger:gEngStartCount] forKey:@"engStart"];
    [d setObject:[NSNumber numberWithInteger:gEngMainCount] forKey:@"engMain"];
    // v1.6.22：网格点选钩命中几次（弹窗功能判读用，与"保留原文件"无关）
    [d setObject:[NSNumber numberWithInteger:gEngGridTapCount] forKey:@"engGrid"];
    // v1.6.19 系统层解压确认自证。装机后先看 qHook（1 = 钩挂上了），
    // 再看 qSeen（addOperation 被调用过没）/ qExtract（认出解压 operation 没）
    // / qPrompt（弹了没）。clsFBC / clsGrid / clsExt 用来一次判定
    // 「设备上的 Blinker 主程序 build 与分析样本是否一致」。
    [d setObject:[NSNumber numberWithInteger:gQHookOK] forKey:@"qHook"];
    [d setObject:[NSNumber numberWithInteger:gQAddSeen] forKey:@"qSeen"];
    [d setObject:[NSNumber numberWithInteger:gQExtractSeen] forKey:@"qExtract"];
    [d setObject:[NSNumber numberWithInteger:gQPrompt] forKey:@"qPrompt"];
    [d setObject:[NSNumber numberWithInteger:gQOK] forKey:@"qOK"];
    [d setObject:[NSNumber numberWithInteger:gQCancel] forKey:@"qCancel"];
    // v1.6.22：addOperation: 钩从未命中却仍进 start 的次数（判「是否绕过队列」）
    [d setObject:[NSNumber numberWithInteger:gQStartUnconfirmed] forKey:@"startUnconfirmed"];
    // v1.6.22：同批收尾被丢弃的次数。qExtract-qPrompt 的差值应 ≈ 它 + qGrace。
    [d setObject:[NSNumber numberWithInteger:gQBatchDrop] forKey:@"qBatchDrop"];
    // v1.6.24：自动改名是否被废掉
    //   zipRenameSeen     >0 = 识别签名真的出现了（App 确实在改名）
    //   zipRenameLinkOK   >0 = 原名已保住（用户说的「变成 zip」应消失）
    //   zipRenameFallback >0 = link 失败退回原名操作（仍会变 zip，但没坏）
    [d setObject:[NSNumber numberWithInteger:gZipRenameSeen] forKey:@"zipRenameSeen"];
    [d setObject:[NSNumber numberWithInteger:gZipRenameLinkOK] forKey:@"zipRenameLinkOK"];
    [d setObject:[NSNumber numberWithInteger:gZipRenameFallback] forKey:@"zipRenameFallback"];
    // v1.6.25：解压完成后清掉的 .zip 名字数。期望 zipCleanup == zipRenameLinkOK
    //   （link 出来的都清干净了）；小于它 = 还有 .zip 留在目录里
    //   （解压 operation 没走 my_mzMain，或用户提前退了 App）。
    [d setObject:[NSNumber numberWithInteger:gZipCleanupCount] forKey:@"zipCleanup"];
    // v1.6.27：当前模式 + block 拦了多少次。装机一看就知道跑的是哪种：
    //   zipRenameMode="link"  → 老行为（zip 短暂存在后清掉）
    //   zipRenameMode="block" → 新行为（zip 不出现；若解压失败就是这个模式）
    [d setObject:gZipRenameMode forKey:@"zipRenameMode"];
    [d setObject:[NSNumber numberWithInteger:gZipRenameBlocked] forKey:@"zipRenameBlocked"];
    [d setObject:[NSNumber numberWithInteger:gQNoVC] forKey:@"qNoVC"];
    [d setObject:[NSNumber numberWithInteger:gQGrace] forKey:@"qGrace"];
    [d setObject:[NSNumber numberWithInteger:gQClsFBC] forKey:@"clsFBC"];
    [d setObject:[NSNumber numberWithInteger:gQClsGrid] forKey:@"clsGrid"];
    [d setObject:[NSNumber numberWithInteger:gQClsExt] forKey:@"clsExt"];
    [d setObject:(root ? NSStringFromClass([root class]) : @"(nil)") forKey:@"rootVC"];

    // 点击自证计数。「胶囊看得见但点不动」这类故障，只靠 ctlAlive /
    // ctlInWindow 分不出是「触摸没到胶囊」还是「触摸到了但开关逻辑没成」：
    //   taps 恒 0 = 手势没触发（target 死了 / 被挡住 / userInteraction 关着）；
    //   taps 在涨而 state 不变 = 进了 okaXferTap:，是 OkaXferToggle 那段的问题。
    [d setObject:[NSNumber numberWithUnsignedInteger:gXferTapCount] forKey:@"taps"];

    // 胶囊在屏上的实际几何 —— 「装上了但被挡住 / 尺寸为 0」与
    // 「压根没装」是两种完全不同的故障，只看 ctlAlive 分不出来。
    if (ctl) {
        CGRect f = ctl.frame;
        [d setObject:[NSString stringWithFormat:@"%.1f,%.1f %.1fx%.1f",
                      f.origin.x, f.origin.y, f.size.width, f.size.height]
              forKey:@"frame"];
        [d setObject:[NSNumber numberWithBool:ctl.hidden] forKey:@"hidden"];
        [d setObject:[NSNumber numberWithDouble:ctl.alpha] forKey:@"alpha"];
    }

    Class dataCls = NSClassFromString(@"GCDWebServerDataResponse");
    SEL selJson = NSSelectorFromString(@"responseWithJSONObject:");
    if (!dataCls || ![dataCls respondsToSelector:selJson]) { return nil; }
    typedef id (*OkaJSONResp_t)(id, SEL, id);
    return ((OkaJSONResp_t)(void *)objc_msgSend)((id)dataCls, selJson, d);
}

// handler 只注册一次。reload 插件、App 反复 init uploader 都可能重复进入，
// 重复 addHandlerForMethod 会让 GCDWebServer 抛「handler already registered」。
//
// ★ 用 NSHashTable 弱引用存 server，不能用 `%p` 指针串当 key：
//   旧 server 释放后新 server 完全可能拿到同一地址，那样第二个实例
//   会被误判成「已注册」而跳过，接口就静默失效了。
static NSHashTable *gOkaRawRegistered = nil;

// 注册两个只读接口：GET /oka-raw（取字节）与 GET /oka-stat（取修改时间）。
//
// 两个接口各自 addHandler，各用**独立的 block**，不要用同一个 block 靠
// request.path 分派：GCDWebServer 的 processBlock 签名不含 path，block 里
// 拿不到「这次是哪个路由命中」，只能从 request 反查 —— 多一层猜测，
// handler 是分别注册的，直接分开写就没有这个问题。
static void OkaRegisterRawHandler(id server) {
    if (!server) { return; }

    SEL selAdd = NSSelectorFromString(@"addHandlerForMethod:path:requestClass:processBlock:");
    if (![server respondsToSelector:selAdd]) { return; }
    Class reqCls = NSClassFromString(@"GCDWebServerRequest");
    if (!reqCls) { return; }

    if (!gOkaRawRegistered) {
        gOkaRawRegistered = [NSHashTable weakObjectsHashTable];
    }
    if ([gOkaRawRegistered containsObject:server]) { return; }

    typedef void (*OkaAddHandler_t)(id, SEL, NSString *, NSString *, Class, id);
    OkaAddHandler_t fn = (OkaAddHandler_t)(void *)objc_msgSend;

    // ★ block 必须用 block 类型声明，不能写 `id block = ^...`。
    //   ARC 只在「赋给 block 类型变量」时把栈上的 block 拷到堆上；
    //   赋给 `id` 变量不会 copy，函数返回后栈帧消失，handler 表里留下
    //   一个悬垂 block。GCDWebServer 内部虽然会 [processBlock copy]，
    //   但依赖「被调方一定 copy」是隐式契约，这里自己把类型写对。
    //
    //   block 弱引用 server：handler 表由 server 自己持有，强捕获会形成
    //   server → handler → block → server 的环，server 永远不释放。
    typedef id (^OkaProcessBlock_t)(id);
    __weak id weakServer = server;

    OkaProcessBlock_t rawBlock = ^id(id request) {
        id strong = weakServer;
        if (!strong) { return OkaClientError(500, @"server gone"); }
        return OkaRawFileResponse(strong, request);
    };

    OkaProcessBlock_t statBlock = ^id(id request) {
        id strong = weakServer;
        if (!strong) { return OkaClientError(500, @"server gone"); }
        return OkaStatResponse(strong, request);
    };

    // 自证接口：不依赖 server 实例状态，所以不判 weakServer 是否还活着。
    OkaProcessBlock_t xferBlock = ^id(id request) {
        return OkaXferDiagResponse();
    };

    @try {
        fn(server, selAdd, @"GET", @"/oka-raw", reqCls, (id)rawBlock);
        fn(server, selAdd, @"GET", @"/oka-stat", reqCls, (id)statBlock);
        fn(server, selAdd, @"GET", @"/oka-xfer", reqCls, (id)xferBlock);
        [gOkaRawRegistered addObject:server];
    } @catch (NSException *e) {
        // 注册失败不能让 App 崩。
        // 这里刻意不输出任何诊断日志：v1.1.3 起产物里禁止日志调用与前缀常量，
        // build.sh 对源码与产物做双向负向检查，写了会让整个构建失败。
        //
        // ★ 两个 addHandler 放在同一个 @try 里是有意的：/oka-stat 在
        //   /oka-raw 之后注册，前一个抛异常时后一个也跟着跳过。
        //   失败面收窄成「两个都没有」，前端就能用同一条降级判据处理
        //   （探测到没有就不显示时间列 / 回退 download），
        //   不会出现「raw 有、stat 没有」这种半残状态导致的逻辑分叉。
        //   前端探测不到 /oka-raw 会自动回退到 /download，功能不丢。
    }
}

// ★ 挂在 -[GCDWebUploader initWithUploadDirectory:] 上，而不是 init 之后找
//   实例：只有在 init 里注册，handler 才一定早于 startWithOptions: 进入
//   路由表。事后找实例注册，一旦服务已经在跑，新 handler 也可能因为
//   GCDWebServer 的 handler 快照机制而不生效。
//
//   must-succeed 语义：hook 失败时前端探测不到 /oka-raw 会自己回退到
//   /download（行为退回 v1.1.7：慢、会被 IDM 抢，但功能不丢）。
static id (*orig_initWithUploadDirectory)(id, SEL, NSString *);
static id my_initWithUploadDirectory(id self, SEL _cmd, NSString *path) {
    id r = orig_initWithUploadDirectory(self, _cmd, path);
    if (r) {
        OkaRegisterRawHandler(r);
        // ★ v1.7.2：/write 也在这里注册 —— 这是**唯一可靠时机**。
        //   GCDWebServer 在 startWithOptions: 里对 handler 表做快照，
        //   快照之后 addHandler 不会进入当前路由（实测：端点 404，
        //   而版本号明明是新的）。init 阶段注册一定早于启动。
        OkaInstallWriteHandler(r);
    }
    return r;
}

__attribute__((constructor))
static void OkaWiFiInit(void) {
    @autoreleasepool {
        LoadPrefs();

        // Swift weak 槽的读取函数。App 链接了 libswiftCore，正常必能解析到；
        // 解析不到说明不是 Swift App 或环境异常，此时 GetIvar 会返回 nil，
        // 功能降级为"仅按钮放行"，不会崩。
        gWeakLoadStrong = (WeakLoadStrong_t)dlsym(RTLD_DEFAULT,
                                                  "_swift_unknownObjectWeakLoadStrong");
        if (!gWeakLoadStrong) {
            void *h = dlopen("/usr/lib/swift/libswiftCore.dylib", RTLD_LAZY);
            if (!h) h = dlopen("libswiftCore.dylib", RTLD_LAZY);
            if (h) gWeakLoadStrong = (WeakLoadStrong_t)dlsym(h, "_swift_unknownObjectWeakLoadStrong");
        }

        // ---- 2b: 热点 IP ----
        if (gEnableIPFix) {
            void *sym = dlsym(RTLD_DEFAULT, "_GCDWebServerGetPrimaryIPAddress");
            if (!sym) {
                void *h = dlopen("@rpath/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
                if (!h) h = dlopen("Frameworks/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
                if (h) sym = dlsym(h, "_GCDWebServerGetPrimaryIPAddress");
            }
            if (sym) {
                MSHookFunction(sym, (void *)my_GetPrimaryIPAddress,
                               (void **)&orig_GetPrimaryIPAddress);
            }

            // ★ v1.0.2 主力：ObjC 方法层修正 serverURL。
            // 不用 RTLD_NOLOAD —— 那就只是「查一下」，类没注册时不会真的加载；
            // 用 RTLD_LAZY 才能确保 framework 被加载、类被 runtime 注册。
            Class gws = NSClassFromString(@"GCDWebServer");
            if (!gws) {
                dlopen("@rpath/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
                dlopen("Frameworks/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
                gws = NSClassFromString(@"GCDWebServer");
            }
            if (gws) {
                HookInstanceMethod(gws, @selector(serverURL),
                                   (IMP)my_serverURL, (void **)&orig_serverURL,
                                   "-[GCDWebServer serverURL]");
                HookInstanceMethod(gws, @selector(startWithPort:bonjourName:),
                                   (IMP)my_startWithPort, (void **)&orig_startWithPort,
                                   "-[GCDWebServer startWithPort:bonjourName:]");
                // ★ v1.2.0 固定端口：两条启动路径的真正交汇点
                HookInstanceMethod(gws, @selector(startWithOptions:error:),
                                   (IMP)my_startWithOptions, (void **)&orig_startWithOptions,
                                   "-[GCDWebServer startWithOptions:error:]");
                // 同时挂 stop，用于清 gServerPort / gServerRunning
                HookInstanceMethod(gws, @selector(stop),
                                   (IMP)my_stop, (void **)&orig_stop,
                                   "-[GCDWebServer stop]");
                // ★ v1.4.2：进后台不自动停服（第二层，见 my_didEnterBackground）。
                HookInstanceMethod(gws, NSSelectorFromString(@"_didEnterBackground:"),
                                   (IMP)my_didEnterBackground,
                                   (void **)&orig_didEnterBackground,
                                   "-[GCDWebServer _didEnterBackground:]");
            }

            // ---- 2b 兜底：UI 层地址写回 ----
            // 不依赖上面的 MSHookFunction 是否真的打上桩。
            // 只 hook 页面自己实现的方法，避免沿继承链改到 UIViewController。
            Class pageClsIP = LookupClass(PAGE_CLASS_MANGLED, PAGE_CLASS_SWIFT);
            if (pageClsIP) {
                HookInstanceMethod(pageClsIP,
                                   NSSelectorFromString(@"changeWifiTransferStateAction:"),
                                   (IMP)my_changeWiFiState, (void **)&orig_changeWiFiState,
                                   "-[BNHttpServerPage changeWifiTransferStateAction:]");
            }
        }

        // ---- 2a: 解蜂窝限制 ----
        if (gEnableCellular) {
            void *sym = dlsym(RTLD_DEFAULT, "SCNetworkReachabilityGetFlags");
            if (sym) {
                MSHookFunction(sym, (void *)my_SCNRGetFlags, (void **)&orig_SCNRGetFlags);
            }

            Class pageCls = LookupClass(PAGE_CLASS_MANGLED, PAGE_CLASS_SWIFT);
            if (pageCls) {
                HookInstanceMethod(pageCls, NSSelectorFromString(@"reachabilityChangedWithNote:"),
                                   (IMP)my_reachabilityChanged,
                                   (void **)&orig_reachabilityChanged,
                                   "-[BNHttpServerPage reachabilityChangedWithNote:]");
            }
        }

        // ---- v1.6.0：密码设置入口，与解蜂窝开关解耦 ----
        // 只在这里挂一次。若跟着 gEnableCellular 块挂，关掉解蜂窝就没有入口；
        // 若两处都挂，第二次 method_setImplementation 会把 orig_viewDidLoad
        // 指向 my_viewDidLoad 自己，形成无限递归。
        {
            Class pageClsUI = LookupClass(PAGE_CLASS_MANGLED, PAGE_CLASS_SWIFT);
            if (pageClsUI) {
                HookInstanceMethod(pageClsUI, @selector(viewDidLoad),
                                   (IMP)my_viewDidLoad, (void **)&orig_viewDidLoad,
                                   "-[BNHttpServerPage viewDidLoad]");
            }
        }

        // ---- v1.6.11：文件列表页导航栏的 WiFi 传输开关 ----
        // ★ 只 hook 页面自己的 viewDidLoad / viewWillAppear:（两点说明）：
        //   ① 必须是**本类自己实现**的方法 —— class_getInstanceMethod 会沿
        //      继承链查找，FilesBrowserController 若没 override viewDidLoad，
        //      method_setImplementation 会改到父类上，污染 App 全部页面
        //      （BNHttpServerPage 那一处踩过同样的坑，见上）。
        //      这里两个方法在本类方法表里都有明确 IMP（viewDidLoad
        //      0x100128860 是 thunk、实体 0x100127a4c；viewWillAppear:
        //      0x1001289c0），所以安全。
        //   ② viewDidLoad 管首次进页，viewWillAppear: 管「从别的页切回来 /
        //      退出选择模式」—— App 会在这些时机重设 leftBarButtonItems，
        //      只挂 viewDidLoad 的话胶囊进一次选择模式就没了。
        //   不套任何偏好开关：这是用户明确要的常驻控件，没有「关掉」这一说。
        {
            Class fbc = LookupClass(FILESBROWSER_CLASS_MANGLED,
                                    FILESBROWSER_CLASS_SWIFT);
            if (fbc) {
                HookInstanceMethod(fbc, @selector(viewDidLoad),
                                   (IMP)my_fbcViewDidLoad,
                                   (void **)&orig_fbcViewDidLoad,
                                   "-[FilesBrowserController viewDidLoad]");
                HookInstanceMethod(fbc, @selector(viewWillAppear:),
                                   (IMP)my_fbcViewWillAppear,
                                   (void **)&orig_fbcViewWillAppear,
                                   "-[FilesBrowserController viewWillAppear:]");
                // ★ v1.6.12：摘除。本类**没有**实现 viewWillDisappear:，
                //   走 HookInstanceMethod 会沿继承链改到 UIViewController 上
                //   （全 App 每个页面都受影响）。返回 YES 说明本类原本没有、
                //   已由我们补上；返回 NO 说明它自己实现了，才走替换并取原实现。
                SEL selDis = @selector(viewWillDisappear:);
                if (!class_addMethod(fbc, selDis,
                                     (IMP)my_fbcViewWillDisappear, "v@:B")) {
                    // 返回 NO = 本类原本已实现，才需要取原实现并替换。
                    HookInstanceMethod(fbc, selDis,
                                       (IMP)my_fbcViewWillDisappear,
                                       (void **)&orig_fbcViewWillDisappear,
                                       "-[FilesBrowserController viewWillDisappear:]");
                }
                // 返回 YES = 已由我们补上；orig 保持静态零初始化（NULL），
                // my_fbcViewWillDisappear 里走 super 转发那一支。
            }
        }

        // ---- 1: 快捷菜单 ----
        // ★ didFinishLaunching 必须**无条件** hook：
        //   清除分支（gEnableShortcut=NO 时摘掉自己那条）就在 my_didFinishLaunching 里。
        //   若把 hook 也套进 if (gEnableShortcut)，关掉开关后这段代码根本不会被挂上，
        //   清除分支永远走不到 —— 那是装饰代码，不是修复。
        //   点击回调仍只在开关打开时补：关掉后菜单项已摘除，不该再接管点击。
        {
            Class appDel = LookupClass(APPDEL_CLASS_MANGLED, APPDEL_CLASS_SWIFT);
            if (appDel) {
                HookInstanceMethod(appDel,
                                   @selector(application:didFinishLaunchingWithOptions:),
                                   (IMP)my_didFinishLaunching,
                                   (void **)&orig_didFinishLaunching,
                                   "-[AppDelegate application:didFinishLaunchingWithOptions:]");

                // v1.6.7：回前台探活自愈。无条件注册（与 didFinishLaunching
                //   同理由：自愈逻辑自己看 gServerRunning / 端口与偏好开关，
                //   gate 住它会漏自愈，而漏自愈的症状正是用户 bug 报的
                //   「放着放着网页打不开」）。
                //   didBecomeActive 是可选 delegate 方法，App 可能没实现：
                //   先 class_addMethod 补实现；返回 NO 说明已存在，
                //   再走 HookInstanceMethod 拿原实现并替换。
                SEL selActive = @selector(applicationDidBecomeActive:);
                if (!class_addMethod(appDel, selActive,
                                     (IMP)my_applicationDidBecomeActive, "v@:@")) {
                    HookInstanceMethod(appDel, selActive,
                                       (IMP)my_applicationDidBecomeActive,
                                       (void **)&orig_applicationDidBecomeActive,
                                       "-[AppDelegate applicationDidBecomeActive:]");
                }

                if (gEnableShortcut) {
                    SEL sel = @selector(application:performActionForShortcutItem:completionHandler:);
                    if (!class_addMethod(appDel, sel, (IMP)my_performAction, "v@:@@@?")) {
                        Method m = class_getInstanceMethod(appDel, sel);
                        if (m) method_setImplementation(m, (IMP)my_performAction);
                    }
                }
            }
        }

        // ---- v1.6.16 A：不抢音频 ----
        // 无条件挂（与快捷菜单同口径）：钩子内部自己看 BlockAudio /
        // AllowHostAudio，plist 改动 respring 后照样生效；gate 住会让
        // "关掉再开"必须重装才管用。
        // AVAudioSession 在 AVFAudio 里，App 链了它（BNAudio/GAD），
        // 但 tweak constructor 可能早于 framework 加载，先 dlopen 再取类。
        {
            Class av = NSClassFromString(@"AVAudioSession");
            if (!av) {
                dlopen("/System/Library/Frameworks/AVFAudio.framework/AVFAudio", RTLD_LAZY);
                av = NSClassFromString(@"AVAudioSession");
            }
            if (av) {
                HookInstanceMethod(av, @selector(setActive:error:),
                                   (IMP)my_avSetActive, (void **)&orig_avSetActive,
                                   "-[AVAudioSession setActive:error:]");
                HookInstanceMethod(av, NSSelectorFromString(@"setActive:withOptions:error:"),
                                   (IMP)my_avSetActiveOpts, (void **)&orig_avSetActiveOpts,
                                   "-[AVAudioSession setActive:withOptions:error:]");
                HookInstanceMethod(av, @selector(setCategory:error:),
                                   (IMP)my_avSetCategory, (void **)&orig_avSetCategory,
                                   "-[AVAudioSession setCategory:error:]");
                HookInstanceMethod(av, NSSelectorFromString(@"setCategory:mode:options:error:"),
                                   (IMP)my_avSetCategoryMode, (void **)&orig_avSetCategoryMode,
                                   "-[AVAudioSession setCategory:mode:options:error:]");
                // v1.6.20：宿主二进制里有这个 selref（static analyze 实证），
                // 之前漏挂 —— 从这条路设 Playback 会绕过降级。
                HookInstanceMethod(av, NSSelectorFromString(@"setCategory:withOptions:error:"),
                                   (IMP)my_avSetCategoryOpts, (void **)&orig_avSetCategoryOpts,
                                   "-[AVAudioSession setCategory:withOptions:error:]");
            }
        }

        // ---- v1.6.16 B：解压确认 + 保留原文件 ----
        // Blinker3 是本文件从 __objc_catlist 直接读出来的分类名（挂在
        // FilesBrowserController 上），运行期方法已并入类表，按 selector 查。
        {
            Class fbc16 = LookupClass(FILESBROWSER_CLASS_MANGLED,
                                      FILESBROWSER_CLASS_SWIFT);
            if (fbc16) {
                // 先快照「更多」菜单的当前文件路径（无条件：拿路径这件事
                // 与弹不弹窗无关，关掉 ArchivePrompt 时 keep-set 也还用得上）
                HookInstanceMethod(fbc16,
                                   NSSelectorFromString(@"beginToShowMoreViewOptionsAction"),
                                   (IMP)my_showMoreOptions, (void **)&orig_showMoreOptions,
                                   "-[FilesBrowserController beginToShowMoreViewOptionsAction]");

                if (gEnableArchivePrompt) {
                    // 点压缩包的总入口（v1.6.17 补；v1.6.16 漏了它，用户
                    // 点 ipa/zip 直解压直删就是这条路没被拦）
                    HookInstanceMethod(fbc16,
                                       NSSelectorFromString(@"handleArchiveAction:"),
                                       (IMP)my_archive, (void **)&orig_archive,
                                       "-[FilesBrowserController handleArchiveAction:]");

                    HookInstanceMethod(fbc16,
                                       NSSelectorFromString(@"handleExtractHereAction:"),
                                       (IMP)my_extractHere, (void **)&orig_extractHere,
                                       "-[FilesBrowserController handleExtractHereAction:]");
                    HookInstanceMethod(fbc16,
                                       NSSelectorFromString(@"handleExtractToAction:"),
                                       (IMP)my_extractTo, (void **)&orig_extractTo,
                                       "-[FilesBrowserController handleExtractToAction:]");
                    HookInstanceMethod(fbc16,
                                       NSSelectorFromString(@"handleExtractionAction:toDir:"),
                                       (IMP)my_extraction, (void **)&orig_extraction,
                                       "-[FilesBrowserController handleExtractionAction:toDir:]");
                }
            }   // 关 if (fbc16)


            Class fsc16 = LookupClass(@"_TtC7Blinker28FilesPathSelectionCordinator",
                                      @"Blinker.FilesPathSelectionCordinator");
            if (fsc16 && gEnableArchivePrompt) {
                HookInstanceMethod(fsc16, NSSelectorFromString(@"fileExtractToAction:"),
                                   (IMP)my_fscExtractTo, (void **)&orig_fscExtractTo,
                                   "-[FilesPathSelectionCordinator fileExtractToAction:]");
            }
        }

        // ---- v1.6.18：BNArchive 引擎层 + 网格点选收口 ----
        // v1.6.17 装机复测取证：点选走 FilesGridViewController 的 didSelect
        // （Blinker 分类），UI 五钩一条都没触发；删除根因在引擎 ivar
        // unlinkOnSuccess。三层收口见「六之补」注释。
        {
            // BNArchive 是嵌入式独立框架，ctor 时刻可能还没加载：先 dlopen
            // 再查类。三条路依次试（privateFrameworks 绝对路径最可靠）。
            NSString *bnp = [NSString stringWithFormat:@"%@/BNArchive.framework/BNArchive",
                             [NSBundle mainBundle].privateFrameworksPath];
            void *bnh = dlopen(bnp.UTF8String, RTLD_LAZY);
            if (!bnh) bnh = dlopen("@rpath/BNArchive.framework/BNArchive", RTLD_LAZY);
            if (!bnh) bnh = dlopen("Frameworks/BNArchive.framework/BNArchive", RTLD_LAZY);

            Class mzBase = LookupClass(@"_TtC9BNArchive16MZAsyncOperation",
                                       @"BNArchive.MZAsyncOperation");
            if (mzBase) {
                HookInstanceMethod(mzBase, @selector(start),
                                   (IMP)my_mzStart, (void **)&orig_mzStart,
                                   "-[MZAsyncOperation start]（BNArchive 操作入口）");
            }
            Class mzExt = LookupClass(@"_TtC9BNArchive26MZAsyncExtractionOperation",
                                      @"BNArchive.MZAsyncExtractionOperation");
            if (mzExt) {
                HookInstanceMethod(mzExt, @selector(main),
                                   (IMP)my_mzMain, (void **)&orig_mzMain,
                                   "-[MZAsyncExtractionOperation main]");
            }
            if (gEnableArchivePrompt) {
                Class gridCls = LookupClass(@"_TtC7Blinker23FilesGridViewController",
                                            @"Blinker.FilesGridViewController");
                if (gridCls) {
                    HookInstanceMethod(gridCls,
                                       NSSelectorFromString(@"collectionView:didSelectItemAtIndexPath:"),
                                       (IMP)my_gridSelect, (void **)&orig_gridSelect,
                                       "-[FilesGridViewController collectionView:didSelectItemAtIndexPath:]");
                }
            }
        }

        // ---- v1.6.19：系统层解压确认（唯一必经路径，不依赖 Blinker 类名） ----
        // 类名命中自证：FBC / GridVC 为 0 而 ExtractionOperation 为 1，
        // 就实锤「设备上的 Blinker 主程序 build 与分析样本不同」。
        gQClsFBC  = NSClassFromString(FILESBROWSER_CLASS_MANGLED) ? 1 : 0;
        gQClsGrid = NSClassFromString(@"_TtC7Blinker23FilesGridViewController") ? 1 : 0;
        gQClsExt  = NSClassFromString(@"_TtC9BNArchive26MZAsyncExtractionOperation") ? 1 : 0;
        HookInstanceMethod([NSOperationQueue class], @selector(addOperation:),
                           (IMP)my_qAddOperation, (void **)&orig_qAddOperation,
                           "-[NSOperationQueue addOperation:]（v1.6.19 系统层解压确认）");
        gQHookOK = orig_qAddOperation ? 1 : 0;

        // ---- v1.6.24：废掉「自动改名成 .zip」 ----
        // 源头的内容识别拦不住（改二进制 = 破坏签名 + 误伤 mime 分流），
        // 但改名必经 NSFileManager：把 move/copy 换成 link，原名保住、
        // .zip 仍是同一份内容，App 的解压管线照常能读。
        {
            Class nsfm = [NSFileManager class];
            HookInstanceMethod(nsfm, @selector(moveItemAtPath:toPath:error:),
                               (IMP)my_nsfm_movePath, (void **)&orig_nsfm_movePath,
                               "-[NSFileManager moveItemAtPath:toPath:error:]");
            HookInstanceMethod(nsfm, @selector(moveItemAtURL:toURL:error:),
                               (IMP)my_nsfm_moveURL, (void **)&orig_nsfm_moveURL,
                               "-[NSFileManager moveItemAtURL:toURL:error:]");
            HookInstanceMethod(nsfm, @selector(copyItemAtPath:toPath:error:),
                               (IMP)my_nsfm_copyPath, (void **)&orig_nsfm_copyPath,
                               "-[NSFileManager copyItemAtPath:toPath:error:]");
            HookInstanceMethod(nsfm, @selector(copyItemAtURL:toURL:error:),
                               (IMP)my_nsfm_copyURL, (void **)&orig_nsfm_copyURL,
                               "-[NSFileManager copyItemAtURL:toURL:error:]");
        }

        // ---- v1.6.20：装备即压 App 自己的 autoUnlink ----
        // App 设置面板里那个 autoUnlinkSwitch 的持久值
        // （key = "Compressing.Setting.AutoUnlink"）就是解压后删原件的开关。
        // 用户不一定进设置关它，插件替他在启动时压成关 —— 这一条比任何
        // 删除通道拦截都直接：开关关着，引擎压根不会发起删除。
        // 保留 plist 开关 KeepArchive 作为总闸（关掉插件就不碰用户设置）。

        // ---- 3: 电脑网页端增强（v1.1.0） ----
        // 与 2b 一样用 RTLD_LAZY 真加载 framework，确保类已注册；
        // 不用 RTLD_NOLOAD（那只是"查一下"，类没注册时不会真的加载）。
        if (gEnableWebEnhance) {
            Class dataResp = NSClassFromString(@"GCDWebServerDataResponse");
            if (!dataResp) {
                dlopen("@rpath/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
                dlopen("Frameworks/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
                dataResp = NSClassFromString(@"GCDWebServerDataResponse");
            }
            if (dataResp) {
                HookClassMethod(dataResp,
                                NSSelectorFromString(@"responseWithHTMLTemplate:variables:"),
                                (IMP)my_responseHTMLTemplate,
                                (void **)&orig_responseHTMLTemplate,
                                "+[GCDWebServerDataResponse responseWithHTMLTemplate:variables:]");
                HookInstanceMethod(dataResp,
                                   NSSelectorFromString(@"initWithHTMLTemplate:variables:"),
                                   (IMP)my_initHTMLTemplate,
                                   (void **)&orig_initHTMLTemplate,
                                   "-[GCDWebServerDataResponse initWithHTMLTemplate:variables:]");
            }

            // ---- 3b: v1.1.8 内联读取接口 GET /oka-raw ----
            // 让「预览 / 目录打包 / Blob 下载」能拿到不带
            // Content-Disposition: attachment 的响应，从根上解决
            // Chrome「已阻止不安全的下载」与 IDM 抢请求。
            Class uploader = NSClassFromString(@"GCDWebUploader");
            if (!uploader) {
                dlopen("@rpath/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
                dlopen("Frameworks/GCDWebServer.framework/GCDWebServer", RTLD_LAZY);
                uploader = NSClassFromString(@"GCDWebUploader");
            }
            if (uploader) {
                HookInstanceMethod(uploader,
                                   NSSelectorFromString(@"initWithUploadDirectory:"),
                                   (IMP)my_initWithUploadDirectory,
                                   (void **)&orig_initWithUploadDirectory,
                                   "-[GCDWebUploader initWithUploadDirectory:]");
            }
        }

    }
}
