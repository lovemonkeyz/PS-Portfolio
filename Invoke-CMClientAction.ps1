function Invoke-CMClientAction {
<#
.SYNOPSIS
    Triggers one or more ConfigMgr/SCCM client actions on remote computers.

.DESCRIPTION
    Fires SCCM client schedule actions via WMI (root\ccm SMS_Client.TriggerSchedule)
    on one or more remote computers. Accepts pipeline input and an optional credential.

    Available actions and their common use cases:
      MachinePolicy             - Force client to retrieve and evaluate machine policy
      UserPolicy                - Force client to retrieve and evaluate user policy
      HardwareInventory         - Collect hardware inventory immediately
      SoftwareInventory         - Collect software inventory immediately
      DiscoveryData             - Send discovery data record to management point
      SoftwareUpdatesScan       - Run software updates scan cycle (detect pending updates)
      SoftwareUpdatesDeployment - Evaluate and trigger software update deployments
      ApplicationDeployment     - Re-evaluate application deployment policy
      StandardBundle            - Runs MachinePolicy + SoftwareUpdatesScan +
                                  SoftwareUpdatesDeployment in sequence (most common
                                  patching workflow trigger)
      All                       - Fires all available schedule actions

.PARAMETER ComputerName
    One or more target computers. Accepts pipeline input.

.PARAMETER Action
    One or more named actions, or a preset. Default: StandardBundle.

.PARAMETER WaitBetweenActionsMinutes
    Minutes to wait between each action when multiple are specified. Default: 0.

.PARAMETER Credential
    Optional credential for the Invoke-Command connection.

.EXAMPLE
    Invoke-CMClientAction -ComputerName "PC01"
    Runs the StandardBundle (MachinePolicy + UpdatesScan + UpdatesDeployment) on PC01.

.EXAMPLE
    "PC01","PC02","PC03" | Invoke-CMClientAction -Action SoftwareUpdatesScan
    Triggers a software updates scan on three machines.

.EXAMPLE
    Invoke-CMClientAction -ComputerName "PC01" -Action StandardBundle -WaitBetweenActionsMinutes 5
    Runs the standard patching bundle with 5-minute waits between each action.

.EXAMPLE
    Get-ADComputer -Filter * -SearchBase "OU=Desktops,DC=contoso,DC=com" |
        Select-Object -ExpandProperty Name |
        Invoke-CMClientAction -Action MachinePolicy, SoftwareUpdatesScan
    Run two specific actions against all desktops from AD.

.NOTES
    Requires WinRM on targets and the SCCM/ConfigMgr client installed.
    Consolidated from All-SCCM-Actions.ps1, Start-CCMActions.ps1, and
    SCCMClientActions.ps1 (original by The SavvyTech,
    https://gallery.technet.microsoft.com/Start-SCCM-Client-Actions-d3d84c3c).
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [ValidateSet(
            'MachinePolicy', 'UserPolicy',
            'HardwareInventory', 'SoftwareInventory', 'DiscoveryData',
            'SoftwareUpdatesScan', 'SoftwareUpdatesDeployment',
            'ApplicationDeployment', 'StandardBundle', 'All'
        )]
        [string[]]$Action = 'StandardBundle',

        [int]$WaitBetweenActionsMinutes = 0,
        [PSCredential]$Credential
    )

    begin {
        $guidMap = @{
            MachinePolicy             = '{00000000-0000-0000-0000-000000000021}'
            UserPolicy                = '{00000000-0000-0000-0000-000000000026}'
            HardwareInventory         = '{00000000-0000-0000-0000-000000000001}'
            SoftwareInventory         = '{00000000-0000-0000-0000-000000000002}'
            DiscoveryData             = '{00000000-0000-0000-0000-000000000003}'
            SoftwareUpdatesScan       = '{00000000-0000-0000-0000-000000000113}'
            SoftwareUpdatesDeployment = '{00000000-0000-0000-0000-000000000108}'
            ApplicationDeployment     = '{00000000-0000-0000-0000-000000000121}'
        }

        $allGuids = @(
            '{00000000-0000-0000-0000-000000000001}','{00000000-0000-0000-0000-000000000002}',
            '{00000000-0000-0000-0000-000000000003}','{00000000-0000-0000-0000-000000000010}',
            '{00000000-0000-0000-0000-000000000011}','{00000000-0000-0000-0000-000000000021}',
            '{00000000-0000-0000-0000-000000000022}','{00000000-0000-0000-0000-000000000026}',
            '{00000000-0000-0000-0000-000000000027}','{00000000-0000-0000-0000-000000000031}',
            '{00000000-0000-0000-0000-000000000037}','{00000000-0000-0000-0000-000000000101}',
            '{00000000-0000-0000-0000-000000000102}','{00000000-0000-0000-0000-000000000103}',
            '{00000000-0000-0000-0000-000000000108}','{00000000-0000-0000-0000-000000000113}',
            '{00000000-0000-0000-0000-000000000114}','{00000000-0000-0000-0000-000000000121}',
            '{00000000-0000-0000-0000-000000000122}','{00000000-0000-0000-0000-000000000123}'
        )

        $bundleGuids = @(
            $guidMap['MachinePolicy'],
            $guidMap['SoftwareUpdatesScan'],
            $guidMap['SoftwareUpdatesDeployment']
        )

        $resolvedGuids = switch ($Action) {
            'All'            { $allGuids; break }
            'StandardBundle' { $bundleGuids; break }
            default {
                $Action | ForEach-Object {
                    if ($guidMap.ContainsKey($_)) { $guidMap[$_] }
                }
            }
        }

        $invokeParams = @{ ErrorAction = 'SilentlyContinue' }
        if ($Credential) { $invokeParams['Credential'] = $Credential }
    }

    process {
        $invokeParams['ComputerName'] = $ComputerName

        Invoke-Command @invokeParams -ScriptBlock {
            $wait = $using:WaitBetweenActionsMinutes
            foreach ($guid in $using:resolvedGuids) {
                try {
                    Invoke-WmiMethod -Namespace root\ccm -Class sms_client -Name TriggerSchedule -ArgumentList $guid -ErrorAction Stop | Out-Null
                    Write-Verbose "$env:COMPUTERNAME: triggered $guid"
                    if ($wait -gt 0) { Start-Sleep -Seconds ($wait * 60) }
                }
                catch {
                    Write-Warning "$env:COMPUTERNAME: failed to trigger $guid — $_"
                }
            }
            Write-Output "$env:COMPUTERNAME: done"
        }
    }
}
