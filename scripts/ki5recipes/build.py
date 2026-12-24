#!/usr/bin/env python3
"""KI5 缺配方可拆裝零件配方產生器（Issue #48）。

    python scripts/ki5recipes/build.py            # 產生並覆寫 5 個目標檔、印出摘要
    python scripts/ki5recipes/build.py --check    # 不寫檔：跑資料守門 [a][c][d][e][f] 並逐位元比對 5 個目標檔

自足腳本（不依賴 temp/）：依 42.22 載入規則從本機遊戲與 Steam Workshop 讀取現役腳本，
篩選正式服依賴 damnlib 的車輛 MOD（pzscripts.KI5_UNCOVERED 除外）中沒有任何 craftRecipe 產出且可拆裝的非原版零件（148 件），
套用 90 plastic + 43 明確範本（排除 15 件），產出 133 件空殼配方、Lua 資料表與三語 Recipes.json。
零件譯名讀 MinidoracatModLangFor42 的 CH／CN ItemName.json（路徑見 DEFAULT_MODLANG，可用 MODLANG_TRANSLATE_DIR 覆寫）；
ModLang 改了零件譯名，--check 會報 [bytes]，重產即可。
"""
from __future__ import annotations

import argparse
import copy
import difflib
import fnmatch
import json
import os
import re
import sys
from collections import Counter, defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts" / "ki5trim"))
import pzscripts as pzs  # noqa: E402

MOD_ID = "MinidoracatServerPatchFor42"
MOD_42 = ROOT / "MOD" / MOD_ID / "Contents" / "mods" / MOD_ID / "42"
OUT_DATA = MOD_42 / "media" / "lua" / "shared" / "Patches" / "MSP_KI5PartRecipesData.lua"
OUT_SHELL = MOD_42 / "media" / "scripts" / "recipes" / "MSP_KI5PartRecipes.txt"
OUT_TR = {
    lang: MOD_42 / "media" / "lua" / "shared" / "Translate" / lang / "Recipes.json"
    for lang in ("EN", "CH", "CN")
}

DEFAULT_GAME = Path(os.environ.get("PZ_GAME_DIR", "D:/SteamLibrary/steamapps/common/ProjectZomboid"))
DEFAULT_WORKSHOP = Path(os.environ.get("PZ_WORKSHOP_DIR", "D:/SteamLibrary/steamapps/workshop/content/108600"))
DEFAULT_PRODMODS = ROOT / "scripts" / "ki5trim" / "prodmods.txt"
DEFAULT_MODLANG = Path(
    os.environ.get(
        "MODLANG_TRANSLATE_DIR",
        "D:/github/MinidoracatModLangFor42/MOD/MinidoracatModLangFor42/Contents/mods/MinidoracatModLangFor42/42/media/lua/shared/Translate",
    )
)

# damnCraft 石膏翻模（recipes_damnCraft.txt）收得到的 7 個 tag（全小寫比對）
PLASTIC_MOLD_TAGS = {
    "damnlib:damnplasticbumper",
    "damnlib:damnplasticsitesteps",
    "damnlib:damnplasticsidesteps",
    "damnlib:damnplasticpart",
    "damnlib:damnspoiler",
    "damnlib:damnsnorkel",
    "damnlib:damnbodykit",
}

# 排除清單（15 件，每件附理由）
EXCLUDE = {
    "Base.90bmwE30CabrioSideWindows3": "上游標 Obsolete",
    "Base.P19AFenderRight3": "損壞變體",
    "Base.lockMartM577Turret2": "遙控砲塔",
    "Base.E150ChassisFur": "彩蛋車外觀",
    "Base.E150LegFur": "彩蛋車外觀",
    "Base.E150HoodFur": "彩蛋車外觀",
    "Base.E150TrunkDoorFur": "彩蛋車外觀",
    "Base.E150DoorFur": "彩蛋車外觀",
    "Base.E150MysteryMachineSurfboards2": "彩蛋車外觀",
    "Base.FireDeptHosesMedium": "特種裝備",
    "Base.90pierceArrowHoses": "特種裝備",
    "USMIL.Stretcher0": "特種裝備",
    "USMIL.Stretcher1": "特種裝備",
    "Base.KI5CamperJack": "露營車",
    "Base.61shastaCamperWings": "露營車",
}

# 其餘 43 件明確範本對照表（物品全名 -> 範本名）
TEMPLATE_OF = {
    # metalpanel (3)
    "Base.63beetleHPRoof0": "metalpanel",
    "Base.E150Divider": "metalpanel",
    "Base.90pierceArrowLadders": "metalpanel",
    # lights (8)
    "Base.69chargerDaytonaLights3": "lights",
    "Base.76chevyKseriesRoofLights2": "lights",
    "Base.82porsche911SCfogs": "lights",
    "Base.87chevySuburbanRoofLights2": "lights",
    "Base.87toyotaMR2PopupLights3": "lights",
    "Base.93chevyK3500rooflights2": "lights",
    "Base.93fordF350RoofLights2": "lights",
    "Base.fordCVPIpoliceSearchlight": "lights",
    # vinylroof (12)
    "Base.75grandPrixCordovaTypeA3": "vinylroof",
    "Base.75grandPrixCordovaTypeB3": "vinylroof",
    "Base.85gmBbodyVinylRoofBlack": "vinylroof",
    "Base.85gmBbodyVinylRoofBlue": "vinylroof",
    "Base.85gmBbodyVinylRoofBrown": "vinylroof",
    "Base.85gmBbodyVinylRoofMaroon": "vinylroof",
    "Base.85gmBbodyVinylRoofWhite": "vinylroof",
    "Base.85gmBbodyVinylRoofQuarterBlack": "vinylroof",
    "Base.85gmBbodyVinylRoofQuarterBlue": "vinylroof",
    "Base.85gmBbodyVinylRoofQuarterBrown": "vinylroof",
    "Base.85gmBbodyVinylRoofQuarterMaroon": "vinylroof",
    "Base.85gmBbodyVinylRoofQuarterWhite": "vinylroof",
    # window (4)
    "Base.82porsche911targaRoof3": "window",
    "Base.W460RearSplitWindshield2": "window",
    "Base.87toyotaMR2RemovableRoof3": "window",
    "Base.3rdGenChevyCKseriesBackSideWindow2": "window",
    # softtop (1)
    "Base.90bmwE30CabrioRoof3": "softtop",
    # storagelid (3)
    "Base.90fordF350ambCornerStorageLids2": "storagelid",
    "Base.90fordF350ambLeftStorageLids2": "storagelid",
    "Base.90fordF350ambRightStorageLid2": "storagelid",
    # roofrack (2)
    "Base.E150MysteryMachineRoofrack2": "roofrack",
    "Base.89volvo245WagonRoofRails1": "roofrack",
    # sidestep (1)
    "Base.87chevySuburbanSideStepsMudflaps2": "sidestep",
    # mudflaps (1)
    "Base.87toyotaMR2Mudflaps3": "mudflaps",
    # metalbumper (7)
    "Base.91rangeBumperFront0": "metalbumper",
    "Base.91rangeBumperFront1": "metalbumper",
    "Base.91rangeBumperRear0": "metalbumper",
    "Base.93fordCF8000Bumper0": "metalbumper",
    "Base.3rdGenChevyCKseriesBumperFront0": "metalbumper",
    "Base.3rdGenChevyCKseriesBumperFront1": "metalbumper",
    "Base.3rdGenChevyCKseriesBumperRear0": "metalbumper",
    # tiremount (1)
    "Base.M923SpareMount1": "tiremount",
}

TEMPLATE_ORDER = (
    "plastic",
    "lights",
    "vinylroof",
    "softtop",
    "window",
    "metalbumper",
    "sidestep",
    "mudflaps",
    "roofrack",
    "storagelid",
    "metalpanel",
    "tiremount",
)

# 10 個上游參照配方（build 時動態從上游腳本讀取，不手抄）
REF_RECIPES = {
    # 和 86chevyCUCV 的 M101A2.MakeTarp 逐行相同；那條的名字是上游打錯的，改名就找不到，所以不引用它
    "vinylroof": "Base.KI5trailersUtilityMakeTarp",
    "softtop": "Base.63Type2VanMakeBedCover",
    "window": "Base.87toyotaMR2MakeSunRoof",
    "metalbumper": "Base.49powerWagonMakeFrontBumper",
    "sidestep": "Base.3rdGenChevyCKseriesMakeSidesteps",
    "mudflaps": "Base.84mercW460MakeMudflaps",
    "roofrack": "Base.85gmBbodyMakeRoofRails",
    "storagelid": "Base.utilityBedBoxStorageLids",
    "metalpanel": "Base.89defenderMakeBedCap",
    # 同作者另一台軍用卡車的同一種零件（備胎架）
    "tiremount": "Base.86oshkoshP19AMakeSideTireMount",
}

BODY_KEYS = ("timedAction", "time", "Tags", "category", "xpAward", "SkillRequired")
BODY_KEYS_LOWER = {k.lower() for k in BODY_KEYS}

# 2 個自訂範本
CUSTOM_TEMPLATES = {
    "plastic": {
        "keys": [
            "timedAction = Making,",
            "time = 400,",
            "Tags = InHandCraft,",
            "category = Mechanical,",
            "xpAward = Mechanics:10,",
            "SkillRequired = Mechanics:5,",
        ],
        "inputs": [
            "item 10 [damnCraft.BucketStyrofoamPaste],",
            "item 10 [Base.BucketPlasterFull],",
            "item 1 [damnCraft.woodenMoldBox],",
            "item 1 [Base.Garbagebag],",
        ],
    },
    "lights": {
        "keys": [
            "timedAction = Making,",
            "time = 200,",
            "Tags = InHandCraft,",
            "category = Mechanical,",
            "xpAward = Mechanics:2,",
            "SkillRequired = Mechanics:3,",
        ],
        "inputs": [
            "item 2 [Base.SmallSheetMetal],",
            "item 2 [Base.LightBulb],",
            "item 2 [Base.Screws],",
            "item 1 tags[Screwdriver] mode:keep flags[MayDegradeLight;NoBrokenItems],",
        ],
    },
}

LEARN_TEMPLATES = {
    "vinylroof",
    "softtop",
    "window",
    "sidestep",
    "mudflaps",
    "roofrack",
    "storagelid",
    "metalpanel",
    "tiremount",
}

META_OVERRIDE = {
    "Base.90bmwE30CabrioRoof3": "90bmwE30CabrioRoofLid",
}

# 配方改看哪個 MOD 有沒有啟用（預設是零件所在的 MOD）：零件只裝得上的車要另開子 MOD 才會生成時，
# 伺服器沒開子 MOD 就不出現這條配方。Silverado PW 的車輛腳本在 93chevySuburban，生成表只在子 MOD 93chevySilveradoPW；
# Mystery Machine（範本 E150MysteryMachine 只有 86fordE150mm.txt 用）的生成表只在子 MOD 86fordE150mm。
MOD_OVERRIDE = {
    "Base.E150MysteryMachineRoofrack2": "86fordE150mm",
    "Base.93chevySuburbanBumperFront2": "93chevySilveradoPW",
    "Base.93chevySuburbanSpoiler2": "93chevySilveradoPW",
    "Base.93chevySuburbanVisor2": "93chevySilveradoPW",
}

EXPECTED_TOTAL = 133
EXPECTED_CANDIDATES = 148
EXPECTED_EXCLUDE = 15
EXPECTED_PLASTIC = 90


def read_prodmods(prodmods_path: Path) -> tuple[list[str], list[str]]:
    mods, wids = [], []
    for raw in prodmods_path.read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if line.startswith("M "):
            mods.append(line[2:].strip())
        elif line.startswith("W "):
            wids.append(line[2:].strip())
    return mods, wids


def effective_mod_info(mod_dir: Path) -> dict[str, str]:
    merged: dict[str, str] = {}
    candidates = [mod_dir / "mod.info"] + [r / "mod.info" for r in pzs.mod_roots(mod_dir)]
    for p in candidates:
        if p.is_file():
            merged.update(pzs.read_modinfo(p))
    return merged


def parse_requires(req_val: str) -> list[str]:
    if not req_val:
        return []
    return [x.strip().lstrip("\\/") for x in req_val.split(",") if x.strip()]


def kv_dict(blk: pzs.Block) -> dict[str, str]:
    return {k.strip().lower(): v.strip() for k, v in blk.values}


def split_semi(val: str) -> list[str]:
    return [x.strip() for x in val.split(";") if x.strip()]


def full_name(mod: str, name: str) -> str:
    return name if "." in name else f"{mod}.{name}"


def parse_craft_recipe_block(mod: str, blk: pzs.Block, mod_id: str, path: Path, raw_text: str) -> dict:
    kv = kv_dict(blk)
    inputs_raw: list[str] = []
    outputs_tokens: list[str] = []
    mappers: dict[str, dict[str, str]] = {}

    for c in blk.children:
        ctype = c.type.lower()
        if ctype == "inputs":
            for k, v in c.values:
                s = f"{k} = {v}".strip() if v else k.strip()
                if s:
                    inputs_raw.append(s)
        elif ctype == "outputs":
            for k, v in c.values:
                line = f"{k}={v}" if v else k
                stripped = line.strip()
                if not stripped:
                    continue
                m = re.match(r"item\s+[\d.]+\s+(\S+)", stripped, re.I)
                if m:
                    outputs_tokens.append(m.group(1))
                elif "=" not in stripped:
                    tok = stripped.split()[0]
                    if tok:
                        outputs_tokens.append(tok)
        elif ctype == "itemmapper" and c.id:
            mappers[c.id] = {k.strip(): v.strip() for k, v in c.values}

    resolved_outputs: set[str] = set()
    for out_tok in outputs_tokens:
        if out_tok.lower().startswith("mapper:"):
            mname = out_tok.split(":", 1)[1]
            for val in mappers.get(mname, {}).values():
                if val:
                    resolved_outputs.add(full_name("Base", val))
                    if mod != "Base" and "." not in val:
                        resolved_outputs.add(f"{mod}.{val}")
        else:
            resolved_outputs.add(full_name("Base", out_tok))
            if mod != "Base" and "." not in out_tok:
                resolved_outputs.add(f"{mod}.{out_tok}")

    return {
        "full": f"{mod}.{blk.id}",
        "name": blk.id,
        "module": mod,
        "source_mod": mod_id,
        "path": path,
        "raw": raw_text,
        "timedAction": kv.get("timedaction", ""),
        "inputs_raw": inputs_raw,
        "outputs": resolved_outputs,
    }


class PartInfo:
    __slots__ = ("id", "item_type", "specific_item", "has_install", "has_uninstall")

    def __init__(self, pid: str):
        self.id = pid
        self.item_type: str | None = None
        self.specific_item: bool = True
        self.has_install: bool = False
        self.has_uninstall: bool = False


class VehicleInfo:
    def __init__(self, full: str):
        self.full = full
        self.mechanic_type: str | None = None
        self.parts: dict[str, PartInfo] = {}
        self.source_mods: set[str] = set()


def _load_part_info(veh: VehicleInfo, blk: pzs.Block) -> None:
    pid = blk.id
    if not pid:
        return
    p = veh.parts.get(pid)
    if p is None:
        p = veh.parts[pid] = PartInfo(pid)
    for k, v in blk.values:
        kl = k.strip().lower()
        if kl == "itemtype":
            p.item_type = v.strip()
        elif kl == "specificitem":
            p.specific_item = v.strip().lower() != "false"
    for c in blk.children:
        if c.type.lower() == "table":
            cid = (c.id or "").lower()
            if cid == "install":
                p.has_install = True
            elif cid == "uninstall":
                p.has_uninstall = True


class VehicleLoader:
    def __init__(self, templates: dict[str, tuple[str, pzs.Block]]):
        self.templates = templates
        self._tmpl_cache: dict[str, VehicleInfo] = {}

    def get_template(self, spec_name: str, default_mod: str = "Base") -> VehicleInfo | None:
        full = spec_name if "." in spec_name else f"{default_mod}.{spec_name}"
        if full not in self.templates and default_mod != "Base":
            full = f"Base.{spec_name}" if "." not in spec_name else full
        if full not in self.templates:
            return None
        if full not in self._tmpl_cache:
            tmod, tblk = self.templates[full]
            v = VehicleInfo(full)
            self._tmpl_cache[full] = v
            self.load_vehicle_block(v, tblk, tmod)
        return self._tmpl_cache[full]

    def load_vehicle_block(self, veh: VehicleInfo, blk: pzs.Block, mod: str) -> None:
        for e in blk.elements:
            if isinstance(e, tuple):
                k, v = e
                kl = k.strip().lower()
                if kl == "mechanictype":
                    veh.mechanic_type = v.strip()
                elif kl == "template":
                    self._apply_template(veh, v.strip(), mod)
                elif kl == "template!":
                    tname = v.strip()
                    tfull = tname if "." in tname else f"{mod}.{tname}"
                    if tfull not in self.templates:
                        tfull = f"Base.{tname}" if "." not in tname else tfull
                    if tfull in self.templates:
                        tmod, tblk = self.templates[tfull]
                        self.load_vehicle_block(veh, tblk, tmod)
            else:
                if e.type.lower() == "part" and e.id:
                    if "*" in e.id:
                        for pid in list(veh.parts):
                            if fnmatch.fnmatchcase(pid, e.id):
                                b = pzs.Block("part", pid)
                                b.elements = e.elements
                                _load_part_info(veh, b)
                    else:
                        _load_part_info(veh, e)

    def _apply_template(self, veh: VehicleInfo, spec: str, mod: str) -> None:
        ss = [x.strip() for x in spec.split("/")]
        src = self.get_template(ss[0], mod)
        if src is None:
            return
        if len(ss) == 1:
            for pid, p in src.parts.items():
                veh.parts[pid] = copy.deepcopy(p)
        elif len(ss) == 3 and ss[1].lower() == "part":
            if ss[2] == "*":
                for pid, p in src.parts.items():
                    veh.parts[pid] = copy.deepcopy(p)
            elif ss[2] in src.parts:
                veh.parts[ss[2]] = copy.deepcopy(src.parts[ss[2]])


def resolve_part_items(veh: VehicleInfo, part: PartInfo) -> list[str]:
    if not part.item_type:
        return []
    out = []
    for tok in split_semi(part.item_type):
        full = tok if "." in tok else f"Base.{tok}"
        if part.specific_item and veh.mechanic_type:
            full = f"{full}{veh.mechanic_type}"
        out.append(full)
    return out


def extract_recipe_body_lines(raw_text: str, recipe_short_name: str) -> tuple[list[str], list[str]]:
    """從上游腳本原檔擷取指定 craftRecipe 的鍵行與 inputs 行（去掉首尾空白、逐字保留原檔）。"""
    clean = pzs.strip_comments(raw_text)
    pat = re.compile(rf"(?m)^\s*craftRecipe\s+{re.escape(recipe_short_name)}\b")
    m = pat.search(clean)
    if not m:
        raise ValueError(f"找不到參照配方定義: {recipe_short_name}")
    brace_open = clean.find("{", m.end())
    if brace_open == -1:
        raise ValueError(f"參照配方缺少大括號: {recipe_short_name}")

    depth = 1
    pos = brace_open + 1
    n = len(clean)
    while pos < n and depth > 0:
        if clean[pos] == "{":
            depth += 1
        elif clean[pos] == "}":
            depth -= 1
        pos += 1
    if depth != 0:
        raise ValueError(f"參照配方大括號未閉合: {recipe_short_name}")

    block_inner = clean[brace_open + 1 : pos - 1]
    key_lines: list[str] = []
    input_lines: list[str] = []

    depth = 0
    in_inputs = False
    for line in block_inner.splitlines():
        s = line.strip()
        if not s:
            continue
        if depth == 0:
            if s.lower().startswith("inputs"):
                in_inputs = True
                if "{" in s:
                    depth += s.count("{") - s.count("}")
                continue
            if "=" in s:
                k = s.split("=", 1)[0].strip().lower()
                if k in BODY_KEYS_LOWER:
                    key_lines.append(s)
            depth += s.count("{") - s.count("}")
        else:
            if in_inputs:
                if s == "{":
                    depth += 1
                    continue
                if s == "}":
                    depth -= 1
                    if depth == 0:
                        in_inputs = False
                    continue
                if depth == 1:
                    input_lines.append(s)
            depth += s.count("{") - s.count("}")

    if not key_lines or not input_lines:
        raise ValueError(f"參照配方擷取結果為空: {recipe_short_name}")
    return key_lines, input_lines


def compute_need(input_lines: list[str]) -> list[str]:
    """從 inputs 行抽出所有具名物品（[a;b] 兩者都列；tags[...] 不列），依出現順序去重。"""
    need: list[str] = []
    seen: set[str] = set()
    for line in input_lines:
        for br in re.findall(r"(?<!\w)\[([^\]]+)\]", line):
            for tok in br.split(";"):
                tok = tok.strip()
                if not tok:
                    continue
                full = tok if "." in tok else f"Base.{tok}"
                if full not in seen:
                    seen.add(full)
                    need.append(full)
    return need


def build_template_spec(key_lines: list[str], input_lines: list[str]) -> dict:
    body_lines = [f"        {line}" for line in key_lines]
    body_lines.append("        inputs")
    body_lines.append("        {")
    for line in input_lines:
        body_lines.append(f"            {line}")
    body_lines.append("        }")
    return {
        "need": compute_need(input_lines),
        "inputs": len(input_lines),
        "body": "\n".join(body_lines),
        "timedAction": next(
            (ln.split("=", 1)[1].strip().rstrip(",").strip() for ln in key_lines if ln.lower().startswith("timedaction")),
            "",
        ),
        "input_lines_clean": [ln.rstrip(",").strip() for ln in input_lines],
    }


def load_upstream_en_item_names(game: Path, workshop: Path, prod_mods: list[str], prod_wids: list[str]) -> dict[str, str]:
    """收集遊戲與啟用 MOD（不含本 MOD）的 EN ItemName 翻譯表，供翻譯 key 退回查詢。"""
    idx = pzs.index_workshop(workshop, prod_wids)
    roots: list[Path] = [game / "media" / "lua" / "shared" / "Translate" / "EN"]
    for mid in prod_mods:
        if mid == MOD_ID or mid not in idx:
            continue
        _, mdir = idx[mid]
        for r in pzs.mod_roots(mdir):
            en_dir = r / "media" / "lua" / "shared" / "Translate" / "EN"
            if en_dir.is_dir():
                roots.append(en_dir)

    mapping: dict[str, str] = {}
    for en_dir in roots:
        if not en_dir.is_dir():
            continue
        for p in sorted(en_dir.iterdir()):
            if not p.is_file():
                continue
            low = p.name.lower()
            if low.startswith("itemname") and low.endswith(".json"):
                data = json.loads(p.read_text(encoding="utf-8", errors="replace"))
                for k, v in data.items():
                    if isinstance(v, str):
                        mapping[k] = v
            elif low == "itemname_en.txt":
                txt = p.read_text(encoding="utf-8", errors="replace")
                for m in re.finditer(r'^\s*([A-Za-z0-9_.-]+)\s*=\s*"([^"]*)"\s*,?', txt, re.M):
                    mapping[m.group(1)] = m.group(2)
    return mapping


def resolve_en_display_name(item: dict, en_item_names: dict[str, str]) -> str:
    dn = item["DisplayName"]
    if dn in en_item_names:
        return en_item_names[dn]
    if dn.startswith("ItemName_"):
        key = dn
        if key in en_item_names:
            return en_item_names[key]
    prefixed = f"ItemName_{item['full']}"
    if (not dn or dn == item["name"]) and prefixed in en_item_names:
        return en_item_names[prefixed]
    return dn


def lua_quote(s: str) -> str:
    escaped = s.replace("\\", "\\\\").replace('"', '\\"')
    return f'"{escaped}"'


def render_data_lua(templates: dict[str, dict], parts: list[dict]) -> bytes:
    lines = [
        "-- MSP_KI5PartRecipes.lua 的資料表。",
        "-- templates：配方本體（不含 outputs）、會檢查存在的具名材料 need、inputs 行數；每行逐字出自上游現役配方（scripts/ki5recipes/build.py --check 的 [d] 檢查）。",
        "-- parts：上游 mod id、產物、範本、meta（該車雜誌教的既有配方；有它才設 NeedToBeLearn）。配方名固定為 MSPMake<產物短名>。",
        "-- 由 scripts/ki5recipes/build.py 產生，勿手改。",
        "return {",
        "templates = {",
    ]
    for tname in TEMPLATE_ORDER:
        t = templates[tname]
        need_lua = ", ".join(lua_quote(x) for x in t["need"])
        lines.append(f"    {tname} = {{")
        lines.append(f"        need = {{ {need_lua} }},")
        lines.append(f"        inputs = {t['inputs']},")
        lines.append("        body = [[")
        lines.append(t["body"])
        lines.append("        ]],")
        lines.append("    },")
    lines.append("},")
    lines.append("parts = {")
    for p in parts:
        fields = [
            f"mod = {lua_quote(p['mod'])}",
            f"item = {lua_quote(p['item'])}",
            f"template = {lua_quote(p['template'])}",
        ]
        if p.get("meta"):
            fields.append(f"meta = {lua_quote(p['meta'])}")
        lines.append(f"    {{ {', '.join(fields)} }},")
    lines.append("},")
    lines.append("}")
    return ("\n".join(lines) + "\n").encode("utf-8")


def render_shells_txt(parts: list[dict]) -> bytes:
    lines = [
        "/* Generated by scripts/ki5recipes/build.py — do not edit manually. */",
        "module Base",
        "{",
        "\t/* MSP_KI5PartRecipes shells: filled in by shared/Patches/MSP_KI5PartRecipes.lua when the upstream items exist.",
        "\t   Each shell only carries RightClickOnly so the hand-craft list filters it out (HandcraftLogic.filterRecipeList),",
        "\t   and references no item, so a missing KI5 mod cannot break world loading. */",
    ]
    for p in parts:
        lines.append(f"\tcraftRecipe {p['recipe_name']} {{ Tags = RightClickOnly, }}")
    lines.append("}")
    return ("\n".join(lines) + "\n").encode("utf-8")


def render_recipes_json(existing_path: Path, generated_entries: list[tuple[str, str]]) -> bytes:
    existing = json.loads(existing_path.read_text(encoding="utf-8"))
    merged: dict[str, str] = {}
    for k, v in existing.items():
        if not k.startswith("MSPMake"):
            merged[k] = v
    for k, v in generated_entries:
        merged[k] = v
    return (json.dumps(merged, ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def extract_disk_recipe_names() -> dict[str, set[str]]:
    """從磁碟上的 5 個目標檔實際解析出各自含有的 MSPMake* 名稱集合。"""
    out: dict[str, set[str]] = {}
    shell_txt = OUT_SHELL.read_text(encoding="utf-8")
    out["MSP_KI5PartRecipes.txt"] = set(re.findall(r"\bcraftRecipe\s+(MSPMake\S+)", shell_txt))

    data_txt = OUT_DATA.read_text(encoding="utf-8")
    part_items = re.findall(r'item\s*=\s*"([^"]+)"', data_txt)
    out["MSP_KI5PartRecipesData.lua"] = {"MSPMake" + it.split(".", 1)[1] for it in part_items}

    for lang, p in OUT_TR.items():
        j = json.loads(p.read_text(encoding="utf-8"))
        out[f"Translate/{lang}/Recipes.json"] = {k for k in j if k.startswith("MSPMake")}
    return out


def _tag_names(line: str) -> set[str]:
    """一行 input 裡 tags[...] 的 tag 名，轉小寫、去掉預設 namespace base:（原版寫 base:charcoal，KI5 寫 SharpKnife）。"""
    return {
        t.strip().lower().removeprefix("base:")
        for br in re.findall(r"tags\[([^\]]+)\]", line, re.IGNORECASE)
        for t in br.split(";")
        if t.strip()
    }


def validate_gates(
    *,
    candidates_count: int,
    plastic_count: int,
    exclude_count: int,
    unclassified: list[str],
    templates: dict[str, dict],
    parts: list[dict],
    items_db: dict[str, dict],
    upstream_recipes: dict[str, dict],
    damnlib_mod_ids: set[str],
    check_disk_sets: bool,
) -> list[str]:
    errors: list[str] = []

    # (f) 數量斷言
    if candidates_count != EXPECTED_CANDIDATES:
        errors.append(f"[f] 候選缺配方零件應為 {EXPECTED_CANDIDATES} 件，實得 {candidates_count} 件")
    if len(parts) != EXPECTED_TOTAL:
        errors.append(f"[f] 產出零件應為 {EXPECTED_TOTAL} 件，實得 {len(parts)} 件")
    if exclude_count != EXPECTED_EXCLUDE:
        errors.append(f"[f] 排除零件應為 {EXPECTED_EXCLUDE} 件，實得 {exclude_count} 件")
    if plastic_count != EXPECTED_PLASTIC:
        errors.append(f"[f] plastic 零件應為 {EXPECTED_PLASTIC} 件，實得 {plastic_count} 件")
    if unclassified:
        errors.append(f"[f] 尚有 {len(unclassified)} 件未分類零件: {', '.join(unclassified)}")

    # 上游（damnlib 或 KI5 車輛 MOD）現役 craftRecipe 集合；原版配方用過的 tag（原版用得到就一定已註冊）
    ki5_or_damn = damnlib_mod_ids | {"damnlib"}
    up_actions: set[str] = set()
    up_inputs: set[str] = set()
    vanilla_tags: set[str] = set()
    for rec in upstream_recipes.values():
        if rec["source_mod"] in ki5_or_damn:
            if rec["timedAction"]:
                up_actions.add(rec["timedAction"])
            for ln in rec["inputs_raw"]:
                up_inputs.add(ln)
        elif rec["source_mod"] == "pz-vanilla":
            for ln in rec["inputs_raw"]:
                vanilla_tags.update(_tag_names(ln))

    # (d) 範本的每一行 input 與 timedAction 逐字出現在某條上游現役 craftRecipe 裡
    for tname in TEMPLATE_ORDER:
        t = templates[tname]
        if t["timedAction"] not in up_actions:
            errors.append(f"[d] 範本 {tname} 的 timedAction={t['timedAction']!r} 未出現在上游現役 craftRecipe")
        for ln in t["input_lines_clean"]:
            if ln not in up_inputs:
                errors.append(f"[d] 範本 {tname} 的 input {ln!r} 未逐字出現在上游現役 craftRecipe")
            # +／- 行掛在上一行底下、不進 inputs（CraftRecipe.java:549-575），補丁比對 inputs 行數會永遠不符、整個範本 skip
            if ln.startswith(("+", "-")):
                errors.append(f"[d] 範本 {tname} 的 input {ln!r} 以 +／- 開頭，引擎不算進 inputs，補丁的行數判定會失敗")
            # 未註冊的 tag Load 時不報錯（InputScript.java:732），到世界初始化才丟（:884-888），那時補丁已跑完、伺服器開不起來
            for tg in _tag_names(ln):
                if tg not in vanilla_tags and not tg.startswith("damnlib:"):
                    errors.append(f"[d] 範本 {tname} 的 tag {tg!r} 不是原版配方用過的 tag，也不是 damnlib:")

    # (a) 產物與材料都在上游物品定義裡
    for tname in TEMPLATE_ORDER:
        for need_item in templates[tname]["need"]:
            it = items_db.get(need_item)
            if it is None or it["source_mod"] == MOD_ID:
                errors.append(f"[a] 範本 {tname} 的材料 {need_item} 不存在於上游物品定義")

    seen_recipe_names: set[str] = set()
    for p in parts:
        item_full = p["item"]
        rname = p["recipe_name"]
        if rname in seen_recipe_names:
            errors.append(f"[name] 配方名重複: {rname}")
        seen_recipe_names.add(rname)
        if f"Base.{rname}" in upstream_recipes:
            errors.append(f"[name] 上游已存在同名配方: Base.{rname}")

        it = items_db.get(item_full)
        if it is None or it["source_mod"] in ("pz-vanilla", MOD_ID):
            errors.append(f"[a] 產物 {item_full} 不存在於上游（非原版）物品定義")
        # (c) meta 是存在的現役配方（雜誌交集在 compute_all 選 meta 時就保證了）
        meta = p.get("meta")
        if meta and f"Base.{meta}" not in upstream_recipes:
            errors.append(f"[c] {item_full} 的 meta={meta} 不是存在的 Base.* 現役 craftRecipe")

    # (e) 五個檔的 MSPMake* 集合一致
    if check_disk_sets:
        disk_sets = extract_disk_recipe_names()
        expected_set = {p["recipe_name"] for p in parts}
        for label, s in disk_sets.items():
            if s != expected_set:
                only_disk = sorted(s - expected_set)
                only_exp = sorted(expected_set - s)
                errors.append(
                    f"[e] {label} 的 MSPMake* 名稱集合與重算結果不同"
                    f"（多 {len(only_disk)}: {only_disk[:5]}；少 {len(only_exp)}: {only_exp[:5]}）"
                )

    return errors


def compute_all(game: Path, workshop: Path, prodmods_path: Path, modlang_dir: Path) -> dict:
    prod_mods, prod_wids = read_prodmods(prodmods_path)
    idx = pzs.index_workshop(workshop, prod_wids)

    damnlib_mod_ids: set[str] = set()
    for mid in prod_mods:
        if mid not in idx:
            continue
        wid, mdir = idx[mid]
        info = effective_mod_info(mdir)
        reqs = [r.lower() for r in parse_requires(info.get("require", ""))]
        if "damnlib" in reqs and wid not in pzs.KI5_UNCOVERED:
            damnlib_mod_ids.add(mid)

    fm, _, missing_mods = pzs.build_filemap(game, workshop, prod_mods, prod_wids)
    if missing_mods:
        raise RuntimeError(f"prodmods 缺 MOD: {missing_mods}")

    items_db: dict[str, dict] = {}
    all_recipes: dict[str, dict] = {}
    templates_raw: dict[str, tuple[str, pzs.Block]] = {}
    vehicle_blocks: dict[str, list[tuple[str, pzs.Block, str]]] = defaultdict(list)

    for rel in pzs.script_load_list(fm):
        path, mod_id, wid = fm.files[rel]
        raw = path.read_text(encoding="utf-8", errors="replace")
        root = pzs.parse(raw)
        for mod_blk in root.children:
            if mod_blk.type.lower() != "module" or not mod_blk.id:
                continue
            mod = mod_blk.id
            for b in mod_blk.children:
                bt = b.type.lower()
                if bt == "item" and b.id:
                    kv = kv_dict(b)
                    full = f"{mod}.{b.id}"
                    items_db[full] = {
                        "full": full,
                        "name": b.id,
                        "module": mod,
                        "source_mod": mod_id,
                        "wid": wid,
                        "DisplayName": kv.get("displayname", ""),
                        "Tags": split_semi(kv.get("tags", "")),
                        "ItemType": kv.get("itemtype", ""),
                        "LearnedRecipes": split_semi(kv.get("learnedrecipes", "")),
                        "TeachedRecipes": split_semi(kv.get("teachedrecipes", "")),
                    }
                elif bt == "craftrecipe" and b.id:
                    rec = parse_craft_recipe_block(mod, b, mod_id, path, raw)
                    all_recipes[rec["full"]] = rec
                elif bt == "template":
                    ss = b.header.split()
                    if len(ss) == 3 and ss[1].lower() == "vehicle":
                        templates_raw[f"{mod}.{ss[2]}"] = (mod, b)
                elif bt == "vehicle" and b.id:
                    vehicle_blocks[f"{mod}.{b.id}"].append((mod, b, mod_id))

    upstream_recipes = {k: v for k, v in all_recipes.items() if v["source_mod"] != MOD_ID}

    vloader = VehicleLoader(templates_raw)
    vehicles: dict[str, VehicleInfo] = {}
    for vfull, blks in vehicle_blocks.items():
        v = VehicleInfo(vfull)
        for mod, b, mod_id in blks:
            v.source_mods.add(mod_id)
            vloader.load_vehicle_block(v, b, mod)
        vehicles[vfull] = v

    output_to_recipes: dict[str, list[str]] = defaultdict(list)
    for rfull, rec in upstream_recipes.items():
        for out_full in rec["outputs"]:
            output_to_recipes[out_full.lower()].append(rfull)

    ki5_vehicles = {vf: v for vf, v in vehicles.items() if v.source_mods & damnlib_mod_ids}
    part_usage: dict[str, dict] = {}
    for vf, v in sorted(ki5_vehicles.items()):
        veh_ki5_mods = sorted(v.source_mods & damnlib_mod_ids)
        for _, p in v.parts.items():
            inst = p.has_install or p.has_uninstall
            for it_full in resolve_part_items(v, p):
                rec = part_usage.setdefault(
                    it_full,
                    {"item_full": it_full, "installable": False, "veh_mods": set()},
                )
                rec["installable"] = rec["installable"] or inst
                rec["veh_mods"].update(veh_ki5_mods)

    items_lower = {k.lower(): v for k, v in items_db.items()}
    candidates: list[tuple[dict, dict]] = []
    for it_full, u in sorted(part_usage.items()):
        if it_full.lower() in output_to_recipes:
            continue
        it = items_db.get(it_full) or items_lower.get(it_full.lower())
        if it is None or it["source_mod"] == "pz-vanilla" or not u["installable"]:
            continue
        candidates.append((it, u))

    # 分類
    excluded: list[dict] = []
    plastic_list: list[tuple[dict, dict]] = []
    templated_list: list[tuple[dict, dict, str]] = []
    unclassified: list[str] = []
    overlaps: list[str] = []

    for it, u in candidates:
        full = it["full"]
        is_p = bool({t.lower() for t in it["Tags"]} & PLASTIC_MOLD_TAGS)
        is_e = full in EXCLUDE
        is_t = full in TEMPLATE_OF
        if sum([is_p, is_e, is_t]) > 1:
            overlaps.append(full)
        if is_e:
            excluded.append(it)
        elif is_p:
            plastic_list.append((it, u))
        elif is_t:
            templated_list.append((it, u, TEMPLATE_OF[full]))
        else:
            unclassified.append(full)

    cand_set = {it["full"] for it, _ in candidates}
    unused_excl = sorted(set(EXCLUDE) - cand_set)
    unused_tmpl = sorted(set(TEMPLATE_OF) - cand_set)
    unused_mod = sorted(set(MOD_OVERRIDE) - cand_set)
    if overlaps or unused_excl or unused_tmpl or unused_mod:
        msgs = []
        if overlaps:
            msgs.append(f"分類重疊: {overlaps}")
        # 上游補了配方、零件不再可拆裝或物品被刪時，零件會離開候選清單；查明後從 EXCLUDE／TEMPLATE_OF 刪掉那一列
        if unused_excl:
            msgs.append(f"EXCLUDE 多出不在候選清單內的項目（上游已有配方產出、不再可拆裝或物品已刪）: {unused_excl}")
        if unused_tmpl:
            msgs.append(f"TEMPLATE_OF 多出不在候選清單內的項目（上游已有配方產出、不再可拆裝或物品已刪）: {unused_tmpl}")
        if unused_mod:
            msgs.append(f"MOD_OVERRIDE 多出不在候選清單內的項目（上游已有配方產出、不再可拆裝或物品已刪）: {unused_mod}")
        raise RuntimeError("；".join(msgs))

    # 範本建立（10 個從上游讀取、2 個自訂）
    templates: dict[str, dict] = {}
    for tname, spec in CUSTOM_TEMPLATES.items():
        templates[tname] = build_template_spec(spec["keys"], spec["inputs"])
    for tname, ref_full in REF_RECIPES.items():
        rec = upstream_recipes.get(ref_full)
        if not rec:
            raise RuntimeError(f"找不到上游參照配方: {ref_full}")
        key_lines, input_lines = extract_recipe_body_lines(rec["raw"], rec["name"])
        templates[tname] = build_template_spec(key_lines, input_lines)

    # 雜誌索引
    mags_by_mod: dict[str, list[dict]] = defaultdict(list)
    for _, it in sorted(items_db.items()):
        if (
            it["source_mod"] in damnlib_mod_ids
            and it["ItemType"].lower() == "base:literature"
            and (it["LearnedRecipes"] or it["TeachedRecipes"])
        ):
            mags_by_mod[it["source_mod"]].append(it)

    # 組裝 parts（依物品全名排序）
    kept = [(it, u, "plastic") for it, u in plastic_list] + list(templated_list)
    kept.sort(key=lambda x: x[0]["full"])

    parts: list[dict] = []
    no_learn_reasons: list[tuple[str, str, str]] = []
    for it, u, tname in kept:
        full = it["full"]
        short_item = full.split(".", 1)[1]
        recipe_name = "MSPMake" + short_item
        cmods = [it["source_mod"]] if it["source_mod"] in damnlib_mod_ids else sorted(u["veh_mods"])

        meta: str | None = None
        if tname in LEARN_TEMPLATES:
            cmags = [m for cm in cmods for m in mags_by_mod.get(cm, [])]
            if not cmags:
                no_learn_reasons.append((full, tname, f"候選 MOD {cmods} 無任何含 LearnedRecipes 之雜誌"))
            else:
                inter = set(cmags[0]["LearnedRecipes"])
                for m in cmags[1:]:
                    inter &= set(m["LearnedRecipes"])
                if full in META_OVERRIDE:
                    override = META_OVERRIDE[full]
                    if override not in inter:
                        raise RuntimeError(f"{full} 的指定 meta={override} 不在候選雜誌交集中")
                    meta = override
                elif not inter:
                    no_learn_reasons.append((full, tname, f"候選雜誌 LearnedRecipes 交集為空（MOD: {cmods}）"))
                else:
                    ref_short = REF_RECIPES[tname].split(".", 1)[1]
                    if ref_short in inter:
                        meta = ref_short
                    else:
                        meta = next(r for r in cmags[0]["LearnedRecipes"] if r in inter)
        else:
            no_learn_reasons.append((full, tname, "範本設定不學"))

        parts.append(
            {
                "mod": MOD_OVERRIDE.get(full, it["source_mod"]),
                "item": full,
                "template": tname,
                "meta": meta,
                "recipe_name": recipe_name,
                "candidate_mods": cmods,
                "item_obj": it,
            }
        )

    # 翻譯計算
    en_item_names = load_upstream_en_item_names(game, workshop, prod_mods, prod_wids)
    ch_map = json.loads((modlang_dir / "CH" / "ItemName.json").read_text(encoding="utf-8"))
    cn_map = json.loads((modlang_dir / "CN" / "ItemName.json").read_text(encoding="utf-8"))

    en_entries: list[tuple[str, str]] = []
    ch_entries: list[tuple[str, str]] = []
    cn_entries: list[tuple[str, str]] = []
    missing_ch: list[tuple[str, str]] = []
    missing_cn: list[tuple[str, str]] = []

    for p in parts:
        full = p["item"]
        rname = p["recipe_name"]
        en_name = resolve_en_display_name(p["item_obj"], en_item_names)
        en_entries.append((rname, f"Make {en_name}"))

        if full in ch_map:
            ch_entries.append((rname, f"製作{ch_map[full]}"))
        else:
            ch_entries.append((rname, f"製作{en_name}"))
            missing_ch.append((full, en_name))

        if full in cn_map:
            cn_entries.append((rname, f"制作{cn_map[full]}"))
        else:
            cn_entries.append((rname, f"制作{en_name}"))
            missing_cn.append((full, en_name))

    expected_bytes = {
        OUT_DATA: render_data_lua(templates, parts),
        OUT_SHELL: render_shells_txt(parts),
        OUT_TR["EN"]: render_recipes_json(OUT_TR["EN"], en_entries),
        OUT_TR["CH"]: render_recipes_json(OUT_TR["CH"], ch_entries),
        OUT_TR["CN"]: render_recipes_json(OUT_TR["CN"], cn_entries),
    }

    return {
        "candidates_count": len(candidates),
        "plastic_count": len(plastic_list),
        "exclude_count": len(excluded),
        "unclassified": unclassified,
        "templates": templates,
        "parts": parts,
        "items_db": items_db,
        "upstream_recipes": upstream_recipes,
        "damnlib_mod_ids": damnlib_mod_ids,
        "mags_by_mod": mags_by_mod,
        "no_learn_reasons": no_learn_reasons,
        "missing_ch": missing_ch,
        "missing_cn": missing_cn,
        "expected_bytes": expected_bytes,
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="產生 KI5 缺配方可拆裝零件之配方資料與空殼。")
    ap.add_argument("--check", action="store_true", help="不寫檔：跑資料守門並逐位元比對 5 個目標檔")
    ap.add_argument("--game", type=Path, default=DEFAULT_GAME)
    ap.add_argument("--workshop", type=Path, default=DEFAULT_WORKSHOP)
    ap.add_argument("--prodmods", type=Path, default=DEFAULT_PRODMODS)
    ap.add_argument("--modlang", type=Path, default=DEFAULT_MODLANG)
    args = ap.parse_args()

    res = compute_all(args.game, args.workshop, args.prodmods, args.modlang)

    if res["unclassified"]:
        print(f"FAIL: 發現 {len(res['unclassified'])} 件未分類零件:", file=sys.stderr)
        for item_id in res["unclassified"]:
            print(f"  - {item_id}", file=sys.stderr)
        return 1

    if args.check:
        errors = validate_gates(
            candidates_count=res["candidates_count"],
            plastic_count=res["plastic_count"],
            exclude_count=res["exclude_count"],
            unclassified=res["unclassified"],
            templates=res["templates"],
            parts=res["parts"],
            items_db=res["items_db"],
            upstream_recipes=res["upstream_recipes"],
            damnlib_mod_ids=res["damnlib_mod_ids"],
            check_disk_sets=True,
        )
        byte_diffs: list[str] = []
        for path, exp_bytes in res["expected_bytes"].items():
            if not path.is_file():
                byte_diffs.append(f"[bytes] 目標檔不存在: {path.relative_to(ROOT)}")
                continue
            cur_bytes = path.read_bytes()
            if cur_bytes != exp_bytes:
                diff = list(
                    difflib.unified_diff(
                        cur_bytes.decode("utf-8", errors="replace").splitlines(),
                        exp_bytes.decode("utf-8", errors="replace").splitlines(),
                        fromfile=f"disk/{path.relative_to(ROOT).as_posix()}",
                        tofile=f"expected/{path.relative_to(ROOT).as_posix()}",
                        lineterm="",
                    )
                )
                preview = "\n    ".join(diff[:20])
                byte_diffs.append(f"[bytes] {path.relative_to(ROOT).as_posix()} 與重算結果逐位元不同:\n    {preview}")

        all_errors = errors + byte_diffs
        if all_errors:
            print(f"FAIL (--check): 共 {len(all_errors)} 項錯誤:", file=sys.stderr)
            for err in all_errors:
                print(f"  {err}", file=sys.stderr)
            return 1

        learned = sum(1 for p in res["parts"] if p.get("meta"))
        print(
            f"PASS (--check): {len(res['parts'])} 件配方、{len(res['templates'])} 個範本、"
            f"{learned} 件要學、5 檔逐位元一致且資料守門 [a][c][d][e][f] 全過。"
        )
        return 0

    # 寫檔前先跑 [a][c][d][f] 守門
    pre_errors = validate_gates(
        candidates_count=res["candidates_count"],
        plastic_count=res["plastic_count"],
        exclude_count=res["exclude_count"],
        unclassified=res["unclassified"],
        templates=res["templates"],
        parts=res["parts"],
        items_db=res["items_db"],
        upstream_recipes=res["upstream_recipes"],
        damnlib_mod_ids=res["damnlib_mod_ids"],
        check_disk_sets=False,
    )
    if pre_errors:
        print(f"FAIL: 寫檔前資料守門失敗 ({len(pre_errors)} 項):", file=sys.stderr)
        for err in pre_errors:
            print(f"  {err}", file=sys.stderr)
        return 1

    for path, content in res["expected_bytes"].items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)

    # 寫完後檢查 (e)
    post_errors = validate_gates(
        candidates_count=res["candidates_count"],
        plastic_count=res["plastic_count"],
        exclude_count=res["exclude_count"],
        unclassified=res["unclassified"],
        templates=res["templates"],
        parts=res["parts"],
        items_db=res["items_db"],
        upstream_recipes=res["upstream_recipes"],
        damnlib_mod_ids=res["damnlib_mod_ids"],
        check_disk_sets=True,
    )
    if post_errors:
        print(f"FAIL: 寫檔後驗證失敗 ({len(post_errors)} 項):", file=sys.stderr)
        for err in post_errors:
            print(f"  {err}", file=sys.stderr)
        return 1

    # 印出摘要
    tcounts = Counter(p["template"] for p in res["parts"])
    learned_parts = [p for p in res["parts"] if p.get("meta")]
    no_learn_parts = [p for p in res["parts"] if not p.get("meta")]
    print(f"Generated {len(res['parts'])} part recipes (candidates={res['candidates_count']}, excluded={res['exclude_count']})")
    print("Template counts:")
    for tname in TEMPLATE_ORDER:
        print(f"  {tname}: {tcounts[tname]}")
    print(f"NeedToBeLearn=True ({len(learned_parts)}):")
    for p in learned_parts:
        print(f"  {p['item']} ({p['template']}) -> meta={p['meta']}")
    no_learn_by_reason = Counter(r for _, _, r in res["no_learn_reasons"])
    print(f"No NeedToBeLearn ({len(no_learn_parts)}): {dict(no_learn_by_reason)}")
    print(f"Missing CH translations ({len(res['missing_ch'])}): {res['missing_ch']}")
    print(f"Missing CN translations ({len(res['missing_cn'])}): {res['missing_cn']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
