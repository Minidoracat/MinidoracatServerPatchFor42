import collections
from world import *
w = build()
print("mods", len(w.mods), "missing", w.missing, "scripts", len(w.order))
print("vehicles", len(w.vehicles), "vanilla-origin", sum(v.src[1] == "pz-vanilla" for v in w.vehicles.values()))
print("items", len(w.items), "craftRecipe", len(w.recipes), "recipe", len(w.old_recipes), "evolved", len(w.evolved), "entity", len(w.entities), "fixing", len(w.fixings))
st = collections.Counter(); bad = []
for f, v in sorted(w.vehicles.items()):
    for pid, p in v.parts.items():
        st["parts"] += 1
        if p.area:
            st["parts_with_area"] += 1
            if p.area not in v.areas: bad.append((f, pid, "part.area", p.area, p.src_area))
        for t in ("install", "uninstall"):
            tb = p.tables.get(t)
            if tb is None: continue
            st[t] += 1
            a = tb.get("area")
            if a: st[t + "_area"] += 1
            eff = a or p.area
            if eff is None: bad.append((f, pid, t + " NONE", None, p.srcs.get("table:" + t)))
            elif eff not in v.areas: bad.append((f, pid, t + (".area" if a else " via part.area"), eff, p.srcs.get("table:" + t)))
        if "uninstall" in p.tables and "install" not in p.tables: bad.append((f, pid, "uninstall w/o install", "", p.srcs.get("table:uninstall")))
    for pid, g in v.pngr.items():
        st["passengers"] += 1
        if g["area"] and g["area"] not in v.areas: bad.append((f, pid, "passenger.area", g["area"], g["src"]))
print(dict(st))
g = collections.defaultdict(list)
for f, pid, kind, a, src in bad: g[(kind, a, pid, src[0] if src else None, src[1] if src else None, src[2] if src else None)].append(f)
for k, fs in sorted(g.items(), key=lambda x: (str(x[0][4]), str(x[0][0]), str(x[0][2]))): print(k, len(fs), fs[:4])
print("--- load errors", len(w.errors))
for e in w.errors: print(e)
