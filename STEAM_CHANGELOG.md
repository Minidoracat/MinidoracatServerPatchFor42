[h1]Minidoracat Server Patch for B42 42.23.0-0.6.19[/h1]
[i]2026-12-22[/i]

[b]English summary[/b]
[list]
[*] Multiplayer servers running W900 Semi-Truck now have stronger server-side checks when its armor restores part condition. Other vehicles are not affected.
[*] When the W900's hood is missing or broken, the bullbar no longer protects the engine: a damaged engine has to be repaired, and the bullbar no longer wears down for it.
[*] The hood, windshield, doors, windows, headlights, cargo box and trailer rear doors are still protected by armor.
[*] When one crash damages several parts behind the same armor plate, the plate now wears down for every part it restores, instead of only one.
[*] If a plate wears out partway through, the remaining parts are not restored.
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]多人伺服器：強化了 W900 Semi-Truck 裝甲補回零件耐久在伺服器端的驗證[/b]：只在有裝 W900 Semi-Truck 的伺服器啟用，其他車不受影響。
[*] [b]多人伺服器：W900 Semi-Truck 引擎蓋沒裝或壞掉時，防撞桿不再替引擎擋傷害[/b]：引擎受損就要自己修，防撞桿也不再因此磨損。
[list]
[*] 引擎蓋、擋風玻璃、車門、車窗、頭燈、貨廂與拖車後門照舊由裝甲保護。
[*] 同一次碰撞傷到多個靠同一片裝甲保護的零件時（例如同一側的車門和車窗），那片裝甲會照實際補回的量合計磨損，原本只算其中一個。
[*] 裝甲在途中磨到不夠用時，後面的零件就不補回。
[/list]
[/list]
