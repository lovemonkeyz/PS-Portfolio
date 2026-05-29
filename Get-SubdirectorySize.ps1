function Get-SubdirectorySize {
<#
.SYNOPSIS
    Reports the size of each subdirectory under a given path.

.DESCRIPTION
    Enumerates subdirectories up to the specified depth and calculates the total
    size of each by recursing all files within it. Results are displayed in
    Out-GridView for interactive sorting and filtering.

    Useful for quickly identifying what is consuming space in a shared folder,
    home directory share, or any directory tree.

.PARAMETER Path
    The root folder to scan. Defaults to the current directory.

.PARAMETER Depth
    How many levels of subdirectories to enumerate. Default: 1 (immediate children only).

.EXAMPLE
    Get-SubdirectorySize -Path "D:\Shares\HomeDirectories"
    Shows the size of each home directory folder.

.EXAMPLE
    Get-SubdirectorySize -Path "C:\Users" -Depth 2
    Shows sizes two levels deep under C:\Users.

.EXAMPLE
    Get-SubdirectorySize | Sort-Object SizeGB -Descending
    Scan the current directory and sort largest first.
#>
    param(
        [string]$Path = (Get-Location).Path,
        [int]$Depth   = 1
    )

    Get-ChildItem -Force $Path -Depth $Depth -ErrorAction SilentlyContinue |
        Where-Object { $_ -is [System.IO.DirectoryInfo] } |
        ForEach-Object {
            $size = Get-ChildItem -Recurse -Force $_.FullName -ErrorAction SilentlyContinue |
                Measure-Object -Property Length -Sum |
                Select-Object -ExpandProperty Sum

            [pscustomobject]@{
                FolderName = $_.FullName
                SizeGB     = [decimal]::Round($size / 1GB, 2)
                LastAccess = $_.LastAccessTime
                LastWrite  = $_.LastWriteTime
            }
        } | Out-GridView -Title "Subdirectory sizes under $Path"
}
