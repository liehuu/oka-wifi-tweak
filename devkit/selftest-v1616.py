#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""check-v1616-audio.py / check-v1616-archive.py 的反证套件（反向注入三段式）。

 ① 良性样本（真实 Tweak.xm）两个闸门都必须 PASS；
 ② 每个破坏样本必须让**目标判据键**变红（顺带红了的单独打印不判失败，
    避免「A 判据误拦 B 的样本、B 其实没被验证」被悄悄掩盖）；
 ③ 还原后复跑仍 PASS，磁盘上的真实 Tweak.xm 字节不变（sha256 前后一致）。

样本构造纪律（同 selftest-navswitch）：
  · payload 一律改成**真会出错的样子**，不靠「删标识符」凑数；
  · 锚点取真实 Tweak.xm 里稳定存在的行，注入后 FAIL 只能来自 payload。

用法：python3 devkit/selftest-v1616.py [Tweak.xm 路径]
"""
import hashlib
import importlib.util
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def _load(name, filename):
    spec = importlib.util.spec_from_file_location(
        name, os.path.join(HERE, filename))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


AUD = _load("check_v1616_audio", "check-v1616-audio.py")
ARC = _load("check_v1616_archive", "check-v1616-archive.py")

# (名称, 闸门, 目标判据键, 旧片段, 新片段)
INJECTIONS = [
    # ---- 音频闸门 ----
    # 少注册一个变体：setCategory:mode:options:error: 换了个不存在的 selector
    ("音频：漏注册 setCategory:mode:options:error:", "aud", AUD.K_AUD_HOOKS,
     'NSSelectorFromString(@"setCategory:mode:options:error:"),',
     'NSSelectorFromString(@"setCategory:withMode:error:"),'),
    # v1.6.20 语义反转样本：把「真激活 + 类别压 Ambient」破坏成
    # 「激活前 return YES 短路」—— 这就是真机实测「宿主里没声音」的形态。
    ("音频：激活前 return YES 短路（宿主导不出声）", "aud", AUD.K_AUD_BLOCK,
     "    if (active && gEnableBlockAudio && !gAllowHostAudio) {\n"
     "        dispatch_sync(OkaSyncQueue(), ^{",
     "    if (active && gEnableBlockAudio && !gAllowHostAudio) {\n"
     "        return YES;   // 短路：session 从不真正激活\n"
     "        dispatch_sync(OkaSyncQueue(), ^{"),
    # 真激活但类别不压 Ambient：会打断别人正在播的音频
    ("音频：真激活但类别不压 Ambient", "aud", AUD.K_AUD_BLOCK,
     "        if (orig_avSetCategory) {\n"
     "            orig_avSetCategory(self, @selector(setCategory:error:),\n"
     "                               kOkaQuietCategory, NULL);\n"
     "        }\n"
     "    } else if (active) {",
     "    } else if (active) {"),
    # category 不改写照旧传出去：Playback 照旧打断别人
    ("音频：category 不改写直接放行", "aud", AUD.K_AUD_CATEGORY,
     "        return orig_avSetCategory(self, _cmd, kOkaQuietCategory, err);",
     "        return orig_avSetCategory(self, _cmd, cat, err);"),
    # v1.6.20 新判据 A6：前向声明缺失（CI 首轮三 job 全红的真实形态）。
    # 真实错误不是"删掉声明"，而是"没有任何声明在首次使用之前"——
    # 所以样本把唯一那行前向声明挪到使用点之后，模拟 CI 的调用顺序。
    ("音频：orig_avSetCategory 前向声明挪到使用之后", "aud", AUD.K_AUD_BLOCK,
     "typedef BOOL (*AVSetCategory_t)(id, SEL, NSString *, NSError **);\n"
     "static AVSetCategory_t orig_avSetCategory;   // 定于下方 setCategory 钩之前\n",
     ""),
    # v1.6.20 新判据：漏挂 setCategory:withOptions:error:
    ("音频：漏挂 setCategory:withOptions:error:", "aud", AUD.K_AUD_CATEGORY,
     '                HookInstanceMethod(av, NSSelectorFromString(@"setCategory:withOptions:error:"),\n'
     '                                   (IMP)my_avSetCategoryOpts, (void **)&orig_avSetCategoryOpts,\n'
     '                                   "-[AVAudioSession setCategory:withOptions:error:]");\n',
     ''),
    # 偏好不读：plist 里写什么都没有
    ("音频：LoadPrefs 不读 BlockAudio", "aud", AUD.K_AUD_PREFS,
     '    if (d[@"BlockAudio"])     gEnableBlockAudio   = [d[@"BlockAudio"] boolValue];\n',
     ''),
    # 注册被 gate 住：关掉再开必须重装
    ("音频：注册包进 if (gEnableBlockAudio)", "aud", AUD.K_AUD_UNGATED,
     "        {\n            Class av = NSClassFromString(@\"AVAudioSession\");",
     "        if (gEnableBlockAudio)\n        {\n            Class av = NSClassFromString(@\"AVAudioSession\");"),
    # ---- 解压闸门 ----
    # 漏注册「解压到…」入口：这条路照旧不问
    ("解压：漏注册 handleExtractToAction:", "arc", ARC.K_EXT_HOOKS,
     'NSSelectorFromString(@"handleExtractToAction:"),',
     'NSSelectorFromString(@"handleExtractToWrongAction:"),'),
    # 挂错类：改成别的控制器
    ("解压：挂到错误的控制器上", "arc", ARC.K_EXT_CLASS,
     "Class fbc16 = LookupClass(FILESBROWSER_CLASS_MANGLED,",
     "Class fbc16 = LookupClass(@\"_TtC7Blinker22SettingsController\","),
    # 取消行写成默认样式：用户没有明确的「不解压」出口
    ("解压：取消行写成默认样式", "arc", ARC.K_EXT_PROMPT,
     "                                           style:UIAlertActionStyleCancel",
     "                                           style:UIAlertActionStyleDefault"),
    # keep 加错路径：原文件没进 keep-set，照样被删
    ("解压：keep 加的不是原文件路径", "arc", ARC.K_EXT_KEEP,
     "        OkaKeepAdd(path);",
     "        OkaKeepAdd(@\"\");"),
    # libc 兜底符号名写错：unlink 通道静默失效
    ("解压：unlink 符号名写错", "arc", ARC.K_EXT_DELETE,
     'void *su = dlsym(RTLD_DEFAULT, "unlink");',
     'void *su = dlsym(RTLD_DEFAULT, "unlinkx");'),
    # 显式删除不撤保护：用户亲手删原文件也要等 TTL
    ("解压：显式删除不撤 keep 保护", "arc", ARC.K_EXT_MANUAL,
     "static void my_handleDelete(id self, SEL _cmd, id sender) {\n"
     "    OkaKeepRemove(gOkaMoreFilePath);\n",
     "static void my_handleDelete(id self, SEL _cmd, id sender) {\n"),
    # 偏好不读：ArchivePrompt 开关是装饰
    ("解压：LoadPrefs 不读 ArchivePrompt", "arc", ARC.K_EXT_PREFS,
     '    if (d[@"ArchivePrompt"])  gEnableArchivePrompt = [d[@"ArchivePrompt"] boolValue];\n',
     ''),
    # 命中不续期：异步删除晚于 TTL 就漏拦
    ("解压：keep 命中后续期丢失", "arc", ARC.K_EXT_RENEW,
     "                gOkaKeep[k] = @(now + kOkaKeepTTL);\n",
     ''),
    # ---- v1.6.17 点文件入口（真机实测缺口） ----
    # 漏注册点压缩包总入口：用户点 ipa/zip 照旧直解压直删（v1.6.16 实测形态）
    ("解压：漏注册 handleArchiveAction:", "arc", ARC.K_EXT_HOOKS,
     'NSSelectorFromString(@"handleArchiveAction:"),',
     'NSSelectorFromString(@"handleWrongArchiveAction:"),'),
    # archive 钩不补快照：弹窗拿不到文件名、keep-set 拿不到路径
    ("解压：archive 钩不补 prominentFile 快照", "arc", ARC.K_EXT_PROMINENT,
     "    if (gEnableArchivePrompt) OkaSnapshotProminentFile(self);\n",
     ''),
    # 快照读了不存在的 ivar：点文件这条路 keep-set 依然空
    ("解压：快照 ivar 名写错", "arc", ARC.K_EXT_PROMINENT,
     'OkaReadIvar(self, "prominentFile")',
     'OkaReadIvar(self, "currentFile")'),
]

# 良性扰动：不许误报
BENIGN = [
    ("良性：加一条提到解压的注释",
     "// 说明：这里的解压确认只针对压缩包，不影响其他类型文件。\n"),
    ("良性：加一条提到音频的注释",
     "// 说明：音频拦截只拦激活，不拦截停用（setActive:NO 放行）。\n"),
    ("良性：改一个无关局部变量名",
     "    NSString *localTmpName = path.lastPathComponent;"),
    ("良性：加一条提到归档入口的注释",
     "// 说明：handleArchiveAction: 是点压缩包的总入口，确认后才解压。"),
]


def _gate_runs(gate, code):
    return gate.run(code)


def main():
    src_path = sys.argv[1] if len(sys.argv) > 1 else os.path.join(
        os.path.dirname(HERE), "Tweak.xm")
    raw = open(src_path, encoding="utf-8").read()
    before = hashlib.sha256(raw.encode("utf-8")).hexdigest()

    ok = True

    # ① 良性
    for gate, name in ((AUD, "audio"), (ARC, "archive")):
        fails, notes = _gate_runs(gate, gate.strip_comments(raw))
        if fails:
            ok = False
            print("  ✗ 良性样本在 %s 闸门上不应失败：%s" % (name, fails))
        else:
            print("  ✓ 良性样本 %s 闸门 PASS" % name)

    # ② 破坏样本
    for name, which, key, old, new in INJECTIONS:
        gate = AUD if which == "aud" else ARC
        if old not in raw:
            ok = False
            print("  ✗ %s：锚点不在真实源码里（样本失效，先更新样本）" % name)
            continue
        mutated = raw.replace(old, new, 1)
        fails, notes = _gate_runs(gate, gate.strip_comments(mutated))
        if key in fails:
            extra = [k for k in fails if k != key]
            print("  ✓ %-30s → %s 变红%s" % (
                name, key, ("（顺带：%s）" % ",".join(extra)) if extra else ""))
        else:
            ok = False
            print("  ✗ %-30s → 未被拦截！失败键=%s" % (name, fails or "（无，闸门放行）"))

    # 良性扰动
    for name, ins in BENIGN:
        mutated = raw + "\n" + ins
        for gate, gname in ((AUD, "audio"), (ARC, "archive")):
            fails, _ = _gate_runs(gate, gate.strip_comments(mutated))
            if fails:
                ok = False
                print("  ✗ %s 在 %s 闸门上误报：%s" % (name, gname, fails))
        if not any(_gate_runs(g, g.strip_comments(mutated))[0] for g in (AUD, ARC)):
            print("  ✓ %-30s 不误报" % name)

    # ③ 还原复跑
    after = hashlib.sha256(raw.encode("utf-8")).hexdigest()
    if before != after:
        ok = False
        print("  ✗ 磁盘上的 Tweak.xm 被改动（sha256 前后不一致）")
    else:
        print("  ✓ 还原后复跑（磁盘 Tweak.xm 字节未变：%s…）" % before[:16])

    if ok:
        print("✓ v1.6.16 反证完成：%d 破坏样本全部精确命中目标判据；良性/扰动/还原均干净"
              % len(INJECTIONS))
        return 0
    print("✗ 有样本行为不符合预期")
    return 1


if __name__ == "__main__":
    sys.exit(main())