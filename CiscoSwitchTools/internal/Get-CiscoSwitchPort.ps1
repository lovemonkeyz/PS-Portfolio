function Get-CiscoSwitchPort {
    [CmdletBinding(PositionalBinding = $false)]
    param
    (
        [parameter(Mandatory = $true)]
        [String]$HostMacAddress,
        [parameter(Mandatory = $true)]
        [alias("AccessSwitch")]
        [String]$Switch,
        [Parameter(Mandatory = $true)]
        [PSCredential]$Credential
    )

    Write-Verbose "Looking up MAC $HostMacAddress on $Switch"

    Write-Debug "Setting up SSHSession for Get-AccessSwitchPort.."
    $SSHSession = New-SSHSession -ComputerName $Switch -Credential $Credential -AcceptKey
    if (-Not $SSHSession.Connected) {
        Write-Error -ErrorAction Stop "Failed to connect to $Switch"
    }

    try {
        $port = Get-CiscoPort -SSHSession $SSHSession -HostMacAddress $HostMacAddress
        $portInfo = Get-CiscoPortInfo -SSHSession $SSHSession -Port $port

        # Check for Po and assume we need to check more switches
        if ($port.StartsWith("Po")) {
            $interface = Get-CiscoInterface -PortChannel $port -SSHSession $SSHSession
            $proxySwitch = Get-CiscoNeighbor -Interface $interface -SSHSession $SSHSession
        
            if ($proxySwitch) {
                Write-Verbose "Checking switch $($nextSwitch)"
        
                $args = @{
                    HostMacAddress = $HostMacAddress
                    Switch         = $proxySwitch
                    Credential     = $Credential
                }
                $output = Get-CiscoSwitchPort @args
        
                if ($output.PSobject.Properties.Name -notcontains "SwitchHistory") {
                    $output | Add-Member -MemberType NoteProperty -Name 'SwitchHistory' -Value @()
                }
                $output.SwitchHistory += $portInfo
                # TODO: Make the switch history a bit more userfriendly.
                # Current recommendations is to save the output and then
                # $port.SwitchHistory | Format-Table
            }
        }
        else {
            $output = Get-CiscoPortInfo -SSHSession $SSHSession -Port $port
        }
        
        if ($output.PSobject.Properties.Name -notcontains "HostMacAddress") {
            $output | Add-Member -MemberType NoteProperty -Name 'HostMacAddress' -Value $HostMacAddress
        }    

        $output

    }
    catch {
        Write-Error "Something went wrong, aborting..."
        throw $_
    }
    finally {
        Write-Debug "Bringing down the SSHSession for Get-CiscoSwitchPort..."
        $SSHSessionRemoveResult = Remove-SSHSession -SSHSession $SSHSession
        if (-Not $SSHSessionRemoveResult) {
            Write-Error "Could not remove SSH Session $($SSHSession.SessionId):$($SSHSession.Host).";
        }
    }
}
