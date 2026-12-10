[![Español](https://img.shields.io/badge/lang-es-blue)](README.es.md)

<div align="center">
  <img src="logo.png" alt="Gjallarhorn Logo" width="500"/>

  # Gjallarhorn Community - Blue Team Platform

  **Open-source SOC platform for Blue Team operations**

  *Powered by [AllSafe Security Solutions](https://www.allsafe.com.ar)*

  ![Node.js](https://img.shields.io/badge/Node.js-24_LTS-339933?style=flat-square&logo=node.js&logoColor=white)
  ![React](https://img.shields.io/badge/React-19-61DAFB?style=flat-square&logo=react&logoColor=black)
  ![MySQL](https://img.shields.io/badge/MySQL-8.4_LTS-4479A1?style=flat-square&logo=mysql&logoColor=white)
  ![License](https://img.shields.io/badge/License-AGPL--3.0-blue?style=flat-square)
  ![Version](https://img.shields.io/badge/Version-1.7.2-blue?style=flat-square)

  [![Website](https://img.shields.io/badge/Website-allsafe.com.ar%2Fen%2Fgjallarhorn--community-6ab4ff?style=for-the-badge&labelColor=1e324d)](https://allsafe.com.ar/en/gjallarhorn-community/)
</div>

---

Gjallarhorn Community is a free, open-source SOC platform for Blue Team operations - integrating threat investigation, malware analysis, email forensics, case management, and SOC tool integrations into a single interface.

> The name comes from the Gjallarhorn - Heimdall's horn in Norse mythology. When it sounds, it warns the gods' army of imminent danger.

---

## What is Gjallarhorn Community?

Gjallarhorn Community includes:

- **20+ Threat Intelligence sources** (VirusTotal, Shodan, AbuseIPDB, AlienVault OTX, GreyNoise, Criminal IP, Google Safe Browsing and more) to investigate IPs, domains, URLs and hashes
- **SOC integrations**: Wazuh, Velociraptor and OpenVAS/GVM
- **Static file analysis**: PE executables, PowerShell/Batch/VBS/JScript (WSH) scripts, Office documents, PDFs - with ransomware detection, Cobalt Strike beacon detection, and C2 framework identification
- **Dynamic sandbox**: submit a file or URL to your own sandbox (CAPEv2, Cuckoo, or cloud Triage) and see the behavior - processes, network and verdict. Restricted to `admin` (it detonates real malware)
- **Email forensics**: SPF/DKIM/DMARC analysis, phishing detection and BEC (Business Email Compromise)
- **Case management** with notes, linked analyses, and attachments
- **Detection rule generation**: KQL (Sentinel/Defender), SPL (Splunk), SIGMA, YARA
- **STIX 2.1 export** for sharing intelligence in a standard format
- **Asset inventory and availability monitoring**: point it at the devices you care about and it checks them itself by ping, port or web response - state per device, downtime and recovery history, latency, a live board and a metrics dashboard. Runs on-premise: the server has to sit inside the network it measures
- **AI assistant (Forseti)**: opens from any screen, knows where you are and does the SOC work - looks up and works cases with the permissions of whoever uses it; every change waits for approval and goes to the audit log, and it never does administration. **Local AI only** (Ollama or a compatible server on your network), so no data about your incidents leaves your infrastructure. Minimum `qwen2.5:7b`, recommended `qwen2.5:14b`
- **Auth**: JWT (12h), TOTP 2FA (RFC 6238), account lockout, role-based access (`admin` / `analyst` / `viewer`)

> Looking for **rule evaluation** (SIGMA/YARA testing), **Suricata (IDS) + Shuffle (SOAR)**, the **active correlation & response circuit** with **automatic responses** (email + IP block feed), **sandbox automation** (detonation verdicts feeding cases and responses), **TheHive/Nessus**, **executive reporting** (PDF, MITRE coverage, SLA), **paid AI providers** for the assistant with multi-key and per-organization config (Community runs the assistant on **local AI only**), or **multi-tenant SaaS with per-client licensing**, or **Zabbix/GLPI integration** with cross-source asset deduplication? Those are available in [Gjallarhorn Pro](https://www.allsafe.com.ar).
>
> **Phishing simulation** (email and WiFi) and **security awareness training** are now a dedicated product: **Kvasir**, AllSafe's Security Awareness Training platform ([allsafe.com.ar](https://www.allsafe.com.ar)).

---

## Screenshots

<div align="center">

**Main Dashboard**
<br/>
<img src="screenshots/dashboard.png" alt="Main Dashboard" width="900"/>

<br/><br/>

| **IOC Investigation** | **File Analysis** |
|:---:|:---:|
| <img src="screenshots/investigacion-ioc.png" alt="IOC Investigation" width="440"/> | <img src="screenshots/analisis-archivos.png" alt="File Analysis" width="440"/> |

<br/>

| **Email Forensics** | **Cases** |
|:---:|:---:|
| <img src="screenshots/forense-email.png" alt="Email Forensics" width="440"/> | <img src="screenshots/casos.png" alt="Cases" width="440"/> |

<br/>

**Integration Settings**
<br/>
<img src="screenshots/configuracion.png" alt="Settings" width="900"/>

</div>

---

## Key Features

### IOC Investigation
- Parallel queries to 20+ sources using `Promise.allSettled()`
- Automatic scoring 0-100 with CLEAN / SUSPICIOUS / MALICIOUS / UNKNOWN verdict
- DGA detection (Domain Generation Algorithm) with 7 heuristics: Shannon entropy, consonant/vowel ratio, rare bigrams, known DGA families (GameOverZeus, Qakbot, Suppobox)
- C2 detection in Shodan banners: Cobalt Strike, Metasploit, Empire, Sliver, Havoc, Mythic and more
- Domain age via WHOIS (domains <7 days receive maximum penalty)
- Automatic generation of KQL, SPL, SIGMA and YARA detection rules

### SOC Integration
| Platform | Functionality |
|---|---|
| Wazuh | Agents, alerts (via OpenSearch indexer at :9200) |
| Velociraptor | Clients, hunts (target by OS or label, draft or start, duration), start/stop, single-endpoint collection, artifact flows |
| OpenVAS / GVM | Scans and vulnerabilities (via GMP proxy at :9391) |

### File Analysis
- PE executables: entropy, sections, imports/exports, packer detection
- Scripts: PowerShell, Batch, JavaScript, VBScript - deobfuscation and IOC extraction
- Documents: Office (macros, OLE), PDF
- Ransomware detection: AES/ChaCha20 constants, ransom notes, VSS deletion
- Cobalt Strike Beacon detection: XOR decryption, config parsing, C2 extraction

### Email Forensics
- SPF, DKIM, DMARC, ARC analysis
- Received header chain and geolocation
- 10+ phishing detection checks: brand impersonation, lookalike domains, hyperlink mismatch
- BEC detection: urgency patterns, financial language, executive impersonation
- Automatic IOC extraction (IPs, domains, attachment hashes)

### Incident Management
- **Cases**: full lifecycle (open → investigating → resolved → closed), notes, observables, attachments
- **Timeline**: unified chronological log of all system events (IOCs, analyses, alerts, cases)

### Field scripts
- AllSafe-branded tools the team takes to the customer's machine and runs there: **Windows support** (diagnostics, maintenance, repair) and **Windows and Linux hardening** (27 and 37 controls - audit, simulate, apply and roll back, with a backup of every value before it changes)
- Gjallarhorn does not run them or connect to the machine: it ships each as a server-built ZIP with its SHA-256 for verification, and every download is recorded in the audit log

### AI assistant (Forseti)
- **Works inside the system** - opens from any screen (header icon), knows where the person is and does the work: looks up and works cases, investigates IOCs, reviews email/file analysis, the sandbox and monitoring
- **With the permissions of whoever uses it** - every tool is the system's own API called with the person's session: it can do what that profile can and nothing more, and never administration (users, roles, settings, credentials, audit), even when an administrator uses it
- **Nothing changes without approval** - every write stays proposed until the person approves it, and what was done goes to the audit log
- **Local AI only** - runs on Ollama or an OpenAI-compatible server on your own network; a provider that would send data off your machine is refused. For data-privacy reasons no information about your incidents leaves your infrastructure. Set it in `.env` (`ASISTENTE_PROVEEDOR=ollama`). Recommended models: minimum `qwen2.5:7b` (~5 GB, 8 GB GPU), recommended `qwen2.5:14b` (~9 GB) for better multi-step reasoning
- Paid providers (Anthropic, OpenAI, DeepSeek, Grok, Gemini), loading several keys at once and per-organization configuration are **Pro** only

### Security & Auth

Security is a first-class feature here - the same hardening baseline as the commercial AllSafe suite:

- **JWT** - 12h expiry with `token_version` revocation: changing a password or disabling a user invalidates existing tokens immediately
- **TOTP 2FA** - RFC 6238, setup via QR code
- **Account lockout** - 5 failed attempts → 15-minute lockout, **persisted in the database** (survives restarts)
- **bcrypt** password hashing (per-user salt)
- **Security headers** (Helmet) + **HTTP rate limiting** (300 req/15 min; auth endpoints throttled separately)
- **Role-based access control** - `admin` / `analyst` / `viewer`
- **Audit log** - security-relevant actions recorded with user, IP and timestamp
- **100% parameterized SQL** - no string-built queries, no injection vectors (OWASP Top 10 2021)
- **Fail-fast startup** - the backend refuses to boot with a missing, example or shorter than 32 characters `JWT_SECRET`
- **CORS** locked to the configured origin (no wildcard)

---

## Community vs Pro

The rule is the same across AllSafe: **cataloguing quality is identical in both editions - what Pro adds is depth, integration and automation.** A tool that classifies wrong is defective in any edition, so corrections are never paywalled; what you pay for is analysis depth, integration with your infrastructure, and automation.

Some capabilities are shared at the base and **deepened** in Pro. The clearest example is the **dynamic sandbox**: both editions let you submit a sample to your own engine and read the behavior and verdict - just like the Wazuh/Velociraptor/OpenVAS integrations, it talks to infrastructure you run. Pro adds the **automation** on top: those verdicts feeding cases and the automatic response circuit, IOCs extracted from the detonation, and batch submission. Community shows you the capability; Pro wires it into your workflow.

| Feature | Community | Pro |
|---|:---:|:---:|
| IOC Investigation (20+ sources) | ✅ | ✅ |
| Static file analysis | ✅ | ✅ |
| Email forensics | ✅ | ✅ |
| Cases & timeline | ✅ | ✅ |
| Field scripts (Windows support · Windows/Linux hardening) | ✅ | ✅ |
| Detection rule **generation** (KQL / SPL / SIGMA / YARA) | ✅ | ✅ |
| STIX 2.1 export | ✅ | ✅ |
| **Asset inventory & availability monitoring** (own ICMP/TCP/HTTP checks, states, history) | ✅ | ✅ |
| **Asset lifecycle & expiration tracking** - owner, classification, warranty / support / EOL / license / contract dates, traffic-light view, 12-month renewal forecast, handover & return, CSV import/export, field-level history | ✅ | ✅ |
| **Expiration email alerts** (90/60/30/7/0 days to the owner) · automatic TLS certificate expiry · sync with Skuld GRC | ❌ | ✅ |
| **Zabbix & GLPI integration** - assets and problems from the client's own tools | ❌ | ✅ |
| **Cross-source deduplication & disagreement report** (one device, several sources) | ❌ | ✅ |
| **Availability email alerts** · asset wall display | ❌ | ✅ |
| Wazuh integration | ✅ | ✅ |
| Velociraptor integration | ✅ | ✅ |
| OpenVAS / GVM integration | ✅ | ✅ |
| TOTP 2FA + account lockout · roles · audit log | ✅ | ✅ |
| **Dynamic sandbox** - submit & view behavior (your own CAPEv2 / Cuckoo / Triage) | ✅ | ✅ |
| Sandbox **automation** - detonation verdicts feeding cases & responses, IOCs from detonation, batch | ❌ | ✅ |
| Detection rule **evaluation & testing** (SIGMA / YARA) | ❌ | ✅ |
| **Suricata** (IDS) + **Shuffle** (SOAR) integrations | ❌ | ✅ |
| TheHive · Nessus integrations | ❌ | ✅ |
| **Active correlation & response circuit** (sensor → response) | ❌ | ✅ |
| **Automatic native responses** (email alert + IP block feed) | ❌ | ✅ |
| **Executive reporting** (PDF, MITRE coverage, scheduler) | ❌ | ✅ |
| **SOC metrics** (case SLA, per-analyst metrics) | ❌ | ✅ |
| **Scheduled IOC re-check** · timeline noise tuning | ❌ | ✅ |
| **AI assistant (Forseti)** - does the SOC work with your permissions, every change waits for approval, audited | ✅ *(local AI only)* | ✅ |
| AI assistant: **paid providers** (Anthropic, OpenAI, DeepSeek, Grok, Gemini), multi-key & **per-organization** config | ❌ | ✅ |
| **Multi-tenant / SaaS** (isolated per-client instances, Clientes SaaS admin) | ❌ | ✅ |
| **Licensing** (serial, plan, expiry; expired/suspended = read-only) | ❌ | ✅ |
| **Per-client integrations config & threat-intel API keys** | ❌ | ✅ |
| **WAF management** - manage ModSecurity/nginx from the SOC (status, metrics, mode, CRS rules, multi-WAF per client, wall display) | ❌ | ✅ |

> **Upgrade path**: Community is a single-organization self-host. Pro's schema is a superset of Community's (it adds multi-tenant, licensing and per-client integration config). Upgrading Community → Pro = replace files + `npm install` + `pm2 restart`; Pro's first boot migrates your existing data into your AllSafe instance automatically. No manual migration.

---

## Technology Stack

| Layer | Technology |
|---|---|
| Backend | Node.js 24 LTS + Express |
| Frontend | React 19 + Vite |
| Database | MySQL 8.4 LTS (8.0+) or MariaDB 10.11+ |
| Auth | JWT (12h) + TOTP 2FA |
| Web server | Nginx |
| Process manager | PM2 |

---

## Requirements

| Component | Version |
|---|---|
| Node.js | **24 LTS, 24.22.1 or later**. That release carries the October 2026 security fixes. Node.js 20 reached end of life and no longer gets patches, so it is not supported |
| MySQL | 8.4 LTS recommended (8.0 or later works). MariaDB 10.11+ is also supported |
| Docker (option B) | Docker Engine 24+ with Compose v2. The images are `node:24-alpine` and `mysql:8.4` |
| Operating system (option A) | Ubuntu 22.04 / 24.04 or Debian 12, with security updates applied |

Every release is checked with `npm audit` on backend and frontend, and ships with **0 known vulnerabilities** in its dependencies. Keep Node.js on the latest 24.x patch and rebuild the Docker image (`docker compose build --pull`) when a new one comes out.

## Installation

### Option A - Install script (recommended for Linux servers)

```bash
git clone https://github.com/allsafe-ar/Gjallarhorn-community.git
cd Gjallarhorn-community
chmod +x install.sh && sudo ./install.sh
```

Tested on Ubuntu 22.04 / 24.04 and Debian 12. Installs Node.js, MySQL, nginx and PM2 automatically.

### Option B - Docker

```bash
git clone https://github.com/allsafe-ar/Gjallarhorn-community.git
cd Gjallarhorn-community
cp .env.example .env
# Edit .env: set DB_PASSWORD, DB_ROOT_PASSWORD and JWT_SECRET (openssl rand -hex 32)
docker compose up -d
```

### Option C - Manual

```bash
# Backend
cd backend
npm install
cp .env.example .env
# Edit .env: DB credentials + strong JWT_SECRET (min 32 chars)
npm start   # port 3003

# Frontend
cd frontend
npm install
npm run build   # Production build → dist/
```

Initial credentials (first run): user `admin`. There is no default password: it is taken from `ADMIN_PASSWORD_INICIAL` if set, otherwise a random one is generated and printed **once** in the backend log (`pm2 logs gjallarhorn` or `docker compose logs app`). The first login requires changing it. Existing accounts are never modified.

---

## Documentation

### API Keys Configuration (Threat Intelligence)
| Service | Documentation |
|---|---|
| VirusTotal | [docs/api-keys/virustotal.md](docs/api-keys/virustotal.md) |
| AbuseIPDB | [docs/api-keys/abuseipdb.md](docs/api-keys/abuseipdb.md) |
| Shodan | [docs/api-keys/shodan.md](docs/api-keys/shodan.md) |
| AlienVault OTX | [docs/api-keys/alienvault-otx.md](docs/api-keys/alienvault-otx.md) |
| GreyNoise | [docs/api-keys/greynoise.md](docs/api-keys/greynoise.md) |
| URLScan.io | [docs/api-keys/urlscan.md](docs/api-keys/urlscan.md) |
| Google Safe Browsing | [docs/api-keys/google-safe-browsing.md](docs/api-keys/google-safe-browsing.md) |
| Criminal IP | [docs/api-keys/criminalip.md](docs/api-keys/criminalip.md) |
| IPQualityScore | [docs/api-keys/ipqualityscore.md](docs/api-keys/ipqualityscore.md) |
| Abuse.ch (ThreatFox / MalwareBazaar / URLhaus) | [docs/api-keys/abusech.md](docs/api-keys/abusech.md) |

### SOC Integration Configuration
| Platform | Documentation |
|---|---|
| Wazuh | [docs/integrations/wazuh.md](docs/integrations/wazuh.md) |
| Velociraptor | [docs/integrations/velociraptor.md](docs/integrations/velociraptor.md) |
| OpenVAS / GVM | [docs/integrations/openvas.md](docs/integrations/openvas.md) |

---

## Acknowledgements

Gjallarhorn would not be possible without the work of the following organizations and open-source projects:

- [MITRE ATT&CK](https://attack.mitre.org/) - adversarial tactics and techniques framework
- [Wazuh](https://wazuh.com/) - open-source SIEM and threat detection platform
- [Velociraptor](https://docs.velociraptor.app/) - DFIR platform for remote artifact collection
- [Greenbone / OpenVAS](https://www.greenbone.net/) - open-source vulnerability scanner
- [VirusTotal](https://www.virustotal.com/) - file and threat indicator analysis
- [Abuse.ch](https://abuse.ch/) - free intelligence feeds: ThreatFox, MalwareBazaar and URLhaus
- [AbuseIPDB](https://www.abuseipdb.com/) - collaborative database of malicious IPs
- [Shodan](https://www.shodan.io/) - search engine for internet-exposed devices
- [AlienVault OTX](https://otx.alienvault.com/) - collaborative threat intelligence platform
- [GreyNoise](https://www.greynoise.io/) - internet noise classification vs. real threats

---

## Legal Notice

Gjallarhorn is designed exclusively for use in authorized environments: security research, Blue Team operations, and forensic analysis on own infrastructure or with explicit permission from the owner.

Analyzing indicators, files, or systems without authorization may constitute a legal violation in many jurisdictions. The authors assume no responsibility for misuse of this tool.

---

## Author

Created by **Eduardo Emiliano Alaniz** ([@h4wkby73](https://github.com/h4wkby73))
[AllSafe Security Solutions](https://www.allsafe.com.ar)

---

## Trademark Notice

The names "AllSafe", "AllSafe Security Solutions", "Gjallarhorn" and all associated logos are trademarks of AllSafe Security Solutions. The AGPL-3.0 license covering this software does not grant any rights to use these names or logos. You may not use them to identify, endorse or promote products derived from this software without prior written permission from AllSafe Security Solutions.

---

## License

GNU Affero General Public License v3.0 - see [LICENSE](LICENSE) file.

If you modify and deploy Gjallarhorn Community as a service, you must publish your modifications under the same license.

---

## Security

Found a vulnerability? Please report it privately - see [SECURITY.md](SECURITY.md).

---

<div align="center">
  <sub>Powered by <a href="https://www.allsafe.com.ar">AllSafe Security Solutions</a></sub>
</div>
