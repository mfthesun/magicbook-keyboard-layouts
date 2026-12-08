#!/bin/sh
# Сборка DLL раскладок из .klc без MSKLC. Нужен mingw-w64:  sudo apt install mingw-w64
set -e
cd "$(dirname "$0")"
build() { # $1 = klc, $2 = имя dll
  python3 klc2c.py "../$1" "$2.c"
  x86_64-w64-mingw32-gcc -O2 -Wall -fno-stack-protector -fno-asynchronous-unwind-tables \
    -fno-ident -mno-red-zone -shared -nostdlib -nostartfiles \
    -Wl,--entry,0 -Wl,--subsystem,native -Wl,--image-base,0x5FFE0000 \
    -Wl,--dynamicbase -Wl,--nxcompat -Wl,-T,kbdlayout.lds -s \
    -o "$2.dll" "$2.c"
  echo "собрано: $2.dll"
}
build Russian_MagicBook.klc kbdrumagic
build English_MagicBook.klc kbdusmagic
