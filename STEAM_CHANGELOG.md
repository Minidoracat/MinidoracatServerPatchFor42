[h1]Minidoracat Server Patch for B42 42.22.2-0.4.23[/h1]
[i]2026-11-27[/i]

[b]English summary[/b]
[list]
[*] Fix: flat tires on the '93 Ford F-Series (18 variants, including the F-150, F-250, F-350 and F-450) now refill when someone is in the driver's seat, like on other KI5 vehicles.
[*] Performance: the '87 Chevrolet Suburban uses the lighter part models again after the original mod's update, and the new Suburban Dually gets them too.
[*] The fixed vehicle spawn speed-up for that DAMN Library now switches itself off if the original mod changes its spawn file, so fixed spawns keep working.
[/list]

[h3]🔧 修正[/h3]
[list]
[*] [b]'93 Ford F-Series 的輪胎沒氣時不會自動補氣[/b]：現在有人坐駕駛座時，沒氣的輪胎會補回原本的胎壓，和其他 KI5 車一樣；伺服器更新後重開生效，玩家不用做任何事。
[list]
[*] 包含 F-150、F-250、F-350、F-450 等 18 種車款；車上只有乘客時不會補。
[*] 影響範圍：原 MOD 11 月 12 日更新後的 F-Series。0.4.20 起其他 KI5 車已恢復自動補胎，這次補上 F-Series。
[/list]
[/list]

[h3]⚡ 效能[/h3]
[list]
[*] [b]'87 Chevrolet Suburban 重新套用精簡零件模型[/b]：車門、引擎蓋與後車廂門再次改用精簡版，新車款 '87 Chevrolet Suburban Dually 也一起套用；外觀與開關動作都和原 MOD 新版相同，玩家進服下載更新後生效。
[list]
[*] 影響範圍：原 MOD 11 月 19 日更新後，這些零件暫時改用原 MOD 的模型，沒有減輕卡頓的效果。
[/list]
[*] [b]KI5 車輛固定生成點的載入瘦身，原 MOD 改版後自動退回原樣[/b]：現在開服時會先核對 that DAMN Library 負責生成的檔案，和本補丁核對過的版本不同時，自動改回原 MOD 的做法；伺服器更新後重開生效。
[list]
[*] 原 MOD 改了生成點的記錄方式時，固定生成的車輛照樣會出現；本補丁重新核對後才再啟用瘦身。
[/list]
[/list]
