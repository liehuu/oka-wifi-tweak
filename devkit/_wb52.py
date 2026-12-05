#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""v1.6.52：顶层直接包装 _reload + 角标实时刷新 + 版本号占位符。"""
import ast
import io
import subprocess
import sys

L = chr(10)
P = "web/oka-wifi.js"
d = io.open(P, encoding="utf-8", newline="").read()


def rep(old, new, tag, cnt=1):
    global d
    n = d.count(old)
    print("  %-26s 命中 %d 次" % (tag, n))
    if n != cnt:
        sys.stderr.write("✗ %s 期望 %d 次\n" % (tag, cnt))
        raise SystemExit(1)
    d = d.replace(old, new, cnt)
    print("  OK")


# ① 顶层直接包装
print("=== ① 顶层包装 _reload ===")
rep('''    invalidateSearchIndex();
    wrapOrigReload();''',
    '''    invalidateSearchIndex();
    wrapOrigReload();  // v1.6.52 兜底：顶层那次万一没成功，这里再试''',
    "reload 内保留")

rep("  mountSearchBox();",
    "  mountSearchBox();" + L + L
    + "  // 必须在顶层直接调，不能只在 reload() 里调。v1.6.51 及以前就栽在这：" + L
    + "  //   reload() 是插件自己的函数，原版删除成功后走 window._reload，" + L
    + "  //   另一条路 —— 放在 reload() 里等于只在会被调用的那条路上试着挂，" + L
    + "  //   用户触发的那条永远不经过它，于是一次都没启动。" + L
    + "  //   角标 _reload=exists / reload-wrapped=NO 正是这个：原版函数在，" + L
    + "  //   我们没包上。v1.6.52 起顶层立刻调，并靠轮询兜住原版晚赋值的时序。" + L
    + "  wrapOrigReload();",
    "顶层调用")

# ② 角标实时刷新
print("=== ② 角标实时刷新 ===")
rep("  okaDiag.show();",
    "  okaDiag.show();" + L
    + "  // v1.6.52：改成实时刷新。旧版是一次性快照 —— reload-wrapped 要到" + L
    + "  //   wrapOrigReload 成功后才变 yes，而角标在 IIFE 顶层已读过一次，" + L
    + "  //   用户看到的 NO 可能只是拍得早。每 2 秒重算才有诊断意义。" + L
    + "  setInterval(function () { okaDiag.show(); }, 2000);",
    "角标刷新")

# ③ 版本号：加一个常量，由 gen-webassets 替换
print("=== ③ 版本号占位符 ===")
rep("  var OKA_BUILD_TAG = '';",
    "  // v1.6.52：由 gen-webassets.py 在生成 dylib 资源时替换成真实版本号。" + L
    + "  //   不再依赖 window.OKA_BUILD_TAG 桥接 —— 那条路三轮没通，而我验产物" + L
    + "  //   用的是编译后字节序，不等于运行执行序。" + L
    + "  var OKA_BUILD_TAG = '__OKA_BUILD_TAG__';",
    "版本常量")

io.open(P, "w", encoding="utf-8", newline="").write(d)
r = subprocess.run(["node", "--check", P], capture_output=True, text=True)
if r.returncode != 0:
    sys.stderr.write("X JS 语法错：%s\n" % r.stderr[:400])
    raise SystemExit(1)
print("✓ node --check 通过")