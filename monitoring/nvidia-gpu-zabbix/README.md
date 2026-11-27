# NVIDIA GPU Monitoring with Zabbix (Windows, nvidia-smi)

Monitor an NVIDIA GPU on a Windows server with Zabbix. A small PowerShell script calls `nvidia-smi` and returns one value. The Zabbix agent runs it through a `UserParameter`.

Useful for servers with GPUs used for AI/LLM experiments, rendering, or VDI, where you want to see load, temperature, VRAM, and power in Zabbix.

## What it monitors

| Item key | Meaning | Units |
|---|---|---|
| `gpu.metric[utilization]` | GPU core load | % |
| `gpu.metric[temperature]` | GPU temperature | °C |
| `gpu.metric[memory_used]` | VRAM in use | MiB |
| `gpu.metric[memory_total]` | VRAM total | MiB |
| `gpu.metric[memory_percent]` | VRAM in use (calculated by the script) | % |
| `gpu.metric[power_draw]` | Power draw | W |

For servers with more than one GPU use the second key: `gpu.metric.idx[<metric>,<gpu index>]`, for example `gpu.metric.idx[temperature,1]`.
The GPU index is the number shown by `nvidia-smi -L`.

## Files

| File | Purpose |
|---|---|
| `gpu_metrics.ps1` | Script: prints one metric value. Run by the Zabbix agent. |
| `zabbix_agent2_gpu.conf` | The two `UserParameter` lines to add to the agent configuration |
| `zbx_nvidia_gpu_template.yaml` | Zabbix template (Zabbix 7.x import format): items, triggers, macros |

## Tested environment

- The script is a hardened version of a script that runs in production on a Windows server with an NVIDIA GPU, with Zabbix Agent 2 and Zabbix 7.x.
- The changes in this version (graceful handling of `[N/A]`, `memory_percent`, `power_draw`, GPU index) and the template file were **not yet run on a live server**. The template YAML was only checked for syntax. Test on one host first.

## How it works

```
Zabbix server  --(passive check)-->  Zabbix Agent 2 (Windows service)
                                       -> UserParameter gpu.metric[utilization]
                                       -> powershell.exe gpu_metrics.ps1 -metric utilization
                                       -> nvidia-smi --query-gpu=... --format=csv,noheader,nounits
```

If `nvidia-smi` fails or a value is `[N/A]`, the script prints nothing, writes the reason to stderr, and exits with code 1. The item becomes *not supported* in Zabbix, instead of storing a wrong value. The template has a `nodata` trigger for this case.

---

# Setup guide

## Step 1. Check nvidia-smi

On the GPU server, in PowerShell:

```powershell
& "C:\Windows\System32\nvidia-smi.exe" --query-gpu=index,name,utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw --format=csv
```

The script looks for `nvidia-smi.exe` in `C:\Windows\System32` (newer drivers) and in `C:\Program Files\NVIDIA Corporation\NVSMI` (older drivers).

## Step 2. Copy the script and protect it

```powershell
New-Item -ItemType Directory -Path C:\zabbix_agent2\scripts -Force
# copy gpu_metrics.ps1 to C:\zabbix_agent2\scripts\
```

**Important:** the Zabbix Agent 2 service runs as `LocalSystem` by default, so it runs this script as SYSTEM. Anyone who can edit the script can run code as SYSTEM. Allow write access to Administrators and SYSTEM only:

```powershell
$file = "C:\zabbix_agent2\scripts\gpu_metrics.ps1"
icacls $file /inheritance:r
icacls $file /grant "NT AUTHORITY\SYSTEM:(F)" "BUILTIN\Administrators:(F)" "BUILTIN\Users:(RX)"
icacls $file     # verify: nobody else has (M) or (F)
```

Also check the parent folder `C:\zabbix_agent2\scripts`: normal users must not have Modify there.

## Step 3. Test the script by hand

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\zabbix_agent2\scripts\gpu_metrics.ps1" -metric utilization
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "C:\zabbix_agent2\scripts\gpu_metrics.ps1" -metric memory_percent
```

You should see a number such as `37` or `61.4`. The decimal separator is always a dot, whatever the Windows regional settings are.

## Step 4. Add the UserParameters to the agent

Add the lines from `zabbix_agent2_gpu.conf` to your `zabbix_agent2.conf` (or to a file loaded with `Include=`). Change the script path if you saved it elsewhere. Then restart the agent:

```powershell
Restart-Service "Zabbix Agent 2"
```

Test with the agent itself:

```powershell
& "C:\zabbix_agent2\bin\zabbix_agent2.exe" -c "C:\zabbix_agent2\zabbix_agent2.conf" -t "gpu.metric[utilization]"
```

(adjust both paths to your installation), or from the Zabbix server:

```bash
zabbix_get -s <GPU_SERVER_IP> -k "gpu.metric[utilization]"
```

If `nvidia-smi` is slow on your server and the check times out, raise `Timeout=` in the agent configuration (seconds, maximum 30).

## Step 5. Zabbix configuration

1. **Data collection -> Templates -> Import** -> `zbx_nvidia_gpu_template.yaml`.
2. Link the template **NVIDIA GPU by nvidia-smi** to the host of the GPU server (the host needs an agent interface).
3. Wait one or two minutes and check **Monitoring -> Latest data**.

If you already created items by hand with the same keys, remove them before linking the template, or the link fails with "item already exists".

### Triggers

| Trigger | Condition | Severity |
|---|---|---|
| GPU metrics are not received | no data from `gpu.metric[utilization]` for 10 min | Average |
| GPU temperature is high | average over 5 min > `{$GPU.TEMP.WARN}` (80) | Warning |
| GPU temperature is critical | average over 5 min > `{$GPU.TEMP.HIGH}` (90) | High |
| GPU memory usage is over limit | VRAM % above `{$GPU.MEM.MAX}` (95) for 5 min | Warning |

The warning trigger depends on the critical one, so you do not get two alerts for the same event.
Thresholds depend on the card model. Change the macros per host, for example for a card that runs hotter by design.

There is no trigger on utilization on purpose: for AI or rendering servers, 100% load for hours is normal.

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Item is *not supported*: empty response | `nvidia-smi` not found, driver problem, or value is `[N/A]` | Run the script by hand (Step 3) and read the error message |
| `Unsupported item key` | UserParameter not loaded | Check the path of the config file the service uses, then restart the service |
| Works by hand, fails in Zabbix | Agent runs as SYSTEM with a different environment, or timeout | Test with `zabbix_agent2.exe -t`; raise `Timeout=` |
| `power_draw` not supported | The card or driver does not report power | Normal on some cards; disable that item on the host |
| Values look wrong with several GPUs | The default key reads GPU 0 only | Use `gpu.metric.idx[<metric>,<index>]` and clone the items per GPU |

## Limitations and ideas

- Each item starts its own `powershell.exe` and `nvidia-smi` process. With 6 items per minute this is fine for one GPU. For many GPUs, a better design is **one** master item that returns JSON for all GPUs plus dependent items and LLD (`{#GPU_INDEX}`), so `nvidia-smi` runs once per minute.
- This is Windows only. On Linux, the same idea works with a shell `UserParameter` calling `nvidia-smi` directly.
- For data-center GPUs you can also use NVIDIA DCGM instead of `nvidia-smi`.
