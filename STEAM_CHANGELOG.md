[h1]Minidoracat Server Patch for B42 42.22.2-0.6.1[/h1]
[i]2026-12-03[/i]

[b]English summary[/b]
[list]
[*] On multiplayer servers, using Hide/Show Sling Texture (Alice's Weapon Sling) on a sling you are not wearing no longer kicks players, fails silently or loses the sling; the server now swaps it and it stays in the same bag.
[*] On multiplayer servers, the old Alice's Weapon Sling weight-reduction part left in older saves is now removed by the server, loose or on a gun; before, it vanished on your screen and came back after relogging.
[*] '67 Shelby GT500 and '82 Porsche 911: with the hood removed and a non-stock front bumper, the bumper now absorbs engine damage as designed instead of throwing errors.
[*] Strengthened server-side validation for that DAMN Library vehicle armor, parts and door animations.
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]多人伺服器上，對背包裡沒穿著的武器背帶（Alice's Weapon Sling）用右鍵「隱藏／顯示背帶外觀」，一般玩家會被伺服器踢出或換了不算數（看伺服器的反作弊設定），管理員的背帶則在伺服器上不見[/b]：現在改由伺服器換外觀。
[list]
[*] 換好的背帶留在原本的背包或袋子裡，耐久、顏色、髒污照舊；穿在身上的背帶和原本一樣。
[*] 背帶在地上、箱子裡或拿在手上時，這個選項會變灰，先放進自己的背包再換。
[/list]
[*] [b]多人伺服器上，舊存檔背包裡 Alice's Weapon Sling 的舊減重零件（新版已不再產生），登入後看起來不見、重登又出現[/b]：現在改由伺服器清掉，散件和裝在槍上的都清，槍和其他配件留著。
[*] [b]'67 Shelby GT500 與 '82 Porsche 911 拆掉引擎蓋、裝著非原廠的前保險桿時，保險桿不會替引擎擋下損傷，遊戲還會一直報錯[/b]：現在保險桿照原本的設計吸收引擎受到的損傷、自己扣耐久，不再報錯。
[*] [b]強化了 that DAMN Library 車輛裝甲、零件與車門動畫在伺服器端的驗證[/b]：只影響多人伺服器；裝甲車照常使用，新車照常補上預設零件，開關車門的動畫照常同步給其他玩家。
[/list]
