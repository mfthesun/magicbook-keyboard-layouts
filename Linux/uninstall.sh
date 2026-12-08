#!/usr/bin/env bash
# Удаление раскладок MagicBook и возврат настроек, которые были до ./install.sh
set -uo pipefail
CFG="${XDG_CONFIG_HOME:-$HOME/.config}"
XKB="$CFG/xkb"
STATE="$CFG/magicbook-layouts"

# 1. Сначала вернуть список раскладок, сохраняя изменения пользователя после установки
if command -v gsettings >/dev/null && gsettings list-keys org.gnome.desktop.input-sources >/dev/null 2>&1; then
  CUR=$(gsettings get org.gnome.desktop.input-sources sources 2>/dev/null || true)
  if echo "$CUR" | grep -q magicbook; then
    BAK=""
    [ -f "$STATE/gnome-sources.bak" ] && BAK=$(cat "$STATE/gnome-sources.bak")
    NEW=$(python3 - "$CUR" "$BAK" <<'PY'
import sys, ast

def parse_sources(raw):
    s = raw.replace("@a(ss) ", "").strip()
    if s in ("", "[]"):
        return []
    return list(ast.literal_eval(s))

cur = parse_sources(sys.argv[1])
bak = parse_sources(sys.argv[2]) if len(sys.argv) > 2 else []

orig_ru = next((n for k, n in bak if k == "xkb" and n.split("+")[0] == "ru"), "ru")
orig_us = next((n for k, n in bak if k == "xkb" and n.split("+")[0] == "us"), "us")

out, have = [], set()
for kind, name in cur:
    if kind == "xkb" and name == "ru_magicbook":
        name = orig_ru
    elif kind == "xkb" and name == "us_magicbook":
        name = orig_us
    if (kind, name) in have:
        continue
    have.add((kind, name))
    out.append((kind, name))

print("[" + ", ".join(f"('{k}', '{n}')" for k, n in out) + "]")
PY
)
    gsettings set org.gnome.desktop.input-sources sources "$NEW"
    echo "GNOME: magicbook удалены из списка раскладок: $NEW"
  fi
fi

if [ -f "$STATE/kxkbrc.bak" ]; then
  cp "$STATE/kxkbrc.bak" "$CFG/kxkbrc"; echo "KDE: kxkbrc восстановлен"
elif [ -f "$STATE/kxkbrc.created" ]; then
  rm -f "$CFG/kxkbrc"; echo "KDE: kxkbrc удалён (его не было до установки)"
fi
dbus-send --session --type=signal --reload-config /Layouts org.kde.keyboard.reloadConfig 2>/dev/null || true

# 2. Файлы раскладок (удаляем из evdev.xml только ru_magicbook и us_magicbook)
remove_evdev_layouts() {
  local xml="$1" created_flag="$2" use_sudo="${3:-0}"
  [ -f "$xml" ] || return 0
  local run=()
  [ "$use_sudo" = 1 ] && run=(sudo)
  local remaining
  remaining=$("${run[@]}" python3 - "$xml" <<'PY'
import sys, xml.etree.ElementTree as ET
path = sys.argv[1]
t = ET.parse(path)
root = t.getroot()
ll = root.find("layoutList")
if ll is not None:
    for lay in list(ll.findall("layout")):
        ci = lay.find("configItem")
        nm = ci.find("name") if ci is not None else None
        if nm is not None and (nm.text or "").strip() in ("ru_magicbook", "us_magicbook"):
            ll.remove(lay)
    rem = len(ll.findall("layout"))
else:
    rem = 0
ET.indent(t)
open(path, "w", encoding="utf-8").write(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<!DOCTYPE xkbConfigRegistry SYSTEM "xkb.dtd">\n'
    + ET.tostring(root, encoding="unicode") + "\n"
)
print(rem)
PY
)
  if [ -f "$created_flag" ] && [ "${remaining:-1}" = "0" ]; then
    "${run[@]}" rm -f "$xml"
  fi
}

rm -f "$XKB/symbols/ru_magicbook" "$XKB/symbols/us_magicbook"
remove_evdev_layouts "$XKB/rules/evdev.xml" "$STATE/evdev.xml.created" 0
rmdir "$XKB/symbols" "$XKB/rules" "$XKB" 2>/dev/null || true

# 3. ~/.XCompose и ~/.config/ibus/Compose — убрать наш блок
for pair in "$HOME/.XCompose:XCompose" "$CFG/ibus/Compose:ibusCompose"; do
  f="${pair%%:*}"; tag="${pair##*:}"
  [ -f "$f" ] || continue
  python3 - "$f" <<'PY'
import sys; p=sys.argv[1]; b="# >>> magicbook-layouts >>>"; e="# <<< magicbook-layouts <<<"
s=open(p).read()
if b in s and e in s:
    i=s.index(b); j=s.index(e)+len(e)
    open(p,"w").write((s[:i].rstrip("\n")+"\n" if s[:i].strip() else "")+s[j:].lstrip("\n"))
PY
  [ -f "$STATE/$tag.created" ] && [ ! -s "$f" ] && rm -f "$f"
done
rmdir "$CFG/ibus" 2>/dev/null || true
rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/ibus/compose" 2>/dev/null || true
systemctl --user is-active --quiet org.freedesktop.IBus.session.GNOME.service 2>/dev/null && systemctl --user restart org.freedesktop.IBus.session.GNOME.service 2>/dev/null || true

# 4. Системная копия (если ставили с --system)
if [ -f "$STATE/gdm-installed" ]; then
  sudo rm -f /etc/dconf/db/gdm.d/90-magicbook-keyboard
  [ -f "$STATE/gdm-profile.created" ] && sudo rm -f /etc/dconf/profile/gdm
  sudo dconf update 2>/dev/null || true
  echo "Экран входа: раскладки MagicBook убраны"
fi
if [ -f "$STATE/system-installed" ]; then
  sudo rm -f /usr/share/X11/xkb/symbols/ru_magicbook /usr/share/X11/xkb/symbols/us_magicbook
  remove_evdev_layouts /etc/xkb/rules/evdev.xml "$STATE/etc-evdev.created" 1
  sudo rm -f /etc/xkb/rules/evdev.xml.magicbook-bak
  sudo rmdir /etc/xkb/rules /etc/xkb 2>/dev/null || true
fi

rm -rf "$STATE"
echo "Раскладки MagicBook удалены. Выйдите из сеанса и войдите снова."
