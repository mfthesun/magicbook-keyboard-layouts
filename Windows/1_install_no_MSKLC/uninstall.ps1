# Удаление раскладок, поставленных install.ps1. Запуск: uninstall.cmd от имени администратора.
$ErrorActionPreference = 'Continue'
$root = 'HKLM:\SYSTEM\CurrentControlSet\Control\Keyboard Layouts'
$dlls = 'kbdrumagic.dll', 'kbdusmagic.dll'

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

$keys = Get-ChildItem $root | ForEach-Object { Get-ItemProperty $_.PSPath } |
        Where-Object { $dlls -contains $_.'Layout File' }
$langs = Get-WinUserLanguageList
foreach ($k in $keys) {
    foreach ($lang in $langs) {
        $tips = @($lang.InputMethodTips | Where-Object { $_ -like "*:$($k.PSChildName)" })
        foreach ($t in $tips) {
            # чтобы язык не остался без раскладки, возвращаем стандартную
            if ($lang.InputMethodTips.Count -eq 1) { $lang.InputMethodTips.Add("$($t.Substring(0,4)):0000$($t.Substring(0,4))") }
            [void]$lang.InputMethodTips.Remove($t)
        }
    }
}
Set-WinUserLanguageList $langs -Force
Copy-ToWelcomeScreen   # экран входа — обратно на ваш (уже без MagicBook) список
foreach ($k in $keys) { Remove-Item $k.PSPath -Recurse; Write-Host "Удалена регистрация: $($k.'Layout Text')" }
foreach ($d in $dlls) {
    $f = "$env:SystemRoot\System32\$d"
    if (Test-Path $f) {
        try { Remove-Item $f -ErrorAction Stop; Write-Host "Удалён файл $d" }
        catch { Write-Host "$d сейчас занят — перезагрузитесь и запустите uninstall.cmd ещё раз." }
    }
}
