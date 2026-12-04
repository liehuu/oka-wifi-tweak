#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.22：按「行级花括号配对」精确切除函数（不按字符位置，避免偏移）。

上一版教训：在 strip_comments 后的文本上算字符位置、却用它去切原文 ——
注释被剥掉后长度变了，位置全错，删出来的首行是 `UILabel *_label;` 这种
完全无关的内容。本版改成**纯行索引**：
  1. 用 `static <类型> <名字>(` 正则找到定义所在的行
  2. 从该行起逐行数 { }（每行先剥掉行内字符串与 // 注释，但**不改变行数**）
  3. 配平即止 → 删除 [起, 止] 这一整段行
  4. 顺带删掉紧贴其上的连续注释行
每删一个函数都打印"首行/末行"，人工可核。
"""
import hashlib
import re
import sys

P = "Tweak.xm"


def strip_line(s):
    """剥掉一行里的字符串与 // 注释，**不改变行数**（用于数括号）。"""
    out, i, n = [], 0, len(s)
    while i < n:
        c = s[i]
        if c == '"':
            i += 1
            while i < n:
                if s[i] == "\\":
                    i += 2; continue
                if s[i] == '"':
                    i += 1; break
                i += 1
            continue
        if c == "/" and i + 1 < n and s[i + 1] == "/":
            break
        out.append(c); i += 1
    return "".join(out)


def find_fn_line(lines, name):
    """返回函数定义的起始行索引（0-based），找不到返回 None。"""
    pat = re.compile(r"^[ \t]*static\s+[\w\s\*]*?\b%s\s*\(" % re.escape(name))
    hits = [i for i, l in enumerate(lines) if pat.match(l)]
    return hits[0] if len(hits) == 1 else (hits[0] if hits else None)


def fn_end_line(lines, start):
    """从 start 行起配平花括号，返回闭合行索引（0-based）。"""
    depth = 0
    seen_open = False
    for i in range(start, len(lines)):
        code = strip_line(lines[i])
        for ch in code:
            if ch == "{":
                depth += 1; seen_open = True
            elif ch == "}":
                depth -= 1
                if seen_open and depth == 0:
                    return i
    return None


def cut_fn(lines, name):
    s = find_fn_line(lines, name)
    if s is None:
        return None
    e = fn_end_line(lines, s)
    if e is None:
        return None
    # 往上吃紧贴的注释行 / 空行
    top = s
    while top > 0 and (lines[top - 1].strip().startswith("//")
                       or lines[top - 1].strip() == ""):
        top -= 1
    seg = lines[top:e + 1]
    del lines[top:e + 1]
    return {"name": name, "n": len(seg),
            "first": seg[0][:70] if seg else "",
            "last": seg[-1][:70] if seg else ""}


def cut_one_line(lines, needle):
    hits = [i for i, l in enumerate(lines) if needle in l]
    if len(hits) != 1:
        return None, len(hits)
    seg = lines.pop(hits[0])
    return seg, 1


def main():
    raw = open(P, encoding="utf-8").read()
    before = hashlib.sha256(raw.encode("utf-8")).hexdigest()
    lines = raw.split("\n")
    total = 0
    fails = []

    FUNCS = [
        "OkaKeepPruneLocked", "OkaKeepAdd", "OkaKeepRemove", "OkaKeepHit",
        "OkaKeepLiveCount", "OkaLooksLikeArchivePath", "OkaGuardShouldBlock",
        "OkaNoteUserDelete", "OkaForceNoUnlink", "OkaStompAutoUnlink",
        "my_nsfm_removePath", "my_nsfm_removeURL", "my_unlink", "my_unlinkat",
        "my_removefile", "my_removefileat", "my_handleDelete", "my_fileDelete",
    ]
    print("=== 函数级切除 ===")
    for fn in FUNCS:
        r = cut_fn(lines, fn)
        if r is None:
            fails.append("未找到: " + fn)
            print("  ✗ %s" % fn)
        else:
            total += r["n"]
            print("  ✓ %-22s %3d 行  首: %-46s 末: %s"
                  % (fn, r["n"], r["first"], r["last"][:40]))

    LINES = [
        "static NSMutableDictionary *gOkaKeep = nil;",
        "static const NSTimeInterval kOkaKeepTTL",
        "static const NSTimeInterval kOkaGuardWindow",
        "static const NSTimeInterval kOkaBypassTTL",
        "static NSString *const kOkaAutoUnlinkKey",
        "static BOOL gOkaAutoUnlinkStomped = NO;",
        "static BOOL gOkaAutoUnlinkWasOn  = NO;",
        "static NSTimeInterval gOkaDeletionGuardUntil = -1e9;",
        "static NSString *gOkaUserDeleteBypass = nil;",
        "static NSTimeInterval gOkaBypassAt = -1e9;",
        "static NSInteger gKeepHitCount",
        "static NSInteger gGuardHitCount",
        "static NSInteger gEngUnlinkSeenCount",
        "static NSInteger gEngUnlinkOffCount",
        "static NSInteger gDelCallCount",
        "static NSInteger gDelHitCount",
        "static BOOL gEnableKeepArchive",
        'if (d[@"KeepArchive"])    gEnableKeepArchive',
        "OkaKeepAdd(path);",
        "OkaKeepAdd(cur);",
        "if (p.length) OkaKeepAdd(p);",
        "if (p.length) { OkaKeepAdd(p); gOkaMoreFilePath = p; }",
        "if (gEnableKeepArchive) OkaStompAutoUnlink();",
        "if (gEnableKeepArchive) OkaForceNoUnlink(self);",
        "gOkaDeletionGuardUntil = now + kOkaGuardWindow;",
        "            gOkaDeletionGuardUntil =",
    ]
    print()
    print("=== 单行切除 ===")
    for nd in LINES:
        seg, cnt = cut_one_line(lines, nd)
        if seg is None:
            fails.append("唯一性失败(%d): %s" % (cnt, nd[:50]))
            print("  ✗ %d 处: %s" % (cnt, nd[:60]))
        else:
            total += 1
            print("  ✓ %-56s | %s" % (nd[:54], seg.strip()[:54]))

    out = "\n".join(lines)
    open(P, "w", encoding="utf-8", newline="").write(out)
    print()
    print("共删 %d 行；行数 %d → %d" % (total, len(raw.split("\n")), len(lines)))
    print("sha256 %s → %s" % (before[:16],
                              hashlib.sha256(out.encode("utf-8")).hexdigest()[:16]))
    if fails:
        print("⚠ 未完成 %d 项：" % len(fails))
        for f in fails:
            print("   -", f)
    return 0 if not fails else 2


if __name__ == "__main__":
    sys.exit(main())
