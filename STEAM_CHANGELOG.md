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
[*] [b]'93 Ford F-Series 的輪胎沒氣時不會自動補氣[/b]：0.4.20 起，一般玩家開 KI5 車時恢復了原 MOD 的自動補胎，但 '93 Ford F-Series 在原 MOD 11 月 12 日的更新裡也加入了同樣的補氣功能，本補丁當時沒有涵蓋到。現在 F-150、F-250、F-350、F-450 等 18 種車款也一樣：有人坐駕駛座時，沒氣的輪胎會補回原本的胎壓；車上只有乘客時不會補。
[/list]

[h3]⚡ 效能[/h3]
[list]
[*] [b]'87 Chevrolet Suburban 重新套用精簡零件模型，新車款一併套用[/b]：原 MOD 11 月 19 日的更新重新製作了車身模型，並新增 '87 Chevrolet Suburban Dually。本補丁依設計自動把車門、引擎蓋與後車廂門改回原版模型，這些零件暫時沒有減輕卡頓的效果。現在已依新版重新核對，這些零件再次改用精簡版，Dually 也一起套用；外觀與開關動作都和原 MOD 新版相同。
[*] [b]KI5 車輛固定生成點的載入瘦身，原 MOD 改版後自動退回原樣[/b]：本補丁替 that DAMN Library 的固定車輛生成點做的區域載入瘦身，現在開服時會先核對原 MOD 負責生成的檔案；和本補丁核對過的版本不同時，自動改回原 MOD 的做法，等重新核對後才再啟用。這樣原 MOD 改了生成點的記錄方式時，固定生成的車輛不會因為本補丁而不再出現。
[/list]
