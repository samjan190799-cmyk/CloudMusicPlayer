# Проверка установщика на настоящей Windows: ставит CloudPlayer, запускает, нажимает кнопки, слушает колонки, обновляет и удаляет.
#   powershell -File check.ps1 -Setup CloudPlayer-1.1.1-Setup.exe -Songs songs -Shots shots
# Запускает её .github/workflows/windows.yml на одноразовых машинах GitHub. На своём компьютере не запускать: проверка удаляет программу вместе с данными.
# Файл — UTF-8 с меткой в начале (BOM): без неё старый PowerShell портит русские буквы
param([Parameter(Mandatory)] [string]$Setup, [Parameter(Mandatory)] [string]$Songs, [Parameter(Mandatory)] [string]$Shots)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = New-Object Text.UTF8Encoding $false
Add-Type -Path "$PSScriptRoot\Desk.cs" -ReferencedAssemblies System.Drawing, System.Core -IgnoreWarnings
$Setup = (Resolve-Path $Setup).Path
$Songs = (Resolve-Path $Songs).Path
New-Item -ItemType Directory -Force $Shots | Out-Null
$Shots = (Resolve-Path $Shots).Path
$script:failed = 0

function Say([string]$text) { Write-Host "WIN $text" }
function Check([string]$what, $isGood, [string]$detail = '') {
    if (-not $isGood) { $script:failed++ }
    Say ("{0} {1}{2}" -f $(if ($isGood) { 'OK   ' } else { 'НЕТ  ' }), $what, $(if ($detail) { " — $detail" }))
}
function Part([string]$name, [scriptblock]$work) {
    Say "== $name"
    try { . $work } catch {
        $script:failed++
        Say "НЕТ   $name — сценарий прервался: $($_.Exception.Message) ($($_.InvocationInfo.ScriptLineNumber): $($_.InvocationInfo.Line.Trim()))"
        Shot "прервался-$($_.InvocationInfo.ScriptLineNumber)"
        # Следующая часть начинается с чистого листа
        Get-Process CloudPlayer -ErrorAction SilentlyContinue | Stop-Process -Force
        $script:window = $null
    }
}
function Wait-For([scriptblock]$what, [double]$seconds = 10, [int]$step = 50) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    do { $answer = & $what; if ($answer) { return $answer }; Start-Sleep -Milliseconds $step } while ($clock.Elapsed.TotalSeconds -lt $seconds)
}
function At { $at = [Desk]::Place($script:window); "$($at.Left), $($at.Top) — $($at.Right), $($at.Bottom)" }
function Shot([string]$name) { if ($script:window) { [Desk]::Shot($script:window, "$Shots\$name.jpg") } }
function Text([string]$path, $value) { New-Item -ItemType Directory -Force (Split-Path $path) | Out-Null; [IO.File]::WriteAllText($path, $value, (New-Object Text.UTF8Encoding $false)) }

# ---- Программа

$none = [IntPtr]::Zero
$script:window = $null
$script:log = $null

# Просим программу повторять журнал наружу: файл `start.txt` читает CloudPlayer.exe
function Set-Loud([string]$more = '') {
    $file = "$place\app\start.txt"
    Text $file ("-Dcloudplayer.loud=1`n-Dstdout.encoding=UTF-8`n-Dstderr.encoding=UTF-8`n$more`n" + [IO.File]::ReadAllText($file))
}

# Открыть и дождаться окна. Журнал программы — в файле, если его попросили (Set-Loud)
function Open-Program([string]$name, [string]$file = "$place\CloudPlayer.exe") {
    $script:log = "$Shots\log-$name.txt"
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $script:program = Start-Process $file -PassThru -RedirectStandardOutput $script:log -RedirectStandardError "$Shots\log-$name-errors.txt"
    $null = $script:program.Handle
    $script:window = Wait-For { $found = [Desk]::Program(); if ($found -ne $none) { $found } } 60 20
    if (-not $script:window) { throw "окно не появилось. $((Journal) -join ' | ') $([IO.File]::ReadAllText("$Shots\log-$name-errors.txt"))" }
    $isThere = $clock.ElapsedMilliseconds
    $null = Wait-For { [Desk]::Colors($script:window) -gt 60 } 30 20
    Say "      $name`: окно через $isThere мс, картинка через $($clock.ElapsedMilliseconds) мс"
    $null = [Desk]::Front($script:window)
}

function Close-Program {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $null = [Desk]::PostMessage($script:window, 0x10, $none, $none)
    $isGone = $script:program.WaitForExit(30000)
    Check 'Окно закрыли — программа завершилась' $isGone "$($clock.ElapsedMilliseconds) мс, код $(if ($isGone) { $script:program.ExitCode })"
    if (-not $isGone) { $script:program.Kill() }
    $script:window = $null
}

function Journal {
    if (-not (Test-Path $script:log)) { return @() }
    # Программа файл ещё пишет, поэтому открываем его, не мешая ей
    $reader = New-Object IO.StreamReader (New-Object IO.FileStream $script:log, 'Open', 'Read', 'ReadWrite'), ([Text.Encoding]::UTF8)
    try { $reader.ReadToEnd() -split "`r?`n" } finally { $reader.Dispose() }
}
function Saved { [IO.File]::ReadAllText("$env:APPDATA\CloudPlayer\Queue.json") | ConvertFrom-Json }

# Открыт «Поиск»: строка с ним в левой колонке темнее «Главной» над ней
function Is-Search { [Desk]::Dot($script:window, 218, 159) -lt [Desk]::Dot($script:window, 218, 115) - 4 }

# ---- Карточка с песней: то, что Windows показывает рядом с громкостью и на экране блокировки

Add-Type -AssemblyName System.Runtime.WindowsRuntime
$asTask = [WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' } | Select-Object -First 1
function Await($operation, $type) {
    $task = $asTask.MakeGenericMethod($type).Invoke($null, @($operation))
    if (-not $task.Wait(8000)) { throw 'Windows не ответила за 8 секунд' }
    $task.Result
}
$script:cards = $null
function Card {
    if (-not $script:cards) {
        $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
        $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
        $script:cards = Await ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
    }
    $script:cards.GetSessions() | Where-Object { $_.SourceAppUserModelId -eq 'CloudPlayer' } | Select-Object -First 1
}
function Card-Text {
    $card = Card
    if (-not $card) { return 'карточки нет' }
    $song = Await ($card.TryGetMediaPropertiesAsync()) ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
    $time = $card.GetTimelineProperties()
    '{0} — {1}, {2}, {3:0} из {4:0} с{5}' -f $song.Title, $song.Artist, $card.GetPlaybackInfo().PlaybackStatus, $time.Position.TotalSeconds, $time.EndTime.TotalSeconds, $(if ($song.Thumbnail) { ', с обложкой' })
}
function Card-Press($operation) { Await $operation ([bool]) }
# Карточку показывает служба Windows, а на Windows Server 2022 её нет. Там о песне судим по заголовку окна, а играет ли она — по колонкам
$hasCards = [bool](Get-Service 'NPSMSvc*' -ErrorAction SilentlyContinue)
function Now { if ($hasCards) { Card-Text } else { [Desk]::Title($script:window) } }
function Status {
    if (-not $hasCards) { return $(if ([Ear]::Loudest([Ear]::Record(200)) -gt 0.01) { 'Playing' } else { 'Paused' }) }
    $card = Card
    if ($card) { "$($card.GetPlaybackInfo().PlaybackStatus)" }
}

# ---- Начало

Part 'Компьютер' {
    $system = Get-CimInstance Win32_OperatingSystem
    Say "      $($system.Caption) $($system.Version), память $([math]::Round($system.TotalVisibleMemorySize / 1MB)) ГБ, звуковых устройств: $([Ear]::Count)"
    if (Get-Command Set-DisplayResolution -ErrorAction SilentlyContinue) { Set-DisplayResolution -Width 1920 -Height 1080 -Force | Out-Null; Start-Sleep 2 }
    Add-Type -AssemblyName System.Windows.Forms
    Say "      экран $([Windows.Forms.Screen]::PrimaryScreen.Bounds.Size), файл $([math]::Round((Get-Item $Setup).Length / 1MB)) МБ, sha256 $((Get-FileHash $Setup -Algorithm SHA256).Hash.ToLower())"
}

# Имя пользователя бывает русским или армянским: программа и её данные должны жить и в такой папке
$place = 'C:\Проверка Սամվել\Cloud Player'
$usualRoaming, $usualLocal = $env:APPDATA, $env:LOCALAPPDATA
$menu = "$([Environment]::GetFolderPath('Programs'))\CloudPlayer.lnk"
$desktop = "$([Environment]::GetFolderPath('DesktopDirectory'))\CloudPlayer.lnk"
$record = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\CloudPlayer'

Part 'Тихая установка в папку с русскими и армянскими буквами' {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $setup = Start-Process $Setup "/S /D=$place" -PassThru -Wait
    $size = (Get-ChildItem -LiteralPath $place -Recurse -File | Measure-Object Length -Sum).Sum
    Check 'Установщик отработал' ($setup.ExitCode -eq 0 -and (Test-Path -LiteralPath "$place\CloudPlayer.exe")) ("{0:0} с, {1:0} МБ" -f $clock.Elapsed.TotalSeconds, ($size / 1MB))
    Check 'Быстрый запуск подготовлен' (Test-Path -LiteralPath "$place\runtime\bin\server\classes.jsa")
    foreach ($link in $menu, $desktop) {
        $item = (New-Object -ComObject Shell.Application).Namespace((Split-Path $link)).ParseName((Split-Path $link -Leaf))
        Check "Ярлык $(Split-Path (Split-Path $link) -Leaf)" ($item -and $item.GetLink.Path -eq "$place\CloudPlayer.exe" -and $item.ExtendedProperty('System.AppUserModel.ID') -eq 'CloudPlayer') $item.GetLink.Path
    }
    $entry = Get-ItemProperty $record
    Check 'Есть в списке программ Windows' ($entry.DisplayName -eq 'CloudPlayer' -and $entry.InstallLocation -eq $place) "$($entry.DisplayVersion), $([math]::Round($entry.EstimatedSize / 1024)) МБ"
}

# Дальше всё — с данными в такой же папке
$data = 'C:\Данные Սամվել'
$env:APPDATA, $env:LOCALAPPDATA = "$data\Roaming", "$data\Local"
New-Item -ItemType Directory -Force $env:APPDATA, $env:LOCALAPPDATA | Out-Null

Part 'Первый запуск — ярлыком, как у человека' {
    # Окно — на известном месте: дальше по нему нажимает мышь
    Text "$env:APPDATA\CloudPlayer\settings.json" '{"window":"60.0 40.0 1240.0 800.0"}'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    Start-Process $menu
    $script:window = Wait-For { $found = [Desk]::Program(); if ($found -ne $none) { $found } } 60 20
    if (-not $script:window) { throw 'окно не появилось' }
    $isThere = $clock.ElapsedMilliseconds
    $null = Wait-For { [Desk]::Colors($script:window) -gt 60 } 30 20
    $script:program = Get-Process -Id ([Desk]::Owner($script:window))
    $null = $script:program.Handle
    Check 'Окно открылось' $true "окно через $isThere мс, картинка через $($clock.ElapsedMilliseconds) мс"
    Check 'Программа впереди' (Wait-For { [Desk]::GetForegroundWindow() -eq $script:window } 3)
    Start-Sleep 5
    Shot '01-home'
    $script:program.Refresh()
    Say "      память $([math]::Round($script:program.WorkingSet64 / 1MB)) МБ"
}

Part 'Второй запуск выносит вперёд первое окно' {
    $null = [Desk]::ShowWindow($script:window, 6)
    Start-Sleep 1
    $second = Start-Process "$place\CloudPlayer.exe" -PassThru
    Check 'Свёрнутое окно вернулось, второго нет' ($second.WaitForExit(8000) -and -not [Desk]::IsIconic($script:window) -and (Get-Process CloudPlayer).Count -eq 1) "программ: $((Get-Process CloudPlayer).Count)"
}

Part 'Закрытие и ускорение запуска' {
    $before = At
    Close-Program
    Check 'Программа подготовила себе быстрый запуск' (Test-Path -LiteralPath "$place\app\classes.jsa")
    foreach ($file in "$place\crash.log", "$env:APPDATA\CloudPlayer\errors.txt") { Check "Нет файла с ошибками $(Split-Path $file -Leaf)" (-not (Test-Path -LiteralPath $file)) $(if (Test-Path -LiteralPath $file) { [IO.File]::ReadAllText($file) }) }
    Set-Loud
    foreach ($n in 1..3) { Open-Program "запуск-$n"; Start-Sleep 2; $after = At; Close-Program }
    Check 'После трёх запусков окно там же и того же размера' ($after -eq $before) "$before → $after"
}

Part 'По ярлыку щёлкнули дважды' {
    Start-Process $menu
    Start-Sleep -Milliseconds 250
    $second = Start-Process "$place\CloudPlayer.exe" -PassThru
    $script:window = Wait-For { $found = [Desk]::Program(); if ($found -ne $none) { $found } } 60 20
    $script:program = Get-Process -Id ([Desk]::Owner($script:window))
    $null = $script:program.Handle
    Check 'Второй запуск закрылся сам' $second.WaitForExit(8000)
    Start-Sleep 2
    [Desk]::Key(0x46, 0x11)
    Check 'Клавиши программа слышит: Ctrl+F открывает поиск' (Wait-For { Is-Search } 3)
    Close-Program
}

Part 'Поиск по-русски, меню, песня с YouTube' {
    Open-Program 'поиск'
    [Desk]::Russian($script:window)
    [Desk]::Key(0x46, 0x11)
    Check 'Ctrl+F при русской раскладке' (Wait-For { Is-Search } 3)
    [Desk]::Type('кино группа крови')
    Start-Sleep 6
    Shot '02-search'
    [Desk]::RightClick($script:window, 620, 278)
    Start-Sleep 1
    Shot '03-menu'
    [Desk]::Key(0x1B)
    Start-Sleep 1
    # Нажимаем первую песню. Серверам GitHub YouTube отвечает через раз, поэтому неудача здесь — не ошибка программы
    [Desk]::Click($script:window, 620, 212)
    $title = Wait-For { $title = [Desk]::Title($script:window); if ($title -ne 'CloudPlayer') { $title } } 5
    Check 'Песню нажали — она в заголовке окна' $title $title
    Start-Sleep 12
    Shot '04-youtube'
    Journal | Select-Object -Last 25 | ForEach-Object { Say "      | $_" }
}

Part 'Клавиши и страницы' {
    [Desk]::Key(0x1B); Start-Sleep -Milliseconds 400
    foreach ($page in @(@('05-assistant', 174), @('06-library', 218), @('07-settings', 262))) { [Desk]::Click($script:window, 100, $page[1]); Start-Sleep 2; Shot $page[0] }
    [Desk]::Wheel($script:window, 700, 400, 6); Start-Sleep 1; Shot '08-settings-scrolled'
    # Тёмная тема Windows — тёмная и программа
    $before = [Desk]::Light($script:window)
    Set-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize AppsUseLightTheme 0
    $isDark = Wait-For { [Desk]::Light($script:window) -lt 0.35 } 12 300
    Check 'Windows сделали тёмной — программа тоже' $isDark ('{0:0.00} → {1:0.00}' -f $before, [Desk]::Light($script:window))
    [Desk]::Click($script:window, 100, 85); Start-Sleep 2
    Shot '09-dark'
    Set-ItemProperty HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize AppsUseLightTheme 1
    Check 'И обратно' (Wait-For { [Desk]::Light($script:window) -gt 0.6 } 12 300)
    Close-Program
}

# ---- Звук

# Две песни «скачаны»: ровный тон в тех же форматах, что отдаёт YouTube
function Put-Songs {
    $all = @(
        @{ song = @{ id = '900000001'; title = 'Проверка звука AAC'; artist = 'CloudPlayer'; album = 'Проверка'; seconds = 60 }; file = 'tone-aac.m4a'; videoId = 'toneaac0001' },
        @{ song = @{ id = '900000002'; title = 'Проверка звука Opus'; artist = 'CloudPlayer'; album = 'Проверка'; seconds = 60 }; file = 'tone-opus.webm'; videoId = 'toneopus001' })
    New-Item -ItemType Directory -Force "$env:LOCALAPPDATA\CloudPlayer\songs" | Out-Null
    foreach ($one in $all) {
        Copy-Item "$Songs\$($one.file)" "$env:LOCALAPPDATA\CloudPlayer\songs"
        $one.bytes = (Get-Item "$Songs\$($one.file)").Length
        $one.at = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    }
    Text "$env:APPDATA\CloudPlayer\Downloads.json" (ConvertTo-Json $all -Depth 6)
    Text "$env:APPDATA\CloudPlayer\Queue.json" (ConvertTo-Json @{ songs = @($all.song); index = 0; position = 0; context = 'downloads'; title = 'Скачанное' } -Depth 6)
}

Part 'Компьютер без колонок' {
    if ([Ear]::Count -gt 0) { Say '      колонки есть — пропускаем'; return }
    Put-Songs
    Open-Program 'без-колонок'
    Start-Sleep 1
    [Desk]::Key(0x20)
    Start-Sleep 4
    Shot '10-no-speakers'
    $said = @(Journal | Where-Object { $_ -match 'Не включилась' })
    Check 'Песня не перескочила, а программа жива' ($said.Count -gt 0 -and [Desk]::Title($script:window) -match 'AAC') ($said | Select-Object -Last 1)
    Close-Program
}

# На серверах звука нет. Колонки заменяют подписанные драйверы VB-Audio, две карты — чтобы их менять; нужны они только здесь
function Add-Speakers([string]$pack, [string]$installer) {
    $folder = New-Item -ItemType Directory -Force "$env:RUNNER_TEMP\$pack"
    Invoke-WebRequest "https://download.vb-audio.com/Download_CABLE/$pack.zip" -OutFile "$folder\pack.zip" -UseBasicParsing
    Expand-Archive "$folder\pack.zip" $folder -Force
    $program = Get-ChildItem $folder -Recurse -Filter $installer | Select-Object -First 1
    $signature = Get-AuthenticodeSignature $program.FullName
    Say "      $($program.Name), подпись: $($signature.Status), $($signature.SignerCertificate.Subject -replace ',.*')"
    if ($signature.Status -ne 'Valid') { throw 'драйвер без правильной подписи не ставим' }
    $store = New-Object Security.Cryptography.X509Certificates.X509Store 'TrustedPublisher', 'LocalMachine'
    $store.Open('ReadWrite')
    foreach ($file in Get-ChildItem $folder -Recurse -Filter *.cat) { $signer = (Get-AuthenticodeSignature $file.FullName).SignerCertificate; if ($signer) { $store.Add($signer) } }
    $store.Close()
    $before = [Ear]::Count
    $setup = Start-Process $program.FullName '-i -h' -PassThru
    if (-not $setup.WaitForExit(60000)) { $setup.Kill() }
    $null = Wait-For { [Ear]::Count -gt $before } 30 500
    Restart-Service Audiosrv -Force
    $null = Wait-For { [Ear]::Count -gt $before } 30 500
}
function Name-Of([string]$id) { (Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render\$($id -replace '^.*\.')\Properties" -ErrorAction SilentlyContinue).'{a45c254e-df1c-4efd-8020-67d146a850e0},2' }

Part 'Виртуальные звуковые карты' {
    if ([Ear]::Count -gt 0) { return }
    Set-Service Audiosrv -StartupType Automatic
    Start-Service Audiosrv
    Add-Speakers 'VBCABLE_Driver_Pack45' 'VBCABLE_Setup_x64.exe'
    Add-Speakers 'HiFiCableAsioBridgeSetup_v1007' 'HiFiCableAsioBridgeSetup.exe'
    foreach ($id in [Ear]::All()) { Say "      $(Name-Of $id)$(if ($id -eq [Ear]::Chosen()) { ' — выбраны' })" }
}
$hasSound = [Ear]::Count -gt 0

function Listen([string]$what, [double]$tone, [int]$milliseconds = 6000) {
    if (-not $hasSound) { return }
    $sound = [Ear]::Record($milliseconds)
    $heard = [Ear]::Tone($sound, $tone)
    Check $what ($heard[0] -gt 0.97 -and $heard[2] -eq 0 -and [math]::Abs($heard[1] - $tone) -lt 1) ('звучит {0:0} % времени, {1:0.0} Гц вместо {2}, обрывов {3}, громкость {4:0.000}' -f ($heard[0] * 100), $heard[1], $tone, $heard[2], $heard[3])
}

Part 'Звук, карточка Windows и кнопки на клавиатуре' {
    if (-not $hasSound) { $script:failed++; Say 'НЕТ   Звука на этой машине нет — проверить нечем'; return }
    Put-Songs
    Open-Program 'звук'
    Start-Sleep 2
    if ($hasCards) { Check 'Карточка есть и до запуска музыки' (Card) (Card-Text) } else { Say '      карточку с песней эта Windows не показывает — проверяем без неё' }
    [Desk]::Key(0x20)
    Check 'Пробел — музыка играет' (Wait-For { (Status) -eq 'Playing' } 8 100) (Now)
    Start-Sleep 1
    Listen 'AAC 44,1 кГц слышно ровно' 440
    Shot '11-playing'
    # Видеокарты у сервера нет, всё рисует процессор: на обычном компьютере выходит меньше
    $script:program.Refresh(); $spent = $script:program.TotalProcessorTime; $clock = [Diagnostics.Stopwatch]::StartNew()
    Start-Sleep 5
    $script:program.Refresh()
    Say "      процессор: $([math]::Round(($script:program.TotalProcessorTime - $spent).TotalMilliseconds / $clock.ElapsedMilliseconds * 100)) % одного ядра из $env:NUMBER_OF_PROCESSORS, память $([math]::Round($script:program.WorkingSet64 / 1MB)) МБ"
    [Ear]::Begin(2500)
    Start-Sleep -Milliseconds 1200
    [Desk]::Key(0x27)
    $gap = [Ear]::Silence([Ear]::End())
    Check 'Перемотали стрелкой — звук вернулся сразу' ($gap -lt 150) ('тишина {0:0} мс' -f $gap)
    [Desk]::Key(0xB3)
    Check 'Кнопка «Пауза» на клавиатуре' (Wait-For { (Status) -eq 'Paused' } 5 100) (Now)
    Start-Sleep 1
    $loud = [Ear]::Loudest([Ear]::Record(1500))
    Check 'На паузе тихо' ($loud -lt 0.001) ('{0:0.0000}' -f $loud)
    if ($hasCards) {
        $null = Card-Press ((Card).TryPlayAsync())
        Check 'Карточка: «Играть»' (Wait-For { (Status) -eq 'Playing' } 5 100) (Card-Text)
        $null = Card-Press ((Card).TryChangePlaybackPositionAsync([TimeSpan]::FromSeconds(40).Ticks))
        Start-Sleep 1
        $at = (Card).GetTimelineProperties().Position.TotalSeconds
        Check 'Карточка: перемотка на 0:40' ($at -ge 39 -and $at -lt 45) "$at"
    } else {
        [Desk]::Key(0xB3)
        Check 'И «Играть»' (Wait-For { (Status) -eq 'Playing' } 5 100) (Now)
        [Desk]::Key(0x27); Start-Sleep 1
    }
    Listen 'После перемотки звук ровный' 440 3000
    [Desk]::Key(0xB0)
    Check 'Кнопка «Следующая» на клавиатуре' (Wait-For { (Now) -match 'Opus' } 5 200) (Now)
    Start-Sleep 2
    Listen 'Opus слышно ровно' 660
    # Ctrl+↓ шесть раз: ползунок 100 → 70 %, а отсчёты — вдвое меньше
    $before = [Ear]::Tone([Ear]::Record(700), 660)[3]
    foreach ($n in 1..6) { [Desk]::Key(0x28, 0x11) }
    Start-Sleep -Milliseconds 150
    $after = [Ear]::Tone([Ear]::Record(700), 660)[3]
    Check 'Громкость меняется сразу' ([math]::Abs($after / $before - 0.49) -lt 0.03) ('{0:0.000} → {1:0.000}' -f $before, $after)
    foreach ($n in 1..6) { [Desk]::Key(0x26, 0x11) }
    # Человек выбрал в Windows другие колонки, надел или снял наушники
    $usual = [Ear]::Chosen()
    $other = [Ear]::All() | Where-Object { $_ -ne $usual -and (Name-Of $_) -notmatch '16ch' } | Select-Object -First 1
    if ($other) {
        Say "      $(Name-Of $usual) → $(Name-Of $other)"
        [Ear]::Choose($other)
        Start-Sleep 2
        Listen 'Выбрали другие колонки — музыка перешла на них' 660 3000
        [Ear]::Plug($other, $false)
        Start-Sleep 3
        Check 'Их отключили — Windows вернулась к прежним' ([Ear]::Chosen() -eq $usual)
        Listen 'И музыка тоже' 660 3000
        [Ear]::Plug($other, $true)
        Start-Sleep 1
        [Ear]::Choose($usual)
        Start-Sleep 2
        Listen 'Подключили снова, выбрали прежние — играет' 660 3000
    } else { Say '      вторых колонок нет — смену не проверить' }
    # Конец первой песни и начало второй — без щели. Стрелка вправо — на 10 секунд вперёд: пять раз — почти до конца
    [Desk]::Key(0xB1); [Desk]::Key(0xB1)
    $null = Wait-For { (Now) -match 'AAC' } 5 200
    foreach ($n in 1..5) { [Desk]::Key(0x27); Start-Sleep -Milliseconds 150 }
    Start-Sleep 1
    $gap = [Ear]::Silence([Ear]::Record(11000))
    Check 'Следующая песня началась без щели' ((Now) -match 'Opus' -and $gap -lt 60) ('тишина между песнями {0:0} мс; {1}' -f $gap, (Now))
    Start-Sleep 3
    Journal | Select-Object -Last 40 | ForEach-Object { Say "      | $_" }
    Close-Program
    $saved = Saved
    Check 'Место песни сохранилось' ($saved.songs[$saved.index].title -match 'Opus' -and $saved.position -gt 3000) "$($saved.songs[$saved.index].title), $($saved.position / 1000) с"
    Open-Program 'снова'
    Start-Sleep 1
    Check 'Открыли снова — та же песня' ([Desk]::Title($script:window) -match 'Opus') "$(Now)"
    [Desk]::Click($script:window, 60, 720); Start-Sleep 2
    Shot '12-player'
    Close-Program
}

# ---- Обновление и удаление

Part 'Обновление, пока программа открыта' {
    Remove-Item $desktop
    Open-Program 'до-обновления'
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $setup = Start-Process $Setup '/S' -PassThru -Wait
    Check 'Установщик сам закрыл программу и обновил её' ($setup.ExitCode -eq 0 -and $script:program.HasExited -and (Test-Path -LiteralPath "$place\CloudPlayer.exe")) ("{0:0} с" -f $clock.Elapsed.TotalSeconds)
    Check 'Ярлык, убранный со стола, не вернулся' (-not (Test-Path $desktop))
    Check 'Песни и настройки на месте' ((Test-Path "$env:APPDATA\CloudPlayer\Downloads.json") -and (Test-Path "$env:LOCALAPPDATA\CloudPlayer\songs\tone-aac.m4a"))
    Set-Loud '-Dsun.java2d.uiScale=1.5'
    Open-Program 'после-обновления'
    Start-Sleep 5
    Shot '13-scale-150'
    $at, $free = [Desk]::Place($script:window), [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    Check 'При масштабе 150 % окно помещается на экране целиком' ($at.Left -ge $free.Left - 8 -and $at.Top -ge $free.Top -and $at.Right -le $free.Right + 8 -and $at.Bottom -le $free.Bottom + 8) "$($at.Left), $($at.Top) — $($at.Right), $($at.Bottom); свободно до $($free.Right), $($free.Bottom)"
    Close-Program
}

Part 'Тихое удаление' {
    $setup = Start-Process "$place\Uninstall.exe" '/S' -PassThru -Wait
    # Удаляющая программа копирует себя во временную папку и работает уже оттуда
    $null = Wait-For { -not (Test-Path $record) -and -not (Test-Path -LiteralPath $place) } 40 200
    Check 'Программы нет: ни папки, ни ярлыков, ни записи в Windows' (-not (Test-Path -LiteralPath $place) -and -not (Test-Path $menu) -and -not (Test-Path $record)) "$(if (Test-Path -LiteralPath $place) { (Get-ChildItem -LiteralPath $place -Recurse | Select-Object -First 5 -ExpandProperty FullName) -join ', ' })"
    Check 'Песни и настройки остались' (Test-Path "$env:LOCALAPPDATA\CloudPlayer\songs\tone-aac.m4a")
}

$env:APPDATA, $env:LOCALAPPDATA = $usualRoaming, $usualLocal

Part 'Установка кнопками, как у человека' {
    Start-Process $Setup
    $script:window = Wait-For { $found = [Desk]::Titled('Установка CloudPlayer'); if ($found -ne $none) { $found } } 60
    if (-not $script:window) { throw 'окно установщика не появилось' }
    Start-Sleep 1
    $null = [Desk]::Front($script:window)
    Shot '14-setup'
    [Desk]::Key(0x0D)
    Start-Sleep 3
    Shot '15-setup-running'
    $place = "$usualLocal\Programs\CloudPlayer"
    $null = Wait-For { Test-Path $record } 120 500
    Start-Sleep 2
    Shot '16-setup-done'
    [Desk]::Key(0x0D)
    $script:window = Wait-For { $found = [Desk]::Program(); if ($found -ne $none) { $found } } 60 50
    Check 'Установщик открыл программу' $script:window
    Start-Sleep 5
    Shot '17-after-setup'
    $script:program = Get-Process -Id ([Desk]::Owner($script:window))
    $null = $script:program.Handle
    Close-Program
    Check 'Папка обычная' (Test-Path "$place\CloudPlayer.exe") $place
}

Part 'Удаление вместе с данными' {
    Start-Process "$usualLocal\Programs\CloudPlayer\Uninstall.exe"
    $script:window = Wait-For { $found = [Desk]::Titled('Удаление CloudPlayer'); if ($found -ne $none) { $found } } 30
    Start-Sleep 1
    $null = [Desk]::Front($script:window)
    Shot '18-uninstall'
    [Desk]::Key(0x0D)
    $null = Wait-For { -not (Test-Path $record) } 60 300
    Start-Sleep 1
    # Вопрос о песнях и настройках: «Да» — стрелкой влево
    $script:window = [Desk]::GetForegroundWindow()
    Shot '19-uninstall-question'
    [Desk]::Key(0x25); [Desk]::Key(0x0D)
    $null = Wait-For { -not (Test-Path "$usualRoaming\CloudPlayer") -and -not (Test-Path "$usualLocal\CloudPlayer") } 20 300
    Check 'Ответили «Да» — данных тоже нет' (-not (Test-Path "$usualRoaming\CloudPlayer") -and -not (Test-Path "$usualLocal\CloudPlayer") -and -not (Test-Path "$usualLocal\Programs\CloudPlayer"))
    Get-Process | Where-Object { $_.MainWindowTitle -match 'CloudPlayer' } | Stop-Process -Force
}

Part 'Антивирус Windows' {
    $scanner = Get-Item "$env:ProgramFiles\Windows Defender\MpCmdRun.exe" -ErrorAction SilentlyContinue
    if (-not $scanner) { Say '      Defender здесь нет — пропускаем'; return }
    $null = & $scanner -SignatureUpdate 2>&1
    $answer = & $scanner -Scan -ScanType 3 -File $Setup -DisableRemediation 2>&1 | Out-String
    if ($answer -match 'found no threats') { Check 'Defender: угроз нет' $true }
    elseif ($answer -match 'found \d+ threat') { Check 'Defender' $false $answer.Trim() }
    else { Say "      Defender не проверил: $($answer.Trim() -replace '\s+', ' ')" }
}

Say "Не прошло: $script:failed"
exit [math]::Min($script:failed, 1)
