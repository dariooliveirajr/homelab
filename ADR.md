# Architecture decisions

## Scenario

Build a Windows Server lab that covers the everyday work of a Windows sysadmin: Active Directory, DNS, DHCP, Group Policy, file services, backup and restore, monitoring and patching. It is documented well enough to open and demo end to end.

Constraints:

- **No money.** Only free software and hardware that's already here.
- **Keep Windows 10 on the laptop.** The lab runs in VMs; nothing gets overwritten.
- **Windows Server only.** No Linux servers.
- **No Ethernet cable.** The laptop is on Wi-Fi only.
- **Small machine.** 2 cores / 4 threads, 16 GB RAM, 256 GB SSD with about 41 GB free today.

---

## ADR-001: Hypervisor

**Problem:** The VMs need a hypervisor on the existing Windows 10 Pro install.

**Question:** Hyper-V or VirtualBox (VirtualBox 6.1 is already installed)? Or replace Windows with Proxmox or Windows Server on bare metal?

**Options:**

- Replacing the OS is ruled out by the constraints.
- VirtualBox: already installed. But WSL2 and Docker Desktop keep the Windows hypervisor running, so VirtualBox runs on top of it in a slower compatibility mode, and it's less common in Windows shops.
- Hyper-V: included in Windows 10 Pro, coexists with WSL2 and Docker, and is the same hypervisor that runs in Windows Server. That makes it the hypervisor most Windows shops run.

**Decision:** Hyper-V on the Windows 10 Pro host, managed with PowerShell (`Hyper-V` module) and Hyper-V Manager.

---

## ADR-002: Windows Server version

**Problem:** Choose a Windows Server version for the lab servers.

**Question:** Many companies still run 2016. Is it better to learn on what companies have, or on something newer?

**Facts** (Microsoft lifecycle, checked 30 Nov 2026):

| Version | Mainstream end | Extended end |
| --- | --- | --- |
| [2016](https://learn.microsoft.com/en-us/lifecycle/products/windows-server-2016) | 12 Jan 2022 | 13 Jan 2027 |
| [2019](https://learn.microsoft.com/en-us/lifecycle/products/windows-server-2019) | 10 Jan 2024 | 10 Jan 2029 |
| [2022](https://learn.microsoft.com/en-us/lifecycle/products/windows-server-2022) | 14 Oct 2026 | 15 Oct 2031 |

**Architecture:** AD DS, DNS, DHCP, GPO, SMB and NTFS work almost the same in 2016, 2019 and 2022, so the skills carry over. Server Core 2022 runs fine in 2 GB RAM, so the old laptop is no reason to pick an older version. 2016 runs out of extended support six weeks from now, which means companies still on it are planning migrations.

**Decision:** Windows Server 2022 for every server, from the [evaluation ISO](https://www.microsoft.com/en-us/evalcenter/download-windows-server-2022) (180 days; activate online within the first 10 days). 2016 is going out of support; the same skills apply there.

---

## ADR-003: Lab network over Wi-Fi

**Problem:** The lab needs its own network with its own DHCP, internet access for updates, and no cable.

**Options:**

- Hyper-V external switch on Wi-Fi: bridging over Wi-Fi is unreliable, and lab DHCP would leak into the home network.
- OPNsense firewall VM: it's a BSD appliance that adds RAM and disk use, and it was dropped together with the Linux VMs.
- Hyper-V internal switch + WinNAT on the host: works over Wi-Fi and keeps the lab isolated. Setup is three PowerShell commands.

**Decision:** Internal switch `LAB`, host adapter `vEthernet (LAB)` = 10.10.10.1/24, `New-NetNat` for 10.10.10.0/24. DC01 serves DHCP on that network only.

**Update:** the NAT part is replaced by routing in ADR-008, so the home LAN can reach the lab. WinNAT stays available as a fallback away from home (`New-LabNetwork.ps1 -Mode Nat`).

**Trade-off:** WinNAT allows only one NAT network per host, and WSL2, Docker or NordVPN can get in the way. Check `Get-NetNat` before creating it. Devices on the home network can't reach the lab directly; the Mac uses RDP to the host.

---

## ADR-004: Disk use: Server Core and differencing disks

**Problem:** About 41 GB is free on the SSD.

**Decision:**

- DC01 and FS01 run **Server Core** (no desktop), managed remotely with RSAT, PowerShell and Windows Admin Center.
- One sysprepped **base VHDX** of Server 2022 Core is shared read-only, and each server gets a **differencing disk** on top of it.
- VMs live in `C:\Hyper-V\`.
- DC01 and FS01 fit in today's free space. CL01 waits until Downloads (about 24 GB) has moved to cloud storage.

**Trade-off:** If the base disk is damaged, every child breaks. Keep a copy of the base and never start it once children exist.

Disk sizes are estimates until measured.

---

## ADR-005: Domain name

**Decision:** `lab.internal`, NetBIOS `LAB`. `.internal` is reserved for private use, so it can never clash with a real public domain, unlike `.local` (mDNS) or a made-up public TLD.

---

## ADR-006: Client VM

**Problem:** GPOs, mapped drives and helpdesk scenarios need a domain-joined client. Windows 11 officially needs an 8th-gen Intel CPU or newer; the T440p has a 4th-gen one, and a VM sees the host's CPU, so Windows 11 setup may refuse to install.

**Decision (proposed):** Try Windows 11 Enterprise evaluation first. If setup refuses, install Server 2022 with Desktop Experience (the version with a normal desktop) and use it as the client. Either way it gets domain-joined and receives the same GPOs. Record the outcome here.

---

## ADR-007: Monitoring and backup without Linux

**Decision:**

- **Monitoring:** Windows Event Forwarding to FS01, plus a scheduled PowerShell health check (disk space, services, `dcdiag`, last backup result) that writes an HTML report to a share.
- **Backup:** Windows Server Backup on DC01 (system state) and FS01 (data volume) to a backup disk on FS01. Once a week the host copies that backup folder to a USB pendrive, because Hyper-V VMs can't see the host's USB drives. Hyper-V checkpoints are for experiments only; they are not backups.
- **Why a second device:** the 3-2-1 rule companies follow says to keep 3 copies on 2 different media, with 1 copy somewhere else. A backup on the same SSD as the VMs dies with that SSD.
- **How the lab maps to a company setup:**

  | 3-2-1 | Company | This lab |
  | --- | --- | --- |
  | Copy 1 | Production data | The VMs |
  | Copy 2, on-site | Backup server or NAS | Backup disk on FS01 (same SSD, so it guards against mistakes, not disk failure) |
  | Copy 3, second medium, offline | Tape or removable disk, rotated | USB pendrive (14.8 GB), unplugged after the copy |
  | Off-site | Cloud or a second site | Optional: an encrypted copy to my existing cloud storage |

- **Encryption:** a DC backup contains `NTDS.dit`, which holds every password hash in the domain. So the pendrive uses BitLocker To Go (built into Windows 10 Pro), and anything that goes to the cloud is encrypted before upload.
- **Not a phone:** phones connect over MTP, which gives no drive letter, so a scheduled task can't write to them reliably. It would also mix domain password hashes with personal data.
- **Restore test:** restore a deleted OU from the AD Recycle Bin, do an authoritative system-state restore, and restore a deleted file from shadow copies and from backup. Each test is documented.

## ADR-008: The lab is part of the home LAN (routed, not NAT)

**Scenario:** The lab should behave like a company network: every device on the home network (192.168.178.0/24) can reach the lab servers (website, file shares, DNS, remote management) the way office PCs reach their servers. The FRITZ!Box plays the company's edge router, the laptop plays the internal router between the office LAN and the server network.

**Requirements:**

- Home devices reach any lab address (10.10.10.0/24) directly, with no per-port setup.
- The lab keeps its own subnet, its own DHCP (DC01) and its own AD/DNS: lab DHCP must never answer home devices.
- Works over Wi-Fi, with no cable.
- Nothing is published to the internet.

**Options:**

- **Hyper-V external switch on the Wi-Fi adapter (bridge):** the VMs would sit directly in 192.168.178.0/24. Bridging over Wi-Fi is unreliable on Hyper-V, and DC01's DHCP would compete with the FRITZ!Box for every home device.
- **WinNAT plus one port forward per service:** the lab stays hidden behind the host. Every service needs its own rule, and some can't be forwarded at all (SMB needs port 445, which the host uses itself). Doesn't meet the first requirement.
- **Routing:** the host forwards IPv4 between `Wi-Fi` and `vEthernet (LAB)`, and the FRITZ!Box has a static route "10.10.10.0/24 via the laptop". No NAT inside the house; the FRITZ!Box does the internet NAT for both subnets.

**Decision:** Routing. `scripts/host/New-LabNetwork.ps1` (mode `Routed`, the default) removes the WinNAT for the lab and turns on IPv4 forwarding on both host adapters. In the FRITZ!Box: reserve the laptop's address (192.168.178.33) and add the IPv4 route 10.10.10.0/24 → 192.168.178.33. Home devices then open `http://10.10.10.11` or `\\10.10.10.11\Public` directly. This replaces the WinNAT part of ADR-003.

**Trade-off:**

- **Security:** every home device can reach AD, DNS, SMB and the DCs. That is the point (it's how a flat company LAN works), but the lab is no longer isolated, and weak lab passwords now matter. A company would put a firewall between the client and server networks; here, the servers' own Windows Firewall is the only filter.
- **Depends on home:** the route lives in the FRITZ!Box. Away from home the lab has no internet access unless `New-LabNetwork.ps1 -Mode Nat` switches back to WinNAT.
- **Depends on the laptop's IP:** the route points at 192.168.178.33, so that address must be reserved in the FRITZ!Box.
- **Names:** home devices use the FRITZ!Box for DNS and can't resolve `lab.internal`. Use IP addresses, or point a device's DNS at DC01 (10.10.10.10).
- **Asymmetric path:** a home device sends to the FRITZ!Box, which forwards to the laptop; replies go straight from the laptop to the device. This normally works on a home router; if a device can't connect, a route on that device (10.10.10.0/24 via 192.168.178.33) is the fix.
- **VPN:** NordVPN, when connected, can block or reroute LAN traffic.

## ADR-009: Hosting the WG intranet (Node.js) on Windows Server

**Scenario:** The WG intranet (repo `wg_intranet_netten_von_oben`: Node.js ≥ 22.5, React frontend built with esbuild, SQLite via `node:sqlite`) should run in the lab like a production app on Windows Server, reachable as `intranet.lab.internal` / `10.10.10.11`. The app ships a Linux Docker image, Docker Compose and Kubernetes manifests.

**Requirements:** Windows Server only (no Linux server); fits FS01 (2 GB RAM, little disk); code and data separated; repeatable deploys with rollback; secrets not in Git; later automated by CI/CD.

**Options:**

- **Docker on FS01:** the image is a Linux image, and containers use the host's kernel. Windows Server runs only Windows containers natively; Linux containers would need a Linux VM inside FS01 (nested virtualisation, no RAM/disk to spare). A Windows-container image would be several GB and a second Dockerfile.
- **Docker Desktop on the laptop:** works (it hides a Linux VM in WSL2), but the app wouldn't run on the lab's Windows Server.
- **Native under IIS:** Node.js installed on FS01; IIS's **HttpPlatformHandler** module starts the Node process, restarts it on failure and proxies requests to it. The usual way to host Node/Python apps on Windows Server.

**Decision:** Native under IIS on FS01.

- `scripts/fs01/Install-LabWebHost.ps1` prepares FS01: Node.js 22.14.0 (SHA-256 and signature checked), HttpPlatformHandler v1.2 (signature checked), app pool `wg-intranet` (no .NET, always running), site `wg-intranet` on port 80.
- Code: `D:\Apps\wg-intranet\releases\<timestamp>-<commit>`, read-only for IIS. Data: `D:\AppData\wg-intranet\data` (SQLite, uploads, secret) and `\logs`, writable only by `IIS AppPool\wg-intranet`.
- Configuration and the moderation password are **app pool environment variables** (IIS config), not in Git or in the release.
- Releases are built and installed by the **app repo's** `deploy/windows` scripts (build → ZIP → unpack → switch → health check `/api/health` → rollback on failure, keep the last 5). `scripts/host/Publish-WgIntranet.ps1` runs them by hand; a GitHub Actions runner on FS01 will run them later.
- The placeholder site `Intranet` (static page from entry 12) is removed; `intranet.lab.internal` now points at the app.

**Trade-off:**

- Two deployment targets for the app (Docker/Kubernetes on Linux, IIS on Windows). The app code is the same; only the deployment config differs.
- Behind IIS every request reaches Node from `127.0.0.1`, so the app's per-IP limits count for all users together. For now the limits are raised (100 posts, 300 uploads per hour); the fix is in the app (trust the forwarded client IP from the local proxy).
- Plain HTTP, like the app's own docs say; HTTPS with a lab CA certificate is a later step.
- The moderation password is stored in IIS's `applicationHost.config`, readable by local administrators only.

## ADR-010: A read-only copy of the WG intranet for friends, on Cloudflare

**Scenario:** Friends outside the flat should be able to read the WG intranet (blog, suggestions, photos). Writing, voting and commenting stay inside the home Wi-Fi. The intranet holds personal content, so it must not become public: only people we invite may see it.

**Requirements:** no port opened from the internet to the lab; works while the laptop and the lab are off; nothing secret in this public repo (no tokens, no list of friends); friends need no new account; little upkeep.

**Options:**

- **Expose FS01 (port forward or Cloudflare Tunnel):** always current, but the lab would face the internet and must be running; the app has no real accounts, so read-only would have to be enforced in front of it.
- **Heroku or another app host:** costs money, the file system is temporary (SQLite and uploads would be lost), and it runs the whole dynamic app just to show content.
- **GitHub Pages:** free and static, but always public, even from a private repo.
- **Static snapshot on Cloudflare Pages behind Cloudflare Access:** the app exports its content to files; Pages serves them; Access asks for an e-mail address and sends a one-time code, and only listed addresses get in. Free for up to 50 users.

**Decision:** Static snapshot on Cloudflare Pages behind Cloudflare Access (the app side is the app repo's ADR 0012).

- The app repo provides `deploy/windows/Export-WgSnapshot.ps1` (runs on FS01: reads the database read-only, writes JSON and the photos in use, location data removed) and `deploy/windows/Publish-WgSnapshot.ps1` (builds the read-only site and uploads it with `wrangler`).
- `scripts/host/Publish-WgSnapshot.ps1` runs both from the host, like `Publish-WgIntranet.ps1` does for releases.
- Secrets (FS01 admin credential, Cloudflare API token limited to "Pages: Edit") are stored on the host with `Export-Clixml`, encrypted with DPAPI for one Windows user. The list of friends lives only in Cloudflare Access.
- A daily scheduled task on the host runs it "only when the user is logged on" (DPAPI needs the logon session) with "start when available", so missed runs catch up. If FS01 is off, the run is skipped.

**Trade-off:**

- The copy is only as fresh as the last run, and runs only happen while the laptop and FS01 are up.
- A third-party service (Cloudflare) hosts the content; whoever is on the list can save and share it. The flat agrees before it goes live.
- Friends log in again at most about once a month (longest Access session).
- Behind IIS all requests come from 127.0.0.1, so the app's new vote limit is raised on FS01 like the other limits (`WG_STIMMEN_PRO_STUNDE` = 3000).

**Update (December 2026):** Access was replaced by one shared password. The build adds a small Pages worker (`_worker.js`, from the app repo's `deploy/cloudflare/lesesperre.js`) that shows only a password page until the right password is given; then a 30-day cookie lets the friend in. The repo holds only the password's SHA-256; a Pages secret `WG_LESE_PASSWORT` can replace it. No list of friends any more: whoever knows the password gets in, and changing it locks everyone out. The Access application should be deleted in Zero Trust, otherwise friends see both the e-mail code and the password page. `scripts/host/Publish-WgSnapshot.ps1` needs no change: the worker ships with the upload.
