function Get-Port {
<#
.SYNOPSIS
    Finds which Cisco switch port a device is connected to, given its hostname, IP,
    or a specific switch and port number.

.DESCRIPTION
    The main entry point for the CiscoSwitchTools module. Accepts a hostname or IP
    address, resolves the IP if needed, connects to your core switch via SSH, traces
    the MAC address through the ARP and MAC address tables to the access switch and
    port the device is physically connected to.

    Alternatively, if you already know the switch and port, use the Port parameter
    set to get detailed info (VLAN, speed, status) directly.

.PARAMETER HostName
    DNS hostname of the device to look up. The module resolves it to an IP internally.

.PARAMETER HostAddress
    IP address of the device to look up.

.PARAMETER Port
    Port identifier (e.g. "Gi1/0/22") for direct port info lookup.

.PARAMETER NetworkSwitch
    Switch hostname or IP — required when using the Port parameter set.

.PARAMETER CoreSwitch
    Hostname or IP of your network core switch. This is the entry point for MAC
    address table lookups. Required for HostName/HostAddress lookups.

.PARAMETER Credential
    SSH credentials for connecting to the Cisco switches.
    Prompted interactively if not supplied.

.PARAMETER OverrideUnreachableIP
    If set, skips the reachability check and attempts lookup even if the IP does
    not respond to ping. Useful for powered-off machines that still have ARP cache
    entries on the switch.

.EXAMPLE
    Get-Port -HostName "PC01" -CoreSwitch "core-sw01.contoso.com"
    Find which switch port PC01 is connected to.

.EXAMPLE
    Get-Port -HostAddress "10.10.5.22" -CoreSwitch "core-sw01"
    Look up by IP address.

.EXAMPLE
    Get-Port -Port "Gi1/0/22" -NetworkSwitch "access-sw03"
    Get VLAN, speed, and status for a specific port directly.

.NOTES
    Requires the Posh-SSH module: Install-Module Posh-SSH
    The SSH credential must have read access on the switches (show commands only).
    Original module by Linus Linusson. Reworked by Fredric Douhane — replaced
    hardcoded core switch mapping with -CoreSwitch parameter.
#>
    [CmdletBinding(DefaultParameterSetName = "HostName")]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName, ParameterSetName = "HostName")]
        [Alias("ComputerName")]
        [string[]]$HostName,

        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName, ParameterSetName = "HostAddress")]
        [Alias("ip")]
        [string[]]$HostAddress,

        [Parameter(Mandatory, ParameterSetName = "Port")]
        [string]$Port,

        [Parameter(Mandatory, ParameterSetName = "Port")]
        [Alias("switch")]
        [string]$NetworkSwitch,

        [Parameter(Mandatory, ParameterSetName = "HostName")]
        [Parameter(Mandatory, ParameterSetName = "HostAddress")]
        [string]$CoreSwitch,

        [PSCredential]$Credential,
        [bool]$OverrideUnreachableIP = $false
    )

    begin {
        if (-not $Credential) {
            $Credential = Get-Credential -Message "Enter credentials to use when connecting to the switches"
        }
        Write-Host "Looking up port(s) — this may take a few seconds per switch hop..."
    }

    process {
        switch ($PSCmdlet.ParameterSetName) {
            'HostName' {
                foreach ($hName in $HostName) {
                    $ip = Get-HostAddress $hName
                    if ($ip.Count -gt 1) {
                        $tenNet = $ip | Where-Object { $_ -like "10.*" }
                        $ip = if ($tenNet.Count -eq 1) { $tenNet } else {
                            Write-Error -ErrorAction Stop "Multiple IPs for $hName — specify with -HostAddress"
                            return
                        }
                    }
                    if ($ip) {
                        Get-CiscoPortByIp -HostAddress $ip -CoreSwitch $CoreSwitch `
                            -Credential $Credential -OverrideUnreachableIP $OverrideUnreachableIP
                    }
                }
            }
            'HostAddress' {
                foreach ($ip in $HostAddress) {
                    Get-CiscoPortByIp -HostAddress $ip -CoreSwitch $CoreSwitch `
                        -Credential $Credential -OverrideUnreachableIP $OverrideUnreachableIP
                }
            }
            'Port' {
                Get-CiscoPortInfo -Switch $NetworkSwitch -Port $Port -Credential $Credential
            }
        }
    }
}
