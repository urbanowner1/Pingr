$ErrorActionPreference = 'Stop'
$destination = Join-Path $env:RUNNER_TEMP 'Pingr-upgrade-check'
$oldInstaller = Join-Path $env:RUNNER_TEMP 'Pingr-1.2.0-Setup.exe'
Invoke-WebRequest 'https://github.com/urbanowner1/Pingr/releases/download/v1.2.0/Pingr-Setup.exe' -OutFile $oldInstaller
$oldHash = (Get-FileHash $oldInstaller -Algorithm SHA256).Hash.ToLowerInvariant()
if ($oldHash -ne '5760050e0e639910acd3329d8789fad8bfd97add46ddcb54f7997d3268eff708') {
  throw 'Unexpected baseline installer'
}

function Install-Pingr($Installer, $Directory = '') {
  $arguments = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/SP-')
  if ($Directory -ne '') { $arguments += "/DIR=`"$Directory`"" }
  $result = Start-Process -FilePath $Installer -ArgumentList $arguments -Wait -PassThru
  if ($result.ExitCode -ne 0) { throw "Installer exited with $($result.ExitCode)" }
}

# Exercise the real old installer, then update the same installation.
Install-Pingr $oldInstaller $destination
$exe = Join-Path $destination 'pingr.exe'
if (!(Test-Path $exe)) { throw 'Baseline installation is missing' }
if ((Get-Item $exe).VersionInfo.ProductVersion -notlike '1.2.0*') {
  throw 'Wrong baseline application version'
}
$beforeHash = (Get-FileHash $exe -Algorithm SHA256).Hash
$dataRoot = Join-Path $env:APPDATA 'dev.pingr\pingr'
New-Item $dataRoot -ItemType Directory -Force | Out-Null
$canary = Join-Path $dataRoot 'upgrade-check.txt'
[System.IO.File]::WriteAllText($canary, 'existing local profile data')

Install-Pingr (Join-Path $PWD 'dist\Pingr-Setup.exe')
$versionMatch = Select-String '^version: (.+)$' pubspec.yaml
$expected = ($versionMatch.Matches[0].Groups[1].Value -split '\+')[0]
if ((Get-Item $exe).VersionInfo.ProductVersion -notlike "$expected*") {
  throw 'Application executable was not updated'
}
if ((Get-FileHash $exe -Algorithm SHA256).Hash -eq $beforeHash) {
  throw 'The old executable remains installed'
}
$registry = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\Pingr.LocalMessenger_is1'
if ($registry.DisplayVersion -ne $expected) { throw 'Uninstall entry version was not updated' }
if ($registry.InstallLocation.TrimEnd('\') -ne $destination.TrimEnd('\')) {
  throw 'Installer created a different installation directory'
}
if ([System.IO.File]::ReadAllText($canary) -ne 'existing local profile data') {
  throw 'Installer changed application data'
}
$entries = @(Get-ChildItem 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall' |
  Where-Object { $_.PSChildName -eq 'Pingr.LocalMessenger_is1' })
if ($entries.Count -ne 1) { throw 'Duplicate application registration' }
Write-Output "PASS: Updated 1.2.0 to $expected in the same folder; application data and one uninstall entry preserved."
