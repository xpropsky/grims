$clients = [ordered]@{
  'Grim Client' = @('auth.grimclient.p', 'grimclient.pl', 'eu.grimclient.')
  'RWD Client'  = @('RWD-Client', 'RWD Client', 'rwd_fakelag', 'rwd-spotify-media', 'rwd-spotify-lyrics', 'rwd-wallpaper/', 'class_113671_rwd', 'climb2.ogg_rwd', 'method_98341_rwd')
  'Wurst Client' = @('net/wurstclient', 'net.wurstclient', 'wurst.mixins.json', 'wurst.accesswidener', 'wurst:pipeline/', '$wurst$', 'assets/wurst/', 'Wurst Client ')
  'Vape' = @('com/sun/jna/z/Main')
  'Ventura Client' = @('Tecnessino/Retard/Ventura', 'Tecnessino.Retard.Ventura', 'TeamVentura')
  'DoomsDay'    = @('doomsdayclient.com', 'doomsdayclient.xyz', '--doomsdayargs=', 'com.doomsday:tweaker', 'com/doomsday/tweaker', 'DoomsDay loaded successfully')
}
$patterns = @($clients.Values | ForEach-Object { $_ })

Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class Mem {
  [StructLayout(LayoutKind.Sequential)]
  public struct MBI {
    public IntPtr BaseAddress, AllocationBase;
    public uint AllocationProtect, Align1;
    public IntPtr RegionSize;
    public uint State, Protect, Type, Align2;
  }
  [DllImport("kernel32.dll", SetLastError=true)]
  public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
  [DllImport("kernel32.dll")]
  public static extern IntPtr VirtualQueryEx(IntPtr h, IntPtr addr, out MBI info, IntPtr len);
  [DllImport("kernel32.dll")]
  public static extern bool ReadProcessMemory(IntPtr h, IntPtr addr, byte[] buf, IntPtr size, out IntPtr read);
  [DllImport("kernel32.dll")]
  public static extern bool CloseHandle(IntPtr h);
}
"@

if (-not [Environment]::Is64BitProcess) { Write-Host 'Uruchom 64-bitowy PowerShell.'; exit 1 }

$procs = Get-Process javaw, java -ErrorAction SilentlyContinue
if (-not $procs) { Write-Host 'Nie znaleziono procesu Minecrafta (javaw/java).'; exit 1 }

$latin1 = [Text.Encoding]::GetEncoding(28591)
$chunk = 4MB
$overlap = 256
$buf = New-Object byte[] ($chunk + $overlap)

foreach ($p in $procs) {
  Write-Host "`nSkanuje PID $($p.Id) ($($p.ProcessName))..."
  if ($p.StartTime) { Write-Host "Minecraft uruchomiony: $($p.StartTime)" }
  $cmd = (Get-CimInstance Win32_Process -Filter "ProcessId=$($p.Id)").CommandLine
  if ($cmd -match '--gameDir\s+(?:"([^"]+)"|(\S+))') { $dir = "$($matches[1])$($matches[2])" } else { $dir = "$env:APPDATA\.minecraft" }
  $mods = Join-Path $dir 'mods'
  if (Test-Path -LiteralPath $mods) {
    Write-Host "Folder mods: $mods"
    Write-Host "  zmiana zawartosci folderu: $((Get-Item -LiteralPath $mods -Force).LastWriteTime)"
    Get-ChildItem -LiteralPath $mods -Recurse -File -Force -ErrorAction SilentlyContinue |
      Sort-Object LastWriteTime -Descending | Select-Object -First 5 |
      ForEach-Object { Write-Host "  $($_.LastWriteTime)  $($_.Name)" }
  } else { Write-Host "Nie znaleziono folderu mods: $mods" }

  $h = [Mem]::OpenProcess(0x0410, $false, $p.Id)
  if ($h -eq [IntPtr]::Zero) { Write-Host 'Brak dostepu do procesu.'; continue }

  $found = @{}
  $mbi = New-Object Mem+MBI
  $size = [IntPtr][Runtime.InteropServices.Marshal]::SizeOf($mbi)
  [long]$addr = 0

  while ([Mem]::VirtualQueryEx($h, [IntPtr]$addr, [ref]$mbi, $size) -ne [IntPtr]::Zero) {
    [long]$base = $mbi.BaseAddress.ToInt64()
    [long]$len = $mbi.RegionSize.ToInt64()

    if ($mbi.State -eq 0x1000 -and -not ($mbi.Protect -band 0x101)) {
      for ([long]$off = 0; $off -lt $len; $off += $chunk) {
        $n = [Math]::Min([long]($chunk + $overlap), $len - $off)
        $read = [IntPtr]::Zero
        $ok = [Mem]::ReadProcessMemory($h, [IntPtr]($base + $off), $buf, [IntPtr]$n, [ref]$read)
        if (-not $ok) { continue }
        $text = $latin1.GetString($buf, 0, $read.ToInt32())
        foreach ($s in $patterns) {
          if ($found.ContainsKey($s)) { continue }
          $wide = ($s.ToCharArray() -join [string][char]0)
          foreach ($needle in @($s, $wide)) {
            $i = $text.IndexOf($needle, [StringComparison]::Ordinal)
            if ($i -ge 0) {
              $found[$s] = '0x{0:X}' -f ($base + $off + $i)
              break
            }
          }
        }
      }
    }
    $addr = $base + $len
  }
  [void][Mem]::CloseHandle($h)

  $p.Modules | Where-Object { $_.ModuleName -match 'grim|rwd|doomsday|wurst|ventura' } |
    ForEach-Object { Write-Host "PODEJRZANY MODUL: $($_.FileName)" -ForegroundColor Red }

  foreach ($name in $clients.Keys) {
    $list = $clients[$name]
    $hits = @($list | Where-Object { $found.ContainsKey($_) })
    if ($hits.Count) {
      Write-Host "`n${name}: znaleziono $($hits.Count)/$($list.Count)" -ForegroundColor Yellow
      $hits | ForEach-Object { Write-Host "  $_  @ $($found[$_])" }
    } else {
      Write-Host "`n${name}: nic nie znaleziono" -ForegroundColor Green
    }
  }
}
