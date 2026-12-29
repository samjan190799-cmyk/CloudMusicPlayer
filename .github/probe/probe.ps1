# Проверка установщика на настоящей Windows: ставит CloudPlayer, запускает, нажимает кнопки, слушает колонки, обновляет и удаляет.
#   powershell -File check.ps1 -Setup CloudPlayer-1.1.0-Setup.exe -Songs songs -Shots shots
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
# Карточку показывает служба Windows. Если карточки нет, видно, кто виноват: программа или служба
function About-Cards {
    if (Card) { return }
    $services = @(Get-Service 'NPSMSvc*' -ErrorAction SilentlyContinue | ForEach-Object { "$($_.Name) $($_.Status) $($_.StartType)" })
    Say "      карточки: $(@($script:cards.GetSessions() | ForEach-Object SourceAppUserModelId) -join ', '); служба: $($services -join ', ')"
}
function Status { $card = Card; if ($card) { "$($card.GetPlaybackInfo().PlaybackStatus)" } }
function Card-Press($operation) { Await $operation ([bool]) }

# ---- Начало


$place = "$env:LOCALAPPDATA\Programs\CloudPlayer"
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
Part 'Виртуальная звуковая карта' {
    if ([Ear]::Count -gt 0) { return }
    # На серверах звука нет. Подписанный драйвер VB-CABLE заменяет колонки; нужен он только здесь
    $cable = New-Item -ItemType Directory -Force "$env:RUNNER_TEMP\cable"
    foreach ($pack in 45, 43) { try { Invoke-WebRequest "https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack$pack.zip" -OutFile "$cable\pack.zip" -UseBasicParsing; break } catch { Say "      набор $pack не скачался: $($_.Exception.Message)" } }
    Expand-Archive "$cable\pack.zip" $cable -Force
    $installer = Get-Item "$cable\VBCABLE_Setup_x64.exe"
    $signature = Get-AuthenticodeSignature $installer
    Say "      подпись: $($signature.Status), $($signature.SignerCertificate.Subject)"
    if ($signature.Status -ne 'Valid') { throw 'драйвер без правильной подписи не ставим' }
    $store = New-Object Security.Cryptography.X509Certificates.X509Store 'TrustedPublisher', 'LocalMachine'
    $store.Open('ReadWrite')
    foreach ($file in Get-ChildItem $cable -Filter *.cat) { $signer = (Get-AuthenticodeSignature $file.FullName).SignerCertificate; if ($signer) { $store.Add($signer) } }
    $store.Close()
    Set-Service Audiosrv -StartupType Automatic
    Start-Service Audiosrv
    $null = (Start-Process $installer.FullName '-i -h' -PassThru).WaitForExit(60000)
    $null = Wait-For { [Ear]::Count -gt 0 } 30 500
    Restart-Service Audiosrv -Force
    $null = Wait-For { [Ear]::Count -gt 0 } 30 500
    Say "      звуковых устройств: $([Ear]::Count)"
}

function Name-Of([string]$id) {
    $about = Get-ItemProperty "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\MMDevices\Audio\Render\$($id -replace '^.*\.', '')\Properties" -ErrorAction SilentlyContinue
    "$($about.'{a45c254e-df1c-4efd-8020-67d146a850e0},2') ($($about.'{b3f8fa53-0004-438e-9003-51a46e139bfc},6'))"
}
function Heard {
    [Ear]::End()
    Say "      нажали: $([Ear]::Marks)"
    Say "      $([Ear]::Notes -join ' | ')"
}
function Devices { foreach ($id in [Ear]::All()) { Say "      $(if ($id -eq [Ear]::Chosen()) { '*' } else { ' ' }) $id $(Name-Of $id)" } }

Part 'Вторая звуковая карта' {
    $folder = New-Item -ItemType Directory -Force "$env:RUNNER_TEMP\hifi"
    Invoke-WebRequest 'https://download.vb-audio.com/Download_CABLE/HiFiCableAsioBridgeSetup_v1007.zip' -OutFile "$folder\pack.zip" -UseBasicParsing
    Expand-Archive "$folder\pack.zip" $folder -Force
    Get-ChildItem $folder -Recurse | ForEach-Object { Say "      $($_.FullName) $($_.Length)" }
    $installer = Get-ChildItem $folder -Recurse -Filter *Setup*.exe | Select-Object -First 1
    $signature = Get-AuthenticodeSignature $installer.FullName
    Say "      подпись: $($signature.Status), $($signature.SignerCertificate.Subject)"
    if ($signature.Status -ne 'Valid') { throw 'без правильной подписи не ставим' }
    $setup = Start-Process $installer.FullName '-i -h' -PassThru
    if (-not $setup.WaitForExit(40000)) { Say '      установщик не закончил'; $setup.Kill() }
    Restart-Service Audiosrv -Force
    Start-Sleep 3
}
Devices

$first = [Ear]::Chosen()
$null = Start-Process $Setup '/S' -PassThru -Wait
Set-Loud
Put-Songs
Open-Program 'звук'
Start-Sleep 2
[Desk]::Key(0xB3); Start-Sleep 2
[Desk]::Key(0xB0); Start-Sleep 2
function Try-All([string]$when) {
    Say "== $when"
    foreach ($n in 1..3) { [Ear]::Begin(3000); Start-Sleep 1; [Ear]::Mark('стрелка вправо'); [Desk]::Key(0x27); Heard }
    [Ear]::Begin(4000); Start-Sleep 1; [Ear]::Mark('пауза'); [Desk]::Key(0xB3); Start-Sleep 1; [Ear]::Mark('играть'); [Desk]::Key(0xB3); Heard
    [Desk]::Key(0x25); [Desk]::Key(0x25); [Desk]::Key(0x25); Start-Sleep 1
}
Try-All 'Перемотка и пауза'
[Ear]::Quiet($true); Start-Sleep 1
Try-All 'То же, но другая программа не даёт карте уснуть'
[Ear]::Quiet($false); Start-Sleep 1
Part 'Смена колонок' {
    foreach ($id in @([Ear]::All() | Where-Object { $_ -ne $first })) {
        Say "== выбираем $(Name-Of $id)"
        [Ear]::Choose($id); Start-Sleep 2
        [Ear]::Begin(2500); Heard
        Say '== отключаем'
        [Ear]::Plug($id, $false); Start-Sleep 3
        Say "      теперь выбраны $(Name-Of ([Ear]::Chosen()))"
        [Ear]::Begin(2500); Heard
        [Ear]::Plug($id, $true); Start-Sleep 1
        [Ear]::Choose($first); Start-Sleep 2
        Say '== вернули первые'
        [Ear]::Begin(2500); Heard
    }
}
Journal | ForEach-Object { Say "      | $_" }
exit 0
