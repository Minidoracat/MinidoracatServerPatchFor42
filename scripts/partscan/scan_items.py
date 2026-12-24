import collections
from world import *
w=build(); c=collections.Counter()
def res(v,p): return [i+(str(v.mtype) if p.specific else '') for i in (p.itemType or [])]
owner=collections.defaultdict(set)
for f,v in w.vehicles.items():
    if 'Smashed' in f or 'Burnt' in f: continue
    for pid,p in v.parts.items():
        for i in res(v,p): owner[i].add((f.split('.')[1],pid))
# 1. 修理登記
fix=collections.defaultdict(list); short=collections.defaultdict(list)
for k in w.items: short[k.split('.',1)[1]].append(k)
rows=collections.defaultdict(lambda: {'bad':[], 'req':[]})
for (M,name,b,src) in w.fixings:
    ok=True; req=[]
    for k,val in b.values:
        n=val.split(';')[0].split('=')[0].strip()
        if k.strip()=='Require': req=[x.strip() for x in val.split(';') if x.strip()]
        elif k.strip()=='GlobalItem' and n not in w.items: ok=False; rows[(src[1],name)]['bad'].append('GlobalItem '+n)
    fixers=[val.split(';')[0].split('=')[0].strip() for k,val in b.values if k.strip()=='Fixer']
    if fixers and not any(x in w.items for x in fixers): ok=False
    for x in fixers:
        if x not in w.items: rows[(src[1],name)]['bad'].append('Fixer '+x)
    for r in req:
        if r in w.items:
            if ok: fix[r].append(name)
        else: rows[(src[1],name)]['bad'].append('Require '+r)
        rows[(src[1],name)]['req'].append(r if r in w.items else (short.get(r.split('.')[-1]) or ['?'])[0])
print('== 修理登記有錯的')
for (m,n),r in rows.items():
    if not r['bad']: continue
    print(m,'|',n,'|',r['bad'])
    for i in dict.fromkeys(r['req']):
        o=owner.get(i,set()); print('    ',i,'車',len({a for a,_ in o}),sorted({a for a,_ in o})[:8],'零件',sorted({p for _,p in o})[:6],'其他有效修法',fix.get(i))
# 2. 零件要的物品全都不存在（看得到的零件）
print('== 零件可裝物品不存在')
miss=collections.defaultdict(list)
for f,v in w.vehicles.items():
    if 'Smashed' in f or 'Burnt' in f: continue
    for pid,p in v.parts.items():
        if p.category=='nodisplay' or 'install' not in p.tables: continue
        c['visible installable']+=1
        r=res(v,p)
        if r and not any(i in w.items for i in r): miss[(p.src[1],pid,tuple(r))].append(f.split('.')[1])
        elif not r: miss[(p.src[1],pid,'NO ITEMTYPE')].append(f.split('.')[1])
        for i in r:
            if i not in w.items: c['some itemType missing']+=1
for k,l in sorted(miss.items(),key=str): print(k,len(l),l[:6])
# 3. requireInstalled／requireUninstalled／工具
print('== requireInstalled 指到不存在的零件')
ri=collections.defaultdict(list); tools=collections.defaultdict(set)
for f,v in w.vehicles.items():
    if 'Smashed' in f or 'Burnt' in f: continue
    for pid,p in v.parts.items():
        if p.category=='nodisplay': continue
        for tn in('install','uninstall'):
            t=p.tables.get(tn)
            if not t: continue
            if tn=='install' and t.get('requireInstalled'):
                for x in t['requireInstalled'].split(';'):
                    if x and x not in v.parts: ri[(p.src[1],pid,x)].append(f.split('.')[1])
            its=t.get('items')
            if isinstance(its,dict):
                for it in its.values():
                    if isinstance(it,dict) and it.get('type'):
                        if not any(y.strip() in w.items for y in it['type'].split(';')): tools[(p.src[1],it['type'])].add(f.split('.')[1]+':'+pid)
for k,l in sorted(ri.items(),key=str): print(k,len(l),l[:6])
print('== 裝拆工具不存在')
for k,l in sorted(tools.items(),key=str): print(k,len(l),sorted(l)[:5])
print(dict(c))
