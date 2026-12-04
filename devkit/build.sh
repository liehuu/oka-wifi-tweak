#!/bin/sh
# 零 Theos 构建：xcrun clang 编 dylib → codesign 自签 → mkdeb.sh 拼 deb
#
# 为什么不用 Theos：
#   实测 Setup Theos（clone 主仓库 + 全部 submodule + 下载 SDK）要 680s，
#   而本工程没有任何 %hook / Logos 语法，全是运行时 hook（objc runtime），
#   不需要 logos.pl 预处理，不需要 theos 的 makefile 体系 ——
#   整套 Theos 只为跑一次 dpkg-deb 不值得。零 Theos 全流程约 20 秒。
#
# 用法：sh devkit/build.sh <arm64|arm64e> <arch-name> <version>
#   例：sh devkit/build.sh arm64e iphoneos-arm64e 1.0.0
set -eu

CPU="${1:?用法: build.sh <arm64|arm64e> <arch-name> <version>}"
ARCH_NAME="${2:?}"
VER="${3:?}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/.build"
NAME="OkaWiFi"
mkdir -p "$BUILD"

# 部署目标：arm64e 从 14.0 起，arm64 从 13.0 起。
# 用户是 iOS 17 arm64e 设备；保持较低部署目标不影响高版本运行，
# 反而让同一个产物覆盖更多机型。
case "$CPU" in
  arm64)  TRIPLE="arm64-apple-ios13.0"  ;;
  arm64e) TRIPLE="arm64e-apple-ios14.0" ;;
  *) echo "未知架构: $CPU"; exit 1 ;;
esac

SDK="$(xcrun --sdk iphoneos --show-sdk-path)"
echo "SDK   : $SDK"
echo "TRIPLE: $TRIPLE"

# ---------- 1) 编译 ----------
# -undefined dynamic_lookup：MSHookFunction / _swift_unknownObjectWeakLoadStrong
#   这些符号在本 dylib 里是未定义的，运行时由宿主进程（Blinker）解析。
#   不加这个会报 "undefined symbols for architecture"。
#
# ★ Tweak.xm 是 Objective-C++（.xm 后缀），但本文件没有任何 C++ 代码，
#   用 clang -x objective-c 强制按 ObjC 编译即可，省掉 -lstdc++ 与
#   C++ 运行时的依赖。
#
# ★ install_name 用 @loader_path/.jbroot/...：
#   RootHide / rootless 下 dylib 装在 jbroot 里，这个写法两个 scheme 都适用。
#
# ★★ -I devkit/include 是必需的：
#   Tweak.xm 里 #import <substrate.h>，而这个头原本由 Theos 的
#   $THEOS/vendor/include/substrate.h 提供。零 Theos 构建时该路径不存在，
#   编译直接 fatal error: 'substrate.h' file not found。
#   仓库自带 devkit/include/substrate.h（只声明 MSHookFunction），用 -I 顶上去。
INC="$ROOT/devkit/include"
[ -f "$INC/substrate.h" ] || {
  echo "✗ 缺 $INC/substrate.h —— 零 Theos 构建没有 Theos 的 vendor/include，必须自带"
  exit 1
}

# ---------- 0) 网页增强资源内联 ----------
# v1.1.0：不改 App 包内 GCDWebUploader.bundle（会破坏签名），把 web/ 下的
#   JS/CSS 编成 dylib 里的 C 字符串常量，运行时由 Tweak.xm 追加到 epilogue。
# 生成脚本自带往返解码自检；这里再补一条"文件真的落盘且非空"的硬判据。
python3 "$ROOT/devkit/gen-webassets.py" "$ROOT/web" "$BUILD/OkaWebAssets.h" \
  || { echo "✗ 前端资源内联失败，中止"; exit 1; }
[ -s "$BUILD/OkaWebAssets.h" ] \
  || { echo "✗ OkaWebAssets.h 未生成或为空，中止"; exit 1; }

# ★ 抑制项与 legacy/Makefile 保持一致。
#   重写 build.sh 时漏掉 -Wno-incompatible-pointer-types 与
#   -Wno-objc-method-access，是这次 CI 编译失败的直接怀疑对象：
#     · (void **)&orig_xxx 这类「对函数指针取二级指针」
#     · 向 UIViewController* 发 respondsToSelector: 时用变量 SEL
#   代码侧已尽量从根源改（HookInstanceMethod 的 outOrig 改成 void **），
#   但运行时 hook 代码天然绕不开强转，抑制项保留。
# ★ v1.6.10：-I "$ROOT/devkit" 已随桌面动态图标功能移除而删除 ——
#   Tweak.xm 不再 import 任何 devkit/ 下的头（iconinject-core.h /
#   oka-icon-common.h 与 helper 一并删除，只留 devkit/include/substrate.h）。
xcrun clang -target "$TRIPLE" -isysroot "$SDK" \
  -I "$INC" -I "$BUILD" \
  -x objective-c \
  -dynamiclib -fobjc-arc -fobjc-exceptions -Os -Wall \
  -Wno-unused-parameter -Wno-unused-function -Wno-deprecated-declarations \
  -Wno-nullability-completeness -Wno-unguarded-availability-new \
  -Wno-incompatible-pointer-types -Wno-objc-method-access \
  -Wno-arc-performSelector-leaks -Wno-format \
  -undefined dynamic_lookup \
  -framework Foundation -framework UIKit \
  -framework AVFoundation -framework SystemConfiguration \
  -framework CoreFoundation \
  "$ROOT/Tweak.xm" \
  -o "$BUILD/$NAME.dylib" \
  -Xlinker -install_name -Xlinker \
    "@loader_path/.jbroot/Library/MobileSubstrate/DynamicLibraries/$NAME.dylib"

# ---------- 2) 签名 ----------
# ellekit / RootHide 会跳过没有 LC_CODE_SIGNATURE 的 dylib，
# 表现是「装了完全没反应」，且系统不报任何错。
codesign --force --sign - "$BUILD/$NAME.dylib"

# ---------- 2b) v1.6.10 桌面动态图标：移除 + 防回流闸门 ----------
# 用户 2026-11-28 反馈「没生效」：注入链路（iconinject helper +
#   CFBundleAlternateIcons + Info.plist 写键）与切换链路
#   （setAlternateIconName:）整体删除，helper 与共用头文件一并移除。
# 以下判据防回流，分三层：
#   ① 源码层（剥注释）：devkit/check-no-icon-gate.py 盯 Tweak.xm，
#      12 个被删标识符（函数/常量/selector/头文件/偏好键）出现任一即失败；
#   ② 反证：devkit/selftest-noicongate.py 跑 1 良性 + 7 破坏 + 还原，
#      证明闸门不是摆设（良性 PASS / 破坏逐个 FAIL / 还原 PASS）；
#   ③ 产物层：dylib 二进制 grep -a 同词表 —— selector 走
#      __objc_methname 会进 __cstring，注释不进，产物层无需剥注释。
# 为什么必须有这层：回归的症状（装了没反应、桌面无提示）在真机上
#   零报错，人只有重装一次才发现，成本由用户承担。
python3 "$ROOT/devkit/check-no-icon-gate.py" "$ROOT/Tweak.xm" \
  || { echo "✗ 桌面动态图标标识符回流（v1.6.10 已移除）"; exit 1; }

python3 "$ROOT/devkit/selftest-noicongate.py" "$ROOT/Tweak.xm" \
  || { echo "✗ 图标防回流反证未过（良性/还原未过，或有破坏样本漏拦）"; exit 1; }
echo "✓ v1.6.10 源码闸门 + 7/7 破坏反证通过"

for sym in "setAlternateIconName:completionHandler:" \
           "OkaIconGreen" "OkaIconInjected" "CFBundleAlternateIcons" \
           "oka-iconinject"; do
  if grep -aq "$sym" "$BUILD/$NAME.dylib"; then
    echo "✗ dylib 仍含 ${sym}：桌面动态图标（红染绿）v1.6.10 已移除，不该再出现"
    exit 1
  fi
done
echo "✓ dylib 无桌面动态图标残留（负向指纹 5 项）"

# ---------- 3) 架构硬闸门 ----------
echo "--- dylib ---"
# ★ 这两条**只**是诊断输出，不是判据，必须容错：
#   set -e 下，命令不存在（例如 Windows Git Bash 没有 file）会让整个
#   构建在这一行直接退出，而它本来根本不该有否决权。
#   真判据在下面的 verify-deb.py --check-macho。
command -v file >/dev/null 2>&1 && file "$BUILD/$NAME.dylib" || true
xcrun lipo -info "$BUILD/$NAME.dylib" 2>/dev/null || true

# ★★ 不能用 `lipo -info | grep -q "$CPU"`：
#   arm64e 的 lipo 输出是 "Non-fat file: x is architecture: arm64e"，
#   字符串里**包含** "arm64" 子串 → grep -q arm64 直接通过。
#   于是「arm64e 变体被误编成 arm64」这个最致命的错误查不出来
#   （症状：roothide 包装上去了，dylib 却因 cpusubtype 不匹配不被加载，
#    且系统不报任何错）。
#
# 优先用 lipo -archs：它只输出架构名，无需解析句子。
# 老版本 cctools 没有 -archs，退化为解析 lipo -info（取最后一个词）。
# ★ 两个变量都要在 if 之前初始化：set -u 下引用未定义变量会直接退出，
#   而这条路径只在旧工具链上才走到，平时测不出来。
#
# ★★ lipo 的输出只用来**记录**，不再作为判据。
#   真正的判据交给 devkit/verify-deb.py 里的 read_macho()：
#   直接读 Mach-O 头的 cputype/cpusubtype 做整数比较。
#   原因有两个：
#     1) lipo -info 输出是句子，`grep -q arm64` 对 arm64e 必然假通过
#        （"arm64e" 包含 "arm64"）—— 这个假闸门本工程已经栽过一次；
#     2) lipo 只在 macOS 有，本地无法复现，判据等于只在 CI 生效。
#   多个架构时 lipo -archs 可能输出 "arm64 arm64e" 也可能 "arm64,arm64e"，
#   tr ' ' '\n' 对付不了逗号，所以连这个解析都不该依赖。
ARCH_LIST=""
if ARCH_LIST="$(xcrun lipo -archs "$BUILD/$NAME.dylib" 2>/dev/null)" && [ -n "$ARCH_LIST" ]; then
  :
else
  ARCH_LIST="$(xcrun lipo -info "$BUILD/$NAME.dylib" | sed 's/.*: *//' || echo '?')"
fi
echo "lipo 报告: [$ARCH_LIST]（仅供参考，判据见下方 verify-deb.py）"

# 权威判据：读 Mach-O 头，cpusubtype 整值相等（arm64=0 / arm64e=2，
# 且 arm64e 的真实值带 capability 高位 0x80000002，查低 24 位）。
# 这一段与 CI 的 Verify deb 步骤用的是**同一份代码**，不会出现
# 「本地过了 CI 挂」或「CI 过了真机不加载」。
python3 "$ROOT/devkit/verify-deb.py" --check-macho "$BUILD/$NAME.dylib" --expect-cpu "$CPU" \
  || { echo "✗ dylib 架构/签名不合预期，中止"; exit 1; }

# 额外核验 cpusubtype：arm64e 的 Mach-O cpusubtype 实测为 0x80000002
# （高字节是 capability 位），otool 只显示 2。仅作记录，不做硬判据 ——
# 不同 Xcode 版本写法有差异，硬判会误伤。
xcrun otool -arch "$CPU" -hv "$BUILD/$NAME.dylib" 2>/dev/null | sed -n '2,3p' || true

# ---------- 4) 功能指纹闸门 ----------
# 这些字符串任何一条丢了，产物表面看不出来，装到机器上就是功能缺失。
# ★ ObjC selector 不进 nm -u（走 _objc_msgSend + __objc_methname），只能 grep -a。
#
# 功能 1：快捷菜单
for sym in UIApplicationShortcutItem application:performActionForShortcutItem:completionHandler: \
           com.oka.wifi.start; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（长按菜单会失效）"; exit 1; }
done

# ---------- 4-0) v1.6.4 快捷菜单自清闸门 ----------
# 用户实测：插件卸载后长按 App 图标仍显示「开启WiFi传输」且点击无效果。
# 根因：动态快捷项由系统按 bundle id 持久化在 App 数据容器，App 不写回就不消失；
#   而 v1.6.3 及以前是 `if (!gEnableShortcut) return r;` —— 一个字节都不写，
#   「关开关再卸载」这条路根本不存在，用户只能删 App 重装。
# v1.6.4 把清除分支改成主动摘除自己那条（保留他人项），并把注册段的
#   didFinishLaunching hook 改成无条件挂载（gate 住它，关开关后清除分支不可达）。
# 判据抽成独立脚本 devkit/check-shortcut-clear.py（不写 heredoc，理由同 4a-5）；
# 反证见 devkit/selftest-shortcut-gate.py：7 个破坏注入 + 1 个良性样本。
if ! python3 "$ROOT/devkit/check-shortcut-clear.py" "$ROOT/Tweak.xm"; then
  echo "✗ 快捷菜单自清闸门未通过（关开关后长按菜单项不会消失 / 会误删他人快捷项）"
  exit 1
fi
echo "✓ v1.6.4 快捷菜单：关开关主动摘除自己那条 / 保留他人项 / hook 无条件挂载"

# ---------- 4-0e) v1.6.16 用户增强闸门（不抢音频 + 解压先问/留原件） ----------
# 用户两条原话需求：「不想一进它其他 app 播放的音频就停止」「点压缩包给个
#   是否解压的提示，解压了也不要删除我的原文件」。两条的失效形态全是静默的
#   （钩子没挂上 / keep-set 没放路径 / 删除少拦一条通道），判据必须成对：
#   源码结构 + 破坏反证。反证套件 selftest-v1616.py：16 个破坏样本逐个断言
#   **目标判据键**变红（不只要求"返回 1"——那样放过误伤与假绿）。
if ! python3 "$ROOT/devkit/check-v1616-audio.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.16 音频闸门未通过（进 App 仍会抢音频 / 开关是装饰 / 注册被 gate）"
  exit 1
fi
if ! python3 "$ROOT/devkit/check-v1616-archive.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.16 解压闸门未通过（照旧直解压直删 / 弹窗是摆设 / keep-set 漏路径）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-v1616.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.16 反证未过（良性误报 / 破坏样本没让对应判据变红 / 磁盘文件被改动）"
  exit 1
fi
echo "✓ v1.6.16 用户增强：音频四钩+假装成功+Ambient降级+双开关；解压五入口（含点文件总入口 handleArchiveAction:）+确认弹窗+prominentFile 快照+keep-set三通道+显式删除撤销（16 破坏反证通过）"

# dylib 侧指纹：新功能的 selector / 类名必须进产物。
# ObjC selector 走 __objc_methname → __cstring，grep -a 可查。
# v1.6.22：「保留原文件」撤除，删除通道 selector（removeItemAtPath:error:）
# 不再进产物 —— 从指纹里去掉，否则闸门会判"功能静默失效"。
for sym in "AVAudioSession" "handleArchiveAction:" "handleExtractHereAction:" \
           "handleExtractionAction:toDir:" "fileExtractToAction:" \
           "beginToShowMoreViewOptionsAction"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（解压确认入口会静默失效）"; exit 1; }
done
echo "✓ v1.6.22 dylib 指纹：音频类名 / 解压五入口 action / 更多菜单快照（删除通道指纹已撤）"

# ---------- 4-0f) v1.6.18 引擎层收口闸门（v1.6.17 装机复测取证后新增） ----------
# 用户实测 v1.6.17：点 ipa/zip 不弹窗、解压后原文件照删，/oka-xfer 自证
#   extPrompt/extNoPath/keepHits 全 0 —— v1.6.16/v1.6.17 的五条 UI 钩
#   一次都没触发。取证结论（不是猜测，从 Mach-O selref 引用图得来）：
#   ① 点选不走 FilesBrowserController（它没有任何 didSelect 方法），
#      走 Blinker 分类提供的 FilesGridViewController
#      collectionView:didSelectItemAtIndexPath:；
#   ② 删除根因在 BNArchive 解压引擎实例 ivar unlinkOnSuccess（Swift
#      NSUserDefaults 扩展，ObjC 无 setter），不是插件拦 NSFileManager
#      能堵住的调用 —— 在解压成功那一刻发生，根本不过插件设想的路径。
# v1.6.18 三层收口：
#   · 引擎 start/main 钩**只置开关不拦流程**（拦住会让 NSOperation 永停
#     ready、队列挂死，症状比原文件被删更糟）；
#   · 网格点选钩按 cell.fileName 扩展名判定压缩包才弹窗，非压缩包/拿不到
#     名字原样放行 —— 点图片视频绝不能被打扰；
#   · 守删启发式 OkaGuardShouldBlock（确认解压后 180s 内 + 压缩包扩展名
#     + 非用户显式删除 bypass 30s 有效）兜住 keep-set 拿不到路径的删除通道。
# 判据 X10-X17 见 check-v1618-engine.py；反证 selftest-v1618.py：15 个破坏
#   样本逐个断言**目标判据键**变红 + 4 个良性不误报 + 还原复跑字节不变。
if ! python3 "$ROOT/devkit/check-v1618-engine.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.18 引擎收口闸门未通过（点压缩包无提示 / 解压后原文件照删）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-v1618.py"; then
  echo "✗ v1.6.18 反证未过（良性误报 / 破坏样本没让对应判据变红 / 磁盘文件被改动）"
  exit 1
fi
echo "✓ v1.6.18 引擎层收口：start/main 强制 unlinkOnSuccess=NO / 网格点选按扩展名弹窗 / 守删启发式+bypass（15 破坏反证通过）"

# dylib 侧指纹：收口赖以生效的 mangled 类名 / 点选 selector。
#   ObjC selector 走 __objc_methname；mangled 类名字面量走 __cstring。
# v1.6.22：unlinkOnSuccess 已随「保留原文件」撤除（不再写那个 ivar），
#   从正向指纹去掉 —— 留着会让闸门判"功能静默失效"。
for sym in "_TtC9BNArchive26MZAsyncExtractionOperation" \
           "_TtC7Blinker23FilesGridViewController" \
           "collectionView:didSelectItemAtIndexPath:"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（解压引擎/网格点选会静默失效）"; exit 1; }
done
echo "✓ v1.6.22 dylib 指纹：提取操作类 / 网格点选类 + didSelect selector"

# ---------- 4-0g) v1.6.19 系统层解压确认闸门（v1.6.18 装机复测取证后新增） ----------
# v1.6.18 装机后 /oka-xfer 实锤 ver=v1.6.18（新版已装）、engStart=2 /
#   engMain=2（BNArchive 解压 operation 确实跑了），而 engGrid=0、
#   extPrompt=0、extOK=0、keepHits=0、guardHits=0 —— 三轮真机复测同一
#   形态：所有 _TtC7Blinker* 主程序类上的钩一次都没触发，AVAudioSession
#   （系统类）与 BNArchive（独立框架）上的钩却都活着。设备上的 Blinker
#   主程序 build 与分析样本不同，按 mangled 类名挂的钩全挂空。
# v1.6.19 改挂系统 Foundation 类 -[NSOperationQueue addOperation:]：类名
#   恒定，且 operation 尚未入队时不调 orig = 真正「什么都不做」，不会像
#   拦 start/main 那样让 NSOperationQueue 挂死。Blinker 类钩全部保留
#   （无害，且提供类名命中自证），但不再是弹窗的必经路径。
# 判据 S1-S12 见 check-v1619-system.py（12 条全落在函数体/注册形态/
#   /oka-xfer 值映射上）；反证 selftest-v1619.py：32 个破坏样本逐个断言
#   **目标判据键**变红 + 12 条判据全覆盖 + 5 个良性不误报 + 还原字节不变。
if ! python3 "$ROOT/devkit/check-v1619-system.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.19 系统层收口闸门未通过（点压缩包无提示 / 取消后照样解压 / 原文件照删）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-v1619.py"; then
  echo "✗ v1.6.19 反证未过（良性误报 / 破坏样本没让对应判据变红 / 判据无覆盖 / 磁盘文件被改动）"
  exit 1
fi
echo "✓ v1.6.19 系统层收口：NSOperationQueue addOperation: 挂系统类 / 取消不入队 / 确认批量入队 / unlink 无条件置 NO（32 破坏反证通过）"

# dylib 侧指纹：系统层收口赖以生效的 selector / 系统类名 / 新自证字段 key。
#   ObjC selector 走 __objc_methname；hook 描述串与 @"qHook" 等 ObjC key
#   走 __cstring，grep -a 可查（中文文案是 UTF-16LE，别拿中文当指纹 ——
#   v1.6.12 首轮 CI 就栽在 UTF-8 grep 中文）。四项全为 v1.6.19 独有，
#   少任何一个 = 这版系统层代码没真正编进产物。
for sym in "addOperation:" "NSOperationQueue" "qHook" "startUnconfirmed"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（v1.6.19 系统层收口会静默失效）"; exit 1; }
done
echo "✓ v1.6.19 dylib 指纹齐全（addOperation: selector / NSOperationQueue / qHook / startUnconfirmed）"

# ---------- 4-0h) v1.6.20 音频放行 + 原文件保住 + zip 弹窗闸门 ----------
# v1.6.19 装机后的两组决定性数据：
#   ① 弹窗成功（qHook=1 / qSeen=70 / qExtract=3 / qPrompt=1 / qOK=1），但 ipa
#      解压完原文件**还是被删**，且 keepLive=0 / keepHits=0 / guardHits=0 ——
#      原文件路径从没进 keep-set，而 keepHits/guardHits 只在"拦下时"自增，
#      0 不代表"通道没被调用"。
#   ② 别人的音乐不被打断了（达成），但**在 App 里放音乐也没声** —— 根因是
#      setActive:YES 直接 return YES 假装成功，session 从没真正激活。
#      用"关掉功能"实现"不打断"，属于过度拦截。
#   ③ zip 不弹窗而 ipa 弹：同批宽限判据只看时间不看文件，点完一次解压后
#      120s 内点任何第二个压缩包都被当成同批直接放行。
# 本版四处修正：真激活 + 类别 Ambient；压 App 自己的 autoUnlink 开关；
#   守删窗口独立成 gOkaDeletionGuardUntil 并在解压启动时续期；
#   删除通道补 removefile/removefileat + 全通道 delCalls 计数。
# 判据见 check-v1616-audio.py（A2/A3 已按新语义重写）、check-v1618-engine.py
#   （X15 守删窗口改判独立时刻）、check-v1619-system.py（S1/S11/S12 仍守系统层）。
if ! python3 "$ROOT/devkit/check-v1616-audio.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.20 音频闸门未通过（宿主里没声音 / 仍会打断别人 / 漏挂 withOptions 路）"
  exit 1
fi
if ! python3 "$ROOT/devkit/check-v1618-engine.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.20 引擎/守删闸门未通过（守删窗口仍与同批宽限混用 / 引擎钩缺失）"
  exit 1
fi
if ! python3 "$ROOT/devkit/check-v1619-system.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.20 系统层闸门未通过（队列钩 / 13 字段值映射 / ARC 合规）"
  exit 1
fi
echo "✓ v1.6.20 收口：音频真激活+Ambient / autoUnlink 压制 / 守删窗口独立 / 五删除通道+delCalls"

# dylib 侧指纹：本版赖以生效的字符串必须是 ASCII（中文在 Mach-O 里是
# UTF-16LE，UTF-8 grep 找不到 —— v1.6.12 首轮 CI 就栽在这）。
#   autoUnlink key / removefile 符号 / delCalls 字段 / withOptions selector
# v1.6.22：原「保留原文件」那套（autoUnlink key / removefile 族 / delCalls）
# 已按用户要求撤除，指纹只留还在用的音频第四入口。
grep -aq "setCategory:withOptions:error:" "$BUILD/$NAME.dylib" \
  || { echo "✗ dylib 缺 setCategory:withOptions:error:（音频降级漏一条路）"; exit 1; }
echo "✓ v1.6.22 dylib 指纹：setCategory:withOptions:error: 在（保留原文件指纹已撤）"

# ---------- 4-0i) v1.6.21 弹窗规律 + autoUnlink 自证闸门 ----------
# v1.6.20 装机数据：qExtract=11 / qPrompt=9 / qCancel=9 / qOK=0，
#   delCalls=146 / delHits=0 / autoUnlinkStomped=false。
# 三个结论：
#   ① 「不是每次都弹窗」= 同批丢弃判据只看全局时间戳：取消后 2 秒内
#      任何 operation 都直接 return（连 orig 都不调），用户换个文件再点
#      也被静默吞掉。v1.6.21 改为「时间窗内 **且同一文件**」+ 记 qBatchDrop。
#   ② autoUnlinkStomped 恒 false 是自证 bug：原代码只在 boolForKey 为真时
#      置 true，把「键本来就 NO」与「压根没压到」混成一个读数。改为走到即
#      true，另加 autoUnlinkWasOn 表示压制前是否真开着。
#   ③ 「ipa 变 zip」不是删除，是 App 复制到 kExtractionTempPath 改名 .zip
#      再解压（BNArchive 符号实证）。原 ipa 从未被删 —— 这解释了 delHits=0
#      却"文件不见了"的观感。
if ! python3 "$ROOT/devkit/check-v1619-system.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.21 系统层闸门未通过（同批判据只看时间 / autoUnlink 自证失真）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-v1619.py"; then
  echo "✗ v1.6.21 反证未过（破坏样本没让对应判据变红 / 判据无覆盖 / 磁盘被改动）"
  exit 1
fi
echo "✓ v1.6.21 收口：同批丢弃按文件区分 + qBatchDrop 可见 / autoUnlink 自证修正"

# dylib 侧指纹（全 ASCII，避开中文 UTF-16LE 坑）。
#   gQDeclinedPath / gQBatchDrop / gOkaAutoUnlinkWasOn 是 v1.6.21 独有，
#   且必须是**函数内引用**才会被编进去 —— 所以同时校验字段 key。
# v1.6.22：autoUnlinkWasOn 随「保留原文件」功能撤除；弹窗判据相关三个仍在。
for sym in "qBatchDrop" "gQDeclinedPath" "gQBatchDrop"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（同批丢弃判据会静默失效）"; exit 1; }
done
echo "✓ v1.6.22 dylib 指纹：qBatchDrop / gQDeclinedPath / gQBatchDrop 在"

# ---------- 4-0l) v1.6.28 通知浮层闸门 + 反证 ----------
# 用户反馈：「出一个错误就在顶部多一行，通知多了顶部堆成一大串、
#   把文件列表往下顶，还没有一键清除的入口。」
# 修法：通知从文档流（原页面 #alerts）改成 fixed 浮层 OkaToast，
#   顺带做到限量 3 条 / 同类去重合并（×N 计数）/ 自动消失（悬停暂停）/ 一键清除。
# 这四条每一条都曾在原实现里缺失，且都是「用户看得见但代码里不容易
# 发现被改坏」的性质 —— 所以逐条做判据并对每条配破坏样本。
if ! python3 "$ROOT/devkit/check-notify.py"; then
  echo "✗ v1.6.28 通知浮层闸门未通过（fixed/限量/去重/自动消失/清除/showResult 切换）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-notify.py"; then
  echo "✗ v1.6.28 通知浮层反证未过"
  exit 1
fi

# ---------- 4-0k) 声明顺序守卫（v1.6.24 首轮 CI 栽在这） ----------
# v1.6.24 首轮 CI 三 job 全红在 Build，根因是本机没有 clang 看不出的顺序错：
#   gEnableNoZipRename 声明写在文件第 3684 行，LoadPrefs（第 421 行）就在用它。
# 这是本工程第三次顺序错（前两次：orig_avSetCategory 前向声明、裸 id→void* cast）。
# 判据：每个函数/全局的首次**真使用**不得早于其定义；前向声明（以 ; 结尾、
# 无 {、带 static/extern）是合法提前声明，不算使用 —— 不排掉它就会每个前向
# 声明都误报，假 FAIL 比漏报更能把人带偏。
if ! python3 "$ROOT/devkit/check-order.py"; then
  echo "✗ 声明顺序守卫未过：有标识符在定义之前就被使用（C99 下是
       call to undeclared function / use of undeclared identifier）"
  exit 1
fi
echo "✓ 声明顺序守卫通过（无「使用早于定义」）"
# ---------- 4-0j) v1.6.22 撤除「保留原文件」后的闸门组合 ----------
# 用户确认：原版本来就不删原文件，v1.6.16 起的 keep-set / 守删启发式 /
#   unlinkOnSuccess 压制 / 六个删除通道拦截全是在解决不存在的问题，且给
#   App 带来误伤风险 —— 整套撤除（约 290 行）。
# 闸门同步：三个原闸门里守「保留原文件」的判据（X4/X5/X6/X7-KeepArchive/X8、
#   X12/X15/X16、S9）已删，对应破坏样本也删；保留「弹窗确认」的全部判据 ——
#   那是用户唯一还要的功能，不能跟着丢。
if ! python3 "$ROOT/devkit/check-v1616-archive.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.22 解压确认闸门未通过（五入口 / 挂类 / 弹窗 / prominentFile 快照 / ArchivePrompt 偏好）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-v1616.py"; then
  echo "✗ v1.6.22 解压反证未过"
  exit 1
fi
if ! python3 "$ROOT/devkit/check-v1618-engine.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.22 引擎/弹窗闸门未通过（三钩注册 / 网格点选扩展名判定 / ver 自证）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-v1618.py"; then
  echo "✗ v1.6.22 引擎反证未过"
  exit 1
fi
if ! python3 "$ROOT/devkit/check-v1619-system.py" "$ROOT/Tweak.xm"; then
  echo "✗ v1.6.22 系统层闸门未通过（addOperation: 注册 / 取消不入队 / 同批收拢 / 字段映射）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-v1619.py"; then
  echo "✗ v1.6.22 系统层反证未过"
  exit 1
fi
echo "✓ v1.6.22 收口：弹窗确认保留 / 保留原文件整套撤除"

# dylib 侧指纹：弹窗功能赖以生效的符号必须都在（反向守「别把弹窗也删了」）。
for sym in "addOperation:" "qHook" "qPrompt" "gQPendingOps" \
           "OkaQDecide" "OkaMaybeConfirmExtract" "OkaLooksLikeArchivePath"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（v1.6.22 弹窗功能缺失）"; exit 1; }
done
# 反向：已撤功能的符号**不得出现**（残留 = 死代码仍被链接）。
for sym in "OkaKeepHit" "OkaGuardShouldBlock" "OkaForceNoUnlink" \
           "OkaStompAutoUnlink" "Compressing.Setting.AutoUnlink"; do
  if grep -aq "$sym" "$BUILD/$NAME.dylib"; then
    echo "✗ dylib 里还有 ${sym}（v1.6.22 应已撤除，残留 = 死代码仍被链接）"
    exit 1
  fi
done
echo "✓ v1.6.22 dylib 指纹：弹窗七符号在 / 已撤五符号不在"

# ---------- 4-0b) v1.6.10 桌面动态图标防回流（防呆判据） ----------
# 正向闸门（check-icon-switch.py / selftest-icon-gate.py）随功能移除
#   一并删除；守住「不再回来」的负向判据在 2b) 段（源码 + 产物 + 反证）。
#   这里只加一条防呆：旧 helper / 共用头 / 旧闸门脚本不得再出现在
#   devkit/ —— 「文件悄悄回来但没人调用」同样是隐回归。
for gone in "iconinject.m" "iconinject-core.h" "selftest-iconinject.c" \
            "oka-icon-common.h" "check-icon-switch.py" "selftest-icon-gate.py"; do
  if [ -e "$ROOT/devkit/$gone" ] || [ -e "$ROOT/devkit/include/$gone" ]; then
    echo "✗ ${gone} 又出现了：动态图标（红染绿）v1.6.10 已移除，别把旧链路搬回来"
    exit 1
  fi
done
echo "✓ v1.6.10 移除干净：helper / 共用头 / 旧闸门脚本均不存在"

# dylib 侧指纹（顺手保留的功能标识；图标链路指纹已移到 2b) 负向段）
#   v1.6.10：setAlternateIconName:completionHandler: / OkaIconGreen /
#   OkaIconInjected / iTunesMetadata / mobileprovision 五个串全部随
#   桌面动态图标与装态判定移除 —— 它们在 dylib 里出现=旧链路回流。
for sym in "applicationDidBecomeActive:" \
           "endEditing" "resignFirstResponder"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（becomeActive 自愈或面板收键盘会失效）"; exit 1; }
done
echo "✓ dylib 指纹齐全（becomeActive / endEditing / resignFirstResponder）"

# ---------- 4-0c) v1.6.7 服务假死自愈闸门（源码判据） ----------
# 用户实测：开着 WiFi 传输过一会儿网页打不开，App 没被杀、连接状态从
#   「已连接」变「等待中」；关开开关即恢复 = 服务端假死而 isRunning 恒 YES。
# 判据盯四件事：探活走本地回环（不读 isRunning）/ 自愈重放原 hook
#   （不另起私路只改状态位）/ 防抖与三个触发面齐备 / 实例与 options 落袋。
# 反证见 selftest-service-heal.py：10 个破坏样本 + 1 个良性样本。
if ! python3 "$ROOT/devkit/check-service-heal.py" "$ROOT/Tweak.xm"; then
  echo "✗ 服务自愈闸门未通过（假死后网页打不开，用户只能手动关开）"
  exit 1
fi
echo "✓ v1.6.7 服务自愈：回环探活/原路重放/防抖与三触发面/实例落袋齐备"

# dylib 侧指纹：回环探活与自愈重放的标识。CFSocketConnectToAddress 是
# CoreFoundation 的未定义符号（nm -u 可见，编进产物就有；假死探活删掉
# 整段时它一起消失）。startWithOptions:error: 走 __objc_methname。
for sym in CFSocketConnectToAddress startWithOptions:error:; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（服务自愈会静默失效）"; exit 1; }
done
echo "✓ v1.6.7 dylib 自愈链路指纹齐全（回环连接/重放 selector）"

# ---------- 4-0c2) v1.6.11/1.6.12 导航栏 WiFi 传输开关闸门 ----------
# 用户需求（配截图）：文件列表页导航栏、汉堡按钮右边的空白区放一个 WiFi
#   传输开关，实时反映「未开启 / 待连接 / 已连接 / 已停止」，点一下能开能关。
# 这个控件的失效形态全是**静默**的：挂错类 → 界面上什么都没有；不判导航栈
#   → item 成孤儿；绕过 outlet 守卫 → 撞 App 里七个 brk #1 硬崩（不是异常，
#   @try 兜不住）；文案不等长 → 导航栏左右抖；只挂 viewDidLoad → 进出一次
#   选择模式开关永久消失。真机上这些都是「用户说没加」或「崩了」，零日志。
# 判据抽成独立脚本（不写 heredoc，理由同 4a-5）；反证见 selftest-navswitch.py：
#   34 个破坏样本，每条都必须让**对应判据键精确变红**（只要求"返回 1"会
#   放过「A 判据误拦了 B 的样本、B 其实没被验证」这种假绿）。
# ★ v1.6.12 修正：v1.6.11 的「导航栈守卫」判据本身是错的 —— 它要求
#   `if (!vc.navigationController) return;`，而子控制器沿 parent 链也能拿到
#   非 nil 的 navigationController，于是 item 被装进**永不渲染**的
#   navigationItem：不显示、不崩溃、不留日志。判据已改为比 topViewController，
#   并要求有「非 item 的回退挂法」+ 可查询的自证接口。
if ! python3 "$ROOT/devkit/check-navswitch.py" "$ROOT/Tweak.xm"; then
  echo "✗ 导航栏 WiFi 传输开关闸门未通过（开关不出现 / 会硬崩 / 状态是假的）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-navswitch.py" "$ROOT/Tweak.xm"; then
  echo "✗ 导航栏开关反证未过（良性未过，或有破坏样本没被对应判据拦住）"
  exit 1
fi
echo "✓ v1.6.15 导航栏开关：17 条判据 + 34/34 破坏反证通过"

# dylib 侧指纹：开关挂载用的 mangled 类名与状态文案。
#   mangled 类名必须进产物 —— 用 Blinker.FilesBrowserController 查类会
#   拿不到类，hook 静默不生效；而它在 Swift 侧编成 __cstring 里的
#   _TtC7Blinker22FilesBrowserController 字面量，源码写对了产物就一定有。
#
# ★ 中文文案**不能**用 `grep -a 未开启` 判：ObjC 的 @"..." 字符串常量在
#   Mach-O 里编成 **UTF-16LE**（每个 ASCII 也带 0x00 高位），用 UTF-8 字节
#   序列去搜索必然找不到 —— 这正是首轮 CI 的假失败（编译明明过了，却报
#   「dylib 缺 未开启」）。而 macOS 自带 BSD grep 又没有 -P，不能按字节匹配。
#   所以判据外置成 check-dylib-fingerprint.py（同 4a-5 纪律：不写内联 heredoc），
#   它按 UTF-16LE / UTF-8 两种编码在二进制里找，并额外要求 okaApplyState
#   这个 selector 存在（否则文案只是死字符串，没人渲染）。
python3 "$ROOT/devkit/check-dylib-fingerprint.py" "$BUILD/$NAME.dylib" \
  || { echo "✗ dylib 缺导航栏开关指纹（开关会不出现 / 状态显示错 / 挂错类）"; exit 1; }

# ---------- 4-0c3) 版本号一致性（v1.6.12） ----------
# 设置面板「插件版本」行显示的是 OKA_BUILD_TAG，README 排错表也让人按它
# 核对「装的到底是哪一版」。这两处只要和 $VERSION 对不上，用户就会被骗：
# 功能是新的、版本号是旧的 —— 比完全不显示更像"没更新"。
# v1.6.12 首轮就是漏改这一行（产物里仍是 v1.6.11），死代码里没任何判据查它。
#
# 双端都查：源码里的 #define 与产物里的实际字符串。只查源码挡不住
# 「宏没被用到 / 被别的值覆盖」；只查产物说不清是哪一行写错了。
# 判据键 buildTagMatch（Tweak.xm 的注释里按这个名字引用）。
_tag=$(sed -n 's/^#define OKA_BUILD_TAG @"\(.*\)"$/\1/p' "$ROOT/Tweak.xm" | head -1)
if [ -z "$_tag" ]; then
  echo "✗ [buildTagMatch] Tweak.xm 里找不到 #define OKA_BUILD_TAG @\"...\""
  exit 1
fi
if [ "$_tag" != "v$VERSION" ]; then
  echo "✗ [buildTagMatch] 版本号不一致：Tweak.xm 的 OKA_BUILD_TAG=${_tag}，但本次构建 VERSION=${VERSION}"
  echo "  设置面板会显示 ${_tag}，用户按它核对版本会被误导"
  exit 1
fi
grep -aqF "$_tag" "$BUILD/$NAME.dylib" \
  || { echo "✗ [buildTagMatch] dylib 里没有版本串 ${_tag}（宏没被编进去）"; exit 1; }
echo "✓ [buildTagMatch] 版本号一致：源码 OKA_BUILD_TAG=${_tag} == VERSION=v${VERSION}，且已编入产物"

# ---------- 4-0d) v1.6.10 postinst 注入残留清理 ----------
# 桌面动态图标（红染绿）v1.6.10 移除后，**旧版本可能已经注入过**宿主
#   .app（CFBundleAlternateIcons 声明 + OkaIconGreen PNG + OkaIconInjected
#   标记键）。不做清理 = 用户桌面上留着一套没人切换的僵尸声明，且
#   「功能已删但文件还在」比没装过更难看。新版 postinst 必须幂等清理
#   三件套；判据是成对存在性：标记键 / 声明键 / PNG 名。
if ! grep -qF 'OkaIconInjected' "$ROOT/devkit/mkdeb.sh" \
   || ! grep -qF 'CFBundleAlternateIcons' "$ROOT/devkit/mkdeb.sh" \
   || ! grep -qF 'OkaIconGreen' "$ROOT/devkit/mkdeb.sh"; then
  echo "✗ mkdeb.sh 的 postinst 缺注入残留清理（旧版注入的声明/PNG 会留在宿主里）"
  exit 1
fi
echo "✓ v1.6.10 postinst 幂等清理旧版注入残留（标记键 / 声明键 / PNG）"

# 功能 2a：蜂窝解禁
for sym in SCNetworkReachabilityGetFlags reachabilityChangedWithNote: \
           changeWifiTransferStateAction: setHidden:; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（蜂窝解禁会失效）"; exit 1; }
done

# 功能 2b：IP 修正
for sym in _GCDWebServerGetPrimaryIPAddress getifaddrs inet_ntop bridge pdp_ip; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（热点地址修正会失效）"; exit 1; }
done

# 后台保活：v1.6.0 起必须是**负向**闸门（曾经是正向，要求必须存在 AVAudioPlayer）。
#
# 为什么反过来：
#   v1.4.1 曾用「后台循环播 0 音量 mp3」把进程钉在活跃态。v1.4.2 决定撤掉它
#   （Immortalizer 已解决进程常驻，保活只剩副作用），但只删了开关变量，
#   函数体与两处调用点残留，StopBackgroundKeepAlive 更是零调用点 ——
#   只要走桌面快捷方式开启就永远关不掉，会抢占音频会话、持续解码耗电。
#   发布说明写了"已撤掉"，代码里没撤，属于我自己的缺陷。
#
#   所以闸门必须反过来守：那段死代码的**专属指纹**一旦重新出现在 dylib 里，
#   就说明它又回来了。这条比正向闸门更有价值 —— 它守的是"不要"而不是"要有"。
#
# ★ v1.6.16 口径调整（不是放宽，是改精确）：
#   用户新需求「进 App 不抢音频」的实现方式恰恰是 hook AVAudioSession
#   （setActive:YES 一律拦 / setCategory: 降级 Ambient）—— 类名字符串
#   **必须**能进产物。原来把 AVAudioSession 也禁掉，等于新功能和旧闸门
#   二选一，那条禁令的立论（"出现 AVAudio* = 保活回来"）已经失效。
#   改成正守保活那套用法的四个专属指纹：
#     · AVAudioPlayer       —— 保活当年用来播 0 音量 mp3 的播放器；
#                              "拦音频"这个功能不需要播放器。
#     · setNumberOfLoops:   —— 保活靠 -1 无限循环钉住进程；拦音频不碰循环。
#     · setVolume:          —— 保活设 0 音量的调用；拦音频不碰音量。
#     · Happy Dreams.mp3    —— 保活当年播的 App 内置素材名；拦音频不播任何素材。
#   这四条与「hook 会话策略」互不相交：谁把本段删了、换回静音循环播放，
#   四条必现，闸门照样红。删成空列表才是把守卫变摆设 —— 不做。
# 判据外置成 devkit/check-keepalive.py（同 4a-5 纪律：heredoc 里的判据
# 没法被自测注入破坏样本反证）。反证见 devkit/selftest-keepalive.py：
# 干净样本放过 + 四个专属指纹逐个变红 + 「仅 AVAudioSession 类名」按
# v1.6.16 口径放过。
python3 "$ROOT/devkit/check-keepalive.py" "$BUILD/$NAME.dylib" \
  || { echo "✗ dylib 含静音音频保活指纹（v1.6.0 已移除，不该再出现）"
       echo "  排查：Tweak.xm 里是否又加回了 background keep-alive（v1.4.2 的残留缺陷）"
       echo "  注意：v1.6.16 起 AVAudioSession 类名本身是允许的（拦音频功能要用），"
       echo "        禁的是保活四个专属指纹（播放器/循环/音量/素材名），别再把类名加回禁令。"
       exit 1; }
python3 "$ROOT/devkit/selftest-keepalive.py" \
  || { echo "✗ 保活闸门反证未过（干净误报 / 指纹没变红 / 口径样本被误杀）"; exit 1; }
echo "✓ 已确认无静音音频保活残留（4 专属指纹 + 反证通过）"

# Swift weak 读取（outlet 全靠它，缺了就是 outlet 全 nil）
# ★ 这个串只在 dlsym 的实参里出现一次。若哪天改成 RTLD_NEXT 或换成符号常量，
#   字符串可能不再进 __cstring → 闸门报"缺符号"，看着像编译坏了，其实是改了实现。
#   报错时提示先去看 dlsym 那一行。
grep -aq "_swift_unknownObjectWeakLoadStrong" "$BUILD/$NAME.dylib" \
  || { echo "✗ dylib 缺 _swift_unknownObjectWeakLoadStrong（outlet 读取会失效）"
       echo "  排查：Tweak.xm 里 dlsym(RTLD_DEFAULT, \"_swift_unknownObjectWeakLoadStrong\") 是否还以字符串字面量形式存在"
       exit 1; }

# 功能 3（v1.1.7）：网页增强注入层
# 前 4 条是 ObjC 侧：类方法 hook 的 selector、幂等标记、类名常量。
# 其余来自内联的 kOkaWebJS / kOkaWebCSS —— 丢了说明 gen-webassets.py 的
# 产物没被编进来，页面会照常打开但增强功能全部不存在，属于"静默功能缺失"。
# v1.1.1 的交互是「全页面拖放 + 复用原版 #move-modal」；
# v1.1.2 再加两条：sortListingInPlace（列表排序）与 oka-compact（顶部紧凑）。
# v1.1.3 移除诊断日志（见下方负向闸门）；
# v1.1.4 修选中残留：resetSelectionOnReload（列表重建即清空）+ liveSelectedItems（剔除幽灵项）。
# v1.1.6 三项网页交互：行末按钮重排（oka-download / oka-rename 都在删除左边）、
#   左侧选中热区（onSelectZoneCapture / oka-select-zone / toggleRowSelection）、
#   目录前端 ZIP 打包（buildZip / collectTree / xhrGet / downloadItem）。
#   v1.1.5 的「点行即下载」已按反馈取消，由下面的负向闸门反查。
# v1.1.7 三项网页交互：点目录行进入（onRowAction）、点文件行在线预览
#   （openPreview / previewKind / fetchPreview / oka-preview-modal）、
#   目录 ZIP 显式写顶层文件夹条目（下方单独的 dirs: [rootRel] 判据）。
# 另一项 v1.1.7：图标列按文件类型换字形（applyRowIcon / ICON_CLASS / iconKind），
#   原本所有文件都是同一个下载箭头，与每行下载按钮撞车。
for sym in responseWithHTMLTemplate:variables: initWithHTMLTemplate:variables: \
           OKA-WIFI-INJECTED GCDWebServerDataResponse \
           oka-list-tools onMoveButtonCapture HTML_MOVE_ENHANCE move-confirm \
           oka-drag-overlay webkitGetAsEntry dirAlreadyExists \
           sortListingInPlace isListingArray isDirEntry origAjax oka-compact \
           resetSelectionOnReload liveSelectedItems hidden.bs.modal \
           decorateRows startRename downloadItem oka-dir-row oka-file-row \
           oka-name oka-rename oka-rename-input glyphicon-pencil \
           oka-download oka-download-cell oka-select-zone onSelectZoneCapture \
           toggleRowSelection buildZip collectTree xhrGet application/zip \
           onRowAction openPreview previewKind fetchPreview renderPreviewBody \
           clearPreviewURL HTML_PREVIEW oka-preview-modal oka-preview-body \
           oka-preview-text oka-preview-download \
           applyRowIcon fileIconClass iconKind ICON_CLASS ICON_EXT \
           glyphicon-picture glyphicon-film glyphicon-music \
           glyphicon-compressed oka-preview-unsupported listDir \
           oka-raw fetchBytes rawURL rawUsable saveBytesAs mimeOf \
           DOWNLOAD_BLOB_MAX onprogress ontimeout \
           oka-stat statURL fetchStat applyRowTimes refreshRowTimes \
           oka-mtime-cell fmtMtime invalidateStat \
           shareURL copyText copyShareLink oka-share oka-share-cell \
           oka-share-url oka-share-manual; do
  grep -aqF "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（网页增强会静默失效）"; exit 1; }
done
# ★ v1.1.9：指纹块里**不能**再列 navigateDownload。
#   它已经整个删掉，而 grep -aqF 查的是 dylib 原始字节 —— 注释会被内联进去，
#   所以「只在注释里出现的字符串」照样匹配成功。留着它等于给自己留一条
#   永远 PASS 的装饰判据，还会掩盖「函数其实没删干净」这种真回归。
#   这里改成显式负向：dylib 里除注释外不该再出现它，靠下面的 python3 剥注释判据兜住。
echo "✓ v1.2.0 网页交互指纹齐全（点目录进入 / 点文件预览 / 目录 ZIP 保留顶层文件夹 / 按类型换图标 / 内联读取 / Blob 下载 / 读取进度与超时 / 最后修改时间 / 复制下载链接）"

# v1.1.7：按类型换图标必须真的挂在列表装饰流程里。
# 只检查 ICON_CLASS 存在不够 —— 定义了却没人调用，图标照样全是下载箭头。
# 这里要求 decorateRows 内部有 applyRowIcon(...) 调用，且图标表确有图片/视频/音频类。
if ! grep -aqF "applyRowIcon(tr, String(d.name || baseName(d.path)), isDir);" \
        "$BUILD/$NAME.dylib"; then
  echo "✗ decorateRows 未按文件类型换图标（图标列会退回统一下载箭头）"
  exit 1
fi
echo "✓ 图标列按文件类型换字形已挂在列表装饰流程里"

# ---------- 4a) v1.1.8 内联读取接口闸门 ----------
# 用户实测三个问题（下载被 Chrome 拦 / PDF 预览失败 / 目录下载弹一堆 IDM 窗）
# 共同根因：/download 的响应固定带 Content-Disposition: attachment。
# 解药是新增 GET /oka-raw，用 isAttachment:NO 返回同一份文件。
#
# 这一层必须查「成对结构」，不能只查符号存在：
#   · responseWithFile:isAttachment: 在 /download 的实现里也有（传的是 YES），
#     只查它存在等于没查；
#   · 必须同时确认 initWithUploadDirectory: 被 hook 了，否则 handler 永远
#     不会注册，前端静默回退，症状与修复前一模一样。
for sym in oka-raw responseWithFile:isAttachment: initWithUploadDirectory: \
           uploadDirectory stringByStandardizingPath responseWithClientError:message:; do
  grep -aqF "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（/oka-raw 内联接口不完整）"; exit 1; }
done

# ★ 关键判据：isAttachment 必须传 NO。
#   源码里 OkaRawFileResponse 末尾是 `, abs, NO);`。编译成 dylib 后
#   字符串常量不会保留实参，所以这里改从源码侧做结构确认（见下面
#   devkit 的源码检查），dylib 侧只确认这条 selector 存在。
# ★ 这条判据只能在**源码**里查，不能在 dylib 里查：
#   · 编进 Mach-O 后 `@"..."` 的 `@` 不保留，只剩 `/oka-raw`；
#   · 而前端 JS 的注释里也写着 `/oka-raw`（JS 会被编进同一个 dylib），
#     所以 `grep -aqF "/oka-raw" dylib` 即使服务端 handler 被整个删掉
#     也照样命中 —— 那就成了永远通过的装饰。
#   源码里 `@"/oka-raw"` 这个形式只出现在真正的 handler 注册行，
#   注释用的是 `/oka-raw`（无 @），所以能如实区分。
if ! grep -qF '@"/oka-raw"' "$ROOT/Tweak.xm"; then
  echo "✗ Tweak.xm 里没有 handler 注册用的 @\"/oka-raw\" 字面量"
  exit 1
fi
# dylib 侧只确认「注册调用确实编进去了」—— 这条与上面成对：
# 有 selector + 有 route 字面量，才算 handler 真的存在。
if ! grep -aqF "addHandlerForMethod:path:requestClass:processBlock:" "$BUILD/$NAME.dylib"; then
  echo "✗ dylib 里没有 addHandlerForMethod（/oka-raw 注册调用未编入）"
  exit 1
fi
echo "✓ v1.1.8 内联读取接口 /oka-raw 已编入产物"

# ---------- 4a-2) v1.1.9 目录时间接口闸门 ----------
# 列表要显示「最后修改时间」，但原版 listDirectory: 的返回项只有
# path / name / size（已对 GCDWebUploader.m 逐行核对），没有时间字段，
# 所以插件侧新增只读接口 GET /oka-stat 一次返回整个目录的 {path: unix秒}。
#
# 判据同样要求「成对」：只有路线字面量、没有解析函数 = 接口是空的；
# 只有函数、没有注册行 = 接口根本不挂载。两边都要在。
for sym in oka-stat responseWithJSONObject: NSFileModificationDate \
           timeIntervalSince1970; do
  grep -aqF "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}（/oka-stat 时间接口不完整）"; exit 1; }
done
# 源码侧：注册行必须是 @"/oka-stat" 这个形式（注释里写的是 /oka-stat，无 @）。
if ! grep -qF '@"/oka-stat"' "$ROOT/Tweak.xm"; then
  echo "✗ Tweak.xm 里没有 handler 注册用的 @\"/oka-stat\" 字面量"
  exit 1
fi
# ★ 围栏必须共用同一份实现。两个接口各自复制一段 hasPrefix 判断，
#   迟早会出现「一个拦住目录穿越、另一个放行」—— 这是本项目的安全边界，
#   不能靠人工保持一致。判据：共用函数存在，且两条解析入口都调它。
if ! grep -qF 'static NSString *OkaResolveInRoot(id server, id request,' "$ROOT/Tweak.xm"; then
  echo "✗ 缺 OkaResolveInRoot（目录围栏没有共用实现）"
  exit 1
fi
if ! grep -qF 'OkaResolveInRoot(server, request, &code, &isDir);' "$ROOT/Tweak.xm"; then
  echo "✗ 有接口没走共用围栏（会漏目录穿越检查）"
  exit 1
fi
echo "✓ v1.1.9 目录时间接口 /oka-stat 已编入产物（与 /oka-raw 共用围栏）"

# 源码侧：isAttachment 必须显式传 NO，且不能出现 YES 的误用。
# 写成「取反 if + exit 1」的真闸门，不用 || true 短路。
#
# ★ 判据要能失败：`OkaRawFileResponse` 里那一行是
#      return ((OkaFileResp_t)(void *)objc_msgSend)((id)fileResp, sel, abs, NO);
#   匹配 `, abs, NO);` 是精确到实参的，把它改成 YES 这一条一定 FAIL。
#   不做 hasPrefix 之类的宽松匹配，也不用 `in` 判子串。
if ! grep -qF ', abs, NO);' "$ROOT/Tweak.xm"; then
  echo "✗ OkaRawFileResponse 未用 isAttachment:NO（响应仍会是 attachment）"
  exit 1
fi

# 同一函数的 selector 必须取到 responseWithFile:isAttachment:。
# 这条与上一条是「成对结构」：只查 selector 存在，把 NO 改成 YES 仍能通过；
# 只查 NO 存在，selector 被换成 responseWithFile: 也仍能通过（那会走默认
# isAttachment:YES）。两条都查才封住。
if ! grep -qF 'NSSelectorFromString(@"responseWithFile:isAttachment:")' \
        "$ROOT/Tweak.xm"; then
  echo "✗ 未按 selector 名调用 responseWithFile:isAttachment:"
  exit 1
fi

# 负向：绝不能出现 isAttachment:YES 的新增用法。
# 原版 /download 的实现不在我们代码里，所以源码里不该有 YES。
if grep -qF ', abs, YES);' "$ROOT/Tweak.xm"; then
  echo "✗ 源码出现 isAttachment:YES（会让响应变回 attachment）"
  exit 1
fi
echo "✓ 内联接口用 isAttachment:NO 返回（响应不带 Content-Disposition，非 inline）"

# v1.1.8 前端：下载必须走 Blob。
# v1.1.9 收紧：导航式下载（window.location = 'download?...'）**全文件禁止**，
# 不再允许「留作兜底」。用户实测「点下载要等二三十秒才出现在下载列表、
# 还报已阻止不安全的下载」—— 导航在明文局域网源上必然被 Chrome 拦，
# 且 IDM 这类下载管理器靠「下载事件 + Content-Disposition」接管，
# 只要触发一次就一定会弹窗。宁可明确报错，也不把文件交给浏览器下载通道。
# 判据绑成对结构：saveBytesAs 存在 + a.download 存在。
if ! grep -qF 'function saveBytesAs(name, bytes, mime)' "$ROOT/web/oka-wifi.js"; then
  echo "✗ 缺 saveBytesAs（下载没有走 Blob）"
  exit 1
fi
if ! grep -qF "a.download = name;" "$ROOT/web/oka-wifi.js"; then
  echo "✗ 缺 a.download（Blob 下载未设置文件名）"
  exit 1
fi
# ★ 负向：整文件不允许出现 window.location 做导航式下载。
#   注释里会提到这件事，所以必须**先剥注释再查**，否则会被自己的注释打死
#   （这类假 FAIL 在 v1.1.8 已经踩过一次）。历史上 sed 多行正则在不同实现
#   （BSD / GNU）上行为不一致，这里用 python3 做确定性的剥注释。
if ! python3 - "$ROOT/web/oka-wifi.js" <<'PY'
import re, sys
src = open(sys.argv[1], encoding='utf-8').read()
# 去掉 /* ... */ 与 // ...，字符串字面量先占位保护（本文件里 window.location
# 只会以代码或注释形式出现，不做过度设计）。
src = re.sub(r'/\*.*?\*/', '', src, flags=re.S)
src = re.sub(r'//[^\n]*', '', src)
sys.exit(0 if 'window.location' not in src else 1)
PY
then
  echo "✗ 仍有 window.location 导航式下载（IDM 接管 + 不安全下载拦截的根源）"
  exit 1
fi
echo "✓ 下载只走 Blob（saveBytesAs + a.download），全文件无导航式下载"

# ---------- 4a-3) v1.1.9 时间列前端结构闸门 ----------
# 这一列有两个必须钉死的性质，都曾在同类实现里出过事：
#
# ① 写入必须幂等。applyRowTimes 由 MutationObserver（childList）
#    和 600ms 兜底定时器反复调用，而写 textContent / style.display
#    本身会产生新的 mutation —— 无条件赋值就是自己触发自己，
#    变成死循环（页面卡死、CPU 打满）。所以必须「判等后再写」。
# ② 插入位置必须锚在 .column-size 之后。写成 appendChild 的话，
#    时间会排到删除按钮右边、被挤出屏幕。
if ! grep -qF "if (cell.textContent !== text) { cell.textContent = text; }" \
        "$ROOT/web/oka-wifi.js"; then
  echo "✗ applyRowTimes 写入不幂等（自带 mutation 会形成死循环）"
  exit 1
fi
if ! grep -qF "tr.insertBefore(cell, sizeCell.nextSibling);" \
        "$ROOT/web/oka-wifi.js"; then
  echo "✗ 时间列没有锚定在 .column-size 之后（会排到操作按钮右边）"
  exit 1
fi
# 时序：必须在原版 done 之后取时间。原版 _reload 的 done 里才执行
# `_path = path` 并 append 新行；抢在它之前读 curPath() 会拿到上一个目录，
# 且写进的是即将被丢弃的旧 DOM。
if ! grep -qF 'setTimeout(function () { invalidateStat(); refreshRowTimes(); }, 0);' \
        "$ROOT/web/oka-wifi.js"; then
  echo "✗ 时间列没有排在原版 done 之后刷新（会取到上一个目录的时间）"
  exit 1
fi
# 降级：老插件没有 /oka-stat，接口 404 时必须整列消失，不能留一列空格子。
if ! grep -qF "if (st === 404 || st === 405) {" "$ROOT/web/oka-wifi.js"; then
  echo "✗ 时间接口 404 时没有永久降级（会每次刷新都重试打服务端）"
  exit 1
fi
echo "✓ 时间列：写入幂等 / 锚定大小列之后 / 在原版 done 后刷新 / 404 时整列降级"

# ---------- 4a-4) v1.2.0 复制下载链接闸门 ----------
# 三条不能妥协的性质：
#
# ① 分享出去的必须是**原版 /download**（带 Content-Disposition: attachment），
#    这样对方浏览器右键另存、IDM、迅雷都能正常接管。用 /oka-raw 分享的话
#    （isAttachment:NO，不带该头）对方浏览器会内联打开而不是存盘，用途不对。
# ② 必须是绝对地址且端口不写死。相对路径发给别人没意义；端口由 App
#    每次启动决定，写死 8080 迟早失效。
# ③ 复制必须走 execCommand。真机是 http://192.168.x.x 非安全源，
#    实测 navigator.clipboard 整个是 undefined（不是调用被拒）。
if ! grep -qF "var rel = 'download?path=' + encodeURIComponent(path);" \
        "$ROOT/web/oka-wifi.js"; then
  echo "✗ 分享链接没走原版 /download（用 /oka-raw 分享会让对方内联打开而非存盘）"
  exit 1
fi
if ! grep -qF "document.execCommand('copy');" "$ROOT/web/oka-wifi.js"; then
  echo "✗ 复制没走 execCommand（非安全源下 navigator.clipboard 不存在）"
  exit 1
fi
# display:none 的元素无法被 select()，copy 会拿到空内容
if grep -qF "ta.style.display = 'none';" "$ROOT/web/oka-wifi.js"; then
  echo "✗ 复制用的 textarea 用了 display:none（select() 选不中，复制到空内容）"
  exit 1
fi
echo "✓ 复制下载链接：走原版 /download / 绝对地址 / execCommand 复制"

# ---------- 4a-5) v1.6.3 行悬停高亮闸门 ----------
# 这五条都是「写错了也不报错、但效果明显不对」的性质，必须在构建时卡住：
#
# ① 必须有 `:hover > td` 的生效规则。原表格是 table-striped，Bootstrap 的条纹
#    背景画在 **td** 上（.table-striped > tbody > tr:nth-child(odd) > td），
#    td 不透明就盖住了 tr 的背景色。只写 `tr:hover` 的结果是奇数行完全不变色、
#    偶数行才变色 —— 实测确认过（截图像素：奇数行仍是 #f9f9f9）。
# ② 悬停色和选中色必须是两个不同的值。若写成一样，用户分不出
#    「鼠标路过」和「已勾选准备操作」。
# ③ 过渡只能写 background-color，不能写 all。写 all 会让每个格子上的
#    border / box-shadow / 文字色一起过渡，几十行同时重绘，手机上明显掉帧。
# ④ 必须保留 @media (hover: none)。手机点一下之后 :hover 会黏住，
#    高亮停在那一行不消失，比没有高亮更糟。
# ⑤ 每个状态的色值只能定义一处。重复定义会让反证失效
#    （删掉其中一处效果不变），判据看着能失败、实际抓不到东西。
#
# ★★ 判据抽成独立脚本 devkit/check-hover-css.py，不写在这里的 heredoc 里。
#   原因：写在 heredoc 里就只能靠「另写一份等价实现」来验证它对不对，
#   而那证明不了真实闸门有效（照抄逻辑的镜像对真实实现零约束力）。
#   抽成脚本后，反证脚本跑的就是构建时跑的那一份，结论直接对生产生效。
#   另：第一版这里写的是 `grep -qF '#listing tr.row-file:hover > td {'`，
#   反证时发现它是摆设 —— @media (hover: none) 块里有同名选择器
#   （色值设成 transparent），主规则被整段删掉后 grep 照样命中。
if ! python3 "$ROOT/devkit/check-hover-css.py" "$ROOT/web/oka-wifi.css"; then
  echo "✗ 行悬停高亮闸门未通过（见上方 ✗ 逐条原因）"
  exit 1
fi
echo "✓ 行悬停：:hover>td 生效 / 悬停色≠选中色 / 只过渡 background-color / 触屏降级 / 色值单点定义"

# 负向：v1.1.5 的「点行即下载」入口必须彻底消失。用户明确要求取消；
# 旧实现一旦回流，点名称又会触发下载，左侧热区也会被行级 handler 干扰。
if grep -aqF "openRow" "$BUILD/$NAME.dylib"; then
  echo "✗ dylib 仍有 openRow（v1.1.5 点行下载未取消）"
  exit 1
fi
echo "✓ 无 v1.1.5 点行下载残留"

# v1.1.7：目录 ZIP 必须把顶层文件夹本身写成一条显式 0 字节目录条目。
# v1.1.6 只把 "Docs/" 当文件名前缀，ZIP 里没有 "Docs/" 条目，部分解压工具
# 不创建隐式目录，用户解压出来是一堆散装文件而不是一个文件夹。
grep -aqF "dirs: [rootRel]" "$BUILD/$NAME.dylib" \
  || { echo "✗ dylib 缺顶层目录条目（目录 ZIP 解压会得到散装文件）"; exit 1; }
echo "✓ 目录 ZIP 显式写入顶层文件夹条目"

# 负向闸门：v1.1.0 的独立拖放框 / 独立批量移动弹窗必须从产物里彻底消失。
# 用户明确反馈过这两样占版面、另起一套入口不合理，不能让旧代码回流。
#
# ★ v1.6.31 踩过的坑：新功能（多选操作栏）起名 oka-batch-bar，正好撞上清单
#   里的 oka-batch-bar，CI 三 job 全红。两件事要分清：
#     · 这条闸门的**意图**是对的（旧组件确实不能回流）；
#     · 但**名字**太通用，未来任何新功能都可能再撞。
#   这里把最易撞的那个换成 v1.1.0 独有的更具体串，并加注释说明选了
#   具体到旧实现的名字 —— 宁可名字长一点，也不要 Generic 到拦新功能。
for stale in oka-dropzone oka-move-modal oka-move-open oka-batch-bar; do
  if grep -aqF "$stale" "$BUILD/$NAME.dylib"; then
    echo "✗ dylib 仍有 v1.1.0 残留 ${stale}（独立拖放框 / 独立移动弹窗未清理）"
    exit 1
  fi
done
echo "✓ 无 v1.1.0 独立拖放框 / 独立移动弹窗残留"

# ---------- 4b) 诊断日志负向闸门（v1.1.3；v1.6.12 改为独立脚本 + 剥注释） ----------
# 使用者不需要诊断日志：编译产物里不能有 "[OkaWiFi]" 日志前缀，也不能再引用
# _NSLog 未定义符号；源码里不能有 NSLog / os_log / LOG( 调用。
#
# ★ v1.6.12 修了两处（这是 v1.6.12 首轮 CI 三个 job 全 red 的直接原因）：
#   1) 源码侧原来是裸 `grep -n 'NSLog'` —— 连注释一起算命中。v1.6.12 在
#      OkaXferDiagResponse 上方写的说明「产物里禁止 NSLog / os_log」把它打停。
#      本仓库已踩过两次同样的坑（v1.1.8 window.location、v1.6.3 hover 闸门
#      6 条假红）：**注释是文档不是代码**，判据必须跑在剥注释后的源码上。
#   2) 注释从 v1.1.3 起就写着「禁止 NSLog / os_log」，但判据只查 NSLog ——
#      一条不出现的规则就是永远通过的规则。现已补上 os_log 一族与 LOG 宏。
#
# ★ 为什么搬成独立脚本（devkit/check-nolog.py）而不是留在这段 heredoc 里：
#   写在 heredoc 里的判据**没法被自测注入破坏样本来反证**，等于「看着有闸门、
#   没人验证过它会红」。独立成文件后由 selftest-nolog.py 做正反两向反证：
#   5 个良性（注释/字符串里提到这些名字不许误报）+ 6 个破坏（真写了必须红，
#   连行号与命中词一起断言）+ 1 个剥离器退化（必须 exit 2 而不是放行）。
if ! python3 "$ROOT/devkit/check-nolog.py" "$ROOT/Tweak.xm"; then
  echo "✗ Tweak.xm 诊断日志闸门未通过（v1.1.3 起已移除，可观测性走 /oka-xfer）"
  exit 1
fi
if ! python3 "$ROOT/devkit/selftest-nolog.py" "$ROOT/Tweak.xm"; then
  echo "✗ 诊断日志闸门反证未过（良性误报 / 破坏样本没红 / 剥注释器退化没拦住）"
  exit 1
fi
echo "✓ 无源码侧诊断日志（剥注释判据 + 5 良性/6 破坏/1 退化反证）"
for stale in '[OkaWiFi]' NSLog; do
  if grep -aqF "$stale" "$BUILD/$NAME.dylib"; then
    echo "✗ dylib 仍有诊断日志残留 ${stale}"
    exit 1
  fi
done
echo "✓ 无诊断日志残留（源码 + 产物双向）"

# 目标 App 的过滤条件（写在 plist 里，但 dylib 里也应有类名常量）
for sym in Blinker BNHttpServerPage; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \
    || { echo "✗ dylib 缺 ${sym}"; exit 1; }
done
echo "✓ 功能指纹齐全"

# ---------- 5) 崩溃防护 ----------
# 必须存在 __gcc_except_tab（@try 的 LSDA 落点），否则异常会漏出线程。
# ★ 段名别记错：不存在叫 __objc_exception 的段。
if xcrun otool -l "$BUILD/$NAME.dylib" | grep -q '__gcc_except_tab'; then
  echo "✓ 存在 __gcc_except_tab 段（@try 的 LSDA 落点）"
else
  echo "✗ 缺 __gcc_except_tab：@try/@catch 可能被优化掉，异常会漏出线程"
  exit 1
fi

# ★★ __objc_personality 是**未定义符号**，不是段 —— 别用 otool -l 找它。
if xcrun nm -u "$BUILD/$NAME.dylib" 2>/dev/null | grep -q '__objc_personality'; then
  echo "✓ 引用了 __objc_personality（ObjC 异常运行时挂钩已就位）"
else
  echo "✗ 缺 __objc_personality：@try/@catch 不会生效"
  exit 1
fi

# ---------- 6) 打包 ----------
sh "$ROOT/devkit/mkdeb.sh" "$ARCH_NAME" "$VER" "$CPU"