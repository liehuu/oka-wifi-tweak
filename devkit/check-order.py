#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""顺序守卫：检查每个函数/全局的**首次出现**是否早于其定义。

为什么需要：本工程已连续三次栽在「新代码写在文件后部、却被靠前部位的
读取点使用」上：
  · v1.6.18 裸 id→void* cast（dli_sbase 成员名）
  · v1.6.20 orig_avSetCategory 缺前向声明（C99 三条同源 error）
  · v1.6.24 gEnableNoZipRename 声明在 3676 行、LoadPrefs 在 373 行就用
本机没有 clang，静态闸门看不出来，只有 CI 能暴露 —— 这个守卫就是要在
推送前就地发现它。

判据（对 C/ObjC 足够，不追求完整编译器）：
  · 变量定义：`static <类型> <名> [= ...];`（行内不以 ( 结尾）
  · 函数定义：`static <类型> <名>(...) {`（首行以 { 结尾，或多行到 {）
  · typedef：`typedef ... <名>;`
  · 首次使用：上面任一名以「不是定义行」的形式出现
  · 若首次使用行号 < 定义行号 → 报
排除：
  · 明显不是标识符的通用词（if/else/return/for/while/BOOL/id/void/...）
  · 字符串/注释内（已用 strip_comments 剥掉）
  · 结构成员访问 `.name` / `->name`（ObjC 里少，本工程基本不用 → 但 C 的
    struct 成员解引用要排除，否则误报一片）
"""
import importlib.util
import re
import sys

P = "Tweak.xm"
STOP = set("""
if else for while switch case default return break continue sizeof typedef static
const unsigned signed int char short long float double void BOOL id SEL Class IMP
self _cmd NULL nil YES NO true false instancetype NSError NSString NSURL
""".split())

DEF_VAR = re.compile(r"^static\s+[A-Za-z_][\w\s\*]*?\b([A-Za-z_]\w*)\s*(?:=|;|\[)")
DEF_FN = re.compile(r"^static\s+[A-Za-z_][\w\s\*]*?\b([A-Za-z_]\w*)\s*\([^;]*$")
DEF_TYPEDEF = re.compile(r"^typedef\s+.*?\b([A-Za-z_]\w*)\s*;")


def main():
    spec = importlib.util.spec_from_file_location("cn", "devkit/check-nolog.py")
    m = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(m)
    raw = open(P, encoding="utf-8").read()
    code = m.strip_comments(raw)
    lines = code.split("\n")

    # 1) 收集定义（行号 + 名字 + 种类）
    defs = {}
    pend_fn = None
    for i, l in enumerate(lines, 1):
        mtd = DEF_TYPEDEF.match(l)
        if mtd and mtd.group(1) not in STOP:
            defs.setdefault(mtd.group(1), (i, "typedef"))
            continue
        mv = DEF_VAR.match(l)
        if mv and mv.group(1) not in STOP:
            defs.setdefault(mv.group(1), (i, "var"))
            continue
        mf = DEF_FN.match(l)
        if mf and mf.group(1) not in STOP:
            pend_fn = (mf.group(1), i, "fn")
            continue
        if pend_fn and l.rstrip().endswith("{"):
            defs.setdefault(pend_fn[0], (pend_fn[1], pend_fn[2]))
            pend_fn = None

    # 2) 找每个名字的首次**真使用**（跳过定义自身行）
    #    前向声明不算使用：形态是 static <类型> <名>(...); （以 ; 结尾且整行
    #    没有 {），那是合法的提前声明。不排掉它就会把每一个前向声明都报成
    #    使用早于定义 —— 假 FAIL 比漏报更能把人带偏。
    bad = []
    for name, (dline, kind) in defs.items():
        pat = re.compile(r"(?<![\w.>-])" + re.escape(name) + r"(?![\w])")
        for i, l in enumerate(lines, 1):
            if i == dline:
                continue
            if not pat.search(l):
                continue
            st = l.strip()
            is_fwd = (st.endswith(";") and "{" not in st
                      and ("static" in st or "extern" in st))
            if (not is_fwd) and i < dline:
                bad.append((name, kind, i, dline, st[:70]))
            break

    print("定义总数：%d" % len(defs))
    if not bad:
        print("✓ 未发现「首次使用早于定义」")
        return 0
    print("✗ %d 处首次使用早于定义：" % len(bad))
    for name, kind, uline, dline, txt in bad:
        print("   %-30s %-8s 用于第 %d 行，定义在第 %d 行" % (name, kind, uline, dline))
        print("       使用处: %s" % txt)
    return 1


if __name__ == "__main__":
    sys.exit(main())