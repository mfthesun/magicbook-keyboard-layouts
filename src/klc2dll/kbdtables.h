/* Структуры таблиц раскладки Windows (ABI kbd.h из Windows DDK;
 * сверено с sdk/include/ndk/kbd.h из ReactOS). */
#pragma once
#include <windows.h>

#define KBDDATA static __attribute__((section(".data"), used))

#define KBDEXT      0x100
#define KBDMULTIVK  0x200
#define KBDSPECIAL  0x400
#define KBDNUMPAD   0x800
#define KNUMS       (KBDNUMPAD | KBDSPECIAL)

#define KBDSHIFT    0x01
#define KBDCTRL     0x02
#define KBDALT      0x04
#define SHFT_INVALID 0x0F

#define CAPLOK      0x01
#define SGCAPS      0x02
#define CAPLOKALTGR 0x04

#define WCH_NONE    0xF000
#define WCH_DEAD    0xF001
#define WCH_LGTR    0xF002

#define KBD_VERSION 1
#define KLLF_ALTGR  0x0001

#ifndef VK_ABNT_C1
#define VK_ABNT_C1  0xC1
#define VK_ABNT_C2  0xC2
#endif

typedef struct { BYTE Vk; BYTE ModBits; } VK_TO_BIT, *PVK_TO_BIT;

typedef struct {
    PVK_TO_BIT pVkToBit;
    WORD       wMaxModBits;
    BYTE       ModNumber[8];
} MODIFIERS, *PMODIFIERS;

#define DEF_VK_TO_WCHARS(n) \
    typedef struct { BYTE VirtualKey; BYTE Attributes; WCHAR wch[n]; } \
    VK_TO_WCHARS##n, *PVK_TO_WCHARS##n;
DEF_VK_TO_WCHARS(1) DEF_VK_TO_WCHARS(2) DEF_VK_TO_WCHARS(3) DEF_VK_TO_WCHARS(4)
DEF_VK_TO_WCHARS(5) DEF_VK_TO_WCHARS(6) DEF_VK_TO_WCHARS(7) DEF_VK_TO_WCHARS(8)

typedef struct {
    PVK_TO_WCHARS1 pVkToWchars;
    BYTE           nModifications;
    BYTE           cbSize;
} VK_TO_WCHAR_TABLE, *PVK_TO_WCHAR_TABLE;

typedef struct { DWORD dwBoth; WCHAR wchComposed; USHORT uFlags; } DEADKEY, *PDEADKEY;
typedef struct { BYTE vsc; WCHAR *pwsz; } VSC_LPWSTR, *PVSC_LPWSTR;
typedef struct { BYTE Vsc; USHORT Vk; } VSC_VK, *PVSC_VK;
typedef struct { BYTE VirtualKey; WORD ModificationNumber; WCHAR wch[1]; } LIGATURE1, *PLIGATURE1;

typedef struct {
    PMODIFIERS         pCharModifiers;
    PVK_TO_WCHAR_TABLE pVkToWcharTable;
    PDEADKEY           pDeadKey;
    PVSC_LPWSTR        pKeyNames;
    PVSC_LPWSTR        pKeyNamesExt;
    WCHAR            **pKeyNamesDead;
    USHORT            *pusVSCtoVK;
    BYTE               bMaxVSCtoVK;
    PVSC_VK            pVSCtoVK_E0;
    PVSC_VK            pVSCtoVK_E1;
    DWORD              fLocaleFlags;
    BYTE               nLgMax;
    BYTE               cbLgEntry;
    PLIGATURE1         pLigature;
    DWORD              dwType;
    DWORD              dwSubType;
} KBDTABLES, *PKBDTABLES;

#ifdef _WIN64  /* раскладка полей должна совпадать с kbd.h из Windows DDK (x64) */
_Static_assert(__builtin_offsetof(KBDTABLES, bMaxVSCtoVK) == 56, "KBDTABLES");
_Static_assert(__builtin_offsetof(KBDTABLES, pVSCtoVK_E0) == 64, "KBDTABLES");
_Static_assert(__builtin_offsetof(KBDTABLES, fLocaleFlags) == 80, "KBDTABLES");
_Static_assert(__builtin_offsetof(KBDTABLES, pLigature) == 88, "KBDTABLES");
_Static_assert(sizeof(KBDTABLES) == 104, "KBDTABLES");
_Static_assert(sizeof(VSC_LPWSTR) == 16 && sizeof(VSC_VK) == 4, "VSC");
_Static_assert(sizeof(DEADKEY) == 8 && sizeof(VK_TO_WCHAR_TABLE) == 16, "tables");
_Static_assert(__builtin_offsetof(MODIFIERS, ModNumber) == 10, "MODIFIERS");
#endif
