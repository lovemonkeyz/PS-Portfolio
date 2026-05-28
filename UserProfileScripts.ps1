
function Get-ProfileAgeAndSize {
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
    $userProfiles = Get-WmiObject -Class Win32_UserProfile
    $userprofiles | Foreach-Object {
        $profile = $_
        $userSID = $_.SID
        $UserAccount = $null
        # Check if SID exists
        try {
            $UserAccount = [System.Security.Principal.SecurityIdentifier]::new($userSID).Translate([System.Security.Principal.NTAccount]).Value
        }
        catch {
            # Exception caught if no SID is found locally or on domain}
            if ($null -eq $userAccount) {
                Write-Host "Deleting userprofile with SID $userSid"
                Remove-WMIObject -InputObject $profile
            }
        }
    }
}
