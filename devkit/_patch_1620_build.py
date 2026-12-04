#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.20 构建侧补丁（不入库）。build.sh 是 CRLF，必须 bytes 级保真。"""
import hashlib
import sys

ROOT = "devkit/build.sh"


def crlf(s):
    return s.replace("\n", "\r\n").encode("utf-8")


GATE = """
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
for sym in "Compressing.Setting.AutoUnlink" "removefile" "removefileat" \\
           "delCalls" "delHits" "setCategory:withOptions:error:"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \\
    || { echo "✗ dylib 缺 ${sym}（v1.6.20 对应收口会静默失效）"; exit 1; }
done
echo "✓ v1.6.20 dylib 指纹齐全（autoUnlink key / removefile 族 / delCalls 自证 / withOptions selector）"
"""


def main():
    raw = open(ROOT, "rb").read()
    before = hashlib.sha256(raw).hexdigest()

    anchor = crlf(
        'echo "✓ v1.6.19 dylib 指纹齐全（addOperation: selector / NSOperationQueue / qHook / startUnconfirmed）"\n')
    n = raw.count(anchor)
    if n != 1:
        sys.stderr.write("✗ 锚点命中 %d 次，不写盘\n" % n)
        return 1
    repl = anchor + GATE.replace("\n", "\r\n").encode("utf-8")
    work = raw.replace(anchor, repl, 1)

    body = work.replace(b"\r\n", b"")
    if b"\n" in body or b"\r" in body:
        sys.stderr.write("✗ 检测到裸 LF/CR，不写盘\n")
        return 1

    open(ROOT, "wb").write(work)
    print("  ✓ 插入 4-0h) v1.6.20 段")
    print("  ✓ 行尾保真：%d → %d CRLF" % (raw.count(b"\r\n"), work.count(b"\r\n")))
    print("✓ sha256 %s → %s" % (before[:16], hashlib.sha256(work).hexdigest()[:16]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
