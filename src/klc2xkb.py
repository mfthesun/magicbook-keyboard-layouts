#!/usr/bin/env python3
"""Генерирует XKB-раскладки для Linux из тех же .klc, что и Windows-версия.
  python3 klc2xkb.py Russian_MagicBook.klc English_MagicBook.klc OUTDIR
Создаёт OUTDIR/symbols/{ru_magicbook,us_magicbook}, OUTDIR/rules/evdev.xml,
OUTDIR/magicbook.XCompose."""
import sys, os, re, ctypes

lib = ctypes.CDLL("libxkbcommon.so.0")
lib.xkb_utf32_to_keysym.argtypes = [ctypes.c_uint32]
lib.xkb_utf32_to_keysym.restype = ctypes.c_uint32
lib.xkb_keysym_get_name.argtypes = [ctypes.c_uint32, ctypes.c_char_p, ctypes.c_size_t]

# скан-код set1 -> имя клавиши XKB
SC2KEY = {0x29: "TLDE", 0x2b: "BKSL", 0x39: "SPCE", 0x56: "LSGT"}
for i, sc in enumerate(range(0x02, 0x0e)): SC2KEY[sc] = "AE%02d" % (i + 1)
for i, sc in enumerate(range(0x10, 0x1c)): SC2KEY[sc] = "AD%02d" % (i + 1)
for i, sc in enumerate(range(0x1e, 0x29)): SC2KEY[sc] = "AC%02d" % (i + 1)
for i, sc in enumerate(range(0x2c, 0x36)): SC2KEY[sc] = "AB%02d" % (i + 1)

DEAD = {0x60: "dead_grave", 0xb4: "dead_acute", 0xa8: "dead_diaeresis",
        0x2c6: "dead_circumflex", 0x2dc: "dead_tilde"}
LEVEL_STATES = (0, 1, 6, 7)   # base, Shift, AltGr, Shift+AltGr


def keysym_name(cp):
    ks = lib.xkb_utf32_to_keysym(cp)
    buf = ctypes.create_string_buffer(64)
    lib.xkb_keysym_get_name(ks, buf, 64)
    return buf.value.decode()


def parse_klc(path):
    txt = open(path, encoding="utf-16").read()
    lines = txt.splitlines()
    states, keys, dead = [], {}, {}
    sec, cur = None, None
    for ln in lines:
        s = ln.split("//")[0].strip()
        if not s:
            continue
        w = s.split()
        if w[0] in ("SHIFTSTATE", "LAYOUT", "KEYNAME", "KEYNAME_EXT", "KEYNAME_DEAD",
                    "DESCRIPTIONS", "LANGUAGENAMES", "ENDKBD"):
            sec = w[0]; continue
        if w[0] == "DEADKEY":
            sec = "DEADKEY"; cur = int(w[1], 16); dead.setdefault(cur, {}); continue
        if sec == "SHIFTSTATE":
            states.append(int(w[0]))
        elif sec == "LAYOUT":
            sc = int(w[0], 16)
            cap = int(w[2]) if w[2].isdigit() else w[2]
            vals = {}
            for st, v in zip(states, w[3:3 + len(states)]):
                if v == "-1":
                    vals[st] = None
                else:
                    d = v.endswith("@")
                    vals[st] = (int(v.rstrip("@"), 16), d)
            keys[sc] = (w[1], cap, vals)
        elif sec == "DEADKEY":
            dead[cur][int(w[0], 16)] = int(w[1], 16)
    return keys, dead


def sym(v):
    if v is None:
        return "NoSymbol"
    cp, d = v
    if d:
        return DEAD[cp]
    return keysym_name(cp)


def key_type(cap, l3, l4):
    """Тип клавиши для XKB.
    Cap=0 -> FOUR_LEVEL (CapsLock не трогает клавишу, как в Windows).
    Cap=1 -> CapsLock меняет регистр в обычном слое; Caps+Shift даёт строчную, как в Windows.
      Слой прав.Alt: если там одинаковые символы или пара строчная/заглавная (ј/Ј, å/Å) либо
      строчная буква без пары (π, ß, µ) — FOUR_LEVEL_ALPHABETIC: никаких преобразований регистра,
      Caps+прав.Alt берёт символ Shift+прав.Alt. Иначе (символы без регистра: } {, ₽ Ы, ‘ ’) —
      FOUR_LEVEL_SEMIALPHABETIC: прав.Alt с CapsLock печатает то же, что без него.
      (Преобразование регистра в libxkbcommon 1.6 ломается на µ, поэтому буквы через него не гоним.)"""
    if cap != 1:
        return "FOUR_LEVEL"
    c3 = chr(l3[0]) if l3 and not l3[1] else None
    c4 = chr(l4[0]) if l4 and not l4[1] else None
    if c3 is not None and (c3 == c4 or c3.upper() != c3):
        return "FOUR_LEVEL_ALPHABETIC"
    return "FOUR_LEVEL_SEMIALPHABETIC"


def gen_symbols(keys, name, desc, lang_group_name):
    out = [f'// {desc} — сгенерировано klc2xkb.py из той же .klc, что и Windows-версия',
           'default partial alphanumeric_keys',
           f'xkb_symbols "basic" {{',
           f'    name[Group1] = "{lang_group_name}";']
    for sc in sorted(keys, key=lambda s: SC2KEY.get(s, "ZZZZ")):
        if sc not in SC2KEY:
            continue
        vk, cap, vals = keys[sc]
        syms = [sym(vals.get(st)) for st in LEVEL_STATES]
        typ = key_type(cap, vals.get(6), vals.get(7))
        comment = " ".join("" if vals.get(st) is None else
                           (chr(vals[st][0]) if vals[st][0] > 0x20 else "␣") + ("(dead)" if vals[st][1] else "")
                           for st in LEVEL_STATES)
        out.append(f'    key <{SC2KEY[sc]}> {{ type[Group1]="{typ}", '
                   f'[ {", ".join(syms)} ] }};  // {comment}')
    dec = keys.get(0x53)
    if dec and dec[2].get(0) and dec[2][0][0] == 0x2c:
        out.append('    include "kpdl(comma)"')
    out.append('    include "level3(ralt_switch)"')
    out.append('};')
    return "\n".join(out) + "\n"


def gen_xcompose(dead):
    """Дополнения к стандартному Compose: то, чего там нет или что там иначе."""
    out = ['# MagicBook: мёртвые клавиши как в Windows/macOS-версии (Option+E, U, I, N, `).',
           '# Подключает стандартную таблицу и переопределяет несколько сочетаний.',
           'include "%L"', '']
    for dk, table in dead.items():
        for base, res in sorted(table.items()):
            b = "space" if base == 0x20 else keysym_name(base)
            out.append(f'<{DEAD[dk]}> <{b}> : "{chr(res)}" U{res:04X}')
    return "\n".join(out) + "\n"


EVDEV_XML = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE xkbConfigRegistry SYSTEM "xkb.dtd">
<xkbConfigRegistry version="1.1">
  <modelList/>
  <layoutList>
    <layout>
      <configItem>
        <name>ru_magicbook</name>
        <shortDescription>ru</shortDescription>
        <description>Русская (MagicBook)</description>
        <languageList><iso639Id>rus</iso639Id></languageList>
      </configItem>
    </layout>
    <layout>
      <configItem>
        <name>us_magicbook</name>
        <shortDescription>en</shortDescription>
        <description>English (MagicBook)</description>
        <languageList><iso639Id>eng</iso639Id></languageList>
      </configItem>
    </layout>
  </layoutList>
  <optionList/>
</xkbConfigRegistry>
"""


def main():
    ru_klc, en_klc, outdir = sys.argv[1:4]
    os.makedirs(f"{outdir}/symbols", exist_ok=True)
    os.makedirs(f"{outdir}/rules", exist_ok=True)
    ru, _ = parse_klc(ru_klc)
    en, en_dead = parse_klc(en_klc)
    open(f"{outdir}/symbols/ru_magicbook", "w").write(
        gen_symbols(ru, "ru_magicbook", "Русская (MagicBook)", "Русская (MagicBook)"))
    open(f"{outdir}/symbols/us_magicbook", "w").write(
        gen_symbols(en, "us_magicbook", "English (MagicBook)", "English (MagicBook)"))
    open(f"{outdir}/rules/evdev.xml", "w").write(EVDEV_XML)
    open(f"{outdir}/magicbook.XCompose", "w").write(gen_xcompose(en_dead))
    print("ok:", outdir)


if __name__ == "__main__":
    main()
