param(
  [Parameter(Mandatory = $true)]
  [string]$Destination,
  [string]$Url = "https://aka.ms/vc14/vc_redist.x64.exe"
)

$ErrorActionPreference = "Stop"

$expectedSigner = "Microsoft Corporation"
$destinationDir = (New-Item -ItemType Directory -Force -Path $Destination).FullName
$redist = Join-Path $destinationDir "vc_redist.x64.exe"
$required = @("MSVCP140.dll", "VCRUNTIME140.dll", "VCRUNTIME140_1.dll")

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

# 1638 表示目标机器已有更新版本的运行库；GitHub-hosted runners 通常已预装，
# 此时直接复用系统目录中已由 Microsoft 签名的 DLL。
$process = Start-Process -FilePath $redist -ArgumentList "/install /quiet /norestart" -Wait -PassThru
if ($process.ExitCode -notin @(0, 1638)) {
  throw "VC++ redistributable install failed with exit code $($process.ExitCode)"
}

$runtimeDir = Join-Path $destinationDir "runtime"
New-Item -ItemType Directory -Force $runtimeDir | Out-Null
$system32 = [Environment]::GetFolderPath("System")
foreach ($name in $required) {
  $source = Join-Path $system32 $name
  if (-not (Test-Path $source)) {
    throw "VC++ runtime DLL not found after install: $source"
  }
  $signature = Get-AuthenticodeSignature $source
  if ($signature.Status -ne "Valid" -or $signature.SignerCertificate.Subject -notmatch [regex]::Escape($expectedSigner)) {
    throw "System runtime DLL is not Microsoft-signed: $source"
  }
  Copy-Item $source (Join-Path $runtimeDir $name) -Force
}
Write-Host "Staged verified runtime DLLs from $system32`: $($required -join ', ')"
return $redist
