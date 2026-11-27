# Website TLS/SSL Certificate Monitoring with Zabbix Agent 2

Monitor the TLS/SSL certificate of websites (expiry date, validity, issuer, fingerprint changes) with Zabbix. No external scripts are needed: Zabbix Agent 2 has a built-in `web.certificate.get` check, and this template turns its JSON result into items and triggers.

## Files

| File | Purpose |
|---|---|
| `zbx_website_certificate_agent2_template.yaml` | Zabbix template **Website certificate by Zabbix agent 2** (export format 7.2) |

## Origin and license

This is the **official Zabbix template** (vendor: Zabbix, version 7.2-1, created with the Zabbix "Templator" tool). The file in this folder is an **unmodified copy** of the export that I use in production. I only added this README.

- The template is the work of Zabbix SIA and stays under Zabbix's license (current Zabbix versions are published under AGPL v3; see <https://www.zabbix.com/license>). It is not covered by the license of this repository.
- It is also included in the default Zabbix installation. If your Zabbix already has it, you do not need to import this file.
- Official discussion thread: see the link in the template description.

## What it monitors

| Item | Meaning |
|---|---|
| Expires on / Valid from | Certificate validity period (Unix time, shown as a date) |
| Validation result | `valid`, `invalid`, or `valid-but-self-signed` |
| Last validation status | Text message of the last check |
| Issuer, Subject, Subject alternative name | Certificate identity fields |
| Fingerprint, Serial number | To detect certificate replacement |
| Public key algorithm, Signature algorithm, Version | Technical details |
| Get | Raw JSON from `web.certificate.get`, checked every 15 minutes (master item) |

Other items are dependent items that read parts of the JSON, so each website needs only **one** check every 15 minutes.

### Triggers

| Trigger | Condition | Severity |
|---|---|---|
| Certificate: SSL certificate expires soon | fewer than `{$CERT.EXPIRY.WARN}` days left (default 7) | Warning |
| Certificate: SSL certificate is invalid | validation result contains `invalid` (expired, or issued for another domain) | High |
| Certificate: Fingerprint has changed | fingerprint is different from the previous value | Info |

The "expires soon" trigger depends on the "invalid" trigger, so an expired certificate does not create two alerts.

### Macros

| Macro | Default | Meaning |
|---|---|---|
| `{$CERT.WEBSITE.HOSTNAME}` | `<Put DNS name>` | DNS name of the website (also used for SNI) |
| `{$CERT.WEBSITE.PORT}` | `443` | TLS port |
| `{$CERT.WEBSITE.IP}` | empty | Optional: connect to this IP, but still use the DNS name for SNI and validation (useful to test one specific server behind a load balancer) |
| `{$CERT.EXPIRY.WARN}` | `7` | Days before expiry to raise the warning |

## Requirements

- Zabbix server 7.2 or newer to import this file as it is. (The same template ships with the product, so on older 7.x versions use the built-in copy.)
- A **Zabbix Agent 2** that can reach the websites on the TLS port. The agent opens the TLS connection, not the Zabbix server. This can be the agent on the Zabbix server itself, or on any server (or proxy host) in the right network.

## Setup

1. **Data collection -> Templates -> Import** -> select `zbx_website_certificate_agent2_template.yaml`.
   (Skip this step if the template already exists in your Zabbix.)
2. Create **one host per website** (for example `cert-example.com`). Give it an **Agent interface** that points to the Zabbix Agent 2 that will do the check.
   The template uses the macros above, so one template can be linked only once per host. That is why each website needs its own host.
3. Link the template **Website certificate by Zabbix agent 2** to the host.
4. In the host's **Macros** tab, set `{$CERT.WEBSITE.HOSTNAME}` (and the port if it is not 443). Optionally change `{$CERT.EXPIRY.WARN}`.
5. Wait a few minutes and check **Monitoring -> Latest data**.

Test the check from the Zabbix server before creating the host:

```bash
zabbix_get -s <AGENT2_IP> -k 'web.certificate.get[example.com,443]'
```

You should get a JSON with `x509`, `result`, and `sha1_fingerprint` fields.

## Practical tips

- **Warning time:** 7 days is short if renewal needs approvals or manual work. 14 to 30 days is safer. Set `{$CERT.EXPIRY.WARN}` per host, or change the default in the template.
- **Self-signed certificates** get the result `valid-but-self-signed`. The "invalid" trigger does **not** fire for it. Add your own trigger if you want an alert.
- **Internal sites with a private CA:** the agent validates the certificate with the trust store of the operating system it runs on. Install your CA certificate there, or the result will be `invalid`.
- **Many websites:** create the hosts with a script or with Zabbix API, or by cloning one host. Using host groups and tags makes filtering easier.
- **Fingerprint changed** is only informational. It can be a false positive when a site has several valid certificates (for example behind a load balancer).

## Troubleshooting

| Symptom | Likely cause | Fix |
|---|---|---|
| Item "Get" is not supported | Agent cannot connect to the site (firewall, DNS, wrong port) | Test with `zabbix_get`; test connectivity from the agent host |
| `Unsupported item key` | Agent is not Agent 2 (the classic agent has no `web.certificate.get`) | Use Zabbix Agent 2 |
| Validation is `invalid` but the site works in browsers | Private CA or missing intermediate certificate on the server | Install the CA on the agent host; fix the server's certificate chain |
| Dependent items have no data | The "Get" item is not working yet | Fix "Get" first; wait for the next 15 minute check |
