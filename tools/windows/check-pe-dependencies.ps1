param(
  [Parameter(Mandatory = $true)]
  [string]$ReleaseDir,
  [string[]]$AdditionalReleaseDir = @()
)

$ErrorActionPreference = "Stop"

$releaseDir = (Resolve-Path $ReleaseDir).Path
$extraDirs = @($AdditionalReleaseDir | Where-Object { $_ } | ForEach-Object { (Resolve-Path $_).Path })

$requiredRuntime = @("MSVCP140.dll", "VCRUNTIME140.dll", "VCRUNTIME140_1.dll")
$systemPrefixes = @("api-ms-win-", "ext-ms-win-")
$systemDlls = @(
  "ntdll.dll", "kernel32.dll", "kernelbase.dll", "user32.dll", "gdi32.dll", "win32u.dll",
  "advapi32.dll", "msvcrt.dll", "ucrtbase.dll", "shell32.dll", "shlwapi.dll", "ole32.dll",
  "oleaut32.dll", "comctl32.dll", "comdlg32.dll", "version.dll", "winmm.dll", "ws2_32.dll",
  "winhttp.dll", "wininet.dll", "crypt32.dll", "bcrypt.dll", "bcryptprimitives.dll", "secur32.dll",
  "userenv.dll", "profapi.dll", "powrprof.dll", "setupapi.dll", "cfgmgr32.dll", "devobj.dll",
  "propsys.dll", "rpcrt4.dll", "sechost.dll", "sspicli.dll", "wldap32.dll", "normaliz.dll",
  "imm32.dll", "msctf.dll", "dwmapi.dll", "dcomp.dll", "d3d11.dll", "dxgi.dll", "windowscodecs.dll",
  "windows.storage.dll", "apphelp.dll", "kernel.appcore.dll", "textshaping.dll", "oleacc.dll",
  "psapi.dll", "iphlpapi.dll", "netapi32.dll", "wintrust.dll", "mpr.dll", "dnsapi.dll",
  "dhcpcsvc.dll", "dhcpcsvc6.dll", "fwpuclnt.dll", "nlaapi.dll", "mswsock.dll", "nsi.dll",
  "winusb.dll", "hid.dll", "sensorsapi.dll", "windows.devices.bluetooth.dll", "windows.graphics.dll",
  "windows.foundation.dll", "runtimeobject.dll", "combbase.dll", "xmllite.dll", "wtsapi32.dll",
  "authz.dll", "aclui.dll", "cryptsp.dll", "msasn1.dll", "winscard.dll", "winsta.dll", "uxtheme.dll",
  "duser.dll", "msimg32.dll", "d3d9.dll", "opengl32.dll", "uiautomationcore.dll", "jvm.dll"
)
$system32 = Join-Path $env:SystemRoot "System32"

$files = @()
foreach ($dir in @($releaseDir) + $extraDirs) {
  $files += Get-ChildItem -Path $dir -File -Recurse -Include "*.exe", "*.dll"
}
if ($files.Count -eq 0) {
  throw "No PE files found under: $(@($releaseDir) + $extraDirs -join ', ')"
}

$presentNames = @{}
foreach ($file in $files) {
  $presentNames[$file.Name.ToLowerInvariant()] = $true
}

$missing = @{}
foreach ($file in $files) {
  $bytes = [System.IO.File]::ReadAllBytes($file.FullName)
  if ($bytes.Length -lt 0x40 -or $bytes[0] -ne 0x4d -or $bytes[1] -ne 0x5a) { continue }
  $peOffset = [BitConverter]::ToInt32($bytes, 0x3c)
  if ($peOffset -lt 0 -or $peOffset + 24 -gt $bytes.Length) { continue }
  if ($bytes[$peOffset] -ne 0x50 -or $bytes[$peOffset + 1] -ne 0x45) { continue }

  $optionalHeaderOffset = $peOffset + 24
  $magic = [BitConverter]::ToUInt16($bytes, $optionalHeaderOffset)
  $numberOfRvaAndSizes = if ($magic -eq 0x20b) {
    [BitConverter]::ToUInt32($bytes, $optionalHeaderOffset + 108)
  } else {
    [BitConverter]::ToUInt32($bytes, $optionalHeaderOffset + 92)
  }
  $dataDirectoryOffset = if ($magic -eq 0x20b) { $optionalHeaderOffset + 112 } else { $optionalHeaderOffset + 96 }
  if ($numberOfRvaAndSizes -le 1 -or $dataDirectoryOffset + 8 -gt $bytes.Length) { continue }
  $importRva = [BitConverter]::ToUInt32($bytes, $dataDirectoryOffset + 8)
  if ($importRva -eq 0) { continue }

  $sectionCount = [BitConverter]::ToUInt16($bytes, $peOffset + 6)
  $sectionTable = $optionalHeaderOffset + [BitConverter]::ToUInt16($bytes, $peOffset + 20)
  $sections = @()
  for ($i = 0; $i -lt $sectionCount; $i++) {
    $section = $sectionTable + ($i * 40)
    if ($section + 40 -gt $bytes.Length) { break }
    $virtualSize = [BitConverter]::ToUInt32($bytes, $section + 8)
    $virtualAddress = [BitConverter]::ToUInt32($bytes, $section + 12)
    $rawSize = [BitConverter]::ToUInt32($bytes, $section + 16)
    $rawPointer = [BitConverter]::ToUInt32($bytes, $section + 20)
    $sections += [pscustomobject]@{
      VirtualAddress = $virtualAddress
      VirtualSize = [Math]::Max($virtualSize, $rawSize)
      RawPointer = $rawPointer
      RawSize = $rawSize
    }
  }

  $readString = {
    param([byte[]]$Data, [int]$Offset)
    if ($Offset -lt 0 -or $Offset -ge $Data.Length) { return $null }
    $end = $Offset
    while ($end -lt $Data.Length -and $Data[$end] -ne 0) { $end++ }
    if ($end -eq $Offset -or $end -ge $Data.Length) { return $null }
    return [System.Text.Encoding]::ASCII.GetString($Data, $Offset, $end - $Offset)
  }
  $rvaToFile = {
    param([uint32]$Rva)
    foreach ($section in $sections) {
      $limit = $section.VirtualAddress + $section.VirtualSize
      if ($Rva -ge $section.VirtualAddress -and $Rva -lt $limit) {
        $offset = $section.RawPointer + ($Rva - $section.VirtualAddress)
        if ($offset -lt $section.RawPointer + $section.RawSize) { return [int]$offset }
      }
    }
    return [int]$Rva
  }

  # IMAGE_IMPORT_DESCRIPTOR: 20 bytes, Name is at +12. OriginalFirstThunk/FirstThunk
  # point at thunk arrays (function names), not DLL names, so they are ignored here.
  $descriptorOffset = & $rvaToFile $importRva
  for ($i = 0; $descriptorOffset + 20 * ($i + 1) -le $bytes.Length; $i++) {
    $entry = $descriptorOffset + (20 * $i)
    $nameRva = [BitConverter]::ToUInt32($bytes, $entry + 12)
    if ($nameRva -eq 0) { break }
    $nameOffset = & $rvaToFile $nameRva
    $name = & $readString $bytes $nameOffset
    if (-not $name -or $name -notlike "*.dll") { continue }
    $lower = $name.ToLowerInvariant()
    if ($presentNames.ContainsKey($lower)) { continue }
    if ($systemPrefixes | Where-Object { $lower -like "$_*" }) { continue }
    if ($systemDlls -contains $lower) { continue }
    if (Test-Path (Join-Path $system32 $name)) { continue }
    if (-not $missing.ContainsKey($lower)) { $missing[$lower] = @() }
    $missing[$lower] += $file.Name
  }
}

$missingRuntime = @($requiredRuntime | Where-Object { -not $presentNames.ContainsKey($_.ToLowerInvariant()) })
if ($missingRuntime.Count -gt 0) {
  Write-Host "::error::VC++ runtime files missing from release: $($missingRuntime -join ', ')"
  exit 1
}

if ($missing.Count -gt 0) {
  foreach ($dll in ($missing.Keys | Sort-Object)) {
    $users = ($missing[$dll] | Select-Object -Unique) -join ', '
    Write-Host "::error::Missing import $dll required by: $users"
  }
  exit 1
}

Write-Host "PASS: PE import closure satisfied for $($files.Count) release files"
