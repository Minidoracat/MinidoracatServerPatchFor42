# Minidoracat Server Patch

`[TW] PVE Minidoracat Build 42 Server #1` 專用的第三方 MOD 客製補丁層（Project Zomboid Build 42）。

針對本服 MOD 組合的調整都放在這裡：補丁不改寫上游 MOD 的檔案，Workshop 發布包不夾帶上游原始檔（例外有二：下方「KI5 骨架裁剪」的本服專用模型檔，只在本機產生、不進本 repo；以及已下架的 Bag Upgrade Plus，見下方「收錄的下架 MOD」）；每個 patch 執行時偵測對應的上游 MOD，沒裝就零行為。本 repo 另在 `upstream/` 保留第三方對照快照與追蹤紀錄，其內容不適用本專案 MIT，詳見下方授權說明。不承諾通用、不承諾退場。純 vanilla 壞掉、官方修好就該退場的修復走 [`MinidoracatFixesFor42`](https://github.com/Minidoracat/MinidoracatFixesFor42)。

各 patch 改了什麼看各檔檔頭與 [CHANGELOG.md](CHANGELOG.md)。

## 上游追蹤

- `upstream.json`：每個上游的 Workshop ID、mod id、最後核對過的更新時間、patch 檔、`watch_files`。
- `upstream/`：`--ack` 時寫下的全 MOD 檔案 hash 與 `watch_files` 快照。
- `scripts/check_upstream.py`：① Steam 更新時間 ② 檔案清單差異 ③ `watch_files` diff。②③ 需上游副本（本機預設 Steam 訂閱目錄，`PZ_WORKSHOP_DIR` 或 `--source` 可改）。
- `.github/workflows/upstream-watch.yml`：每天跑；時間戳有變才 steamcmd 下載比對並開 issue，下載失敗仍開；同一個上游已有 open issue 時，不開新的，改在原 issue 留言並更新標題。`upstream.json` 標 `"delisted": true` 的上游反過來：查不到是預期狀態，Steam 又查得到時開「重新上架」issue。

## 收錄的下架 MOD

[B42.20] Bag Upgrade Plus（Workshop 3668094025，mod id `BagUpgradePlusUpdated`）2026-10 從 Workshop 下架。伺服器存檔裡有它的背包，拿掉就會在載入時連同內容物消失，所以本 MOD 原樣收錄它的 `42/media` 內容（物品、衣物、配方、Lua、EN 翻譯；CH/CN 譯文取自本服的模組翻譯包），ID 全部沿用，伺服器拿掉原 MOD、只留本 MOD 即可。收錄的路徑與授權見 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。

- `registries.lua` 先查再註冊：原 MOD 同時啟用時（要排在本 MOD 前面）它已註冊過，重複註冊會讓開服丟例外。
- 三個 Lua 檔與原 MOD 同路徑，同時啟用時後載入的蓋掉前面的，只跑一份。
- 原 MOD 重新上架時 `upstream-watch` 會開 issue，處理方式寫在 `upstream.json` 該筆的 `recheck`。

## KI5 骨架裁剪（本服專用模型檔）

`client/Patches/MSP_KI5SkeletonTrim.lua` 把 KI5 車輛的門、引擎蓋、後車廂、車窗、裝甲模型改指只含自己那組骨架的裁剪版 FBX。
裁剪版是 KI5 內容的衍生物（KI5 宣告 On Lockdown），依本服裁定只給本服玩家使用：

- 工具在 `scripts/ki5trim/`：`build.py` 從本機 Steam 訂閱副本產生 FBX 到 `42/media/models_X/MSP_KI5Trim/`
  （`.gitignore` 排除，不進本 repo）、Lua 資料表與 `manifest.json`；`verify.py` 用遊戲本體的 jassimp 與原檔逐位元比對。
- repo 只收工具、Lua、資料表與 `manifest.json`（名稱、雜湊、骨頭數等中繼資料，沒有 KI5 內容）。
- **發布前先在本機產生**：`python scripts/ki5trim/build.py` → `python scripts/ki5trim/verify.py`。`verify_mod.py` 會擋
  「資料表引用的 FBX 不存在、雜湊不符或有多餘檔」，`publish_workshop.py` 發布前會跑它。

## 加一個新 patch

1. 在 `42/media/lua/{client,server,shared}/Patches/<上游 mod id>/` 開檔，檔頭寫上游 wid、缺陷、修法、為什麼不改上游；頂層先偵測上游，沒有就 `return`。
2. 登記 `upstream.json`（含 `watch_files`、`recheck`）。
3. `python scripts/check_upstream.py --ack <wid>`（需本機已訂閱），連同 `upstream/` 一起 commit。
4. `python scripts/verify_mod.py`；有 Lua 行為就補 `scripts/test_*.lua`。

## 開發

- `link_workshop.bat`：手動同步與歸檔卸載兩處實體副本
- `PZ_Test.bat`：啟動前自動同步開發內容；資料邊界見 `../pz-family-docs/tools.md`
- `scripts/verify_mod.py`／`scripts/test_*.lua`：發版前閘門

Workshop：https://steamcommunity.com/sharedfiles/filedetails/?id=3794834559（unlisted）

版本號 `{PZ 版本}-{mod 版本}`，見 [CHANGELOG.md](CHANGELOG.md)。

### 發布到 Workshop

雙擊 `Publish_Workshop.bat`：先確認 Steam 用戶端已以作者帳號登入（未登入會喚起 Steam 並等你登入後重試），
再選擇更新 MOD 內容（含 `STEAM_CHANGELOG.md` 更新說明）／GIF 封面／簡介／全部；提交後回查 Steam，
任一不符即以非零碼結束。設定在 `scripts/workshop_publish.json`（Workshop ID、簡介語言槽來源、GIF 路徑）。

```
uv run --no-project python -B scripts/publish_workshop.py --mode all --yes       # 自動化／AI；或 content / preview / description
uv run --no-project python -B scripts/publish_workshop.py --mode all --dry-run   # 只檢查、顯示計畫
```

退出碼：`0` 成功／`2` 參數或取消／`3` 未登入、帳號不是擁有者／`4` 前置檢查失敗／`5` 提交失敗／`6` 已提交但回查不符。
網頁動態封面放 `MOD/<資料夾>/workshop/preview.gif`（不在 `Contents/`，不會下載給玩家）；遊戲內上傳器仍用 `preview.png`，
且每次會把網頁封面覆回靜態，需要動態封面時一律改用本工具發布。

## 授權

本專案自有的程式與文件採 [MIT](LICENSE)（Copyright (c) 2026 Minidoracat）。

例外：`upstream/` 下的上游 Workshop MOD 快照，以及收錄的 Bag Upgrade Plus 內容，為第三方著作，
不在 MIT 範圍內。封面素材為本專案自有產出，與程式同受 MIT。
完整清單見 [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md)。

Project Zomboid 及其資產著作權屬 The Indie Stone，本專案與其無隸屬關係。
