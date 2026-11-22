# Build script for Poiyomi Pro VPM package
# Creates a VPM-compatible zip that targets a specific Pro version

param(
    [Parameter(Mandatory=$true)]
    [string]$TargetVersion,

    # Allows packaging a dry-run build for field testing. CI never passes this, so a
    # debug build still cannot reach a release. Output is suffixed -debug.
    [switch]$AllowDebugBuild,

    # Explicit opt-in: rebuilding older versions keeps their standalone dependency.
    [switch]$BundleThryEditor,

    # Also writes the stamped package.json and installer to the source, so the release tag
    # matches the zip. Git-based package managers such as Basis install from the tag.
    [switch]$StampSource
)

$packageName = "com.poiyomi.pro"
$outputDir = "dist"

Write-Host "Building Poiyomi Pro VPM package for version $TargetVersion" -ForegroundColor Cyan

# Create output directory
New-Item -ItemType Directory -Force -Path $outputDir | Out-Null

# Create temporary directory for package contents
$tempDir = New-TemporaryFile | ForEach-Object { Remove-Item $_; New-Item -ItemType Directory -Path $_ }

# Copy package structure
Write-Host "Copying package files..." -ForegroundColor Yellow

# Copy Editor scripts
$editorSrc = "Assets\_PoiyomiPro\Editor"

# A dry-run build installs nothing - never let one reach a release by accident
$installerSource = Get-Content (Join-Path $editorSrc "PoiyomiProInstaller.cs") -Raw
$isDebugBuild = $installerSource -notmatch 'DEBUG_MODE\s*=\s*DebugMode\.Off\s*;'

if ($isDebugBuild -and -not $AllowDebugBuild) {
    Write-Error ("DEBUG_MODE is not DebugMode.Off in PoiyomiProInstaller.cs. " +
        "Refusing to build a dry-run package. Pass -AllowDebugBuild to package one for field testing.")
    exit 1
}

$editorDest = Join-Path $tempDir "Editor"
New-Item -ItemType Directory -Force -Path $editorDest | Out-Null

Get-ChildItem -Path $editorSrc -File | ForEach-Object {
    $destPath = Join-Path $editorDest $_.Name

    if ($_.Name -eq "PoiyomiProInstaller.cs") {
        # Stamp the TARGET_VERSION fallback in PoiyomiProConfig. At runtime the installer
        # prefers the version in package.json; this only matters if that can't be read.
        $content = Get-Content $_.FullName -Raw
        $content = $content -replace 'public const string TARGET_VERSION = "latest"', "public const string TARGET_VERSION = `"$TargetVersion`""
        $bundleLiteral = if ($BundleThryEditor) { "true" } else { "false" }
        $bundlePattern = 'public static readonly bool BUNDLE_THRY_EDITOR = (true|false);'
        if ($content -notmatch $bundlePattern) {
            throw "Missing ThryEditor distribution marker in installer source."
        }
        $content = $content -replace $bundlePattern, "public static readonly bool BUNDLE_THRY_EDITOR = $bundleLiteral;"
        Set-Content -Path $destPath -Value $content -NoNewline
        if ($StampSource) {
            Set-Content -Path $_.FullName -Value $content -NoNewline
        }
        Write-Host "  - Updated PoiyomiProInstaller.cs with version $TargetVersion" -ForegroundColor Green
    }
    else {
        Copy-Item $_.FullName -Destination $destPath
    }
}

# Update and copy package.json with version
$packageJson = Get-Content "package.json" -Raw | ConvertFrom-Json
$packageJson.version = $TargetVersion
if ($BundleThryEditor) {
    $packageJson.vpmDependencies.PSObject.Properties.Remove('com.poiyomi.thryeditor')
    $packageJson.legacyPackages = @(@($packageJson.legacyPackages) + 'com.poiyomi.thryeditor' | Select-Object -Unique)
}
$packageJson | ConvertTo-Json -Depth 10 | Set-Content -Path (Join-Path $tempDir "package.json") -NoNewline
if ($StampSource) {
    Copy-Item (Join-Path $tempDir "package.json") "package.json" -Force
}
Write-Host "  - Set package version to $TargetVersion" -ForegroundColor Green

# Create the VPM zip package. Debug builds get their own filename so one can never be
# mistaken for - or uploaded in place of - a release.
$suffix = if ($isDebugBuild) { "-debug" } else { "" }
$outputPath = Join-Path $outputDir "$packageName-$TargetVersion$suffix.zip"

if ($isDebugBuild) {
    Write-Host "  ! DRY-RUN BUILD - this package installs nothing. Do not publish it." -ForegroundColor Red
}

if (Test-Path $outputPath) {
    Remove-Item $outputPath -Force
}

Write-Host "Creating zip package..." -ForegroundColor Yellow
Compress-Archive -Path "$tempDir\*" -DestinationPath $outputPath -Force

# Clean up temp directory
Remove-Item -Recurse -Force $tempDir

# Output summary
$fileSize = (Get-Item $outputPath).Length
Write-Host ""
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "VPM Package Built Successfully!" -ForegroundColor Green
Write-Host "========================================" -ForegroundColor Cyan
Write-Host "  Package: $outputPath"
Write-Host "  Version: $TargetVersion"
Write-Host "  Size: $([math]::Round($fileSize / 1KB, 2)) KB"
Write-Host ""
Write-Host "Next steps:" -ForegroundColor Yellow
Write-Host "  1. Upload this zip to your VPM repository"
Write-Host "  2. Update packages.json with the new version"
Write-Host ""
