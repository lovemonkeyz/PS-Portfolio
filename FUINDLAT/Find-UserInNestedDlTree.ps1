function Find-UserInNestedDlTree {
<#
.SYNOPSIS
    Searches recursively through a distribution list tree to find all membership paths
    for a given user.

.DESCRIPTION
    Given a root distribution list (or security group) and a user identity, traverses the
    entire nested group tree via ADSI/LDAP and returns every path through which the user
    is a member. Handles large groups correctly using LDAP range retrieval (1500 members
    per page), supports circular reference detection, and accepts a configurable max depth.

    No ActiveDirectory module required — uses System.DirectoryServices directly, so it
    works on any machine joined to the domain without RSAT installed.

    Returns a list of PSCustomObjects, one per membership path found, each containing the
    root group name, the direct parent group, the user's SamAccountName/UPN, and the full
    path as an array of group names. Also prints a human-readable tree to the console.

    Pair with Invoke-DlRemovalRequest.ps1 to act on the results.

.PARAMETER RootGroup
    The name, SamAccountName, DN, or email address of the top-level group to search under.

.PARAMETER UserIdentity
    The user to search for. Accepts SamAccountName, UPN, email address, display name, or DN.

.PARAMETER MaxDepth
    Maximum nesting depth to traverse. Default: 50. Prevents runaway recursion on
    deeply or circularly nested group structures.

.PARAMETER Server
    Optional LDAP server (DC hostname or IP) to direct queries to. If omitted, uses
    the default domain from the current machine's LDAP RootDSE.

.EXAMPLE
    Find-UserInNestedDlTree -RootGroup "DL-AllStaff" -UserIdentity "jsmith"
    Finds all paths through which jsmith is a member of DL-AllStaff.

.EXAMPLE
    Find-UserInNestedDlTree -RootGroup "DL-Engineering" -UserIdentity "jane.doe@contoso.com" -Server "dc01.contoso.com"
    Searches using a specific domain controller, useful in multi-DC environments.

.OUTPUTS
    System.Collections.Generic.List[PSCustomObject] with properties:
    RootGroup, ParentGroup, UserSamAccount, UserUPN, PathNames (string[]).
    Returns an empty list if the user is not found under the root group.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootGroup,

        [Parameter(Mandatory = $true)]
        [string]$UserIdentity,

        [int]$MaxDepth = 50,

        [string]$Server
    )

    function Format-LdapFilterValue {
        param([string]$Value)

        if ($null -eq $Value) { return $null }

        $escaped = $Value.Replace('\', '\5c')
        $escaped = $escaped.Replace('*', '\2a')
        $escaped = $escaped.Replace('(', '\28')
        $escaped = $escaped.Replace(')', '\29')
        $escaped = $escaped.Replace([string][char]0, '\00')
        return $escaped
    }

    function Test-DistinguishedName {
        param([string]$Identity)

        return $Identity -match '^(?i)(CN|OU|DC)=.+,.+=.+'
    }

    function New-LdapPath {
        param([string]$DistinguishedName)

        if ([string]::IsNullOrWhiteSpace($DistinguishedName)) {
            if ($Server) {
                return "LDAP://$Server/RootDSE"
            }

            return 'LDAP://RootDSE'
        }

        if ($Server) {
            return "LDAP://$Server/$DistinguishedName"
        }

        return "LDAP://$DistinguishedName"
    }

    function New-DirectoryEntry {
        param([string]$DistinguishedName)

        return New-Object System.DirectoryServices.DirectoryEntry (New-LdapPath -DistinguishedName $DistinguishedName)
    }

    function Invoke-LdapSearch {
        param(
            [string]$SearchBaseDn,
            [ValidateSet('Base', 'OneLevel', 'Subtree')]
            [string]$SearchScope = 'Subtree',
            [string]$Filter,
            [string[]]$Properties = @()
        )

        $searchRootEntry = if ([string]::IsNullOrWhiteSpace($SearchBaseDn)) {
            $script:DirectorySearchRoot
        }
        else {
            New-DirectoryEntry -DistinguishedName $SearchBaseDn
        }

        $searcher = New-Object System.DirectoryServices.DirectorySearcher($searchRootEntry)
        $searcher.SearchScope = [System.DirectoryServices.SearchScope]::$SearchScope
        $searcher.Filter = $Filter
        $searcher.PageSize = 1000

        foreach ($property in $Properties) {
            [void]$searcher.PropertiesToLoad.Add($property)
        }

        return $searcher.FindOne()
    }

    function Get-SearchResultValue {
        param(
            [System.DirectoryServices.SearchResult]$SearchResult,
            [string]$PropertyName
        )

        if ($null -eq $SearchResult) { return $null }
        if (-not $SearchResult.Properties.Contains($PropertyName)) { return $null }
        if ($SearchResult.Properties[$PropertyName].Count -eq 0) { return $null }

        return [string]$SearchResult.Properties[$PropertyName][0]
    }

    function Get-SearchResultValues {
        param(
            [System.DirectoryServices.SearchResult]$SearchResult,
            [string]$PropertyName
        )

        if ($null -eq $SearchResult) { return @() }
        if (-not $SearchResult.Properties.Contains($PropertyName)) { return @() }

        return @($SearchResult.Properties[$PropertyName] | ForEach-Object { [string]$_ })
    }

    function Find-DirectoryObject {
        param(
            [string]$Identity,
            [ValidateSet('user', 'group')]
            [string]$ObjectType,
            [string[]]$Properties
        )

        $escapedIdentity = Format-LdapFilterValue -Value $Identity
        $identityFilter = if (Test-DistinguishedName -Identity $Identity) {
            "(distinguishedName=$escapedIdentity)"
        }
        elseif ($ObjectType -eq 'user' -and $Identity -like '*@*') {
            "(|(mail=$escapedIdentity)(userPrincipalName=$escapedIdentity)(proxyAddresses=smtp:$escapedIdentity)(proxyAddresses=SMTP:$escapedIdentity)(sAMAccountName=$escapedIdentity)(cn=$escapedIdentity)(name=$escapedIdentity))"
        }
        else {
            "(|(sAMAccountName=$escapedIdentity)(cn=$escapedIdentity)(name=$escapedIdentity)(distinguishedName=$escapedIdentity))"
        }

        $typeFilter = if ($ObjectType -eq 'user') {
            '(&(objectCategory=person)(objectClass=user))'
        }
        else {
            '(objectCategory=group)'
        }

        $result = Invoke-LdapSearch -Filter "(&$typeFilter$identityFilter)" -Properties $Properties
        if ($null -eq $result) {
            return $null
        }

        return [pscustomobject]@{
            DistinguishedName = Get-SearchResultValue -SearchResult $result -PropertyName 'distinguishedname'
            Name              = Get-SearchResultValue -SearchResult $result -PropertyName 'name'
            SamAccountName    = Get-SearchResultValue -SearchResult $result -PropertyName 'samaccountname'
            UserPrincipalName = Get-SearchResultValue -SearchResult $result -PropertyName 'userprincipalname'
            ObjectClass       = Get-SearchResultValues -SearchResult $result -PropertyName 'objectclass'
        }
    }

    function Get-DirectoryObjectByDn {
        param(
            [string]$DistinguishedName,
            [string[]]$Properties
        )

        $result = Invoke-LdapSearch -SearchBaseDn $DistinguishedName -SearchScope Base -Filter '(objectClass=*)' -Properties $Properties
        if ($null -eq $result) {
            return $null
        }

        return [pscustomobject]@{
            DistinguishedName = Get-SearchResultValue -SearchResult $result -PropertyName 'distinguishedname'
            Name              = Get-SearchResultValue -SearchResult $result -PropertyName 'name'
            SamAccountName    = Get-SearchResultValue -SearchResult $result -PropertyName 'samaccountname'
            UserPrincipalName = Get-SearchResultValue -SearchResult $result -PropertyName 'userprincipalname'
            ObjectClass       = Get-SearchResultValues -SearchResult $result -PropertyName 'objectclass'
        }
    }

    function Get-DirectoryObjectClass {
        param([object]$DirectoryObject)

        if ($null -eq $DirectoryObject -or $null -eq $DirectoryObject.ObjectClass) {
            return $null
        }

        if ($DirectoryObject.ObjectClass.Count -eq 0) {
            return $null
        }

        return [string]$DirectoryObject.ObjectClass[-1]
    }

    function Get-GroupMemberDns {
        param([string]$GroupDn)

        $memberDns = New-Object System.Collections.Generic.List[string]
        $rangeStart = 0
        $rangeSize = 1500

        while ($true) {
            $rangeEnd = $rangeStart + $rangeSize - 1
            $rangeAttribute = "member;range=$rangeStart-$rangeEnd"

            $result = Invoke-LdapSearch -SearchBaseDn $GroupDn -SearchScope Base -Filter '(objectClass=*)' -Properties @($rangeAttribute)
            if ($null -eq $result) {
                break
            }

            $loadedProperty = @($result.Properties.PropertyNames | Where-Object { $_ -like 'member;range=*' -or $_ -eq 'member' } | Select-Object -First 1)
            if ($loadedProperty.Count -eq 0) {
                break
            }

            foreach ($memberDn in $result.Properties[$loadedProperty[0]]) {
                $memberDns.Add([string]$memberDn) | Out-Null
            }

            if ($loadedProperty[0] -eq 'member' -or $loadedProperty[0] -match 'member;range=\d+-\*$') {
                break
            }

            $rangeStart += $rangeSize
        }

        return $memberDns
    }

    try {
        $rootDse = New-DirectoryEntry
        $defaultNamingContext = [string]$rootDse.Properties['defaultNamingContext'][0]
        if ([string]::IsNullOrWhiteSpace($defaultNamingContext)) {
            throw 'The default naming context could not be determined.'
        }

        $script:DirectorySearchRoot = New-DirectoryEntry -DistinguishedName $defaultNamingContext
    }
    catch {
        throw "Could not connect to Active Directory via LDAP/ADSI. $($_.Exception.Message)"
    }

    try {
        $targetUser = Find-DirectoryObject -Identity $UserIdentity -ObjectType user -Properties @(
            'distinguishedName',
            'sAMAccountName',
            'userPrincipalName',
            'name',
            'objectClass'
        )

        if ($null -eq $targetUser) {
            throw "User '$UserIdentity' was not found."
        }
    }
    catch {
        throw "Could not resolve user '$UserIdentity'. $($_.Exception.Message)"
    }

    try {
        $root = Find-DirectoryObject -Identity $RootGroup -ObjectType group -Properties @(
            'distinguishedName',
            'name',
            'sAMAccountName',
            'objectClass'
        )

        if ($null -eq $root) {
            throw "Group '$RootGroup' was not found."
        }
    }
    catch {
        throw "Could not resolve root group '$RootGroup'. $($_.Exception.Message)"
    }

    $foundPaths = New-Object System.Collections.Generic.List[object]

    function Search-NestedGroup {
        param(
            [string]$GroupDn,
            [string[]]$PathNames,
            [string[]]$PathDns,
            [int]$Depth
        )

        if ($Depth -gt $MaxDepth) { return }
        if ($PathDns -contains $GroupDn) { return }

        $group = Get-DirectoryObjectByDn -DistinguishedName $GroupDn -Properties @(
            'distinguishedName',
            'name',
            'objectClass'
        )

        if ($null -eq $group) {
            Write-Warning "Could not resolve group '$GroupDn'."
            return
        }

        $currentPathNames = $PathNames + $group.Name
        $currentPathDns = $PathDns + $group.DistinguishedName

        try {
            $memberDnsList = Get-GroupMemberDns -GroupDn $GroupDn
        }
        catch {
            Write-Warning "Could not enumerate members of '$($group.Name)': $($_.Exception.Message)"
            return
        }

        foreach ($memberDn in $memberDnsList) {
            $member = Get-DirectoryObjectByDn -DistinguishedName $memberDn -Properties @(
                'distinguishedName',
                'name',
                'sAMAccountName',
                'userPrincipalName',
                'objectClass'
            )

            if ($null -eq $member) {
                continue
            }

            $memberObjectClass = Get-DirectoryObjectClass -DirectoryObject $member

            if ($memberObjectClass -eq 'user' -and $member.DistinguishedName -eq $targetUser.DistinguishedName) {
                $foundPaths.Add([pscustomobject]@{
                    RootGroup      = $root.Name
                    ParentGroup    = $group.Name
                    UserSamAccount = $targetUser.SamAccountName
                    UserUPN        = $targetUser.UserPrincipalName
                    PathNames      = $currentPathNames
                }) | Out-Null
            }
            elseif ($memberObjectClass -eq 'group') {
                Search-NestedGroup -GroupDn $member.DistinguishedName -PathNames $currentPathNames -PathDns $currentPathDns -Depth ($Depth + 1)
            }
        }
    }

    Search-NestedGroup -GroupDn $root.DistinguishedName -PathNames @() -PathDns @() -Depth 0

    if ($foundPaths.Count -eq 0) {
        Write-Host "User '$($targetUser.SamAccountName)' was NOT found under root DL '$($root.Name)'."
        return @()
    }

    foreach ($result in $foundPaths) {
        Write-Host ''
        Write-Host ('User is a member via Distribution List: {0}' -f $result.ParentGroup)

        for ($i = 0; $i -lt $result.PathNames.Count; $i++) {
            if ($i -eq 0) {
                Write-Host $result.PathNames[$i]
            }
            else {
                Write-Host (('{0}{1}' -f ('- ' * $i), $result.PathNames[$i]))
            }
        }

        Write-Host (('{0}{1}' -f ('- ' * $result.PathNames.Count), $result.UserSamAccount))
    }

    return $foundPaths
}