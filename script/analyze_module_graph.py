#!/usr/bin/env python3
"""OneBoardKit 单 target 内部模块依赖矩阵（业务模块级 + 模块内分层）。

用法：python3 script/analyze_module_graph.py
输出：终端摘要 + .build-work/module-graph.json（供后续解环复测对比）

同 target 没有 import，只能按「符号归属」反推：
1. 一次遍历 sources，按最长前缀归属到业务模块（Modules/TextTools）与分层（Views/Services/…）。
2. 收集顶层类型声明，同名多处声明的符号丢弃（7 个以内可人工核）。
3. 引用判定不只看「标识符出现」，还要求类型用法上下文（`Sym(`、`Sym.`、`: Sym`、`[Sym]`、`Sym<`），
   并排除 SwiftUI/Foundation 的泛用名，避免 `Event`、`State` 这类局部变量制造假边。
4. 图上跑 Tarjan，输出真实强连通分量。
"""
import os
import re
import json
import collections

ROOT = os.path.join(
    os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "OneBoard"
)
DIRS = ["App", "Core/Database", "Core/Theme", "Shared", "Modules"]
EXCLUDED = {"Modules/AIModels/ProxyRuntime", "Modules/NetworkCapture/Runtime"}

DECL = re.compile(
    r"^\s*(?:@[A-Za-z_]+\s+|public\s+|internal\s+|private\s+|fileprivate\s+|final\s+|open\s+|"
    r"indirect\s+|nonisolated\s+)*(struct|enum|class|actor|protocol|extension)\s+([A-Z][A-Za-z0-9_]*)"
)
# 泛用名：即便唯一声明，也容易与局部变量、系统类型混淆
GENERIC = {
    "Event", "State", "Mode", "Item", "Action", "Style", "Theme", "Metrics", "Options",
    "Config", "Context", "Result", "Message", "Session", "Route", "Task", "Request",
    "Response", "Payload", "Error", "Status", "Kind", "Type", "Info", "Data", "Value",
    "Node", "Edge", "Block", "Row", "Column", "Cell", "Field", "Entry", "Record", "Snapshot",
}


def business_unit(rel):
    parts = rel.split("/")
    if parts[0] == "Modules":
        return "Modules/" + parts[1] if len(parts) > 1 else None
    if parts[0] == "Shared":
        return "Shared/" + parts[1] if len(parts) > 1 else "Shared"
    if parts[0] == "App":
        return "App"
    if parts[0] == "Core":
        return "Core/" + parts[1] if len(parts) > 1 else "Core"
    return None


def layer(rel):
    parts = rel.split("/")
    if parts[0] in ("Modules", "Shared") and len(parts) >= 3:
        return parts[2]
    return ""


collected = []
for root in DIRS:
    for dirpath, _, names in os.walk(os.path.join(ROOT, root)):
        for name in names:
            if not name.endswith(".swift"):
                continue
            rel = os.path.relpath(os.path.join(dirpath, name), ROOT)
            if any(rel == ex or rel.startswith(ex + "/") for ex in EXCLUDED):
                continue
            bu = business_unit(rel)
            if bu:
                collected.append((rel, bu, layer(rel)))

files = {}
decls = collections.defaultdict(set)
loc = collections.Counter()
file_count = collections.Counter()

for rel, bu, layer_name in collected:
    try:
        text = open(os.path.join(ROOT, rel), encoding="utf-8").read()
    except Exception:
        continue
    loc[bu] += len(text.splitlines())
    file_count[bu] += 1
    code = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    code = re.sub(r"//[^\n]*", " ", code)
    files[rel] = (bu, code)
    for line in text.splitlines():
        m = DECL.match(line)
        if m and m.group(1) != "extension":
            decls[m.group(2)].add(bu)

unique_sym = {
    s: next(iter(o))
    for s, o in decls.items()
    if len(o) == 1 and s not in GENERIC and len(s) >= 5
}
conflicts = {s: sorted(o) for s, o in decls.items() if len(o) > 1}

usage = {
    sym: re.compile(
        r"(?:\b" + re.escape(sym) + r"\s*[({<.]"          # Sym( Sym{ Sym< Sym.
        r"|:\s*" + re.escape(sym) + r"\b"                 # : Sym
        r"|\[\s*" + re.escape(sym) + r"\b"                # [Sym]
        r"|->\s*" + re.escape(sym) + r"\b)"               # -> Sym
    )
    for sym in unique_sym
}

edges = collections.Counter()
edge_syms = collections.defaultdict(set)
for rel, (bu, code) in files.items():
    for sym, owner in unique_sym.items():
        if owner != bu and usage[sym].search(code):
            edges[(bu, owner)] += 1
            edge_syms[(bu, owner)].add(sym)

graph = collections.defaultdict(set)
for (a, b) in edges:
    graph[a].add(b)

index, low, onstack, stack, sccs = {}, {}, set(), [], []
counter = [0]


def strongconnect(v):
    index[v] = low[v] = counter[0]
    counter[0] += 1
    stack.append(v)
    onstack.add(v)
    for w in graph[v]:
        if w not in index:
            strongconnect(w)
            low[v] = min(low[v], low[w])
        elif w in onstack:
            low[v] = min(low[v], index[w])
    if low[v] == index[v]:
        comp = []
        while True:
            w = stack.pop()
            onstack.discard(w)
            comp.append(w)
            if w == v:
                break
        sccs.append(sorted(comp))


UNITS = sorted({bu for _, bu, _ in collected})
for u in UNITS:
    if u not in index:
        strongconnect(u)

cycles = [c for c in sccs if len(c) > 1]
out_deg = collections.Counter()
in_deg = collections.Counter()
for (a, b) in edges:
    out_deg[a] += 1
    in_deg[b] += 1

print(f"业务模块 {len(UNITS)} 个，文件 {len(files)} 个，行 {sum(loc.values())}")
print(f"可用符号 {len(unique_sym)}，同名冲突 {len(conflicts)}，依赖边 {len(edges)}")
print("\n== 循环依赖（强连通分量） ==")
if not cycles:
    print("无")
for comp in cycles:
    internal = sum(edges[(a, b)] for a in comp for b in comp if a != b)
    print("  [" + ", ".join(comp) + f"]  组内引用 {internal} 次")

print("\n== 模块规模与连接度（按被依赖数排序） ==")
for u, f, l, o, i in sorted(
    [(u, file_count[u], loc[u], out_deg[u], in_deg[u]) for u in UNITS],
    key=lambda r: (-r[4], r[3], r[0]),
):
    print(f"{u:28s} 文件 {f:3d} 行 {l:6d} 依赖 {o:2d} 被 {i:2d} 依赖")

print("\n== 依赖明细（from -> to: 次数 / 符号数） ==")
for u in UNITS:
    ups = sorted(((b, c) for (a, b), c in edges.items() if a == u), key=lambda x: -x[1])
    if ups:
        print(f"{u:28s} -> " + ", ".join(f"{b}({c})" for b, c in ups))

print("\n== 只被 Shared/MenuBar、App 反向依赖的模块（拆分必须先定接口） ==")
for u in UNITS:
    if not u.startswith("Modules/"):
        continue
    rev = [a for (a, b) in edges if b == u and a in ("Shared/MenuBar", "App")]
    if rev:
        print(f"  {u:28s} <- {', '.join(rev)}")

print("\n== 叶子候选：Modules 里出边最少 ==")
for u, o, i in sorted(
    [(u, out_deg[u], in_deg[u]) for u in UNITS if u.startswith("Modules/")],
    key=lambda r: (r[1], -r[2]),
)[:8]:
    print(f"{u:28s} 出 {o:2d} 入 {i:2d}")

print(f"\n同名冲突 {len(conflicts)} 个：" + ", ".join(sorted(conflicts)[:15]))

os.makedirs(os.path.join(os.path.dirname(ROOT), ".build-work"), exist_ok=True)
json.dump(
    {
        "units": UNITS,
        "files": {u: file_count[u] for u in UNITS},
        "loc": {u: loc[u] for u in UNITS},
        "edges": {f"{a}|{b}": c for (a, b), c in edges.items()},
        "edgeSyms": {f"{a}|{b}": sorted(v) for (a, b), v in edge_syms.items()},
        "cycles": cycles,
        "conflicts": conflicts,
    },
    open(os.path.join(os.path.dirname(ROOT), ".build-work", "module-graph.json"), "w"),
    ensure_ascii=False,
    indent=1,
)
