<#
.SYNOPSIS
    Prepares FS01 to host the WG intranet (Node.js app) under IIS: Node, HttpPlatformHandler,
    app pool, site, folders, permissions and app configuration. Deploying the app itself is done
    by the app repo's deploy/windows scripts. See ADR-009.

.DESCRIPTION
    Runs INSIDE FS01 as a domain admin. From the host, over PowerShell Direct:

        $cred = Get-Credential LAB\Administrator
        $mod  = Read-Host -AsSecureString 'Moderation password for the WG intranet'
        Invoke-Command -VMName FS01 -Credential $cred -FilePath .\scripts\fs01\Install-LabWebHost.ps1 -ArgumentList $mod

    1. IIS (Web-Server, Web-Scripting-Tools)
    2. Node.js <NodeVersion> from nodejs.org: SHA-256 checked against the published value and the
       Authenticode signature checked before installing
    3. HttpPlatformHandler v1.2 from download.microsoft.com (signature checked): the IIS module that
       starts the Node process, restarts it if it dies, and proxies requests to it
    4. Folders: <AppRoot>\releases (code, one folder per release, read-only for IIS) and
       <DataRoot>\data + \logs (SQLite DB, uploads, secret, logs; writable by the app pool only)
    5. App pool <SiteName>: no .NET, never idles out, starts with IIS; configuration as app pool
       environment variables (DATA_DIR, WG_LOG_DIR, limits for posts, uploads and votes, WG_ADMIN_PASSWORD), so nothing secret is
       in Git or in the release folders
    6. Site <SiteName> on port 80, pointing at a placeholder until the first release is deployed.
       Removes the earlier static test site "Intranet" (its files in D:\Sites stay).

    Safe to run twice: each step checks first; the environment variables are rewritten.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [securestring]$AdminPassword,

    [string]$SiteName = 'wg-intranet',
    [string]$AppRoot = 'D:\Apps\wg-intranet',
    [string]$DataRoot = 'D:\AppData\wg-intranet',
    [int]$Port = 80,
    [string]$NodeVersion = '22.14.0',
    [string]$NodeSha256 = '2c0cc97ec64c1e4111362e1e32e0547fd870e4d9c79ec844c117da583f21b386',
    [string]$HttpPlatformUrl = 'https://download.microsoft.com/download/8/1/3/813AC4E6-9203-4F7A-8DD5-F3D54D10C5CD/httpPlatformHandler_amd64.msi',
    # Behind IIS every request reaches Node from 127.0.0.1, so the per-IP limits count for everyone together
    [int]$PostsPerHour = 100,
    [int]$UploadsPerHour = 300,
    [int]$VotesPerHour = 3000,
    [string]$OldSiteName = 'Intranet'
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$downloads = Join-Path $env:TEMP 'lab-downloads'
New-Item -Path $downloads -ItemType Directory -Force | Out-Null

function Install-LabMsi {
    # Downloads an MSI, checks hash (optional) and signature, installs it silently.
    param([string]$Url, [string]$FileName, [string]$Sha256, [string]$SignerPattern)
    $file = Join-Path $downloads $FileName
    Invoke-WebRequest -Uri $Url -OutFile $file -UseBasicParsing
    if ($Sha256) {
        $actual = (Get-FileHash -Path $file -Algorithm SHA256).Hash
        if ($actual -ne $Sha256.ToUpper()) { throw "$FileName SHA-256 mismatch: $actual" }
    }
    $sig = Get-AuthenticodeSignature -FilePath $file
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notmatch $SignerPattern) {
        throw "$FileName signature not valid or not from '$SignerPattern': $($sig.Status) $($sig.SignerCertificate.Subject)"
    }
    $p = Start-Process -FilePath msiexec.exe -ArgumentList '/i', "`"$file`"", '/qn', '/norestart' -Wait -PassThru
    if ($p.ExitCode -notin 0, 3010) { throw "$FileName install failed, msiexec exit code $($p.ExitCode)" }
    Write-Output "Installed $FileName (signed by: $($sig.SignerCertificate.Subject.Split(',')[0]))."
}

function Get-LabProtectedAcl {
    # Builds a protected ACL: Administrators + SYSTEM full, plus the given extra rules.
    param([object[]]$Extra)
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    $rules = @(
        @{ Id = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544'); Rights = 'FullControl' },
        @{ Id = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-18'); Rights = 'FullControl' }
    ) + $Extra
    foreach ($r in $rules) {
        $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($r.Id, $r.Rights, 'ContainerInherit, ObjectInherit', 'None', 'Allow')))
    }
    $acl
}

# 1. IIS
$missing = Get-WindowsFeature -Name Web-Server, Web-Scripting-Tools | Where-Object { -not $_.Installed }
if ($missing) {
    Install-WindowsFeature -Name $missing.Name | Out-Null
    Write-Output "Installed: $($missing.Name -join ', ')."
}
else {
    Write-Output 'IIS is already installed.'
}
Import-Module WebAdministration

# 2. Node.js
$node = Join-Path $env:ProgramFiles 'nodejs\node.exe'
$current = if (Test-Path $node) { (& $node -v).TrimStart('v') } else { $null }
if ($current -eq $NodeVersion) {
    Write-Output "Node.js $NodeVersion is already installed."
}
else {
    Install-LabMsi -Url "https://nodejs.org/dist/v$NodeVersion/node-v$NodeVersion-x64.msi" `
        -FileName "node-v$NodeVersion-x64.msi" -Sha256 $NodeSha256 -SignerPattern 'OpenJS Foundation'
}

# 3. HttpPlatformHandler
if (Get-WebGlobalModule -Name httpPlatformHandler -ErrorAction SilentlyContinue) {
    Write-Output 'HttpPlatformHandler is already installed.'
}
else {
    Install-LabMsi -Url $HttpPlatformUrl -FileName 'httpPlatformHandler_amd64.msi' -SignerPattern 'Microsoft Corporation'
}

# 4. App pool first: its identity (IIS AppPool\<name>) must exist before it can get NTFS rights
if (-not (Test-Path "IIS:\AppPools\$SiteName")) {
    New-WebAppPool -Name $SiteName | Out-Null
    Write-Output "Created application pool '$SiteName'."
}
$poolPath = "IIS:\AppPools\$SiteName"
Set-ItemProperty $poolPath -Name managedRuntimeVersion -Value ''            # no .NET: IIS only proxies to Node
Set-ItemProperty $poolPath -Name startMode -Value 'AlwaysRunning'
Set-ItemProperty $poolPath -Name processModel.idleTimeout -Value ([TimeSpan]::Zero)
Write-Output "App pool '$SiteName': no managed code, always running, no idle timeout."

# 5. Folders and permissions
$poolIdentity = New-Object System.Security.Principal.NTAccount("IIS AppPool\$SiteName")
$iisUsers = New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-568')   # IIS_IUSRS
$placeholder = Join-Path $AppRoot 'releases\000-placeholder'
foreach ($dir in (Join-Path $AppRoot 'releases'), $placeholder, (Join-Path $DataRoot 'data'), (Join-Path $DataRoot 'logs')) {
    New-Item -Path $dir -ItemType Directory -Force | Out-Null
}
(Get-Item $AppRoot).SetAccessControl((Get-LabProtectedAcl -Extra @(@{ Id = $iisUsers; Rights = 'ReadAndExecute' })))
(Get-Item $DataRoot).SetAccessControl((Get-LabProtectedAcl -Extra @(@{ Id = $poolIdentity; Rights = 'Modify' })))
Write-Output "Permissions: $AppRoot read-only for IIS, $DataRoot writable for IIS AppPool\$SiteName only."
Set-Content -Path (Join-Path $placeholder 'index.html') -Value '<!doctype html><title>WG intranet</title><p>Server ready, no release deployed yet.</p>' -Encoding UTF8

# 6. Configuration as app pool environment variables (stored in IIS config, not in Git)
$envFilter = "system.applicationHost/applicationPools/add[@name='$SiteName']/environmentVariables"
$settings = [ordered]@{
    DATA_DIR              = Join-Path $DataRoot 'data'
    WG_LOG_DIR            = Join-Path $DataRoot 'logs'
    WG_POSTS_PRO_STUNDE   = "$PostsPerHour"
    WG_UPLOADS_PRO_STUNDE = "$UploadsPerHour"
    WG_STIMMEN_PRO_STUNDE = "$VotesPerHour"
}
if ($AdminPassword) {
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($AdminPassword)
    try { $settings['WG_ADMIN_PASSWORD'] = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr) }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}
foreach ($name in $settings.Keys) {
    # Remove the old value first (on the first run there is none: IIS would warn "not found")
    Remove-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Filter $envFilter -Name '.' -AtElement @{ name = $name } `
        -ErrorAction SilentlyContinue -WarningAction SilentlyContinue
    Add-WebConfigurationProperty -PSPath 'MACHINE/WEBROOT/APPHOST' -Filter $envFilter -Name '.' -Value @{ name = $name; value = $settings[$name] }
}
$shown = ($settings.Keys | Where-Object { $_ -ne 'WG_ADMIN_PASSWORD' }) -join ', '
Write-Output "App pool environment: $shown$(if ($AdminPassword) { ', WG_ADMIN_PASSWORD (hidden)' } else { ' (no moderation password given: moderation stays off)' })."

# 7. Site: replace the earlier static test site, keep the files
if (Get-Website -Name $OldSiteName -ErrorAction SilentlyContinue) {
    Remove-Website -Name $OldSiteName
    Write-Output "Removed the old static site '$OldSiteName' (files in D:\Sites kept)."
}
if (Test-Path "IIS:\AppPools\$OldSiteName") {
    Remove-WebAppPool -Name $OldSiteName
}
if (Get-Website -Name $SiteName -ErrorAction SilentlyContinue) {
    Write-Output "Website '$SiteName' already exists (current release: $((Get-ItemProperty "IIS:\Sites\$SiteName").physicalPath))."
}
else {
    New-Website -Name $SiteName -Port $Port -PhysicalPath $placeholder -ApplicationPool $SiteName | Out-Null
    Write-Output "Created website '$SiteName' on port $Port (placeholder until the first release)."
}
Set-ItemProperty "IIS:\Sites\$SiteName" -Name serverAutoStart -Value $true

# Feature delegation: IIS locks <handlers> at server level, so a site's web.config may not add the
# HttpPlatformHandler (error 500.19, 0x80070021). Unlock it for THIS site only, not server-wide.
foreach ($section in 'system.webServer/handlers', 'system.webServer/httpPlatform') {
    Set-WebConfiguration -PSPath 'MACHINE/WEBROOT/APPHOST' -Location $SiteName -Filter $section -Metadata overrideMode -Value Allow
}
Write-Output "Feature delegation: <handlers> and <httpPlatform> may be set in web.config of '$SiteName' only."
if ((Get-Website -Name $SiteName).State -ne 'Started') { Start-Website -Name $SiteName }

# 8. Firewall: HTTP in (language-independent rule name)
Enable-NetFirewallRule -Name 'IIS-WebServerRole-HTTP-In-TCP'
Write-Output 'Firewall: HTTP (TCP 80) allowed.'
