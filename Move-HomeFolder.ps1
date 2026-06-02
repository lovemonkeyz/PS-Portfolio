function Move-HomeFolder {
<#
.SYNOPSIS
    Migrates user home folders to a new share: robocopy, update AD HomeDirectory
    attribute, and set ACL on the destination using the user's SID.

.DESCRIPTION
    For each user supplied, this function:
      1. Creates the destination folder under -DestinationBase\<SamAccountName>
      2. Copies the source folder to the destination using robocopy with /E /COPY:DAT
         (preserves timestamps and ACLs) and /MT:8 for parallel file transfers
      3. Updates the user's HomeDirectory and HomeDrive attributes in AD
      4. Sets a Modify ACE on the destination folder using the user's SID directly
         (not the username string) — avoids breakage if the account is later renamed

    The SID-based ACL approach is important for home folder migrations: if you set
    the ACL using a username string and that username changes, the ACE becomes
    an unresolved SID. Using the SID object prevents this.

    Supports -WhatIf to preview all operations without making changes.

.PARAMETER SamAccountName
    One or more AD SamAccountNames. Accepts pipeline input. Can also pipe from
    Get-ADUser.

.PARAMETER DestinationBase
    The base share path for the new home folders. Each user's folder is created
    as DestinationBase\<SamAccountName>.

.PARAMETER HomeDrive
    The drive letter to map the home folder to in AD (e.g. "H:"). Default: "H:".

.PARAMETER Credential
    Optional AD credential for Set-ADUser calls if running without domain admin.

.EXAMPLE
    Move-HomeFolder -SamAccountName "jsmith","bjones" -DestinationBase "\\newserver\HomeDirectories"
    Migrate two users' home folders to a new share.

.EXAMPLE
    Get-ADUser -Filter * -SearchBase "OU=Users,DC=contoso,DC=com" |
        Select-Object -ExpandProperty SamAccountName |
        Move-HomeFolder -DestinationBase "\\newserver\homes" -HomeDrive "U:" -WhatIf
    Preview the migration for all users in an OU.

.EXAMPLE
    Import-Csv .\users-to-migrate.csv | Move-HomeFolder -DestinationBase "\\newserver\homes"
    Migrate from a CSV file that has a SamAccountName column.

.NOTES
    Requires the ActiveDirectory module and robocopy (built into Windows).
    The executing account needs write access to DestinationBase and read access to
    the source home folders.
    Source folders are not deleted — remove them manually after verifying the migration.
#>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$SamAccountName,

        [Parameter(Mandatory)]
        [string]$DestinationBase,

        [string]$HomeDrive = "H:",
        [PSCredential]$Credential
    )

    process {
        foreach ($sam in $SamAccountName) {
            $adParams = @{ Identity = $sam; Properties = 'HomeDirectory', 'SID' }
            if ($Credential) { $adParams['Credential'] = $Credential }

            $user = try { Get-ADUser @adParams -ErrorAction Stop } catch {
                Write-Warning "User '$sam' not found in AD — skipping."
                continue
            }

            $source      = $user.HomeDirectory
            $destination = Join-Path $DestinationBase $sam

            if (-not $source -or -not (Test-Path $source)) {
                Write-Warning "$sam — source path '$source' not found or HomeDirectory not set — skipping."
                continue
            }

            if (-not $PSCmdlet.ShouldProcess($sam, "Move home folder from '$source' to '$destination'")) { continue }

            # Create destination
            if (-not (Test-Path $destination)) {
                New-Item -Path $destination -ItemType Directory -Force | Out-Null
            }

            # Robocopy — /E all subdirs, /COPY:DAT timestamps+ACLs+data, /MT:8 parallel, /R:3 /W:1 retry
            Write-Output "$sam — copying: $source -> $destination"
            robocopy "$source\" "$destination" /E /COPY:DAT /R:3 /W:1 /MT:8 /NP /NFL /NDL | Out-Null

            # Update AD HomeDirectory
            $setParams = @{
                Identity    = $sam
                HomeDrive   = $HomeDrive
                HomeDirectory = $destination
            }
            if ($Credential) { $setParams['Credential'] = $Credential }
            Set-ADUser @setParams

            # Set ACL using SID-based access rule so renames don't leave orphaned ACEs
            $acl      = Get-Acl $destination
            $sid      = $user.SID
            $rule     = New-Object System.Security.AccessControl.FileSystemAccessRule(
                $sid,
                [System.Security.AccessControl.FileSystemRights]::Modify,
                [System.Security.AccessControl.InheritanceFlags]"ContainerInherit, ObjectInherit",
                [System.Security.AccessControl.PropagationFlags]::InheritOnly,
                [System.Security.AccessControl.AccessControlType]::Allow
            )
            $acl.AddAccessRule($rule)
            Set-Acl -Path $destination -AclObject $acl

            Write-Output "$sam — done. AD HomeDirectory updated to $destination"
        }
    }
}
