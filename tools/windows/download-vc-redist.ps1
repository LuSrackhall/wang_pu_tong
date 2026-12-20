param(
  [Parameter(Mandatory = $true)]
  [string]$Destination,
  [string]$Url = "https://aka.ms/vc14/vc_redist.x64.exe"
)

$ErrorActionPreference = "Stop"

$expectedSigner = "Microsoft Corporation"
$destinationDir = (New-Item -ItemType Directory -Force -Path $Destination).FullName
$target = Join-Path $destinationDir "vc_redist.x64.exe"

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

if (Test-Path $target) {
  Assert-MicrosoftSigned $target
  $existingHash = (Get-FileHash $target -Algorithm SHA256).Hash.ToLowerInvariant()
  Write-Host "Using cached VC++ redistributable: $target (sha256: $existingHash)"
  return $target
}

$temp = Join-Path ([System.IO.Path]::GetTempPath()) ("vc-redist-" + [guid]::NewGuid().ToString("N") + ".exe")
try {
  Invoke-WebRequest -Uri $Url -OutFile $temp -UseBasicParsing
  Assert-MicrosoftSigned $temp
  Move-Item $temp $target -Force
} finally {
  if (Test-Path $temp) { Remove-Item $temp -Force }
}

$hash = (Get-FileHash $target -Algorithm SHA256).Hash.ToLowerInvariant()
Write-Host "Downloaded VC++ redistributable: $target (sha256: $hash)"
return $target
