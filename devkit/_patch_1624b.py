#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.24 收尾：plist 开关、版本号、闸门判据、反证样本。"""
import hashlib
import sys

Q = '"'


def patch(path, steps, name):
    d = open(path, encoding="utf-8").read()
    before = hashlib.sha256(d.encode("utf-8")).hexdigest()
    print("=== %s ===" % name)
    for old, new, tag in steps:
        n = d.count(old)
        print("  %-22s 命中 %d 次" % (tag, n))
        if n != 1:
            sys.stderr.write("✗ %s 锚点不唯一，%s 不动\n" % (tag, name))
            raise SystemExit(1)
        d = d.replace(old, new, 1)
    open(path, "w", encoding="utf-8", newline="").write(d)
    print("  ✓ %s  sha256 %s → %s"
          % (name, before[:16], hashlib.sha256(d.encode("utf-8")).hexdigest()[:16]))
    print()


# ---------------- Tweak.xm ----------------
patch("Tweak.xm", [
    ('    if (d[@"ArchivePrompt"])  gEnableArchivePrompt = [d[@"ArchivePrompt"] boolValue];',
     '    if (d[@"ArchivePrompt"])  gEnableArchivePrompt = [d[@"ArchivePrompt"] boolValue];\n'
     '    if (d[@"NoZipRename"])    gEnableNoZipRename   = [d[@"NoZipRename"] boolValue];',
     "plist NoZipRename"),

    ('#define OKA_BUILD_TAG @"v1.6.23"',
     '#define OKA_BUILD_TAG @"v1.6.24"', "版本宏"),

    ('//   build.sh 有一条判据查它（buildTagMatch），漏改直接构建失败。',
     '//   v1.6.24：废掉「点压缩包后自动改名成 .zip」（用户反馈 ipa / .uip 都中招）。\n'
     '//     根因（反汇编实证）：Blinker 0x10016b900 处一句 '
     '-[NSFileManager xxxItemAtPath:toPath:error:]，前面在拼 pathExtension，\n'
     '//     后面立刻拼 "Copy and renamed to: "。App 对不识别的扩展名先探测内容\n'
     '//     （mime sniff），认出是压缩包就改名成 .zip 再喂解压器 —— 所以按扩展名\n'
     '//     拦不住，但改名必经 NSFileManager。\n'
     '//     做法：认出「同目录 && 目标 .zip && 源非 zip && 源是文件」签名后，不做\n'
     '//     move/copy，改为 link() 让 .zip 成为同一 inode 的第二个名字：原名保住、\n'
     '//     App 拿 .zip 解压照样读得到、解压后 App 删 .zip 时原名自动存活。\n'
     '//     不直接拦的原因：直接拦会让 App 拿不存在的 .zip 去解压而失败，本地无法\n'
     '//     验证那条路；link 两条路都通。link 失败则退回原 move/copy（gZipRenameFallback）。\n'
     '//   自证：zipRenameSeen / zipRenameLinkOK / zipRenameFallback。\n'
     '//   build.sh 有一条判据查它（buildTagMatch），漏改直接构建失败。',
     "版本史"),
], "Tweak.xm")

# ---------------- build.yml ----------------
patch(".github/workflows/build.yml", [
    ("|| '1.6.23'", "|| '1.6.24'", "CI 版本号"),
], "build.yml")

# ---------------- check-v1619-system.py：新增判据 ----------------
patch("devkit/check-v1619-system.py", [
    ('    # ---- S10 start 自证「直接 start 绕过队列」 ----',
     '''    # ---- S9b v1.6.24 自动改名：必须做真比对且必须用 link ----
    # 拦 rename 的正确形态是「认出签名后 link()，而不是直接 return 假装成功」。
    # 直接拦会让 App 拿一个不存在的 .zip 去解压而失败。
    if not re.search(r"OkaIsAutoZipRename\\(", code):
        bad(K_SYS_BATCH,
            "v1.6.24 找不到 OkaIsAutoZipRename：没有自动改名签名判定，"
            "hook 会对所有 move/copy 生效，必然误伤用户正常的移动与复制。")
    if not re.search(r"if\\s*\\(\\s*s\\s*&&\\s*t\\s*&&\\s*link\\(\\s*s\\s*,\\s*t\\s*\\)\\s*==\\s*0\\s*\\)", code):
        bad(K_SYS_BATCH,
            "认出自动改名后没有走 link()：直接 return YES 假装 move 成功时，"
            "App 会拿一个不存在的 .zip 去解压 → 解压失败。必须 link() 让 "
            ".zip 成为同一 inode 的第二个名字。")
    if "gZipRenameFallback++" not in code:
        bad(K_SYS_BATCH,
            "link 失败没有 gZipRenameFallback 计数：装机时分不清"
            "「没触发」与「触发了但 link 失败退回原名操作」。")

    # ---- S10 start 自证「直接 start 绕过队列」 ----''',
     "S9b 判据"),
], "check-v1619-system.py")

# ---------------- selftest-v1619.py：破坏样本 ----------------
patch("devkit/selftest-v1619.py", [
    ('    # ---- S10 start 旁路自证 ----',
     '''    # ---- S9b v1.6.24 自动改名 ----
    # 退回「直接 return YES 假装成功」：App 拿不存在的 .zip 解压 → 失败
    ("自动改名退回 return YES 假装成功", SYS.K_SYS_BATCH,
     "    if (s && t && link(s, t) == 0) {\\n"
     "        dispatch_sync(OkaSyncQueue(), ^{ gZipRenameLinkOK++; });\\n"
     "        if (out_OK) *out_OK = YES;\\n"
     "        return;\\n"
     "    }",
     "    if (out_OK) *out_OK = YES;\\n"
     "    return;\\n"
     "    if (0) {"),
    # 签名判定整个删掉 → hook 对所有 move/copy 生效，误伤用户正常操作
    ("自动改名删掉签名判定（误伤所有 move/copy）", SYS.K_SYS_BATCH,
     "static BOOL OkaIsAutoZipRename(NSString *src, NSString *dst) {",
     "static BOOL OkaIsAutoZipRename_REMOVED(NSString *src, NSString *dst) {"),
    # link 失败不计数
    ("自动改名 link 失败不计数", SYS.K_SBX_BATCH if hasattr(SYS, 'K_SBX_BATCH') else SYS.K_SYS_BATCH,
     "    dispatch_sync(OkaSyncQueue(), ^{ gZipRenameFallback++; });\\n}",
     "    /* 不计数 */\\n}"),

    # ---- S10 start 旁路自证 ----''',
     "S9b 样本"),

    ('    SYS.K_SYS_STARTSELF, SYS.K_SYS_XFER, SYS.K_SYS_ARC,',
     '    SYS.K_SYS_BATCH,\n    SYS.K_SYS_STARTSELF, SYS.K_SYS_XFER, SYS.K_SYS_ARC,',
     "覆盖列表"),
], "selftest-v1619.py")

print("全部完成")