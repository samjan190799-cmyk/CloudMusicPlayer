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

Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices; using System.Threading; using System.IO; using System.Text;
public static class Hear {
  [ComImport, Guid("BCDE0395-E52F-467C-8E3D-C4579291692E")] class Devices { }
  [ComImport, Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IDevices { [PreserveSig] int EnumAudioEndpoints(int flow, int state, out IntPtr all); [PreserveSig] int GetDefaultAudioEndpoint(int flow, int role, out IDevice device); }
  [ComImport, Guid("D666063F-1587-4E43-81F1-B948E807363F"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IDevice { [PreserveSig] int Activate(ref Guid id, int context, IntPtr options, [MarshalAs(UnmanagedType.IUnknown)] out object result); }
  [ComImport, Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface IClient {
    [PreserveSig] int Initialize(int mode, uint flags, long duration, long period, IntPtr format, IntPtr session); [PreserveSig] int GetBufferSize(out uint frames); [PreserveSig] int GetStreamLatency(out long latency); [PreserveSig] int GetCurrentPadding(out uint frames);
    [PreserveSig] int IsFormatSupported(int mode, IntPtr format, out IntPtr closest); [PreserveSig] int GetMixFormat(out IntPtr format); [PreserveSig] int GetDevicePeriod(out long usual, out long least); [PreserveSig] int Start(); [PreserveSig] int Stop(); [PreserveSig] int Reset(); [PreserveSig] int SetEventHandle(IntPtr handle);
    [PreserveSig] int GetService(ref Guid id, [MarshalAs(UnmanagedType.IUnknown)] out object service); }
  [ComImport, Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)] interface ICapture { [PreserveSig] int GetBuffer(out IntPtr data, out uint frames, out uint flags, out ulong position, out ulong time); [PreserveSig] int ReleaseBuffer(uint frames); [PreserveSig] int GetNextPacketSize(out uint frames); }
  public static List<string> Notes = new List<string>();
  public static float[] Sound; public static int Rate;
  // Пишем и каждую странность: пропуск, отметку «тишина», скачок места или времени
  public static void Record(int milliseconds) {
    Notes.Clear();
    IDevice device; object made; IntPtr format; Guid client = new Guid("1CB9AD4C-DBFA-4C32-B178-C2F568A703B2"), capture = new Guid("C8ADBD64-E71E-48A0-A4DE-185C395CD317");
    ((IDevices)new Devices()).GetDefaultAudioEndpoint(0, 0, out device); device.Activate(ref client, 23, IntPtr.Zero, out made);
    IClient sound = (IClient)made; sound.GetMixFormat(out format); int channels = Marshal.ReadInt16(format, 2); Rate = Marshal.ReadInt32(format, 4);
    long usual, least; sound.GetDevicePeriod(out usual, out least);
    int code = sound.Initialize(0, 0x20000, 20000000, 0, format, IntPtr.Zero); if (code < 0) { Notes.Add("Initialize 0x" + code.ToString("X8")); Sound = new float[0]; return; }
    sound.GetService(ref capture, out made); ICapture ear = (ICapture)made;
    List<float> all = new List<float>(); float[] part = new float[0]; ulong next = 0, before = 0; uint last = 0; int packets = 0; bool wasSilent = false;
    System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew(); sound.Start();
    Notes.Add("period " + usual / 10000.0 + " ms, " + Rate + " Hz, channels " + channels);
    long quietSince = 0;
    while (clock.ElapsedMilliseconds < milliseconds) {
      uint frames, flags; ulong position, time; IntPtr data; Thread.Sleep(3);
      if (packets == 0 && clock.ElapsedMilliseconds > quietSince + 500) { quietSince = clock.ElapsedMilliseconds; Notes.Add("no packets at " + quietSince + " ms"); }
      while (ear.GetNextPacketSize(out frames) >= 0 && frames > 0) {
        ear.GetBuffer(out data, out frames, out flags, out position, out time);
        double at = all.Count * 1000.0 / Rate;
        if (packets == 0) Notes.Add("first packet at " + clock.ElapsedMilliseconds + " ms, " + frames + " frames, flags " + flags);
        else {
          if (position != next) Notes.Add(string.Format("at {0:0} ms: position jumps by {1} frames, time by {2:0.0} ms, flags {3}", at, (long)position - (long)next, (time - before) / 10000.0, flags));
          else if ((time - before) / 10000.0 > last * 1000.0 / Rate + 5) Notes.Add(string.Format("at {0:0} ms: packet came after {1:0.0} ms instead of {2:0.0}, flags {3}", at, (time - before) / 10000.0, last * 1000.0 / Rate, flags));
        }
        bool isSilent = (flags & 2) != 0; if (isSilent != wasSilent) { Notes.Add(string.Format("at {0:0} ms: flag silent = {1}", at, isSilent)); wasSilent = isSilent; }
        next = position + frames; before = time; last = frames; packets++;
        int count = (int)frames * channels; if (part.Length < count) part = new float[count]; Marshal.Copy(data, part, 0, count);
        for (int i = 0; i < count; i += channels) all.Add(isSilent ? 0 : part[i]);
        ear.ReleaseBuffer(frames);
      }
    }
    sound.Stop(); Sound = all.ToArray(); Notes.Add("packets " + packets + ", sound " + all.Count * 1000L / Rate + " ms of " + milliseconds);
  }
  /// Тишина и громкость по 5 мс: где началась, сколько длилась
  public static List<string> Gaps() {
    List<string> answer = new List<string>(); int size = Rate / 200, count = Sound.Length / size, since = -1; double most = 0;
    double[] loud = new double[count]; for (int b = 0; b < count; b++) { double m = 0; for (int i = 0; i < size; i++) m = Math.Max(m, Math.Abs(Sound[b * size + i])); loud[b] = m; most = Math.Max(most, m); }
    answer.Add("loudest " + most.ToString("0.0000"));
    for (int b = 0; b <= count; b++) { bool isQuiet = b < count && loud[b] < 0.02; if (isQuiet && since < 0) since = b; if (!isQuiet && since >= 0) { answer.Add("quiet from " + since * 5 + " ms for " + (b - since) * 5 + " ms"); since = -1; } }
    if (answer.Count > 14) { int n = answer.Count; answer.RemoveRange(14, n - 14); answer.Add("... all " + n); }
    return answer;
  }
  public static void Wave(string file, double tone, int seconds) {
    int rate = 48000, n = rate * seconds; using (BinaryWriter to = new BinaryWriter(File.Create(file))) {
      to.Write(Encoding.ASCII.GetBytes("RIFF")); to.Write(36 + n * 4); to.Write(Encoding.ASCII.GetBytes("WAVEfmt ")); to.Write(16); to.Write((short)1); to.Write((short)2); to.Write(rate); to.Write(rate * 4); to.Write((short)4); to.Write((short)16); to.Write(Encoding.ASCII.GetBytes("data")); to.Write(n * 4);
      for (int i = 0; i < n; i++) { short v = (short)(3000 * Math.Sin(2 * Math.PI * tone * i / rate)); to.Write(v); to.Write(v); } } }
}
'@
function Ears([string]$what, [int]$milliseconds) {
    [Hear]::Record($milliseconds)
    Say "== $what ($([DateTime]::UtcNow.ToString('HH:mm:ss.fff')) — конец записи)"
    [Hear]::Gaps() | ForEach-Object { Say "      $_" }
    [Hear]::Notes | Select-Object -First 16 | ForEach-Object { Say "      . $_" }
}
Ears 'ничего не играет' 1500
[Hear]::Wave("$Shots\tone.wav", 440, 40)
$other = New-Object Media.SoundPlayer "$Shots\tone.wav"
$other.Load(); $other.Play(); Start-Sleep 1
Ears 'другая программа (PlaySound)' 12000
$other.Stop(); Start-Sleep 1
Ears 'другая программа остановлена' 1500
$setupDone = Start-Process $Setup '/S' -PassThru -Wait
Set-Loud
Put-Songs
Open-Program 'звук'
Start-Sleep 2
$cpu = $script:program.TotalProcessorTime
[Desk]::Key(0xB3); Start-Sleep -Milliseconds 600
Ears 'CloudPlayer сразу после запуска' 15000
[Desk]::Key(0xB3); Start-Sleep 1
Ears 'CloudPlayer на паузе' 1500
Ears 'CloudPlayer на паузе, ещё раз' 1500
[Desk]::Key(0xB3); Start-Sleep -Milliseconds 600
Ears 'CloudPlayer после паузы' 3000
[Desk]::Key(0xB0); Start-Sleep -Milliseconds 600
Ears 'CloudPlayer, следующая песня' 12000
$null = [Desk]::ShowWindow($script:window, 6); Start-Sleep 1
Ears 'CloudPlayer свёрнут' 10000
$script:program.Refresh()
Say "      процессор программы: $([math]::Round(($script:program.TotalProcessorTime - $cpu).TotalSeconds, 1)) с"
Journal | ForEach-Object { Say "      | $_" }
exit 0
