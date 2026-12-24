# בונה את ChavrutaPhoneBridge.exe עם המהדר שמגיע עם Windows. נדרש רק Windows SDK, בשביל Windows.winmd.
param([string] $Output = (Join-Path $PSScriptRoot '..\dist'))
$ErrorActionPreference = 'Stop'
$out = Join-Path $Output 'phone'
New-Item -ItemType Directory -Force $out | Out-Null

$fw = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319"
$winmd = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\UnionMetadata\10.*\Windows.winmd" -ErrorAction SilentlyContinue |
    Sort-Object { [version]$_.Directory.Name } | Select-Object -Last 1
if (-not $winmd) { throw 'Windows SDK לא נמצא (Windows.winmd)' }
$facade = Get-ChildItem "$env:WINDIR\Microsoft.NET\assembly\GAC_MSIL\System.Runtime" -Recurse -Filter System.Runtime.dll | Select-Object -First 1

& "$fw\csc.exe" /nologo /optimize /utf8output /codepage:65001 /platform:x64 /target:winexe `
    "/out:$out\ChavrutaPhoneBridge.exe" `
    "/resource:$PSScriptRoot\AppxManifest.xml,AppxManifest.xml" "/resource:$PSScriptRoot\..\assets\icon-256.png,logo.png" `
    "/win32manifest:$PSScriptRoot\app.manifest" "/win32icon:$PSScriptRoot\..\assets\chavruta.ico" `
    "/r:$fw\System.Runtime.WindowsRuntime.dll" "/r:$($facade.FullName)" "/r:$($winmd.FullName)" `
    (Get-ChildItem $PSScriptRoot -Filter *.cs).FullName
if ($LASTEXITCODE -ne 0) { throw 'בניית גשר הטלפון נכשלה' }
Write-Host "נבנה: $out\ChavrutaPhoneBridge.exe"
