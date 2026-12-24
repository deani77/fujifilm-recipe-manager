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
    if($Test){
        $env:RECIPE_BRIDGE_EXE = $bridge
        & $Dotnet run --project Windows/RecipeManagerPreview.Tests -c $Configuration
        if($LASTEXITCODE -ne 0){throw "Windows bridge tests failed"}
    }
    Write-Output (Join-Path $out "FujifilmRecipeManagerPreview.exe")
} finally { Pop-Location }
