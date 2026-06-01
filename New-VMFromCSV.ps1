function New-VMFromCSV {
<#
.SYNOPSIS
    Bulk-creates vSphere virtual machines from a CSV file using a template.

.DESCRIPTION
    Reads a CSV with VM specifications and creates each VM from the specified template,
    placing it in the given inventory folder and optionally setting CPU, RAM, and
    backup annotations on each VM after creation.

    CSV format (headers): VMName, Cluster, Template, CPU, RAM, Network, BackupClass, BackupType
    All columns except VMName are optional — omitted columns keep the template defaults.

    Supports -WhatIf to preview what would be created without making changes.

.PARAMETER CsvPath
    Path to the CSV file containing VM specifications.

.PARAMETER InventoryFolder
    vCenter inventory folder to place the new VMs in.
    Uses Get-Folder — pass the folder name as it appears in vCenter.

.PARAMETER EnableBackupAnnotations
    If specified, sets VM_Backup, VM_Backup_Type, and Backup_Class custom annotations
    on each VM using values from the BackupType and BackupClass CSV columns.
    Leave unset if your environment does not use these custom attributes.

.EXAMPLE
    New-VMFromCSV -CsvPath .\vms.csv -InventoryFolder "Servers"
    Create all VMs defined in vms.csv in the Servers folder.

.EXAMPLE
    New-VMFromCSV -CsvPath .\vms.csv -InventoryFolder "DevOps" -EnableBackupAnnotations -WhatIf
    Preview what would be created without making changes.

.NOTES
    Requires VMware PowerCLI and an active Connect-VIServer session.
    CSV must have at minimum a VMName column. Template must exist in vCenter.

    Example CSV:
    VMName,Cluster,Template,CPU,RAM,Network,BackupClass,BackupType
    WEB01,PROD-CLUSTER01,Win2022-Template,4,8,VLAN100,Bronze,vadp
    DB01,PROD-CLUSTER01,Win2022-Template,8,32,VLAN200,Gold,vadp
#>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory)]
        [string]$CsvPath,

        [Parameter(Mandatory)]
        [string]$InventoryFolder,

        [switch]$EnableBackupAnnotations
    )

    $vms    = Import-Csv $CsvPath
    $folder = Get-Folder $InventoryFolder -ErrorAction Stop | Select-Object -First 1

    foreach ($vm in $vms) {
        if (-not $PSCmdlet.ShouldProcess($vm.VMName, "Create VM from template $($vm.Template)")) { continue }

        $newVMParams = @{
            Name         = $vm.VMName
            ResourcePool = $vm.Cluster
            Template     = $vm.Template
            Location     = $folder
        }
        if ($vm.Network) { $newVMParams['NetworkName'] = $vm.Network }

        $newVM = New-VM @newVMParams -ErrorAction Stop

        if ($vm.CPU -or $vm.RAM) {
            $setParams = @{ VM = $newVM }
            if ($vm.CPU) { $setParams['NumCPU']    = [int]$vm.CPU }
            if ($vm.RAM) { $setParams['MemoryGB']  = [int]$vm.RAM }
            Set-VM @setParams -Confirm:$false | Out-Null
        }

        if ($EnableBackupAnnotations) {
            $backupClass = if ($vm.BackupClass) { $vm.BackupClass } else { 'Bronze' }
            $backupType  = if ($vm.BackupType)  { $vm.BackupType  } else { 'vadp' }
            Set-Annotation -Entity $newVM -CustomAttribute 'VM_Backup'       -Value 'Yes'         -Confirm:$false | Out-Null
            Set-Annotation -Entity $newVM -CustomAttribute 'VM_Backup_Type'  -Value $backupType   -Confirm:$false | Out-Null
            Set-Annotation -Entity $newVM -CustomAttribute 'Backup_Class'    -Value $backupClass  -Confirm:$false | Out-Null
        }

        Write-Output "Created: $($vm.VMName)"
    }
}
