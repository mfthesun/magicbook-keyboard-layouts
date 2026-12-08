Сборка DLL раскладок MagicBook для Windows без MSKLC
=====================================================
Собирается в Linux из .klc, которые лежат уровнем выше (src/).

  sudo apt install mingw-w64
  sh build.sh                      -> kbdrumagic.dll, kbdusmagic.dll
  python3 verify_dll.py kbdrumagic.dll ../Russian_MagicBook.klc
  python3 verify_dll.py kbdusmagic.dll ../English_MagicBook.klc

Что здесь
- klc2c.py      — .klc -> исходник на C с таблицами раскладки (kbdrumagic.c, kbdusmagic.c);
- kbdtables.h, kbdlayout.lds — заголовок и скрипт компоновки для DLL раскладки;
- build.sh      — сборка обеих DLL;
- verify_dll.py — читает готовую DLL так же, как Windows, и сверяет каждую клавишу
                  и мёртвую клавишу с .klc.

Готовые DLL и установщик — в Windows/1_install_no_MSKLC. После пересборки скопируйте
новые DLL туда. Имена kbdrumagic/kbdusmagic — внутренние имена файлов раскладок в Windows,
в списке раскладок они показываются как «Русская (MagicBook)» и «English (MagicBook)».
