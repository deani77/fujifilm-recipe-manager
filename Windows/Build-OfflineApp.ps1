param(
    [string]$Dotnet = "dotnet",
    [ValidateSet("Debug","Release")][string]$Configuration = "Release",
    [switch]$Test
)
$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
try {
    $mode = $Configuration.ToLowerInvariant()
    swift build -c $mode --product RecipeWindowsBridge --disable-sandbox
    if($LASTEXITCODE -ne 0){throw "Swift bridge build failed"}
    $bin = (swift build -c $mode --show-bin-path | Select-Object -Last 1).Trim()
    if($LASTEXITCODE -ne 0){throw "Cannot locate Swift bridge"}
    $bridge = Join-Path $bin "RecipeWindowsBridge.exe"
    if(!(Test-Path -LiteralPath $bridge -PathType Leaf)){throw "Bridge executable missing"}
    & $Dotnet build Windows/RecipeManagerPreview -c $Configuration
    if($LASTEXITCODE -ne 0){throw "Windows frontend build failed"}
    $out = Join-Path $repo "Windows/RecipeManagerPreview/bin/$Configuration/net10.0-windows"
    Copy-Item -LiteralPath $bridge -Destination (Join-Path $out "RecipeWindowsBridge.exe") -Force
    # Copy the matching installed Windows runtime so launching from Explorer
    # does not depend on the caller's Swift PATH. Never copy these into Git.
    $runtime = ($env:Path -split ';' | Where-Object { $_ -and (Test-Path (Join-Path $_ "Foundation.dll")) -and (Test-Path (Join-Path $_ "swiftCore.dll")) } | Select-Object -First 1)
    if(!$runtime){throw "Swift Windows runtime is missing from PATH"}
    Get-ChildItem -LiteralPath $runtime -File -Filter "*.dll" | ForEach-Object {
        Copy-Item -LiteralPath $_.FullName -Destination (Join-Path $out $_.Name) -Force
    }
    $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = (& $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath | Select-Object -Last 1)
    if(!$vs){throw "Visual C++ build tools required for the WPD download helper"}
    $vc = Join-Path $vs "VC\Auxiliary\Build\vcvars64.bat"
    $native = Join-Path $repo "Windows\RecipeManagerPreview\obj\WpdDownload"
    New-Item -ItemType Directory -Path $native -Force | Out-Null
    Push-Location $native
    try {
        $source = Join-Path $repo "Windows\WpdProbe\download.cpp"
        cmd.exe /d /c ('call "'+$vc+'" > nul && cl /nologo /EHsc /W4 /std:c++17 "'+$source+'" /Fe:WpdDownload.exe /link PortableDeviceGuids.lib ole32.lib')
        if($LASTEXITCODE -ne 0){throw "WPD download helper build failed"}
        & (Join-Path $native "WpdDownload.exe") --self-test
        if($LASTEXITCODE -ne 0){throw "WPD download helper synthetic checks failed"}
        Copy-Item -LiteralPath (Join-Path $native "WpdDownload.exe") -Destination (Join-Path $out "WpdDownload.exe") -Force
    } finally { Pop-Location }
    if($Test){
        $env:RECIPE_BRIDGE_EXE = $bridge
        & $Dotnet run --project Windows/RecipeManagerPreview.Tests -c $Configuration
        if($LASTEXITCODE -ne 0){throw "Windows bridge tests failed"}
    }
    Write-Output (Join-Path $out "FujifilmRecipeManagerPreview.exe")
} finally { Pop-Location }
