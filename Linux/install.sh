#!/usr/bin/env bash
# Установка раскладок «Русская (MagicBook)» и «English (MagicBook)» в Linux.
#   ./install.sh            — установить для текущего пользователя (+ настроить GNOME/KDE)
#   ./install.sh --system   — дополнительно поставить раскладки для всей системы (нужен sudo):
#                             для сеанса X11 и для экрана входа (GDM) — там будут те же раскладки
#   ./install.sh --system --no-login-screen — системная копия, но экран входа не трогать
#   ./install.sh --no-desktop — только файлы, не трогать список раскладок в GNOME/KDE
#   ./install.sh --xcompose   — дописать правила мёртвых клавиш в ~/.XCompose (только для окружений
#                               без IBus: Sway, Hyprland и т.п.; в GNOME/KDE с IBus не нужно и вредно)
# Системные файлы xkb-data не изменяются. Всё откатывается ./uninstall.sh
set -euo pipefail
cd "$(dirname "$0")"

SYSTEM=0; DESKTOP=1; XCOMP=0; LOGIN=1
for a in "$@"; do
  case "$a" in
    --system) SYSTEM=1 ;;
    --no-desktop) DESKTOP=0 ;;
    --xcompose) XCOMP=1 ;;
    --no-login-screen) LOGIN=0 ;;
    -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
    *) echo "Неизвестный параметр: $a"; exit 1 ;;
  esac
done

CFG="${XDG_CONFIG_HOME:-$HOME/.config}"
XKB="$CFG/xkb"
STATE="$CFG/magicbook-layouts"
mkdir -p "$XKB/symbols" "$XKB/rules" "$STATE"

echo "==> Раскладки в $XKB/symbols"
install -m 644 xkb/symbols/ru_magicbook xkb/symbols/us_magicbook "$XKB/symbols/"

echo "==> Список раскладок (чтобы они были видны в настройках): $XKB/rules/evdev.xml"
python3 - "$XKB/rules/evdev.xml" xkb/rules/evdev.xml "$STATE" <<'PY'
import sys, os, shutil, xml.etree.ElementTree as ET
dst, src, state = sys.argv[1:4]
if not os.path.exists(dst):
    shutil.copy(src, dst); open(os.path.join(state, "evdev.xml.created"), "w").close(); sys.exit()
# свой evdev.xml уже есть — дописываем наши раскладки, сохранив копию
if not os.path.exists(os.path.join(state, "evdev.xml.bak")):
    shutil.copy(dst, os.path.join(state, "evdev.xml.bak"))
txt = open(dst, encoding="utf-8").read()
if "ru_magicbook" in txt:
    sys.exit()
doctype = '<!DOCTYPE xkbConfigRegistry SYSTEM "xkb.dtd">\n'
t = ET.parse(dst); root = t.getroot()
ll = root.find("layoutList")
if ll is None:
    ll = ET.SubElement(root, "layoutList")
for lay in ET.parse(src).getroot().find("layoutList"):
    ll.append(lay)
ET.indent(t)
body = ET.tostring(root, encoding="unicode")
open(dst, "w", encoding="utf-8").write('<?xml version="1.0" encoding="UTF-8"?>\n' + doctype + body + "\n")
PY

BEGIN="# >>> magicbook-layouts >>>"; END="# <<< magicbook-layouts <<<"
del_compose() {  # убрать наш блок из файла (остался от прошлых версий установщика); $2 — метка
  local f="$1"
  [ -f "$f" ] || return 0
  if grep -qF "$BEGIN" "$f"; then
    python3 - "$f" "$BEGIN" "$END" <<'PY'
import sys; p,b,e=sys.argv[1:]; s=open(p).read()
if b in s and e in s:
    i=s.index(b); j=s.index(e)+len(e)
    open(p,"w").write((s[:i].rstrip("\n")+"\n" if s[:i].strip() else "")+s[j:].lstrip("\n"))
PY
    echo "    убран блок MagicBook из $f"
  fi
  if [ -f "$STATE/$2.created" ] && [ ! -s "$f" ]; then rm -f "$f"; rm -f "$STATE/$2.created"; fi
}
add_compose() {
  local f="$1"; mkdir -p "$(dirname "$f")"
  if [ ! -f "$f" ]; then touch "$f"; touch "$STATE/$2.created"; fi
  {
    echo "$BEGIN"
    if grep -qE '^[[:space:]]*include[[:space:]]+"%L"' "$f"; then grep -v '^include "%L"' xkb/magicbook.XCompose; else cat xkb/magicbook.XCompose; fi
    echo "$END"
  } >> "$f"
}
echo "==> Мёртвые клавиши"
# IBus (метод ввода GNOME/Ubuntu) сам обрабатывает мёртвые клавиши; наш файл Compose ему мешает
# (ввод залипал после мёртвой клавиши), поэтому по умолчанию ничего не дописываем и убираем старое.
del_compose "$CFG/ibus/Compose" ibusCompose
rmdir "$CFG/ibus" 2>/dev/null || true
del_compose "$HOME/.XCompose" XCompose
if [ "$XCOMP" = 1 ]; then
  add_compose "$HOME/.XCompose" XCompose
  echo "    правила дописаны в ~/.XCompose (--xcompose)"
else
  echo "    сочетания — стандартные системные (´+e → é и т.д.; знаки ´ ¨ ˆ ˜ — на Shift+прав.Alt+E/U/I/N)"
fi
rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/ibus/compose" 2>/dev/null || true
if systemctl --user is-active --quiet org.freedesktop.IBus.session.GNOME.service 2>/dev/null; then
  systemctl --user restart org.freedesktop.IBus.session.GNOME.service 2>/dev/null || true
fi

if [ "$SYSTEM" = 1 ]; then
  echo "==> Копия раскладок в /usr/share/X11/xkb/symbols (sudo)"
  sudo install -m 644 xkb/symbols/ru_magicbook xkb/symbols/us_magicbook /usr/share/X11/xkb/symbols/
  # названия раскладок для всех пользователей (и для экрана входа): /etc/xkb — системный каталог
  # дополнительных раскладок libxkbcommon, пакет xkb-data его не трогает
  sudo install -d -m 755 /etc/xkb/rules
  if [ ! -f /etc/xkb/rules/evdev.xml ]; then
    sudo install -m 644 xkb/rules/evdev.xml /etc/xkb/rules/evdev.xml
    touch "$STATE/etc-evdev.created"
  elif ! grep -q ru_magicbook /etc/xkb/rules/evdev.xml; then
    sudo cp /etc/xkb/rules/evdev.xml "/etc/xkb/rules/evdev.xml.magicbook-bak"
    sudo python3 - /etc/xkb/rules/evdev.xml xkb/rules/evdev.xml <<'PY'
import sys, xml.etree.ElementTree as ET
dst, src = sys.argv[1:3]
t = ET.parse(dst); root = t.getroot(); ll = root.find("layoutList")
if ll is None: ll = ET.SubElement(root, "layoutList")
for lay in ET.parse(src).getroot().find("layoutList"): ll.append(lay)
ET.indent(t)
open(dst, "w", encoding="utf-8").write('<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE xkbConfigRegistry SYSTEM "xkb.dtd">\n' + ET.tostring(root, encoding="unicode") + "\n")
PY
    touch "$STATE/etc-evdev.merged"
  fi
  touch "$STATE/system-installed"
fi

if [ "$DESKTOP" = 1 ]; then
  DE="${XDG_CURRENT_DESKTOP:-}"
  if command -v gsettings >/dev/null && gsettings list-keys org.gnome.desktop.input-sources >/dev/null 2>&1 \
     && [[ "$DE" != *KDE* ]]; then
    echo "==> GNOME: заменяю русскую и английскую раскладки на MagicBook"
    CUR=$(gsettings get org.gnome.desktop.input-sources sources)
    [ -f "$STATE/gnome-sources.bak" ] || echo "$CUR" > "$STATE/gnome-sources.bak"
    NEW=$(python3 - "$CUR" <<'PY'
import sys, ast, re
s = sys.argv[1].replace("@a(ss) ", "")
cur = ast.literal_eval(s) if s.strip() not in ("", "[]") else []
out, have = [], set()
for kind, name in cur:
    lay = name.split("+")[0]
    if kind == "xkb" and lay in ("ru", "ru_magicbook"):
        name = "ru_magicbook"
    elif kind == "xkb" and lay in ("us", "us_magicbook"):
        name = "us_magicbook"
    if (kind, name) in have: continue
    have.add((kind, name)); out.append((kind, name))
for n in ("us_magicbook", "ru_magicbook"):
    if ("xkb", n) not in have: out.append(("xkb", n))
print("[" + ", ".join(f"('{k}', '{n}')" for k, n in out) + "]")
PY
)
    gsettings set org.gnome.desktop.input-sources sources "$NEW"
    echo "    было:  $CUR"
    echo "    стало: $NEW"
  elif [[ "$DE" == *KDE* ]] && { command -v kwriteconfig6 >/dev/null || command -v kwriteconfig5 >/dev/null; }; then
    echo "==> KDE Plasma: список раскладок → us_magicbook, ru_magicbook"
    KW=$(command -v kwriteconfig6 || command -v kwriteconfig5)
    [ -f "$CFG/kxkbrc" ] && [ ! -f "$STATE/kxkbrc.bak" ] && cp "$CFG/kxkbrc" "$STATE/kxkbrc.bak"
    [ -f "$CFG/kxkbrc" ] || touch "$STATE/kxkbrc.created"
    "$KW" --file kxkbrc --group Layout --key Use true
    "$KW" --file kxkbrc --group Layout --key LayoutList "us_magicbook,ru_magicbook"
    "$KW" --file kxkbrc --group Layout --key VariantList ","
    dbus-send --session --type=signal --reload-config /Layouts org.kde.keyboard.reloadConfig 2>/dev/null || true
  else
    echo "==> Окружение не GNOME/KDE — добавьте раскладки ru_magicbook и us_magicbook вручную (см. README)."
  fi
fi

if [ "$SYSTEM" = 1 ] && [ "$LOGIN" = 1 ]; then
  if [ -d /etc/dconf ] && command -v dconf >/dev/null && { [ -f /etc/dconf/profile/gdm ] || [ -d /etc/gdm3 ] || [ -d /etc/gdm ]; }; then
    echo "==> Экран входа (GDM): те же раскладки"
    # порядок — как у вас в GNOME, иначе English, потом Русская
    SRC="[('xkb', 'us_magicbook'), ('xkb', 'ru_magicbook')]"
    if command -v gsettings >/dev/null; then
      CURS=$(gsettings get org.gnome.desktop.input-sources sources 2>/dev/null || true)
      if echo "$CURS" | grep -q magicbook; then
        SRC=$(python3 - "$CURS" <<'PY'
import sys, ast
s = sys.argv[1].replace("@a(ss) ", "")
src = [x for x in ast.literal_eval(s) if x[0] == "xkb" and x[1] in ("us_magicbook", "ru_magicbook")]
print("[" + ", ".join(f"('{k}', '{n}')" for k, n in src) + "]")
PY
)
      fi
    fi
    if [ ! -f /etc/dconf/profile/gdm ]; then
      { printf 'user-db:user\nsystem-db:gdm\n'
        [ -f /usr/share/gdm/greeter-dconf-defaults ] && echo 'file-db:/usr/share/gdm/greeter-dconf-defaults' || true
      } | sudo tee /etc/dconf/profile/gdm >/dev/null
      touch "$STATE/gdm-profile.created"
    elif ! grep -q '^system-db:gdm' /etc/dconf/profile/gdm; then
      echo "    ВНИМАНИЕ: в /etc/dconf/profile/gdm нет строки system-db:gdm — экран входа может не подхватить раскладки"
    fi
    sudo install -d -m 755 /etc/dconf/db/gdm.d
    printf '# Раскладки MagicBook на экране входа (поставлено install.sh, убирается uninstall.sh)\n[org/gnome/desktop/input-sources]\nsources=%s\n' "$SRC" \
      | sudo tee /etc/dconf/db/gdm.d/90-magicbook-keyboard >/dev/null
    sudo dconf update
    touch "$STATE/gdm-installed"
    echo "    $SRC — заработает после выхода из сеанса или перезагрузки"
  else
    echo "==> Экран входа: GDM не найден — пропускаю (для других экранов входа настройте раскладку в их настройках)"
  fi
fi

echo
echo "==> Проверка"
python3 tools/verify_xkb.py tools/Russian_MagicBook.klc tools/English_MagicBook.klc --dump dump.js
echo "Подробный отчёт и живой тест: ./check.sh (откроет keyboard_check.html)"
echo
if [ "${XDG_SESSION_TYPE:-}" = "x11" ] && [ "$SYSTEM" = 0 ]; then
  echo "ВНИМАНИЕ: у вас сеанс X11 — он не читает ~/.config/xkb. Запустите: ./install.sh --system"
fi
echo "Готово. Если новые раскладки не появились сразу — выйдите из сеанса и войдите снова."
echo "Правый Alt = третий/четвёртый слой (как Option на Mac)."
