"""把合併好的上游原樣印成 Lua 表，給離線測試當假引擎的底稿（scripts/test_vehicle_fixes.lua 用）。

python scripts/partscan/export_lua.py <清單> <車,車…> <配方,配方…> <範本,範本…>     名稱都不寫 `Base.`
輸出 return { vehicles = {名稱 = {seats, areas, parts}}, templates = {名稱 = 零件表}, recipes = {名稱 = {產物行…}}, fixings = {…}, items = {全名 = true} }
車輛零件的 itemType 已照 VehicleScript.java:509-519 把 specificItem 的補上 mechanicType 數字；範本沒有這一步，照原樣。
"""
import sys
from world import *


def lua(x):
    if x is None: return "nil"
    if isinstance(x, bool): return str(x).lower()
    if isinstance(x, (int, float)): return str(x)
    if isinstance(x, str): return '"' + x.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n") + '"'
    if isinstance(x, dict): return "{" + ",".join(f"[{lua(k)}]={lua(v)}" for k, v in x.items() if v is not None) + "}"
    return "{" + ",".join(lua(v) for v in x) + "}"


def fixing(module, name, block):
    out = {"name": f"{module}.{name}", "require": [], "fixers": [], "rest": {}}
    for k, v in block.values:
        head, *skills = [x.strip() for x in v.split(";")]
        item, _, uses = head.partition("=")
        if k == "Require": out["require"] += [x.strip() for x in v.split(";")]
        elif k in ("Fixer", "GlobalItem"):
            one = {"name": item, "uses": int(uses or 1), "skills": ";".join(skills) or None}
            if k == "Fixer": out["fixers"].append(one)
            else: out["global"] = one
        else: out["rest"][k] = v
    return out


def parts(v, mtype):
    out = {}
    for pid, p in v.parts.items():
        suffix = str(mtype) if p.specific and mtype else ""
        out[pid] = {"area": p.area, "itemType": p.itemType and [i + suffix for i in p.itemType], "category": p.category,
                    "tables": p.tables, "container": p.container, "lua": p.lua, "models": p.models}
    return out


w = build()
vehicles = {}
for name in sys.argv[2].split(","):
    v = w.vehicles["Base." + name]
    vehicles[name] = {"seats": len(v.pngr), "areas": {a: True for a in v.areas}, "parts": parts(v, v.mtype)}
templates = {name: parts(w.tscript(name), 0) for name in sys.argv[4].split(",")}
recipes = {}
for name in sys.argv[3].split(","):
    outputs = [c for c in w.recipes["Base." + name][0].children if c.type == "outputs"]
    recipes[name] = [k for c in outputs for k, _ in c.values if k]
sys.stdout.reconfigure(encoding="utf-8", newline="\n")
print("return " + lua({"vehicles": vehicles, "templates": templates, "recipes": recipes, "fixings": [fixing(m, n, b) for m, n, b, _ in w.fixings],
                       "items": {i: True for i in w.items}}))
