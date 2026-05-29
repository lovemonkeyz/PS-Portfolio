function Get-InstalledPrinters {
<#
.SYNOPSIS
    Lists all network printers installed across all user profiles on a computer.

.DESCRIPTION
    Connects to the target computer via Invoke-Command and reads
    HKEY_USERS\*\Printers\Connections for every non-system user hive,
    returning the printer UNC paths as structured objects.
    Useful for auditing which printers are mapped per machine before
    decommissioning, migrating, or troubleshooting print issues.

.PARAMETER ComputerName
    The target computer. Defaults to localhost.

.EXAMPLE
    Get-InstalledPrinters
    Lists all mapped printers on the local machine.

.EXAMPLE
    Get-InstalledPrinters -ComputerName "PC01"
    Lists all mapped printers on PC01.

.EXAMPLE
    "PC01","PC02","PC03" | ForEach-Object { Get-InstalledPrinters -ComputerName $_ } | Export-Csv printers.csv -NoTypeInformation
    Audit printers across multiple machines and export to CSV.
#>
    param(
        [string]$ComputerName = "localhost"
    )

    Invoke-Command -ComputerName $ComputerName -ScriptBlock {
        Get-ChildItem Registry::\HKEY_Users |
            Where-Object { $_.PSChildName -notmatch '\.DEFAULT|S-1-5-18|S-1-5-19|S-1-5-20|_Classes' } |
            Select-Object -ExpandProperty PSChildName |
            ForEach-Object {
                $sid = $_
                Get-ChildItem "Registry::\HKEY_Users\$sid\Printers\Connections" -Recurse -ErrorAction SilentlyContinue |
                    Select-Object -ExpandProperty Name |
                    ForEach-Object {
                        [pscustomobject]@{
                            ComputerName = $env:COMPUTERNAME
                            PrinterPath  = $_ -replace 'HKEY_USERS\\.+?\\Printers\\Connections\\', '' -replace ',', '\'
                        }
                    }
            }
    }
}
