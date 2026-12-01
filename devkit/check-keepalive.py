#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""静音音频保活残留负向闸门（v1.6.0 移除；v1.6.16 外置 + 改精确）。

用法：python3 devkit/check-keepalive.py <dylib>
退出码 0 = 干净；1 = 有保活指纹；2 = 用法错误。

为什么从 build.sh 的 heredoc 里搬出来
===================================
这条判据原来是 build.sh 里的一段 inline shell。写在 heredoc 里的判据
**没法被 selftest 注入破坏样本来反证** —— 等于「看着有闸门、没人验证过
它会红」。搬成独立脚本后由 selftest-keepalive.py 做正反两向反证。

v1.6.16 为什么改判据（不是放宽）
================================
用户新需求「进 App 不抢音频」的实现方式恰恰是 hook AVAudioSession
（setActive:YES 一律拦 / setCategory: 降级 Ambient）—— 类名字符串
**必须**能进产物。旧判据把 AVAudioSession 也禁掉，等于让新功能和旧闸门
二选一；那条禁令的立论（"出现 AVAudio* = 保活回来"）在新功能出现后
已经失效。现在守的是保活那套用法的四个**专属指纹**：

  · AVAudioPlayer      保活当年用来播 0 音量 mp3 的播放器；"拦音频"
                       这个功能不需要播放器。
  · setNumberOfLoops:  保活靠 -1 无限循环钉住进程；拦音频不碰循环。
  · setVolume:         保活设 0 音量的调用；拦音频不碰音量。
  · Happy Dreams.mp3   保活当年播的 App 内置素材名；拦音频不播任何素材。

这四条与「hook 会话策略」互不相交：谁把拦截段删了、换回静音循环播放，
四条必现，闸门照样红。删成空列表才是把守卫变摆设 —— 不做。
"""
import sys

# 保活专属指纹。判据纪律：只放「保活那套用法独有」的串，
# 不放任何新功能（拦音频）也会用到的公共标识符。
FINGERPRINTS = [
    (b"AVAudioPlayer", "AVAudioPlayer 播放器"),
    (b"setNumberOfLoops:", "setNumberOfLoops: 无限循环"),
    (b"setVolume:", "setVolume: 音量设置"),
    (b"Happy Dreams.mp3", "Happy Dreams.mp3 保活素材"),
]


def run(data):
    hits = []
    for needle, label in FINGERPRINTS:
        if needle in data:
            hits.append(label)
    return hits


def main():
    if len(sys.argv) != 2:
        sys.stderr.write(__doc__)
        return 2
    try:
        with open(sys.argv[1], "rb") as f:
            data = f.read()
    except OSError as e:
        sys.stderr.write("✗ 读不到 %s：%s\n" % (sys.argv[1], e))
        return 2
    hits = run(data)
    if hits:
        for h in hits:
            sys.stderr.write("  ✗ dylib 含 %s：静音音频保活（v1.6.0 已移除）不该再出现\n" % h)
        sys.stderr.write("✗ 保活指纹命中 %d 项\n" % len(hits))
        return 1
    sys.stdout.write("✓ 无静音音频保活残留（专属指纹 %d 项，不含 AVAudioSession 类名）\n"
                     % len(FINGERPRINTS))
    return 0


if __name__ == "__main__":
    sys.exit(main())