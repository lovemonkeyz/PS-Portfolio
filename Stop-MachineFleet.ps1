function Stop-MachineFleet {
<#
.SYNOPSIS
    Shuts down a fleet of computers remotely via WinRM, optionally suspending
    BitLocker first so the drives do not lock on next boot.

.DESCRIPTION
    Connects to each target computer via Invoke-Command and issues a graceful
    shutdown. Optionally suspends BitLocker for one reboot cycle before shutting
    down, which prevents the drives from entering recovery mode on next power-on
    (important in environments where the machines are powered back on via AMT or
    scheduled power-on without a user present to enter the PIN).

    Useful for:
      - Powering down a lab/classroom at end of day
      - Fleet-wide shutdown before a power maintenance window
      - Scheduled after-hours shutdown combined with Start-MachineFleet at startup

.PARAMETER ComputerName
    Hostnames or IPs of machines to shut down. Accepts pipeline input.

.PARAMETER Credential
    Windows credential for the Invoke-Command connection.

.PARAMETER SuspendBitLocker
    If specified, suspends BitLocker for one reboot cycle before shutdown.
    Use this when machines will be powered back on via AMT or other OOB tools
    that don't prompt for a PIN.

.EXAMPLE
    Stop-MachineFleet -ComputerName "WS01","WS02" -Credential $adminCred
    Shut down two machines.

.EXAMPLE
    Get-ADComputer -Filter * -SearchBase "OU=Labs,DC=contoso,DC=com" |
        Select-Object -ExpandProperty Name |
        Stop-MachineFleet -Credential $adminCred -SuspendBitLocker
    Shut down all lab computers, suspending BitLocker so they can be powered back
    on remotely via Start-MachineFleet without manual PIN entry.

.NOTES
    Requires WinRM on target machines and local admin rights.
    BitLocker suspension uses -RebootCount 1 — protectors re-enable automatically
    after the next boot, so no manual re-enabling is needed.
#>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [PSCredential]$Credential,
        [switch]$SuspendBitLocker
    )

    process {
        $invokeParams = @{ ComputerName = $ComputerName; ErrorAction = 'SilentlyContinue' }
        if ($Credential) { $invokeParams['Credential'] = $Credential }

        if (-not $PSCmdlet.ShouldProcess($ComputerName, "Shutdown")) { return }

        Invoke-Command @invokeParams -ScriptBlock {
            if ($using:SuspendBitLocker) {
                $blVol = Get-BitLockerVolume | Where-Object { $_.VolumeType -eq 'OperatingSystem' }
                if ($blVol.ProtectionStatus -eq 'On') {
                    Suspend-BitLocker -MountPoint $blVol.MountPoint -RebootCount 1 | Out-Null
                    Write-Output "$env:COMPUTERNAME: BitLocker suspended for one reboot"
                }
            }
            Stop-Computer -Force
        }
    }
}
