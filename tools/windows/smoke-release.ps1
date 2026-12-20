param(
  [Parameter(Mandatory = $true)]
  [string]$Executable,
  [int]$WaitSeconds = 45
)

$ErrorActionPreference = "Stop"

$exe = (Resolve-Path $Executable).Path
$psi = [System.Diagnostics.ProcessStartInfo]::new()
$psi.FileName = $exe
$psi.WorkingDirectory = Split-Path -Parent $exe
$psi.UseShellExecute = $false
$psi.CreateNoWindow = $true
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$psi.Environment["WANGPUTONG_SMOKE_TEST"] = "1"

try {
  $process = [System.Diagnostics.Process]::Start($psi)
  $outTask = $process.StandardOutput.ReadToEndAsync()
  $errTask = $process.StandardError.ReadToEndAsync()
  if (-not $process.WaitForExit($WaitSeconds * 1000)) {
    Stop-Process -Id $process.Id -Force
    Write-Host "::error::Smoke test timed out after ${WaitSeconds}s"
    exit 1
  }
  $process.WaitForExit()
  $combined = $outTask.GetAwaiter().GetResult() + "`n" + $errTask.GetAwaiter().GetResult()
  if ($process.ExitCode -ne 0) {
    Write-Host "::error::Smoke test exited with code $($process.ExitCode)"
    if ($combined.Trim()) { Write-Host $combined }
    exit 1
  }
  if ($combined -match "(?i)(MSVCP140|VCRUNTIME140|VCRUNTIME140_1).*(not found|missing)|(?i)(找不到|缺失).*(MSVCP140|VCRUNTIME140|VCRUNTIME140_1)") {
    Write-Host "::error::Smoke test detected VC++ runtime DLL load failure"
    Write-Host $combined
    exit 1
  }
  Write-Host "PASS: $(Split-Path -Leaf $exe) started and exited 0 with WANGPUTONG_SMOKE_TEST=1"
} catch {
  Write-Host "::error::Smoke test failed to launch: $($_.Exception.Message)"
  exit 1
}
