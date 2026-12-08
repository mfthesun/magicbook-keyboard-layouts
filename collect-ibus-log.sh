#!/usr/bin/env bash
# Собирает сведения об IBus и раскладках в ibus-log.txt рядом с этим скриптом
cd "$(dirname "$0")"
{
echo "=== дата"; date
echo "=== версия IBus"; ibus version 2>&1
echo "=== процесс ibus-daemon"; ps -o pid,args -C ibus-daemon 2>&1
echo "=== процессы ibus-*"; ps -eo pid,args | grep -i '[i]bus' 2>&1
echo "=== служба IBus"; systemctl --user status 'org.freedesktop.IBus*' --no-pager 2>&1 | head -40
echo "=== журнал IBus за текущий запуск"; journalctl --user -b --no-pager 2>&1 | grep -iE 'ibus|compose' | tail -200
echo "=== журнал GNOME Shell про ввод"; journalctl --user -b --no-pager -t gnome-shell 2>&1 | grep -iE 'ibus|input|keyboard|xkb' | tail -80
echo "=== ~/.config/ibus/Compose"; ls -la ~/.config/ibus/ 2>&1; head -20 ~/.config/ibus/Compose 2>&1
echo "=== ~/.XCompose"; head -20 ~/.XCompose 2>&1
echo "=== кэш compose IBus"; ls -la ~/.cache/ibus/compose 2>&1
echo "=== раскладки GNOME"; gsettings get org.gnome.desktop.input-sources sources 2>&1
gsettings get org.gnome.desktop.input-sources xkb-options 2>&1
echo "=== файлы раскладок"; ls -la ~/.config/xkb/symbols /usr/share/X11/xkb/symbols/*magicbook* 2>&1
} > ibus-log.txt 2>&1
echo "Готово: ibus-log.txt ($(wc -l < ibus-log.txt) строк)"
