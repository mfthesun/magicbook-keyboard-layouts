#Requires -Version 5.1
<#
  Проверка раскладок «Русская (MagicBook)» и «English (MagicBook)» в Windows.

  Что делает:
    1. Проверяет установку: запись в реестре, DLL в System32, раскладка в списке языков пользователя.
    2. Загружает каждую раскладку так же, как её загружает Windows, и читает символы
       для всех клавиш во всех слоях (обычный, Shift, правый Alt, Shift+правый Alt,
       Caps Lock) через ToUnicodeEx — это ответ ядра Windows, а не содержимое .klc.
    3. Проверяет мёртвые клавиши: нажимает мёртвую клавишу, затем букву, и смотрит результат.
    4. Сравнивает всё это с .klc и пишет отчёт в папку report_ДАТА (+ zip для отправки).
    5. Открывает keyboard_check.html для сверки с гравировкой и живого теста.

  Ничего в системе не меняет. Прав администратора не нужно.
#>
param(
    [string[]]$Klc,        # пути к .klc; по умолчанию ищутся рядом со скриптом и в соседних папках
    [switch]$NoOpen,       # не открывать страницу проверки в конце
    [switch]$Simulate      # отладка вне Windows: «фактические» данные = .klc с одной внесённой ошибкой
)

$ErrorActionPreference = 'Stop'
$here = if ($PSScriptRoot) { $PSScriptRoot } else { (Get-Location).Path }
$isWin = ($env:OS -eq 'Windows_NT')
if (-not $isWin -and -not $Simulate) { throw 'Скрипт рассчитан на Windows. Для отладки запустите с -Simulate.' }

# ---------------------------------------------------------------- вывод
$script:log = New-Object System.Collections.Generic.List[string]
function Say([string]$s = '', [string]$color = '') {
    $script:log.Add($s)
    if ($color) { Write-Host $s -ForegroundColor $color } else { Write-Host $s }
}
function Ok([string]$s)   { Say "  [OK] $s" 'Green' }
function Bad([string]$s)  { Say "  [!!] $s" 'Red' }
function Info([string]$s) { Say "  [..] $s" 'Gray' }
function Head([string]$s) { Say ''; Say "== $s ==" 'Cyan' }

function Show-Val($v) {
    if ($null -eq $v) { return '—' }
    if ($null -eq $v.t) { return '—' }
    $parts = @()
    foreach ($ch in $v.t.ToCharArray()) { $parts += ('U+{0:X4}' -f [int]$ch) }
    $vis = $v.t
    if ($vis -eq ' ') { $vis = '␣' }
    elseif ([int][char]$vis[0] -lt 0x20) { $vis = '^' }
    $s = "$vis ($($parts -join ' '))"
    if ($v.dead) { $s += ' мёртвая' }
    return $s
}

# ---------------------------------------------------------------- .klc
$LayerByShift = @{ 0 = 'base'; 1 = 'shift'; 2 = 'ctrl'; 3 = 'ctrlshift'; 6 = 'altgr'; 7 = 'shiftaltgr' }
$LayerTitle = [ordered]@{
    base = 'обычный'; shift = 'Shift'; altgr = 'прав.Alt'; shiftaltgr = 'Shift+прав.Alt'
    caps = 'CapsLock'; capsshift = 'CapsLock+Shift'; capsaltgr = 'CapsLock+прав.Alt'; capsshiftaltgr = 'CapsLock+Shift+прав.Alt'
    ctrl = 'Ctrl'; ctrlshift = 'Ctrl+Shift'
}
# Слои, которые сравниваются всегда. Ctrl-слои — только там, где в .klc есть символ
# (для Ctrl+буква Windows сама выдаёт управляющие коды).
$MainLayers = @('base', 'shift', 'altgr', 'shiftaltgr', 'caps', 'capsshift', 'capsaltgr', 'capsshiftaltgr')

function Convert-KlcToken([string]$t) {
    if ($null -eq $t -or $t -eq '' -or $t -eq '-1') { return $null }
    $dead = $false
    if ($t.Length -gt 1 -and $t.EndsWith('@')) { $dead = $true; $t = $t.Substring(0, $t.Length - 1) }
    if ($t -eq '%%') { return [ordered]@{ t = $null; dead = $false; lig = $true } }
    if ($t.Length -ge 4 -and $t -match '^[0-9A-Fa-f]+$') { $s = [char]::ConvertFromUtf32([Convert]::ToInt32($t, 16)) }
    else { $s = $t }
    return [ordered]@{ t = $s; dead = $dead }
}

function Read-Klc([string]$path) {
    $text = [IO.File]::ReadAllText($path)   # BOM UTF-16/UTF-8 определяется автоматически
    $k = [ordered]@{ path = $path; kbd = ''; desc = ''; locale = ''; localeId = ''; shiftStates = @(); map = [ordered]@{}; dead = [ordered]@{}; lig = @{} }
    $section = ''; $curDead = $null
    $sectionWords = 'KBD|COPYRIGHT|COMPANY|LOCALENAME|LOCALEID|VERSION|ATTRIBUTES|SHIFTSTATE|LAYOUT|DEADKEY|LIGATURE|KEYNAME|KEYNAME_EXT|KEYNAME_DEAD|DESCRIPTIONS|LANGUAGENAMES|ENDKBD'
    foreach ($raw in ($text -split "`r?`n")) {
        $line = ($raw -replace '//.*$', '').Trim()
        if (-not $line) { continue }
        $tok = @($line -split '\s+')
        if ($tok[0] -match "^($sectionWords)$") {
            $section = $tok[0]
            switch ($section) {
                'KBD' {
                    $k.kbd = $tok[1]
                    if ($line -match '"([^"]*)"') { $k.desc = $Matches[1] }
                }
                'LOCALENAME' { if ($line -match '"([^"]*)"') { $k.locale = $Matches[1] } }
                'LOCALEID'   { if ($line -match '"([^"]*)"') { $k.localeId = $Matches[1] } }
                'DEADKEY' {
                    $curDead = (Convert-KlcToken $tok[1]).t
                    $k.dead[$curDead] = New-Object System.Collections.ArrayList
                }
            }
            continue
        }
        switch ($section) {
            'SHIFTSTATE' { $k.shiftStates += [int]$tok[0] }
            'LAYOUT' {
                if ($tok[0] -eq '-1') { continue }            # вторая строка SGCap
                $sc = $tok[0].ToUpper().PadLeft(2, '0')
                $key = [ordered]@{ sc = $sc; vk = $tok[1]; cap = $tok[2]; exp = [ordered]@{} }
                for ($i = 0; $i -lt $k.shiftStates.Count; $i++) {
                    $st = $k.shiftStates[$i]
                    if (-not $LayerByShift.ContainsKey($st)) { continue }
                    $tokIdx = 3 + $i
                    $val = if ($tokIdx -lt $tok.Count) { Convert-KlcToken $tok[$tokIdx] } else { $null }
                    $key.exp[$LayerByShift[$st]] = $val
                }
                foreach ($l in 'base', 'shift', 'altgr', 'shiftaltgr') { if (-not $key.exp.Contains($l)) { $key.exp[$l] = $null } }
                # Caps Lock: 1 = как Shift для обычного слоя, 4 = для слоя правого Alt, SGCap = отдельная строка (не сравниваем)
                $capsBase = $false; $capsAlt = $false; $capsKnown = $true
                if ($key.cap -eq 'SGCap') { $capsKnown = $false }
                else { $c = [int]$key.cap; $capsBase = ($c -band 1) -ne 0; $capsAlt = ($c -band 4) -ne 0 }
                if ($capsKnown) {
                    $key.exp.caps           = if ($capsBase) { $key.exp.shift } else { $key.exp.base }
                    $key.exp.capsshift      = if ($capsBase) { $key.exp.base } else { $key.exp.shift }
                    $key.exp.capsaltgr      = if ($capsAlt) { $key.exp.shiftaltgr } else { $key.exp.altgr }
                    $key.exp.capsshiftaltgr = if ($capsAlt) { $key.exp.altgr } else { $key.exp.shiftaltgr }
                } else {
                    $key.capsUnknown = $true
                }
                $k.map[$sc] = $key
            }
            'DEADKEY' {
                $b = Convert-KlcToken $tok[0]; $r = Convert-KlcToken $tok[1]
                if ($b -and $r) { [void]$k.dead[$curDead].Add([ordered]@{ base = $b.t; res = $r.t }) }
            }
            'LIGATURE' {
                $chars = ''
                for ($i = 2; $i -lt $tok.Count; $i++) { $chars += (Convert-KlcToken $tok[$i]).t }
                $k.lig["$($tok[0])|$($tok[1])"] = $chars
            }
        }
    }
    # подставить лигатуры (%%)
    foreach ($key in $k.map.Values) {
        foreach ($ln in @($key.exp.Keys)) {
            $v = $key.exp[$ln]
            if ($v -and $v.lig) {
                $col = [array]::IndexOf([int[]]$k.shiftStates, [int]($LayerByShift.GetEnumerator() | Where-Object { $_.Value -eq $ln } | Select-Object -First 1).Key)
                $s = $k.lig["$($key.vk)|$col"]
                $key.exp[$ln] = [ordered]@{ t = $s; dead = $false }
            }
        }
    }
    return $k
}

# ---------------------------------------------------------------- WinAPI
if ($isWin) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class KbdNative {
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr LoadKeyboardLayout(string klid, uint flags);
    [DllImport("user32.dll")] public static extern bool UnloadKeyboardLayout(IntPtr hkl);
    [DllImport("user32.dll")] public static extern int GetKeyboardLayoutList(int n, [Out] IntPtr[] list);
    [DllImport("user32.dll")] public static extern uint MapVirtualKeyEx(uint code, uint mapType, IntPtr hkl);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    public static extern int ToUnicodeEx(uint vk, uint sc, byte[] state, StringBuilder buf, int cch, uint flags, IntPtr hkl);
    public static IntPtr[] Layouts() { int n = GetKeyboardLayoutList(0, null); IntPtr[] a = new IntPtr[n]; GetKeyboardLayoutList(n, a); return a; }
}
'@
}

$VkNames = @{ 0x20 = 'SPACE'; 0xBA = 'OEM_1'; 0xBB = 'OEM_PLUS'; 0xBC = 'OEM_COMMA'; 0xBD = 'OEM_MINUS'; 0xBE = 'OEM_PERIOD'
    0xBF = 'OEM_2'; 0xC0 = 'OEM_3'; 0xDB = 'OEM_4'; 0xDC = 'OEM_5'; 0xDD = 'OEM_6'; 0xDE = 'OEM_7'; 0xDF = 'OEM_8'
    0xE2 = 'OEM_102'; 0x6E = 'DECIMAL'; 0xC1 = 'ABNT_C1'; 0xC2 = 'ABNT_C2' }
function VkName([int]$vk) {
    if (($vk -ge 0x30 -and $vk -le 0x39) -or ($vk -ge 0x41 -and $vk -le 0x5A)) { return [string][char]$vk }
    if ($VkNames.ContainsKey($vk)) { return $VkNames[$vk] }
    if ($vk -eq 0) { return '(нет)' }
    return ('0x{0:X2}' -f $vk)
}
function VkCode([string]$name) {
    if ($name.Length -eq 1) { return [int][char]$name.ToUpper() }
    foreach ($e in $VkNames.GetEnumerator()) { if ($e.Value -eq $name) { return $e.Key } }
    return 0
}

# Клавиши-модификаторы для каждого слоя (коды VK)
$LayerMods = @{
    base = @(); shift = @(0x10, 0xA0); ctrl = @(0x11, 0xA2); ctrlshift = @(0x10, 0xA0, 0x11, 0xA2)
    altgr = @(0x11, 0xA2, 0x12, 0xA5); shiftaltgr = @(0x10, 0xA0, 0x11, 0xA2, 0x12, 0xA5)
    caps = @(); capsshift = @(0x10, 0xA0); capsaltgr = @(0x11, 0xA2, 0x12, 0xA5); capsshiftaltgr = @(0x10, 0xA0, 0x11, 0xA2, 0x12, 0xA5)
}

function New-State([string]$layer) {
    $st = New-Object byte[] 256
    foreach ($m in $LayerMods[$layer]) { $st[$m] = 0x80 }
    if ($layer.StartsWith('caps')) { $st[0x14] = 0x01 }
    return , $st
}

function Invoke-ToUnicode($hkl, [int]$vk, [int]$sc, [string]$layer) {
    $sb = New-Object System.Text.StringBuilder 16
    $n = [KbdNative]::ToUnicodeEx([uint32]$vk, [uint32]$sc, (New-State $layer), $sb, 16, 0, $hkl)
    return @{ n = $n; s = $sb.ToString() }
}

function Clear-DeadState($hkl) {
    for ($i = 0; $i -lt 4; $i++) {
        $r = Invoke-ToUnicode $hkl 0x20 0x39 'base'
        if ($r.n -ge 0) { return }
    }
}

function Get-Actual($hkl, [int]$vk, [int]$sc, [string]$layer) {
    if ($vk -eq 0) { return $null }
    $r = Invoke-ToUnicode $hkl $vk $sc $layer
    if ($r.n -lt 0) {
        Clear-DeadState $hkl
        return [ordered]@{ t = $r.s.Substring(0, [Math]::Min(1, $r.s.Length)); dead = $true }
    }
    if ($r.n -eq 0) { return $null }
    return [ordered]@{ t = $r.s.Substring(0, $r.n); dead = $false }
}

function Get-Compose($hkl, $deadKey, $baseKey) {
    $r1 = Invoke-ToUnicode $hkl $deadKey.vk $deadKey.sc $deadKey.layer
    if ($r1.n -ge 0) { return @{ ok = $false; t = $null; note = 'клавиша не мёртвая' } }
    $r2 = Invoke-ToUnicode $hkl $baseKey.vk $baseKey.sc $baseKey.layer
    if ($r2.n -lt 0) { Clear-DeadState $hkl; return @{ ok = $false; t = $r2.s; note = 'вторая клавиша тоже мёртвая' } }
    return @{ ok = $true; t = $r2.s.Substring(0, [Math]::Max(0, $r2.n)); note = '' }
}

function Same($a, $b) {
    if ($null -eq $a -or $null -eq $a.t) { return ($null -eq $b -or $null -eq $b.t) }
    if ($null -eq $b -or $null -eq $b.t) { return $false }
    return ($a.t -ceq $b.t) -and ([bool]$a.dead -eq [bool]$b.dead)
}

# Скан-коды клавиш, которые проверяются всегда (ANSI + ISO-клавиша 56)
$StdScancodes = @('29', '02', '03', '04', '05', '06', '07', '08', '09', '0A', '0B', '0C', '0D',
    '10', '11', '12', '13', '14', '15', '16', '17', '18', '19', '1A', '1B', '2B',
    '1E', '1F', '20', '21', '22', '23', '24', '25', '26', '27', '28',
    '2C', '2D', '2E', '2F', '30', '31', '32', '33', '34', '35', '39', '56')

# ================================================================= начало
Say "Проверка раскладок MagicBook  —  $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')"

# ---------------------------------------------------------------- система
Head 'Система'
$sys = [ordered]@{}
if ($isWin) {
    $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
    $sys.product = $cv.ProductName; $sys.edition = $cv.EditionID; $sys.displayVersion = $cv.DisplayVersion
    $sys.build = "$($cv.CurrentBuild).$($cv.UBR)"
    $sys.is64bitProcess = [Environment]::Is64BitProcess
    try { $oem = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\OEMInformation' -ErrorAction Stop
        $sys.oemManufacturer = $oem.Manufacturer; $sys.oemModel = $oem.Model; $sys.oemSupportUrl = $oem.SupportURL } catch {}
    try { $hv = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity' -ErrorAction Stop
        $sys.memoryIntegrity = [bool]$hv.Enabled } catch { $sys.memoryIntegrity = $null }
    $sys.uiLanguage = (Get-UICulture).Name
} else { $sys.product = 'SIMULATION'; $sys.build = '0' }
foreach ($e in $sys.GetEnumerator()) { Info ("{0}: {1}" -f $e.Key, $e.Value) }
if ($isWin -and -not [Environment]::Is64BitProcess) { Bad 'Скрипт запущен в 32-битном PowerShell. Запустите через run_test.cmd.' }

# ---------------------------------------------------------------- поиск .klc
if (-not $Klc) {
    $roots = @($here, (Split-Path $here -Parent)) | Where-Object { $_ } | Select-Object -Unique
    $found = @()
    foreach ($r in $roots) { $found += Get-ChildItem -Path $r -Filter *.klc -Recurse -Depth 2 -ErrorAction SilentlyContinue }
    $Klc = @($found | Where-Object { $_.FullName -notmatch '\\report_|/report_|fixtures' } | Sort-Object FullName -Unique | ForEach-Object { $_.FullName })
    if (-not $Klc -and $Simulate) { $Klc = @(Get-ChildItem -Path (Join-Path $here 'fixtures') -Filter *.klc | ForEach-Object { $_.FullName }) }
}
if (-not $Klc) { throw 'Не найдены файлы .klc. Положите папку проверки внутрь klc2dll или укажите -Klc путь\к\файлу.klc' }

$sysDir = if ($isWin) { if ([Environment]::Is64BitProcess) { "$env:windir\System32" } else { "$env:windir\Sysnative" } } else { '' }
$userTips = @()
$substitutes = @{}
if ($isWin) {
    try { foreach ($lang in Get-WinUserLanguageList) { foreach ($tip in $lang.InputMethodTips) { $userTips += "$($lang.LanguageTag)=$tip" } } } catch { Bad "Не удалось прочитать список языков: $_" }
    try { $p = Get-ItemProperty 'HKCU:\Keyboard Layout\Substitutes' -ErrorAction Stop
        foreach ($pp in $p.PSObject.Properties) { if ($pp.Name -notmatch '^PS') { $substitutes[$pp.Name] = [string]$pp.Value } } } catch {}
    Head 'Раскладки в списке языков пользователя'
    foreach ($t in $userTips) { Info $t }
}

$result = [ordered]@{ generated = (Get-Date -Format 's'); system = $sys; userInputMethods = $userTips; layouts = @() }
$standardSig = @{}
$toUnload = @()
$totalProblems = 0

$seenKbd = @{}
foreach ($klcPath in $Klc) {
    $k = Read-Klc $klcPath
    if ($seenKbd.ContainsKey($k.kbd)) { Info "Пропускаю $klcPath — раскладка $($k.kbd) уже взята из $($seenKbd[$k.kbd])"; continue }
    $seenKbd[$k.kbd] = $klcPath
    # klc2dll ставит kbd<имя>.dll, MSKLC — <имя>.dll
    $dllCandidates = @("kbd$($k.kbd).dll", "$($k.kbd).dll")
    $dllName = $dllCandidates[0]
    Head "$($k.desc)  [$([IO.Path]::GetFileName($klcPath))]"
    $L = [ordered]@{ name = $k.desc; klcFile = [IO.Path]::GetFileName($klcPath); kbd = $k.kbd; dll = $dllName; locale = $k.locale
        klid = $null; layoutText = $null; layoutId = $null; hkl = $null; problems = @(); rows = @(); deadkeys = @(); diffs = @() }
    function AddProblem([string]$s) { $L.problems += $s; $script:totalProblems++; Bad $s }

    # ---------- установка
    $hkl = [IntPtr]::Zero
    if ($isWin) {
        $reg = Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts' | ForEach-Object {
            $p = Get-ItemProperty $_.PSPath
            if ($dllCandidates -contains ([string]$p.'Layout File').ToLower()) { [pscustomobject]@{ klid = $_.PSChildName; p = $p; dll = ([string]$p.'Layout File').ToLower() } } }
        $reg = @($reg)
        if ($reg.Count -eq 0) { AddProblem "В реестре нет раскладки с файлом $($dllCandidates -join ' или ') — раскладка не установлена"; $result.layouts += $L; continue }
        if ($reg.Count -gt 1) { AddProblem "Раскладка зарегистрирована несколько раз ($(($reg | ForEach-Object { "$($_.klid)=$($_.dll)" }) -join ', ')). Похоже, стоят оба варианта установки — оставьте один." }
        $r0 = $reg | Where-Object { $k2 = $_.klid; $userTips | Where-Object { $_ -match [regex]::Escape($k2) } } | Select-Object -First 1
        if (-not $r0) { $r0 = $reg[0] }
        $dllName = $r0.dll; $L.dll = $dllName
        $L.variant = if ($dllName -like 'kbd*') { 'без MSKLC (klc2dll)' } else { 'MSKLC' }
        Info "Вариант установки: $($L.variant), файл $dllName"
        $L.klid = $r0.klid; $L.layoutText = $r0.p.'Layout Text'; $L.layoutId = $r0.p.'Layout Id'
        Ok "Реестр: $($L.klid)  «$($L.layoutText)»  Layout Id=$($L.layoutId)  Layout Display Name=$($r0.p.'Layout Display Name')"
        if (-not $L.layoutId) { AddProblem 'Нет значения Layout Id — Windows может перепутать раскладку с другой' }

        $dllPath = Join-Path $sysDir $dllName
        if (Test-Path $dllPath) {
            $fi = Get-Item $dllPath
            $hash = (Get-FileHash $dllPath -Algorithm SHA256).Hash
            $L.dllSize = $fi.Length; $L.dllDate = $fi.LastWriteTime.ToString('s'); $L.dllSha256 = $hash
            Ok "DLL: $dllPath  ($($fi.Length) байт, $($L.dllDate))"
            $local = @((Split-Path $klcPath -Parent), (Split-Path $here -Parent)) | ForEach-Object {
                Get-ChildItem -Path $_ -Filter $dllName -Recurse -Depth 3 -ErrorAction SilentlyContinue } | Select-Object -First 1
            if ($local) {
                if ((Get-FileHash $local.FullName -Algorithm SHA256).Hash -eq $hash) { Ok "DLL совпадает со сборкой рядом с .klc ($($local.FullName))" }
                else { AddProblem "Установленная DLL отличается от $($local.FullName) — установлена другая сборка" }
            }
        } else { AddProblem "Нет файла $dllPath" }
        if (Test-Path (Join-Path "$env:windir\SysWOW64" $dllName)) { Info 'Есть и 32-битная копия в SysWOW64 (так делает MSKLC)' } else { Info 'В SysWOW64 копии нет (для варианта без MSKLC так и задумано)' }

        $tips = @($userTips | Where-Object { $_ -match [regex]::Escape($L.klid) })
        $subs = @($substitutes.GetEnumerator() | Where-Object { $_.Value -ieq $L.klid })
        if ($tips) { Ok "Раскладка включена у пользователя: $($tips -join '; ')" }
        elseif ($subs) { Ok "Раскладка есть в Keyboard Layout\Substitutes ($($subs[0].Key)), но не видна в списке языков" }
        else { AddProblem 'Раскладка не добавлена в список языков пользователя (в переключателе её не будет)' }

        # ---------- загрузка
        $before = [KbdNative]::Layouts()
        $hkl = [KbdNative]::LoadKeyboardLayout($L.klid, 0x80)   # KLF_NOTELLSHELL, без активации
        if ($hkl -eq [IntPtr]::Zero) { AddProblem 'LoadKeyboardLayout вернул ошибку — Windows не смогла загрузить раскладку'; $result.layouts += $L; continue }
        if ($before -notcontains $hkl) { $toUnload += $hkl }
        $hv = $hkl.ToInt64()
        $L.hkl = ('0x{0:X8}' -f ($hv -band 0xFFFFFFFFL))
        $hi = ($hv -shr 16) -band 0xFFFF
        if ($L.layoutId) {
            $expHi = 0xF000 -bor [Convert]::ToInt32($L.layoutId, 16)
            if ($hi -eq $expHi) { Ok "Загружена: HKL $($L.hkl)" }
            else { AddProblem "Windows вернула HKL $($L.hkl), ожидалось 0x$('{0:X4}' -f $expHi)xxxx — похоже, подставлена другая раскладка" }
        } else { Info "HKL $($L.hkl)" }
    }

    # ---------- таблица символов
    $scList = @($k.map.Keys) + ($StdScancodes | Where-Object { -not $k.map.Contains($_) })
    $simDone = $false
    foreach ($sc in $scList) {
        $kk = if ($k.map.Contains($sc)) { $k.map[$sc] } else { $null }
        $scInt = [Convert]::ToInt32($sc, 16)
        $row = [ordered]@{ sc = $sc; vkExp = $(if ($kk) { $kk.vk } else { $null }); vkAct = $null; cap = $(if ($kk) { $kk.cap } else { $null }); exp = [ordered]@{}; act = [ordered]@{} }
        $vk = 0
        if ($isWin) { $vk = [int][KbdNative]::MapVirtualKeyEx([uint32]$scInt, 1, $hkl); $row.vkAct = VkName $vk }
        if ($sc -eq '53') { $vk = 0x6E; $row.vkAct = 'DECIMAL' }   # точка цифрового блока: без Num Lock Windows считает её Delete
        else { $row.vkAct = $row.vkExp; if ($kk) { $vk = VkCode $kk.vk } }
        if ($kk -and $row.vkAct -ne $kk.vk) {
            $L.diffs += [ordered]@{ sc = $sc; vk = $kk.vk; layer = 'VK'; exp = $kk.vk; act = $row.vkAct }
        }
        $layers = $MainLayers + @('ctrl', 'ctrlshift')
        foreach ($ln in $layers) {
            $e = if ($kk -and $kk.exp.Contains($ln)) { $kk.exp[$ln] } else { $null }
            $row.exp[$ln] = $e
            if ($isWin) { $a = Get-Actual $hkl $vk $scInt $ln }
            else {
                $a = $e
                if (-not $simDone -and $ln -eq 'shift' -and $e) { $a = [ordered]@{ t = '?'; dead = $false }; $simDone = $true }   # внесённая ошибка
            }
            $row.act[$ln] = $a
            $compare = ($MainLayers -contains $ln) -or ($null -ne $e)
            if ($ln.StartsWith('caps') -and $kk -and $kk.capsUnknown) { $compare = $false }
            if (-not $kk) { $compare = ($null -ne $a) -and ($ln -in 'base', 'shift') }   # клавиша, которой нет в .klc
            if ($compare -and -not (Same $e $a)) {
                $L.diffs += [ordered]@{ sc = $sc; vk = $row.vkAct; layer = $ln; exp = $e; act = $a }
            }
        }
        $L.rows += $row
    }

    # проверка «не подставила ли Windows стандартную раскладку»
    if ($isWin -and $k.localeId) {
        $stdKlid = $k.localeId.Substring($k.localeId.Length - 8)
        $stdKlid = '0000' + $stdKlid.Substring(4)
        if (-not $standardSig.ContainsKey($stdKlid)) {
            $b2 = [KbdNative]::Layouts()
            $sh = [KbdNative]::LoadKeyboardLayout($stdKlid, 0x80)
            if ($b2 -notcontains $sh) { $toUnload += $sh }
            $sig = ''
            foreach ($sc in $StdScancodes) { $v = [KbdNative]::MapVirtualKeyEx([uint32][Convert]::ToInt32($sc, 16), 1, $sh)
                $a1 = Get-Actual $sh $v ([Convert]::ToInt32($sc, 16)) 'base'; $a2 = Get-Actual $sh $v ([Convert]::ToInt32($sc, 16)) 'shift'
                $sig += "$($a1.t)$($a2.t)|" }
            $standardSig[$stdKlid] = $sig
        }
        $mySig = ''
        foreach ($sc in $StdScancodes) { $rw = $L.rows | Where-Object { $_.sc -eq $sc } | Select-Object -First 1; $mySig += "$($rw.act.base.t)$($rw.act.shift.t)|" }
        if ($mySig -eq $standardSig[$stdKlid]) { AddProblem "Символы совпадают со стандартной раскладкой $stdKlid — Windows, скорее всего, не загрузила раскладку MagicBook и подставила стандартную" }
    }

    # ---------- мёртвые клавиши
    $findKey = {
        param([string]$ch, [bool]$wantDead)
        foreach ($rw in $L.rows) {
            foreach ($ln in 'base', 'shift', 'altgr', 'shiftaltgr') {
                $a = $rw.act[$ln]
                if ($a -and $a.t -ceq $ch -and [bool]$a.dead -eq $wantDead) {
                    return @{ vk = $(if ($isWin) { [int][KbdNative]::MapVirtualKeyEx([uint32][Convert]::ToInt32($rw.sc, 16), 1, $hkl) } else { 0 }); sc = [Convert]::ToInt32($rw.sc, 16); layer = $ln; label = "$($rw.sc)/$ln" }
                }
            }
        }
        return $null
    }
    $deadOk = 0; $deadBad = 0
    foreach ($dch in $k.dead.Keys) {
        $dk = & $findKey $dch $true
        foreach ($pair in $k.dead[$dch]) {
            $item = [ordered]@{ dead = $dch; base = $pair.base; exp = $pair.res; act = $null; ok = $false; note = '' }
            if (-not $dk) { $item.note = 'мёртвая клавиша не найдена в раскладке' }
            else {
                $bk = if ($pair.base -eq ' ') { @{ vk = 0x20; sc = 0x39; layer = 'base' } } else { & $findKey $pair.base $false }
                if (-not $bk) { $item.note = 'базовый символ не набирается в этой раскладке (пропущено)'; $item.ok = $null }
                elseif ($isWin) {
                    $c = Get-Compose $hkl $dk $bk
                    $item.act = $c.t; $item.note = $c.note
                    $item.ok = $c.ok -and ($c.t -ceq $pair.res)
                } else { $item.act = $pair.res; $item.ok = $true }
            }
            if ($item.ok -eq $true) { $deadOk++ } elseif ($item.ok -eq $false) { $deadBad++ }
            $L.deadkeys += $item
        }
    }

    # ---------- итог по раскладке
    $byLayer = [ordered]@{}
    foreach ($d in $L.diffs) { if (-not $byLayer.Contains($d.layer)) { $byLayer[$d.layer] = @() }; $byLayer[$d.layer] += $d }
    foreach ($ln in @('VK') + @($LayerTitle.Keys)) {
        $title = if ($ln -eq 'VK') { 'коды клавиш (VK)' } else { $LayerTitle[$ln] }
        if ($ln -in 'ctrl', 'ctrlshift' -and -not $byLayer.Contains($ln)) { continue }
        if (-not $byLayer.Contains($ln)) { Ok "[$title] совпадает с .klc"; continue }
        Bad "[$title] отличий: $($byLayer[$ln].Count)"
        foreach ($d in $byLayer[$ln]) {
            if ($ln -eq 'VK') { Say ("       {0}  ожидалось {1}, Windows: {2}" -f $d.sc, $d.exp, $d.act) }
            else { Say ("       {0} {1,-10} .klc: {2,-22} Windows: {3}" -f $d.sc, $d.vk, (Show-Val $d.exp), (Show-Val $d.act)) }
        }
        $script:totalProblems++
    }
    $deadTotal = $deadOk + $deadBad
    if ($deadTotal -eq 0) { Info 'Мёртвых клавиш в .klc нет' }
    elseif ($deadBad -eq 0) { Ok "Мёртвые клавиши: все $deadOk сочетаний дают нужный символ" }
    else {
        Bad "Мёртвые клавиши: ошибок $deadBad из $deadTotal"
        foreach ($d in $L.deadkeys | Where-Object { $_.ok -eq $false }) {
            Say ("       {0} + {1}  ожидалось {2}, Windows: {3}  {4}" -f $d.dead, $d.base, $d.exp, $(if ($null -ne $d.act) { $d.act } else { '—' }), $d.note)
        }
        $script:totalProblems++
    }
    $skipped = @($L.deadkeys | Where-Object { $null -eq $_.ok }).Count
    if ($skipped) { Info "Пропущено сочетаний (базовый символ не набирается в этой раскладке): $skipped" }
    $result.layouts += $L
}

if ($isWin) { foreach ($h in $toUnload) { [void][KbdNative]::UnloadKeyboardLayout($h) } }

# ---------------------------------------------------------------- итог и файлы
Head 'Итог'
if ($totalProblems -eq 0) { Ok 'Windows выдаёт ровно то, что записано в .klc. Дальше — сверка с гравировкой на странице проверки.' }
else { Bad "Найдены отличия или проблемы: $totalProblems групп(ы). Пришлите zip-архив отчёта." }

$stamp = Get-Date -Format 'yyyyMMdd_HHmmss'
$outDir = Join-Path $here "report_$stamp"
New-Item -ItemType Directory -Path $outDir -Force | Out-Null
$result.log = $script:log.ToArray()
$json = $result | ConvertTo-Json -Depth 10
$utf8 = New-Object System.Text.UTF8Encoding $true
[IO.File]::WriteAllText((Join-Path $outDir 'report.txt'), ($script:log -join "`r`n"), $utf8)
[IO.File]::WriteAllText((Join-Path $outDir 'dump.json'), $json, $utf8)
[IO.File]::WriteAllText((Join-Path $outDir 'dump.js'), "window.LAYOUT_DUMP = $json;", $utf8)
$html = Join-Path $here 'keyboard_check.html'
if (Test-Path $html) { Copy-Item $html $outDir }
$zip = "$outDir.zip"
try { Compress-Archive -Path (Join-Path $outDir '*') -DestinationPath $zip -Force; Say ''; Say "Отчёт: $outDir"; Say "Архив для отправки: $zip" }
catch { Say "Отчёт: $outDir (архив создать не удалось: $_)" }

if (-not $NoOpen -and $isWin -and (Test-Path (Join-Path $outDir 'keyboard_check.html'))) { Start-Process (Join-Path $outDir 'keyboard_check.html') }
