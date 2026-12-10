# homelab

[![lint](https://github.com/dariooliveirajr/homelab/actions/workflows/lint.yml/badge.svg)](https://github.com/dariooliveirajr/homelab/actions/workflows/lint.yml)

A small Windows Server lab that runs as Hyper-V VMs on an old Windows 10 Pro laptop and behaves like a company network: Active Directory, DNS, DHCP, Group Policy, file shares, a web server, and a router between the "office" and the "server network". Everything is built with PowerShell scripts that can be run twice, and every decision is written down.

It is a portfolio project: I build it to practise the daily work of a Windows sysadmin end to end, from my background as a software developer, and to document it the way a team would. It is a lab that runs on demand, not production.

## For reviewers: what to look at first

| If you have | Open |
| --- | --- |
| 2 minutes | [Network](#network), [Machines](#machines) and [What is built](#what-is-built) below |
| 5 minutes | [ADR.md](ADR.md): ADR-008 (why the lab is routed into the home network) and ADR-009 (why the Node.js app runs under IIS, not Docker) |
| 10 minutes | [docs/runbooks/dc01](docs/runbooks/dc01/README.md): build steps, configuration, troubleshooting for the domain controller |
| The code | [scripts/](scripts/README.md): PowerShell 5.1, one folder per machine, checked by PSScriptAnalyzer on every push |

## Documentation

- [ADR.md](ADR.md): architecture decisions with problem, options, decision and trade-offs
- [PLAN.md](PLAN.md): milestones and tasks, ticked off as they are done
- [Runbooks](docs/runbooks/README.md): one README per machine or service (build, configuration, backup and restore, troubleshooting), plus the IP plan and naming rules
- [Incidents](docs/incidents/README.md): the break/fix log (template ready, first exercises are planned)
- [Scripts](scripts/README.md): conventions and what runs where

## Network

```mermaid
flowchart TB
    internet(("Internet")) --- router["FRITZ!Box: internet NAT<br/>route 10.10.10.0/24 via laptop"]
    router -.-|"Wi-Fi 192.168.178.0/24"| host
    router -.-|"Wi-Fi"| home["Home devices<br/>phone, Mac"]
    subgraph host["Laptop: Windows 10 Pro + Hyper-V, 192.168.178.33"]
        nat["Router: IPv4 forwarding<br/>vEthernet LAB 10.10.10.1"]
        subgraph lab["Internal switch LAB: 10.10.10.0/24"]
            dc01["DC01<br/>AD DS, DNS, DHCP"]
            fs01["FS01<br/>File server, IIS"]
            cl01["CL01<br/>Domain client, on demand"]
        end
        nat --- lab
    end
```

- The lab network is a Hyper-V **internal switch**, and the host **routes** between it and the home network ([ADR-008](ADR.md)). Every home device can reach the lab servers, like office PCs reach a company's servers. It works over Wi-Fi with no cable, and lab DHCP never reaches the home network.
- The FRITZ!Box has a static route to 10.10.10.0/24 via the laptop and does the internet NAT, like a company's edge router. The host is not joined to the domain.
- Away from home, `New-LabNetwork.ps1 -Mode Nat` switches the lab back to WinNAT on the host.

## Machines

| Name | OS | Role | vCPU / RAM | Runs |
| --- | --- | --- | --- | --- |
| DC01 | Windows Server 2022 Core | AD DS, DNS, DHCP | 2 / 2 GB | always while the lab is up |
| FS01 | Windows Server 2022 Core | File server, IIS | 2 / 2 GB | always while the lab is up |
| CL01 | Windows 11 Enterprise eval (fallback: Server 2022 Desktop Experience) | Domain client, RSAT, helpdesk scenarios | 2 / 4 GB | on demand, not built yet |

Domain: `lab.internal` (NetBIOS `LAB`). IP plan and naming are in [docs/runbooks/README.md](docs/runbooks/README.md).

The host is a Lenovo ThinkPad T440p (Intel Core i5-4300M, 16 GB RAM, 256 GB SATA SSD, Wi-Fi only) with Windows 10 Pro 22H2 and Hyper-V. The small machine is a constraint on purpose: the base image is Server Core, the VM disks are differencing disks, and the resource budget is part of the plan.

## What is built

Status as of 10 December 2026. [PLAN.md](PLAN.md) has every task.

| Area | What exists |
| --- | --- |
| Host | Hyper-V enabled by script; internal switch `LAB`; routed or NAT network mode in one script |
| Images | Server 2022 Core base image, patched and sysprepped; VMs from it with differencing disks |
| DC01 | New forest `lab.internal`; DNS with forwarders and a reverse zone; DHCP authorised in AD with a scope and options; AD Recycle Bin on |
| Users and groups | OU tree per department; users imported from a CSV; AGDLP group model (users → global groups → domain local groups → permissions) |
| Group Policy | Password and lockout policy, a stricter fine-grained policy for admins, desktop restrictions, Windows Update settings |
| Delegation | Helpdesk group may reset passwords and unlock accounts on one OU only, nothing else |
| FS01 | Joined to the domain; separate data disk; shares with share and NTFS permissions and access-based enumeration; time sync hierarchy |
| Home network | Lab reachable from phone and Mac through a static route on the FRITZ!Box; lab still reaches the internet |
| Web hosting | Node.js app (my [WG intranet](https://github.com/dariooliveirajr/wg_intranet_netten_von_oben)) on IIS with HttpPlatformHandler; release folders, health check and rollback on a failed deploy |
| Quality | PSScriptAnalyzer in GitHub Actions on every push; runbooks per machine |

**Not built yet** (open in the plan): backup and restore tests, monitoring and event forwarding, the client VM with Group Policy tests from a client, file quotas and shadow copies, and the break/fix exercises in `docs/incidents/`.

## Skills this project shows

| Skill | Where it shows |
| --- | --- |
| Active Directory, DNS, DHCP | [DC01 runbook](docs/runbooks/dc01/README.md), `scripts/dc01/` |
| Group Policy, delegation, least privilege | `Set-LabGroupPolicy.ps1`, `Grant-LabHelpdeskRights.ps1` |
| File services and permissions | `Set-LabFileShares.ps1`, [FS01 runbook](docs/runbooks/fs01/README.md) |
| Networking: subnets, routing, static routes, NAT | ADR-003, ADR-008, `New-LabNetwork.ps1` |
| Hyper-V, base images, differencing disks | `New-LabBaseVM.ps1`, `New-LabVM.ps1`, ADR-004 |
| PowerShell automation (safe to run twice, no secrets in scripts) | everything in `scripts/` |
| IIS and hosting an application on Windows Server | ADR-009, `Install-LabWebHost.ps1`, `Publish-WgIntranet.ps1` |
| Security habits | Downloads checked by hash and signature, secrets entered at run time or kept DPAPI-encrypted, nothing secret in Git |
| Decision records and documentation | [ADR.md](ADR.md) with ten decisions, runbooks, an IP plan, naming rules |
| CI | GitHub Actions with PSScriptAnalyzer (I used GitLab CI at work) |

## Scenario and limits

The rules I set before the first script:

- **No money.** Only free software and hardware that was already here (evaluation ISOs, 180 days).
- **Keep Windows 10 on the laptop.** The lab runs in VMs; nothing gets overwritten.
- **Windows Server only.** No Linux servers.
- **No Ethernet cable.** The laptop is on Wi-Fi only.

The lab is flat on purpose, like many small company networks. Every home device can reach the servers, so the servers' own firewall is the only filter. ADR-008 lists this as a trade-off, together with what a company would do instead.

## Repository layout

```
ADR.md               decisions and the reasons for them
PLAN.md              milestones and tasks
docs/runbooks/       one README per machine or service: build, config, backup, restore, troubleshooting
docs/incidents/      break/fix log: what broke, how it was found, how it was fixed
scripts/             PowerShell that builds and configures the lab
```

## Rebuild from scratch

Goal: the whole lab can be rebuilt from this repo and the evaluation ISOs. The steps are in the runbooks, starting with [docs/runbooks/host-hyperv/README.md](docs/runbooks/host-hyperv/README.md).

## Rules for this repo

- No passwords, keys or licence keys. Secrets are entered at run time (`Get-Credential`, `Read-Host -AsSecureString`).
- Only document what was actually built and tested.
