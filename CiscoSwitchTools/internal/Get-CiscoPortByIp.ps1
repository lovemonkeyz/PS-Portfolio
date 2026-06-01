function Get-CiscoPortByIp {
<#
.SYNOPSIS
    Given an IP address, returns the Cisco switch port the device is physically
    connected to by tracing through the core switch and access switch.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$HostAddress,

        [Parameter(Mandatory)]
        [string]$CoreSwitch,

        [Parameter(Mandatory)]
        [PSCredential]$Credential,

        [bool]$OverrideUnreachableIP = $false
    )

    if (-not ($HostAddress -match '^\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3}$')) {
        Write-Error -ErrorAction Stop "$HostAddress does not appear to be a valid IP address."
    }

    if (-not $OverrideUnreachableIP) {
        if (-not (Test-Connection -ComputerName $HostAddress -Quiet -Count 1)) {
            Write-Error -ErrorAction Stop "IP $HostAddress is unreachable — switch port lookup requires an active ARP entry."
            return
        }
    }

    Write-Verbose "Tracing $HostAddress from core switch $CoreSwitch"

    $coreSwitchPort = Get-CiscoCoreSwitchPort -HostAddress $HostAddress `
        -CoreSwitch $CoreSwitch -Credential $Credential

    $switchPort = Get-CiscoSwitchPort `
        -HostMacAddress $coreSwitchPort.HostMacAddress `
        -Switch         $coreSwitchPort.AccessSwitch `
        -Credential     $Credential

    $switchPort | Add-Member -MemberType NoteProperty -Name 'HostAddress' -Value $HostAddress

    $hostName = Get-HostName $HostAddress
    if ($hostName) {
        $switchPort | Add-Member -MemberType NoteProperty -Name 'HostName' -Value $hostName
    }

    $switchPort
}
