function Get-DHCPAudit {
<#
.SYNOPSIS
    Cross-references DHCP leases with Active Directory to audit computer ownership,
    OU placement, and BitLocker status.

.DESCRIPTION
    Pulls active leases from one or more DHCP scopes, strips the domain suffix from
    hostnames, then queries AD for each computer object to retrieve the assigned owner
    (via ManagedBy), their job title, manager, OU, and checks whether the machine's
    DNS-resolved IP matches its DHCP lease. Also checks BitLocker volume status
    via Invoke-Command where WinRM is available.

    Results are exported to CSV and useful for:
      - Auditing whether machines are in the correct OU
      - Finding machines with no assigned AD owner
      - Spotting IP/DNS mismatches that indicate stale DHCP records
      - BitLocker compliance spot-checks

.PARAMETER DHCPServer
    Hostname or IP of the DHCP server to query.

.PARAMETER ScopeFilter
    Regex to filter which DHCP scopes to include. Default: "." (all scopes).
    Example: "^10\.10\." to include only scopes in the 10.10.x.x range.

.PARAMETER HostnameFilter
    Regex to filter leases by hostname. Default: "." (all hostnames).
    Example: "^DESK-" to include only machines with hostnames starting with DESK-.

.PARAMETER DomainSuffix
    Domain suffix to strip from DHCP hostnames (DHCP often appends the FQDN).
    Defaults to the local machine's DNS domain: ".$env:USERDNSDOMAIN".

.PARAMETER OutputPath
    CSV output path. Default: .\DHCPAudit.csv in the current directory.

.EXAMPLE
    Get-DHCPAudit -DHCPServer "dhcp01.contoso.com" -ScopeFilter "^10\.10\."
    Audit all scopes in the 10.10.x.x range.

.EXAMPLE
    Get-DHCPAudit -DHCPServer "dhcp01" -HostnameFilter "^DESK-" -OutputPath "C:\Reports\audit.csv"
    Audit only machines whose hostnames start with DESK-, export to a specific path.

.NOTES
    Requires the DHCP Server Tools RSAT feature and the ActiveDirectory module.
    BitLocker check uses Invoke-Command — requires WinRM on target machines.
    Machines unreachable via WinRM will show $null for the Bitlocked column.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$DHCPServer,

        [string]$ScopeFilter    = ".",
        [string]$HostnameFilter = ".",
        [string]$DomainSuffix   = ".$env:USERDNSDOMAIN",
        [string]$OutputPath     = ".\DHCPAudit.csv"
    )

    Write-Output "Fetching DHCP scopes from $DHCPServer..."
    $scopes = Get-DhcpServerv4Scope -ComputerName $DHCPServer |
        Where-Object { $_.ScopeID -match $ScopeFilter }

    Write-Output "Found $($scopes.Count) scope(s). Fetching leases..."
    $leases = $scopes | ForEach-Object {
        Get-DhcpServerv4Lease -ComputerName $DHCPServer -ScopeId $_.ScopeID
    } | Select-Object Hostname, IPAddress, AddressState

    $leases = $leases | Where-Object { $_.Hostname -match $HostnameFilter }
    $leases | ForEach-Object {
        $_.HostName = $_.HostName.ToUpper() -replace [regex]::Escape($DomainSuffix.ToUpper()), ''
    }

    $leases | Add-Member -NotePropertyMembers @{
        OU         = $null
        Owner      = $null
        FullName   = $null
        JobTitle   = $null
        Manager    = $null
        DNSLookup  = $null
        DNSIPMatch = $null
        Bitlocked  = $null
    }

    $total   = $leases.Count
    $counter = 0
    Write-Output "Cross-referencing $total leases with AD..."

    $leases | ForEach-Object {
        $counter++
        Write-Progress -Activity "Auditing DHCP leases" -Status "$counter / $total : $($_.Hostname)" -PercentComplete ($counter / $total * 100)

        $adComp = try { Get-ADComputer $_.Hostname -Properties DistinguishedName, ManagedBy -ErrorAction Stop } catch { $null }
        if ($adComp) {
            $_.OU = $adComp.DistinguishedName -replace '.+?,OU=(.+?),(?:OU|DC)=.+', '$1'
            $adUser = try { Get-ADUser $adComp.ManagedBy -Properties DisplayName, Title, Manager -ErrorAction Stop } catch { $null }
            if ($adUser) {
                $_.Owner    = $adUser.SamAccountName
                $_.FullName = $adUser.DisplayName
                $_.JobTitle = $adUser.Title
                $_.Manager  = $adUser.Manager -replace 'CN=(.+?),(?:OU|DC)=.+', '$1'
            }
        }

        $_.DNSLookup  = (Resolve-DnsName $_.Hostname -ErrorAction SilentlyContinue |
            Where-Object { $_.QueryType -eq 'A' } |
            Select-Object -First 1 -ExpandProperty IPAddress)
        $_.DNSIPMatch = ($_.IPAddress -eq $_.DNSLookup)
        $_.Bitlocked  = (Invoke-Command $_.Hostname -ErrorAction SilentlyContinue {
            (Get-BitLockerVolume -MountPoint $env:SystemDrive -ErrorAction SilentlyContinue).VolumeStatus
        })
    }

    $leases | Export-Csv $OutputPath -NoTypeInformation -Encoding UTF8 -Force
    Write-Output "Exported $total records to $OutputPath"
    $leases
}
