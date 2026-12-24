# 補漏：①零件可裝清單裡「部分」物品不存在 ②拆裝表裡欄名大小寫錯 ③前置零件不存在（install＋uninstall） ④位置壞掉的容器，車內有沒有人坐得到能開的位子
import collections
import world as W
w=W.build()
KNOWN={'area','items','time','skills','recipes','test','complete','requireInstalled','requireUninstalled','requireEmpty','professions','traits','mechanicRequireKey','door','window','durability','model'}
part=collections.defaultdict(list); keys=collections.defaultdict(list); req=collections.defaultdict(list)
low={k.lower() for k in KNOWN}
for f,v in w.vehicles.items():
    for pid,p in v.parts.items():
        L=p.itemType or []
        full=[(i+str(v.mtype) if p.specific else i) for i in L]
        bad=[x for x in full if x not in w.items and x.lower() not in('nil','nil1','nil2','nil3')]
        if bad: part[(tuple(bad),len(full))].append((f,pid))
        for k in('install','uninstall'):
            t=p.tables.get(k) or {}
            for q in t:
                if q not in KNOWN: keys[(k,q)].append((f,pid,t[q] if not isinstance(t[q],dict) else '{}'))
            for q in('requireInstalled','requireUninstalled'):
                for r in str(t.get(q) or '').split(';'):
                    r=r.strip()
                    if r and r not in v.parts: req[(k,q,r)].append((f,pid))
print('--- 清單內不存在的物品（bad, 清單長度）')
for (b,n),l in part.items(): print(b,'of',n,'|',len(l),l[:6])
print('--- 不認得的欄名')
for k,l in keys.items(): print(k,len(l),l[:4])
print('--- 前置零件不存在')
for k,l in req.items(): print(k,len(l),l[:6])
