# -*- coding: utf-8 -*-
"""ServerPatch 專屬的靜態檢查：scripts/verify_mod.py 第 19 項會呼叫；單獨跑 `python scripts/verify_local.py`。

本 repo：KI5 骨架裁剪 FBX — 資料表引用的 FBX（本機產生、不進 git）都在且 SHA-256 與 manifest 相同、沒有多餘的檔
"""
import json
import os
import re
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

passed, failed, skipped = [], [], []

# 豁免清單與 verify_mod.py 共用：scripts/verify_ignore.txt，每行一個子字串樣式（# 開頭為註解）。
IGNORE_PATTERNS = []
_ign = os.path.join(os.path.dirname(os.path.abspath(__file__)), "verify_ignore.txt")
if os.path.isfile(_ign):
    with open(_ign, encoding="utf-8") as _fh:
        for _line in _fh:
            _line = _line.strip()
            if _line and not _line.startswith("#"):
                IGNORE_PATTERNS.append(_line)


def ok(label):
    passed.append(label)
    print(f"  PASS  {label}")


def fail(label, details=None):
    if not details:  # 說失敗卻沒附細節（例：子程序結束碼非零但沒輸出）也是失敗；空清單走下面會記成 PASS
        failed.append(label)
        print(f"  FAIL  {label}")
        return
    kept = [d for d in details if not any(p in d for p in IGNORE_PATTERNS)]
    waived = [d for d in details if any(p in d for p in IGNORE_PATTERNS)]
    for d in waived:
        print(f"  WAIVE {label}: {d}（verify_ignore.txt 豁免）")
    if not kept:
        if waived:
            ok(f"{label}（{len(waived)} 筆豁免）")
        else:
            ok(label)
        return
    failed.append(label)
    print(f"  FAIL  {label}")
    for d in kept:
        print(f"        {d}")


def skip(label, why):
    skipped.append(label)
    print(f"  SKIP  {label} — {why}")


def find_media():
    hits = []
    mod_root = os.path.join(REPO, "MOD")
    if os.path.isdir(mod_root):
        for folder in os.listdir(mod_root):
            p = os.path.join(mod_root, folder, "Contents", "mods")
            if not os.path.isdir(p):
                continue
            for inner in os.listdir(p):
                media = os.path.join(p, inner, "42", "media")
                if os.path.isdir(media):
                    hits.append(media)
    return hits


MEDIA_DIRS = find_media()
if not MEDIA_DIRS:
    print("找不到 MOD/*/Contents/mods/*/42/media，中止")
    sys.exit(2)

# ---- KI5 骨架裁剪的 FBX 已產生且與 manifest 相符 ----
# 裁剪後的 FBX 是 KI5 內容的衍生物（On Lockdown），不進公開 repo，只在本機由 scripts/ki5trim/build.py 產生到 MOD 樹、
# 隨 Workshop 上傳。忘了產生、或產生後檔案被改，玩家端的 mesh 找不到檔或內容不對（找不到時零件整個不畫：
# FileTask_AbstractLoadModel 回 None）——fail closed：資料表引用的每個檔都要存在且 SHA-256 與 manifest 相同，
# 資料夾裡不得有多的檔。publish_workshop.py 發布前會跑 verify_mod.py（第 19 項跑本檔），沒先產生就不能發布。
KI5_LABEL = "KI5 骨架裁剪 FBX 已產生且與 manifest 相符"
_ki5_media = [m for m in MEDIA_DIRS if os.path.isfile(os.path.join(m, "lua", "client", "Patches", "MSP_KI5SkeletonTrimData.lua"))]
if not _ki5_media:
    skip(KI5_LABEL, "沒有 MSP_KI5SkeletonTrimData.lua")
else:
    import hashlib
    _ki5_bad = []
    with open(os.path.join(_ki5_media[0], "lua", "client", "Patches", "MSP_KI5SkeletonTrimData.lua"), encoding="utf-8") as fh:
        _refs = sorted(set(re.findall(r'"MSP_KI5Trim/([^"|]+)\|[^"]*"', fh.read())))
    _ki5_manifest = os.path.join(REPO, "scripts", "ki5trim", "manifest.json")
    _sha = {}
    if os.path.isfile(_ki5_manifest):
        with open(_ki5_manifest, encoding="utf-8") as fh:
            _sha = {g["file"]: g["sha256"] for g in json.load(fh)["groups"]}
    else:
        _ki5_bad.append("scripts/ki5trim/manifest.json 不存在")
    _dir = os.path.join(_ki5_media[0], "models_X", "MSP_KI5Trim")
    _have = set(os.listdir(_dir)) if os.path.isdir(_dir) else set()
    if not _have:
        _ki5_bad.append("42/media/models_X/MSP_KI5Trim/ 沒有檔案：先跑 python scripts/ki5trim/build.py")
    for _name in _refs:
        _path = os.path.join(_dir, _name + ".fbx")
        if _name not in _sha:
            _ki5_bad.append(f"{_name}：manifest 沒有這一組")
        elif not os.path.isfile(_path):
            if _have:
                _ki5_bad.append(f"{_name}.fbx 不存在")
        else:
            with open(_path, "rb") as fh:
                if hashlib.sha256(fh.read()).hexdigest() != _sha[_name]:
                    _ki5_bad.append(f"{_name}.fbx 的 SHA-256 與 manifest 不同：重跑 python scripts/ki5trim/build.py")
    _ki5_bad += [f"多餘的檔 {n}" for n in sorted(_have - {r + ".fbx" for r in _refs})]
    if _sha and set(_sha) != set(_refs):
        _ki5_bad.append(f"資料表與 manifest 的群組不一致（{len(_refs)} 對 {len(_sha)}）")
    fail(KI5_LABEL, _ki5_bad) if _ki5_bad else ok(f"{KI5_LABEL}（{len(_refs)} 檔）")

sys.exit(1 if failed else 0)
