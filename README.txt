Раскладки «Русская (MagicBook)» и «English (MagicBook)»
=======================================================
Для Honor MagicBook Pro 16 с гравировкой «как на Mac» (русская Mac + английская ABC).
Обычный слой и Shift — как на гравировке; правый Alt и Shift+правый Alt — как Option на Mac.

Windows/  — Windows 11: 1_install_no_MSKLC (основной), 2_install_MSKLC (запасной), 3_check (проверка).
            Подробно — Windows/README.txt.
Linux/    — Ubuntu и др.: ./install.sh, ./check.sh, ./uninstall.sh. Подробно — Linux/README.txt.

src/      — исходники: .klc (эталон обеих версий), сборка DLL без MSKLC (klc2dll/build.sh, нужен mingw-w64),
            генератор раскладок для Linux (klc2xkb.py) и проверки (check_klc.py, verify_xkb.py,
            klc2dll/verify_dll.py).

keyboard_check.html (лежит в Windows/3_check и в Linux) — страница проверки. Сверка с гравировкой
            и живой тест работают сразу в любой системе; вкладка «Отчёт системы» заполняется
            после run_test.cmd (Windows) или ./check.sh (Linux).

Обе версии собираются из одних и тех же .klc, поэтому совпадают клавиша в клавишу.
