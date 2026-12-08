# Установка раскладок «Русская (MagicBook)» и «English (MagicBook)» без MSKLC.
# Запуск: правой кнопкой по install.cmd -> «Запуск от имени администратора».
param([switch]$RemoveStandard,   # -RemoveStandard: убрать стандартные «Русская» и «США»
      [switch]$NoWelcome)        # -NoWelcome: не копировать раскладки на экран входа

$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$root = 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts'

# Экран входа и новые пользователи получают тот же список раскладок
# (то же, что «Регион → Административные → Копировать параметры» в панели управления).
function Copy-ToWelcomeScreen {
    try {
        if (Get-Command Copy-UserInternationalSettingsToSystem -ErrorAction SilentlyContinue) {
            Copy-UserInternationalSettingsToSystem -WelcomeScreen $true -NewUser $true
            Write-Host "Экран входа и новые пользователи: список раскладок скопирован."
            return
        }
    } catch { Write-Host "Не удалось скопировать на экран входа: $($_.Exception.Message)" }
    Write-Host "Экран входа: скопируйте вручную — Win+R, intl.cpl, вкладка «Дополнительно» (Административные),"
    Write-Host "«Копировать параметры…», отметьте «Экран приветствия и системные учётные записи» и «Новые учётные записи»."
}

$layouts = @(
    @{ Dll = 'kbdrumagic.dll'; Lang = '0419'; Tag = 'ru-RU'; Text = 'Русская (MagicBook)'; Std = '0419:00000419' },
    @{ Dll = 'kbdusmagic.dll'; Lang = '0409'; Tag = 'en-US'; Text = 'English (MagicBook)'; Std = '0409:00000409' }
)

$existing = Get-ChildItem $root | ForEach-Object { Get-ItemProperty $_.PSPath }
$usedIds = @($existing | Where-Object { $_.'Layout Id' } | ForEach-Object { [Convert]::ToInt32($_.'Layout Id', 16) })
$nextId = [Math]::Max(0xC0, ($usedIds | Measure-Object -Maximum).Maximum + 1)

$langs = Get-WinUserLanguageList
foreach ($l in $layouts) {
    Copy-Item (Join-Path $here $l.Dll) "$env:SystemRoot\System32\$($l.Dll)" -Force

    # уже зарегистрирована? — используем тот же ключ
    $key = $existing | Where-Object { $_.'Layout File' -ieq $l.Dll } | Select-Object -First 1
    if ($key) {
        $klid = $key.PSChildName
    } else {
        $n = 0
        do { $klid = ('a{0:x3}{1}' -f $n, $l.Lang); $n++ } while (Test-Path "$root\$klid")
        New-Item "$root\$klid" | Out-Null
        New-ItemProperty "$root\$klid" 'Layout Id' -Value ('{0:x4}' -f $nextId) | Out-Null
        New-ItemProperty "$root\$klid" 'Layout Product Code' -Value ('{' + [guid]::NewGuid().ToString().ToUpper() + '}') | Out-Null
        $nextId++
    }
    Set-ItemProperty "$root\$klid" 'Layout File' $l.Dll
    Set-ItemProperty "$root\$klid" 'Layout Text' $l.Text

    $tip = "$($l.Lang):$($klid.ToUpper())"
    $lang = $langs | Where-Object { $_.LanguageTag -eq $l.Tag } | Select-Object -First 1
    if (-not $lang) { $langs.Add($l.Tag); $lang = $langs | Where-Object { $_.LanguageTag -eq $l.Tag } | Select-Object -First 1 }
    if ($lang.InputMethodTips -notcontains $tip) { $lang.InputMethodTips.Add($tip) }
    if ($RemoveStandard -and $lang.InputMethodTips.Count -gt 1) { [void]$lang.InputMethodTips.Remove($l.Std) }
    Write-Host "Установлено: $($l.Text)  ($tip)"
}
Set-WinUserLanguageList $langs -Force
if (-not $NoWelcome) { Copy-ToWelcomeScreen }
Write-Host "`nГотово. Перезайдите в систему (или перезагрузитесь), чтобы раскладки заработали во всех программах."
