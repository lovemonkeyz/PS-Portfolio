function Get-CiscoCoreSwitchPort {
<#
.SYNOPSIS
    Looks up a device's MAC address and the access switch it's connected to,
    by querying the core switch ARP and MAC address tables via SSH.
#>
    param(
        [Parameter(Mandatory)]
        [Alias("IP")]
        [string]$HostAddress,

        [Parameter(Mandatory)]
        [string]$CoreSwitch,

        [Parameter(Mandatory)]
        [PSCredential]$Credential
    )

    Write-Verbose "Connecting to core switch $CoreSwitch for IP $HostAddress"

    $SSHSession = New-SSHSession -ComputerName $CoreSwitch -Credential $Credential -AcceptKey
    if (-not $SSHSession.Connected) {
        Write-Error -ErrorAction Stop "Failed to connect to core switch $CoreSwitch"
        return
    }

    try {
        $mac         = Get-CiscoMacAddress   -HostAddress $HostAddress -SSHSession $SSHSession
        $portChannel = Get-CiscoPortChannel  -HostMacAddress $mac      -SSHSession $SSHSession
        $interface   = Get-CiscoInterface    -PortChannel $portChannel  -SSHSession $SSHSession
        $accessSwitch = Get-CiscoNeighbor   -Interface $interface      -SSHSession $SSHSession

        [pscustomobject]@{
            HostAddress    = $HostAddress
            HostMacAddress = $mac
            AccessSwitch   = $accessSwitch
        }
    }
    catch {
        Write-Error "Core switch lookup failed: $_"
        throw $_
    }
    finally {
        $result = Remove-SSHSession -SSHSession $SSHSession
        if (-not $result) { Write-Error "Could not remove SSH session $($SSHSession.SessionId)" }
    }
}
