# The report of a run measure-run.ps1 made (or of any folder holding victory.log, and samples.csv
# and run.txt if there): report.md beside them.
#   scripts\run-report.ps1 -Dir D:\victory-runs\20261127-180000-safe
param(
    [Parameter(Mandatory)][string]$Dir,
    [string]$Label = (Split-Path $Dir -Leaf)
)
$log = Join-Path $Dir 'victory.log'
$samples = Join-Path $Dir 'samples.csv'
$run = if (Test-Path (Join-Path $Dir 'run.txt')) { Get-Content (Join-Path $Dir 'run.txt') } else { @() }
$lines = if (Test-Path $log) { Get-Content $log | ForEach-Object { $_ -replace '\x1b\[[0-9;]*m', '' } } else { @() }
$meter = foreach ($l in $lines) {
    if ($l -match 'frame times over the last 5 s: (\d+) frames, median ([\d.]+) ms, p95 ([\d.]+), p99 ([\d.]+), longest ([\d.]+); (\d+) over 50 ms, (\d+) over 100 ms') {
        [pscustomobject]@{ Frames = [int]$matches[1]; Median = [double]$matches[2]; P95 = [double]$matches[3]; P99 = [double]$matches[4]; Longest = [double]$matches[5]; Over50 = [int]$matches[6]; Over100 = [int]$matches[7] }
    }
}
function Get-Stats($rows, $name) {
    if (-not $rows) { return "| $name | - | - | - | - | - |" }
    $frames = ($rows | Measure-Object Frames -Sum).Sum
    $fps = [math]::Round($frames / (5 * @($rows).Count), 1)
    $med = @($rows | Sort-Object Median)[[int][math]::Floor((@($rows).Count - 1) / 2)].Median
    $p95 = ($rows | Measure-Object P95 -Maximum).Maximum
    $longest = ($rows | Measure-Object Longest -Maximum).Maximum
    $over = ($rows | Measure-Object Over100 -Sum).Sum
    "| $name | $fps | $med | $p95 | $longest | $over |"
}
$all = @($meter)
$steady = if ($all.Count -ge 4) { $all[[int]($all.Count / 2)..($all.Count - 1)] } else { $all }
$s = if (Test-Path $samples) { Import-Csv $samples } else { @() }
function Get-Peak($col) { $v = @($s | Where-Object { $_.$col -ne '' } | ForEach-Object { [double]$_.$col }); if ($v) { ($v | Measure-Object -Maximum).Maximum } else { '-' } }
function Get-Least($col) { $v = @($s | Where-Object { $_.$col -ne '' } | ForEach-Object { [double]$_.$col }); if ($v) { ($v | Measure-Object -Minimum).Minimum } else { '-' } }
function Get-Mean($col) { $v = @($s | Where-Object { $_.$col -ne '' } | ForEach-Object { [double]$_.$col }); if ($v) { [math]::Round(($v | Measure-Object -Average).Average) } else { '-' } }
$bad = 'host GPU failure|device removed|DEVICE_REMOVED|0x887A000|panicked|0xc0000005|out of memory|0x8007000E'
$trouble = @($lines | Where-Object { $_ -match $bad } | Select-Object -First 12)
$warns = @($lines | Where-Object { $_ -match '\bWARN\b|\bERROR\b' } | ForEach-Object {
        ($_ -replace '^\S+\s+', '' -replace '0x[0-9a-fA-F]+', '0x..' -replace '\d+(\.\d+)?', 'n').Trim()
    } | Group-Object | Sort-Object Count -Descending | Select-Object -First 12)
$dropped = @($lines | Where-Object { $_ -match 'dropped [\d.]+/frame without a host pipeline' } | Select-Object -Last 3)

$report = @()
$report += "# $Label, $(Get-Date -Format 'yyyy-MM-dd HH:mm')"
$report += ''
$report += (($run -join '; ') + '. Settings: settings.txt.')
$report += ''
$report += '## Frame times (the runtime''s 5 s lines)'
$report += ''
$report += '| part | fps | median ms | worst p95 ms | longest ms | frames over 100 ms |'
$report += '|---|---|---|---|---|---|'
$report += (Get-Stats $all 'whole run')
$report += (Get-Stats $steady 'second half')
$report += ''
$report += '## Memory and the card (samples.csv)'
$report += ''
$report += "- private memory of the process: peak $(Get-Peak private_gb) GB; working set peak $(Get-Peak working_gb) GB"
$report += "- the PC: least free RAM $(Get-Least ram_free_gb) GB, least free commit $(Get-Least commit_free_gb) GB"
$report += "- the card: VRAM used peak $(Get-Peak vram_used_mb) MB, shared GPU memory peak $(Get-Peak gpu_shared_mb) MB, use $(Get-Mean gpu_util) % on average, $(Get-Mean power_w) W, $(Get-Peak temp_c) C at most"
$report += ''
$report += '## What went wrong'
$report += ''
if ($trouble) { $report += $trouble | ForEach-Object { "- ``$($_.Trim())``" } } else { $report += '- no GPU failure, device removal, panic or access violation in the log' }
if ($dropped) { $report += ''; $report += 'Draws dropped without a host pipeline (last lines):'; $report += $dropped | ForEach-Object { "- ``$($_.Trim())``" } }
$report += ''
$report += 'Most frequent warnings and errors (numbers as n):'
$report += ''
if ($warns) { $report += $warns | ForEach-Object { "- $($_.Count)x ``$($_.Name)``" } } else { $report += '- none' }
$report | Set-Content -Encoding utf8 (Join-Path $Dir 'report.md')
Write-Host ''
$report | Select-Object -First 16 | ForEach-Object { Write-Host $_ }
Write-Host ''
Write-Host "Report: $(Join-Path $Dir 'report.md')"
