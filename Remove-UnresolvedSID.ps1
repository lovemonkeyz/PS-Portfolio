function Remove-UnresolvedSID {
<#
.SYNOPSIS
    Removes accounts from the local Administrators group that are not from this
    machine or a specified trusted domain.

.DESCRIPTION
    Enumerates the local Administrators group via ADSI WinNT, then removes any entry
    whose path does not match the local computer name or the trusted domain name.
    Useful for cleaning up stale foreign accounts left behind after a domain migration,
    re-join, or manual admin additions that are no longer valid.
    Supports -WhatIf and -Confirm.

.PARAMETER TrustedDomain
    NetBIOS name of the domain whose accounts should be kept. Defaults to
    $env:USERDOMAIN — the domain the current machine is joined to.

.EXAMPLE
    Remove-UnresolvedSID
    Removes any local admin account not from this machine or the joined domain.

.EXAMPLE
    Remove-UnresolvedSID -WhatIf
    Shows what would be removed without making any changes.

.EXAMPLE
    Remove-UnresolvedSID -TrustedDomain "CONTOSO"
    Explicitly trust CONTOSO domain accounts regardless of which domain is joined.
#>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [string]$TrustedDomain = $env:USERDOMAIN
    )

    $administrators = @(
        ([ADSI]"WinNT://./Administrators").psbase.Invoke('Members') |
        ForEach-Object { $_.GetType().InvokeMember('AdsPath', 'GetProperty', $null, $_, $null) }
    ) -match '^WinNT' -replace 'WinNT://', ''

    $administrators |
        Where-Object { $_ -notmatch "$env:COMPUTERNAME|$TrustedDomain" } |
        ForEach-Object {
            if ($PSCmdlet.ShouldProcess($_, "Remove from local Administrators group")) {
                Remove-LocalGroupMember -Group "Administrators" -Member $_ -Verbose
            }
        }
}
