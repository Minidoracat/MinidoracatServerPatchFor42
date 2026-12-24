"""掃正式服清單裡所有車輛零件、物品、配方、修理表的資料錯誤：照遊戲的合併順序載入，給同資料夾的 scan_*.py 用。

在 repo 根目錄逐支跑（需本機訂閱清單裡的 MOD；結果印在畫面，不寫檔）。清單預設 scripts/ki5trim/prodmods.txt，
正式服剛加車、那份還沒更新時，把新清單的路徑放在最後面當參數：
  python scripts/partscan/scan_area.py      零件、拆裝表、座位寫的位置，車上沒有定義
  python scripts/partscan/scan_items.py     零件收的物品全都不存在、安裝前置零件不存在、拆裝工具不存在
  python scripts/partscan/scan_partial.py   可裝清單裡一部分物品不存在、拆裝表欄名大小寫錯
  python scripts/partscan/scan_recipes.py   雜誌教的名字查不到配方
  python scripts/partscan/scan_fixing.py    修理表的物品、材料不存在
  python scripts/partscan/scan_outputs.py   車零件配方的產物和配方名對不起來（要人工看，會有誤報）
掃到的是上游原樣：本 MOD 在載入時補的（MSP_VehicleFixes.lua）仍會列出來。語法與檔案清單重用 scripts/ki5trim/pzscripts.py。
"""
import copy, re, sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "ki5trim"))
import pzscripts as P

GAME = Path("D:/SteamLibrary/steamapps/common/ProjectZomboid")
WS = Path("D:/SteamLibrary/steamapps/workshop/content/108600")
LIST = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / "ki5trim/prodmods.txt"

def lists():
    m, w = [], []
    for l in LIST.read_text(encoding="utf-8").splitlines():
        if l.startswith("M "): m.append(l[2:].strip().lstrip("\\"))
        elif l.startswith("W "): w.append(l[2:].strip())
    return m, w

class Part:
    def __init__(s, pid):
        s.id = pid; s.area = None; s.itemType = None; s.category = None; s.specific = True
        s.tables = {}; s.door = s.window = False; s.container = None; s.lua = {}; s.repair = False
        s.src = None; s.src_area = None; s.srcs = {}; s.parent = None; s.models = {}  # models：id → file

class Veh:
    def __init__(s, full):
        s.full = full; s.areas = {}; s.parts = {}; s.pngr = {}; s.mtype = 0; s.err = []

def load_table(blk, ex):
    t = ex if ex is not None else {}
    for k, v in blk.values: t[k] = v or None
    for c in blk.children:
        t[c.type] = load_table(c, t.get(c.type) if isinstance(t.get(c.type), dict) else None)
    return t

class World:
    def __init__(w):
        w.templates = {}; w.cache = {}; w.vehicles = {}; w.bodies = {}
        w.items = {}; w.recipes = {}; w.old_recipes = {}; w.fixings = []; w.entities = {}; w.errors = []
        w.modules = {}; w.evolved = {}; w.other = {}
    def tname(w, n): return n if "." in n else "Base." + n
    def tscript(w, n):
        f = w.tname(n)
        if f not in w.templates: return None
        if f not in w.cache:
            v = w.cache[f] = Veh(f); b, src = w.templates[f]; w.load(v, b, src)
        return w.cache[f]
    def load(w, v, blk, src):
        for e in blk.elements:
            if isinstance(e, tuple):
                k, val = e
                if k == "template": w.template(v, val, src)
                elif k == "template!":
                    t = w.templates.get(w.tname(val))
                    if t is None: w.errors.append(("template!", val, v.full, src))
                    else: w.load(v, t[0], t[1])
                elif k == "mechanicType": v.mtype = int(val)
            elif e.type == "area" and e.id: v.areas[e.id] = src
            elif e.type == "passenger" and e.id:
                for pid in ([p for p in v.pngr if re.fullmatch(e.id.replace("*", ".*"), p)] if "*" in e.id else [e.id]):
                    pg = v.pngr.setdefault(pid, {"area": None, "door": None, "src": src})
                    for k, val in e.values:
                        if k in ("area", "door"): pg[k] = val or None
            elif e.type == "part" and e.id:
                ids = [p for p in v.parts if re.fullmatch(e.id.replace("*", ".*"), p)] if "*" in e.id else [e.id]
                for pid in ids: w.part(v, pid, e, src)
    def part(w, v, pid, blk, src):
        p = v.parts.get(pid)
        if p is None: p = v.parts[pid] = Part(pid); p.src = src
        for k, val in blk.values:
            if k == "area": p.area = val or None; p.src_area = src
            elif k == "itemType": p.itemType = [x for x in val.split(";")] if val else []; p.srcs["itemType"] = src
            elif k == "category": p.category = val
            elif k == "specificItem": p.specific = val.lower() == "true"
            elif k == "repairMechanic": p.repair = val.lower() == "true"
            elif k == "parent": p.parent = val or None
        for c in blk.children:
            if c.type == "table":
                p.tables[c.id] = load_table(c, p.tables.get(c.id)); p.srcs["table:" + str(c.id)] = src
            elif c.type == "door": p.door = True
            elif c.type == "window": p.window = True
            elif c.type == "lua": p.lua = dict(c.values)
            elif c.type == "model": p.models[c.id or ""] = dict(c.values).get("file") or p.models.get(c.id or "")
            elif c.type == "container":
                p.container = p.container or {}
                p.container.update(dict(c.values))
    def template(w, v, spec, src):
        ss = [x.strip() for x in spec.split("/")]
        s = w.tscript(ss[0])
        if s is None: w.errors.append(("template", spec, v.full, src)); return
        if len(ss) == 1:
            for a, x in s.areas.items(): v.areas[a] = x
            for a, x in s.parts.items(): v.parts[a] = copy.deepcopy(x)
            for a, x in s.pngr.items(): v.pngr[a] = dict(x)
        elif len(ss) == 3:
            d = {"area": "areas", "part": "parts", "passenger": "pngr"}.get(ss[1])
            if d:
                S, D = getattr(s, d), getattr(v, d)
                if ss[2] == "*":
                    for a, x in S.items(): D[a] = copy.deepcopy(x)
                elif ss[2] in S: D[ss[2]] = copy.deepcopy(S[ss[2]])
                else: w.errors.append((ss[1] + " not in template", spec, v.full, src))

def build():
    mods, wids = lists()
    fm, idx, missing = P.build_filemap(GAME, WS, mods, wids)
    if missing: sys.exit(f"Workshop 缺少 MOD：{missing}")
    w = World(); w.fm, w.idx, w.mods, w.wids = fm, idx, mods, wids
    order = P.script_load_list(fm); w.order = order
    for rel in order:
        path, mid, wid = fm.files[rel]
        root = P.parse(path.read_text(encoding="utf-8", errors="replace"))
        for mb in root.children:
            if mb.type != "module" or not mb.id: continue
            M = mb.id; src = (rel, mid, wid)
            for b in mb.children:
                ss = b.header.split()
                t = b.type.lower()
                name = " ".join(ss[1:])
                if b.type == "template" and len(ss) == 3 and ss[1] == "vehicle": w.templates[f"{M}.{ss[2]}"] = (b, src)
                elif b.type == "vehicle" and b.id: w.bodies.setdefault(f"{M}.{b.id}", []).append((b, src))
                elif t == "item":
                    it = w.items.setdefault(f"{M}.{name}", {"src": src, "p": {}})
                    it["last"] = src
                    for k, v in b.values:
                        it["p"][k.strip().lower()] = v
                elif t == "craftrecipe": w.recipes[f"{M}.{name}"] = (b, src)
                elif t == "recipe": w.old_recipes[f"{M}.{name}"] = (b, src)
                elif t == "evolvedrecipe": w.evolved[f"{M}.{name}"] = (b, src)
                elif t == "entity": w.entities[f"{M}.{name}"] = (b, src)
                elif t == "fixing": w.fixings.append((M, name, b, src))
    for full, bs in w.bodies.items():
        v = w.vehicles[full] = Veh(full)
        for b, src in bs: w.load(v, b, src)
        v.src = bs[0][1]; v.all_src = [s for _, s in bs]
    return w
