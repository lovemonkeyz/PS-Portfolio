<#
.SYNOPSIS
    Replaces the default PowerShell prompt with a feature-rich two-line prompt.

.DESCRIPTION
    Dot-source this file in your $PROFILE to activate the custom prompt. It provides:

    Line 1 — Identity:   DOMAIN\username @ COMPUTERNAME, username coloured red if
                         running as Administrator, green otherwise.
    Line 2 — Left side:  4-digit history ID and current folder name on a coloured
                         background using block-character separators.
             Right side: Last command's execution time and current time, right-aligned
                         to the terminal width. Execution time background turns red if
                         the last command failed, green if it succeeded.
    Prompt character:    "PS7 >" or "PS5 >" depending on the PowerShell version.

    Also defines Test-Admin as a reusable helper that returns $true when the current
    session is running with Administrator privileges.

.EXAMPLE
    . "$HOME\Scripts\Custom-Prompt.ps1"
    Add this line to your $PROFILE to load the prompt automatically on every session.

.EXAMPLE
    # In $PROFILE:
    if (Test-Path "$HOME\Scripts\Custom-Prompt.ps1") { . "$HOME\Scripts\Custom-Prompt.ps1" }

.NOTES
    Requires a terminal with Unicode block-character support (Windows Terminal, VS Code
    integrated terminal). May look wrong in the legacy conhost.exe (cmd.exe window).
    Right-alignment uses ANSI escape sequences, so $TERM must support them.
#>
#####################################
# A nicer prompt than the default one
#####################################

# Fall back to more common rectangles that work with the fore/background collors and creates some spacing.
$leftArrow = [char]0x2590
$rightArrow = [char]0x258c

$psVersion = if ($isWindows) { "PS7" } else { "PS5" } # QnD version check...

function global:prompt {
    $errorColor = if ($?) { "DarkGreen" } else { "DarkRed" }

    Write-Host # empyt line

    # Set color
    if (Test-Admin)	{ $fgcolor = "red" } else { $fgcolor = "green" }

    # Domain\User @ Computer
    Write-Host ($env:USERDNSDOMAIN + "\") -NoNewLine -ForegroundColor blue
    Write-Host ($env:USERNAME) -NoNewLine -ForegroundColor $fgcolor
    Write-Host (" @ " + $env:COMPUTERNAME) -NoNewLine -ForegroundColor gray

    Write-Host # line break

    # Set up left side
    $historyID = "{0}" -f $('{0:d4}' -f $MyInvocation.HistoryId)
    $currentFolder = "{0}" -f $(Split-Path -Path (Get-Location) -Leaf)

    # Set up right side
    $executionTime = "{0}" -f $(if (@(get-history).Count -gt 0) { (get-history)[-1] | ForEach-Object { "{0:c}" -f (new-timespan $_.StartExecutionTime $_.EndExecutionTime) } }else { '00:00:00.0000000' })
    $dateTime = "{0}" -f $(get-date -format "HH:mm:ss")
    
    $rightLength = $executionTime.Length + $dateTime.Length + 2

    # Calculate offset
    #$offset = $global:host.UI.RawUI.BufferSize.Width - $rightLength - $leftLength
    
    # or calculate direct position
    $rightPosition = $global:host.UI.RawUI.BufferSize.Width - $rightLength
    $setPosition = [char]27 + "[${rightPosition}G"

    # Print left side
    Write-Host $historyID -NoNewLine -ForegroundColor Black -BackgroundColor Cyan
    Write-Host $rightArrow -NoNewline -ForegroundColor Cyan -BackgroundColor Blue

    Write-Host $currentFolder -NoNewLine -ForegroundColor Black -BackgroundColor Blue
    Write-Host $rightArrow -NoNewline -ForegroundColor Blue -BackgroundColor Black
    
    # Print offset
    #Write-Host (" " * $offset) -NoNewLine
    # or direct position
    Write-Host $setPosition -NoNewline
    
    # Print right side
    Write-Host $leftArrow -NoNewline -ForegroundColor $errorColor -BackgroundColor Black
    Write-Host $executionTime -NoNewLine -ForegroundColor Black -BackgroundColor $errorColor
    Write-Host $leftArrow -NoNewline -ForegroundColor Black -BackgroundColor $errorColor
    Write-Host $dateTime -NoNewLine -ForegroundColor Gray  -BackgroundColor Black

    Write-Host # Line break


    # The final prompt
    Write-Host "$psVersion " -nonewline -ForegroundColor Magenta
    Write-Host ">" -nonewline -foregroundcolor green

    # prompt() need to return a string, which is printed, so give us some space.
    return " "
}	


function Test-Admin {
    $currentPrincipal = New-Object Security.Principal.WindowsPrincipal( [Security.Principal.WindowsIdentity]::GetCurrent() )
    return $currentPrincipal.IsInRole( [Security.Principal.WindowsBuiltInRole]::Administrator )
}