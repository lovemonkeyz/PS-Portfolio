function Get-VMBackupStatus {
<#
.SYNOPSIS
    Audits vSphere VM backup configuration via custom attributes and reports
    whether each VM is correctly backed up according to its assigned class.

.DESCRIPTION
    Queries all VMs in a vCenter location and reads the following custom attributes
    (typically set by your backup solution — NetBackup, Veeam, etc.):
      VM_Backup       — whether backup is enabled ("Yes"/"No")
      VM_Backup_Type  — backup method (e.g. "vadp", "agent")
      Backup_Class    — tier/policy class (e.g. "Bronze", "Silver", "Gold")
      NB_LAST_BACKUP  — last backup result/timestamp (NetBackup format: date,server,class)

    Computes whether the last backup matches the assigned class and returns a
    structured report with power state, cluster, and backup status per VM.

    Useful for compliance audits, identifying VMs with incorrect backup policies,
    and reporting to storage/backup teams.

.PARAMETER Location
    vCenter location (datacenter, folder, or cluster name) to query.
    Uses Get-VM -Location, so accepts any valid inventory container.

.PARAMETER ClusterPattern
    Optional regex to filter VMs by their host cluster name.
    Example: "PROD-CLUSTER|DR-CLUSTER" to include only production/DR clusters.

.EXAMPLE
    Get-VMBackupStatus -Location "DataCenter01"
    Audit all VMs in DataCenter01.

.EXAMPLE
    Get-VMBackupStatus -Location "HQ" -ClusterPattern "PROD" |
        Where-Object { -not $_.CorrectBackup } |
        Export-Csv .\BackupMismatches.csv -NoTypeInformation
    Find VMs whose last backup class doesn't match their assigned backup class.

.EXAMPLE
    Get-VMBackupStatus -Location "HQ" |
        Where-Object { $_.VM_Backup -ne "Yes" -and $_.PowerState -eq "PoweredOn" } |
        Format-Table VMName, Cluster, Backup_Class -AutoSize
    Find powered-on VMs that have backup disabled.

.NOTES
    Requires VMware PowerCLI and an active Connect-VIServer session.
    Custom attribute names (VM_Backup, Backup_Class, etc.) must match what your
    backup solution uses — adjust the attribute keys if your environment differs.
    NB_LAST_BACKUP parsing assumes NetBackup format: "timestamp,server,policyclass".
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$Location,

        [string]$ClusterPattern = "."
    )

    Get-VM -Location $Location -ErrorAction Stop |
        Where-Object { $_.VMHost.Parent -match $ClusterPattern } |
        Select-Object Name, CustomFields, VMHost, PowerState |
        ForEach-Object -Parallel {
            $parent = $_.VMHost
            $cf     = $_.CustomFields
            $last   = ($cf | Where-Object { $_.Key -eq 'NB_LAST_BACKUP' }).Value

            [pscustomobject]@{
                VMName        = $_.Name
                PowerState    = $_.PowerState
                Cluster       = $parent.Parent
                VM_Backup     = ($cf | Where-Object { $_.Key -eq 'VM_Backup' }).Value
                VM_Backup_Type = ($cf | Where-Object { $_.Key -eq 'VM_Backup_Type' }).Value
                Backup_Class  = ($cf | Where-Object { $_.Key -eq 'Backup_Class' }).Value
                LastBackup    = $last
                LastBackupDate  = if ($last) { ($last -split ',')[0] } else { $null }
                LastBackupServer = if ($last) { ($last -split ',')[1] } else { $null }
                LastBackupClass  = if ($last) { ($last -split ',')[2] } else { $null }
                CorrectBackup = if ($last) {
                    ($last -split ',')[2] -match ($cf | Where-Object { $_.Key -eq 'Backup_Class' }).Value
                } else { $false }
            }
        } -ThrottleLimit 50
}
