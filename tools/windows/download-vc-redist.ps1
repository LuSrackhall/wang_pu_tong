param(
  [Parameter(Mandatory = $true)]
  [string]$Destination,
  [string]$Url = "https://aka.ms/vc14/vc_redist.x64.exe"
)

$ErrorActionPreference = "Stop"

$expectedSigner = "Microsoft Corporation"
$destinationDir = (New-Item -ItemType Directory -Force -Path $Destination).FullName
$redist = Join-Path $destinationDir "vc_redist.x64.exe"

function Assert-MicrosoftSigned([string]$Path) {
  $signature = Get-AuthenticodeSignature $Path
  if ($signature.Status -ne "Valid") {
    throw "VC++ redistributable has invalid Authenticode signature: $($signature.Status)"
  }
  $subject = $signature.SignerCertificate.Subject
  if ($subject -notmatch [regex]::Escape($expectedSigner)) {
    throw "VC++ redistributable is not signed by $expectedSigner`: $subject"
  }
}

if (-not (Test-Path $redist)) {
  $temp = Join-Path ([System.IO.Path]::GetTempPath()) ("vc-redist-" + [guid]::NewGuid().ToString("N") + ".exe")
  try {
    Invoke-WebRequest -Uri $Url -OutFile $temp -UseBasicParsing
    Assert-MicrosoftSigned $temp
    Move-Item $temp $redist -Force
  } finally {
    if (Test-Path $temp) { Remove-Item $temp -Force }
  }
} else {
  Assert-MicrosoftSigned $redist
}
$hash = (Get-FileHash $redist -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host "Staged VC++ redistributable: $redist (sha256: $hash)"

$extractDir = Join-Path $destinationDir "extracted"
if (Test-Path $extractDir) { Remove-Item $extractDir -Recurse -Force }
New-Item -ItemType Directory -Force $extractDir | Out-Null
$process = Start-Process -FilePath $redist -ArgumentList "/x:`"$extractDir`" /q" -Wait -PassThru
if ($process.ExitCode -ne 0) {
  throw "VC++ redistributable extraction failed with exit code $($process.ExitCode)"
}

$runtimeDir = Join-Path $destinationDir "runtime"
New-Item -ItemType Directory -Force $runtimeDir | Out-Null
$required = @("MSVCP140.dll", "VCRUNTIME140.dll", "VCRUNTIME140_1.dll")
foreach ($name in $required) {
  $candidates = @(Get-ChildItem -Path $extractDir -File -Recurse -Filter $name -ErrorAction SilentlyContinue)
  if ($candidates.Count -eq 0) {
    throw "VC++ redistributable extraction did not contain $name"
  }
  Copy-Item $candidates[0].FullName (Join-Path $runtimeDir $name) -Force
}
Write-Host "Extracted runtime DLLs: $(($required | ForEach-Object { Join-Path $runtimeDir $_ }) -join ', ')"
return $redist
