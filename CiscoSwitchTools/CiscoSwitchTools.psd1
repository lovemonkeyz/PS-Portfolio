@{
    RootModule        = 'CiscoSwitchTools.psm1'
    ModuleVersion     = '0.2.0'
    GUID              = 'c181bdf3-15da-4df5-9569-5c074dc35975'
    Author            = 'Linus Linusson, Fredric Douhane'
    Description       = 'Find which Cisco switch port a device is connected to, given its hostname or IP address. Requires Posh-SSH.'
    PowerShellVersion = '5.1'
    RequiredModules   = @('Posh-SSH')
    FunctionsToExport = @('Get-Port', 'Get-CiscoPortInfo', 'Get-CiscoSwitchOS')
    CmdletsToExport   = @()
    VariablesToExport = @()
    AliasesToExport   = @()
    PrivateData = @{
        PSData = @{
            Tags        = @('Cisco', 'Network', 'SSH', 'Switch', 'Port')
            ProjectUri  = ''
            ReleaseNotes = '0.2.0 — Renamed from MassiveNetworkTools. Replaced hardcoded core switch logic with -CoreSwitch parameter.'
        }
    }
}
