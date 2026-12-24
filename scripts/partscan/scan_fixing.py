import collections
from world import *
w=build(); c=collections.Counter()
low={k.lower():k for k in w.items}
byshort=collections.defaultdict(list)
for k in w.items: byshort[k.split('.',1)[1]].append(k)
used=collections.defaultdict(set)
for f,v in w.vehicles.items():
    for pid,p in v.parts.items():
        for i in p.itemType or []:
            used[i].add((f,pid))
for i,(M,name,b,src) in enumerate(w.fixings):
    req=[];fx=[]
    for k,val in b.values:
        kl=k.strip().lower()
        if kl=='require': req+= [x.strip() for x in val.split(';') if x.strip()]
        elif kl in('fixer','globalitem'): fx.append((kl,val.split(';')[0].split('=')[0].strip()))
    c['fixings']+=1; c['require names']+=len(req); c['fixer/global names']+=len(fx)
    if not req: print('NO REQUIRE',M,name,src)
    for r in req:
        if r in w.items: continue
        c['bad require']+=1
        print('REQUIRE',f'{M}:{name}',r,'| near',low.get(r.lower()) or byshort.get(r.split('.')[-1]),'| used by',len(used.get(r,())),'| src',src[0].split('/')[-1],src[1])
    for kl,r in fx:
        if r not in w.items:
            c['bad '+kl]+=1; print(kl.upper(),f'{M}:{name}',r,'| near',low.get(r.lower()) or byshort.get(r.split('.')[-1]),'| src',src[0].split('/')[-1],src[1])
print(dict(c))
