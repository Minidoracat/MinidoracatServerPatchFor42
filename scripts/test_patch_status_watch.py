#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""scripts/remote/patch_status_watch.py 的離線單元測試（不連網）。

從 repo 根目錄執行：
    python scripts/test_patch_status_watch.py
"""
import contextlib
import datetime
import io
import json
import os
import re
import sys
import tempfile
import unittest
import urllib.error
import urllib.request
from unittest import mock

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REMOTE_DIR = os.path.join(REPO_ROOT, "scripts", "remote")
if REMOTE_DIR not in sys.path:
    sys.path.insert(0, REMOTE_DIR)

import patch_status_watch as watch  # noqa: E402

SAMPLE_WEBHOOK = "https://example.invalid/api/webhooks/test"
BOOT_LINE_1 = "LOG  : General      f:0 st:789,698,988> SLF4J(W): No SLF4J providers were found."
BOOT_LINE_2 = "LOG  : General      f:0 st:800,100,000> SLF4J(W): No SLF4J providers were found."
BOOT_LINE_3 = "LOG  : General      f:0 st:810,200,000> SLF4J(W): No SLF4J providers were found."
VERSION_LINE = "LOG  : General      f:0 st:789,699,024> version=42.22.2 3d39148846 integrity=pending demo=false"
OTHER_PATCH_LINE = (
    "LOG  : Lua          f:0 st:789,724,818> "
    "[MinidoracatServerPatchFor42][damnlib] tire pressure fix installed (driver requests)"
)
STARTED_LINE = "LOG  : Network      f:0 st:789,727,897> *** SERVER STARTED ****"

# 判定、排序與去重要有兩個上游才測得到；SRJ 補丁已退場，這裡只借它當第二個樣本（setUp 塞進 EXPECTED）
SRJ_PREFIX = "[MinidoracatServerPatchFor42][SkillRecoveryJournal] ledger JSON fix"
NEAT_PREFIX = "[MinidoracatServerPatchFor42][Neat_Building] window wall fix"

REAL_EXPECTED = watch.EXPECTED
PATCH_FILES = {
    "Neat_Building": (
        "MOD/MinidoracatServerPatchFor42/Contents/mods/MinidoracatServerPatchFor42"
        "/42/media/lua/server/Patches/Neat_Building/MSP_NeatBuildingReplaceObject.lua"
    ),
}


def _iter_json_strings(obj):
    if isinstance(obj, str):
        yield obj
    elif isinstance(obj, dict):
        for k, v in obj.items():
            if isinstance(k, str):
                yield k
            for s in _iter_json_strings(v):
                yield s
    elif isinstance(obj, list):
        for item in obj:
            for s in _iter_json_strings(item):
                yield s


class PatchStatusWatchTest(unittest.TestCase):
    def setUp(self):
        patcher = mock.patch.object(watch, "EXPECTED", [("SkillRecoveryJournal", SRJ_PREFIX), *REAL_EXPECTED])
        patcher.start()
        self.addCleanup(patcher.stop)
        self.tmpdir = tempfile.TemporaryDirectory()
        self.root = self.tmpdir.name
        self.console_path = os.path.join(self.root, "server-console.txt")
        self.ini_path = os.path.join(self.root, "server.ini")
        self.cfg_path = os.path.join(self.root, "webhook.cfg")
        self.state_path = os.path.join(self.root, "state.json")
        self.log_path = os.path.join(self.root, "patch_watch.log")

        self._write_text(self.cfg_path, f"DISCORD_WEBHOOK={SAMPLE_WEBHOOK}\n")
        self._write_text(
            self.ini_path,
            "PVP=false\n"
            "Mods=\\SkillRecoveryJournal;\\Neat_Building;\\MinidoracatServerPatchFor42\n",
        )
        self.fixed_local = datetime.datetime(2026, 12, 12, 16, 0, 0)
        self.fixed_utc = datetime.datetime(2026, 12, 12, 8, 0, 0, tzinfo=datetime.timezone.utc)

    def tearDown(self):
        self.tmpdir.cleanup()

    def _write_text(self, path, text, encoding="utf-8"):
        with open(path, "w", encoding=encoding, newline="") as fh:
            fh.write(text)

    def _write_console(self, lines):
        self._write_text(self.console_path, "\n".join(lines) + "\n")

    def _read_log(self):
        with open(self.log_path, "r", encoding="utf-8") as fh:
            return fh.read()

    def _read_state(self):
        with open(self.state_path, "r", encoding="utf-8") as fh:
            return json.load(fh)

    def _run(self, status_code=204, dry_run=False, sender=None):
        calls = []

        def default_sender(url, payload_str):
            calls.append((url, payload_str))
            return status_code

        use_sender = sender if sender is not None else default_sender
        argv = [
            "--console", self.console_path,
            "--ini", self.ini_path,
            "--webhook-config", self.cfg_path,
            "--state", self.state_path,
            "--log", self.log_path,
        ]
        if dry_run:
            argv.append("--dry-run")

        stdout_buf = io.StringIO()
        with contextlib.redirect_stdout(stdout_buf):
            rc = watch.main(
                argv=argv,
                sender=use_sender,
                now_fn=lambda: self.fixed_local,
                utc_now_fn=lambda: self.fixed_utc,
            )
        return rc, calls, stdout_buf.getvalue()

    def test_01_no_server_started_skips(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,700,000> {SRJ_PREFIX} NOT installed: changed",
        ])
        rc, calls, _ = self._run()
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [])
        self.assertFalse(os.path.exists(self.state_path))

    def test_02_both_installed_skips_second_run_without_rereading(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} installed (ok)",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc, calls, _ = self._run()
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [])
        self.assertEqual(self._read_state()["last_boot_id"], BOOT_LINE_1)

        # 保留相同第一行（同一次開機），把後續改成會壞的內容，驗證第二次不重判也不發卡
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} NOT installed: broken now",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} NOT installed: broken now",
            STARTED_LINE,
        ])
        read_lines = []
        real_open = open

        def counting_open(path, mode="r", *args, **kwargs):
            fh = real_open(path, mode, *args, **kwargs)
            if os.path.abspath(path) == os.path.abspath(self.console_path) and "b" in mode:
                class CountingReader:
                    def __init__(self, inner):
                        self._inner = inner

                    def __enter__(self):
                        return self

                    def __exit__(self, *exc):
                        return self._inner.__exit__(*exc)

                    def readline(self, *a, **kw):
                        line = self._inner.readline(*a, **kw)
                        read_lines.append(line)
                        return line

                    def __iter__(self):
                        for line in self._inner:
                            read_lines.append(line)
                            yield line

                return CountingReader(fh)
            return fh

        with mock.patch("builtins.open", side_effect=counting_open):
            rc2, calls2, _ = self._run()
        self.assertEqual(rc2, 0)
        self.assertEqual(calls2, [])
        self.assertEqual(len(read_lines), 1)

    def test_03_srj_not_installed_sends_card_and_dedups_same_boot(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} NOT installed: upstream signature changed",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc, calls, _ = self._run(status_code=204)
        self.assertEqual(rc, 0)
        self.assertEqual(len(calls), 1)
        url, raw_payload = calls[0]
        self.assertEqual(url, SAMPLE_WEBHOOK)
        embed = json.loads(raw_payload)["embeds"][0]
        self.assertEqual(embed["title"], "模組相容修補待更新 / Mod compatibility patch needs an update")
        self.assertEqual(embed["color"], 3447003)
        self.assertEqual(embed["footer"]["text"], "Project Zomboid Server · 管理員 / Admin: patch_watch.log")
        self.assertEqual(embed["timestamp"], "2026-12-12T08:00:00Z")
        self.assertIn("`SkillRecoveryJournal` 更新了，伺服器對應的相容修補要跟著更新。", embed["description"])
        self.assertIn("Mod update: `SkillRecoveryJournal`.", embed["description"])
        self.assertIn("這不是伺服器故障，可以照常遊玩，不用做任何事。", embed["description"])
        self.assertIn("This is not a server outage. You can keep playing; no action is needed.", embed["description"])
        self.assertNotIn("Neat_Building", embed["description"])

        state = self._read_state()
        self.assertEqual(state["last_boot_id"], BOOT_LINE_1)
        self.assertIn("2026-12-12|SkillRecoveryJournal", state["sent_keys"])

        # 同一天、同一 boot 再跑不發
        rc2, calls2, _ = self._run(status_code=204)
        self.assertEqual(rc2, 0)
        self.assertEqual(calls2, [])

    def test_04_same_day_new_boot_dedup_and_new_problem_resends(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} NOT installed: reason 1",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc1, calls1, _ = self._run(status_code=204)
        self.assertEqual(rc1, 0)
        self.assertEqual(len(calls1), 1)

        # 同一天、新 boot id、相同問題集合 → 不重發，state 更新 boot id
        self._write_console([
            BOOT_LINE_2,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:800,110,000> {SRJ_PREFIX} NOT installed: reason 2",
            f"LOG  : Lua          f:0 st:800,110,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc2, calls2, _ = self._run(status_code=204)
        self.assertEqual(rc2, 0)
        self.assertEqual(calls2, [])
        self.assertEqual(self._read_state()["last_boot_id"], BOOT_LINE_2)

        # 同一天、新 boot id、多壞一個 → 再發，且 mod id 排序
        self._write_console([
            BOOT_LINE_3,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:810,210,000> {SRJ_PREFIX} NOT installed: reason 3",
            f"LOG  : Lua          f:0 st:810,210,100> {NEAT_PREFIX} NOT installed: reason 4",
            STARTED_LINE,
        ])
        rc3, calls3, _ = self._run(status_code=204)
        self.assertEqual(rc3, 0)
        self.assertEqual(len(calls3), 1)
        desc = json.loads(calls3[0][1])["embeds"][0]["description"]
        self.assertIn("`Neat_Building`、`SkillRecoveryJournal` 更新了", desc)
        self.assertIn("Mod update: `Neat_Building`, `SkillRecoveryJournal`.", desc)
        self.assertIn("2026-12-12|Neat_Building,SkillRecoveryJournal", self._read_state()["sent_keys"])

    def test_05_webhook_500_exits_1_and_retries(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} NOT installed: reason",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc1, calls1, _ = self._run(status_code=500)
        self.assertEqual(rc1, 1)
        self.assertEqual(len(calls1), 1)
        self.assertFalse(os.path.exists(self.state_path))

        # 下一次再執行會重試；這次回 200 成功
        rc2, calls2, _ = self._run(status_code=200)
        self.assertEqual(rc2, 0)
        self.assertEqual(len(calls2), 1)
        self.assertEqual(self._read_state()["last_boot_id"], BOOT_LINE_1)

    def test_06_not_needed_is_ok_and_logged(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} not needed (already fixed upstream)",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc, calls, _ = self._run()
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [])
        self.assertEqual(self._read_state()["last_boot_id"], BOOT_LINE_1)
        self.assertIn("not needed", self._read_log())

    def test_07_upstream_not_in_mods_and_ini_formats(self):
        # BOM + CRLF，只認第一個 Mods=，同時測無反斜線與有反斜線，且不含 SkillRecoveryJournal
        ini_content = (
            "\ufeff"
            "PVP=false\r\n"
            "Mods=Neat_Building;;\\MinidoracatServerPatchFor42;\r\n"
            "Mods=\\SkillRecoveryJournal;\\MinidoracatServerPatchFor42\r\n"
        )
        self._write_text(self.ini_path, ini_content)
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            # SkillRecoveryJournal 沒有狀態行，但不在第一個 Mods= 裡，不應報錯
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc, calls, _ = self._run()
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [])

        # 改用 \Neat_Building（有反斜線）且缺行 → 應認出 Neat_Building 並報壞
        self._write_text(
            self.ini_path,
            "\ufeffMods=\\Neat_Building;MinidoracatServerPatchFor42\r\n",
        )
        self._write_console([
            BOOT_LINE_2,
            VERSION_LINE,
            OTHER_PATCH_LINE,
            STARTED_LINE,
        ])
        rc2, calls2, _ = self._run(status_code=204)
        self.assertEqual(rc2, 0)
        self.assertEqual(len(calls2), 1)
        desc = json.loads(calls2[0][1])["embeds"][0]["description"]
        self.assertIn("`Neat_Building`", desc)
        self.assertNotIn("SkillRecoveryJournal", desc)

    def test_08_self_mod_not_in_mods_skips(self):
        self._write_text(self.ini_path, "Mods=\\SkillRecoveryJournal;\\Neat_Building\n")
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            STARTED_LINE,
        ])
        rc, calls, _ = self._run()
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [])
        self.assertEqual(self._read_state()["last_boot_id"], BOOT_LINE_1)

    def test_09_patchmod_missing_sends_generic_card(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            "LOG  : Lua          f:0 st:789,710,000> some other mod log",
            STARTED_LINE,
        ])
        rc, calls, _ = self._run(status_code=204)
        self.assertEqual(rc, 0)
        self.assertEqual(len(calls), 1)
        embed = json.loads(calls[0][1])["embeds"][0]
        self.assertEqual(embed["title"], "模組相容修補待更新 / Mod compatibility patch needs an update")
        self.assertIn("模組或遊戲更新後，伺服器的相容修補要跟著更新。", embed["description"])
        self.assertIn(
            "After a mod or game update, the server's compatibility patches need an update too.",
            embed["description"],
        )
        for mod_id, _ in watch.EXPECTED:
            self.assertNotIn(mod_id, embed["description"])
        self.assertIn("2026-12-12|patchmod-missing", self._read_state()["sent_keys"])

    def test_10_missing_status_line_when_other_patch_present(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            OTHER_PATCH_LINE,
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc, calls, _ = self._run(status_code=204)
        self.assertEqual(rc, 0)
        self.assertEqual(len(calls), 1)
        desc = json.loads(calls[0][1])["embeds"][0]["description"]
        self.assertIn("`SkillRecoveryJournal`", desc)
        self.assertNotIn("Neat_Building", desc)

    def test_11_truncated_console_without_version_skips(self):
        # 情況 A：不到 50 行就有 SERVER STARTED，但沒有 version=（開頭被截斷）
        self._write_console([
            BOOT_LINE_1,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} NOT installed: x",
            STARTED_LINE,
        ])
        rc1, calls1, _ = self._run()
        self.assertEqual(rc1, 0)
        self.assertEqual(calls1, [])
        self.assertFalse(os.path.exists(self.state_path))

        # 情況 B：前 50 行都沒有 version=，第 51 行才有 version=
        lines = [BOOT_LINE_1] + [f"LOG  : General      f:0 st:{i}> filler" for i in range(49)]
        lines.append(VERSION_LINE)
        lines.append(f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} NOT installed: x")
        lines.append(STARTED_LINE)
        self._write_console(lines)
        rc2, calls2, _ = self._run()
        self.assertEqual(rc2, 0)
        self.assertEqual(calls2, [])
        self.assertFalse(os.path.exists(self.state_path))

    def test_12_internal_exception_exits_2_and_sends_check_failed(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} installed (ok)",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        with mock.patch.object(watch, "parse_ini_mods", side_effect=OSError("disk error")):
            rc, calls, _ = self._run(status_code=204)
        self.assertEqual(rc, 2)
        self.assertEqual(len(calls), 1)
        embed = json.loads(calls[0][1])["embeds"][0]
        self.assertEqual(embed["title"], "模組相容修補檢查沒有完成 / Mod compatibility check did not finish")
        self.assertIn("伺服器定時檢查模組相容修補的程式這次沒有跑完，已經套用的修補不受影響。", embed["description"])
        self.assertIn(
            "The scheduled mod compatibility patch check did not finish this time. Patches already applied stay in place.",
            embed["description"],
        )
        self.assertIn("Traceback (most recent call last):", self._read_log())
        self.assertEqual(self._read_marker(), "2026-12-12\n")
        self.assertFalse(os.path.exists(self.state_path))

        # 同一天再出錯不重發 check-failed，仍結束 2
        with mock.patch.object(watch, "parse_ini_mods", side_effect=OSError("disk error again")):
            rc2, calls2, _ = self._run(status_code=204)
        self.assertEqual(rc2, 2)
        self.assertEqual(calls2, [])

    def test_13_dry_run_prints_payload_no_send_no_state(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} NOT installed: changed",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc, calls, stdout_text = self._run(dry_run=True)
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [])
        self.assertFalse(os.path.exists(self.state_path))
        parsed = json.loads(stdout_text.strip())
        self.assertEqual(
            parsed["embeds"][0]["title"],
            "模組相容修補待更新 / Mod compatibility patch needs an update",
        )
        self.assertIn("dry-run", self._read_log())

    def test_14_payload_pure_ascii_and_valid_json(self):
        cases = [
            (
                watch.build_broken_mods_payload(["SkillRecoveryJournal"], self.log_path, utc_now_fn=lambda: self.fixed_utc),
                "模組相容修補待更新 / Mod compatibility patch needs an update",
            ),
            (
                watch.build_patchmod_missing_payload(self.log_path, utc_now_fn=lambda: self.fixed_utc),
                "模組相容修補待更新 / Mod compatibility patch needs an update",
            ),
            (
                watch.build_check_failed_payload(self.log_path, utc_now_fn=lambda: self.fixed_utc),
                "模組相容修補檢查沒有完成 / Mod compatibility check did not finish",
            ),
        ]
        for payload_str, expected_title in cases:
            payload_str.encode("ascii")
            parsed = json.loads(payload_str)
            self.assertEqual(parsed["embeds"][0]["title"], expected_title)

    def test_15_status_line_after_server_started_treated_as_missing(self):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            OTHER_PATCH_LINE,
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
            f"LOG  : Lua          f:0 st:789,730,000> {SRJ_PREFIX} installed (too late)",
        ])
        rc, calls, _ = self._run(status_code=204)
        self.assertEqual(rc, 0)
        self.assertEqual(len(calls), 1)
        desc = json.loads(calls[0][1])["embeds"][0]["description"]
        self.assertIn("`SkillRecoveryJournal`", desc)
        self.assertNotIn("Neat_Building", desc)

    def test_16_expected_sync_with_upstream_and_patch_sources(self):
        upstream_path = os.path.join(REPO_ROOT, "upstream.json")
        with open(upstream_path, "r", encoding="utf-8") as fh:
            upstream_data = json.load(fh)
        all_upstream_strings = list(_iter_json_strings(upstream_data))

        self.assertTrue(REAL_EXPECTED, "EXPECTED 是空的，監控什麼都不會查")
        for mod_id, prefix in REAL_EXPECTED:
            with self.subTest(mod_id=mod_id):
                self.assertIn(mod_id, PATCH_FILES, f"PATCH_FILES 缺少 {mod_id} 的對照路徑")
                self.assertTrue(
                    any(mod_id in s for s in all_upstream_strings),
                    f"upstream.json 找不到 {mod_id}",
                )
                m = re.match(r"^\[[^\]]+\]\[([^\]]+)\]\s+(.+)$", prefix)
                self.assertIsNotNone(m, f"前綴格式不符：{prefix}")
                self.assertEqual(m.group(1), mod_id)
                label = m.group(2)

                patch_abs = os.path.join(REPO_ROOT, PATCH_FILES[mod_id])
                self.assertTrue(os.path.isfile(patch_abs), f"補丁檔不存在：{PATCH_FILES[mod_id]}")
                with open(patch_abs, "r", encoding="utf-8") as fh:
                    src = fh.read()
                self.assertIn(f'local PREFIX = "{prefix}"', src, f"{PATCH_FILES[mod_id]} 的 PREFIX 和監控不同")
                self.assertIn(label, src, f"{PATCH_FILES[mod_id]} 缺少前綴片語 {label!r}")

    def test_17_corrupted_state_json_treated_as_empty(self):
        self._write_text(self.state_path, "{broken json")
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} installed (ok)",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc, calls, _ = self._run()
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [])
        self.assertEqual(self._read_state()["last_boot_id"], BOOT_LINE_1)

    def test_18_webhook_config_parsing_and_missing(self):
        # 雙引號與前後空白 + BOM + CRLF
        self._write_text(self.cfg_path, f"\ufeff  DISCORD_WEBHOOK=  \"{SAMPLE_WEBHOOK}\"  \r\n")
        self.assertEqual(watch.read_webhook_url(self.cfg_path, lambda _m: None), SAMPLE_WEBHOOK)

        # 單引號
        self._write_text(self.cfg_path, f"DISCORD_WEBHOOK='{SAMPLE_WEBHOOK}'\n")
        self.assertEqual(watch.read_webhook_url(self.cfg_path, lambda _m: None), SAMPLE_WEBHOOK)

        # 檔案不存在 → 沒有 webhook，發卡回 1 且不寫 state
        os.unlink(self.cfg_path)
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} NOT installed: reason",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        rc, calls, _ = self._run()
        self.assertEqual(rc, 1)
        self.assertEqual(calls, [])
        self.assertFalse(os.path.exists(self.state_path))

    def test_19_missing_or_empty_console_exits_0(self):
        # console 不存在
        rc1, calls1, _ = self._run()
        self.assertEqual(rc1, 0)
        self.assertEqual(calls1, [])
        self.assertFalse(os.path.exists(self.state_path))

        # console 空檔
        self._write_text(self.console_path, "")
        rc2, calls2, _ = self._run()
        self.assertEqual(rc2, 0)
        self.assertEqual(calls2, [])
        self.assertFalse(os.path.exists(self.state_path))

    def test_20_send_webhook_request_headers_and_http_error(self):
        captured = {}

        class FakeResp:
            status = 204

            def __enter__(self):
                return self

            def __exit__(self, *exc):
                return False

        def fake_urlopen(req, timeout=None):
            captured["url"] = req.full_url
            captured["method"] = req.get_method()
            captured["data"] = req.data
            captured["headers"] = {k.lower(): v for k, v in req.header_items()}
            captured["timeout"] = timeout
            return FakeResp()

        payload = watch.build_patchmod_missing_payload(self.log_path, utc_now_fn=lambda: self.fixed_utc)
        with mock.patch.object(watch._OPENER, "open", side_effect=fake_urlopen):
            status = watch.send_webhook(SAMPLE_WEBHOOK, payload)
        self.assertEqual(status, 204)
        self.assertEqual(captured["url"], SAMPLE_WEBHOOK)
        self.assertEqual(captured["method"], "POST")
        self.assertEqual(captured["headers"]["content-type"], "application/json")
        self.assertEqual(captured["headers"]["user-agent"], "DiscordBot (https://github.com/Minidoracat, 1.0)")
        self.assertEqual(captured["timeout"], 15)
        self.assertEqual(captured["data"], payload.encode("ascii"))

        err = urllib.error.HTTPError(SAMPLE_WEBHOOK, 500, "Internal Server Error", {}, None)
        with mock.patch.object(watch._OPENER, "open", side_effect=err):
            status_err = watch.send_webhook(SAMPLE_WEBHOOK, payload)
        self.assertEqual(status_err, 500)

    def _broken_srj_console(self, srj_tail):
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            f"LOG  : Lua          f:0 st:789,710,000> {SRJ_PREFIX} {srj_tail}",
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])

    def _read_marker(self):
        with open(self.state_path + ".check-failed", "r", encoding="ascii") as fh:
            return fh.read()

    def test_21_unknown_status_word_is_broken(self):
        for tail in ("failed self-test", "installed=false", "not neededX",
                     "installed (ok)\nLOG  : Lua          f:0 st:789,710,050> "
                     "[MinidoracatServerPatchFor42][SkillRecoveryJournal] ledger JSON fix failed self-test"):
            with self.subTest(tail=tail):
                for path in (self.state_path, self.log_path):
                    if os.path.exists(path):
                        os.remove(path)
                self._broken_srj_console(tail)
                rc, calls, _ = self._run()
                self.assertEqual(rc, 0)
                self.assertEqual(len(calls), 1)
                self.assertIn("`SkillRecoveryJournal`", json.loads(calls[0][1])["embeds"][0]["description"])
                self.assertNotIn("Neat_Building", calls[0][1])

    def test_22_sender_exception_text_not_logged(self):
        secret = "SECRET-TOKEN-1234"

        def raising_sender(url, payload_str):
            raise ValueError(f"unknown url type: 'discord.invalid/api/webhooks/1/{secret}'")

        self._broken_srj_console("NOT installed: x")
        rc, _, _ = self._run(sender=raising_sender)
        self.assertEqual(rc, 1)
        self.assertNotIn(secret, self._read_log())
        self.assertIn("ValueError", self._read_log())
        self.assertFalse(os.path.exists(self.state_path))

    def test_23_redirect_is_not_followed(self):
        import http.server
        import threading

        hits = []

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                hits.append("POST")
                self.send_response(302)
                self.send_header("Location", "/landing")
                self.end_headers()

            def do_GET(self):
                hits.append("GET")
                self.send_response(200)
                self.end_headers()

            def log_message(self, *a):
                pass

        server = http.server.HTTPServer(("127.0.0.1", 0), Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        # 同正式的轉址處理，只拿掉系統代理設定，請求一定打到本機
        no_proxy = urllib.request.build_opener(urllib.request.ProxyHandler({}), watch._NoRedirect)
        try:
            with mock.patch.object(watch, "_OPENER", no_proxy):
                status = watch.send_webhook(f"http://127.0.0.1:{server.server_port}/hook", "{}")
        finally:
            server.shutdown()
            server.server_close()
        self.assertEqual(status, 302)
        self.assertEqual(hits, ["POST"])

    def test_24_unwritable_log_still_dedups_check_failed(self):
        self._broken_srj_console("installed (ok)")
        os.makedirs(self.log_path)  # log 路徑是資料夾：每次寫 log 都失敗
        stderr_buf = io.StringIO()
        with contextlib.redirect_stderr(stderr_buf), \
                mock.patch.object(watch, "parse_ini_mods", side_effect=OSError("disk error")):
            rc1, calls1, _ = self._run()
            rc2, calls2, _ = self._run()
        self.assertEqual((rc1, rc2), (2, 2))
        self.assertEqual(len(calls1), 1)
        self.assertEqual(calls2, [])
        self.assertEqual(self._read_marker(), "2026-12-12\n")

    def test_25_unreadable_state_is_not_overwritten(self):
        original = '{"last_boot_id": "older boot", "sent_keys": ["2026-12-11|x"]}\n'
        self._write_text(self.state_path, original)
        self._broken_srj_console("installed (ok)")
        with mock.patch.object(watch, "load_state", side_effect=PermissionError("denied")):
            rc1, calls1, _ = self._run()
            rc2, calls2, _ = self._run()
        self.assertEqual((rc1, rc2), (2, 2))
        self.assertEqual(len(calls1), 1)
        self.assertEqual(calls2, [])
        with open(self.state_path, "r", encoding="utf-8") as fh:
            self.assertEqual(fh.read(), original)

    def test_26_fsync_error_keeps_previous_state(self):
        original = '{"last_boot_id": "older boot"}\n'
        self._write_text(self.state_path, original)
        with mock.patch.object(watch.os, "fsync", side_effect=OSError(5, "EIO")):
            with self.assertRaises(OSError):
                watch.save_state(self.state_path, {"last_boot_id": "new boot"})
        with open(self.state_path, "r", encoding="utf-8") as fh:
            self.assertEqual(fh.read(), original)
        self.assertEqual([n for n in os.listdir(self.root) if n.endswith(".tmp")], [])

    def test_27_check_failed_not_sent_when_marker_unwritable_and_retried_after_send_failure(self):
        self._broken_srj_console("installed (ok)")
        real_open = open

        def no_marker_open(path, mode="r", *a, **kw):
            if str(path).endswith(".check-failed") and "w" in mode:
                raise PermissionError("read-only dir")
            return real_open(path, mode, *a, **kw)

        with mock.patch.object(watch, "parse_ini_mods", side_effect=OSError("disk error")), \
                mock.patch("builtins.open", no_marker_open):
            rcs = [self._run()[:2] for _ in range(3)]
        self.assertEqual(rcs, [(2, [])] * 3)

        # 送出失敗：標記刪掉，下次重試
        with mock.patch.object(watch, "parse_ini_mods", side_effect=OSError("disk error")):
            rc1, calls1, _ = self._run(status_code=500)
            rc2, calls2, _ = self._run(status_code=204)
        self.assertEqual((rc1, rc2), (2, 2))
        self.assertEqual((len(calls1), len(calls2)), (1, 1))
        self.assertEqual(self._read_marker(), "2026-12-12\n")

    def test_28_saved_state_failure_after_send_resends_only_that_card(self):
        self._broken_srj_console("NOT installed: x")
        with mock.patch.object(watch.os, "fsync", side_effect=OSError(5, "EIO")):
            rc1, calls1, _ = self._run()
            rc2, calls2, _ = self._run()
        self.assertEqual((rc1, rc2), (1, 1))
        self.assertEqual([len(calls1), len(calls2)], [1, 1])
        for calls in (calls1, calls2):
            self.assertIn("needs an update", calls[0][1])
        self.assertFalse(os.path.exists(self.state_path + ".check-failed"))

    def test_29_corrupt_marker_still_sends_and_state_kept(self):
        original = '{"last_boot_id": "older boot"}\n'
        self._write_text(self.state_path, original)
        with open(self.state_path + ".check-failed", "wb") as fh:
            fh.write(b"\xff\xfe garbage")
        self._broken_srj_console("installed (ok)")
        with mock.patch.object(watch, "parse_ini_mods", side_effect=OSError("disk error")):
            rc, calls, _ = self._run()
        self.assertEqual(rc, 2)
        self.assertEqual(len(calls), 1)
        self.assertEqual(self._read_marker(), "2026-12-12\n")
        with open(self.state_path, "r", encoding="utf-8") as fh:
            self.assertEqual(fh.read(), original)

    def test_30_logging_failure_does_not_chain_secret_into_traceback(self):
        secret = "SECRET-TOKEN-5678"

        def raising_sender(url, payload_str):
            raise ValueError(f"unknown url type: 'x/{secret}'")

        raised = []
        real_append = watch.append_log

        def flaky_append(path, message, now_fn=None):
            if "發卡失敗" in str(message) and not raised:  # 只有記發卡失敗那一次寫不進去
                raised.append(message)
                raise OSError("log full")
            real_append(path, message, now_fn=now_fn)

        self._broken_srj_console("NOT installed: x")
        with mock.patch.object(watch, "append_log", flaky_append), \
                mock.patch.object(watch.sys, "stderr", mock.Mock(write=mock.Mock(side_effect=BrokenPipeError()))):
            rc, _, _ = self._run(sender=raising_sender)
        self.assertEqual(rc, 1)
        self.assertNotIn(secret, self._read_log())

    def test_31_retired_patch_is_not_checked_with_real_expected(self):
        # SRJ 仍在 Mods=、本 MOD 不再印它的狀態行：正式設定下不能發卡
        self._write_console([
            BOOT_LINE_1,
            VERSION_LINE,
            OTHER_PATCH_LINE,
            f"LOG  : Lua          f:0 st:789,710,100> {NEAT_PREFIX} installed (ok)",
            STARTED_LINE,
        ])
        with mock.patch.object(watch, "EXPECTED", REAL_EXPECTED):
            rc, calls, _ = self._run(status_code=204)
        self.assertEqual(rc, 0)
        self.assertEqual(calls, [])
        self.assertIn(f"共檢查 {len(REAL_EXPECTED)} 項", self._read_log())


if __name__ == "__main__":
    unittest.main()
