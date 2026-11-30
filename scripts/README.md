# Scripts

PowerShell 5.1 (built into Windows Server 2022 and Windows 10). One folder per machine the script runs on.

| Folder | Runs on |
| --- | --- |
| `host/` | The Windows 10 Hyper-V host, as administrator |
| `common/` | Inside any lab server; sent from the host over PowerShell Direct (`Invoke-Command -VMName <vm> -FilePath <script>`) |
| `dc01/` | DC01, or a machine with RSAT, as a domain admin |
| `fs01/` | FS01 |

Conventions:

- Approved verbs (`Get-Verb`), comment-based help, `[CmdletBinding()]`
- No passwords in scripts: use `Get-Credential` or `Read-Host -AsSecureString`
- Safe to run twice: check whether something exists before creating it
- CI runs PSScriptAnalyzer on every push
