# -*- coding: utf-8 -*-
# v1.6.17：补 hook handleArchiveAction:（点压缩包的真实入口）+ prominentFile 快照
import io, sys
P = "Tweak.xm"
src = io.open(P, encoding="utf-8").read()
orig = src

def rep(anchor, new, why):
    global src
    n = src.count(anchor)
    assert n == 1, "anchor count %d != 1: %s" % (n, why)
    src = src.replace(anchor, new)

# ---- 1. 版本历史追加 v1.6.17 段 ----
rep("//        用户显式删除（handleDeleteAction:/fileDeleteAction:）优先，撤保护。\n",
    "//        用户显式删除（handleDeleteAction:/fileDeleteAction:）优先，撤保护。\n"
    "//   v1.6.17：修 v1.6.16 的真机实测缺口——「点 ipa / zip 文件」走的不是\n"
    "//     更多菜单里的解压项，而是 -[FBC handleArchiveAction:]（点文件行的\n"
    "//     归档总入口），v1.6.16 没 hook 它，于是点压缩包照旧直解压、照旧删\n"
    "//     原件（keep-set 里没有路径，删除三通道无奇可拦）。本版补上该钩，\n"
    "//     并用 ivar prominentFile（点文件行时 App 写的当前文件，offset 16）\n"
    "//     做快照——原来只快照 currentFileWithMoreAction（更多菜单 ivar），\n"
    "//     这条路根本没有它。\n",
    "history")

# ---- 2. 版本号 ----
rep('#define OKA_BUILD_TAG @"v1.6.16"', '#define OKA_BUILD_TAG @"v1.6.17"', "buildtag")

# ---- 3. 功能二注释头：入口清单 + 原文件身份 ----
rep("""//   FilesPathSelectionCordinator（选完目录后的动作）：
//     -[FSC fileExtractToAction:]           v24@0:8@16
//   原文件身份：FBC 的 ivar currentFileWithMoreAction（ivars 表第 66 项里
//   实测存在），打开"更多"菜单时（beginToShowMoreViewOptionsAction）快照。""",
    """//   FilesPathSelectionCordinator（选完目录后的动作）：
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
//   这个形态，所以 v1.6.17 补钩子 + 补 ivar，两件事都不可少。""",
    "entrance doc")

# ---- 4. 快照函数 + archive 钩子（插在 my_showMoreOptions 之后） ----
rep("""static void my_showMoreOptions(id self, SEL _cmd) {
    orig_showMoreOptions(self, _cmd);
    NSString *p = OkaPathFromFileObject(OkaReadIvar(self, "currentFileWithMoreAction"));
    if (p.length) gOkaMoreFilePath = p;
}
""",
    """static void my_showMoreOptions(id self, SEL _cmd) {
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
""",
    "archive hook")

# ---- 5. 注册：gEnableArchivePrompt 块内加 handleArchiveAction: ----
rep("""                if (gEnableArchivePrompt) {
                    HookInstanceMethod(fbc16,
                                       NSSelectorFromString(@"handleExtractHereAction:"),""",
    """                if (gEnableArchivePrompt) {
                    // 点压缩包的总入口（v1.6.17 补；v1.6.16 漏了它，用户
                    // 点 ipa/zip 直解压直删就是这条路没被拦）
                    HookInstanceMethod(fbc16,
                                       NSSelectorFromString(@"handleArchiveAction:"),
                                       (IMP)my_archive, (void **)&orig_archive,
                                       "-[FilesBrowserController handleArchiveAction:]");

                    HookInstanceMethod(fbc16,
                                       NSSelectorFromString(@"handleExtractHereAction:"),""",
    "register")

# ---- 6. 自证注释更新（函数体不变，只更新字段说明文字所在处无键变化） ----
rep("//  六、v1.6.16 用户增强二：解压先问 + 保留原文件",
    "//  六、v1.6.16 起用户增强二：解压先问 + 保留原文件（v1.6.17 补点文件入口）",
    "section title")

io.open(P, "w", encoding="utf-8", newline="").write(src)
assert src != orig, "no change"
print("OK: Tweak.xm patched")