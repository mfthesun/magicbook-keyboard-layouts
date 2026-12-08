#!/usr/bin/env python3
"""klc2c.py — превращает .klc (формат MSKLC) в исходник C раскладки Windows.
Дальше исходник собирается MinGW-w64 в kbdXXXX.dll (см. build.sh).
Использование: python3 klc2c.py layout.klc out.c
Поддерживается то, что используется в наших файлах: состояния 0,1,2,3,6,7,
мёртвые клавиши, Caps Lock (Cap=0/1). Лигатуры и SGCap не поддерживаются."""
import re
import sys

VK_C = {**{c: f"'{c}'" for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"},
        "SPACE": "VK_SPACE", "DECIMAL": "VK_DECIMAL", "OEM_102": "VK_OEM_102",
        "OEM_PLUS": "VK_OEM_PLUS", "OEM_MINUS": "VK_OEM_MINUS",
        "OEM_COMMA": "VK_OEM_COMMA", "OEM_PERIOD": "VK_OEM_PERIOD",
        **{f"OEM_{i}": f"VK_OEM_{i}" for i in range(1, 9)}}

# Скан-код -> VK. Раскладка ПК по позициям (как в kbdus.dll), 0x00..0x7F.
SC2VK = """
VK__none_ VK_ESCAPE '1' '2' '3' '4' '5' '6' '7' '8' '9' '0' VK_OEM_MINUS VK_OEM_PLUS VK_BACK
VK_TAB 'Q' 'W' 'E' 'R' 'T' 'Y' 'U' 'I' 'O' 'P' VK_OEM_4 VK_OEM_6 VK_RETURN
VK_LCONTROL 'A' 'S' 'D' 'F' 'G' 'H' 'J' 'K' 'L' VK_OEM_1 VK_OEM_7 VK_OEM_3 VK_LSHIFT VK_OEM_5
'Z' 'X' 'C' 'V' 'B' 'N' 'M' VK_OEM_COMMA VK_OEM_PERIOD VK_OEM_2 VK_RSHIFT|KBDEXT
VK_MULTIPLY|KBDMULTIVK VK_LMENU VK_SPACE VK_CAPITAL
VK_F1 VK_F2 VK_F3 VK_F4 VK_F5 VK_F6 VK_F7 VK_F8 VK_F9 VK_F10
VK_NUMLOCK|KBDEXT|KBDMULTIVK VK_SCROLL|KBDMULTIVK
VK_HOME|KNUMS VK_UP|KNUMS VK_PRIOR|KNUMS VK_SUBTRACT
VK_LEFT|KNUMS VK_CLEAR|KNUMS VK_RIGHT|KNUMS VK_ADD
VK_END|KNUMS VK_DOWN|KNUMS VK_NEXT|KNUMS VK_INSERT|KNUMS VK_DELETE|KNUMS
VK_SNAPSHOT VK__none_ VK_OEM_102 VK_F11 VK_F12
VK_CLEAR VK_OEM_WSCTRL VK_OEM_FINISH VK_OEM_JUMP VK_EREOF VK_OEM_BACKTAB VK_OEM_AUTO
VK__none_ VK__none_ VK_ZOOM VK_HELP
VK_F13 VK_F14 VK_F15 VK_F16 VK_F17 VK_F18 VK_F19 VK_F20 VK_F21 VK_F22 VK_F23
VK_OEM_PA3 VK__none_ VK_OEM_RESET VK__none_ VK_ABNT_C1 VK__none_ VK__none_ VK_F24
VK__none_ VK__none_ VK__none_ VK__none_ VK_OEM_PA1 VK_TAB VK__none_ VK_ABNT_C2
""".split()
assert len(SC2VK) == 0x7F, len(SC2VK)

E0 = [(0x10, "VK_MEDIA_PREV_TRACK"), (0x19, "VK_MEDIA_NEXT_TRACK"), (0x1D, "VK_RCONTROL"),
      (0x20, "VK_VOLUME_MUTE"), (0x21, "VK_LAUNCH_APP2"), (0x22, "VK_MEDIA_PLAY_PAUSE"),
      (0x24, "VK_MEDIA_STOP"), (0x2E, "VK_VOLUME_DOWN"), (0x30, "VK_VOLUME_UP"),
      (0x32, "VK_BROWSER_HOME"), (0x35, "VK_DIVIDE"), (0x37, "VK_SNAPSHOT"),
      (0x38, "VK_RMENU"), (0x46, "VK_CANCEL"), (0x47, "VK_HOME"), (0x48, "VK_UP"),
      (0x49, "VK_PRIOR"), (0x4B, "VK_LEFT"), (0x4D, "VK_RIGHT"), (0x4F, "VK_END"),
      (0x50, "VK_DOWN"), (0x51, "VK_NEXT"), (0x52, "VK_INSERT"), (0x53, "VK_DELETE"),
      (0x5B, "VK_LWIN"), (0x5C, "VK_RWIN"), (0x5D, "VK_APPS"), (0x5F, "VK_SLEEP"),
      (0x65, "VK_BROWSER_SEARCH"), (0x66, "VK_BROWSER_FAVORITES"),
      (0x67, "VK_BROWSER_REFRESH"), (0x68, "VK_BROWSER_STOP"),
      (0x69, "VK_BROWSER_FORWARD"), (0x6A, "VK_BROWSER_BACK"),
      (0x6B, "VK_LAUNCH_APP1"), (0x6C, "VK_LAUNCH_MAIL"),
      (0x6D, "VK_LAUNCH_MEDIA_SELECT"), (0x1C, "VK_RETURN")]


def parse(path):
    text = open(path, encoding="utf-16").read()
    d = {"states": [], "keys": [], "dead": {}, "names": [], "names_ext": [],
         "names_dead": [], "kbd": None, "desc": ""}
    sec, cur_dead = None, None
    for raw in text.splitlines():
        line = raw.split("//")[0].rstrip()
        if not line.strip():
            continue
        f = [x for x in line.split("\t") if x != ""]
        head = f[0]
        if head in ("KBD", "SHIFTSTATE", "LAYOUT", "DEADKEY", "KEYNAME", "KEYNAME_EXT",
                    "KEYNAME_DEAD", "DESCRIPTIONS", "LANGUAGENAMES", "ENDKBD",
                    "COPYRIGHT", "COMPANY", "LOCALENAME", "LOCALEID", "VERSION"):
            sec = head
            if head == "KBD":
                d["kbd"] = f[1]
            if head == "DEADKEY":
                cur_dead = int(f[1], 16)
                d["dead"][cur_dead] = []
            continue
        if sec == "SHIFTSTATE":
            d["states"].append(int(f[0]))
        elif sec == "LAYOUT":
            d["keys"].append((int(f[0], 16), f[1], f[2], f[3:3 + len(d["states"])]))
        elif sec == "DEADKEY":
            d["dead"][cur_dead].append((int(f[0], 16), int(f[1], 16)))
        elif sec in ("KEYNAME", "KEYNAME_EXT"):
            d["names" if sec == "KEYNAME" else "names_ext"].append(
                (int(f[0], 16), " ".join(f[1:]).strip('"')))
        elif sec == "KEYNAME_DEAD":
            d["names_dead"].append((int(f[0], 16), " ".join(f[1:]).strip('"')))
    return d


def wstr(s):
    return 'L"' + "".join(c if 32 <= ord(c) < 127 and c not in '"\\' else f'" L"\\x{ord(c):04x}" L"'
                          for c in s) + '"'


def main(src, out):
    d = parse(src)
    st = d["states"]
    n = len(st)
    col = {s: i for i, s in enumerate(st)}
    ctrl = col.get(2)
    NONE = "WCH_NONE"
    o = []
    w = o.append
    w("/* Сгенерировано klc2c.py из %s */" % src.split("/")[-1])
    w('#include "kbdtables.h"\n')
    w("KBDDATA USHORT ausVK[] = {")
    w("  " + ",\n  ".join(v.replace("VK__none_", "0xFF") for v in SC2VK))
    w("};\n")
    w("KBDDATA VSC_VK aE0VscToVk[] = {")
    for sc, vk in E0:
        w(f"  {{0x{sc:02X}, {vk} | KBDEXT}},")
    w("  {0, 0}\n};\n")
    w("KBDDATA VSC_VK aE1VscToVk[] = {\n  {0x1D, VK_PAUSE},\n  {0, 0}\n};\n")
    w("KBDDATA VK_TO_BIT aVkToBits[] = {\n  {VK_SHIFT, KBDSHIFT},\n  {VK_CONTROL, KBDCTRL},\n"
      "  {VK_MENU, KBDALT},\n  {0, 0}\n};\n")
    modnum = [str(col[m]) if m in col else "SHFT_INVALID" for m in range(8)]
    w("KBDDATA MODIFIERS CharModifiers = {\n  aVkToBits,\n  7,\n  {" + ", ".join(modnum) + "}\n};\n")

    rows = []

    def row(vk, attr, vals):
        rows.append(f"  {{{vk}, {attr}, {{{', '.join(vals)}}}}},")

    for sc, vk, cap, vals in d["keys"]:
        cells, dead_row = [], [NONE] * n
        has_dead = False
        for i, v in enumerate(vals):
            if v == "-1":
                cells.append(NONE)
            elif v.endswith("@"):
                cells.append("WCH_DEAD")
                dead_row[i] = "0x" + v[:4]
                has_dead = True
            else:
                cells.append("0x" + v)
        row(VK_C[vk], "CAPLOK" if cap == "1" else "0", cells)
        if has_dead:
            row("0xFF", "0", dead_row)

    def std(vk, normal, ctrlch=None):
        v = [NONE] * n
        v[0] = v[1] = normal
        if ctrl is not None and ctrlch:
            v[ctrl] = ctrlch
        row(vk, "0", v)

    std("VK_TAB", "0x0009")
    std("VK_ADD", "0x002b")
    std("VK_SUBTRACT", "0x002d")
    std("VK_MULTIPLY", "0x002a")
    std("VK_DIVIDE", "0x002f")
    std("VK_BACK", "0x0008", "0x007f")
    std("VK_ESCAPE", "0x001b", "0x001b")
    std("VK_RETURN", "0x000d", "0x000a")
    std("VK_CANCEL", "0x0003", "0x0003")
    w(f"KBDDATA VK_TO_WCHARS{n} aVkToWch{n}[] = {{")
    o.extend(rows)
    w("  {0, 0, {" + ", ".join(["0"] * n) + "}}\n};\n")
    w("KBDDATA VK_TO_WCHARS1 aVkToWch1[] = {")
    for i in range(10):
        w(f"  {{VK_NUMPAD{i}, 0, {{0x{0x30 + i:04x}}}}},")
    w("  {0, 0, {0}}\n};\n")
    w("KBDDATA VK_TO_WCHAR_TABLE aVkToWcharTable[] = {")
    w(f"  {{(PVK_TO_WCHARS1)aVkToWch{n}, {n}, sizeof(aVkToWch{n}[0])}},")
    w("  {(PVK_TO_WCHARS1)aVkToWch1, 1, sizeof(aVkToWch1[0])},")
    w("  {NULL, 0, 0}\n};\n")

    if d["dead"]:
        w("KBDDATA DEADKEY aDeadKey[] = {")
        for acc, pairs in d["dead"].items():
            for base, comp in pairs:
                w(f"  {{MAKELONG(0x{base:04x}, 0x{acc:04x}), 0x{comp:04x}, 0}},")
        w("  {0, 0, 0}\n};\n")
        w("KBDDATA WCHAR *aKeyNamesDead[] = {")
        for ch, name in d["names_dead"]:
            w(f'  L"\\x{ch:04x}" {wstr(name)},')
        w("  NULL\n};\n")
    for arr, key in (("aKeyNames", "names"), ("aKeyNamesExt", "names_ext")):
        w(f"KBDDATA VSC_LPWSTR {arr}[] = {{")
        for sc, name in d[key]:
            w(f"  {{0x{sc:02x}, {wstr(name)}}},")
        w("  {0, NULL}\n};\n")

    dead = "aDeadKey" if d["dead"] else "NULL"
    deadn = "aKeyNamesDead" if d["dead"] else "NULL"
    w(f"""KBDDATA KBDTABLES KbdTables = {{
  &CharModifiers,
  aVkToWcharTable,
  {dead},
  aKeyNames,
  aKeyNamesExt,
  {deadn},
  ausVK,
  sizeof(ausVK) / sizeof(ausVK[0]),
  aE0VscToVk,
  aE1VscToVk,
  MAKELONG(KLLF_ALTGR, KBD_VERSION),
  0, 0, NULL,
  4, 0
}};

__declspec(dllexport) PKBDTABLES __stdcall KbdLayerDescriptor(void)
{{
  return &KbdTables;
}}
""")
    open(out, "w", encoding="utf-8").write("\n".join(o))


if __name__ == "__main__":
    main(*sys.argv[1:3])
