#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.19 构建侧一次性补丁（不入库）。

build.sh 是 CRLF 行尾，必须 bytes 级保真插入；build.yml / README 是 LF，
由后续 Edit 单独处理。锚点全部要求恰好命中 1 次，否则不写盘。
"""
import hashlib
import sys

ROOT = "devkit/build.sh"


def crlf(s):
    """把模板里的 \n 统一成 CRLF 并编码，保证插入段与原文件行尾一致。"""
    return s.replace("\n", "\r\n").encode("utf-8")


GATE = """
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
#   ObjC selector 走 __objc_methname；hook 描述串与 @\"qHook\" 等 ObjC key
#   走 __cstring，grep -a 可查（中文文案是 UTF-16LE，别拿中文当指纹 ——
#   v1.6.12 首轮 CI 就栽在 UTF-8 grep 中文）。四项全为 v1.6.19 独有，
#   少任何一个 = 这版系统层代码没真正编进产物。
for sym in "addOperation:" "NSOperationQueue" "qHook" "startUnconfirmed"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \\
    || { echo "✗ dylib 缺 ${sym}（v1.6.19 系统层收口会静默失效）"; exit 1; }
done
echo "✓ v1.6.19 dylib 指纹齐全（addOperation: selector / NSOperationQueue / qHook / startUnconfirmed）"
"""


def main():
    raw = open(ROOT, "rb").read()
    before = hashlib.sha256(raw).hexdigest()

    # ① 顺手修既存文案不一致：v1.6.18 hotfix 后反证已是 15 个破坏样本。
    old14 = crlf("（14 破坏反证通过）")
    new15 = crlf("（15 破坏反证通过）")
    if raw.count(old14) != 1:
        sys.stderr.write("✗ 锚点 [14 破坏文案] 命中 %d 次，不写盘\n" % raw.count(old14))
        return 1
    work = raw.replace(old14, new15, 1)
    print("  ✓ 4-0f 文案 14 → 15（与 selftest-v1618.py 实际样本数对齐）")

    # ② 在 4-0f 指纹 echo 之后、4-0b 之前插入 4-0g 段。
    anchor = crlf(
        'echo "✓ v1.6.18 dylib 指纹齐全（引擎基类 / 提取操作 / 网格点选类 + unlinkOnSuccess + didSelect）"\n'
        "\n"
        "# ---------- 4-0b) v1.6.10 桌面动态图标防回流（防呆判据） ----------")
    n = work.count(anchor)
    if n != 1:
        sys.stderr.write("✗ 锚点 [4-0f/4-0b 交界] 命中 %d 次，不写盘\n" % n)
        return 1
    repl = crlf(
        'echo "✓ v1.6.18 dylib 指纹齐全（引擎基类 / 提取操作 / 网格点选类 + unlinkOnSuccess + didSelect）"\n'
        "\n") + GATE.replace("\n", "\r\n").encode("utf-8") + crlf(
        "\n# ---------- 4-0b) v1.6.10 桌面动态图标防回流（防呆判据） ----------")
    work = work.replace(anchor, repl, 1)
    print("  ✓ 插入 4-0g) v1.6.19 系统层收口闸门段")

    # 行尾保真校验：写回前确认全文仍是纯 CRLF + 无裸 LF。
    body = work.replace(b"\r\n", b"")
    if b"\n" in body or b"\r" in body:
        sys.stderr.write("✗ 写回前检测到裸 LF/CR：行尾会被破坏，不写盘\n")
        return 1
    if work.count(b"\r\n") != raw.count(b"\r\n") + GATE.count("\n") + 1:
        sys.stderr.write("✗ CRLF 行数增量不符预期，不写盘\n")
        return 1

    open(ROOT, "wb").write(work)
    after = hashlib.sha256(work).hexdigest()
    print("  ✓ 行尾保真：%d → %d CRLF 行，无裸 LF" %
          (raw.count(b"\r\n"), work.count(b"\r\n")))
    print("✓ 已写入 %s，sha256 %s → %s" % (ROOT, before[:16], after[:16]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
