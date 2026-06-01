[cmdletbinding()]
param()

foreach ($folder in @('internal', 'functions')) {
    $root = Join-Path -Path $PSScriptRoot -ChildPath $folder
    if (Test-Path -Path $root) {
        Get-ChildItem -Path $root -Filter '*.ps1' -Recurse |
            Where-Object { $_.Name -notlike '*.Tests.ps1' } |
            ForEach-Object { . $_.FullName }
    }
}

Export-ModuleMember -Function (Get-ChildItem -Path "$PSScriptRoot\functions\*.ps1").BaseName
