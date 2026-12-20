param(
  [Parameter(Mandatory = $true)]
  [string]$Version,
  [string]$OutputDir = "dist",
  [string]$Configuration = "Release",
  [Parameter(Mandatory = $true)]
  [string]$VcRedist
)

$ErrorActionPreference = "Stop"

$vcRedistPath = (Resolve-Path $VcRedist).Path
if ((Split-Path -Leaf $vcRedistPath) -ne "vc_redist.x64.exe") {
  throw "Expected vc_redist.x64.exe, got: $vcRedistPath"
}

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$appDir = (Resolve-Path (Join-Path $scriptDir "..\..")).Path
$releaseDir = Join-Path $appDir "build\windows\x64\runner\$Configuration"
if (-not (Test-Path $releaseDir)) {
  throw "Windows release directory not found: $releaseDir"
}

$outputPath = (New-Item -ItemType Directory -Force -Path $OutputDir).FullName

$isccCandidates = @(
  (Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe"),
  (Join-Path $env:ProgramFiles "Inno Setup 6\ISCC.exe")
)
$iscc = $isccCandidates | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $iscc) {
  throw "ISCC.exe not found; install Inno Setup 6 before building the installer"
}

& $iscc "/DAppVersion=$Version" "/DOutputDir=$outputPath" "/DSourceDir=$releaseDir" "/DVcRedist=$vcRedistPath" (Join-Path $scriptDir "wangputong.iss")
if ($LASTEXITCODE -ne 0) {
  throw "Inno Setup failed with exit code $LASTEXITCODE"
}

$setup = Join-Path $outputPath "wangputong-setup-$Version-x64.exe"
if (-not (Test-Path $setup)) {
  throw "Installer was not produced: $setup"
}

$hash = (Get-FileHash $setup -Algorithm SHA256).Hash.ToLower()
Write-Host "Built $setup (sha256: $hash)"
