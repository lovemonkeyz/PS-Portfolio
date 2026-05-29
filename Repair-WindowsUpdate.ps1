function Repair-WindowsUpdate {
<#
.SYNOPSIS
    Fixes common Windows Update policy failures on remote computers.

.DESCRIPTION
    Targets two categories of WU failure that are caused by Group Policy corruption
    or registry misconfiguration:

    PolicyCorruption (default) — errors 0x8007000D, 0x80004005, 0x800703EE,
        0x80070005, 0x80244011, 0x80244010:
        Deletes C:\Windows\System32\GroupPolicy\Machine and the Group Policy History
        folder, then runs gpupdate /force.

    RegistryMisconfiguration — error 0x87d00692:
        Removes HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate,
        then runs gpupdate /force.

    Both — applies both fixes in sequence.

    Requires WinRM on targets and local admin rights.

.PARAMETER ComputerName
    One or more target computers. Accepts pipeline input.

.PARAMETER Fix
    Which fix to apply. Default: Both.
    PolicyCorruption, RegistryMisconfiguration, or Both.

.PARAMETER Credential
    Optional credential for the Invoke-Command connection.

.EXAMPLE
    Repair-WindowsUpdate -ComputerName "PC01","PC02"
    Applies both fixes to PC01 and PC02.

.EXAMPLE
    Repair-WindowsUpdate -ComputerName "PC01" -Fix PolicyCorruption
    Applies only the Group Policy folder cleanup.

.EXAMPLE
    Import-Csv .\WUErrors.csv |
        Where-Object ErrorCode -match "0x8007000D|0x80004005" |
        Select-Object -ExpandProperty HostName |
        Repair-WindowsUpdate -Fix PolicyCorruption
    Pipe computers from a filtered error export and apply the targeted fix.

.NOTES
    After running, affected machines should be rebooted to fully apply policy.
    Requires WinRM and local admin on target machines.
#>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [ValidateSet('PolicyCorruption', 'RegistryMisconfiguration', 'Both')]
        [string]$Fix = 'Both',

        [PSCredential]$Credential
    )

    process {
        $invokeParams = @{ ComputerName = $ComputerName; ErrorAction = 'SilentlyContinue' }
        if ($Credential) { $invokeParams['Credential'] = $Credential }

        if ($Fix -in 'PolicyCorruption', 'Both') {
            if ($PSCmdlet.ShouldProcess($ComputerName, "Delete GP folders and run gpupdate")) {
                Invoke-Command @invokeParams -ScriptBlock {
                    Remove-Item "C:\Windows\System32\GroupPolicy\Machine" -Recurse -Force -ErrorAction SilentlyContinue
                    Remove-Item "C:\ProgramData\Microsoft\Group Policy\History" -Recurse -Force -ErrorAction SilentlyContinue
                    gpupdate /force | Out-Null
                    Write-Output "$env:COMPUTERNAME: GP policy folders cleared and gpupdate run"
                }
            }
        }

        if ($Fix -in 'RegistryMisconfiguration', 'Both') {
            if ($PSCmdlet.ShouldProcess($ComputerName, "Delete WU registry key and run gpupdate")) {
                Invoke-Command @invokeParams -ScriptBlock {
                    $key = "HKLM:\SOFTWARE\Policies\Microsoft\Windows\WindowsUpdate"
                    if (Test-Path $key) {
                        Remove-Item $key -Recurse -Force
                        Write-Output "$env:COMPUTERNAME: WU registry key removed"
                    }
                    gpupdate /force | Out-Null
                    Write-Output "$env:COMPUTERNAME: gpupdate run"
                }
            }
        }
    }
}
