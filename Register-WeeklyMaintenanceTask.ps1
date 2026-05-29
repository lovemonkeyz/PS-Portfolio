function Register-WeeklyMaintenanceTask {
<#
.SYNOPSIS
    Deploys a weekly scheduled maintenance reboot to one or more computers.

.DESCRIPTION
    Registers a scheduled task on each target computer that runs weekly at the specified
    time. The task suspends BitLocker protectors for one reboot cycle before restarting,
    preventing the drive from locking and requiring manual PIN entry on boot.

    Useful for shared computers that need regular restarts outside of business hours —
    classrooms, kiosks, hot-desk pools, meeting room PCs, lab machines, etc.

    Runs as LOCALSERVICE so no credential is embedded in the task. Deploys via
    Invoke-Command (WinRM), so PSRemoting must be enabled on targets.

.PARAMETER ComputerName
    One or more target computer names. Accepts pipeline input.

.PARAMETER TaskFolder
    Scheduled Task folder to place the task under. Default: "IT Tasks".

.PARAMETER DayOfWeek
    Day of the week to run the task. Default: Saturday.

.PARAMETER Time
    Time of day to run the task. Default: "01:00" (1 AM).

.PARAMETER Credential
    Optional credential for the Invoke-Command connection.

.EXAMPLE
    Register-WeeklyMaintenanceTask -ComputerName "PC01","PC02"
    Deploys the task to PC01 and PC02 with defaults (Saturday 1 AM).

.EXAMPLE
    Get-ADComputer -Filter * -SearchBase "OU=Labs,DC=contoso,DC=com" |
        Select-Object -ExpandProperty Name |
        Register-WeeklyMaintenanceTask -DayOfWeek Sunday -Time "03:00"
    Deploys to all lab computers, running Sunday at 3 AM.

.NOTES
    Requires WinRM/PSRemoting enabled on targets.
    BitLocker suspension uses -RebootCount 1, so protectors re-enable automatically
    after the next boot without any additional steps.
#>
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, ValueFromPipeline, ValueFromPipelineByPropertyName)]
        [string[]]$ComputerName,

        [string]$TaskFolder           = "IT Tasks",
        [System.DayOfWeek]$DayOfWeek  = [System.DayOfWeek]::Saturday,
        [string]$Time                 = "01:00",
        [PSCredential]$Credential
    )

    process {
        $invokeParams = @{
            ComputerName = $ComputerName
            ErrorAction  = 'SilentlyContinue'
        }
        if ($Credential) { $invokeParams['Credential'] = $Credential }

        Invoke-Command @invokeParams -ScriptBlock {
            $actions = @(
                New-ScheduledTaskAction -Execute 'manage-bde.exe' -Argument '-protectors c: -disable -rebootcount 1'
                New-ScheduledTaskAction -Execute 'timeout.exe'    -Argument '/t 15'
                New-ScheduledTaskAction -Execute 'shutdown.exe'   -Argument '-r -t 0'
            )
            $trigger   = New-ScheduledTaskTrigger -Weekly -DaysOfWeek $using:DayOfWeek -At $using:Time
            $principal = New-ScheduledTaskPrincipal -UserId "LOCALSERVICE" -LogonType ServiceAccount
            $settings  = New-ScheduledTaskSettingsSet -ExecutionTimeLimit (New-TimeSpan -Minutes 10)

            Register-ScheduledTask `
                -TaskName    "Weekly Maintenance Reboot" `
                -TaskPath    "\$using:TaskFolder\" `
                -Action      $actions `
                -Trigger     $trigger `
                -Principal   $principal `
                -Settings    $settings `
                -Description "Suspends BitLocker and reboots on a weekly schedule for maintenance." `
                -Force
        }
    }
}
