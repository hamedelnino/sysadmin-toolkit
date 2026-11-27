#Requires -Version 5.1
<#
.SYNOPSIS
    Sends Veeam B&R job status to Zabbix (LLD + trapper items) using zabbix_sender.

.DESCRIPTION
    Per job it sends: last result, last duration, seconds since last run,
    last run time (unix timestamp). It also sends a heartbeat and an error counter
    so you can detect when the script itself stops working.

    Runs on the Veeam server. No password is stored: the script connects to
    localhost with the account that runs the Scheduled Task.
#>
$ErrorActionPreference = 'Stop'

# ================= Config (edit these) =================
$zabbixServer     = "ZABBIX_SERVER_IP"                 # Zabbix server or proxy
$zabbixHost       = "VEEAM_HOST_NAME_IN_ZABBIX"        # must match the host name in Zabbix exactly
$zabbixSenderPath = "C:\zabbix_agent2\bin\zabbix_sender.exe"
$workDir          = "C:\zabbix_agent2\scripts\veeam"   # log + data files (user needs Modify here)
$logFile          = Join-Path $workDir "veeam_zabbix.log"
$dataFile         = Join-Path $workDir "sender_data.txt"
$maxLogBytes      = 5MB
# =======================================================

if (-not (Test-Path $workDir)) { New-Item -ItemType Directory -Path $workDir | Out-Null }
if ((Test-Path $logFile) -and (Get-Item $logFile).Length -gt $maxLogBytes) {
    Move-Item $logFile "$logFile.old" -Force
}

function Write-Log {
    param([string]$Message, [string]$Level = "INFO")
    $line = "{0} [{1}] {2}" -f (Get-Date -Format "yyyy-MM-dd HH:mm:ss"), $Level, $Message
    Add-Content -Path $logFile -Value $line
}

# All values are collected here and sent in one batch at the end
$script:metrics = New-Object System.Collections.Generic.List[string]
function Add-Metric {
    param([string]$Key, [string]$Value)
    $k = $Key.Replace('"', '\"')
    $v = $Value.Replace('"', '\"')
    $script:metrics.Add(('"{0}" "{1}" "{2}"' -f $zabbixHost, $k, $v))
}

function ConvertTo-UnixTime([datetime]$dt) {
    [int][DateTimeOffset]::new($dt).ToUnixTimeSeconds()
}

# Prevent two instances from running at the same time
$mutex = New-Object System.Threading.Mutex($false, "Global\VeeamZabbixMonitor")
if (-not $mutex.WaitOne(0)) {
    Write-Log "Another instance is still running. Exiting." "WARN"
    exit 0
}

$errorCount = 0
$connected  = $false

try {
    Write-Log "Run started"
    Import-Module Veeam.Backup.PowerShell -DisableNameChecking

    # Connect to localhost with the current account (no password in the script)
    Connect-VBRServer -Server "localhost"
    $connected = $true

    $backupJobs = @(Get-VBRJob)
    $now = Get-Date

    # --- Discovery (LLD) ---
    $names = @{}
    $discoveryData = foreach ($job in $backupJobs) {
        $clean = $job.Name -replace '[^a-zA-Z0-9_]', ''
        if ($names.ContainsKey($clean)) {
            Write-Log "Duplicate cleaned name '$clean' for job '$($job.Name)'" "WARN"
        }
        $names[$clean] = $true
        @{ "{#NOM}" = $clean }
    }
    $discoveryJson = ConvertTo-Json -InputObject @($discoveryData) -Compress
    # Double quotes are replaced with '?' to survive zabbix_sender quoting.
    # The master item "job.json" restores them with a "Replace" preprocessing step.
    Add-Metric "job.json" ($discoveryJson -replace '"', '?')

    # --- Per job metrics ---
    foreach ($job in $backupJobs) {
        try {
            $clean = $job.Name -replace '[^a-zA-Z0-9_]', ''

            if ($job.Info.IsScheduleEnabled -ne $true) {
                Add-Metric "job[$clean]" "Disabled"
                continue
            }

            $s = $job.FindLastSession()
            if (-not $s) {
                Add-Metric "job[$clean]" "NoSession"
                continue
            }

            Add-Metric "job[$clean]" ([string]$s.Result)

            if ($s.State -eq 'Working') {
                # Job is running now; EndTime is not valid yet
                $dur = [int]($now - $s.CreationTime).TotalSeconds
                Add-Metric "jobDur[$clean]" $dur
            }
            else {
                $dur = [int]($s.EndTime - $s.CreationTime).TotalSeconds
                Add-Metric "jobDur[$clean]"  $dur
                Add-Metric "jobLR[$clean]"   ([int]($now - $s.EndTime).TotalSeconds)
                Add-Metric "jobLRD[$clean]"  (ConvertTo-UnixTime $s.EndTime)
            }
        }
        catch {
            $errorCount++
            Write-Log "Job '$($job.Name)': $($_.Exception.Message)" "ERROR"
        }
    }
}
catch {
    $errorCount++
    Write-Log "Fatal: $($_.Exception.Message)" "ERROR"
}
finally {
    if ($connected) { try { Disconnect-VBRServer } catch {} }
}

# --- Heartbeat (lets Zabbix detect a dead script) ---
Add-Metric "veeam.script.lastrun" (ConvertTo-UnixTime (Get-Date))
Add-Metric "veeam.script.errors"  $errorCount

# --- Send everything in one batch ---
try {
    # UTF-8 without BOM (a BOM breaks the first line)
    [System.IO.File]::WriteAllLines($dataFile, $script:metrics, (New-Object System.Text.UTF8Encoding($false)))

    $out  = & $zabbixSenderPath -z $zabbixServer -i $dataFile -vv 2>&1
    $code = $LASTEXITCODE
    $text = ($out | ForEach-Object { "$_" }) -join ' '

    if ($text -match 'processed: (\d+); failed: (\d+); total: (\d+)') {
        $failed = [int]$Matches[2]
        $level  = if ($failed -gt 0) { "WARN" } else { "INFO" }
        Write-Log ("Sender: processed={0} failed={1} total={2}" -f $Matches[1], $failed, $Matches[3]) $level
    }
    else {
        $tail = ($out | Select-Object -Last 3 | ForEach-Object { "$_" }) -join ' | '
        Write-Log ("Sender exit={0}: {1}" -f $code, $tail) "ERROR"
    }
}
catch {
    Write-Log "Send failed: $($_.Exception.Message)" "ERROR"
}
finally {
    $mutex.ReleaseMutex()
    $mutex.Dispose()
}
