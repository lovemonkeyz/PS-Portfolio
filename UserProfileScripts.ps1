function Get-ProfileAgeAndSize {
<#
.SYNOPSIS
    Returns age and size information for all user profiles on the local machine.

.DESCRIPTION
    Enumerates folders under C:\Users (excluding Default, Public, and Administrator),
    reads the last-write timestamps of NTUSER.DAT and UsrClass.dat to determine when
    each profile was last actively used, and calculates the total profile size in GB.

    Useful for identifying stale profiles consuming disk space before running cleanup,
    or for auditing a machine before re-imaging.

.OUTPUTS
    PSCustomObject with properties: Path, LastUsed, NTDatAge, ProfileSize (GB), UserName.
    Sorted by LastUsed descending (most recently used first).

.EXAMPLE
    Get-ProfileAgeAndSize
    Lists all profiles with size and last-used date.

.EXAMPLE
    Get-ProfileAgeAndSize | Where-Object { $_.LastUsed -lt (Get-Date).AddMonths(-6) }
    Find profiles that haven't been used in over 6 months.

.NOTES
    Must be run as Administrator to access all profile directories and registry hives.
    ProfileSize calculation recurses all files, so it can be slow on large profiles.
#>

    $ExcludedUsers = "Default", "Public", "Administrator"
    $UserProfiles = Get-ChildItem "C:\Users" -Exclude $ExcludedUsers
    $UserprofileData = $UserProfiles | Foreach-Object {
        $data = [pscustomobject]@{
            Path        = $_.FullName
            LastUsed    = (Get-Item -Path "$($_.FullName)\Appdata\Local\Microsoft\Windows\UsrClass.dat" -Force).LastWriteTime
            NTDatAge    = (Get-Item -Path "$($_.FullName)\NTUSER.DAT" -force).LastWriteTime
            ProfileSize = [math]::Round((Get-Childitem $_.Fullname -Recurse -Force -ErrorAction SilentlyContinue | Measure-Object Length -s).Sum / 1GB, 3)
            UserName    = $_.FullName.Replace("C:\Users\", "")
        }
        $data
    }
    $UserprofileData | Sort-Object LastUsed -Descending
}
function Remove-UnknownUsers {
<#
.SYNOPSIS
    Removes user profiles whose SID cannot be resolved to a valid account.

.DESCRIPTION
    Enumerates all user profiles via Win32_UserProfile (WMI) and attempts to translate
    each SID to a Windows account name. Profiles whose SID fails to resolve — typically
    left by deleted domain accounts or accounts from a previous domain join — are deleted.

    Uses the .NET SecurityIdentifier class so that built-in system accounts (SYSTEM,
    LOCAL SERVICE, NETWORK SERVICE) are never accidentally removed, as their well-known
    SIDs always resolve successfully.

.EXAMPLE
    Remove-UnknownUsers
    Deletes all profiles with unresolvable SIDs on the local machine.

.NOTES
    Must be run as Administrator.
    Pair with Get-ProfileAgeAndSize to audit before deleting.
#>

    $userProfiles = Get-WmiObject -Class Win32_UserProfile
    $userProfiles | Foreach-Object {
        $wmiProfile  = $_
        $userSID     = $_.SID
        $UserAccount = $null
        try {
            $UserAccount = [System.Security.Principal.SecurityIdentifier]::new($userSID).Translate([System.Security.Principal.NTAccount]).Value
        }
        catch {
            # SID could not be resolved — account no longer exists locally or in the domain
        }
        if ($null -eq $UserAccount) {
            Write-Host "Deleting userprofile with SID $userSID"
            Remove-WMIObject -InputObject $wmiProfile
        }
    }
}
