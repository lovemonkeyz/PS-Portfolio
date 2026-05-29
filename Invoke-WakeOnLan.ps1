function Invoke-WakeOnLan
{
<#
.SYNOPSIS
    Sends a Wake-on-LAN magic packet to one or more MAC addresses.

.DESCRIPTION
    Broadcasts a standard 102-byte WoL magic packet over UDP port 4000 to the network
    broadcast address for each MAC address provided. Accepts pipeline input and handles
    multiple addresses per call. Properly disposes the UDP socket on completion.

.PARAMETER MacAddress
    One or more MAC addresses to wake. Accepts colon or hyphen separators.
    Must match the pattern: XX:XX:XX:XX:XX:XX or XX-XX-XX-XX-XX-XX (hex, uppercase).

.EXAMPLE
    Invoke-WakeOnLan -MacAddress "AA:BB:CC:DD:EE:FF"
    Sends a magic packet to a single machine.

.EXAMPLE
    "AA:BB:CC:DD:EE:FF", "11:22:33:44:55:66" | Invoke-WakeOnLan
    Sends packets to multiple machines via the pipeline.

.EXAMPLE
    Import-Csv computers.csv | Select-Object -ExpandProperty MacAddress | Invoke-WakeOnLan
    Wake machines from a CSV list.

.NOTES
    Requires the target machine to have Wake-on-LAN enabled in BIOS/UEFI and the NIC.
    Only works reliably on the local subnet unless your router forwards directed broadcasts.
#>
  param
  (
    # one or more MACAddresses
    [Parameter(Mandatory,ValueFromPipeline,ValueFromPipelineByPropertyName)]
    # mac address must be a following this regex pattern:
    [ValidatePattern('^([0-9A-F]{2}[:-]){5}([0-9A-F]{2})$')]
    [string[]]
    $MacAddress 
  )
 
  begin
  {
    # instantiate a UDP client:
    $UDPclient = [System.Net.Sockets.UdpClient]::new()
  }
  process
  {
    foreach($currentMacAddress in $MacAddress)
    {
      try {
        
        # get byte array from mac address:
        $mac = $currentMacAddress -split '[:-]' |
          # convert the hex number into byte:
          ForEach-Object {
            [System.Convert]::ToByte($_, 16)
          }
 
        #region compose the "magic packet"
        
        # create a byte array with 102 bytes initialized to 255 each:
        $packet = [byte[]](,0xFF * 102)
        
        # leave the first 6 bytes untouched, and
        # repeat the target mac address bytes in bytes 7 through 102:
        6..101 | Foreach-Object { 
          # $_ is indexing in the byte array,
          # $_ % 6 produces repeating indices between 0 and 5
          # (modulo operator)
          $packet[$_] = $mac[($_ % 6)]
        }
        
        #endregion
        
        # connect to port 400 on broadcast address:
        $UDPclient.Connect(([System.Net.IPAddress]::Broadcast),4000)
        
        # send the magic packet to the broadcast address:
        $null = $UDPclient.Send($packet, $packet.Length)
        Write-Verbose "sent magic packet to $currentMacAddress..."
      }
      catch 
      {
        Write-Warning "Unable to send ${mac}: $_"
      }
    }
  }
  end
  {
    # release the UDF client and free its memory:
    $UDPclient.Close()
    $UDPclient.Dispose()
  }
}