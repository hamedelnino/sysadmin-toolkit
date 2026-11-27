<#
.SYNOPSIS
    Returns one NVIDIA GPU metric for a Zabbix agent UserParameter.

.DESCRIPTION
    Calls nvidia-smi and prints a single value to stdout.
    Backward compatible with the original script: the four original metric names
    (utilization, temperature, memory_used, memory_total) work the same way.

.PARAMETER metric
    utilization    GPU core load, %
    temperature    GPU temperature, degrees C
    memory_used    VRAM used, MiB
    memory_total   VRAM total, MiB
    memory_percent VRAM used, % (calculated)
    power_draw     Power draw, W

.PARAMETER gpu
    GPU index as shown by "nvidia-smi -L". Default 0 (first GPU).

.EXAMPLE
    .\gpu_metrics.ps1 -metric utilization
    .\gpu_metrics.ps1 -metric temperature -gpu 1
#>
param(
    [Parameter(Mandatory = $true)][string]$metric,
    [int]$gpu = 0
)

$ErrorActionPreference = 'Stop'
$inv = [System.Globalization.CultureInfo]::InvariantCulture

# Find nvidia-smi (newer drivers: System32, older drivers: NVSMI folder)
$nvsmi = @(
    (Join-Path $env:SystemRoot "System32\nvidia-smi.exe"),
    (Join-Path $env:ProgramFiles "NVIDIA Corporation\NVSMI\nvidia-smi.exe")
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $nvsmi) {
    [Console]::Error.WriteLine("nvidia-smi.exe not found")
    exit 1
}

# Query only the selected GPU
$raw = & $nvsmi -i $gpu `
    "--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw" `
    "--format=csv,noheader,nounits" 2>&1

if ($LASTEXITCODE -ne 0 -or -not $raw) {
    [Console]::Error.WriteLine("nvidia-smi failed: $raw")
    exit 1
}

$f = (($raw | Select-Object -First 1) -split ',') | ForEach-Object { $_.Trim() }

# nvidia-smi prints "[N/A]" or "[Not Supported]" when a value is unavailable.
# Return $null in that case, so the Zabbix item becomes "not supported" instead of getting junk.
function ConvertTo-Number([string]$s) {
    $d = 0.0
    if ([double]::TryParse($s, [System.Globalization.NumberStyles]::Float, $inv, [ref]$d)) { return $d }
    return $null
}

$util  = ConvertTo-Number $f[0]
$temp  = ConvertTo-Number $f[1]
$used  = ConvertTo-Number $f[2]
$total = ConvertTo-Number $f[3]
$power = ConvertTo-Number $f[4]

$value = switch ($metric) {
    "utilization"    { $util }
    "temperature"    { $temp }
    "memory_used"    { $used }
    "memory_total"   { $total }
    "memory_percent" { if ($null -ne $used -and $total -gt 0) { [math]::Round($used / $total * 100, 1) } else { $null } }
    "power_draw"     { $power }
    default          { [Console]::Error.WriteLine("Unknown metric '$metric'"); exit 1 }
}

if ($null -eq $value) {
    [Console]::Error.WriteLine("Value for '$metric' is not available on this GPU")
    exit 1
}

# Always dot as decimal separator, regardless of Windows regional settings
[string]::Format($inv, "{0}", $value)
