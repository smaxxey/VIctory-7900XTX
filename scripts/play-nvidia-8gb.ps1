# Starts the title on an NVIDIA card with 8 GB of VRAM and a PC with 16 GB of RAM
# (an RTX 4060 Laptop first). Same use as play.ps1:
#   scripts\play-nvidia-8gb.ps1 -Exe <path of your own copy's executable>
# -Safe         the four paths that turned the picture black on an 8 GB RTX 3070 off
#               (avatarmanz/VIctory-7900XTX#124); the first thing to try
# -Build        target\diag (the default) or target\release
# -More         other settings: -More @{VICTORY_CARD_BUFFERS_MB='1024'}
# -Target       the build folder: CARGO_TARGET_DIR when it is set, else target\ here
# -Pad          the pad only: no GTA V-style keyboard and mouse (VICTORY_KBM_GTA, Belobug #295)
# -DlssDir      the folder of nvngx_dlss.dll (the NVIDIA/DLSS SDK's lib\Windows_x86_64\rel): the
#               title's FidelityFX upscale becomes DLSS (#203). Needs a build with the dlss
#               feature (VICTORY_DLSS_SDK set): cargo build --release -p victory --features dlss
#
# The values come from runs others made on 8 GB NVIDIA cards (#124, #182, #251, #267)
# and from the defaults of play.ps1. None of them has been measured on this machine yet.
#
# Before the first run: the title asks for about 22-25 GB of private memory on top of
# what Windows uses, so with 16 GB of RAM the page file has to be large (a system
# commit limit of about 48 GB or more). The script checks that and stops if it is lower.
param(
    [Parameter(Mandatory)][string]$Exe,
    [switch]$Safe,
    [ValidateSet('diag', 'release')][string]$Build = 'diag',
    [hashtable]$More = @{},
    [int]$MinCommitGB = 48,
    [string]$Target = $(if ($env:CARGO_TARGET_DIR) { $env:CARGO_TARGET_DIR } else { Join-Path $PSScriptRoot '..\target' }),
    [string]$DlssDir,
    [switch]$Pad,
    # The runtime's log (its stderr) to this file, stdout beside it (measure-run.ps1 uses these).
    [string]$Log,
    # With -Log: hand back the started process instead of waiting for it.
    [switch]$NoWait
)
$settings = @{
    # The card: the first NVIDIA adapter, whatever the hybrid PC calls adapter 0.
    VICTORY_D3D12_ADAPTER = 'NVIDIA'
    # 8 GB of VRAM (#267): a 720p display mode, card buffers capped, room kept for targets,
    # texture levels only when the title holds them.
    VICTORY_DISPLAY_MODE = '1280x720'
    VICTORY_CARD_BUFFERS_MB = '1280'; VICTORY_CARD_BUFFERS_MIN_MB = '1'
    VICTORY_CARD_ROOM_FOR_TARGETS_MB = '1024'; VICTORY_TEXTURE_ROOM_PERCENT = '90'
    VICTORY_LEVELS_ON_DEMAND = '1'; VICTORY_LEVELS_MIN_KB = '256'
    VICTORY_SPARES_BY_HEADROOM = '1'
    # NVIDIA caps the view heap at 1,000,000: table slots go back as soon as a flight lands (#237).
    VICTORY_EARLY_TABLES = '1'
    # 16 GB of RAM (#281): windows on the card keep their CPU side in plain memory.
    VICTORY_WINDOW_PLAIN = '1'
    # 16 GB of RAM (trustno1-coder/VIctory-NVIDIA cda4987): windows of title memory in card memory
    # the CPU maps (resizable BAR, on here: BAR1 = 8192 MiB) while a fifth of the card is free. On a
    # 16 GB PC with an RTX 3060 12 GB, 3 GB of them took the run from 2-3 fps and a crash to 10-12 fps.
    VICTORY_WINDOWS_BAR_MB = '2048'
    # 16 GB of RAM (#206): idle textures go under memory pressure, fewer empty blocks are kept.
    VICTORY_RESIDENCY = '1'
    # Pipelines: few workers at the lowest priority on a 10-core laptop CPU (#143).
    VICTORY_PIPELINE_WORKERS = '4'; VICTORY_PIPELINE_LOWEST = '1'
    # 16 GB of RAM (#164): long driver compiles count against the slow-build limit at first use.
    VICTORY_PIPELINE_LOW_MEMORY = '1'
    # The title ends itself when its main thread stalls about 30 s, which a 16 GB PC paging can do
    # (crashes at +0x23cf683 in #251, #145): disarmed on build 1.0.2.1.
    VICTORY_NO_WATCHDOG = '1'
    # From play.ps1.
    VICTORY_RELAY = '2'; VICTORY_CARD_REHASH_RUNS = '1'; VICTORY_JOIN_COPIES = '1'
    VICTORY_INDIRECT_WINDOW = '1'; VICTORY_RELAY_COPY = '1'; VICTORY_INDIRECT_BATCH = '2'
    VICTORY_MAP_THREADS = '1'; VICTORY_TITLE_PRIORITIES = '0'; VICTORY_CARD_AWAKE = '1'
    VICTORY_SHOW_AFTER = '1'; VICTORY_AMBIENT = '0.8'
}
# Light DRED only where it does anything: a diagnostics build (Belobug #327).
if ($Build -eq 'diag') { $settings.VICTORY_D3D12_DRED = 'light' }
# Keyboard and mouse as in GTA V on PC (Belobug #295); a pad still takes over when used.
if (-not $Pad) { $settings.VICTORY_KBM_GTA = '1' }
if ($Safe) {
    # #124: with these on, 8 GB showed a black world; with them off, the right picture.
    $settings.VICTORY_TEXTURE_NO_WAIT = '0'; $settings.VICTORY_CARD_STEPS = '0'
    $settings.VICTORY_WIDE_BACK = '0'; $settings.VICTORY_UNDER_WIDE = '0'; $settings.VICTORY_LAND_ECHO = '0'
} else {
    $settings.VICTORY_TEXTURE_NO_WAIT = '1'; $settings.VICTORY_CARD_STEPS = '2'; $settings.VICTORY_WIDE_BACK = '1'
    $settings.VICTORY_THIN = '1'; $settings.VICTORY_THIN_THREADS = '6'
    $settings.VICTORY_JOIN_PARTS = '8'; $settings.VICTORY_UPLOAD_AHEAD = '1'
    # Less memory (#206, run xtx-xcuts: 26.3 GB committed, was 29.3): buffers the card reads
    # where the title keeps them, windows cut on 1 MiB.
    $settings.VICTORY_PORT_ALL = '1'; $settings.VICTORY_WINDOW_KB = '1024'
    # Card steps read fills through placed copies (#105; in the RTX 4080's 27 fps set, #143).
    $settings.VICTORY_PLACED_FORWARD = '1'
    # Indirect dispatches wider than 65,535 groups split on 32-lane cards (#10; the strip of blocks
    # at the bottom of the screen in #35). Experimental.
    $settings.VICTORY_DISPATCH_SPLIT = '1'
}
if ($DlssDir) {
    if (-not (Test-Path (Join-Path $DlssDir 'nvngx_dlss.dll'))) { Write-Host "No nvngx_dlss.dll in $DlssDir."; exit 1 }
    $settings.VICTORY_UPSCALE = 'dlss'; $settings.VICTORY_DLSS_DIR = (Resolve-Path $DlssDir).Path
}
foreach ($k in $More.Keys) { $settings[$k] = $More[$k] }

$victory = Join-Path $Target "$Build\victory.exe"
if (-not (Test-Path $victory)) { Write-Host "No $victory. Build it first (README.md)."; exit 1 }
if (-not (Test-Path $Exe)) { Write-Host "No $Exe."; exit 1 }
$os = Get-CimInstance Win32_OperatingSystem
$commitGB = [math]::Round(($os.TotalVirtualMemorySize * 1KB) / 1GB, 1)
if ($commitGB -lt $MinCommitGB) {
    Write-Host "The system commit limit is $commitGB GB; this title needs about $MinCommitGB GB with 16 GB of RAM."
    Write-Host "Make the page file larger (System > About > Advanced system settings > Performance > Advanced > Virtual memory),"
    Write-Host "or pass -MinCommitGB <n> to start anyway."
    exit 1
}
$paths = 'VICTORY_CONFIG', 'VICTORY_GAME_DIR', 'VICTORY_CACHE_DIR', 'VICTORY_DATA_DIR'
$inherited = @(Get-ChildItem Env:VICTORY_* | Where-Object { $_.Name -notin $paths })
foreach ($entry in $inherited) { Remove-Item "Env:$($entry.Name)" }
foreach ($k in $settings.Keys) { Set-Item "Env:$k" $settings[$k] }
$Exe = (Resolve-Path $Exe).Path
Push-Location (Join-Path $PSScriptRoot '..')   # victory.toml is looked for here
try {
    if ($Log) {
        $started = Start-Process -FilePath (Resolve-Path $victory).Path -PassThru -NoNewWindow `
            -ArgumentList @('run', "`"$Exe`"", '--execute', '--console', 'series-s') `
            -WorkingDirectory (Get-Location).Path -RedirectStandardError $Log -RedirectStandardOutput "$Log.out"
        if ($NoWait) { return $started }
        $started.WaitForExit()
        exit $started.ExitCode
    }
    & $victory run $Exe --execute --console series-s
} finally { Pop-Location }
