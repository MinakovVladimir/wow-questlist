<#
.SYNOPSIS
  Проверяет Lua (luacheck) и ставит QuestList в папку игры. С -Package — ещё собирает
  dist\QuestList-<версия>.zip (внутри папка QuestList — распаковать в Interface\AddOns).
.PARAMETER GameDir
  Папка клиента WoW Forever (где лежит Wow.exe). Пусто — только сборка архива (с -Package).
#>
param(
  [string]$GameDir = 'D:\GAMES\Battle.net\World of Warcraft\_forever_',
  [switch]$Package
)
$ErrorActionPreference = 'Stop'
$repo  = Split-Path -Parent $PSScriptRoot
# файлы аддона — из .toc (строки без ## и не пустые): новый файл в .toc сам попадает в проверку, установку и архив
$toc   = Join-Path $repo 'QuestList.toc'
$lua   = @(Get-Content -Encoding UTF8 $toc | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith('#') })
foreach ($f in $lua) { if (-not (Test-Path (Join-Path $repo $f))) { throw "В QuestList.toc указан $f, а файла нет." } }
$files = @('QuestList.toc') + $lua

$exe = Join-Path $PSScriptRoot 'bin\luacheck.exe'
if (-not (Test-Path $exe)) { & (Join-Path $PSScriptRoot 'setup.ps1') }
& $exe ($lua | Where-Object { $_ -like '*.lua' } | ForEach-Object { Join-Path $repo $_ }) --config (Join-Path $repo '.luacheckrc') --no-cache
if ($LASTEXITCODE -ne 0) { throw 'luacheck нашёл проблемы — установка отменена.' }

if ($GameDir -and (Test-Path (Join-Path $GameDir 'Wow.exe'))) {
  $target = Join-Path $GameDir 'Interface\AddOns\QuestList'
  New-Item -ItemType Directory -Force $target | Out-Null
  foreach ($f in $files) { Copy-Item (Join-Path $repo $f) $target -Force }
  Write-Host "QuestList установлен: $target"
}

if ($Package) {
  $version = (Select-String -Path (Join-Path $repo 'QuestList.toc') -Pattern '^## Version:\s*(\S+)').Matches[0].Groups[1].Value
  $stage = Join-Path $repo 'dist\stage\QuestList'
  if (Test-Path (Join-Path $repo 'dist')) { Remove-Item -Recurse -Force (Join-Path $repo 'dist') }
  New-Item -ItemType Directory -Force $stage | Out-Null
  foreach ($f in $files) { Copy-Item (Join-Path $repo $f) $stage -Force }
  $zip = Join-Path $repo "dist\QuestList-$version.zip"
  Compress-Archive -Path $stage -DestinationPath $zip
  Remove-Item -Recurse -Force (Join-Path $repo 'dist\stage')
  Write-Host "Архив: $zip"
}
