import collections
from world import *
w=build()
short=collections.defaultdict(list); meta=collections.defaultdict(list); trans=collections.defaultdict(list)
for full,r in w.recipes.items():
    short[full.split('.',1)[1]].append(full)
    for k,v in r[0].values:
        if k.lower()=='metarecipe': meta[v].append(full)
        if k.lower() in('translationname',): trans[v].append(full)
for full,(b,src) in w.entities.items():
    for ch in b.children:
        if ch.header.lower().split()[:2]==['component','craftrecipe']:
            for k,v in ch.values:
                if k.lower()=='metarecipe': meta[v].append(full)
                if k.lower()=='translationname': trans[v].append(full)
ent=set(w.entities) | {e.split('.',1)[-1] for e in w.entities}
c=collections.Counter(); out=collections.defaultdict(list)
for full,it in w.items.items():
    for key in('learnedrecipes','teachedrecipes'):
        val=it['p'].get(key)
        if not val: continue
        c['items with '+key]+=1
        for n in [x.strip() for x in val.split(';')]:
            if not n: continue
            c['names in '+key]+=1
            kind='craftRecipe' if n in short else 'meta' if n in meta else 'trans' if n in trans else 'entity' if n in ent else 'oldrecipe' if any(o.split('.',1)[1]==n for o in w.old_recipes) else 'evolved' if any(o.split('.',1)[-1]==n for o in w.evolved) else 'NONE'
            c[key+' '+kind]+=1
            if kind in('NONE','oldrecipe','evolved'): out[n].append((full,key,kind,it['last']))
print(dict(c))
low={k.lower():k for k in list(short)+list(meta)}
for n,l in sorted(out.items()):
    print(n,'|',l[0][1],l[0][2],'| near:',low.get(n.lower(),''),'|',sorted({x[0] for x in l})[:6],'|',str(l[0][3]).replace('\\','/').split('108600/')[-1][-90:])
