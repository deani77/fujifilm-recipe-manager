param([switch]$Check)
$ErrorActionPreference='Stop'
$root=Split-Path $PSScriptRoot -Parent
$theme=Get-Content -LiteralPath (Join-Path $root 'Sources/RecipeManagerApp/RecipeTheme.swift') -Raw
$catalog=Get-Content -LiteralPath (Join-Path $root 'Sources/RecipeCore/RecipeParameter.swift') -Raw
$lines=[Collections.Generic.List[string]]::new()
$lines.Add('// Generated from the shared Mac theme and RecipeCore display catalog. Do not edit.')
$lines.Add('namespace FujifilmRecipeManager.WindowsPreview;')
$lines.Add('internal static class SharedPresentation')
$lines.Add('{')
foreach($m in [regex]::Matches($theme,'static let (\w+) = (?:color\(0x([0-9A-Fa-f]{6})\)|adaptive\(light: 0x([0-9A-Fa-f]{6}), dark: 0x([0-9A-Fa-f]{6})\))')){
  $id=$m.Groups[1].Value; $hex=$m.Groups[2].Value
  if(!$hex){$hex=$m.Groups[3].Value}
  $lines.Add(('    internal const string {0} = "#{1}";' -f $id,$hex))
}
$lines.Add('    internal static readonly (string Key, string Label)[] Parameters = [')
$section=($catalog -split 'public static let all: \[RecipeParameter\] = \[',2)[1]
if(!$section){throw 'Missing RecipeCore parameter list'}
$matches=[regex]::Matches($section,'(?m)^\s*\.init\("([^"]+)", "([^"]+)",')
if($matches.Count -lt 10){throw 'Incomplete RecipeCore parameter catalog'}
foreach($m in $matches){$lines.Add(('        ("{0}", "{1}"),' -f $m.Groups[1].Value,$m.Groups[2].Value))}
$lines.Add('    ];')
$lines.Add('}')
$out=($lines -join [Environment]::NewLine)+[Environment]::NewLine
$target=Join-Path $PSScriptRoot 'RecipeManagerPreview/SharedPresentation.g.cs'
if($Check){
 if(!(Test-Path -LiteralPath $target) -or (Get-Content -LiteralPath $target -Raw).Replace([string][char]13,'') -ne $out.Replace([string][char]13,'')){throw 'Shared presentation is stale; run Sync-SharedPresentation.ps1'}
 Write-Output "Shared presentation matches Mac theme and $($matches.Count) RecipeCore parameters."
}else{[IO.File]::WriteAllText($target,$out,[Text.UTF8Encoding]::new($false))}
