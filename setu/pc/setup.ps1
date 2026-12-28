# setup.ps1: puts Setu on this PC, gets the key from the phone over the cable, and starts it now and with Windows.
# The phone is connected by cable and unlocked, with the Setu package installed. In a terminal of your own:
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1
#   powershell -NoProfile -ExecutionPolicy Bypass -File setup.ps1 -Remove     takes it off this PC again (screenshots stay)
param([string]$Folder = (Join-Path $env:USERPROFILE 'Setu'), [string]$Phone = 'iphone-root', [switch]$Remove)
$ErrorActionPreference = 'Stop'
$exe = Join-Path $Folder 'Setu.exe'
$run = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'

function Stop-Setu { Get-Process Setu -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe } | ForEach-Object { Stop-Process -Id $_.Id; $_.WaitForExit(5000) | Out-Null } }

if ($Remove) {
    Stop-Setu
    Remove-ItemProperty $run Setu -ErrorAction SilentlyContinue
    foreach ($f in 'Setu.exe', 'key.bin', 'setu.ini', 'setu.log', 'setu.old.log') { Remove-Item (Join-Path $Folder $f) -ErrorAction SilentlyContinue }
    if ((Test-Path $Folder) -and -not (Get-ChildItem $Folder -Force)) { Remove-Item $Folder }
    'Setu is off this PC.'
    return
}

# the key first: without it nothing is changed here
$hex = & ssh -o BatchMode=yes -o ConnectTimeout=20 $Phone '/usr/libexec/setud key' | Select-Object -Last 1
if ("$hex" -notmatch '^[0-9a-f]{64}$') { throw 'The phone did not hand over a key. Is it connected and unlocked, with Setu installed?' }
Stop-Setu
& (Join-Path $PSScriptRoot 'build.ps1') $Folder
$key = [byte[]]::new(32)
for ($i = 0; $i -lt 32; $i++) { $key[$i] = [Convert]::ToByte($hex.Substring(2 * $i, 2), 16) }
Add-Type -AssemblyName System.Security
[IO.File]::WriteAllBytes((Join-Path $Folder 'key.bin'), [Security.Cryptography.ProtectedData]::Protect($key, $null, 'CurrentUser'))
'The key is saved, readable only for this Windows user.'

New-ItemProperty $run -Name Setu -Value "`"$exe`"" -Force | Out-Null
$log = Join-Path $Folder 'setu.log'
$was = if (Test-Path $log) { @(Get-Content $log).Count } else { 0 }
Start-Process $exe
for ($i = 0; $i -lt 40; $i++) {
    Start-Sleep -Milliseconds 500
    $new = if (Test-Path $log) { @(Get-Content $log | Select-Object -Skip $was) } else { @() }
    if ($new -match ' connected ') { "Setu is running and connected: $(($new -match ' connected ')[-1].Substring(20))"; return }
}
'Setu is running but not connected yet. Its icon is next to the clock.'
