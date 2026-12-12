#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""檢查 Project Zomboid 專用伺服器開機後的 ServerPatch 補丁狀態，失敗時發送 Discord 通知卡片。

用法：
    python3 patch_status_watch.py \\
        --console <server-console.txt> \\
        --ini <server.ini> \\
        --webhook-config <webhook.cfg> \\
        --state <state.json> \\
        --log <watch.log> \\
        [--dry-run]

參數：
    --console         伺服器 console 記錄檔（每次開機重寫，以二進位逐行串流讀取）
    --ini             伺服器設定檔（讀取第一個以 Mods= 開頭的行）
    --webhook-config  Webhook 設定檔（取第一個符合 ^\\s*DISCORD_WEBHOOK=(.*)$ 的行）
    --state           狀態 JSON 檔（記錄已判定的 boot id 與已發送的去重鍵，原子替換寫入）
    --log             腳本自己的執行記錄檔（UTF-8 append）
    --dry-run         照常判斷，將要送出的 JSON payload 印到 stdout，不送出也不寫入 state

判斷規則：
    1. 以 console 第一行作為本次開機識別（boot id）；檔案不存在或為空則不判斷。
    2. state 已記有相同 boot id 則本次開機已判定過，直接結束（不再往下讀 console）。
    3. 逐行掃描至「*** SERVER STARTED ****」為止；未出現視為尚未開機完成，
       前 50 行內無「version=」視為檔案被截斷，兩者皆不判斷、不寫 state。
    4. 讀取 ini 的 Mods=；若未啟用本補丁模組，記錄 boot id 為已判後結束。
    5. 逐一檢查 EXPECTED 中有出現在 Mods= 的上游模組：在 SERVER STARTED 之前找對應前綴，
       先判「NOT installed」（異常），再判缺行（異常）；只有「installed」與「not needed」
       視為正常（not needed 會於 log 註記上游可能已變更或修正），其他字樣也算異常。
    6. 若至少有一項期望，但 SERVER STARTED 前完全無本補丁模組任何 log，判定為
       patchmod-missing（卡片不列出個別模組名稱）。
    7. 異常時以「本地日期 YYYY-MM-DD + 問題集合」去重：當天同問題集合已發成功則不重發，
       否則透過 Discord webhook 送出卡片；僅在回傳 HTTP 200／204 時寫入去重鍵與 boot id。
    8. 發生未預期例外時寫入 traceback，並嘗試發送「檢查沒有完成」卡片（每天最多一次）。
    9. 同一份 state 同時只跑一個（Linux 以 <state>.lock 的 flock 互斥，拿不到鎖就結束）。

結束碼：
    0  正常完成、不需發卡、或條件未齊（未開機完／截斷／空檔／已判過／dry-run）
    1  需要發卡但送出失敗或未設定 webhook（不寫 state，待下次重試）
    2  腳本執行期間發生未預期例外

維護提醒：
    EXPECTED 內的每筆狀態行前綴必須與對應補丁 Lua 檔實際輸出的狀態行保持同步，
    修改補丁前綴或增減受監控補丁時請一併更新 EXPECTED 與對應單元測試。
"""
import argparse
import datetime
import json
import os
import re
import sys
import tempfile
import traceback
import urllib.error
import urllib.request

try:
    import fcntl
except ImportError:  # Windows 開發機沒有；正式服是 Linux
    fcntl = None

EXPECTED = [
    ("SkillRecoveryJournal", "[MinidoracatServerPatchFor42][SkillRecoveryJournal] ledger JSON fix"),
    ("Neat_Building", "[MinidoracatServerPatchFor42][Neat_Building] window wall fix"),
]
SELF_MOD_ID = "MinidoracatServerPatchFor42"

SELF_LOG_MARKER = "[MinidoracatServerPatchFor42]"
SERVER_STARTED_MARKER = "*** SERVER STARTED ****"
VERSION_MARKER = "version="
VERSION_CHECK_LINES = 50

WEBHOOK_LINE_RE = re.compile(r"^\s*DISCORD_WEBHOOK=(.*)$")
DISCORD_USER_AGENT = "DiscordBot (https://github.com/Minidoracat, 1.0)"
WEBHOOK_TIMEOUT = 15
EMBED_COLOR = 3447003
MAX_SENT_KEYS = 100

TITLE_PATCH_UPDATE = "模組相容修補待更新 / Mod compatibility patch needs an update"
TITLE_CHECK_FAILED = "模組相容修補檢查沒有完成 / Mod compatibility check did not finish"


def _local_now():
    return datetime.datetime.now()


def _utc_now():
    return datetime.datetime.now(datetime.timezone.utc)


def append_log(log_path, message, now_fn=_local_now):
    """以 UTF-8 append 寫入一或多行時間戳 log。"""
    parent = os.path.dirname(os.path.abspath(log_path))
    if parent:
        os.makedirs(parent, exist_ok=True)
    ts = now_fn().strftime("%Y-%m-%d %H:%M:%S")
    lines = str(message).splitlines() or [""]
    with open(log_path, "a", encoding="utf-8") as fh:
        for line in lines:
            fh.write(f"[{ts}] {line}\n")


def load_state(state_path, log_fn):
    """讀取 state JSON；不存在或內容損壞時視為空字典。"""
    if not os.path.exists(state_path):
        return {}
    try:
        with open(state_path, "r", encoding="utf-8") as fh:
            data = json.load(fh)
    except (ValueError, UnicodeDecodeError) as exc:
        log_fn(f"state 檔無效（{exc}），視為空狀態")
        return {}
    if not isinstance(data, dict):
        log_fn("state 檔根節點不是 JSON 物件，視為空狀態")
        return {}
    return data


def save_state(state_path, state):
    """以同目錄暫存檔加 os.replace 原子寫入 state JSON。"""
    abs_path = os.path.abspath(state_path)
    parent = os.path.dirname(abs_path)
    if parent:
        os.makedirs(parent, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=".patch_watch_state.", suffix=".tmp", dir=parent)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            json.dump(state, fh, ensure_ascii=True, indent=2, sort_keys=True)
            fh.write("\n")
            fh.flush()
            os.fsync(fh.fileno())
        os.replace(tmp_path, abs_path)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def get_sent_keys(state):
    raw = state.get("sent_keys")
    if not isinstance(raw, list):
        return []
    return [item for item in raw if isinstance(item, str)]


def parse_ini_mods(ini_path):
    """讀取 ini 裡第一個以 Mods= 開頭的行，回傳去掉前導反斜線後的 mod id 集合。"""
    mods = set()
    with open(ini_path, "r", encoding="utf-8-sig", errors="replace") as fh:
        for raw_line in fh:
            line = raw_line.rstrip("\r\n")
            if not line.startswith("Mods="):
                continue
            value = line[len("Mods="):]
            for part in value.split(";"):
                item = part.strip()
                if item.startswith("\\"):
                    item = item[1:]
                if item:
                    mods.add(item)
            break
    return mods


def read_webhook_url(config_path, log_fn):
    """讀取 webhook 設定檔第一個 DISCORD_WEBHOOK= 行；找不到時寫 log 並回傳 None。"""
    if not os.path.exists(config_path):
        log_fn("webhook 設定檔不存在，視為未設定 webhook")
        return None
    with open(config_path, "r", encoding="utf-8-sig", errors="replace") as fh:
        for raw_line in fh:
            line = raw_line.rstrip("\r\n")
            match = WEBHOOK_LINE_RE.match(line)
            if not match:
                continue
            val = match.group(1).strip()
            if len(val) >= 2 and (
                (val[0] == '"' and val[-1] == '"')
                or (val[0] == "'" and val[-1] == "'")
            ):
                val = val[1:-1].strip()
            if val:
                return val
            log_fn("webhook 設定檔的 DISCORD_WEBHOOK 值為空，視為未設定 webhook")
            return None
    log_fn("webhook 設定檔沒有 DISCORD_WEBHOOK= 設定行，視為未設定 webhook")
    return None


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    # 不跟隨轉址：POST 被轉成 GET 後別的頁面回 200 會被當成送達
    def redirect_request(self, *args, **kwargs):
        return None


_OPENER = urllib.request.build_opener(_NoRedirect)


def send_webhook(url, payload_str):
    """以 urllib.request 送出 Discord webhook POST，回傳 HTTP 狀態碼。"""
    data = payload_str.encode("ascii")
    req = urllib.request.Request(
        url,
        data=data,
        headers={
            "Content-Type": "application/json",
            "User-Agent": DISCORD_USER_AGENT,
        },
        method="POST",
    )
    try:
        with _OPENER.open(req, timeout=WEBHOOK_TIMEOUT) as resp:
            status = getattr(resp, "status", None)
            if status is None:
                status = resp.getcode()
            return int(status)
    except urllib.error.HTTPError as exc:
        return int(exc.code)


def build_embed_payload(title, zh, en, log_path, utc_now_fn=_utc_now):
    """組裝純 ASCII 的 Discord embed JSON 字串。"""
    log_basename = os.path.basename(log_path)
    description = (
        f"{zh}\n"
        "這不是伺服器故障，可以照常遊玩，不用做任何事。\n\n"
        f"{en}\n"
        "This is not a server outage. You can keep playing; no action is needed."
    )
    payload = {
        "embeds": [
            {
                "title": title,
                "description": description,
                "color": EMBED_COLOR,
                "footer": {
                    "text": f"Project Zomboid Server · 管理員 / Admin: {log_basename}"
                },
                "timestamp": utc_now_fn().strftime("%Y-%m-%dT%H:%M:%SZ"),
            }
        ]
    }
    return json.dumps(payload, ensure_ascii=True)


def build_broken_mods_payload(mods, log_path, utc_now_fn=_utc_now):
    zh = (
        "、".join(f"`{m}`" for m in mods)
        + " 更新了，伺服器對應的相容修補要跟著更新。\n"
        "修補更新好之前，該模組的少數功能可能暫時不正常。"
    )
    en = (
        "Mod update: "
        + ", ".join(f"`{m}`" for m in mods)
        + ". The server's matching compatibility patch needs an update too.\n"
        "Until then, a few related features may not work properly."
    )
    return build_embed_payload(TITLE_PATCH_UPDATE, zh, en, log_path, utc_now_fn=utc_now_fn)


def build_patchmod_missing_payload(log_path, utc_now_fn=_utc_now):
    zh = (
        "模組或遊戲更新後，伺服器的相容修補要跟著更新。\n"
        "修補更新好之前，相關模組的少數功能可能暫時不正常。"
    )
    en = (
        "After a mod or game update, the server's compatibility patches need an update too.\n"
        "Until then, a few related features may not work properly."
    )
    return build_embed_payload(TITLE_PATCH_UPDATE, zh, en, log_path, utc_now_fn=utc_now_fn)


def build_check_failed_payload(log_path, utc_now_fn=_utc_now):
    zh = "伺服器定時檢查模組相容修補的程式這次沒有跑完，已經套用的修補不受影響。"
    en = "The scheduled mod compatibility patch check did not finish this time. Patches already applied stay in place."
    return build_embed_payload(TITLE_CHECK_FAILED, zh, en, log_path, utc_now_fn=utc_now_fn)


def _decode_console_line(raw_bytes, strip_bom=False):
    text = raw_bytes.decode("utf-8", errors="replace")
    if strip_bom and text.startswith("\ufeff"):
        text = text[1:]
    return text.rstrip("\r\n")


def _extract_not_installed_reason(tail_text):
    after = tail_text.split("NOT installed", 1)[1].lstrip(" :")
    return after if after else "NOT installed"


def _dispatch_webhook(webhook_config_path, payload_str, log_fn, sender):
    url = read_webhook_url(webhook_config_path, log_fn)
    if not url:
        return False
    try:
        status = sender(url, payload_str)
    except Exception as exc:
        # 只記類別：urllib 的例外訊息可能帶完整網址，webhook token 就在網址裡
        log_fn(f"發卡失敗（例外：{type(exc).__name__}）")
        return False
    if status in (200, 204):
        log_fn(f"發卡成功（HTTP {status}）")
        return True
    log_fn(f"發卡失敗（HTTP {status}）")
    return False


def _run_check(args, log_fn, sender, now_fn, utc_now_fn):
    # 1. 讀 console 第一行當 boot id；不存在或空則不判斷
    if not os.path.exists(args.console):
        log_fn("略過：console 檔不存在")
        return 0

    with open(args.console, "rb") as fh:
        first_raw = fh.readline()
        if not first_raw:
            log_fn("略過：console 檔為空")
            return 0
        boot_id = _decode_console_line(first_raw, strip_bom=True)
        if not boot_id.strip():
            log_fn("略過：console 第一行為空")
            return 0

        # 2. 比對 state 的 boot id；相同則不往下讀 console，也不寫 log（每次排程都會走到這裡）
        state = load_state(args.state, log_fn)
        if state.get("last_boot_id") == boot_id:
            return 0
        log_fn(f"開始檢查（dry_run={args.dry_run}）boot_id: {boot_id[:80]}")

        # 3. 逐行讀到 SERVER STARTED，同時檢查前 50 行內是否有 version=
        has_version = False
        found_started = False
        saw_self_marker = False
        matched = {mod_id: [] for mod_id, _ in EXPECTED}

        def scan_line(line_no, text):
            nonlocal has_version, found_started, saw_self_marker
            if line_no <= VERSION_CHECK_LINES and VERSION_MARKER in text:
                has_version = True
            if SERVER_STARTED_MARKER in text:
                found_started = True
                return False
            if line_no >= VERSION_CHECK_LINES and not has_version:
                return False
            if SELF_LOG_MARKER in text:
                saw_self_marker = True
            for mod_id, prefix in EXPECTED:
                pos = text.find(prefix)
                if pos != -1:
                    tail = text[pos + len(prefix):]
                    if tail == "" or tail[0].isspace():
                        matched[mod_id].append(tail.strip())
            return True

        line_no = 1
        keep_reading = scan_line(line_no, boot_id)
        if keep_reading:
            for raw_line in fh:
                line_no += 1
                text = _decode_console_line(raw_line)
                if not scan_line(line_no, text):
                    break

    if not has_version:
        if found_started or line_no >= VERSION_CHECK_LINES:
            log_fn(f"略過：前 {VERSION_CHECK_LINES} 行找不到 {VERSION_MARKER}，視為檔案被截斷")
        else:
            log_fn("略過：尚未看到 SERVER STARTED（伺服器仍在開機）")
        return 0

    if not found_started:
        log_fn("略過：尚未看到 SERVER STARTED（伺服器仍在開機）")
        return 0

    # 4. 讀 ini 的 Mods=
    mods = parse_ini_mods(args.ini)
    if SELF_MOD_ID not in mods:
        log_fn(f"略過：ini 的 Mods= 不含 {SELF_MOD_ID}，沒有期望")
        if not args.dry_run:
            state["last_boot_id"] = boot_id
            save_state(args.state, state)
        return 0

    # 5. 逐項判定 EXPECTED
    expected_count = 0
    broken_mods = []
    for mod_id, _ in EXPECTED:
        if mod_id not in mods:
            log_fn(f"判定 {mod_id}: 略過（不在 Mods= 內）")
            continue
        expected_count += 1
        entries = matched[mod_id]
        if not entries:
            log_fn(f"判定 {mod_id}: missing（SERVER STARTED 前無狀態行）")
            broken_mods.append(mod_id)
            continue
        bad_reasons = [
            _extract_not_installed_reason(entry)
            for entry in entries
            if "NOT installed" in entry
        ]
        if bad_reasons:
            reason_str = "; ".join(bad_reasons)
            log_fn(f"判定 {mod_id}: NOT installed（原因：{reason_str}）")
            broken_mods.append(mod_id)
        elif any(entry.startswith("not needed") for entry in entries):
            log_fn(f"判定 {mod_id}: not needed（上游檔已被改寫或作者修好）")
        elif any(re.match(r"installed\b", entry) for entry in entries):
            log_fn(f"判定 {mod_id}: ok")
        else:
            log_fn(f"判定 {mod_id}: 狀態行沒有 installed／not needed（{'; '.join(entries)[:200]}）")
            broken_mods.append(mod_id)

    # 6. 判斷是否整個補丁模組都沒載入
    problem_kind = None
    problem_mods = []
    if not saw_self_marker and expected_count > 0:
        problem_kind = "patchmod-missing"
        log_fn(f"判定異常：SERVER STARTED 前完全沒有 {SELF_LOG_MARKER} 行（patchmod-missing）")
    elif broken_mods:
        problem_kind = "mods"
        problem_mods = sorted(set(broken_mods))

    # 7. 沒有問題
    if problem_kind is None:
        log_fn(f"全部正常（共檢查 {expected_count} 項）")
        if not args.dry_run:
            state["last_boot_id"] = boot_id
            save_state(args.state, state)
        return 0

    # 8. 有問題：去重後發卡
    today = now_fn().strftime("%Y-%m-%d")
    if problem_kind == "patchmod-missing":
        problem_key = "patchmod-missing"
        payload_str = build_patchmod_missing_payload(args.log, utc_now_fn=utc_now_fn)
    else:
        problem_key = ",".join(problem_mods)
        payload_str = build_broken_mods_payload(problem_mods, args.log, utc_now_fn=utc_now_fn)

    dedup_key = f"{today}|{problem_key}"
    sent_keys = get_sent_keys(state)
    if dedup_key in sent_keys:
        log_fn(f"略過發卡：去重鍵 {dedup_key} 今天已發過")
        if not args.dry_run:
            state["last_boot_id"] = boot_id
            save_state(args.state, state)
        return 0

    if args.dry_run:
        sys.stdout.write(payload_str + "\n")
        log_fn(f"dry-run：不送出也不寫 state（{dedup_key}）")
        return 0

    if _dispatch_webhook(args.webhook_config, payload_str, log_fn, sender):
        sent_keys.append(dedup_key)
        state["sent_keys"] = sent_keys[-MAX_SENT_KEYS:]
        state["last_boot_id"] = boot_id
        save_state(args.state, state)
        return 0

    log_fn("發卡未成功，不寫 state，待下次重試")
    return 1


def _handle_unexpected_error(args, log_fn, sender, now_fn, utc_now_fn):
    try:
        log_fn("未預期例外：\n" + traceback.format_exc().rstrip("\n"))
    except Exception:
        pass

    state_readable = True
    try:
        state = load_state(args.state, log_fn)
    except Exception as exc:
        try:
            log_fn(f"例外收尾讀取 state 失敗（{exc}），這次不寫回 state")
        except Exception:
            pass
        state = {}
        state_readable = False

    today = now_fn().strftime("%Y-%m-%d")
    dedup_key = f"{today}|check-failed"
    sent_keys = get_sent_keys(state)
    # state 讀不到時不能覆寫它，去重改記在旁邊的標記檔，免得每次排程都發一張
    marker_path = os.path.abspath(args.state) + ".check-failed"
    if not state_readable:
        try:
            with open(marker_path, "r", encoding="utf-8") as fh:
                if fh.read().strip() == today:
                    sent_keys = [dedup_key]
        except OSError:
            pass
    if dedup_key in sent_keys:
        try:
            log_fn(f"略過發送檢查失敗卡片：{dedup_key} 今天已發過")
        except Exception:
            pass
        return

    payload_str = build_check_failed_payload(args.log, utc_now_fn=utc_now_fn)
    if args.dry_run:
        sys.stdout.write(payload_str + "\n")
        try:
            log_fn(f"dry-run：不送出檢查失敗卡片也不寫 state（{dedup_key}）")
        except Exception:
            pass
        return

    try:
        sent_ok = _dispatch_webhook(args.webhook_config, payload_str, log_fn, sender)
    except Exception as exc:
        try:
            log_fn(f"發送檢查失敗卡片時出錯：{type(exc).__name__}")
        except Exception:
            pass
        return

    if sent_ok:
        try:
            if state_readable:
                sent_keys.append(dedup_key)
                state["sent_keys"] = sent_keys[-MAX_SENT_KEYS:]
                save_state(args.state, state)
            else:
                with open(marker_path, "w", encoding="utf-8") as fh:
                    fh.write(today + "\n")
        except Exception as exc:
            try:
                log_fn(f"寫入 check-failed state 失敗：{exc}")
            except Exception:
                pass


def build_parser():
    ap = argparse.ArgumentParser(
        description="檢查伺服器開機後的 ServerPatch 補丁狀態，必要時發送 Discord 卡片。"
    )
    ap.add_argument("--console", required=True, help="server-console.txt 路徑")
    ap.add_argument("--ini", required=True, help="伺服器 ini 設定檔路徑")
    ap.add_argument("--webhook-config", required=True, help="webhook 設定檔路徑")
    ap.add_argument("--state", required=True, help="state JSON 檔路徑")
    ap.add_argument("--log", required=True, help="腳本執行 log 檔路徑")
    ap.add_argument("--dry-run", action="store_true", help="印出 payload 到 stdout，不送出也不寫 state")
    return ap


def main(argv=None, sender=None, now_fn=None, utc_now_fn=None):
    args = build_parser().parse_args(argv)
    local_now = now_fn if now_fn is not None else _local_now
    utc_now = utc_now_fn if utc_now_fn is not None else _utc_now
    active_sender = sender if sender is not None else send_webhook

    def log_fn(msg):
        try:
            append_log(args.log, msg, now_fn=local_now)
        except OSError as exc:  # log 寫不進去不能讓已送出的卡被當成沒送
            sys.stderr.write(f"log 寫入失敗（{type(exc).__name__}）：{msg}\n")

    lock_fd = None
    if fcntl is not None:
        lock_path = os.path.abspath(args.state) + ".lock"
        os.makedirs(os.path.dirname(lock_path), exist_ok=True)
        lock_fd = os.open(lock_path, os.O_RDWR | os.O_CREAT, 0o600)
        try:
            fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            os.close(lock_fd)
            log_fn("略過：另一次檢查還在跑")
            return 0
    try:
        return _run_check(args, log_fn, active_sender, local_now, utc_now)
    except Exception:
        _handle_unexpected_error(args, log_fn, active_sender, local_now, utc_now)
        return 2
    finally:
        if lock_fd is not None:
            os.close(lock_fd)


if __name__ == "__main__":
    sys.exit(main())
