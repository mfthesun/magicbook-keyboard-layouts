#!/usr/bin/env bash
# Проверка установленных раскладок MagicBook: каждая клавиша во всех слоях сравнивается с эталоном (.klc),
# результат записывается в dump.js и открывается страница keyboard_check.html с вкладкой «Отчёт системы».
#   ./check.sh            — проверить и открыть страницу
#   ./check.sh --no-open  — только проверка в терминале (+ dump.js)
cd "$(dirname "$0")"
python3 tools/verify_xkb.py tools/Russian_MagicBook.klc tools/English_MagicBook.klc --dump dump.js
rc=$?
echo
echo "Сеанс: ${XDG_SESSION_TYPE:-?}, окружение: ${XDG_CURRENT_DESKTOP:-?}"
command -v gsettings >/dev/null && echo "GNOME, раскладки: $(gsettings get org.gnome.desktop.input-sources sources 2>/dev/null)"
if [ "${XDG_SESSION_TYPE:-}" = "x11" ] && [ ! -f /usr/share/X11/xkb/symbols/ru_magicbook ]; then
  echo "ВНИМАНИЕ: сеанс X11, а системной копии нет — запустите ./install.sh --system"
fi
if [ "${1:-}" != "--no-open" ] && command -v xdg-open >/dev/null; then
  echo "Открываю keyboard_check.html: сверка с гравировкой, живой тест и отчёт системы."
  xdg-open keyboard_check.html >/dev/null 2>&1 &
else
  echo "Откройте keyboard_check.html в браузере: сверка с гравировкой, живой тест и отчёт системы."
fi
exit $rc
