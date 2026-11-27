# One measured run: starts the title through play-nvidia-8gb.ps1, samples the process, the PC's
# memory and the card every few seconds, and when the title ends writes report.md beside the log:
# frame times (the runtime's 5 s meter lines), memory peaks, the card's use and what went wrong.
#   scripts\measure-run.ps1 -Exe <your copy's executable> -Label safe -Safe -Build release -Target D:\vtx
# Everything the run writes goes to -OutRoot (default D:\victory-runs), never inside the source tree:
# the log holds data of the title.
# -Minutes      close the title after this many minutes (0, the default: when you close it)
# -Every        seconds between samples (5)
# Other parameters (-Safe, -Build, -Target, -DlssDir, -Pad, -More, -MinCommitGB) go to play-nvidia-8gb.ps1.
param(
    [Parameter(Mandatory)][string]$Exe,
    [string]$Label = 'run',
    [string]$OutRoot = 'D:\victory-runs',
    [int]$Minutes = 0,
    [int]$Every = 5,
    [switch]$Safe,
    [ValidateSet('diag', 'release')][string]$Build = 'release',
    [string]$Target = $(if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $PSScriptRoot '..\target' }),
    [string]$DlssDir,
    [switch]$Pad,
    [hashtable]$More = @{},
    [int]$MinCommitGB = 48
)
$ErrorActionPreference = 'Stop'

# Not inside a source tree (a folder with .victory-root above it).
$probe = [IO.Path]::GetFullPath($OutRoot)
while ($probe) {
    if (Test-Path (Join-Path $probe '.victory-root')) { Write-Host "$OutRoot is inside a VIctory source tree ($probe); pick another -OutRoot."; exit 1 }
    $probe = Split-Path $probe -Parent
}
$dir = Join-Path $OutRoot ((Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + ($Label -replace '[^\w.-]', '_'))
New-Item -ItemType Directory -Force $dir | Out-Null
$log = Join-Path $dir 'victory.log'
$samples = Join-Path $dir 'samples.csv'

$play = @{ Exe = $Exe; Build = $Build; Target = $Target; More = $More; MinCommitGB = $MinCommitGB; Log = $log; NoWait = $true }
if ($Safe) { $play.Safe = $true }
if ($DlssDir) { $play.DlssDir = $DlssDir }
if ($Pad) { $play.Pad = $true }
$p = & (Join-Path $PSScriptRoot 'play-nvidia-8gb.ps1') @play
if (-not ($p -is [System.Diagnostics.Process])) { Write-Host 'The title did not start (see above).'; exit 1 }
$null = $p.Handle   # (kept, so that ExitCode can be read when it ends)
Get-ChildItem Env:VICTORY_* | Sort-Object Name | ForEach-Object { "$($_.Name)=$($_.Value)" } | Set-Content -Encoding utf8 (Join-Path $dir 'settings.txt')
"started $(Get-Date -Format s), pid $($p.Id), $Label, safe=$([bool]$Safe), dlss=$([bool]$DlssDir), build=$Build" | Set-Content -Encoding utf8 (Join-Path $dir 'run.txt')
Write-Host "Measuring into $dir (pid $($p.Id)). Close the title to finish$(if ($Minutes -gt 0) { ", or it closes after $Minutes min" })."

$smi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
'time_s,private_gb,working_gb,ram_free_gb,commit_free_gb,gpu_util,vram_used_mb,gpu_shared_mb,power_w,temp_c,clock_mhz' | Set-Content -Encoding utf8 $samples
$start = Get-Date
$closing = $null
while (-not $p.HasExited) {
    $t = [math]::Round(((Get-Date) - $start).TotalSeconds)
    try {
        $p.Refresh()
        $os = Get-CimInstance Win32_OperatingSystem
        $gpu = @('', '', '', '', '')
        if ($smi) {
            $gpu = (& $smi.Source --query-gpu=utilization.gpu,memory.used,power.draw,temperature.gpu,clocks.gr --format=csv,noheader,nounits) -split ',\s*'
        }
        $shared = ''
        try {
            $c = Get-Counter "\GPU Process Memory(pid_$($p.Id)*)\Shared Usage" -ErrorAction Stop
            $shared = [math]::Round(($c.CounterSamples | Measure-Object CookedValue -Sum).Sum / 1MB)
        } catch {}
        $row = @($t, [math]::Round($p.PrivateMemorySize64 / 1GB, 2), [math]::Round($p.WorkingSet64 / 1GB, 2),
            [math]::Round($os.FreePhysicalMemory / 1MB, 2), [math]::Round($os.FreeVirtualMemory / 1MB, 2),
            $gpu[0], $gpu[1], $shared, $gpu[2], $gpu[3], $gpu[4]) -join ','
        Add-Content -Encoding utf8 $samples $row
    } catch {}
    if ($Minutes -gt 0 -and -not $closing -and ((Get-Date) - $start).TotalMinutes -ge $Minutes) {
        Write-Host "$Minutes min: closing the title."
        $closing = Get-Date
        [void]$p.CloseMainWindow()
    }
    if ($closing -and ((Get-Date) - $closing).TotalSeconds -ge 20 -and -not $p.HasExited) { Stop-Process -Id $p.Id -Force }
    Start-Sleep -Seconds $Every
}
$p.WaitForExit()
"exit $($p.ExitCode), $([math]::Round(((Get-Date) - $start).TotalMinutes, 1)) min" | Add-Content -Encoding utf8 (Join-Path $dir 'run.txt')
& (Join-Path $PSScriptRoot 'run-report.ps1') -Dir $dir -Label $Label
