<#
.SYNOPSIS
    Removes Windows user profiles whose SID can no longer be resolved to an account.

.DESCRIPTION
    Enumerates all user profiles on the local machine via Win32_UserProfile (WMI) and
    attempts to translate each profile's SID to a Windows account name. If the translation
    fails — meaning the account no longer exists locally or in the domain — the profile is
    deleted. This cleans up stale profile directories under C:\Users left behind by deleted
    or domain-disjointed accounts.

    Uses the .NET SecurityIdentifier class directly rather than querying Active Directory,
    so it also handles local accounts correctly without risk of deleting built-in system
    profiles (SYSTEM, LOCAL SERVICE, etc.) whose SIDs resolve fine.

.EXAMPLE
    .\Remove-UnknownUserProfiles.ps1
    Deletes all user profiles on the local machine that have an unresolvable SID.

.EXAMPLE
    Invoke-Command -ComputerName "PC01", "PC02" -FilePath .\Remove-UnknownUserProfiles.ps1
    Run remotely against multiple machines.

.NOTES
    Must be run as Administrator — WMI profile deletion requires elevation.
    Test with a manual check first: Get-WmiObject Win32_UserProfile | Select-Object LocalPath, SID
#>
$userProfiles = Get-WmiObject -Class Win32_UserProfile
$userprofiles | Foreach-Object {
    $wmiProfile = $_
    $userSID    = $_.SID
    $UserAccount = $null
    try {
        $UserAccount = [System.Security.Principal.SecurityIdentifier]::new($userSID).Translate([System.Security.Principal.NTAccount]).Value
    }
    catch {
        # SID could not be resolved — account no longer exists locally or in the domain
    }
    if ($null -eq $userAccount) {
        Write-Host "Deleting userprofile with SID $userSid"
        Remove-WMIObject -InputObject $wmiProfile
    }
}