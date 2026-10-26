# Convert YOUR signing files for protected Codemagic variables. No values printed.
param(
    [Parameter(Mandatory=$true)][string]$Certificate,
    [Parameter(Mandatory=$true)][string]$ProfilesDirectory
)
$ErrorActionPreference = 'Stop'
$eliteRoot = Split-Path -Parent $PSScriptRoot
$eliteOutput = Join-Path $eliteRoot 'elite-private\upload'
if (Test-Path -LiteralPath $eliteOutput) {
    throw 'elite-private/upload already exists. Preserve or remove its previous contents before retrying.'
}
$eliteCertificate = (Resolve-Path -LiteralPath $Certificate).Path
$eliteProfilesPath = (Resolve-Path -LiteralPath $ProfilesDirectory).Path
$eliteProfiles = @(Get-ChildItem -LiteralPath $eliteProfilesPath -File -Filter '*.mobileprovision')
if ($eliteProfiles.Count -notin @(7, 8)) { throw 'Expected 7 iOS profiles (8 when embedding the optional Watch app).' }
New-Item -ItemType Directory -Path $eliteOutput -Force | Out-Null
$eliteZip = Join-Path $eliteOutput 'profiles.zip'
Compress-Archive -LiteralPath $eliteProfiles.FullName -DestinationPath $eliteZip
$eliteUtf8 = [Text.UTF8Encoding]::new($false)
[IO.File]::WriteAllText((Join-Path $eliteOutput 'ELITE_P12_BASE64.txt'), [Convert]::ToBase64String([IO.File]::ReadAllBytes($eliteCertificate)), $eliteUtf8)
[IO.File]::WriteAllText((Join-Path $eliteOutput 'ELITE_PROFILES_ZIP_BASE64.txt'), [Convert]::ToBase64String([IO.File]::ReadAllBytes($eliteZip)), $eliteUtf8)
Write-Host "Private upload files written to $eliteOutput. Copy their contents only into protected Codemagic variables; never commit or share them."
