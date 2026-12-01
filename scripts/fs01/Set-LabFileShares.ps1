<#
.SYNOPSIS
    Prepares FS01's data disk and creates the department and public shares with NTFS permissions (AGDLP).

.DESCRIPTION
    Runs INSIDE FS01 as a domain admin, after the data disk is attached (scripts/host/Add-LabDataDisk.ps1):

        $cred = Get-Credential LAB\Administrator
        Invoke-Command -VMName FS01 -Credential $cred -FilePath .\scripts\fs01\Set-LabFileShares.ps1

    1. Roles: File Server, File Server Resource Manager (FSRM, used for quotas and file screens next)
    2. Data disk: the RAW disk becomes GPT, one NTFS volume D: labelled "Data"
    3. Folders and NTFS permissions (inheritance from D:\ removed, ACL rebuilt on every run):

        D:\Shares\Departments          Administrators, SYSTEM: Full
                                       Domain Users: Read and execute, THIS FOLDER ONLY (see the root)
          \<Dept>                      Administrators, SYSTEM: Full
                                       DL_<Dept>_RW: read + create files/folders on the folder itself,
                                                     Modify on everything inside it
        D:\Shares\Public               Administrators, SYSTEM: Full
                                       DL_Public_RO: Read and execute; DL_Public_RW: same split as above

       "Modify on the contents, not on the folder itself" stops users from deleting or renaming the
       whole department folder.

    4. SMB shares \\FS01\Departments and \\FS01\Public with access-based enumeration (users only
       see folders they can open). Share permissions: Administrators Full, Authenticated Users
       Change. The NTFS permissions do the real work.
    5. Firewall: enables SMB-In (TCP 445) and ping, which New-SmbShare doesn't do by itself.

    Safe to run twice: existing volumes and shares are kept, folder ACLs are rewritten to the same result.
#>
[CmdletBinding()]
param(
    [string[]]$Department = @('IT', 'Sales', 'Finance', 'HR'),
    [string]$Domain = 'LAB',
    [char]$DriveLetter = 'D',
    [string]$VolumeLabel = 'Data'
)

$ErrorActionPreference = 'Stop'

# 1. Roles
$features = 'FS-FileServer', 'FS-Resource-Manager'
$missing = Get-WindowsFeature -Name $features | Where-Object { -not $_.Installed }
if ($missing) {
    Install-WindowsFeature -Name $missing.Name -IncludeManagementTools | Out-Null
    Write-Output "Installed: $($missing.Name -join ', ')."
}
else {
    Write-Output 'File Server and FSRM are already installed.'
}

# 2. Data disk
$volume = Get-Volume -DriveLetter $DriveLetter -ErrorAction SilentlyContinue
if ($volume -and $volume.FileSystemLabel -eq $VolumeLabel) {
    Write-Output "Volume ${DriveLetter}: ($VolumeLabel) already exists."
}
elseif ($volume) {
    throw "Drive ${DriveLetter}: is already used by another volume ('$($volume.FileSystemLabel)')."
}
else {
    $disk = Get-Disk | Where-Object PartitionStyle -eq 'RAW' | Select-Object -First 1
    if (-not $disk) { throw 'No RAW disk found. Attach the data disk first (scripts/host/Add-LabDataDisk.ps1).' }
    Initialize-Disk -Number $disk.Number -PartitionStyle GPT
    New-Partition -DiskNumber $disk.Number -UseMaximumSize -DriveLetter $DriveLetter | Out-Null
    Format-Volume -DriveLetter $DriveLetter -FileSystem NTFS -NewFileSystemLabel $VolumeLabel -Confirm:$false | Out-Null
    Write-Output "Disk $($disk.Number) initialised (GPT) and formatted as ${DriveLetter}: NTFS '$VolumeLabel'."
}

# 3. Folders and NTFS permissions
function Get-LabFolderAcl {
    # Builds a protected ACL (no inheritance from the parent) from a list of rules.
    param([object[]]$Rule)
    $acl = New-Object System.Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true, $false)
    foreach ($r in $Rule) {
        switch ($r.Scope) {
            'All'      { $inherit = 'ContainerInherit, ObjectInherit'; $propagate = 'None' }
            'Folder'   { $inherit = 'None'; $propagate = 'None' }
            'Contents' { $inherit = 'ContainerInherit, ObjectInherit'; $propagate = 'InheritOnly' }
        }
        # Well-known SIDs work in every Windows language; names like BUILTIN\Administrators are translated
        if ($r.Identity -like 'S-1-*') {
            $id = New-Object System.Security.Principal.SecurityIdentifier($r.Identity)
        }
        else {
            $id = New-Object System.Security.Principal.NTAccount($r.Identity)
        }
        $ace = New-Object System.Security.AccessControl.FileSystemAccessRule($id, $r.Rights, $inherit, $propagate, 'Allow')
        $acl.AddAccessRule($ace)
    }
    $acl
}

$admins = @(
    @{ Identity = 'S-1-5-32-544'; Rights = 'FullControl'; Scope = 'All' },   # BUILTIN\Administrators
    @{ Identity = 'S-1-5-18'; Rights = 'FullControl'; Scope = 'All' }        # NT AUTHORITY\SYSTEM
)
$folderWrite = 'ReadAndExecute, CreateFiles, CreateDirectories'

$root = "${DriveLetter}:\Shares"
$folders = [ordered]@{}
$folders["$root\Departments"] = $admins + @(
    @{ Identity = "$Domain\Domain Users"; Rights = 'ReadAndExecute'; Scope = 'Folder' }
)
foreach ($dept in $Department) {
    $group = "$Domain\DL_$($dept)_RW"
    $folders["$root\Departments\$dept"] = $admins + @(
        @{ Identity = $group; Rights = $folderWrite; Scope = 'Folder' },
        @{ Identity = $group; Rights = 'Modify'; Scope = 'Contents' }
    )
}
$folders["$root\Public"] = $admins + @(
    @{ Identity = "$Domain\DL_Public_RO"; Rights = 'ReadAndExecute'; Scope = 'All' },
    @{ Identity = "$Domain\DL_Public_RW"; Rights = $folderWrite; Scope = 'Folder' },
    @{ Identity = "$Domain\DL_Public_RW"; Rights = 'Modify'; Scope = 'Contents' }
)

foreach ($path in $folders.Keys) {
    if (-not (Test-Path $path)) {
        New-Item -Path $path -ItemType Directory | Out-Null
    }
    (Get-Item $path).SetAccessControl((Get-LabFolderAcl -Rule $folders[$path]))
    Write-Output "Permissions set on $path."
}

# 4. SMB shares with access-based enumeration
$shares = [ordered]@{
    Departments = @{ Path = "$root\Departments"; Description = 'Department folders (each department sees only its own)' }
    Public      = @{ Path = "$root\Public"; Description = 'Company-wide files: everyone reads, IT writes' }
}
# Share permissions take names, so translate the well-known SIDs into this system's language first
$adminsName = (New-Object System.Security.Principal.SecurityIdentifier('S-1-5-32-544')).Translate([System.Security.Principal.NTAccount]).Value
$authUsersName = (New-Object System.Security.Principal.SecurityIdentifier('S-1-5-11')).Translate([System.Security.Principal.NTAccount]).Value

foreach ($name in $shares.Keys) {
    if (Get-SmbShare -Name $name -ErrorAction SilentlyContinue) {
        Set-SmbShare -Name $name -FolderEnumerationMode AccessBased -Force
        Write-Output "Share \\$($env:COMPUTERNAME)\$name already exists (access-based enumeration on)."
    }
    else {
        New-SmbShare -Name $name -Path $shares[$name].Path -Description $shares[$name].Description `
            -FullAccess $adminsName -ChangeAccess $authUsersName `
            -FolderEnumerationMode AccessBased | Out-Null
        Write-Output "Created share \\$($env:COMPUTERNAME)\$name with access-based enumeration."
    }
}

# 5. Firewall: New-SmbShare doesn't open SMB (Server Manager would). Rule names are language-independent:
#    FPS-SMB-In-TCP = File and Printer Sharing (SMB-In, TCP 445), FPS-ICMP4-ERQ-In = ping (ICMPv4 echo request)
#    On Server 2022 these rules only cover the Private and Public profiles by default, but a domain member
#    that reaches its DC uses the Domain profile. So: enabled, for Domain and Private (not Public).
foreach ($rule in 'FPS-SMB-In-TCP', 'FPS-ICMP4-ERQ-In') {
    $fw = Get-NetFirewallRule -Name $rule
    if ($fw.Enabled -eq 'True' -and $fw.Profile -eq 'Domain, Private') {
        Write-Output "Firewall rule '$($fw.DisplayName)' is already enabled for Domain and Private."
    }
    else {
        Set-NetFirewallRule -Name $rule -Enabled True -Profile Domain, Private
        Write-Output "Enabled firewall rule '$($fw.DisplayName)' for Domain and Private."
    }
}
