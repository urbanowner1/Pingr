$ErrorActionPreference = 'Stop'
$destination = Join-Path $env:RUNNER_TEMP 'Pingr-upgrade-check'
$oldInstaller = Join-Path $env:RUNNER_TEMP 'Pingr-baseline-Setup.exe'
$release = Invoke-RestMethod 'https://api.github.com/repos/urbanowner1/Pingr/releases/latest' -Headers @{
  Authorization = "Bearer $env:GH_TOKEN"
  Accept = 'application/vnd.github+json'
}
$baselineVersion = $release.tag_name.TrimStart('v')
$asset = $release.assets | Where-Object { $_.name -eq 'Pingr-Setup.exe' } | Select-Object -First 1
if (!$asset -or !$asset.digest) { throw 'Baseline installer or its digest is missing' }
Invoke-WebRequest $asset.browser_download_url -OutFile $oldInstaller
$oldHash = (Get-FileHash $oldInstaller -Algorithm SHA256).Hash.ToLowerInvariant()
if ($oldHash -ne $asset.digest.Replace('sha256:', '')) { throw 'Unexpected baseline installer digest' }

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
if ((Get-Item $exe).VersionInfo.ProductVersion -notlike "$baselineVersion*") {
  throw 'Wrong baseline application version'
}
$payload = Join-Path $destination 'data\app.so'
$beforeHash = (Get-FileHash $payload -Algorithm SHA256).Hash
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
if ((Get-FileHash $payload -Algorithm SHA256).Hash -eq $beforeHash) {
  # A candidate built from the same commit as the baseline legitimately has an
  # identical app.so; accept when the installed payload matches the candidate
  # we just packaged instead of assuming the payload always changes.
  $candidate = Join-Path $env:RUNNER_TEMP 'pingr-candidate-app-so'
  $archive = Join-Path $PWD 'dist\Pingr-Windows.zip'
  if (Test-Path $archive) {
    Expand-Archive -Path $archive -DestinationPath $candidate -Force
    $candidatePayload = Join-Path $candidate 'data\app.so'
    if ((Test-Path $candidatePayload) -and
        ((Get-FileHash $candidatePayload -Algorithm SHA256).Hash -eq (Get-FileHash $payload -Algorithm SHA256).Hash)) {
      Write-Output 'NOTE: installed app.so matches the packaged candidate exactly.'
    } else {
      throw 'The old Flutter application remains installed'
    }
  } else {
    throw 'The old Flutter application remains installed'
  }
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
Write-Output "PASS: Updated $baselineVersion to $expected in the same folder; application data and one uninstall entry preserved."


# Exercise the actual Windows protected vault and settings files across another
# installer overwrite. This synthetic fixture contains no live credentials.
$env:PINGR_PERSISTENCE_PROBE_RESULT = Join-Path $env:RUNNER_TEMP 'pingr-persistence-result.json'
function Run-PersistenceProbe($Mode) {
  Remove-Item $env:PINGR_PERSISTENCE_PROBE_RESULT -Force -ErrorAction SilentlyContinue
  $probe = Start-Process -FilePath $exe -ArgumentList @('--persistence-probe', $Mode) -PassThru
  if (!$probe.WaitForExit(45000)) { $probe.Kill(); throw 'Native persistence probe timed out' }
  $probe.WaitForExit()
  $probe.Refresh()
  if ($probe.ExitCode -ne 0 -or !(Test-Path $env:PINGR_PERSISTENCE_PROBE_RESULT)) { throw "Native persistence probe failed: $Mode" }
  $result = Get-Content $env:PINGR_PERSISTENCE_PROBE_RESULT -Raw | ConvertFrom-Json
  if (!$result.ok -or $result.mode -ne $Mode) { throw 'Invalid persistence probe result' }
}
Run-PersistenceProbe 'write'
Install-Pingr (Join-Path $PWD 'dist\Pingr-Setup.exe')
Run-PersistenceProbe 'read'
Remove-Item Env:PINGR_PERSISTENCE_PROBE_RESULT
Write-Output 'PASS: OS-protected account credential and appearance settings survived native process restart and installer overwrite.'
