<#
.SYNOPSIS
  Packages the Windows build into a self-contained zip: ScreenshotApp.exe plus every
  non-system DLL it needs (Swift runtime, Foundation, ICU, dispatch, VC++ runtime).

.DESCRIPTION
  Walks the PE import and delay-import tables of the exe and, transitively, of each
  DLL it pulls in. A DLL is bundled when it is found next to the exe, in the Swift
  runtime directory or elsewhere on PATH outside the Windows directory. DLLs that ship
  with Windows 10/11 (System32, api-ms-*/ext-ms-* API sets, the UCRT) are not. The
  VC++ runtime is always bundled because a clean Windows install doesn't have it.

.EXAMPLE
  ./scripts/package-windows.ps1 -BinPath .build/release -OutDir dist -Version v0.2.0
#>
param(
    [Parameter(Mandatory = $true)] [string] $BinPath,
    [Parameter(Mandatory = $true)] [string] $OutDir,
    [string] $Version = "dev"
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

$exe = Join-Path (Resolve-Path $BinPath) "ScreenshotApp.exe"
if (-not (Test-Path $exe)) { throw "Not found: $exe (run 'swift build -c release' first)" }

# --- PE import parsing -------------------------------------------------------------

function Get-PeImports([string] $path) {
    $bytes = [System.IO.File]::ReadAllBytes($path)
    $peOffset = [BitConverter]::ToInt32($bytes, 0x3C)
    if ([BitConverter]::ToUInt32($bytes, $peOffset) -ne 0x00004550) { throw "$path is not a PE file" }
    $coff = $peOffset + 4
    $sectionCount = [BitConverter]::ToUInt16($bytes, $coff + 2)
    $optionalSize = [BitConverter]::ToUInt16($bytes, $coff + 16)
    $optional = $coff + 20
    $magic = [BitConverter]::ToUInt16($bytes, $optional)
    $dataDirectories = if ($magic -eq 0x20B) { $optional + 112 } else { $optional + 96 }

    $sections = @()
    $sectionTable = $optional + $optionalSize
    for ($i = 0; $i -lt $sectionCount; $i++) {
        $s = $sectionTable + 40 * $i
        $sections += [pscustomobject]@{
            VirtualAddress = [BitConverter]::ToUInt32($bytes, $s + 12)
            VirtualSize    = [BitConverter]::ToUInt32($bytes, $s + 8)
            RawSize        = [BitConverter]::ToUInt32($bytes, $s + 16)
            RawPointer     = [BitConverter]::ToUInt32($bytes, $s + 20)
        }
    }
    function ToOffset([uint32] $rva) {
        foreach ($s in $sections) {
            $size = [Math]::Max($s.VirtualSize, $s.RawSize)
            if ($rva -ge $s.VirtualAddress -and $rva -lt $s.VirtualAddress + $size) {
                return [int]($rva - $s.VirtualAddress + $s.RawPointer)
            }
        }
        return -1
    }
    function ReadName([uint32] $rva) {
        $o = ToOffset $rva
        if ($o -lt 0) { return $null }
        $end = $o
        while ($end -lt $bytes.Length -and $bytes[$end] -ne 0) { $end++ }
        return [System.Text.Encoding]::ASCII.GetString($bytes, $o, $end - $o)
    }

    $names = New-Object System.Collections.Generic.List[string]
    # Directory 1: imports (20-byte descriptors, name RVA at +12).
    $importRva = [BitConverter]::ToUInt32($bytes, $dataDirectories + 8)
    if ($importRva -ne 0) {
        $o = ToOffset $importRva
        while ($o -ge 0) {
            $nameRva = [BitConverter]::ToUInt32($bytes, $o + 12)
            if ($nameRva -eq 0) { break }
            $names.Add((ReadName $nameRva))
            $o += 20
        }
    }
    # Directory 13: delay imports (32-byte descriptors, name RVA at +4).
    $delayRva = [BitConverter]::ToUInt32($bytes, $dataDirectories + 13 * 8)
    if ($delayRva -ne 0) {
        $o = ToOffset $delayRva
        while ($o -ge 0) {
            $nameRva = [BitConverter]::ToUInt32($bytes, $o + 4)
            if ($nameRva -eq 0) { break }
            $names.Add((ReadName $nameRva))
            $o += 32
        }
    }
    return $names | Where-Object { $_ } | ForEach-Object { $_.ToLowerInvariant() } | Sort-Object -Unique
}

# --- Locating DLLs -----------------------------------------------------------------

$windowsDir = $env:SystemRoot.TrimEnd('\')
$system32 = Join-Path $windowsDir "System32"
$pathDirs = @(($env:PATH -split ';') | Where-Object {
    $_ -and (Test-Path $_) -and -not ((Resolve-Path $_).Path.StartsWith($windowsDir, [StringComparison]::OrdinalIgnoreCase))
})
# The redistributable Swift runtime (the directory holding swiftCore.dll) wins over
# copies of the same DLLs in the toolchain directory.
$runtimeDirs = @($pathDirs | Where-Object { Test-Path (Join-Path $_ "swiftCore.dll") })
$searchDirs = @((Split-Path $exe)) + $runtimeDirs + @($pathDirs | Where-Object { $runtimeDirs -notcontains $_ })
Write-Host "Swift runtime: $($runtimeDirs -join ', ')"

$vcRuntimeNames = '^(vcruntime140(_1)?|msvcp140(_1|_2|_atomic_wait|_codecvt_ids)?|concrt140|vccorlib140)\.dll$'
$vcRedistDir = $null
$vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path $vswhere) {
    $vs = & $vswhere -latest -products * -property installationPath
    if ($vs) {
        $crt = Get-ChildItem -Path (Join-Path $vs "VC\Redist\MSVC") -Directory -ErrorAction SilentlyContinue |
            Sort-Object Name -Descending |
            ForEach-Object { Get-ChildItem -Path (Join-Path $_.FullName "x64") -Directory -Filter "Microsoft.VC14*.CRT" -ErrorAction SilentlyContinue } |
            Select-Object -First 1
        if ($crt) { $vcRedistDir = $crt.FullName }
    }
}
Write-Host "VC++ redist: $(if ($vcRedistDir) { $vcRedistDir } else { 'not found, falling back to System32' })"

# Returns the file with its on-disk casing (import tables are often lower-case).
function Find-In([string] $dir, [string] $name) {
    if (-not $dir) { return $null }
    $match = Get-ChildItem -LiteralPath $dir -Filter $name -File -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($match) { return $match.FullName }
    return $null
}

function Find-Dll([string] $name) {
    if ($name -match $vcRuntimeNames) {
        $found = Find-In $vcRedistDir $name
        if (-not $found) { $found = Find-In $system32 $name }
        if ($found) { return $found }
        throw "VC++ runtime DLL not found: $name"
    }
    if ($name -match '^(api|ext)-ms-') { return $null }
    if ($name -eq 'ucrtbase.dll') { return $null }
    foreach ($dir in $searchDirs) {
        $found = Find-In $dir $name
        if ($found) { return $found }
    }
    if (Test-Path (Join-Path $system32 $name)) { return $null }
    throw "Dependency not found anywhere: $name"
}

# --- Transitive closure ------------------------------------------------------------

$bundle = [ordered]@{}
$queue = New-Object System.Collections.Generic.Queue[string]
$queue.Enqueue($exe)
$seen = @{}
while ($queue.Count -gt 0) {
    $file = $queue.Dequeue()
    foreach ($name in Get-PeImports $file) {
        if ($seen.ContainsKey($name)) { continue }
        $seen[$name] = $true
        $path = Find-Dll $name
        if ($path) {
            $bundle[$name] = $path
            $queue.Enqueue($path)
        }
    }
}

# --- Assemble and zip --------------------------------------------------------------

$stage = Join-Path $OutDir "ScreenshotApp"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force -Path $stage | Out-Null
Copy-Item $exe $stage
foreach ($entry in $bundle.GetEnumerator()) {
    Write-Host ("  {0,-40} {1}" -f (Split-Path -Leaf $entry.Value), $entry.Value)
    Copy-Item $entry.Value $stage
}

@"
Screenshot App $Version for Windows (x64)

Run ScreenshotApp.exe. It lives in the notification area (system tray); press
Ctrl+Shift+2 to capture a region. Settings: %APPDATA%\ScreenshotApp\config.json.

The exe is not code-signed, so SmartScreen may warn on first launch: choose
"More info" and then "Run anyway". Keep the DLLs next to the exe.
"@ | Set-Content -Path (Join-Path $stage "README.txt") -Encoding UTF8

$zip = Join-Path $OutDir "ScreenshotApp-windows-x64-$Version.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path $stage -DestinationPath $zip
Write-Host "Packaged $($bundle.Count) DLL(s) into $zip"
if ($env:GITHUB_OUTPUT) { "zip=$zip" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8 }
