function Get-HomeFolderAudit {
<#
.SYNOPSIS
    Audits home folder shares for size, AD account status, HomeDirectory attribute
    match, and ACL ownership — using parallel processing for speed.

.DESCRIPTION
    Scans one or more home folder UNC paths, enumerates each subfolder (one per user),
    and in parallel collects:
      - Folder size (recursive, in GB)
      - Last access and last write timestamps
      - The ACL owner (non-inherited, non-system identity)

    Then sequentially queries AD for each folder name (assumed to be the SamAccountName)
    to retrieve:
      - Whether the AD account exists and is enabled
      - The HomeDirectory attribute in AD and whether it matches the actual folder path
      - The OU the account lives in

    Optionally scans each user's current home folder for .lnk shortcuts that still
    point at the old folder path — useful when home folders have been migrated.

.PARAMETER HomeFolderPath
    One or more UNC or local paths to scan. Each subfolder is treated as one user's
    home directory, with the folder name expected to match the AD SamAccountName.

.PARAMETER SearchBase
    Optional LDAP path to limit AD queries to a specific OU.
    e.g. "OU=Users,DC=contoso,DC=com"

.PARAMETER IncludeShortcutScan
    If specified, scans each user's HomeDirectory for .lnk shortcuts pointing to
    the scanned folder path — useful to detect stale shortcuts after migrations.

.PARAMETER ThrottleLimit
    Max parallel threads for size/ACL collection. Default: 50.

.EXAMPLE
    Get-HomeFolderAudit -HomeFolderPath "\\fileserver\HomeDirectories"
    Audit all home folders on a share.

.EXAMPLE
    Get-HomeFolderAudit -HomeFolderPath "\\fs01\homes","\\fs02\homes" |
        Where-Object { -not $_.ADEnabled } |
        Export-Csv .\orphans.csv -NoTypeInformation
    Find orphaned home folders (disabled or non-existent AD accounts) across two shares.

.EXAMPLE
    Get-HomeFolderAudit -HomeFolderPath "\\fileserver\homes" -IncludeShortcutScan |
        Where-Object ShortcutCheck | Select-Object Foldername, ShortcutLink, ShortcutTarget
    Find users who still have shortcuts pointing to an old home folder path.

.NOTES
    Requires the ActiveDirectory module.
    Requires read access to the home folder share and user home directories.
    IncludeShortcutScan requires WScript.Shell COM object (available on all Windows).
    PS 7 required for ForEach-Object -Parallel.
#>
    #Requires -Version 7
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]]$HomeFolderPath,

        [string]$SearchBase,
        [switch]$IncludeShortcutScan,
        [int]$ThrottleLimit = 50
    )

    $allFolders = $HomeFolderPath | ForEach-Object {
        Get-ChildItem $_ -ErrorAction SilentlyContinue | Select-Object Name, FullName
    }

    Write-Output "Scanning $($allFolders.Count) folders in parallel (size + ACL)..."

    $collection = $allFolders | ForEach-Object -Parallel {
        $item = Get-Item $_.FullName -ErrorAction SilentlyContinue
        $data = [pscustomobject]@{
            Foldername    = $_.Name
            Folderpath    = $_.FullName
            ADAcc         = $null
            ADHomeDir     = $null
            ADEnabled     = $null
            OU            = $null
            Size          = $null
            ACLOwner      = $null
            LastAccess    = $item.LastAccessTime
            LastWrite     = $item.LastWriteTime
            MatchHomeDir  = $null
            ShortcutCheck  = $null
            ShortcutLink   = $null
            ShortcutTarget = $null
        }

        # Size
        $size = Get-ChildItem $_.FullName -Recurse -Force -ErrorAction SilentlyContinue |
            Where-Object { -not $_.PSIsContainer } |
            Measure-Object -Property Length -Sum
        $data.Size = [math]::Round($size.Sum / 1GB, 3)

        # ACL owner — first non-inherited, non-system ACE
        $acl = Get-Acl $_.FullName -ErrorAction SilentlyContinue
        $data.ACLOwner = ($acl.Access |
            Where-Object { -not $_.IsInherited -and $_.IdentityReference -notmatch 'Administrators|SYSTEM|Everyone|CREATOR' } |
            Select-Object -First 1 -ExpandProperty IdentityReference)?.Value.Split('\')[-1]

        $data
    } -ThrottleLimit $ThrottleLimit

    Write-Output "Querying AD for $($collection.Count) accounts..."

    $adParams = @{ Properties = 'HomeDirectory', 'Enabled' }
    if ($SearchBase) { $adParams['SearchBase'] = $SearchBase }

    $collection | ForEach-Object {
        $ad = try { Get-ADUser $_.Foldername @adParams -ErrorAction Stop } catch { $null }
        if ($ad) {
            $_.ADAcc      = $ad.SamAccountName
            $_.ADEnabled  = $ad.Enabled
            $_.ADHomeDir  = $ad.HomeDirectory
            $_.OU         = $ad.DistinguishedName.Split(',') |
                Where-Object { $_ -like 'OU=*' } |
                Select-Object -First 1 |
                ForEach-Object { $_ -replace 'OU=', '' }
            $_.MatchHomeDir = ($ad.HomeDirectory -eq $_.Folderpath)
        } else {
            $_.ADEnabled = $false
        }
    }

    if ($IncludeShortcutScan) {
        Write-Output "Scanning shortcuts..."
        $collection | ForEach-Object -Parallel {
            $homedir = $_.ADHomeDir
            $oldPath = $_.Folderpath
            if (-not $homedir -or -not (Test-Path $homedir -ErrorAction SilentlyContinue)) { return }

            $links = Get-ChildItem $homedir -Recurse -Filter '*.lnk' -ErrorAction SilentlyContinue
            $shell  = New-Object -COM WScript.Shell
            foreach ($lnk in $links) {
                $sc = $shell.CreateShortcut($lnk.FullName)
                if ($sc.TargetPath -eq $oldPath) {
                    $_.ShortcutCheck  = $true
                    $_.ShortcutLink   = $lnk.FullName
                    $_.ShortcutTarget = $sc.TargetPath
                    break
                }
            }
        } -ThrottleLimit $ThrottleLimit
    }

    $collection
}
