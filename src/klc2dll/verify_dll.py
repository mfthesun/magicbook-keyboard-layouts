#!/usr/bin/env python3
"""Читает собранную kbd*.dll как это делает Windows (PE -> KbdLayerDescriptor ->
таблицы KBDTABLES) и сверяет каждую клавишу и мёртвую клавишу с исходным .klc.
Использование: python3 verify_dll.py kbdrumagic.dll ../Russian_MagicBook.klc"""
import struct
import sys
sys.path.insert(0, __import__("os").path.dirname(__file__))
from klc2c import parse  # noqa: E402

VK = {**{c: ord(c) for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"},
      "SPACE": 0x20, "DECIMAL": 0x6E, "OEM_1": 0xBA, "OEM_PLUS": 0xBB, "OEM_COMMA": 0xBC,
      "OEM_MINUS": 0xBD, "OEM_PERIOD": 0xBE, "OEM_2": 0xBF, "OEM_3": 0xC0, "OEM_4": 0xDB,
      "OEM_5": 0xDC, "OEM_6": 0xDD, "OEM_7": 0xDE, "OEM_8": 0xDF, "OEM_102": 0xE2}
WCH_NONE, WCH_DEAD = 0xF000, 0xF001


class PE:
    def __init__(self, path):
        b = self.b = open(path, "rb").read()
        pe = struct.unpack_from("<I", b, 0x3C)[0]
        assert b[pe:pe + 4] == b"PE\0\0"
        assert struct.unpack_from("<H", b, pe + 4)[0] == 0x8664, "не x64"
        nsec = struct.unpack_from("<H", b, pe + 6)[0]
        optsz = struct.unpack_from("<H", b, pe + 20)[0]
        opt = pe + 24
        self.base = struct.unpack_from("<Q", b, opt + 24)[0]
        exp_rva = struct.unpack_from("<I", b, opt + 112)[0]
        self.secs = []
        for i in range(nsec):
            name, vs, va, rs, ra = struct.unpack_from("<8sIIII", b, opt + optsz + 40 * i)
            self.secs.append((name.rstrip(b"\0").decode(), va, max(vs, rs), ra))
        # экспорт KbdLayerDescriptor
        e = self.off(exp_rva)
        n_names = struct.unpack_from("<I", b, e + 24)[0]
        f_rva, n_rva, o_rva = struct.unpack_from("<III", b, e + 28)
        names = [self.cstr(self.u32(self.off(n_rva) + 4 * i)) for i in range(n_names)]
        assert names == ["KbdLayerDescriptor"], names
        fn = self.u32(self.off(f_rva) + 4 * self.u16(self.off(o_rva)))
        code = b[self.off(fn):self.off(fn) + 8]
        assert code[:3] == b"\x48\x8d\x05" and code[7] == 0xC3, "функция не 'lea rax,[rip+X]; ret'"
        self.tables = fn + 7 + struct.unpack_from("<i", code, 3)[0]
        sec = [s for s in self.secs if s[1] <= self.tables < s[1] + s[2]][0]
        assert sec[0] == ".data", "таблицы должны лежать в секции .data"

    def off(self, rva):
        for _, va, size, ra in self.secs:
            if va <= rva < va + size:
                return ra + rva - va
        raise ValueError(hex(rva))

    def u8(self, o): return self.b[o]
    def u16(self, o): return struct.unpack_from("<H", self.b, o)[0]
    def u32(self, o): return struct.unpack_from("<I", self.b, o)[0]

    def ptr(self, o):
        v = struct.unpack_from("<Q", self.b, o)[0]
        return None if v == 0 else self.off(v - self.base)

    def cstr(self, rva):
        o = self.off(rva)
        return self.b[o:self.b.index(b"\0", o)].decode()

    def wstr(self, o):
        s = ""
        while (c := self.u16(o)):
            s += chr(c)
            o += 2
        return s


def main(dll, klc):
    p, k = PE(dll), parse(klc)
    t = p.off(p.tables)
    mods = p.ptr(t)
    modnum = list(p.b[mods + 10:mods + 18])
    flags = p.u32(t + 80)
    assert flags & 1, "нет флага KLLF_ALTGR"
    # все строки всех таблиц VK_TO_WCHARS
    rows = []
    tab = p.ptr(t + 8)
    while (arr := p.ptr(tab)) is not None:
        n, size = p.u8(tab + 8), p.u8(tab + 9)
        while p.u8(arr):
            rows.append((p.u8(arr), p.u8(arr + 1), [p.u16(arr + 2 + 2 * i) for i in range(n)]))
            arr += size
        tab += 16
    ausvk, nvk = p.ptr(t + 48), p.u8(t + 56)
    errors = 0

    def bad(msg):
        nonlocal errors
        errors += 1
        print("  НЕСОВПАДЕНИЕ:", msg)

    for sc, vkname, cap, vals in k["keys"]:
        vk = VK[vkname]
        if sc < nvk and sc not in (0x53,) and (p.u16(ausvk + 2 * sc) & 0xFF) != vk:
            bad(f"скан-код {sc:02x} -> VK {p.u16(ausvk + 2 * sc) & 0xFF:02x}, ожидался {vk:02x}")
        idx = [i for i, r in enumerate(rows) if r[0] == vk]
        if len(idx) != 1:
            bad(f"VK_{vkname}: строк в таблице {len(idx)}")
            continue
        _, attr, wch = rows[idx[0]]
        if bool(attr & 1) != (cap == "1"):
            bad(f"VK_{vkname}: Caps Lock")
        for state, v in zip(k["states"], vals):
            c = wch[modnum[state]]
            if v == "-1":
                ok = c == WCH_NONE
            elif v.endswith("@"):
                ok = c == WCH_DEAD and rows[idx[0] + 1][0] == 0xFF and \
                     rows[idx[0] + 1][2][modnum[state]] == int(v[:4], 16)
            else:
                ok = c == int(v, 16)
            if not ok:
                bad(f"VK_{vkname} состояние {state}: в DLL {c:04x}, в klc {v}")
    # мёртвые клавиши
    dk = p.ptr(t + 16)
    got = set()
    while dk is not None and p.u32(dk):
        both = p.u32(dk)
        got.add((both >> 16, both & 0xFFFF, p.u16(dk + 4)))
        dk += 8
    want = {(a, b, c) for a, pairs in k["dead"].items() for b, c in pairs}
    if got != want:
        bad(f"мёртвые клавиши: лишние {got - want}, недостающие {want - got}")
    names = p.ptr(t + 40)
    dead_names = []
    while names is not None and p.ptr(names) is not None:
        dead_names.append(p.wstr(p.ptr(names)))
        names += 8
    if len(dead_names) != len(k["names_dead"]):
        bad("имена мёртвых клавиш")
    print(f"{dll}: {len(k['keys'])} клавиш × {len(k['states'])} состояний, "
          f"{len(want)} комбинаций мёртвых клавиш — " + ("всё совпадает" if not errors else f"ошибок: {errors}"))
    return errors == 0


if __name__ == "__main__":
    sys.exit(0 if main(*sys.argv[1:3]) else 1)
