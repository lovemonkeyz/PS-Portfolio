<#
.SYNOPSIS
    Calculates a user's estimated Kerberos token size based on their AD group memberships.

.DESCRIPTION
    Kerberos tokens have a maximum size, and users with many group memberships can exceed it,
    causing authentication failures (Event ID 4, HTTP 400 errors on IIS, etc.).
    This script implements the Microsoft formula: 1200 + (40 * d) + (8 * s), where d is the
    count of domain-local and outside-domain universal groups, and s is the count of global
    and inside-domain universal groups.

    Reference: https://support.microsoft.com/kb/327825

    The output tells you exactly how many of each group type contribute to the token, and
    whether the total is approaching the default MaxTokenSize of 12,000 bytes (or 48,000
    if the registry has been adjusted).

.PARAMETER Username
    The user to check, in DOMAIN\username format.

.EXAMPLE
    .\Get-TokenSize.ps1 -Username "CONTOSO\jsmith"
    Calculates and displays the Kerberos token size for jsmith in the CONTOSO domain.

.NOTES
    Requires the ActiveDirectory module (RSAT).
    Token size over ~12,000 bytes may cause authentication issues on default configurations.
    Token size over ~48,000 bytes will cause failures even with the registry workaround.
    Consider removing unnecessary group memberships to reduce token bloat.
#>
Param(
	[Parameter(Mandatory=$True)]
	[String]$Username
)
$domain = ($username.split("\"))[0]
$user = ($username.split("\"))[1]
Import-Module ActiveDirectory
$rootdse = (Get-ADDomain $domain).distinguishedname
$server = (Get-ADDomain $domain).pdcemulator
$usergroups = Get-ADPrincipalGroupMembership -server $server $user | Select-Object distinguishedname,groupcategory,groupscope,name
$domainlocal     = [int]@($usergroups | Where-Object {$_.groupscope -eq "DomainLocal"}).count
$global          = [int]@($usergroups | Where-Object {$_.groupscope -eq "Global"}).count
$universaloutside = [int]@($usergroups | Where-Object {$_.distinguishedname -notlike "*$rootdse" -and $_.groupscope -eq "Universal"}).count
$universalinside  = [int]@($usergroups | Where-Object {$_.distinguishedname -like "*$rootdse"  -and $_.groupscope -eq "Universal"}).count
$tokensize = 1200 + (40 * ($domainlocal + $universaloutside)) + (8 * ($global + $universalinside))
Write-Host "
Domain local groups: $domainlocal
Global groups: $global
Universal groups outside the domain: $universaloutside
Universal groups inside the domain: $universalinside
Kerberos token size: $tokensize"