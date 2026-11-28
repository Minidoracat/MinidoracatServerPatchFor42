[h1]Minidoracat Server Patch for B42 42.22.2-0.5.0[/h1]
[i]2026-11-29[/i]

[b]English summary[/b]
[list]
[*] Performance: large bases with Plysken Solar Revolution batteries now cause a much shorter server hitch once per in-game hour (about 0.33 s down to about 0.09 s in our test).
[*] Device power use is now counted in small steps in the few seconds before each base is billed, so a device switched in those seconds may be billed as on or off that one time.
[*] Players do not need to do anything; the server applies it after its next restart.
[/list]

[h3]⚡ 效能[/h3]
[list]
[*] [b]大型基地的太陽能電池組仍讓伺服器每遊戲小時卡一下（Plysken Solar Revolution）[/b]：現在大型建築裡的用電裝置也分成幾小段清點，整點最重的那一下跟著縮短（本機實測最重的大型基地從約 0.33 秒降到約 0.09 秒）；伺服器更新後重開生效，玩家不用做任何事。
[list]
[*] 差異：用電裝置在輪到那個基地前幾秒內清點，這幾秒內手動開關的裝置，這一次結算可能照開或照關計算；這幾秒內有人用太陽能電腦開關裝置，或開關、拆掉蓄電池庫時，還沒結算的都照當時的狀態重新清點。
[*] 全員睡覺時偶爾一次算完上一批的情況，會比上一版稍微常見；那一刻的卡頓和原本差不多。
[/list]
[/list]
