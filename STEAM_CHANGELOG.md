[h1]Minidoracat Server Patch for B42 42.23.0-0.6.31[/h1]
[i]2027-01-02[/i]

[b]English summary[/b]
[list]
[*] KI5's '93 Ford Elgin Street Sweeper: answering "No" to "Empty trunk contents" no longer deletes everything. Only "Yes" empties it, in single-player and multiplayer.
[*] Multiplayer: the server now picks up swept items, so every player sees the same result. Items that do not fit, or that belong to someone else's safehouse, stay on the ground.
[*] Multiplayer: "Toggle auto delete" is hidden, and the sandbox options "Remove whitelisted tiles" and "Sweep corpses" have no effect. Please keep both off. Single-player is unchanged.
[*] Multiplayer: stronger server-side checks for the sweeper's item, trunk, blood and brush actions. Normal sweeping is not affected.
[*] Takes effect once the server and players have updated and the server has restarted.
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]KI5 的 Elgin 掃街車「清空後車廂」，在確認視窗按「否」就不會清空了[/b]：原本按「否」、用手把取消也會把後車廂清掉，單人和多人都一樣。現在只有按「是」才清空。
[list]
[*] 單人更新後生效；多人要等伺服器更新並重新啟動，玩家下次連線生效。
[/list]
[/list]

[h3]🔄 變更[/h3]
[list]
[*] [b]多人伺服器：Elgin 掃街車收地上的物品改由伺服器來收[/b]：開車的人和旁邊的人看到的一樣。後車廂放不下，或在別人安全屋裡不能拿的東西，會留在地上，其他的照收。裝了東西的包包以實際重量計算放不放得下。
[list]
[*] 掃街車選單的「自動刪除」在多人不再顯示；不要的東西先收進後車廂，再用「清空後車廂」清掉。
[*] 沙盒選項「收雜物」「收屍體」在多人不會有作用，請維持關閉。單人照原本的方式，不受影響。
[*] 伺服器和玩家都更新、伺服器重新啟動後生效。
[/list]
[*] [b]多人伺服器：強化了 Elgin 掃街車收物品、清空後車廂、清血跡和刷子的伺服器端驗證[/b]：正常清掃不受影響，駕駛和乘客都能清空後車廂。
[/list]
