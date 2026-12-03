[h1]Minidoracat Server Patch for B42 42.22.2-0.6.0[/h1]
[i]2026-12-03[/i]

[b]English summary[/b]
[list]
[*] Added crafting recipes for 129 KI5 vehicle parts that could not be made again after removal, such as the MR2 spoiler and the BMW E30 soft top.
[*] Repairing a KI5 tarp or soft top now repairs the piece you used, and the amount scales with Mechanics level.
[*] The plastic welding gun's Remove Battery now moves its charge into the battery, and plastic repair and tire rubber crafts now use up the last charge instead of costing nothing when the gun is almost empty.
[*] Packing, unpacking, tire and mold crafts now show the real condition right away, and packed viewports no longer lose condition to the scrap metal.
[*] The Lock-Mart M577 remote turret now raises and lowers for everyone and stays that way after saving.
[*] Strengthened server-side validation for that DAMN Library.
[/list]

[h3]✨ 新增[/h3]
[list]
[*] [b]KI5 車有些零件拆下來就做不回來（例如 MR2 尾翼、BMW E30 敞篷軟頂）[/b]：補上 129 件 KI5 車零件的製作配方，大多在製作視窗的「機械」分類，金屬保險桿和 KI5 原配方一樣在「裝甲」分類。
[list]
[*] 伺服器沒裝的車不會出現它的配方；幾台車共用的 15 件（3 代雪佛蘭 C/K 的車窗與保險桿、85 年 GM 乙烯車頂、警車探照燈）只要裝了 damnlib 就會出現。
[*] 塑膠外觀件 87 件（尾翼、側裙、空力套件、塑膠保險桿、通氣管等）：一桶保麗龍糊、水桶 (灰泥) 各一整桶（10 次用量），木製模具盒 1、垃圾袋 1，技工 5，不用讀雜誌。手上有原件時，用 KI5 原本的翻模配方比較省材料。
[*] 車燈、警示燈、霧燈 8 件：小鋼板 2、燈泡 2、螺絲 2，帶螺絲起子，技工 3，不用讀雜誌。
[*] 其他 34 件（乙烯車頂、敞篷軟頂、車窗與天窗、金屬保險桿、側踏板、擋泥板、車頂架、置物箱蓋、隔板等）：照 KI5 同類零件的原配方；原配方要讀雜誌的，這裡也要讀同一台車的雜誌，讀過的角色直接會。
[*] 沒有同類先例的 15 件不補：砲塔、消防水帶、擔架、彩蛋車的毛皮與衝浪板、露營車千斤頂與側翼、已停用或損壞版本的零件。
[/list]
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]修補 KI5 車的防水布或敞篷車頂後，手上那塊耐久沒變、膠帶照扣（that DAMN Library）[/b]：現在每次修補都加在這一次拿來修的那塊上，修補量也照技工等級計算；伺服器更新後重開生效，玩家不用做任何事。
[list]
[*] 包含拖車防水布、貨斗防水布（'86 CUCV、'89 Defender、'93 Silverado、'93 F-Series 等）、'63 VW Type 2 防水罩、'90 BMW E30 敞篷車頂、M1082 防水布，以及用同一條配方修的軍用擔架與消防水帶。
[*] 原本伺服器每次重開後，只有第一次修補加在對的那塊上，而且不論技工等級都只補 2～4 點；之後所有人修補的耐久都加到那第一塊上。
[*] 修補量照原 MOD 的設計：技工 1 級補 7～14 點、5 級 27～54 點、10 級 52～104 點，最多補到耐久上限。
[/list]
[*] [b]塑膠焊接槍用「取出電池」拿出的電池電量不對（that DAMN Library）[/b]：現在取出的電池帶著焊接槍原本的電量，焊接槍變成沒電，和原版「拆除電池」的結果相同；伺服器更新後重開生效，玩家不用做任何事。
[list]
[*] 要再用焊接槍，請用「裝入電池」把電池裝回去。同一個選單裡原 MOD 的「插入電池」本來就做不了，這次沒有改。
[/list]
[*] [b]塑膠焊接槍快沒電時，修塑膠零件、做大型／小型新輪胎橡膠照樣成功卻完全不扣電（that DAMN Library）[/b]：現在電量不夠這一次的用量時，做完會把剩下的電量用光；電量夠的時候和原本一樣。
[*] [b]打包、拆包、裝輪胎、合併輪胎之後，自己畫面上的耐久顯示成全新（that DAMN Library）[/b]：現在做完馬上顯示伺服器上真正的耐久；石膏翻模做出的模具也會帶著原件的資料。
[*] [b]打包大型／小型觀察窗時，材料廢金屬被算進平均耐久，4 片耐久 100 打包後只剩 82，拆開 4 片都是 82（that DAMN Library）[/b]：現在只平均觀察窗本身的耐久，4 片 100 打包後還是 100。已經打包好的不會回溯。
[*] [b]Lock-Mart M577 的遙控砲塔在車內輪盤按升起常常沒反應，升起也只算在自己的遊戲裡，伺服器和其他玩家不知道、車子重新載入後就收回[/b]：現在升起／收回和開關車門一樣由伺服器處理，所有人的狀態一致，也會存檔。
[list]
[*] 砲塔模型在原 MOD 裡本來就不會跟著升降（目前遊戲版本實測，單機也一樣），這次只修升起／收回的狀態。
[*] 伺服器有裝 Minidoracat 車輛管理時，砲塔升降照車門的規則檢查權限（乘客權限）。
[/list]
[*] [b]強化了 that DAMN Library 伺服器端的驗證[/b]：只影響多人伺服器，玩家照常製作。
[/list]
