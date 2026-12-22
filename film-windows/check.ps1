param([string]$Base, [string]$PrDll, [string]$PrScripts, [string]$MainScripts, [string]$Out)
$ErrorActionPreference = "Stop"
New-Item -ItemType Directory -Force $Out | Out-Null
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Win {
  [DllImport("kernel32.dll", SetLastError=true, CharSet=CharSet.Unicode)] static extern IntPtr CreateFileW(string p, uint a, uint s, IntPtr x, uint d, uint f, IntPtr t);
  [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr CreateFileMappingW(IntPtr h, IntPtr s, uint p, uint hi, uint lo, IntPtr n);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
  public static int Ask(string path) {
    IntPtr h = CreateFileW(path, 0xA0000000, 5, IntPtr.Zero, 3, 0x80, IntPtr.Zero);
    if (h == (IntPtr)(-1)) return Marshal.GetLastWin32Error();
    IntPtr s = CreateFileMappingW(h, IntPtr.Zero, 0x1000020, 0, 0, IntPtr.Zero);
    int code = s == IntPtr.Zero ? Marshal.GetLastWin32Error() : 0;
    if (s != IntPtr.Zero) CloseHandle(s);
    CloseHandle(h);
    return code;
  }
}
"@
[void][Win]::SetProcessDPIAware()
(New-Object -ComObject Shell.Application).MinimizeAll()
$log = New-Object System.Collections.Generic.List[string]
function Say([string]$t) { $log.Add($t); Write-Host $t; $log | Set-Content -Encoding utf8 (Join-Path $Out "result.txt") }
$script:failed = 0
function Expect([bool]$held, [string]$what) { if ($held) { Say "ok    $what" } else { $script:failed += 1; Say "WRONG $what" } }

$app = Join-Path $env:LOCALAPPDATA "Programs\Ardia"
$data = Join-Path $env:RUNNER_TEMP "data"
$updates = Join-Path $data "Updates"
New-Item -ItemType Directory -Force $updates | Out-Null
$env:ARDIA_DATA_DIR = $data
$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$settings = @{ defaultProfileId = "default"; onboardingCompleted = $true; cliControl = $true; restoreSession = $true; warnBeforeQuitting = $false; warnBeforeClosingWindow = $false; warnBeforeClosingLastTab = $false }
$seed = @{
  version = 2; profileOrder = @("default"); windowOrder = @("w1"); focusedWindowId = "w1"
  profiles = @{ default = @{ id = "default"; name = "Personal"; color = "#E8833A"; icon = $null; createdAt = 1 } }
  windows = @(@{ id = "w1"; profileId = "default"; incognito = $false; sidebarOpen = $true; frame = @(8, 8, ($screen.Width - 16), ($screen.Height - 80)); createdAt = 1; tabIds = @(); activeTabIds = @{} })
  tabs = @(); groups = @(); splits = @(); closedTabs = @(); closedWindows = @(); closedGroups = @(); cleanedTabs = @(); settings = $settings
}
function Seed { [System.IO.File]::WriteAllText((Join-Path $data "session.json"), ($seed | ConvertTo-Json -Depth 12), (New-Object System.Text.UTF8Encoding $false)) }
function Running { @(Get-Process Ardia -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq (Join-Path $app "Ardia.exe") }) }
function Stop-Ardia { & taskkill /IM Ardia.exe /T /F 2>&1 | Out-Null; $global:LASTEXITCODE = 0; Start-Sleep 3 }
function Shot([string]$name) {
  $b = New-Object System.Drawing.Bitmap $screen.Width, $screen.Height
  $g = [System.Drawing.Graphics]::FromImage($b); $g.CopyFromScreen(0, 0, 0, 0, $b.Size); $g.Dispose()
  $b.Save((Join-Path $Out "$name.png")); $b.Dispose()
}
function Install([string]$setup) {
  $p = Start-Process $setup -ArgumentList "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART" -PassThru; $null = $p.Handle; $p.WaitForExit()
  if ($p.ExitCode -ne 0) { throw "$setup exited with $($p.ExitCode)" }
}
function Files { $h = @{}; Get-ChildItem -LiteralPath $app -Recurse -File -Force | ForEach-Object { $h[$_.FullName.Substring($app.Length + 1)] = (Get-FileHash -LiteralPath $_.FullName).Hash }; $h }
function Changed($a, $b) { @(($a.Keys + $b.Keys) | Sort-Object -Unique | Where-Object { $a[$_] -ne $b[$_] }) }
function Make-Old([string]$name) {
  $path = Join-Path $app $name; $bytes = [System.IO.File]::ReadAllBytes($path)
  $at = [System.Text.Encoding]::ASCII.GetString($bytes, 0, 1024).IndexOf("DOS mode")
  if ($at -lt 0) { throw "$name has no DOS text to change" }
  $bytes[$at] = [byte][char]"d"; [System.IO.File]::WriteAllBytes($path, $bytes)
}
function Block([string]$file) {
  $make = Join-Path $env:RUNNER_TEMP "block.ps1"
  @"
`$ErrorActionPreference = 'Stop'
`$all = Join-Path `$env:RUNNER_TEMP 'allowall.xml'; `$xml = Join-Path `$env:RUNNER_TEMP 'policy.xml'
[System.IO.File]::WriteAllText(`$all, [System.IO.File]::ReadAllText('C:\Windows\schemas\CodeIntegrity\ExamplePolicies\AllowAll.xml'))
`$deny = New-CIPolicyRule -DriverFilePath '$file' -Level Hash -Deny
Merge-CIPolicy -PolicyPaths `$all -OutputFilePath `$xml -Rules `$deny | Out-Null
`$id = (Set-CIPolicyIdInfo -FilePath `$xml -PolicyName 'Ardia check' -ResetPolicyID) -replace '^.*(\{[0-9A-Fa-f-]+\}).*$', '`$1'
Set-RuleOption -FilePath `$xml -Option 0; Set-RuleOption -FilePath `$xml -Option 3 -Delete; Set-RuleOption -FilePath `$xml -Option 16
`$cip = Join-Path `$env:RUNNER_TEMP "`$id.cip"
ConvertFrom-CIPolicy -XmlFilePath `$xml -BinaryFilePath `$cip | Out-Null
CiTool.exe --update-policy `$cip -json | Out-Null
`$id
"@ | Set-Content -Encoding utf8 $make
  $id = (& powershell -NoProfile -ExecutionPolicy Bypass -File $make 2>&1 | Select-Object -Last 1).ToString().Trim()
  $until = (Get-Date).AddSeconds(60)
  while ((Get-Date) -lt $until -and [Win]::Ask($file) -eq 0) { Start-Sleep 2 }
  Say "policy $id blocks $(Split-Path -Leaf $file): Windows answers $([Win]::Ask($file)) for the new one, $([Win]::Ask((Join-Path $app (Split-Path -Leaf $file)))) for the installed one"
  $id
}
function Unblock([string]$id, [string]$file) {
  & CiTool.exe --remove-policy $id -json | Out-Null
  $until = (Get-Date).AddSeconds(60)
  while ((Get-Date) -lt $until -and [Win]::Ask($file) -ne 0) { Start-Sleep 2 }
  Say "policy removed: Windows answers $([Win]::Ask($file)) for the new $(Split-Path -Leaf $file)"
}
function Update([string]$setup, [string]$name) {
  if (-not (Test-Path $updates)) { New-Item -ItemType Directory $updates | Out-Null }
  Seed
  $build = 99999999
  $copy = Join-Path $updates "Ardia-Setup-$build.exe"; Copy-Item $setup $copy -Force
  Remove-Item "$copy.blocked" -Force -ErrorAction SilentlyContinue
  $text = Join-Path $Out "$name-setup.log"
  $clock = [System.Diagnostics.Stopwatch]::StartNew()
  $p = Start-Process $copy -ArgumentList "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART", "/relaunch=1", "/LOG=`"$text`"" -PassThru
  $null = $p.Handle; $p.WaitForExit(); $took = $clock.Elapsed.TotalSeconds
  foreach ($i in 1..14) { Start-Sleep -Milliseconds 1500; Shot "$name-$('{0:d2}' -f $i)" }
  Say ("setup exited with {0} after {1:n1} s" -f $p.ExitCode, $took)
  Get-Content $text | Where-Object { $_ -match "Windows blocks|No app-control block|could not be checked|did not reopen|noted for Ardia" } | ForEach-Object { Say "setup's log: $_" }
  $p.ExitCode
}
function Attempt([string]$name, [scriptblock]$body) { Say ""; Say "== $name"; try { & $body } catch { $script:failed += 1; Say "WRONG $name stopped: $_ $($_.ScriptStackTrace)" } finally { Stop-Ardia } }

Say "$((Get-CimInstance Win32_OperatingSystem).Caption) $([Environment]::OSVersion.Version)"
Install $Base; Stop-Ardia
$new = Join-Path $env:RUNNER_TEMP "new"
Copy-Item -LiteralPath $app -Destination $new -Recurse
Get-ChildItem -LiteralPath $new -Force | Where-Object { $_.Name -like "unins*" -or $_.Name -in "Ardia.ico", "ardia-gpui-files.txt" } | Remove-Item -Force
Copy-Item -LiteralPath $PrDll -Destination (Join-Path $new "ArdiaApp.dll") -Force
$version = (Get-Content -Raw (Join-Path $new "Ardia.build.json") | ConvertFrom-Json).version
Start-Process (Join-Path $app "unins000.exe") -ArgumentList "/VERYSILENT", "/SUPPRESSMSGBOXES", "/NORESTART" -Wait
$until = (Get-Date).AddSeconds(60); while ((Test-Path $app) -and (Get-Date) -lt $until) { Start-Sleep 1 }
if (Test-Path $app) { Remove-Item $app -Recurse -Force }
$made = @{}
foreach ($side in @{ Name = "pr"; At = $PrScripts }, @{ Name = "main"; At = $MainScripts }) {
  $to = Join-Path $env:RUNNER_TEMP "setup-$($side.Name)"
  & (Join-Path $side.At "make-installer.ps1") -Source $new -Out $to -Cpu x64 -Version $version -FastCompression
  $made[$side.Name] = Join-Path $to "Ardia-Setup-x64.exe"
  Say "built Ardia $version with $($side.Name)'s setup script ($([Math]::Round((Get-Item $made[$side.Name]).Length / 1MB)) MB)"
}
$NewSetup = $made.pr; $MainSetup = $made.main
Say ""; Say "== the PR's own blocked.test.ps1"
try { & (Join-Path $PrScripts "installer\blocked.test.ps1") *>&1 | ForEach-Object { if ("$_" -match "^blocked installer") { Say "$_" } else { Write-Host $_ } }; Say "ok    it passes" } catch { $script:failed += 1; Say "WRONG it failed: $_" }
Stop-Ardia
Install $NewSetup; Stop-Ardia
Make-Old "ArdiaApp.dll"; Make-Old "Ardia.exe"
$old = Files
Say "the installed old version has $($old.Count) files"

foreach ($blocked in "ArdiaApp.dll", "Ardia.exe") {
  $short = if ($blocked -eq "Ardia.exe") { "exe" } else { "dll" }
  Attempt "the PR's setup, with the new $blocked blocked" {
    $id = Block (Join-Path $new $blocked)
    try {
      $exit = Update $NewSetup "pr-$short"
      Expect ($exit -eq 7) "setup stopped before installing (exit code 7)"
      $changed = Changed $old (Files)
      Expect ($changed.Count -eq 0) "every installed file is the same ($($changed.Count) changed: $(($changed | Select-Object -First 5) -join ', '))"
      Expect ((Running).Count -gt 0) "the old Ardia is open again"
      Expect (-not (Test-Path (Join-Path $updates "Ardia-Setup-99999999.exe.blocked"))) "Ardia read the note and removed it"
      Get-ChildItem $data -Recurse -Filter *.log -ErrorAction SilentlyContinue | Select-String "was refused before it changed" | Select-Object -First 2 | ForEach-Object { Say "Ardia's log: $($_.Line)" }
      Stop-Ardia; Remove-Item (Join-Path $Out "pr-$short-setup.log.again") -ErrorAction SilentlyContinue
      $before = @(Get-CimInstance Win32_Process -Filter "Name LIKE 'Ardia-Setup%'").Count
      Start-Process (Join-Path $app "Ardia.exe"); $seen = 0
      foreach ($i in 1..40) { Start-Sleep -Milliseconds 500; $seen += @(Get-CimInstance Win32_Process -Filter "Name LIKE 'Ardia-Setup%'").Count }
      Shot "pr-$short-next-start"
      Expect ($seen -eq 0 -and (Running).Count -gt 0) "the next start stays open and doesn't run setup again"
      Expect ((Changed $old (Files)).Count -eq 0) "the files are still the same after it"
    } finally { Stop-Ardia; Unblock $id (Join-Path $new $blocked) }
  }
}

Attempt "main's setup today, with its new ArdiaApp.dll blocked" {
  $id = Block (Join-Path $new "ArdiaApp.dll")
  try {
    $exit = Update $MainSetup "main-dll"
    Say "main's setup: exit code $exit, $((Changed $old (Files)).Count) files changed, ArdiaApp.dll replaced by the blocked one: $((Get-FileHash (Join-Path $app 'ArdiaApp.dll')).Hash -eq (Get-FileHash (Join-Path $new 'ArdiaApp.dll')).Hash)"
  } finally { Stop-Ardia; Unblock $id (Join-Path $new "ArdiaApp.dll") }
}

Attempt "the PR's setup without a policy" {
  $exit = Update $NewSetup "pr-free"
  Expect ($exit -eq 0) "the same setup installs (exit code 0)"
  Expect ((Get-FileHash (Join-Path $app "ArdiaApp.dll")).Hash -eq (Get-FileHash (Join-Path $new "ArdiaApp.dll")).Hash) "the new ArdiaApp.dll is in place"
  Expect ((Running).Count -gt 0) "the new Ardia is open"
  $lines = Get-Content (Join-Path $Out "pr-free-setup.log")
  $asked = $lines | Where-Object { $_ -match "No app-control block" } | Select-Object -First 1
  $first = $lines | Where-Object { $_ -match "Extracting temporary file.*Ardia\.exe" } | Select-Object -First 1
  if ($asked -and $first) { Say ("the check took {0:n1} s" -f ([datetime]::ParseExact($asked.Substring(0, 23), "yyyy-MM-dd HH:mm:ss.fff", $null) - [datetime]::ParseExact($first.Substring(0, 23), "yyyy-MM-dd HH:mm:ss.fff", $null)).TotalSeconds) } else { Say "the log doesn't time the check" }
}
Say ""; Say "$($script:failed) expectations not met"
if ($script:failed) { exit 1 }
