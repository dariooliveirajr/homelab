# homelab

A small Windows Server lab that runs as Hyper-V VMs on a Windows 10 Pro laptop. It covers what a junior Windows sysadmin works with every day: Active Directory, DNS, DHCP, Group Policy, file services, backups with tested restores, monitoring and patching. All of it is built and documented with PowerShell.

> **Status:** planning. Nothing below is built yet. See [PLAN.md](PLAN.md) for progress and [ADR.md](ADR.md) for the decisions behind the design.

This is a lab that runs on demand, not production.

## Network

```mermaid
flowchart TB
    internet((Internet)) --- router[FRITZ!Box: internet NAT<br/>route 10.10.10.0/24 via laptop]
    router -. Wi-Fi 192.168.178.0/24 .- host
    router -. Wi-Fi .- home[Home devices<br/>phone, Mac]
    subgraph host[Laptop: Windows 10 Pro + Hyper-V, 192.168.178.33]
        nat[Router: IPv4 forwarding<br/>vEthernet LAB 10.10.10.1]
        subgraph lab[Internal switch LAB: 10.10.10.0/24]
            dc01[DC01<br/>AD DS, DNS, DHCP]
            fs01[FS01<br/>File server, IIS]
            cl01[CL01<br/>Domain client, on demand]
        end
        nat --- lab
    end
```

- The lab network is a Hyper-V **internal switch**, and the host **routes** between it and the home network (ADR-008). Every home device can reach the lab servers, like office PCs reach a company's servers. It works over Wi-Fi with no cable, and lab DHCP never reaches the home network.
- The FRITZ!Box has a static route to 10.10.10.0/24 via the laptop and does the internet NAT, like a company's edge router. The host is not joined to the domain.
- Away from home, `New-LabNetwork.ps1 -Mode Nat` switches the lab back to WinNAT on the host.

## Machines

| Name | OS | Role | vCPU / RAM | Runs |
| --- | --- | --- | --- | --- |
| DC01 | Windows Server 2022 Core | AD DS, DNS, DHCP | 2 / 2 GB | always while the lab is up |
| FS01 | Windows Server 2022 Core | File server, IIS, backup target, event collector | 2 / 2 GB | always while the lab is up |
| CL01 | Windows 11 Enterprise eval (fallback: Server 2022 Desktop Experience) | Domain client, RSAT, helpdesk scenarios | 2 / 4 GB | on demand |

Domain: `lab.internal` (NetBIOS `LAB`). IP plan and naming are in [docs/runbooks/README.md](docs/runbooks/README.md).

## Host

| Part | Value |
| --- | --- |
| Hardware | Lenovo ThinkPad T440p |
| CPU | Intel Core i5-4300M, 2 cores / 4 threads |
| RAM | 16 GB (board maximum) |
| Disk | 256 GB SATA SSD |
| Network | Wi-Fi only |
| OS | Windows 10 Pro 22H2 with Hyper-V |

## Repository layout

```
ADR.md               decisions and the reasons for them
PLAN.md              milestones and tasks
docs/runbooks/       one README per machine or service: build, config, backup, restore, troubleshooting
docs/incidents/      break/fix log: what broke, how it was found, how it was fixed
scripts/             PowerShell that builds and configures the lab
```

## Rebuild from scratch

Goal: the whole lab can be rebuilt from this repo and the evaluation ISOs. The steps are filled in as each milestone lands; see [docs/runbooks/host-hyperv/README.md](docs/runbooks/host-hyperv/README.md).

## Rules for this repo

- No passwords, keys or licence keys. Secrets are entered at run time (`Get-Credential`, `Read-Host -AsSecureString`).
- Only document what was actually built and tested.
