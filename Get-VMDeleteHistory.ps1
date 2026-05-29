<#PSScriptInfo
.VERSION 1.0.0
.GUID 62fd99cb-5129-47b4-ae95-8bdf31d829dc
.AUTHOR William Lam
.COMPANYNAME VMware
.COPYRIGHT Copyright 2021, William Lam
.TAGS VMware VM Deleted
.PROJECTURI https://github.com/lamw/vghetto-scripts/blob/master/powershell/VmDeleteHistory.ps1
.DESCRIPTION Retrieves VM deletion history from vCenter event logs.
#>
function Get-VMDeleteHistory {
<#
.SYNOPSIS
    Returns a history of deleted virtual machines from the vCenter event log.

.DESCRIPTION
    Queries the vCenter event log (requires an active Connect-VIServer session) for
    TaskEvents where the task was "Delete virtual machine", and returns the VM name,
    the user who deleted it, and the timestamp of the deletion.

    Useful for auditing unplanned VM deletions or confirming when a decommission
    was actually carried out.

    Original author: William Lam (VMware) — https://www.williamlam.com
    Source: https://github.com/lamw/vghetto-scripts/blob/master/powershell/VmDeleteHistory.ps1

.PARAMETER MaxSamples
    Maximum number of vCenter events to retrieve and search through. Default: 500.
    Increase if your environment generates high event volume and deletions may be missed.

.EXAMPLE
    Connect-VIServer -Server "vcenter.contoso.com"
    Get-VMDeleteHistory
    Returns up to 500 recent VM deletion events.

.EXAMPLE
    Get-VMDeleteHistory -MaxSamples 2000 | Where-Object User -eq "jsmith@contoso.com"
    Find all VMs deleted by a specific user in the last 2000 events.

.EXAMPLE
    Get-VMDeleteHistory | Export-Csv -Path "vm-deletions.csv" -NoTypeInformation
    Export deletion history to CSV for auditing.

.NOTES
    Requires VMware PowerCLI and an active Connect-VIServer session.
#>
    param(
        [int]$MaxSamples = 500
    )

    Get-VIEvent -MaxSamples $MaxSamples -Types Info |
        Where-Object { $_.GetType().Name -eq "TaskEvent" -and $_.FullFormattedMessage -eq "Task: Delete virtual machine" } |
        ForEach-Object {
            [pscustomobject]@{
                VM   = $_.Vm.Name
                User = $_.UserName
                Date = $_.CreatedTime
            }
        }
}
