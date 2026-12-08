#!/usr/bin/env python3
"""Проверка .klc (Microsoft Keyboard Layout Creator) без Windows.
Запуск:  python3 check_klc.py Russian_MagicBook.klc English_MagicBook.klc
Проверяет формат так же, как его ждёт kbdutool, и рисует клавиатуру по слоям."""
import sys, re

VALID_VK = set("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789") | {
    "SPACE", "DECIMAL", "OEM_1", "OEM_2", "OEM_3", "OEM_4", "OEM_5", "OEM_6", "OEM_7",
    "OEM_8", "OEM_102", "OEM_PLUS", "OEM_MINUS", "OEM_COMMA", "OEM_PERIOD", "ABNT_C1"}
# Обязательные клавиши ANSI-клавиатуры (скан-код -> подпись)
ANSI = [
    ["29", "02", "03", "04", "05", "06", "07", "08", "09", "0a", "0b", "0c", "0d"],
    ["10", "11", "12", "13", "14", "15", "16", "17", "18", "19", "1a", "1b", "2b"],
    ["1e", "1f", "20", "21", "22", "23", "24", "25", "26", "27", "28"],
    ["2c", "2d", "2e", "2f", "30", "31", "32", "33", "34", "35"],
]
SECTION_ORDER = ["KBD", "COPYRIGHT", "COMPANY", "LOCALENAME", "LOCALEID", "VERSION",
                 "SHIFTSTATE", "LAYOUT", "DEADKEY", "KEYNAME", "KEYNAME_EXT",
                 "KEYNAME_DEAD", "DESCRIPTIONS", "LANGUAGENAMES", "ENDKBD"]
STATE_NAMES = {0: "обычный", 1: "Shift", 2: "Ctrl", 3: "Shift+Ctrl",
               6: "правый Alt (AltGr)", 7: "Shift + правый Alt"}


def check(path):
    err, warn = [], []
    raw = open(path, "rb").read()
    if not raw.startswith(b"\xff\xfe"):
        err.append("нет BOM UTF-16 LE — MSKLC может прочитать файл неверно")
    try:
        text = raw.decode("utf-16")
    except UnicodeDecodeError as e:
        print(f"\n### {path}\nОШИБКА: файл не в UTF-16: {e}")
        return False
    if "\n" in text.replace("\r\n", ""):
        warn.append("есть переводы строк без CR (нужен CRLF)")
    lines = [l.split("//")[0].rstrip() for l in text.replace("\r\n", "\n").split("\n")]

    # --- секции ---
    order, sec, cur = [], {}, None
    for l in lines:
        if not l.strip():
            continue
        head = l.split("\t")[0].split(" ")[0]
        if head in SECTION_ORDER:
            cur = head
            if head == "DEADKEY":
                cur = "DEADKEY " + l.split()[1]
            order.append(head)
            sec.setdefault(cur, []).append(l)
        elif cur:
            sec[cur].append(l)
    for need in ["KBD", "SHIFTSTATE", "LAYOUT", "KEYNAME", "KEYNAME_EXT",
                 "DESCRIPTIONS", "LANGUAGENAMES", "ENDKBD"]:
        if need not in order:
            err.append(f"нет секции {need}")
    idx = [SECTION_ORDER.index(s) for s in order]
    if idx != sorted(idx):
        err.append("секции идут не в том порядке: " + " → ".join(order))

    kbd = sec.get("KBD", [""])[0].split("\t")
    name = kbd[1] if len(kbd) > 1 else ""
    if not re.fullmatch(r"[A-Za-z0-9]{1,8}", name):
        err.append(f"имя раскладки «{name}» должно быть 1–8 латинских букв/цифр")

    # --- shift states ---
    states = [int(l.split()[0]) for l in sec.get("SHIFTSTATE", [])[1:]]
    if not states or states[0] != 0:
        err.append("SHIFTSTATE должен начинаться с 0")
    for s in states:
        if s not in STATE_NAMES and s not in (4, 5):
            err.append(f"недопустимое состояние SHIFTSTATE {s}")

    # --- layout ---
    keys, seen_sc, seen_vk, dead_used = {}, set(), set(), set()
    for l in sec.get("LAYOUT", [])[1:]:
        f = [x for x in l.split("\t") if x != ""]
        if not f:
            continue
        sc, vk, cap, vals = f[0].lower(), f[1], f[2], f[3:]
        where = f"клавиша {sc}/{vk}"
        if not re.fullmatch(r"[0-9a-f]{2}", sc):
            err.append(f"{where}: плохой скан-код")
        if sc in seen_sc:
            err.append(f"{where}: скан-код повторяется")
        if vk in seen_vk:
            err.append(f"{where}: VK повторяется")
        seen_sc.add(sc); seen_vk.add(vk)
        if vk not in VALID_VK:
            err.append(f"{where}: неизвестный VK_{vk}")
        if cap not in ("0", "1", "4", "5", "SGCap"):
            err.append(f"{where}: Cap = {cap}, допустимо 0/1/4/5/SGCap")
        if len(vals) != len(states):
            err.append(f"{where}: {len(vals)} значений, а состояний {len(states)}")
        out = {}
        for st, v in zip(states, vals):
            if v == "-1":
                continue
            m = re.fullmatch(r"([0-9a-fA-F]{4})(@?)", v)
            if m:
                ch = chr(int(m.group(1), 16))
                if m.group(2):
                    dead_used.add(m.group(1).lower())
                    ch += "·"  # мёртвая клавиша
                out[st] = ch
            elif len(v) == 1:
                out[st] = v
            elif v == "%%":
                out[st] = "⟨лиг⟩"
            else:
                err.append(f"{where}: непонятное значение «{v}»")
        keys[sc] = out
    for row in ANSI:
        for sc in row:
            if sc not in keys:
                warn.append(f"не описана клавиша скан-код {sc} — она ничего не будет печатать")

    # --- мёртвые клавиши ---
    defined = {k.split()[1].lower() for k in sec if k.startswith("DEADKEY ")}
    for d in dead_used - defined:
        err.append(f"мёртвая клавиша {d}@ используется, но нет секции DEADKEY {d}")
    for d in defined - dead_used:
        warn.append(f"секция DEADKEY {d} есть, но клавиши с {d}@ нет")
    kn_dead = {l.split("\t")[0].lower() for l in sec.get("KEYNAME_DEAD", [])[1:]}
    for d in dead_used - kn_dead:
        err.append(f"нет имени для мёртвой клавиши {d} в KEYNAME_DEAD")
    for k in sec:
        if k.startswith("DEADKEY "):
            for l in sec[k][1:]:
                p = l.split("\t")
                if len(p) < 2 or not all(re.fullmatch(r"[0-9a-fA-F]{4}", x) for x in p[:2]):
                    err.append(f"{k}: плохая строка «{l}»")
    if "0409" not in "".join(sec.get("DESCRIPTIONS", [])):
        warn.append("в DESCRIPTIONS нет строки 0409 (английское имя)")

    # --- отчёт ---
    print(f"\n### {path}  (раскладка «{name}», состояния {states})")
    for e in err:
        print("  ОШИБКА:", e)
    for w in warn:
        print("  внимание:", w)
    if not err and not warn:
        print("  Формат в порядке.")
    for st in states:
        if st in (2, 3):
            continue
        if not any(st in keys.get(sc, {}) for row in ANSI for sc in row):
            continue
        print(f"\n  Слой: {STATE_NAMES.get(st, st)}   (· после символа = мёртвая клавиша)")
        for i, row in enumerate(ANSI):
            cells = []
            for sc in row:
                c = keys.get(sc, {}).get(st, " ")
                c = "⍽" if c == " " else c
                cells.append(f"{c:<2}")
            print("   " + "  " * i + " ".join(f"[{c}]" for c in cells))
        if "56" in keys and st in keys["56"]:
            print(f"   доп. клавиша ISO (слева от Z, если есть): [{keys['56'][st]}]")
    return not err


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    ok = all([check(p) for p in sys.argv[1:]])
    print("\nИтог:", "ошибок нет" if ok else "есть ошибки")
    sys.exit(0 if ok else 1)
