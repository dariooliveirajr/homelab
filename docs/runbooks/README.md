# Runbooks

One folder per machine or service. Each README follows the same order: build, configuration, backup and restore, troubleshooting.

| Runbook | Status |
| --- | --- |
| [Host: Hyper-V](host-hyperv/README.md) | built |
| [DC01](dc01/README.md) | M1 and M2 built |
| [FS01](fs01/README.md) | built; FSRM, shadow copies, backup open |
| [CL01](cl01/README.md) | not built |
| [Backup](backup/README.md) | not built |
| [Monitoring](monitoring/README.md) | not built |

## IP plan: 10.10.10.0/24

| Address | Use |
| --- | --- |
| 10.10.10.1 | Host `vEthernet (LAB)`, the lab's gateway (routes to the home LAN, ADR-008) |
| 10.10.10.10 | DC01 |
| 10.10.10.11 | FS01 |
| 10.10.10.12–99 | Reserved for future servers |
| 10.10.10.100–199 | DHCP scope (clients) |

## Naming

- Servers: role + number, `DC01`, `FS01`
- Clients: `CL01`, `CL02`
- Groups: `GG_<Department>` (global), `DL_<Share>_<RW|RO>` (domain local)
- GPOs: `<Scope> - <Purpose>`, e.g. `Users - Drive mappings`
