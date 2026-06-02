function Invoke-DlRemovalRequest {
<#
.SYNOPSIS
    Handles a distribution list removal request, accounting for nested membership and
    permission checks.

.DESCRIPTION
    Given a root distribution list and a user identity, determines whether the user is a
    direct member, a nested member (via child groups), or not a member at all. Then:

    - Direct member + sufficient permissions: removes the user (if -Remove is specified)
      or reports that removal is eligible.
    - Direct member + insufficient permissions: generates a ready-to-send email template
      listing the group managers to contact.
    - Nested member: generates an email template explaining the nesting path and listing
      which child groups the executing admin can modify (if any).

    Permission checking uses both the group's ManagedBy/msExchCoManagedByLink attributes
    and the AD ACL on the group object's 'member' attribute, so it reflects actual
    write permissions rather than just formal manager assignment.

    No ActiveDirectory module required — uses System.DirectoryServices/ADSI directly.

.PARAMETER RootGroup
    The name, SamAccountName, DN, or email of the top-level distribution list.

.PARAMETER UserIdentity
    The user to remove. Accepts SamAccountName, UPN, email address, display name, or DN.

.PARAMETER MaxDepth
    Maximum nesting depth to traverse. Default: 50.

.PARAMETER Server
    Optional LDAP server to direct queries to.

.PARAMETER Remove
    If specified, actually performs the removal (where permitted). Without this switch
    the function reports what would happen and generates the email template, but makes
    no changes. Supports -WhatIf and -Confirm.

.EXAMPLE
    Invoke-DlRemovalRequest -RootGroup "DL-AllStaff" -UserIdentity "jsmith"
    Checks membership and prints an email template if removal cannot be done directly.

.EXAMPLE
    Invoke-DlRemovalRequest -RootGroup "DL-AllStaff" -UserIdentity "jsmith" -Remove
    Removes jsmith from DL-AllStaff if the executing user has permission.

.EXAMPLE
    Invoke-DlRemovalRequest -RootGroup "DL-AllStaff" -UserIdentity "jsmith" -Remove -WhatIf
    Shows what would be removed without making any changes.

.OUTPUTS
    PSCustomObject (only in -Verbose or -Debug mode) with full diagnostic detail:
    RootGroup, TargetUser, IsDirectMember, IsNestedMember, CanModifyRoot, ActionTaken,
    MembershipPaths, KnownAbleToModify, TemplateResponse.
#>
    [CmdletBinding(SupportsShouldProcess = $true, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$RootGroup,

        [Parameter(Mandatory = $true)]
        [string]$UserIdentity,

        [int]$MaxDepth = 50,

        [string]$Server,

        [switch]$Remove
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
            [string[]]$Properties = @(),
            [switch]$FindAll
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

        if ($FindAll) {
            return $searcher.FindAll()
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

    function Get-SearchResultBytes {
        param(
            [System.DirectoryServices.SearchResult]$SearchResult,
            [string]$PropertyName
        )

        if ($null -eq $SearchResult) { return $null }
        if (-not $SearchResult.Properties.Contains($PropertyName)) { return $null }
        if ($SearchResult.Properties[$PropertyName].Count -eq 0) { return $null }

        return [byte[]]$SearchResult.Properties[$PropertyName][0]
    }

    function Convert-BytesToSidString {
        param([byte[]]$Bytes)

        if ($null -eq $Bytes -or $Bytes.Length -eq 0) {
            return $null
        }

        try {
            return (New-Object System.Security.Principal.SecurityIdentifier($Bytes, 0)).Value
        }
        catch {
            return $null
        }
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
            DisplayName       = Get-SearchResultValue -SearchResult $result -PropertyName 'displayname'
            SamAccountName    = Get-SearchResultValue -SearchResult $result -PropertyName 'samaccountname'
            UserPrincipalName = Get-SearchResultValue -SearchResult $result -PropertyName 'userprincipalname'
            Mail              = Get-SearchResultValue -SearchResult $result -PropertyName 'mail'
            ObjectClass       = Get-SearchResultValues -SearchResult $result -PropertyName 'objectclass'
            ObjectSid         = Convert-BytesToSidString -Bytes (Get-SearchResultBytes -SearchResult $result -PropertyName 'objectsid')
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
            DisplayName       = Get-SearchResultValue -SearchResult $result -PropertyName 'displayname'
            SamAccountName    = Get-SearchResultValue -SearchResult $result -PropertyName 'samaccountname'
            UserPrincipalName = Get-SearchResultValue -SearchResult $result -PropertyName 'userprincipalname'
            Mail              = Get-SearchResultValue -SearchResult $result -PropertyName 'mail'
            ManagedBy         = Get-SearchResultValue -SearchResult $result -PropertyName 'managedby'
            CoManagedBy       = Get-SearchResultValues -SearchResult $result -PropertyName 'msExchCoManagedByLink'
            ObjectClass       = Get-SearchResultValues -SearchResult $result -PropertyName 'objectclass'
            ObjectSid         = Convert-BytesToSidString -Bytes (Get-SearchResultBytes -SearchResult $result -PropertyName 'objectsid')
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

        $memberDns = @()
        $rangeStart = 0
        $rangeSize = 1500

        while ($true) {
            $rangeEnd = $rangeStart + $rangeSize - 1
            $rangeAttribute = "member;range=$rangeStart-$rangeEnd"

            $result = Invoke-LdapSearch -SearchBaseDn $GroupDn -SearchScope Base -Filter '(objectClass=*)' -Properties @($rangeAttribute)
            if ($null -eq $result) {
                break
            }

            $loadedProperty = @(
                $result.Properties.PropertyNames |
                Where-Object { $_ -like 'member;range=*' -or $_ -eq 'member' } |
                Select-Object -First 1
            )

            if ($loadedProperty.Count -eq 0) {
                break
            }

            foreach ($memberDn in $result.Properties[$loadedProperty[0]]) {
                $memberDns += [string]$memberDn
            }

            if ($loadedProperty[0] -eq 'member' -or $loadedProperty[0] -match 'member;range=\d+-\*$') {
                break
            }

            $rangeStart += $rangeSize
        }

        return $memberDns
    }

    function Get-GroupManagers {
        param([string]$GroupDn)

        $group = Get-DirectoryObjectByDn -DistinguishedName $GroupDn -Properties @(
            'distinguishedName',
            'name',
            'displayName',
            'managedBy',
            'msExchCoManagedByLink'
        )

        if ($null -eq $group) {
            return @()
        }

        $managerDns = @()
        if (-not [string]::IsNullOrWhiteSpace($group.ManagedBy)) {
            $managerDns += $group.ManagedBy
        }

        foreach ($dn in $group.CoManagedBy) {
            if (-not [string]::IsNullOrWhiteSpace($dn)) {
                $managerDns += $dn
            }
        }

        $uniqueDns = @($managerDns | Sort-Object -Unique)
        $result = @()

        foreach ($managerDn in $uniqueDns) {
            $manager = Get-DirectoryObjectByDn -DistinguishedName $managerDn -Properties @(
                'distinguishedName',
                'name',
                'displayName',
                'mail',
                'userPrincipalName',
                'sAMAccountName',
                'objectClass',
                'objectSid'
            )

            if ($null -eq $manager) {
                continue
            }

            $result += [pscustomobject]@{
                DistinguishedName = $manager.DistinguishedName
                Name              = if ([string]::IsNullOrWhiteSpace($manager.DisplayName)) { $manager.Name } else { $manager.DisplayName }
                Mail              = $manager.Mail
                UserPrincipalName = $manager.UserPrincipalName
                SamAccountName    = $manager.SamAccountName
                ObjectClass       = Get-DirectoryObjectClass -DirectoryObject $manager
                ObjectSid         = $manager.ObjectSid
                IsPrimary         = ($group.ManagedBy -ieq $manager.DistinguishedName)
            }
        }

        return $result
    }

    function Get-CurrentExecutor {
        $identity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        $candidates = @()

        if (-not [string]::IsNullOrWhiteSpace($identity.Name)) {
            $candidates += $identity.Name

            if ($identity.Name -like '*\*') {
                $candidates += ($identity.Name -split '\\', 2)[1]
            }
        }

        foreach ($candidate in @($candidates | Sort-Object -Unique)) {
            $user = Find-DirectoryObject -Identity $candidate -ObjectType user -Properties @(
                'distinguishedName',
                'name',
                'displayName',
                'sAMAccountName',
                'userPrincipalName',
                'mail',
                'objectClass',
                'objectSid'
            )

            if ($null -ne $user) {
                return $user
            }
        }

        return $null
    }

    function Get-ExecutorTokenSidSet {
        param([System.Security.Principal.WindowsIdentity]$Identity)

        $sidSet = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        if ($null -ne $Identity.User) {
            [void]$sidSet.Add($Identity.User.Value)
        }

        foreach ($groupSid in $Identity.Groups) {
            if ($null -ne $groupSid) {
                [void]$sidSet.Add($groupSid.Value)
            }
        }

        return $sidSet
    }

    function Get-MemberAttributeGuid {
        param([string]$SchemaNamingContext)

        # Fixed to handle invalid byte arrays and exceptions
        $result = Invoke-LdapSearch -SearchBaseDn $SchemaNamingContext -SearchScope Subtree -Filter '(&(objectClass=attributeSchema)(lDAPDisplayName=member))' -Properties @('schemaIDGUID')
        if ($null -eq $result) {
            return [guid]::Empty
        }

        $bytes = Get-SearchResultBytes -SearchResult $result -PropertyName 'schemaidguid'
        if ($null -eq $bytes -or $bytes.Length -ne 16) {
            return [guid]::Empty
        }

        try {
            return New-Object System.Guid (,$bytes)
        }
        catch {
            return [guid]::Empty
        }
    }

    function Test-GroupModificationPermission {
        param(
            [string]$GroupDn,
            [object]$Executor,
            [System.Collections.Generic.HashSet[string]]$ExecutorSidSet,
            [guid]$MemberAttributeGuid
        )

        $managers = Get-GroupManagers -GroupDn $GroupDn
        $isManager = $false

        foreach ($manager in $managers) {
            if ($manager.DistinguishedName -ieq $Executor.DistinguishedName) {
                $isManager = $true
                break
            }

            if (-not [string]::IsNullOrWhiteSpace($manager.ObjectSid) -and $ExecutorSidSet.Contains($manager.ObjectSid)) {
                $isManager = $true
                break
            }
        }

        $aclAllows = $false

        try {
            $entry = New-DirectoryEntry -DistinguishedName $GroupDn
            $security = $entry.ObjectSecurity
            $rules = $security.GetAccessRules($true, $true, [System.Security.Principal.SecurityIdentifier])

            $denyFound = $false
            $allowFound = $false

            foreach ($rule in $rules) {
                if (-not $ExecutorSidSet.Contains($rule.IdentityReference.Value)) {
                    continue
                }

                $rights = $rule.ActiveDirectoryRights
                $hasGenericAll = (($rights -band [System.DirectoryServices.ActiveDirectoryRights]::GenericAll) -ne 0)
                $hasGenericWrite = (($rights -band [System.DirectoryServices.ActiveDirectoryRights]::GenericWrite) -ne 0)
                $hasWriteProperty = (($rights -band [System.DirectoryServices.ActiveDirectoryRights]::WriteProperty) -ne 0)

                $memberScopedWrite = $false
                if ($hasWriteProperty) {
                    if ($rule.ObjectType -eq [guid]::Empty -or $rule.ObjectType -eq $MemberAttributeGuid) {
                        $memberScopedWrite = $true
                    }
                }

                if (-not ($hasGenericAll -or $hasGenericWrite -or $memberScopedWrite)) {
                    continue
                }

                if ($rule.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Deny) {
                    $denyFound = $true
                }

                if ($rule.AccessControlType -eq [System.Security.AccessControl.AccessControlType]::Allow) {
                    $allowFound = $true
                }
            }

            if (-not $denyFound -and $allowFound) {
                $aclAllows = $true
            }
        }
        catch {
            $aclAllows = $false
        }

        return [pscustomobject]@{
            CanModify = ($isManager -or $aclAllows)
            IsManager = $isManager
            AclAllows = $aclAllows
            Managers  = $managers
        }
    }

    function Remove-DirectGroupMember {
        param(
            [string]$GroupDn,
            [string]$UserDn
        )

        $groupEntry = New-DirectoryEntry -DistinguishedName $GroupDn
        [void]$groupEntry.Properties['member'].Remove($UserDn)
        $groupEntry.CommitChanges()
    }

    function Format-PathTree {
        param(
            [string[]]$PathNames,
            [string]$LeafName
        )

        $treeLines = @()
        for ($i = 0; $i -lt $PathNames.Count; $i++) {
            if ($i -eq 0) {
                $treeLines += $PathNames[$i]
            }
            else {
                $treeLines += ('{0}* {1}' -f ('  ' * $i), $PathNames[$i])
            }
        }

        $treeLines += ('{0}* {1}' -f ('  ' * $PathNames.Count), $LeafName)
        return ($treeLines -join [Environment]::NewLine)
    }

    function Format-ManagersList {
        param([object[]]$Managers)

        if ($null -eq $Managers -or $Managers.Count -eq 0) {
            return '<No managers found — please identify them manually using your AD management tool>'
        }

        $lines = @()
        foreach ($manager in $Managers) {
            $mail = if ([string]::IsNullOrWhiteSpace($manager.Mail)) { $manager.UserPrincipalName } else { $manager.Mail }
            $mailText = if ([string]::IsNullOrWhiteSpace($mail)) { 'No email available' } else { $mail }
            $name = if ([string]::IsNullOrWhiteSpace($manager.Name)) { $manager.SamAccountName } else { $manager.Name }
            $lines += "- $name | $mailText"
        }

        return ($lines -join [Environment]::NewLine)
    }

    function New-ProfessionalTemplate {
        param(
            [string]$RequestorDisplay,
            [string]$TargetUserDisplay,
            [string]$RootGroupName,
            [string]$Scenario,
            [string[]]$PathTrees,
            [string]$ManagersText,
            [string[]]$EditableNestedGroups
        )

        $pathSection = if ($PathTrees.Count -eq 0) {
            'No nested membership path details were found.'
        }
        else {
            ($PathTrees -join ([Environment]::NewLine + [Environment]::NewLine))
        }

        if ($Scenario -eq 'NestedCanModify') {
            $dlList = $EditableNestedGroups -join " and "
            return (
                "Hello $TargetUserDisplay, and thank you for your request." + [Environment]::NewLine +
                [Environment]::NewLine +
                "Unfortunately we're not able to assist in this matter, as your membership comes from nested distribution lists:" + [Environment]::NewLine +
                [Environment]::NewLine +
                $pathSection + [Environment]::NewLine +
                [Environment]::NewLine +
                "In order to be removed from the notifications, you would need to be removed from $dlList - You can contact any of the distribution list managers for assistance:" + [Environment]::NewLine +
                [Environment]::NewLine +
                $ManagersText + [Environment]::NewLine +
                [Environment]::NewLine +
                "Kind regards,"
            )
        }

        if ($Scenario -eq 'Nested') {
            $editableText = if ($EditableNestedGroups.Count -eq 0) {
                ''
            }
            else {
                "We can perform the removal from the nested DL(s) below if you confirm this is intended:" + [Environment]::NewLine +
                (($EditableNestedGroups | ForEach-Object { "- $_" }) -join [Environment]::NewLine) + [Environment]::NewLine + [Environment]::NewLine
            }
            
            return (
                "Hello $TargetUserDisplay," + [Environment]::NewLine +
                [Environment]::NewLine +
                "Thank you for your request regarding removal of $TargetUserDisplay from $RootGroupName." + [Environment]::NewLine +
                [Environment]::NewLine +
                "At this time, we cannot remove the user directly from $RootGroupName because the membership is inherited through nested distribution list membership." + [Environment]::NewLine +
                [Environment]::NewLine +
                $editableText +
                "Membership path found:" + [Environment]::NewLine +
                $pathSection + [Environment]::NewLine +
                [Environment]::NewLine +
                "If you do not need the nested membership anymore, please contact one of the primary or secondary managers of the relevant DL(s):" + [Environment]::NewLine +
                $ManagersText + [Environment]::NewLine +
                [Environment]::NewLine +
                "Kind regards,"
            )
        }

        return (
            "Hello $TargetUserDisplay," + [Environment]::NewLine +
            [Environment]::NewLine +
            "Thank you for your request regarding removal of $TargetUserDisplay from $RootGroupName." + [Environment]::NewLine +
            [Environment]::NewLine +
            "Unfortunately, we cannot complete this change because the executing administrator does not currently have rights to modify this distribution list." + [Environment]::NewLine +
            [Environment]::NewLine +
            "Please contact one of the primary or secondary managers for this DL:" + [Environment]::NewLine +
            $ManagersText + [Environment]::NewLine +
            [Environment]::NewLine +
            "Kind regards,"
        )
    }

    try {
        $rootDse = New-DirectoryEntry
        $defaultNamingContext = [string]$rootDse.Properties['defaultNamingContext'][0]
        $schemaNamingContext = [string]$rootDse.Properties['schemaNamingContext'][0]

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
            'name',
            'displayName',
            'sAMAccountName',
            'userPrincipalName',
            'mail',
            'objectClass',
            'objectSid'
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
            'displayName',
            'sAMAccountName',
            'objectClass',
            'managedBy',
            'msExchCoManagedByLink'
        )

        if ($null -eq $root) {
            throw "Group '$RootGroup' was not found."
        }
    }
    catch {
        throw "Could not resolve root group '$RootGroup'. $($_.Exception.Message)"
    }

    $windowsIdentity = [System.Security.Principal.WindowsIdentity]::GetCurrent()
    $executorSidSet = Get-ExecutorTokenSidSet -Identity $windowsIdentity
    $executor = Get-CurrentExecutor

    if ($null -eq $executor) {
        throw "Could not resolve the current executing user '$($windowsIdentity.Name)' in AD."
    }

    $memberAttributeGuid = [guid]::Empty
    if (-not [string]::IsNullOrWhiteSpace($schemaNamingContext)) {
        try {
            $memberAttributeGuid = Get-MemberAttributeGuid -SchemaNamingContext $schemaNamingContext
        }
        catch {
            $memberAttributeGuid = [guid]::Empty
        }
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
            'displayName',
            'objectClass'
        )

        if ($null -eq $group) { return }

        $groupName = if ([string]::IsNullOrWhiteSpace($group.DisplayName)) { $group.Name } else { $group.DisplayName }
        $currentPathNames = $PathNames + $groupName
        $currentPathDns = $PathDns + $group.DistinguishedName

        $memberDnsList = Get-GroupMemberDns -GroupDn $GroupDn
        foreach ($memberDn in $memberDnsList) {
            $member = Get-DirectoryObjectByDn -DistinguishedName $memberDn -Properties @(
                'distinguishedName',
                'name',
                'displayName',
                'sAMAccountName',
                'userPrincipalName',
                'mail',
                'objectClass'
            )

            if ($null -eq $member) {
                continue
            }

            $memberClass = Get-DirectoryObjectClass -DirectoryObject $member

            if ($memberClass -eq 'user' -and $member.DistinguishedName -eq $targetUser.DistinguishedName) {
                $foundPaths.Add([pscustomobject]@{
                    RootGroupName  = $root.Name
                    ParentGroup    = $groupName
                    ParentGroupDn  = $group.DistinguishedName
                    PathNames      = $currentPathNames
                    PathDns        = $currentPathDns
                }) | Out-Null
            }
            elseif ($memberClass -eq 'group') {
                Search-NestedGroup -GroupDn $member.DistinguishedName -PathNames $currentPathNames -PathDns $currentPathDns -Depth ($Depth + 1)
            }
        }
    }

    Search-NestedGroup -GroupDn $root.DistinguishedName -PathNames @() -PathDns @() -Depth 0

    $rootMembers = Get-GroupMemberDns -GroupDn $root.DistinguishedName
    $isDirectMember = $rootMembers -contains $targetUser.DistinguishedName
    $isNestedMember = (-not $isDirectMember) -and ($foundPaths.Count -gt 0)

    $rootPermission = Test-GroupModificationPermission -GroupDn $root.DistinguishedName -Executor $executor -ExecutorSidSet $executorSidSet -MemberAttributeGuid $memberAttributeGuid
    $rootManagers = $rootPermission.Managers

    $targetUserDisplay = if ([string]::IsNullOrWhiteSpace($targetUser.DisplayName)) {
        if ([string]::IsNullOrWhiteSpace($targetUser.Name)) { $targetUser.SamAccountName } else { $targetUser.Name }
    }
    else {
        $targetUser.DisplayName
    }

    $executorDisplay = if ([string]::IsNullOrWhiteSpace($executor.DisplayName)) { $windowsIdentity.Name } else { $executor.DisplayName }

    $actionTaken = 'None'
    $template = $null
    $knownAbleToModify = @()

    foreach ($manager in $rootManagers) {
        $knownAbleToModify += $manager
    }

    if ($isDirectMember) {
        if ($rootPermission.CanModify) {
            if ($Remove) {
                if ($PSCmdlet.ShouldProcess($root.Name, "Remove '$targetUserDisplay' from direct membership")) {
                    Remove-DirectGroupMember -GroupDn $root.DistinguishedName -UserDn $targetUser.DistinguishedName
                    $actionTaken = 'RemovedDirectMember'
                }
                else {
                    $actionTaken = 'RemovalSkippedByShouldProcess'
                }
            }
            else {
                $actionTaken = 'DirectRemovalEligible'
            }
        }
        else {
            $managersText = Format-ManagersList -Managers $rootManagers
            $template = New-ProfessionalTemplate -RequestorDisplay $executorDisplay -TargetUserDisplay $targetUserDisplay -RootGroupName $root.Name -Scenario 'NoPermission' -PathTrees @() -ManagersText $managersText -EditableNestedGroups @()
            $actionTaken = 'DeniedNoPermission'
        }
    }
    elseif ($isNestedMember) {
        $knownAbleToModify = @()
        $nestedParentDns = @($foundPaths.ParentGroupDn | Sort-Object -Unique)
        $editableNestedGroups = @()

        foreach ($parentDn in $nestedParentDns) {
            $permission = Test-GroupModificationPermission -GroupDn $parentDn -Executor $executor -ExecutorSidSet $executorSidSet -MemberAttributeGuid $memberAttributeGuid
            foreach ($manager in $permission.Managers) {
                if (-not ($knownAbleToModify | Where-Object { $_.DistinguishedName -ieq $manager.DistinguishedName })) {
                    $knownAbleToModify += $manager
                }
            }

            if ($permission.CanModify) {
                $parent = Get-DirectoryObjectByDn -DistinguishedName $parentDn -Properties @('name', 'displayName')
                if ($null -ne $parent) {
                    $parentName = if ([string]::IsNullOrWhiteSpace($parent.DisplayName)) { $parent.Name } else { $parent.DisplayName }
                    $editableNestedGroups += $parentName
                }
            }
        }

        $pathTrees = @($foundPaths | ForEach-Object { Format-PathTree -PathNames $_.PathNames -LeafName $targetUserDisplay } | Sort-Object -Unique)
        $knownAbleToModifySorted = try { @($knownAbleToModify | Sort-Object @{Expression='IsPrimary'; Descending=$true}, Name -Unique) } catch { @($knownAbleToModify) }
        $managersText = Format-ManagersList -Managers $knownAbleToModifySorted
        
        if ($editableNestedGroups.Count -gt 0) {
            $template = New-ProfessionalTemplate -RequestorDisplay $executorDisplay -TargetUserDisplay $targetUserDisplay -RootGroupName $root.Name -Scenario 'NestedCanModify' -PathTrees $pathTrees -ManagersText $managersText -EditableNestedGroups @($editableNestedGroups | Sort-Object -Unique)
            $actionTaken = 'NestedMembershipCanRemove'
        }
        else {
            $template = New-ProfessionalTemplate -RequestorDisplay $executorDisplay -TargetUserDisplay $targetUserDisplay -RootGroupName $root.Name -Scenario 'Nested' -PathTrees $pathTrees -ManagersText $managersText -EditableNestedGroups @()
            $actionTaken = 'NestedMembershipNoDirectRemoval'
        }
    }
    else {
        $actionTaken = 'UserNotMemberUnderRoot'
    }

    if ($null -ne $template) {
        Write-Host ''
        Write-Host '================ TEMPLATE RESPONSE ================'
        Write-Host $template
        Write-Host '=================================================='
    }

    $membershipPathsArray = $foundPaths.ToArray()
    $knownAbleToModifySorted = try { @($knownAbleToModify | Sort-Object @{Expression='IsPrimary'; Descending=$true}, Name -Unique) } catch { @($knownAbleToModify) }

    if ($DebugPreference -ne 'SilentlyContinue' -or $VerbosePreference -ne 'SilentlyContinue') {
        return [pscustomobject]@{
            RootGroup              = $root.Name
            RootGroupDn            = $root.DistinguishedName
            TargetUser             = $targetUserDisplay
            TargetUserDn           = $targetUser.DistinguishedName
            IsDirectMember         = $isDirectMember
            IsNestedMember         = $isNestedMember
            Executor               = $executorDisplay
            ExecutorSamAccount     = $executor.SamAccountName
            CanModifyRoot          = $rootPermission.CanModify
            ActionTaken            = $actionTaken
            MembershipPaths        = $membershipPathsArray
            KnownAbleToModify      = $knownAbleToModifySorted
            TemplateResponse       = $template
            DirectRemovalRequested = [bool]$Remove
        }
    }
}
