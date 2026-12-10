[![English](https://img.shields.io/badge/lang-en-blue)](README.md)

<div align="center">
  <img src="logo.png" alt="Gjallarhorn Logo" width="500"/>

  # Gjallarhorn Community - Blue Team Platform

  **Plataforma SOC open-source para operaciones Blue Team**

  *Powered by [AllSafe Security Solutions](https://www.allsafe.com.ar)*

  ![Node.js](https://img.shields.io/badge/Node.js-24_LTS-339933?style=flat-square&logo=node.js&logoColor=white)
  ![React](https://img.shields.io/badge/React-19-61DAFB?style=flat-square&logo=react&logoColor=black)
  ![MySQL](https://img.shields.io/badge/MySQL-8.4_LTS-4479A1?style=flat-square&logo=mysql&logoColor=white)
  ![License](https://img.shields.io/badge/License-AGPL--3.0-blue?style=flat-square)
  ![Version](https://img.shields.io/badge/Version-1.7.2-blue?style=flat-square)

  [![Sitio web](https://img.shields.io/badge/Sitio_web-allsafe.com.ar%2Fgjallarhorn--community-6ab4ff?style=for-the-badge&labelColor=1e324d)](https://allsafe.com.ar/gjallarhorn-community/)
</div>

---

Gjallarhorn Community es una plataforma SOC gratuita y open-source para operaciones Blue Team - integra investigación de amenazas, análisis de malware, forense de email, gestión de casos e integraciones con herramientas SOC en una única interfaz.

> El nombre proviene del Gjallarhorn - el cuerno de Heimdall en la mitología nórdica. Cuando suena, advierte al ejército de los dioses del peligro inminente.

---

## Qué es Gjallarhorn Community?

Gjallarhorn Community incluye:

- **20+ fuentes de Threat Intelligence** (VirusTotal, Shodan, AbuseIPDB, AlienVault OTX, GreyNoise, Criminal IP, Google Safe Browsing y más) para investigar IPs, dominios, URLs y hashes
- **Integraciones SOC**: Wazuh, Velociraptor y OpenVAS/GVM
- **Análisis estático de archivos**: ejecutables PE, scripts PowerShell/Batch/VBS/JScript (WSH), documentos Office, PDFs - con detección de ransomware, Cobalt Strike beacon y frameworks C2
- **Sandbox dinámico**: enviá un archivo o URL a tu propio sandbox (CAPEv2, Cuckoo o Triage de nube) y mirá el comportamiento - procesos, red y veredicto. Restringido a `admin` (detona malware real)
- **Forense de email**: análisis SPF/DKIM/DMARC, detección de phishing y BEC (Business Email Compromise)
- **Gestión de casos** con notas, análisis vinculados y adjuntos
- **Generación de reglas de detección**: KQL (Sentinel/Defender), SPL (Splunk), SIGMA, YARA
- **Exportación STIX 2.1** para compartir inteligencia en formato estándar
- **Inventario de activos y monitoreo de disponibilidad**: se le indican los equipos que importan y los mide por su cuenta, por ping, por puerto o por respuesta web. Estado por equipo, historial de caídas y recuperaciones, latencia, panel en vivo y tablero de métricas. Anda on-premise: el servidor tiene que estar dentro de la red que mide
- **Asistente de IA (Forseti)**: se abre desde cualquier pantalla, sabe en qué estás y hace el trabajo del SOC - consulta y trabaja los casos con los permisos de quien lo usa; cada cambio espera aprobación y queda en la auditoría, y nunca administra. **Solo IA local** (Ollama o un servidor compatible en tu red), así ninguna información de tus incidentes sale de tu infraestructura. Mínimo `qwen2.5:7b`, recomendado `qwen2.5:14b`
- **Auth**: JWT (12h), TOTP 2FA (RFC 6238), lockout de cuenta, control de acceso por rol (`admin` / `analyst` / `viewer`)

> Buscás la **evaluación de reglas** (prueba de SIGMA/YARA), **Suricata (IDS) + Shuffle (SOAR)**, el **circuito activo de correlación y respuesta** con **respuestas automáticas** (mail + feed de bloqueo de IPs), la **automatización del sandbox** (los veredictos de detonación alimentando casos y respuestas), **TheHive/Nessus**, el **reporting ejecutivo** (PDF, cobertura MITRE, SLA), los **proveedores de IA pagos** para el asistente con multi-clave y configuración por organización (Community corre el asistente con **solo IA local**), o el **SaaS multi-tenant con licencias por cliente**, o la **integración con Zabbix y GLPI** con unificación de activos entre fuentes? Están disponibles en [Gjallarhorn Pro](https://www.allsafe.com.ar).
>
> La **simulación de phishing** (email y WiFi) y la **capacitación / concientización** ahora son un producto dedicado: **Kvasir**, la plataforma de Security Awareness Training de AllSafe ([allsafe.com.ar](https://www.allsafe.com.ar)).

---

## Screenshots

<div align="center">

**Dashboard Principal**
<br/>
<img src="screenshots/dashboard.png" alt="Dashboard Principal" width="900"/>

<br/><br/>

| **Investigación IOC** | **Análisis de Archivos** |
|:---:|:---:|
| <img src="screenshots/investigacion-ioc.png" alt="Investigación IOC" width="440"/> | <img src="screenshots/analisis-archivos.png" alt="Análisis de Archivos" width="440"/> |

<br/>

| **Forense de Email** | **Casos** |
|:---:|:---:|
| <img src="screenshots/forense-email.png" alt="Forense de Email" width="440"/> | <img src="screenshots/casos.png" alt="Casos" width="440"/> |

<br/>

**Configuración de Integraciones**
<br/>
<img src="screenshots/configuracion.png" alt="Configuración" width="900"/>

</div>

---

## Características principales

### Investigación IOC
- Consultas paralelas a 20+ fuentes usando `Promise.allSettled()`
- Scoring automático 0-100 con veredicto CLEAN / SUSPICIOUS / MALICIOUS / UNKNOWN
- Detección DGA (Domain Generation Algorithm) con 7 heurísticas: entropía Shannon, ratio consonante/vocal, bigramas raros, familias DGA conocidas (GameOverZeus, Qakbot, Suppobox)
- Detección C2 en banners Shodan: Cobalt Strike, Metasploit, Empire, Sliver, Havoc, Mythic y más
- Edad de dominio via WHOIS (dominios <7 días reciben penalización máxima)
- Generación automática de reglas KQL, SPL, SIGMA y YARA

### Integración SOC
| Plataforma | Funcionalidad |
|---|---|
| Wazuh | Agentes, alertas (via indexer OpenSearch en :9200) |
| Velociraptor | Clientes, hunts (por sistema operativo o etiqueta, en borrador o iniciado, con duración), iniciar y detener, recolección en un equipo, flujos de artifacts |
| OpenVAS / GVM | Scans y vulnerabilidades (via proxy GMP en :9391) |

### Análisis de Archivos
- Ejecutables PE: entropía, secciones, imports/exports, detección de packers
- Scripts: PowerShell, Batch, JavaScript, VBScript - deobfuscación y extracción de IOCs
- Documentos: Office (macros, OLE), PDF
- Detección de ransomware: constantes AES/ChaCha20, ransom notes, eliminación de VSS
- Detección de Cobalt Strike Beacon: descifrado XOR, parsing de config, extracción de C2

### Forense de Email
- Análisis SPF, DKIM, DMARC, ARC
- Cadena de headers Received y geolocalización
- 10+ checks de detección de phishing: brand impersonation, lookalike domains, hyperlink mismatch
- Detección BEC: patrones de urgencia, lenguaje financiero, suplantación de ejecutivos
- Extracción automática de IOCs (IPs, dominios, hashes de adjuntos)

### Gestión de Incidentes
- **Casos**: ciclo de vida completo (abierto → investigando → resuelto → cerrado), notas, observables, adjuntos
- **Timeline**: registro cronológico unificado de todos los eventos del sistema (IOCs, análisis, alertas, casos)

### Scripts de campo
- Herramientas con la marca de AllSafe que el equipo lleva al equipo del cliente y corre ahí: **soporte de Windows** (diagnóstico, mantenimiento y reparación) y **hardening de Windows y Linux** (27 y 37 controles - auditar, simular, aplicar y restaurar, con respaldo de cada valor antes de cambiarlo)
- Gjallarhorn no los ejecuta ni se conecta al equipo: entrega cada uno en un ZIP armado en el servidor con su SHA-256 para verificarlo, y cada descarga queda en la auditoría

### Asistente de IA (Forseti)
- **Trabaja dentro del sistema** - se abre desde cualquier pantalla (ícono del encabezado), sabe en qué pantalla está la persona y hace el trabajo: consulta y trabaja casos, investiga IOCs, revisa análisis de correo y archivos, el sandbox y el monitoreo
- **Con los permisos de quien lo usa** - cada herramienta es la propia API del sistema llamada con la sesión de la persona: puede lo que ese perfil puede y nada más, y nunca administra (usuarios, roles, configuración, credenciales, auditoría), aunque quien lo use sea administrador
- **Nada cambia sin aprobación** - cada escritura queda propuesta hasta que la persona la aprueba, y lo que se hizo va a la auditoría
- **Solo IA local** - corre con Ollama o un servidor compatible con OpenAI en tu propia red; un proveedor que mandaría los datos afuera queda rechazado. Por privacidad, ninguna información de tus incidentes sale de tu infraestructura. Se configura en el `.env` (`ASISTENTE_PROVEEDOR=ollama`). Modelos recomendados: mínimo `qwen2.5:7b` (~5 GB, GPU de 8 GB), recomendado `qwen2.5:14b` (~9 GB) para mejor razonamiento multi-paso
- Los proveedores pagos (Anthropic, OpenAI, DeepSeek, Grok, Gemini), cargar varias claves a la vez y la configuración por organización son solo de **Pro**

### Seguridad & Auth

La seguridad es una característica de primer nivel - la misma base de hardening que la suite comercial de AllSafe:

- **JWT** - expiración 12h con revocación por `token_version`: cambiar la contraseña o deshabilitar un usuario invalida los tokens existentes de inmediato
- **TOTP 2FA** - RFC 6238, setup via código QR
- **Lockout de cuenta** - 5 intentos fallidos → bloqueo de 15 minutos, **persistido en la base de datos** (sobrevive reinicios)
- **bcrypt** para el hashing de contraseñas (salt por usuario)
- **Headers de seguridad** (Helmet) + **rate limiting HTTP** (300 req/15 min; endpoints de auth con límite aparte)
- **Control de acceso por rol** - `admin` / `analyst` / `viewer`
- **Audit log** - acciones relevantes de seguridad registradas con usuario, IP y timestamp
- **SQL 100% parametrizado** - sin queries armadas por concatenación, sin vectores de inyección (OWASP Top 10 2021)
- **Arranque fail-fast** - el backend no inicia con un `JWT_SECRET` ausente, de ejemplo o de menos de 32 caracteres
- **CORS** restringido al origen configurado (sin comodín)

---

## Community vs Pro

El criterio es el mismo en todo AllSafe: **la calidad de la catalogación es idéntica en las dos ediciones - lo que Pro agrega es profundidad, integración y automatización.** Una herramienta que clasifica mal está defectuosa en cualquier edición, así que las correcciones nunca se cobran; lo que se paga es la profundidad del análisis, la integración con tu infraestructura y la automatización.

Algunas capacidades están en la base y se **profundizan** en Pro. El ejemplo más claro es el **sandbox dinámico**: las dos ediciones te dejan enviar una muestra a tu propio motor y leer el comportamiento y el veredicto - igual que las integraciones Wazuh/Velociraptor/OpenVAS, le habla a infraestructura que vos levantás. Pro suma la **automatización** encima: esos veredictos alimentando casos y el circuito de respuesta automática, los IOCs extraídos de la detonación, y el envío en lote. Community te muestra la capacidad; Pro la conecta a tu flujo de trabajo.

| Funcionalidad | Community | Pro |
|---|:---:|:---:|
| Investigación IOC (20+ fuentes) | ✅ | ✅ |
| Análisis estático de archivos | ✅ | ✅ |
| Forense de email | ✅ | ✅ |
| Casos y timeline | ✅ | ✅ |
| Scripts de campo (soporte Windows · hardening Windows/Linux) | ✅ | ✅ |
| **Generación** de reglas (KQL / SPL / SIGMA / YARA) | ✅ | ✅ |
| Exportación STIX 2.1 | ✅ | ✅ |
| **Inventario de activos y monitoreo de disponibilidad** (chequeos propios ICMP/TCP/HTTP, estados, historial) | ✅ | ✅ |
| **Ciclo de vida y vencimientos de activos**: propietario, clasificación, fechas de garantía, soporte, fin de vida, licencia y contrato, semáforo, proyección de renovaciones a 12 meses, entregas y devoluciones, importación y exportación CSV, historial por campo | ✅ | ✅ |
| **Avisos de vencimiento por correo** (90/60/30/7/0 días al propietario) · lectura automática del certificado TLS · sincronización con Skuld GRC | ❌ | ✅ |
| **Integración con Zabbix y GLPI** - activos y problemas desde las herramientas del cliente | ❌ | ✅ |
| **Unificación entre fuentes y reporte de discrepancias** (un equipo, varias fuentes) | ❌ | ✅ |
| **Avisos de caída por correo** · mural de activos | ❌ | ✅ |
| Integración Wazuh | ✅ | ✅ |
| Integración Velociraptor | ✅ | ✅ |
| Integración OpenVAS / GVM | ✅ | ✅ |
| TOTP 2FA + lockout · roles · audit log | ✅ | ✅ |
| **Sandbox dinámico** - enviar y ver el comportamiento (tu propio CAPEv2 / Cuckoo / Triage) | ✅ | ✅ |
| **Automatización** del sandbox - veredictos alimentando casos y respuestas, IOCs de detonación, lote | ❌ | ✅ |
| **Evaluación y prueba** de reglas (SIGMA / YARA) | ❌ | ✅ |
| Integraciones **Suricata** (IDS) + **Shuffle** (SOAR) | ❌ | ✅ |
| Integraciones TheHive · Nessus | ❌ | ✅ |
| **Circuito activo de correlación y respuesta** (de visor a respuesta) | ❌ | ✅ |
| **Respuestas nativas automáticas** (aviso por mail + feed de bloqueo de IPs) | ❌ | ✅ |
| **Reporting ejecutivo** (PDF, cobertura MITRE, scheduler) | ❌ | ✅ |
| **Métricas del SOC** (SLA de casos, métricas por analista) | ❌ | ✅ |
| **Re-chequeo programado de IOCs** · tuning de ruido del timeline | ❌ | ✅ |
| **Asistente de IA (Forseti)** - hace el trabajo del SOC con tus permisos, cada cambio espera aprobación, auditado | ✅ *(solo IA local)* | ✅ |
| Asistente de IA: **proveedores pagos** (Anthropic, OpenAI, DeepSeek, Grok, Gemini), multi-clave y config **por organización** | ❌ | ✅ |
| **Multi-tenant / SaaS** (instancias aisladas por cliente, admin Clientes SaaS) | ❌ | ✅ |
| **Licencias** (serial, plan, vencimiento; vencida/suspendida = solo lectura) | ❌ | ✅ |
| **Config de integraciones y API keys de threat intel por cliente** | ❌ | ✅ |
| **Gestión de WAF** - administrar ModSecurity/nginx desde el SOC (estado, métricas, modo, reglas del CRS, multi-WAF por cliente, mural) | ❌ | ✅ |

> **Upgrade path**: Community es self-host de una sola organización. El esquema de Pro es superconjunto del de Community (agrega multi-tenant, licencias y config de integraciones por cliente). Actualizar Community → Pro = reemplazar archivos + `npm install` + `pm2 restart`; en el primer arranque, Pro migra tus datos a tu instancia AllSafe solo. Sin migración manual.

---

## Stack tecnológico

| Capa | Tecnología |
|---|---|
| Backend | Node.js 24 LTS + Express |
| Frontend | React 19 + Vite |
| Base de datos | MySQL 8.4 LTS (8.0+) o MariaDB 10.11+ |
| Auth | JWT (12h) + TOTP 2FA |
| Servidor web | Nginx |
| Process manager | PM2 |

---

## Requisitos

| Componente | Versión |
|---|---|
| Node.js | **24 LTS, 24.22.1 o posterior**. Esa versión trae los parches de seguridad de octubre de 2026. Node.js 20 está fuera de soporte y ya no recibe parches, por eso no se admite |
| MySQL | 8.4 LTS recomendada (funciona desde 8.0). También MariaDB 10.11 o posterior |
| Docker (opción B) | Docker Engine 24 o posterior con Compose v2. Las imágenes son `node:24-alpine` y `mysql:8.4` |
| Sistema operativo (opción A) | Ubuntu 22.04 / 24.04 o Debian 12, con las actualizaciones de seguridad al día |

Cada versión se revisa con `npm audit` en backend y frontend y sale con **0 vulnerabilidades conocidas** en sus dependencias. Mantené Node.js en el último parche de la 24 y reconstruí la imagen de Docker (`docker compose build --pull`) cuando salga uno nuevo.

## Instalación

### Opción A - Script de instalación (recomendado para servidores Linux)

```bash
git clone https://github.com/allsafe-ar/Gjallarhorn-community.git
cd Gjallarhorn-community
chmod +x install.sh && sudo ./install.sh
```

Probado en Ubuntu 22.04 / 24.04 y Debian 12. Instala Node.js, MySQL, nginx y PM2 automáticamente.

### Opción B - Docker

```bash
git clone https://github.com/allsafe-ar/Gjallarhorn-community.git
cd Gjallarhorn-community
cp .env.example .env
# Editar .env: definir DB_PASSWORD, DB_ROOT_PASSWORD y JWT_SECRET (openssl rand -hex 32)
docker compose up -d
```

### Opción C - Manual

```bash
# Backend
cd backend
npm install
cp .env.example .env
# Editar .env: credenciales de DB + JWT_SECRET fuerte (mínimo 32 caracteres)
npm start   # puerto 3003

# Frontend
cd frontend
npm install
npm run build   # Build de producción → dist/
```

Credenciales iniciales (primer arranque): usuario `admin`. No hay contraseña por defecto: se toma de `ADMIN_PASSWORD_INICIAL` si está definida, y si no se genera una aleatoria que aparece **una sola vez** en el log del backend (`pm2 logs gjallarhorn` o `docker compose logs app`). El primer ingreso obliga a cambiarla. Las cuentas que ya existen no se modifican.

---

## Documentación

### Configuración de API Keys (Threat Intelligence)
| Servicio | Documentación |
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

### Configuración de Integraciones SOC
| Plataforma | Documentación |
|---|---|
| Wazuh | [docs/integrations/wazuh.md](docs/integrations/wazuh.md) |
| Velociraptor | [docs/integrations/velociraptor.md](docs/integrations/velociraptor.md) |
| OpenVAS / GVM | [docs/integrations/openvas.md](docs/integrations/openvas.md) |

---

## Agradecimientos

Gjallarhorn no sería posible sin el trabajo de las siguientes organizaciones y proyectos open-source:

- [MITRE ATT&CK](https://attack.mitre.org/) - framework de tácticas y técnicas adversariales
- [Wazuh](https://wazuh.com/) - plataforma SIEM open-source de detección de amenazas
- [Velociraptor](https://docs.velociraptor.app/) - plataforma DFIR para recolección remota de artifacts
- [Greenbone / OpenVAS](https://www.greenbone.net/) - scanner de vulnerabilidades open-source
- [VirusTotal](https://www.virustotal.com/) - análisis de archivos e indicadores de amenazas
- [Abuse.ch](https://abuse.ch/) - feeds de inteligencia gratuitos: ThreatFox, MalwareBazaar y URLhaus
- [AbuseIPDB](https://www.abuseipdb.com/) - base de datos colaborativa de IPs maliciosas
- [Shodan](https://www.shodan.io/) - motor de búsqueda de dispositivos expuestos a internet
- [AlienVault OTX](https://otx.alienvault.com/) - plataforma colaborativa de threat intelligence
- [GreyNoise](https://www.greynoise.io/) - clasificación de ruido de internet vs. amenazas reales

---

## Aviso Legal

Gjallarhorn está diseñado exclusivamente para su uso en entornos autorizados: investigación de seguridad, operaciones Blue Team y análisis forense sobre infraestructura propia o con permiso explícito del propietario.

Analizar indicadores, archivos o sistemas sin autorización puede constituir una violación legal en muchas jurisdicciones. Los autores no asumen responsabilidad alguna por el uso indebido de esta herramienta.

---

## Autor

Creado por **Eduardo Emiliano Alaniz** ([@h4wkby73](https://github.com/h4wkby73))
[AllSafe Security Solutions](https://www.allsafe.com.ar)

---

## Aviso de Marca Registrada

Los nombres "AllSafe", "AllSafe Security Solutions", "Gjallarhorn" y todos los logos asociados son marcas comerciales de AllSafe Security Solutions. La licencia AGPL-3.0 que cubre este software no otorga ningun derecho sobre estas marcas o logos. No podés usarlos para identificar, respaldar ni promover productos derivados de este software sin autorización previa y por escrito de AllSafe Security Solutions.

---

## Licencia

GNU Affero General Public License v3.0 - ver archivo [LICENSE](LICENSE).

Si modificás y desplegás Gjallarhorn Community como servicio, debés publicar tus modificaciones bajo la misma licencia.

---

## Seguridad

Encontraste una vulnerabilidad? Por favor reportala de forma privada - ver [SECURITY.md](SECURITY.md).

---

<div align="center">
  <sub>Powered by <a href="https://www.allsafe.com.ar">AllSafe Security Solutions</a></sub>
</div>
