#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.21 构建侧补丁（不入库）。build.sh 是 CRLF，必须 bytes 级保真。"""
import hashlib
import sys

ROOT = "devkit/build.sh"


def crlf(s):
    return s.replace("\n", "\r\n").encode("utf-8")


GATE = """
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
for sym in "qBatchDrop" "autoUnlinkWasOn" "gQDeclinedPath" "gQBatchDrop"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \\
    || { echo "✗ dylib 缺 ${sym}（v1.6.21 对应修正会静默失效）"; exit 1; }
done
echo "✓ v1.6.21 dylib 指纹齐全（qBatchDrop / autoUnlinkWasOn / gQDeclinedPath / gQBatchDrop）"
"""


def main():
    raw = open(ROOT, "rb").read()
    before = hashlib.sha256(raw).hexdigest()

    anchor = crlf(
        'echo "✓ v1.6.20 dylib 指纹齐全（autoUnlink key / removefile 族 / delCalls 自证 / withOptions selector）"\n')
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
    print("  ✓ 插入 4-0i) v1.6.21 段")
    print("  ✓ CRLF: %d → %d" % (raw.count(b"\r\n"), work.count(b"\r\n")))
    print("✓ sha256 %s → %s" % (before[:16], hashlib.sha256(work).hexdigest()[:16]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
