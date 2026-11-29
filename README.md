# sysadmin-toolkit

Scripts, templates and setup notes from my work as a network and systems administrator in a university data centre. Everything here is sanitized: no real hostnames, IP addresses or credentials.

## Contents

| Folder | What it is | Status |
|---|---|---|
| [`monitoring/website-certificate-zabbix`](monitoring/website-certificate-zabbix) | Zabbix Agent 2 template for TLS certificate expiry and fingerprint changes, with setup notes | Official Zabbix template, unmodified copy. In production |
| [`monitoring/nvidia-gpu-zabbix`](monitoring/nvidia-gpu-zabbix) | PowerShell script, UserParameters and template for NVIDIA GPU metrics on Windows (`nvidia-smi`) | Script in production. The latest script changes and the template were not yet run on a live server |
| [`monitoring/veeam-zabbix`](monitoring/veeam-zabbix) | PowerShell script and template for Veeam Backup & Replication job monitoring (`zabbix_sender` and low-level discovery) | Script and logic in production. The updated template was only checked for YAML syntax |
| [`python/bbb-attendance-export`](python/bbb-attendance-export) | Python scripts that turn a BBB meeting's `events.xml` into an attendance list (CSV) and a list of unique participants | Scripts in production. AI-assisted and tested by me. A synthetic sample is included |

Each folder has its own README with requirements, setup steps, troubleshooting and limitations. The "Status" column repeats what those READMEs say about testing, so nothing is presented as more tested than it is.

## How the scripts were written

The PowerShell scripts (GPU and Veeam) were written with AI assistance and a lot of trial and error. I tested and adjusted them until they worked; each folder's README says exactly what was tested where. The certificate template is the official Zabbix one and was not written by me.

## Before you use anything

Test on a non-production host first and read the setup notes. The Veeam script needs a Backup Administrator role, which is a strong permission; the README explains how the risk is reduced.

## License

MIT for my own scripts and templates (see [LICENSE](LICENSE)). Third-party material, such as the official Zabbix certificate template, keeps its own license; see [NOTICE](NOTICE).

## Author

Seyed Hamed Hosseini · [Portfolio](https://hamedelnino.github.io) · [LinkedIn](https://www.linkedin.com/in/seyed-hamed-hosseini-b5079362)
