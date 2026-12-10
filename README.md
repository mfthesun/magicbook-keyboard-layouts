# MagicBook Keyboard Layouts (`RU` / `EN`)

Раскладки **«Русская (MagicBook)»** и **«English (MagicBook)»** для Linux и Windows, полностью повторяющие гравировку клавиатуры HONOR MagicBook Pro 16.

> Часть сводного проекта [`mfthesun/honor-magicbook-pro-16-linux`](https://github.com/mfthesun/honor-magicbook-pro-16-linux).

## Linux (`Linux/`)

- **Установка (GNOME / KDE / Wayland):**
  ```bash
  cd Linux && ./install.sh
  ```
- **Системная установка (X11 + экран входа GDM):**
  ```bash
  cd Linux && ./install.sh --system
  ```
- **Проверка и автотест:**
  ```bash
  cd Linux
  ./check.sh --no-open
  bash tools/test_install_uninstall.sh
  ```
- **Откат:**
  ```bash
  cd Linux && ./uninstall.sh
  ```

Подробности по Linux и Windows — в [README.txt](README.txt), [Linux/README.txt](Linux/README.txt) и [Windows/README.txt](Windows/README.txt).

## Лицензия

`MIT` — см. [LICENSE](LICENSE).
