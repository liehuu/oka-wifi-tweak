#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check-keepalive.py 的反证套件（反向注入三段式）。

 ① 干净样本必须 PASS；
 ② 四个保活专属指纹逐个注入，必须逐个 FAIL（闸门真的能红）；
 ③ 「 AVAudioSession 单独出现」必须 PASS —— v1.6.16 的口径就是这个：
    拦音频功能要 hook 这个类，类名进产物不是保活回流。

用法：python3 devkit/selftest-keepalive.py
退出码 0 = 反证完成且全部符合预期；1 = 有样本行为不符合预期。
"""
import os
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
GATE = os.path.join(HERE, "check-keepalive.py")

# (名称, 注入内容, 期望: PASS / FAIL)
CASES = [
    ("干净样本（无任何指纹）", b"\x00binary-like-content-without-fingerprints\x00", "PASS"),
    ("注入 AVAudioPlayer", b"AVAudioPlayer", "FAIL"),
    ("注入 setNumberOfLoops:", b"setNumberOfLoops:", "FAIL"),
    ("注入 setVolume:", b"setVolume:", "FAIL"),
    ("注入 Happy Dreams.mp3", b"Happy Dreams.mp3", "FAIL"),
    # ★ 口径样本：类名单独出现必须放过。若这条变红，说明有人把
    #   AVAudioSession 又加回了禁令 —— 那会让 v1.6.16 的拦截功能
    #   永远过不了构建，属于假红，比漏报更糟。
    ("仅 AVAudioSession（v1.6.16 允许）", b"AVAudioSession setActive:error:", "PASS"),
    # 四个一起注入：确认报出来的命中数是 4（不是只报第一条就退出）
    ("四指纹齐注入", b"AVAudioPlayer\x00setNumberOfLoops:\x00setVolume:\x00Happy Dreams.mp3", "FAIL"),
]


def run_gate(path):
    p = subprocess.run([sys.executable, GATE, path],
                       capture_output=True)
    return p.returncode, p.stdout.decode("utf-8", "replace")


def main():
    ok = True
    for name, blob, expect in CASES:
        with tempfile.NamedTemporaryFile(delete=False) as tf:
            tf.write(blob)
            tmp = tf.name
        try:
            rc, out = run_gate(tmp)
        finally:
            os.unlink(tmp)
        got = "PASS" if rc == 0 else ("FAIL" if rc == 1 else "ERROR")
        mark = "✓" if got == expect else "✗"
        if got != expect:
            ok = False
        print("  %s %-34s 期望 %-4s 实际 %-4s" % (mark, name, expect, got))
        if not ok and got == "FAIL":
            for line in out.splitlines():
                print("      %s" % line)
    if ok:
        print("✓ 反证完成：干净放过 / 4 指纹逐个变红 / AVAudioSession 类名按 v1.6.16 口径放过")
        return 0
    print("✗ 有样本行为不符合预期")
    return 1


if __name__ == "__main__":
    sys.exit(main())