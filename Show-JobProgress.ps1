function Show-JobProgress {
<#
.SYNOPSIS
    Relays Write-Progress output from background jobs to the calling console.

.DESCRIPTION
    PowerShell background jobs (Start-Job / Invoke-Command -AsJob) capture Write-Progress
    calls internally but do not display them. This function reads the progress records from
    each child job and replays them on the calling console using Write-Progress, giving you
    a live progress bar even for work running in the background.

    Call this in a loop while jobs are running to keep the progress display updated.

.PARAMETER Job
    One or more job objects returned by Start-Job or Invoke-Command -AsJob.
    Accepts pipeline input.

.PARAMETER FilterScript
    Optional scriptblock to filter which progress records are displayed. Receives each
    progress record and should return $true to display it or $false to suppress it.

.EXAMPLE
    $job = Start-Job { 1..100 | ForEach-Object { Write-Progress -Activity "Working" -PercentComplete $_; Start-Sleep -Milliseconds 50 } }
    while ($job.State -eq 'Running') { $job | Show-JobProgress; Start-Sleep 1 }
    Displays a live progress bar from a background job.

.EXAMPLE
    $jobs = Invoke-Command -ComputerName Server1, Server2 -AsJob { Write-Progress -Activity "Doing stuff" -PercentComplete 50 }
    while ($jobs.State -eq 'Running') { $jobs | Show-JobProgress; Start-Sleep 1 }
    Works with remote jobs started via Invoke-Command -AsJob.
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory,ValueFromPipeline)]
        [ValidateNotNullOrEmpty()]
        [System.Management.Automation.Job[]]
        $Job
        ,
        [Parameter()]
        [ValidateNotNullOrEmpty()]
        [scriptblock]
        $FilterScript
    )

    Process {
        $Job.ChildJobs | ForEach-Object {
            if (-not $_.Progress) {
                return
            }

            $LastProgress = $_.Progress
            if ($FilterScript) {
                $LastProgress = $LastProgress | Where-Object -FilterScript $FilterScript
            }

            $LastProgress | Group-Object -Property Activity,StatusDescription | ForEach-Object {
                $_.Group | Select-Object -Last 1

            } | ForEach-Object {
                $ProgressParams = @{}
                if ($_.Activity)          { $ProgressParams.Add('Activity',         $_.Activity) }
                if ($_.StatusDescription) { $ProgressParams.Add('Status',           $_.StatusDescription) }
                if ($_.CurrentOperation)  { $ProgressParams.Add('CurrentOperation', $_.CurrentOperation) }
                if ($_.ActivityId        -and $_.ActivityId        -gt -1)    { $ProgressParams.Add('Id',               $_.ActivityId) }
                if ($_.ParentActivityId  -and $_.ParentActivityId  -gt -1)    { $ProgressParams.Add('ParentId',         $_.ParentActivityId) }
                if ($_.PercentComplete   -and $_.PercentComplete   -gt -1)    { $ProgressParams.Add('PercentComplete',  $_.PercentComplete) }
                if ($_.SecondsRemaining  -and $_.SecondsRemaining  -gt -1)    { $ProgressParams.Add('SecondsRemaining', $_.SecondsRemaining) }

                Write-Progress @ProgressParams
            }
        }
    }
}