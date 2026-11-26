[h1]Minidoracat Server Patch for B42 42.22.2-0.4.22[/h1]
[i]2026-11-27[/i]

[b]English summary[/b]
[list]
[*] Performance: Plysken Solar Revolution no longer freezes the server for up to a second or more every in-game hour. Power banks now charge and drain in small batches over a few seconds after the hour.
[*] Each power bank still charges once per hour with the original mod's math. A single very large base can still cause a short freeze.
[*] Admins can switch this off with the sandbox option "Lighter periodic work: solar grid settlement" to get the original behavior.
[/list]

[h3]⚡ 效能[/h3]
[list]
[*] [b]太陽能電池組讓伺服器每遊戲小時卡住一次（Plysken Solar Revolution）[/b]：現在電池組改成分批充放電，整點的卡頓大幅減少；伺服器更新後重開生效，玩家不用做任何事。原本基地多時，每次會卡住半秒到一秒多。
[list]
[*] 每個電池組每小時照樣充放電一次，算法和原 MOD 相同；通常整點後幾秒內全部算完，基地越多越久。
[*] 特別大的單一基地仍可能卡零點幾秒；全員睡覺時，偶爾會一次算完上一批，那一刻的卡頓和原本差不多。
[*] 差異：太陽能板的日照照整點那一刻算，實際充放電和要不要供電，看輪到那個基地時的板數、用電、電池與天氣。
[*] 整點後幾秒內才接上的兩組電池，若其中一組那一小時已經充放電過，要到下一小時才互相平衡。
[*] 伺服器正好在整點後幾秒內關機時，還沒輪到的電池組會少充放電一次。
[*] 管理員可以在沙盒選項「減輕週期負擔：太陽能電網結算」關掉，回到原 MOD 的做法；沒有啟用這個 MOD 時，本補丁不做任何事。
[/list]
[/list]
