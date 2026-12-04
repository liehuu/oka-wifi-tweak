#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.22 构建侧补丁（不入库）。build.sh 是 CRLF，bytes 级保真。

做的事：
  1. 4-0h 段的 dylib 指纹去掉已撤功能的指纹（autoUnlink key / removefile 族 /
     delCalls），只留还在用的 setCategory:withOptions:error:。
  2. 4-0i 段的指纹去掉 autoUnlinkWasOn，只留弹窗相关（qBatchDrop /
     gQDeclinedPath / gQBatchDrop）。
  3. 新增 4-0j 段：v1.6.22 的闸门组合 + 弹窗功能指纹（反向守「别把弹窗也删了」）。
"""
import hashlib
import sys

ROOT = "devkit/build.sh"


def crlf(s):
    return s.replace("\n", "\r\n").encode("utf-8")


# ---- 替换 4-0h 的指纹循环 ----
OLD_H = '''for sym in "Compressing.Setting.AutoUnlink" "removefile" "removefileat" \\
           "delCalls" "delHits" "setCategory:withOptions:error:"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \\
    || { echo "✗ dylib 缺 ${sym}（v1.6.20 对应收口会静默失效）"; exit 1; }
done
echo "✓ v1.6.20 dylib 指纹齐全（autoUnlink key / removefile 族 / delCalls 自证 / withOptions selector）"'''

NEW_H = '''# v1.6.22：原「保留原文件」那套（autoUnlink key / removefile 族 / delCalls）
# 已按用户要求撤除，指纹只留还在用的音频第四入口。
grep -aq "setCategory:withOptions:error:" "$BUILD/$NAME.dylib" \\
  || { echo "✗ dylib 缺 setCategory:withOptions:error:（音频降级漏一条路）"; exit 1; }
echo "✓ v1.6.22 dylib 指纹：setCategory:withOptions:error: 在（保留原文件相关指纹已撤）"'''

# ---- 替换 4-0i 的指纹循环 ----
OLD_I = '''for sym in "qBatchDrop" "autoUnlinkWasOn" "gQDeclinedPath" "gQBatchDrop"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \\
    || { echo "✗ dylib 缺 ${sym}（v1.6.21 对应修正会静默失效）"; exit 1; }
done
echo "✓ v1.6.21 dylib 指纹齐全（qBatchDrop / autoUnlinkWasOn / gQDeclinedPath / gQBatchDrop）"'''

NEW_I = '''# v1.6.22：autoUnlinkWasOn 随功能撤除；弹窗判据相关的三个仍在。
for sym in "qBatchDrop" "gQDeclinedPath" "gQBatchDrop"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \\
    || { echo "✗ dylib 缺 ${sym}（同批丢弃判据会静默失效）"; exit 1; }
done
echo "✓ v1.6.22 dylib 指纹：qBatchDrop / gQDeclinedPath / gQBatchDrop 在"'''

GATE = """
# ---------- 4-0j) v1.6.22 撤除「保留原文件」后的闸门组合 ----------
# 用户确认：原版本来就不删原文件，v1.6.16 起的 keep-set / 守删启发式 /
#   unlinkOnSuccess 压制 / 六个删除通道拦截全是在解决不存在的问题，且给
#   App 带来误伤风险 —— 整套撤除（约 290 行）。
# 闸门同步调整：三个原闸门里守「保留原文件」的判据（X4/X5/X6/X7 的 KeepArchive
#   部分/X8、X12/X15/X16、S9）已删；对应破坏样本也删。保留的是「弹窗确认」
#   这一件事的全部判据 —— 那是用户唯一还要的功能，不能跟着丢。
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
#   全 ASCII，避开中文 UTF-16LE 坑。
for sym in "addOperation:" "qHook" "qPrompt" "gQPendingOps" \\
           "OkaQDecide" "OkaMaybeConfirmExtract" "OkaLooksLikeArchivePath"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \\
    || { echo "✗ dylib 缺 ${sym}（v1.6.22 弹窗功能缺失）"; exit 1; }
done
# 反向：已撤功能的符号**不得出现**（防止残留代码当死代码编进去）。
for sym in "OkaKeepHit" "OkaGuardShouldBlock" "OkaForceNoUnlink" \\
           "OkaStompAutoUnlink" "Compressing.Setting.AutoUnlink"; do
  grep -aq "$sym" "$BUILD/$NAME.dylib" \\
    && { echo "✗ dylib 里还有 ${sym}（v1.6.22 应已撤除，残留 = 死代码仍被链接）"; exit 1; }
done
echo "✓ v1.6.22 dylib 指纹：弹窗七符号在 / 已撤五符号不在"
"""


def main():
    raw = open(ROOT, "rb").read()
    before = hashlib.sha256(raw).hexdigest()
    fails = []

    text = raw.decode("utf-8")

    # 1) 4-0h 指纹
    oh = crlf(OLD_H)
    if text.count(OLD_H) != 1:
        fails.append("4-0h 旧指纹块命中 %d 次" % text.count(OLD_H))
    else:
        text = text.replace(OLD_H, NEW_H, 1)
        print("  ✓ 4-0h 指纹已精简")

    # 2) 4-0i 指纹
    if text.count(OLD_I) != 1:
        fails.append("4-0i 旧指纹块命中 %d 次" % text.count(OLD_I))
    else:
        text = text.replace(OLD_I, NEW_I, 1)
        print("  ✓ 4-0i 指纹已精简")

    # 3) 新增 4-0j（挂在 v1.6.22 的 4-0i echo 之后）
    anchor = 'echo "✓ v1.6.22 dylib 指纹：qBatchDrop / gQDeclinedPath / gQBatchDrop 在"'
    if text.count(anchor) != 1:
        fails.append("4-0i 新 echo 命中 %d 次" % text.count(anchor))
    else:
        text = text.replace(anchor, anchor + "\n" + GATE.replace("\n", "\n"), 1)
        print("  ✓ 插入 4-0j) v1.6.22 段")

    if fails:
        sys.stderr.write("✗ 未写盘：\n")
        for f in fails:
            sys.stderr.write("   - %s\n" % f)
        return 1

    # 行尾保真检查
    body = text.replace("\r\n", "")
    if "\n" in body or "\r" in body:
        sys.stderr.write("✗ 检测到裸 LF/CR，不写盘\n")
        return 1
    if "\r\n" not in text:
        sys.stderr.write("✗ 原文件应为 CRLF，现已无 CRLF，不写盘\n")
        return 1

    out = text.encode("utf-8")
    open(ROOT, "wb").write(out)
    print("  ✓ CRLF 行数 %d → %d" % (raw.count(b"\r\n"), out.count(b"\r\n")))
    print("✓ sha256 %s → %s" % (before[:16],
                                hashlib.sha256(out).hexdigest()[:16]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
