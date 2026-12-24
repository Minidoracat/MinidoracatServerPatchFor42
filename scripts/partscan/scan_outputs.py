# 車零件配方：兩條不同名的配方產出同一個零件、或配方名提到的零件和產物對不起來（C/K 後窗那一型）；產物像車零件卻沒有任何車收
import collections, re
import world as W
w=W.build()
used=collections.defaultdict(set)
for f,v in w.vehicles.items():
    for pid,p in v.parts.items():
        for i in p.itemType or []:
            for s in ((i,i+str(v.mtype)) if p.specific else (i,)): used[s].add((f,pid))
def walk(b):
    for c in b.children:
        yield c
        yield from walk(c)
inp=collections.Counter(); outs=collections.defaultdict(set); n=0; by={}
for full,(b,src) in w.recipes.items():
    wid=str(src[1])
    o=[]
    for c in walk(b):
        h=c.header.strip().lower()
        if h in('outputs','inputs'):
            for e in c.elements:
                t=str(getattr(e,'value',None) or getattr(e,'string',None) or (e if isinstance(e,(str,tuple)) else vars(e)))
                for x in re.findall(r'\b([A-Za-z0-9_]+\.[A-Za-z0-9_]+)\b',t):
                    if h=='outputs': o.append(x)
                    else: inp[x]+=1
    by[full]=(o,wid,src)
    for x in o: outs[x].add(full)
print('recipes',len(by),'with outputs parsed',sum(1 for o,_,_ in by.values() if o))
print('--- same part made by 2+ differently named recipes in the same mod (vehicle parts only)')
for x,rs in sorted(outs.items()):
    g=collections.defaultdict(list)
    for r in rs: g[by[r][1]].append(r)
    for wid,l in g.items():
        if len(l)>1 and x in used and wid!='pz-vanilla': print(wid,x,'<-',[r.split('.',1)[1] for r in l])
print('--- output is not accepted by any vehicle, not an input, not an existing item')
for x,rs in sorted(outs.items()):
    if x not in w.items: print('NOITEM',x,sorted(rs)[:3],[by[r][1] for r in rs][:3])
print('--- vehicle part recipe whose name contradicts the product')
SYN={'hood':'enginedoor','trunklid':'trunkdoor','tailgate':'trunkdoor','trunklids':'trunkdoor'}
DIR=('front','rear','back','middle','left','right','small','large','inner','outer','upper','lower','top','bottom')
NOUN=('enginedoor','trunkdoor','door','windshield','sidewindow','window','bumper','bullbar','seat','roofrack','sidestep','wing','lid','tarp','bedcap','bedcover','tire','muffler','mudflap','visor','rack','spoiler','louver','rollbar','cage','fender','panel','hubcap','lightbar','winch','light','toolbox','storage','box','divider','ladder','armor')
def toks(x):
    x=re.sub(r'[^a-z]','',x.lower())
    for a,b in SYN.items(): x=x.replace(a,b)
    d={t for t in DIR if t in x}; n=next((t for t in NOUN if t in x),None)
    return d,n,'armor' in x
c=0
for full,(o,wid,src) in sorted(by.items()):
    name=full.split('.',1)[1]; m=re.search(r'(?:Make|Craft|Create)_?(.+)$',name)
    if not m or wid=='pz-vanilla': continue
    parts=[x for x in o if x in used]
    if not parts: continue
    c+=1; rd,rn,ra=toks(m.group(1)); bad=True
    for x in parts:
        od,on,oa=toks(re.sub(r'^\d+[A-Za-z0-9]*?(?=[A-Z][a-z]+)','',x.split('.')[1]))
        if (not rd or not od or rd&od) and (rn==on or not rn or not on) and ra==oa: bad=False
    if bad: print(wid,name,'->',parts,'|',sorted({(f.split('.')[1],p) for x in parts for f,p in used[x]})[:3])
print('compared',c)
