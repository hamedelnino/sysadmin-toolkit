# Veeam Backup & Replication Monitoring with Zabbix

Monitor Veeam B&R jobs in Zabbix with a PowerShell script, `zabbix_sender`, and Low-Level Discovery (LLD).
The script runs on the Veeam server as a Scheduled Task, under a least-privilege local account, and **no password is stored in any file**.

## What it monitors

For every Veeam job (discovered automatically):

| Item key | Meaning | Type of information | Units |
|---|---|---|---|
| `job[<name>]` | Last result: `Success`, `Warning`, `Failed`, `None` (running), `Disabled`, `NoSession` | Text | |
| `jobDur[<name>]` | Duration of the last (or current) session | Numeric (unsigned) | `s` |
| `jobLR[<name>]` | Seconds since the last run finished | Numeric (unsigned) | `s` |
| `jobLRD[<name>]` | Last run end time (Unix timestamp) | Numeric (unsigned) | `unixtime` |

Host-level items (health of the script itself):

| Item key | Meaning | Type of information | Units |
|---|---|---|---|
| `veeam.script.lastrun` | Heartbeat: when the script last ran | Numeric (unsigned) | `unixtime` |
| `veeam.script.errors` | Number of errors in the last run | Numeric (unsigned) | |

The heartbeat matters: if the script or the Scheduled Task stops, job items only go silent and nobody notices that backups are no longer monitored.

## Files in this folder

| File | Purpose |
|---|---|
| `Veeam-Zabbix-Simple.ps1` | The script that runs on the Veeam server |
| `zbx_veeam_template.yaml` | Zabbix template (import-ready, Zabbix 7.x format): items, discovery, triggers, macros |

> **Credits:** the original idea (LLD with `job.json` and a trapper-based template) comes from a public example that I adapted and extended. If you publish this, add a link to the original source here and check its license.

## Tested environment

- Veeam Backup & Replication 12.x (script runs on the Veeam server itself)
- Zabbix 7.x server; Zabbix Agent 2 installed on the Veeam server (only for `zabbix_sender.exe`)
- Windows Server, PowerShell 5.1

The script and the item/trigger logic were tested in production. The v2 template file in this folder was validated for YAML syntax only. **Import it on a test host first** (see the migration notes).

## How it works

```
Task Scheduler (local account "zabbix", every 10 min)
   -> PowerShell script -> Veeam PowerShell module (Get-VBRJob)
   -> writes all values to sender_data.txt
   -> zabbix_sender -i sender_data.txt -> Zabbix trapper items
```

How Zabbix handles the discovery data:

```
job.json  (trapper item, Text, preprocessing: replace "?" with '"')
   -> job.discovery  (dependent discovery rule, master item = job.json)
        -> item prototypes: job[], jobLR[], jobDur[], jobLRD[]
```

All values are sent in one batch, so `zabbix_sender.exe` starts only once per run.

Suggested layout on the Veeam server:

```
C:\zabbix_agent2\bin\zabbix_sender.exe
C:\zabbix_agent2\scripts\Veeam-Zabbix-Simple.ps1   <- script (read-only for the service account)
C:\zabbix_agent2\scripts\veeam\                    <- log + data files (Modify for the service account)
```

Do **not** commit `sender_data.txt` or `veeam_zabbix.log` (they contain your job names). The `.gitignore` in this repo already excludes them.

---

# Setup guide

Run all PowerShell commands on the Veeam server as Administrator.

## Step 1. Create the local service account

```powershell
$pw = Read-Host "Password for local user 'zabbix'" -AsSecureString
New-LocalUser -Name "zabbix" -Password $pw -PasswordNeverExpires `
  -UserMayNotChangePassword -Description "Veeam to Zabbix monitoring (scheduled task only)"
```

Use a strong, unique password. You will type it again only when registering the task.

> The NetBIOS computer name is limited to 15 characters. If your server name is longer, Windows shows it truncated. `$env:COMPUTERNAME` always gives the correct value, so the commands below use it.

## Step 2. Give the account a Veeam role

The Veeam PowerShell module **only works for users with the *Veeam Backup Administrator* role**.
*Backup Viewer* and *Backup Operator* are not enough. The script fails with: `Only users with Veeam Backup Administrator role assigned can use Veeam Backup PowerShell Snap-in`.

1. Open the Veeam console.
2. Menu -> **Users and Roles** -> **Add**.
3. Select the user `<HOSTNAME>\zabbix`.
4. Role: **Veeam Backup Administrator**.

This is a strong role, so Step 5 and Step 7 are important.

## Step 3. Allow "Log on as a batch job"

Required for Scheduled Tasks. Without it, registering the task fails with: `this task requires that the user account specified has log on as batch job rights`.

1. `Win + R` -> `secpol.msc`
2. **Local Policies -> User Rights Assignment -> Log on as a batch job**
3. **Add User or Group** -> `zabbix` -> OK

If the server is a domain member and this policy comes from a GPO, a local change can be removed after a few minutes. Check with `gpupdate /force` or add the account in the GPO.
Also make sure the account is **not** in *Deny log on as a batch job*.

## Step 4. Copy the script and set folder permissions

```powershell
New-Item -ItemType Directory -Path C:\zabbix_agent2\scripts\veeam -Force
# copy Veeam-Zabbix-Simple.ps1 to C:\zabbix_agent2\scripts\
```

Edit the config block at the top of the script:

- `$zabbixServer`: IP or DNS name of the Zabbix server or proxy
- `$zabbixHost`: host name **exactly as it is in Zabbix**
- `$zabbixSenderPath`, `$workDir`: only if your paths differ

Give the account **Modify** on the data/log folder only:

```powershell
$acct = "$env:COMPUTERNAME\zabbix"
icacls "C:\zabbix_agent2\scripts\veeam" /grant "${acct}:(OI)(CI)M" /T
```

`/T` applies the permission to files that already exist.

## Step 5. Make the script read-only for the account

If the account is ever compromised, an attacker must not be able to change the script that it runs.

```powershell
$acct = "$env:COMPUTERNAME\zabbix"
$file = "C:\zabbix_agent2\scripts\Veeam-Zabbix-Simple.ps1"

icacls $file /inheritance:d            # stop inheriting, keep current entries as explicit
icacls $file /remove:g $acct           # remove any inherited Modify for the account
icacls $file /grant "${acct}:(RX)"     # Read & Execute only
icacls $file                           # verify
```

Expected result:

```
<HOSTNAME>\zabbix:(RX)
NT AUTHORITY\SYSTEM:(F)
BUILTIN\Administrators:(F)
BUILTIN\Users:(RX)
```

Also check the parent folder. The account must have only Read there, otherwise it could delete and recreate the script:

```powershell
icacls C:\zabbix_agent2\scripts
# if the account has (M) or (F):
icacls C:\zabbix_agent2\scripts /remove:g $acct
icacls C:\zabbix_agent2\scripts /grant "${acct}:(OI)(CI)(RX)"
# then re-apply the Modify permission on the data folder from Step 4
```

## Step 6. Create the Scheduled Task

```powershell
$action = New-ScheduledTaskAction -Execute "powershell.exe" `
  -Argument '-NoProfile -ExecutionPolicy Bypass -File "C:\zabbix_agent2\scripts\Veeam-Zabbix-Simple.ps1"'

$trigger = New-ScheduledTaskTrigger -Once -At (Get-Date) `
  -RepetitionInterval (New-TimeSpan -Minutes 10)

$settings = New-ScheduledTaskSettingsSet `
  -MultipleInstances IgnoreNew `
  -ExecutionTimeLimit (New-TimeSpan -Minutes 10) `
  -StartWhenAvailable

Register-ScheduledTask -TaskName "Veeam-Zabbix-Simple-task" `
  -Action $action -Trigger $trigger -Settings $settings `
  -User "$env:COMPUTERNAME\zabbix" -Password (Read-Host "Password") -RunLevel Limited
```

Why these settings:

- `-MultipleInstances IgnoreNew` and the script's mutex prevent overlapping runs.
- `-ExecutionTimeLimit` kills a hung run.
- `-StartWhenAvailable` runs a missed execution after a reboot.
- The password is asked interactively and stored by Windows, not in a file.

## Step 7. Deny interactive logon for the account

The account should be usable **only** by the Scheduled Task.
Do this **after** the task works (Step 9), because it also disables `runas`, which is handy for troubleshooting.

`secpol.msc` -> **Local Policies -> User Rights Assignment**, add `zabbix` to:

- **Deny log on locally**
- **Deny log on through Remote Desktop Services**

Do **not** add it to *Deny log on as a batch job* or *Deny log on as a service*, or the task will stop working.

## Step 8. Zabbix configuration

### 8.1 Import the template

1. **Data collection -> Templates -> Import** -> select `zbx_veeam_template.yaml`.
2. Create (or open) a host for the Veeam server. The host name must match `$zabbixHost` in the script.
3. Link the template **Simple Veeam Zabbix v1** to the host.

The template contains:

| Part | Details |
|---|---|
| Master item | `job.json` (trapper, Text). Preprocessing **Replace** `?` with `"` restores valid JSON. The script replaces double quotes with `?` to avoid quoting problems in `zabbix_sender`. |
| Discovery rule | `job.discovery`, type **Dependent item**, master item `job.json`. Macro `{#NOM}` = cleaned job name (only `a-z A-Z 0-9 _` are kept). |
| Item prototypes | `job[{#NOM}]`, `jobLR[{#NOM}]`, `jobDur[{#NOM}]`, `jobLRD[{#NOM}]` (all trapper) |
| Host items | `veeam.script.lastrun`, `veeam.script.errors` (trapper) |
| Macros | `{$VEEAM.JOB.MAXAGE}` = `1d`, `{$VEEAM.JOB.MAXDURATION}` = `12h`, `{$VEEAM.SCRIPT.NODATA}` = `2h` |

Optional hardening: in each trapper item you can fill *Allowed hosts* with the Veeam server IP, so other hosts cannot push values.

### 8.2 Triggers in the template

| Trigger | Condition | Severity |
|---|---|---|
| No data received for 6 hours | `job.json` has no data for 6h (Veeam connection failing) | High |
| Veeam monitoring script is not running | no heartbeat for `{$VEEAM.SCRIPT.NODATA}` | High |
| Veeam monitoring script reported errors | `veeam.script.errors > 0` | Average |
| backup `{#NOM}` failed | last result is `Failed`; recovers on `Success` or `Disabled` | High |
| backup `{#NOM}` Warning | last result is `Warning`; recovers on `Success` or `Disabled` | Average |
| Backup `{#NOM}` is older than ... (outdated) | `jobLR > {$VEEAM.JOB.MAXAGE:"{#NOM}"}` | High |
| Backup `{#NOM}` runs longer than ... | `jobDur > {$VEEAM.JOB.MAXDURATION:"{#NOM}"}` | Warning |

While a job is running its result is `None`. A running job does **not** clear a Failed/Warning problem; only `Success` (or `Disabled`) does.

### 8.3 Per-job thresholds with context macros

Jobs that run rarely (for example a copy job to an external disk) need different limits. Add **host-level** macros with the job name as context (use the cleaned name, same as `{#NOM}`):

| Macro | Value |
|---|---|
| `{$VEEAM.JOB.MAXAGE:"BackupCopyJobToHDDExternal4TB"}` | `30d` |
| `{$VEEAM.JOB.MAXDURATION:"BackupCopyJobToHDDExternal4TB"}` | `24h` |

### 8.4 Important: wait for discovery

Item prototypes create real items **only when the discovery rule runs**. Until then, `zabbix_sender` reports `failed` for the new keys. After importing, wait for the discovery to run (the dependent rule is evaluated whenever `job.json` receives a value), or send the data again by running the script/task once more.

### 8.5 Migration from the original v1 template

If your host already uses the original template:

- The import updates the template **in place**, because the template and entity UUIDs are kept. Choose **Update existing** for templates, discovery rules, items, triggers and macros. Do not choose *Delete missing*.
- If you added extra items or prototypes by hand (for example `jobDur` or `jobLRD`), **remove them first**. Otherwise the import can fail with an "item already exists" error because the keys are the same but the UUIDs differ.
- `jobLR` changes from *Character* to *Numeric (unsigned)*. Old history of that item stays in the old string table and is not shown in graphs. New data works normally.
- Test on a copy of the host or in a quiet period first.

## Step 9. Test

```powershell
Start-ScheduledTask -TaskName "Veeam-Zabbix-Simple-task"
Start-Sleep 40
Get-ScheduledTaskInfo -TaskName "Veeam-Zabbix-Simple-task" | Select LastRunTime, LastTaskResult
Get-Content C:\zabbix_agent2\scripts\veeam\veeam_zabbix.log -Tail 5
```

Expected:

- `LastTaskResult` = `0`
- Log: `[INFO] Sender: processed=N failed=0 total=N`

In Zabbix, check **Monitoring -> Latest data**. `veeam.script.lastrun` should match the task time. Then apply Step 7 and run the test again.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| `this task requires that the user account specified has log on as batch job rights` | Missing user right | Step 3 |
| `LastTaskResult = 1` and **no new log lines** | Account cannot write the log folder, or wrong script path in the task action | Check `icacls` on `veeam\` (Step 4) and the task *Arguments* |
| `Fatal: Only users with Veeam Backup Administrator role...` | Wrong Veeam role | Step 2 |
| Log shows `processed=2` only | Veeam connection failed; only the heartbeat items were sent | Read the `Fatal:` line in the log |
| `processed: X; failed: 2` | Host-level items (heartbeat) do not exist yet | Link the template (Step 8.1) |
| `failed` > 0 for job keys | Discovery has not created the items yet | Step 8.4 |
| Job values never arrive | Wrong `$zabbixHost` (must match the Zabbix host name), or *Allowed hosts* does not include the Veeam server | Check both |
| Two jobs show the same data | Names collide after cleaning (`Backup-DB` and `Backup DB` both become `BackupDB`) | Rename one job; the script logs a `Duplicate cleaned name` warning |

Manual test of the batch file:

```powershell
& "C:\zabbix_agent2\bin\zabbix_sender.exe" -z <ZABBIX_SERVER> -i "C:\zabbix_agent2\scripts\veeam\sender_data.txt" -vv
```

A healthy answer: `processed: 58; failed: 0; total: 58`. Read the `processed/failed` numbers, not only the exit code.

## Design notes and trade-offs

- **No password in the script.** `Connect-VBRServer -Server localhost` uses the identity of the process. The account password exists only in Windows Task Scheduler.
- **Backup Administrator is a strong role.** The PowerShell module needs it, so the risk is reduced with denied interactive/RDP logon, a read-only script, a strong unique password, and write access only to the data folder. A stronger alternative is the Veeam REST API, where *Backup Viewer* is enough, but it needs a different script (token handling, `/jobs`, `/sessions`).
- **Batch sending** (`zabbix_sender -i`) is much faster than one process per value (about 60 values per run).
- **Discovery is sent only after a successful Veeam connection.** A failed run never sends an empty list that could delete items. Keep the discovery rule's *Keep lost resources period* at 7 days or more.
- **`jobLR` is a snapshot.** It is calculated when the script runs. If the script stops, the value is stale, which is why the heartbeat trigger exists. For disabled jobs `jobLR` is not updated, so use `Disabled` handling and context macros if needed.
- **Veeam Agent / NAS jobs.** `Get-VBRJob` does not always return every job type (for example Agent jobs managed by the backup server, or NAS jobs). If a job is missing, check `Get-VBRComputerBackupJob` and extend the script in the same way.

## Security checklist

- [ ] Account `zabbix` is a local user with a strong unique password
- [ ] Role in Veeam: Veeam Backup Administrator (no other rights on the system)
- [ ] *Log on as a batch job*: allowed
- [ ] *Deny log on locally* and *Deny log on through Remote Desktop Services*: set
- [ ] Script file: `(RX)` for the account; parent folder not writable by the account
- [ ] Only the `veeam\` data folder is writable by the account
- [ ] Heartbeat item and trigger work
- [ ] Discovery rule *Keep lost resources period* is 7 days or more
