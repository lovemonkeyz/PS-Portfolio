$userProfiles = Get-WmiObject -Class Win32_UserProfile
$userprofiles | Foreach-Object {
    $profile = $_
    $userSID = $_.SID
    $UserAccount = $null
    # Check if SID exists
    try {
        # Need to use .net namespace - I planned to use Active Directory, but that would mean it would delete local accounts like default as well. no good
        $UserAccount = [System.Security.Principal.SecurityIdentifier]::new($userSID).Translate([System.Security.Principal.NTAccount]).Value
    }
    catch {
        # Exception caught if account lookup fails
    }
    if ($null -eq $userAccount) {
        Write-Host "Deleting userprofile with SID $userSid"
        Remove-WMIObject -InputObject $profile
    }
}