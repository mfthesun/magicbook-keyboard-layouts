#!/usr/bin/env python3
"""Проверяет установленные XKB-раскладки MagicBook против .klc (эталон, общий с Windows-версией).
Через libxkbcommon «нажимает» каждую клавишу во всех слоях — обычный, Shift, правый Alt,
Shift+правый Alt и всё то же с CapsLock — и сравнивает символ с .klc; мёртвые клавиши
проверяет через Compose (с ~/.XCompose, если он есть).

  python3 verify_xkb.py Russian_MagicBook.klc English_MagicBook.klc [--xkb-dir DIR] [--dump dump.js]

--xkb-dir  где лежат symbols/ (по умолчанию как у системы: ~/.config/xkb, /usr/share/X11/xkb)
--dump     записать результат для keyboard_check.html (вкладка «Отчёт системы»)"""
import sys, os, re, ctypes, json, argparse, platform, datetime
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from klc2xkb import parse_klc, SC2KEY, DEAD

lib = ctypes.CDLL("libxkbcommon.so.0")
V = ctypes.c_void_p


class RuleNames(ctypes.Structure):
    _fields_ = [(n, ctypes.c_char_p) for n in ("rules", "model", "layout", "variant", "options")]


for fn, res, args in [
    ("xkb_context_new", V, [ctypes.c_int]),
    ("xkb_context_include_path_append", ctypes.c_int, [V, ctypes.c_char_p]),
    ("xkb_context_include_path_append_default", ctypes.c_int, [V]),
    ("xkb_keymap_new_from_names", V, [V, ctypes.POINTER(RuleNames), ctypes.c_int]),
    ("xkb_keymap_mod_get_index", ctypes.c_uint32, [V, ctypes.c_char_p]),
    ("xkb_state_new", V, [V]),
    ("xkb_state_unref", None, [V]),
    ("xkb_state_update_mask", ctypes.c_int, [V] + [ctypes.c_uint32] * 6),
    ("xkb_state_key_get_one_sym", ctypes.c_uint32, [V, ctypes.c_uint32]),
    ("xkb_state_key_get_utf32", ctypes.c_uint32, [V, ctypes.c_uint32]),
    ("xkb_keysym_get_name", ctypes.c_int, [ctypes.c_uint32, ctypes.c_char_p, ctypes.c_size_t]),
    ("xkb_keysym_from_name", ctypes.c_uint32, [ctypes.c_char_p, ctypes.c_int]),
    ("xkb_utf32_to_keysym", ctypes.c_uint32, [ctypes.c_uint32]),
    ("xkb_compose_table_new_from_locale", V, [V, ctypes.c_char_p, ctypes.c_int]),
    ("xkb_compose_state_new", V, [V, ctypes.c_int]),
    ("xkb_compose_state_feed", ctypes.c_int, [V, ctypes.c_uint32]),
    ("xkb_compose_state_get_utf8", ctypes.c_int, [V, ctypes.c_char_p, ctypes.c_size_t]),
    ("xkb_compose_state_reset", None, [V]),
]:
    f = getattr(lib, fn); f.restype = res; f.argtypes = args

LAYERS = ["base", "shift", "altgr", "shiftaltgr", "caps", "capsshift", "capsaltgr", "capsshiftaltgr"]
TITLE = {"base": "обычный", "shift": "Shift", "altgr": "прав.Alt", "shiftaltgr": "Shift+прав.Alt",
         "caps": "CapsLock", "capsshift": "CapsLock+Shift", "capsaltgr": "CapsLock+прав.Alt",
         "capsshiftaltgr": "CapsLock+Shift+прав.Alt"}
COL = {"base": 0, "shift": 1, "altgr": 6, "shiftaltgr": 7}
DEADCHAR = {v: k for k, v in DEAD.items()}
# что даёт «мёртвая клавиша + пробел» в стандартной таблице Compose (и в IBus)
SPACE_STD = {"´": ("'", "´"), "¨": ('"', "¨"), "ˆ": ("^", "ˆ"), "˜": ("~", "˜"), "`": ("`",)}
KBD = {"ru_magicbook": "kbdrumagic", "us_magicbook": "kbdusmagic"}
CTX = None


def make_ctx(xkb_dir):
    if xkb_dir:
        ctx = lib.xkb_context_new(1)  # сначала наш каталог, потом системные
        lib.xkb_context_include_path_append(ctx, os.path.abspath(xkb_dir).encode())
        lib.xkb_context_include_path_append_default(ctx)
        return ctx
    return lib.xkb_context_new(0)  # ~/.config/xkb, ~/.xkb, /usr/share/X11/xkb


def ksname(ks):
    b = ctypes.create_string_buffer(64); lib.xkb_keysym_get_name(ks, b, 64); return b.value.decode()


def klc_title(path):
    m = re.search(r'^KBD\s+\S+\s+"([^"]*)"', open(path, encoding="utf-16").read(), re.M)
    return m.group(1) if m else os.path.basename(path)


def tv(v):
    """значение из .klc -> {t, dead} как в keyboard_check.html"""
    if v is None:
        return None
    return {"t": chr(v[0]), "dead": bool(v[1])}


def expected(cap, vals):
    e = {ln: tv(vals.get(COL[ln])) for ln in COL}
    cb = cap == 1
    e["caps"] = e["shift"] if cb else e["base"]
    e["capsshift"] = e["base"] if cb else e["shift"]
    e["capsaltgr"] = e["altgr"]            # в Windows (Cap=1) CapsLock на слой прав.Alt не влияет
    e["capsshiftaltgr"] = e["shiftaltgr"]
    return e


def same(a, b):
    if not a or not b:
        return not a and not b
    return a["t"] == b["t"] and a["dead"] == b["dead"]


def linux_caps_variant(v):
    """В Linux CapsLock делает заглавными и буквы в слое прав.Alt (ј -> Ј). Это не ошибка."""
    if v and not v["dead"] and len(v["t"]) == 1:
        u = v["t"].upper()
        if len(u) == 1 and u != v["t"]:
            return {"t": u, "dead": False}
    return None


def actual(km, idx, kc, layer, numlock=False):
    mask = 0
    if "shift" in layer: mask |= idx["Shift"]
    if "altgr" in layer: mask |= idx["Mod5"]
    lock = idx["Lock"] if layer.startswith("caps") else 0
    if numlock: lock |= idx["Mod2"]
    st = lib.xkb_state_new(km)
    lib.xkb_state_update_mask(st, mask, 0, lock, 0, 0, 0)
    ks = lib.xkb_state_key_get_one_sym(st, kc)
    u = lib.xkb_state_key_get_utf32(st, kc)
    lib.xkb_state_unref(st)
    n = ksname(ks)
    if n in DEADCHAR:
        return {"t": chr(DEADCHAR[n]), "dead": True}
    if u:
        return {"t": chr(u), "dead": False}
    return None


def check(klc, layout, quiet=False):
    keys, dead = parse_klc(klc)
    names = RuleNames(b"evdev", b"pc105", layout.encode(), b"", b"")
    km = lib.xkb_keymap_new_from_names(CTX, ctypes.byref(names), 0)
    L = {"name": klc_title(klc), "klcFile": os.path.basename(klc), "kbd": KBD.get(layout, layout),
         "xkb": layout, "problems": [], "rows": [], "deadkeys": [], "diffs": [], "notes": []}
    if not km:
        L["problems"].append(f"раскладка {layout} не найдена или не компилируется — она установлена? (./install.sh)")
        print(f"  ОШИБКА: {L['problems'][-1]}")
        return L, 1
    idx = {m: 1 << lib.xkb_keymap_mod_get_index(km, m.encode()) for m in ("Shift", "Lock", "Mod5", "Mod2")}
    n = bad = capsnote = 0
    for sc, (vk, cap, vals) in sorted(keys.items()):
        if sc not in SC2KEY and sc != 0x53:
            continue
        kc = sc + 8
        e = expected(cap, vals)
        row = {"sc": f"{sc:02X}", "vkExp": vk, "vkAct": vk, "cap": str(cap), "exp": e, "act": {}}
        for ln in (["base"] if sc == 0x53 else LAYERS):
            a = actual(km, idx, kc, ln, numlock=(sc == 0x53))
            row["act"][ln] = a
            if e.get(ln) is None and a is None:
                continue
            n += 1
            if same(e.get(ln), a):
                continue
            if ln in ("capsaltgr", "capsshiftaltgr") and any(same(x, a) for x in (
                    linux_caps_variant(e.get(ln)), e.get("altgr"), e.get("shiftaltgr")) if x):
                capsnote += 1
                continue
            bad += 1
            L["diffs"].append({"sc": row["sc"], "vk": vk, "layer": ln, "exp": e.get(ln), "act": a})
            if not quiet:
                print(f"  НЕ СОВПАДАЕТ {layout} {row['sc']} {vk:10s} {TITLE[ln]:24s} "
                      f"ждали {e.get(ln)['t'] if e.get(ln) else '—'!r}, получили {a['t'] if a else '—'!r}")
        L["rows"].append(row)
    if capsnote:
        L["notes"].append(f"CapsLock + прав.Alt: в {capsnote} местах CapsLock меняет регистр букв — так устроен Linux, не ошибка")
    # мёртвые клавиши через Compose
    cn = cbad = spacenote = 0
    if dead:
        loc = os.environ.get("LC_ALL") or os.environ.get("LC_CTYPE") or os.environ.get("LANG") or "C"
        if "UTF-8" not in loc.upper().replace("UTF8", "UTF-8"):
            loc = "en_US.UTF-8"
        tbl = lib.xkb_compose_table_new_from_locale(CTX, loc.encode(), 0)
        if not tbl:
            L["problems"].append("Compose-таблица не загрузилась — мёртвые клавиши не проверены")
        else:
            cs = lib.xkb_compose_state_new(tbl, 0)
            for dk, table in dead.items():
                dks = lib.xkb_keysym_from_name(DEAD[dk].encode(), 0)
                for base, res in table.items():
                    bks = lib.xkb_keysym_from_name(b"space", 0) if base == 0x20 else lib.xkb_utf32_to_keysym(base)
                    lib.xkb_compose_state_reset(cs)
                    lib.xkb_compose_state_feed(cs, dks); lib.xkb_compose_state_feed(cs, bks)
                    buf = ctypes.create_string_buffer(16)
                    lib.xkb_compose_state_get_utf8(cs, buf, 16)
                    got = buf.value.decode()
                    ok = got == chr(res)
                    if not ok and base == 0x20 and got in SPACE_STD.get(chr(dk), ()):
                        ok = True; spacenote += 1   # стандартное поведение Linux/IBus, см. ниже
                    cn += 1
                    item = {"dead": chr(dk), "base": chr(base), "exp": chr(res), "act": got or None, "ok": ok, "note": ""}
                    if not ok:
                        cbad += 1
                        item["note"] = "нет в ~/.XCompose? запустите ./install.sh" if base == 0x20 else ""
                        if not quiet:
                            print(f"  Compose {DEAD[dk]} + {chr(base) if base != 0x20 else 'пробел'}: "
                                  f"ждали «{chr(res)}», получили «{got}»")
                    L["deadkeys"].append(item)
    if spacenote:
        L["notes"].append(f"мёртвая клавиша + пробел: в {spacenote} случаях стандартный символ Linux (' \" ^ ~) "
                          "вместо ´ ¨ ˆ ˜ — не ошибка, сами знаки есть на Shift+прав.Alt+E/U/I/N")
    print(f"{layout}: клавиш×слоёв проверено {n}, несовпадений {bad}; "
          f"мёртвых сочетаний {cn}, несовпадений {cbad}")
    for s in L["notes"]:
        print("  примечание:", s)
    return L, bad + cbad + len(L["problems"])


def system_info():
    info = {"product": "Linux", "build": platform.release()}
    try:
        osr = dict(l.rstrip().split("=", 1) for l in open("/etc/os-release") if "=" in l)
        info["product"] = osr.get("PRETTY_NAME", "Linux").strip('"')
    except OSError:
        pass
    info["displayVersion"] = " / ".join(x for x in (os.environ.get("XDG_CURRENT_DESKTOP"),
                                                       os.environ.get("XDG_SESSION_TYPE")) if x)
    try:
        info["oemModel"] = open("/sys/class/dmi/id/product_name").read().strip()
    except OSError:
        pass
    return info


def main():
    global CTX
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("ru_klc"); ap.add_argument("en_klc")
    ap.add_argument("xkb_dir_pos", nargs="?", help=argparse.SUPPRESS)
    ap.add_argument("--xkb-dir"); ap.add_argument("--dump")
    a = ap.parse_args()
    CTX = make_ctx(a.xkb_dir or a.xkb_dir_pos)
    layouts, total = [], 0
    for klc, lay in ((a.ru_klc, "ru_magicbook"), (a.en_klc, "us_magicbook")):
        L, b = check(klc, lay)
        layouts.append(L); total += b
    print("ИТОГ:", "ВСЁ СОВПАДАЕТ" if total == 0 else f"{total} несовпадений")
    if a.dump:
        d = {"generated": datetime.datetime.now().strftime("%Y-%m-%dT%H:%M:%S"), "os": "linux",
             "system": system_info(), "layouts": layouts,
             "log": [f"{L['name']}: несовпадений {len(L['diffs'])}, "
                     f"мёртвых {sum(1 for x in L['deadkeys'] if not x['ok'])} из {len(L['deadkeys'])}"
                     for L in layouts] + [n for L in layouts for n in L["notes"]]}
        with open(a.dump, "w", encoding="utf-8") as f:
            f.write("window.LAYOUT_DUMP = " + json.dumps(d, ensure_ascii=False, indent=1) + ";\n")
        print("Отчёт для keyboard_check.html:", a.dump)
    sys.exit(1 if total else 0)


if __name__ == "__main__":
    main()
