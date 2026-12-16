"""Проверка русского перевода и вёрстки перед сборкой: синтаксис, .toc, Locale.lua, %s/%d, UI-лимиты.

    py -3 tools/ru/check.py
    py -3 tools/ru/check.py --ui-audit   (подробный отчёт по всем коротким UI-строкам и кнопкам)

Lua в системе может не быть, поэтому файлы переводов проверяются строгим разбором: внутри таблицы
каждая строка — либо комментарий/пустая, либо целиком запись  ["строка"] = "строка",
Дополнительно проверяются:
  1) Инварианты патчей вёрстки Lua (чтобы merge main -> ru случайно не затёр относительные привязки);
  2) Антипаттерн `:SetLabel(...); ...:SetWidth(...)` в UI/*.lua;
  3) Жёсткие лимиты длины для узких кнопок/колонок в ruRU.lua.
Код возврата 0 — всё в порядке.
"""
import argparse
import ast
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import names  # noqa: E402  (разбор строк Lua)
import sync_ui  # noqa: E402  (сверка с немецким)

sys.stdout.reconfigure(encoding="utf-8")
ADDON = names.ADDON
errors = []
warnings = []


def unquote(s):
    try:
        return ast.literal_eval(s)
    except Exception:
        return s[1:-1] if len(s) >= 2 else s


def check_table(path, opener):
    lines = path.read_text(encoding="utf-8").splitlines()
    try:
        start = lines.index(opener)
    except ValueError:
        errors.append(f"{path.name}: нет строки {opener!r}")
        return 0
    if lines[-1] != "} end":
        errors.append(f"{path.name}: последняя строка не '}} end'")
    keys, count = set(), 0
    for n, line in enumerate(lines[start + 1:-1], start + 2):
        s = line.strip()
        if not s or s.startswith("--"):
            continue
        try:
            if not s.startswith("["):
                raise ValueError("не запись")
            key, i = names.parse(s, 1)
            i = names.skip(s, i)
            if s[i] != "]":
                raise ValueError("нет ]")
            i = names.skip(s, i + 1)
            if s[i] != "=":
                raise ValueError("нет =")
            value, i = names.parse(s, i + 1)
            i = names.skip(s, i)
            if s[i:] != ",":
                raise ValueError(f"после значения {s[i:]!r}")
            if not isinstance(key, str) or not isinstance(value, str):
                raise ValueError("ключ или значение не строка")
        except (ValueError, IndexError, AttributeError) as e:
            errors.append(f"{path.name}:{n}: {e}: {s[:100]}")
            continue
        if key in keys:
            errors.append(f"{path.name}:{n}: ключ повторяется: {key[:80]}")
        keys.add(key)
        count += 1
    return count


def check_ui_layout(ru_map, de_map, verbose=False):
    # 1. Инварианты Lua-патчей (защита от потери при merge main -> ru)
    invariants = [
        ("UI/Widgets.lua", "math.max(400, total + 36)", "UI.Confirm: авто-ширина и центрирование 3 кнопок"),
        ("UI/Widgets.lua", 'if str:find("[\\208\\209]") then', "UI.SmallCaps: кириллица одним FontString без разрыва первой буквы"),
        ("UI/Widgets.lua", "if label:GetWidth() > cw - 4 then", "UI.ColumnHeader: авто-уменьшение шрифта под ширину колонки"),
        ("UI/CraftList.lua", 'amount:SetPoint("RIGHT", add, "LEFT"', "CL.RecipeBar: привязка amount слева от + Список"),
        ("UI/CraftList.lua", "local W = 410", "CraftList: расширенная ширина окна (410 px)"),
        ("UI/ProfessionRecipes.lua", "recipeBar:GetWidth()", "Details: textW учитывает реальную ширину RecipeBar"),
        ("UI/GuildGames.lua", 'f.yes:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT"', "GuildGames invite: центрирование 3 кнопок"),
        ("UI/Armory.lua", 'r.own:SetPoint("RIGHT", r.go, "LEFT"', "Armory pieceRow: r.own привязан слева от кнопки Показать"),
        ("UI/GearPlanner.lua", "suggestAllBtn:GetWidth()", "GearPlanner: title сдвигается после suggestAllBtn"),
        ("UI/GearPlanner.lua", 'l:SetPoint("RIGHT", eb, "LEFT"', "GearPlanner weights: ограничение ширины подписи стата"),
        ("UI/GearPlanner.lua", 'r.val:SetPoint("RIGHT", r.star, "LEFT", -8 - btnW', "GearPlanner row: r.val сдвигается левее r.chain"),
        ("UI/GearPlanner.lua", 'SetPoint("RIGHT", r.map, "LEFT"', "GearPlanner QuestChain: текст привязан слева от Карта"),
        ("UI/SkillUpUI.lua", 'ghint:SetPoint("RIGHT", gsend, "LEFT"', "SkillUp guide: подсказка слева от Send to Auctionator"),
        ("UI/RunTracker.lua", "local limit = math.max(20, cw - 10)", "RunTracker footer: заголовок колонки ограничен шириной cw"),
        ("AHScan.lua", "btn:SetLabel(t)", "AHScan: кнопка пересчитывает размер через SetLabel"),
        ("UI/AHTab.lua", '{ "lvl", N"Level", 62 }', "AHTab COLS: колонка Уровень расширена (62 px вместо 44 px)"),
        ("UI/Professions.lua", "hsf:SetScrollChild(homeChild)", "Professions homeView: прокрутка ScrollFrame, чтобы Ближайшие учителя не вылезали за окно"),
        ("UI/Professions.lua", 'favorButton._label:SetPoint("RIGHT", favorText, "LEFT"', "Professions SideNav: подпись Благосклонности ограничена слева от счётчика"),
        ("UI/Dungeons.lua", 'b._label:SetPoint("RIGHT",b.count,"LEFT"', "Dungeons SideNav: подпись ограничена слева от счётчика"),
        ("UI/Dungeons.lua", "math.max(44, newW)", "Dungeons row: ширина бейджа НОВОЕ учитывается до maxName"),
        ("UI/Dungeons.lua", 't.name:SetPoint("RIGHT",tag,"LEFT",-6,0)', "Dungeons tiles: название привязано слева от бейджа НОВОЕ"),
        ("UI/Search.lua", "local function lowCyr", "Search: регистронезависимый поиск по кириллице и ё/е"),
    ]
    for rel, needle, desc in invariants:
        p = ADDON / rel
        if not p.exists():
            errors.append(f"{rel}: файл отсутствует ({desc})")
            continue
        if needle not in p.read_text(encoding="utf-8"):
            errors.append(f"{rel}: потерян патч вёрстки ({desc}; не найдено {needle!r})")

    # 2. Проверка антипаттерна SetLabel -> SetWidth, сбор GoldButton и жёстких RIGHT-соседей
    anti_re = re.compile(r':SetLabel\([^;\n]+\)\s*;\s*[\w\.]*:SetWidth\(')
    gb_re = re.compile(r'GoldButton\([^,]+,\s*([^,]+),\s*(\d+),\s*(\d+)(?:,\s*([^,]+))?(?:,\s*(\d+))?')
    l_re = re.compile(r'L\["((?:[^"\\]|\\.)*)"\]')
    right_btn_re = re.compile(r'SetPoint\("[^"]*RIGHT"\s*,\s*(?:([^,]+?)\s*,\s*"[^"]*"\s*,\s*)?(-\d+)\s*,')

    audit_rows = []
    short_text_rows = []
    seen_short = set()
    for p in sorted(ADDON.rglob("*.lua")):
        rel = p.relative_to(ADDON).as_posix()
        if rel.startswith("Locales/") or rel.startswith("Data/"):
            continue
        lines = p.read_text(encoding="utf-8").splitlines()
        for idx, line in enumerate(lines, 1):
            if anti_re.search(line):
                errors.append(f"{rel}:{idx}: SetWidth() после SetLabel() сбрасывает GoldButton:fit(): {line.strip()[:100]}")
            for m in gb_re.finditer(line):
                expr, w, h = m.group(1).strip(), int(m.group(2)), int(m.group(3))
                has_icon = m.group(4) and m.group(4).strip() != "nil"
                fsize = int(m.group(5)) if m.group(5) else 12
                cw = 6.7 if fsize <= 11 else (7.3 if fsize == 12 else 7.8)
                for k in l_re.findall(expr):
                    r = ru_map.get(k, k)
                    d = de_map.get(k, k)
                    est = round(len(r) * cw + 18 + (h - 3 if has_icon else 0))
                    if est > w + 12 or len(r) > max(len(k), len(d)) + 4:
                        audit_rows.append((est - w, rel, idx, w, est, k, d, r))
                    # Поиск жёсткого отрицательного RIGHT-отступа у кнопки и соседа (как r.chain + r.val)
                    if est > w + 4:
                        btn_rm = right_btn_re.search(line)
                        if btn_rm:
                            btn_rel = (btn_rm.group(1) or "parent").strip()
                            btn_right = -int(btn_rm.group(2))
                            btn_left = btn_right + est
                            for j in range(max(1, idx - 18), min(len(lines) + 1, idx + 19)):
                                if j == idx or lines[j - 1].lstrip().startswith("--"):
                                    continue
                                if "GoldButton" in lines[j - 1] or "SetSize(" in lines[j - 1] or "SetWidth(" in lines[j - 1]:
                                    continue
                                nm = right_btn_re.search(lines[j - 1])
                                if nm:
                                    n_rel = (nm.group(1) or "parent").strip()
                                    n_right = -int(nm.group(2))
                                    if n_rel == btn_rel and btn_right + w <= n_right < btn_left:
                                        warnings.append(
                                            f"{rel}:{idx}/{j}: выросшая кнопка [{k!r}] (~{est}px от -{btn_right} относительно {btn_rel}) "
                                            f"может задеть соседний отступ -{n_right}"
                                        )

            # Короткие текстовые метки (не-GoldButton, не тултипы) заметно длиннее EN/DE
            ls = line.strip()
            if not ls.startswith("--") and "AddLine(" not in line and "GameTooltip" not in line and "FLT.Msg" not in line:
                for m in re.finditer(r'(?:L\["|N")((?:[^"\\]|\\.)*)"', line):
                    k = m.group(1)
                    if k in seen_short or len(k) > 18:
                        continue
                    r = ru_map.get(k)
                    d = de_map.get(k)
                    if r and d:
                        mx = max(len(k), len(d))
                        if len(r) - mx >= 6 and len(r) / max(1, mx) >= 1.55:
                            seen_short.add(k)
                            short_text_rows.append((len(r) - mx, rel, idx, k, d, r))

    # 3. Жёсткие лимиты для тесных фиксированных/ограниченных слотов в ruRU.lua
    tight_limits = {
        "+ List": 10,
        "Craft": 10,
        "craft %s": 12,
        "Mobs XP": 10,
        "Chain": 9,
        "%d Favor recipes": 16,
        "How to earn Favor": 18,
        "Gold won": 12,
        "Gold lost": 12,
        "Won-Lost": 12,
        "Cheap Upgrade Scan": 18,
        "Show offline": 22,
        "Snooze 30 min": 16,
        "Skill-up": 14,
        "Clear wishlist": 18,
        "Spell Penetration": 24,
        "Weapon DPS (main hand)": 25,
        "Weapon DPS (off hand)": 25,
        "Weapon DPS (ranged, wand)": 28,
        "Weapon speed (main hand)": 26,
        "Weapon speed (off hand)": 26,
        "Use auction prices (Auctionator / TSM)": 32,
        "Add loot value to gold": 28,
        "Hide green items in loot rolls": 29,
        "Hide loot-roll button": 26,
        "Upgrade": 10,
        "Item Level": 14,
        "Filter": 10,
        "Refresh": 12,
        "Forget": 10,
        "Import from Pawn": 16,
        "Export to Pawn": 16,
        "Copy for TSM": 20,
        "%d recipes": 10,
        "%d known": 10,
        "Skill %s  |cff9d9d9d|  %d known|r": 34,
        "Merchant's Favor": 18,
        "You have %s Favor": 16,
        "how to earn it": 14,
        "Territory": 9,
        "Crafts": 7,
        "Test roll": 9,
    }
    for k, max_len in tight_limits.items():
        val = ru_map.get(k)
        if val is not None and len(val) > max_len:
            errors.append(
                f"ruRU.lua: слишком длинный перевод для тесного элемента [{k!r}] = {val!r} "
                f"({len(val)} > лимита {max_len} символов)"
            )

    # 4. Поиск новых раздутых коротких строк, превышающих заявленную ширину GoldButton
    for over, rel, idx, w, est, k, d, r in sorted(audit_rows, reverse=True):
        if over > 4 and len(r) - max(len(k), len(d)) >= 6 and k not in tight_limits:
            warnings.append(
                f"{rel}:{idx} (w={w}, ~{est}px): RU={r!r} ({len(r)}) заметно длиннее "
                f"EN={k!r} ({len(k)}) / DE={d!r} ({len(d)})"
            )

    if verbose:
        if audit_rows:
            print("\n=== UI-Аудит кнопок GoldButton (RU > заявленной w+12px или > max(EN,DE)+4) ===")
            for over, rel, idx, w, est, k, d, r in sorted(audit_rows, reverse=True):
                print(f"  {rel}:{idx} w={w:3d} ~{est:3d}px | EN={k!r} ({len(k)}) | DE={d!r} ({len(d)}) | RU={r!r} ({len(r)})")
        if short_text_rows:
            print("\n=== UI-Аудит коротких текстовых меток (не кнопки; RU >= +6 симв. и >= 1.55x от EN/DE) ===")
            for diff, rel, idx, k, d, r in sorted(short_text_rows, reverse=True):
                print(f"  {rel}:{idx} +{diff:2d} | EN={k!r} ({len(k)}) | DE={d!r} ({len(d)}) | RU={r!r} ({len(r)})")


ap = argparse.ArgumentParser(add_help=False)
ap.add_argument("--ui-audit", action="store_true")
args, _ = ap.parse_known_args()

ui = check_table(ADDON / "Locales" / "ruRU.lua", "FLT.LOCALES.ruRU = function() return {")
nm = check_table(ADDON / "Locales" / "Names_ruRU.lua", "FLT.NAME_LOCALES.ruRU = function() return {")
print(f"ruRU.lua: {ui} строк интерфейса; Names_ruRU.lua: {nm} названий")

toc = (ADDON / "OneForAll.toc").read_text(encoding="utf-8-sig").splitlines()
listed = [t.strip().replace("\\", "/") for t in toc if t.strip() and not t.startswith("#")]
for f in ("Locales/ruRU.lua", "Locales/Names_ruRU.lua"):
    if f not in listed:
        errors.append(f"OneForAll.toc: нет {f}")
for f in listed:
    if not (ADDON / f).exists():
        errors.append(f"OneForAll.toc: файла нет на диске: {f}")
if listed.index("Locales/ruRU.lua") < listed.index("Locales/Locale.lua"):
    errors.append("OneForAll.toc: ruRU.lua подключён раньше Locale.lua")
version = next((t.split(":", 1)[1].strip() for t in toc if t.startswith("## Version")), "?")

locale = (ADDON / "Locales" / "Locale.lua").read_text(encoding="utf-8")
if not re.search(r'\{\s*key\s*=\s*"ruRU"\s*,\s*label\s*=\s*"Русский"\s*\}', locale):
    errors.append("Locale.lua: в FLT.LANGUAGES нет русского")

de = sync_ui.entries(ADDON / "Locales" / "deDE.lua")
ru = sync_ui.entries(ADDON / "Locales" / "ruRU.lua")
missing = [k for k in de if k not in ru]
bad = [k for k, v in ru.items() if sync_ui.placeholders(k) != sync_ui.placeholders(v)]
for k in bad:
    errors.append(f"ruRU.lua: не совпадают %s/%d: {k[:80]}")

de_map = {unquote(k): unquote(v) for k, v in de.items()}
ru_map = {unquote(k): unquote(v) for k, v in ru.items()}
check_ui_layout(ru_map, de_map, verbose=args.ui_audit)

print(f"Версия аддона {version}; строк без перевода (будут по-английски): {len(missing)}; UI-предупреждений: {len(warnings)}")
if warnings:
    print("ПРЕДУПРЕЖДЕНИЯ ПО ДЛИНЕ UI (проверьте в игре при возможности):")
    for w in warnings:
        print("  -", w)

if errors:
    print("ОШИБКИ:")
    for e in errors:
        print("  -", e)
    sys.exit(1)
print("Проверка пройдена.")
