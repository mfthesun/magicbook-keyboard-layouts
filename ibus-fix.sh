#!/usr/bin/env bash
# Убирает файл правил MagicBook для IBus (~/.config/ibus/Compose) и правильно перезапускает IBus в GNOME.
# Раскладки и ~/.XCompose не трогает. Вернуть: mv ~/.config/ibus/Compose.magicbook-off ~/.config/ibus/Compose
if [ -f ~/.config/ibus/Compose ]; then
  mv ~/.config/ibus/Compose ~/.config/ibus/Compose.magicbook-off && echo "Файл ~/.config/ibus/Compose отключён"
fi
rm -rf ~/.cache/ibus/compose
if systemctl --user list-units --all 'org.freedesktop.IBus*' --no-legend 2>/dev/null | grep -q IBus; then
  systemctl --user restart 'org.freedesktop.IBus.session.GNOME.service' 2>/dev/null \
    || systemctl --user restart 'org.freedesktop.IBus.session.generic.service' 2>/dev/null
  echo "IBus перезапущен через systemd"
else
  echo "Служба IBus не найдена — выйдите из сеанса и войдите снова"
fi
