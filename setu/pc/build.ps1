# build.ps1 [folder]: compiles Setu.exe with the C# compiler that comes with Windows.
param([string]$Out = (Join-Path $PSScriptRoot 'out'))
$ErrorActionPreference = 'Stop'
$csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
New-Item -ItemType Directory -Force $Out | Out-Null
& $csc /nologo /target:winexe /optimize+ /warn:4 /warnaserror+ "/out:$Out\Setu.exe" /r:System.Security.dll /r:System.Web.Extensions.dll /r:System.Windows.Forms.dll /r:System.Drawing.dll "$PSScriptRoot\Setu.cs" "$PSScriptRoot\SetuWire.cs"
if ($LASTEXITCODE -ne 0) { throw "csc failed ($LASTEXITCODE)" }
Get-Item "$Out\Setu.exe" | ForEach-Object { "{0}, {1:N0} bytes" -f $_.FullName, $_.Length }
