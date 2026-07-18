param(
    [ValidateSet("Debug", "Release")]
    [string]$Configuration = "Release",

    [ValidateSet("x64")]
    [string]$Platform = "x64"
)

$ErrorActionPreference = "Stop"

$projectRoot = Split-Path -Parent $PSScriptRoot
$projectFile = Join-Path $PSScriptRoot "qdeskhid.vcxproj"
$vsRoot = "D:/Program Files/Microsoft Visual Studio/2022/Community"
$msbuild = Join-Path $vsRoot "MSBuild/Current/Bin/amd64/MSBuild.exe"
$vsV170 = Join-Path $vsRoot "MSBuild/Microsoft/VC/v170"
$wdkVsix = "D:/Windows Kits/10/Vsix/VS2022/10.0.26100.0/amd64/WDK.vsix"
$overlayRoot = Join-Path $env:TEMP "qdeskhid-wdk-msbuild-overlay"
$overlayV170 = Join-Path $overlayRoot "Microsoft/VC/v170"

if (-not (Test-Path -LiteralPath $msbuild)) {
    throw "MSBuild not found: $msbuild"
}

if (-not (Test-Path -LiteralPath $wdkVsix)) {
    throw "WDK VSIX not found: $wdkVsix"
}

if (-not (Test-Path -LiteralPath (Join-Path $overlayV170 "Microsoft.Cpp.Default.props"))) {
    New-Item -ItemType Directory -Path $overlayV170 -Force | Out-Null
    robocopy $vsV170 $overlayV170 /E /NFL /NDL /NJH /NJS /NC /NS | Out-Null
    if ($LASTEXITCODE -gt 7) {
        throw "robocopy failed with exit code $LASTEXITCODE"
    }
}

Add-Type -AssemblyName System.IO.Compression.FileSystem
$overlayFull = [IO.Path]::GetFullPath($overlayRoot)
$zip = [IO.Compression.ZipFile]::OpenRead($wdkVsix)
try {
    $entries = $zip.Entries | Where-Object { $_.FullName -like '$MSBuild/*' -and $_.Name }
    foreach ($entry in $entries) {
        $relative = $entry.FullName.Substring('$MSBuild/'.Length).Replace('/', [IO.Path]::DirectorySeparatorChar)
        $target = [IO.Path]::GetFullPath([IO.Path]::Combine($overlayFull, $relative))
        if (-not $target.StartsWith($overlayFull, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to extract outside overlay root: $target"
        }

        $targetDir = [IO.Path]::GetDirectoryName($target)
        if (-not (Test-Path -LiteralPath $targetDir)) {
            New-Item -ItemType Directory -Path $targetDir -Force | Out-Null
        }

        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
    }
}
finally {
    $zip.Dispose()
}

& $msbuild $projectFile `
    /p:Configuration=$Configuration `
    /p:Platform=$Platform `
    /p:VCTargetsPath="$overlayV170/" `
    /v:m

$buildExitCode = $LASTEXITCODE
if ($buildExitCode -ne 0) {
    exit $buildExitCode
}

$outDir = Join-Path $projectRoot "bin/$Platform/$Configuration"
$packageDir = Join-Path $projectRoot "package/$Platform/$Configuration"
$sourceInf = Join-Path $PSScriptRoot "qdeskhid.inf"
$inf2Cat = "D:/Windows Kits/10/bin/10.0.26100.0/x86/inf2cat.exe"

if (-not (Test-Path -LiteralPath $inf2Cat)) {
    throw "Inf2Cat not found: $inf2Cat"
}

New-Item -ItemType Directory -Path $packageDir -Force | Out-Null
Copy-Item -LiteralPath $sourceInf -Destination (Join-Path $outDir "qdeskhid.inf") -Force
Copy-Item -LiteralPath $sourceInf -Destination (Join-Path $packageDir "qdeskhid.inf") -Force
Copy-Item -LiteralPath (Join-Path $outDir "qdeskhid.sys") -Destination (Join-Path $packageDir "qdeskhid.sys") -Force

& $inf2Cat /driver:"$packageDir" /os:10_X64,10_GE_X64 /uselocaltime
exit $LASTEXITCODE
