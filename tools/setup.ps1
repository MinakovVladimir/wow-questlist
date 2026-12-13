<#
.SYNOPSIS
  Ставит инструменты проверки в tools/bin (не в git): luacheck — линтер Lua 5.1.
#>
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'

$version = 'v1.2.0'
$sha256  = '0F1C69C4D09F1EBB4D8DF14C215E4553E2E639BD4CB7BF3C639B0DAA6198317B'
$bin     = Join-Path $PSScriptRoot 'bin'
$exe     = Join-Path $bin 'luacheck.exe'

if ((Test-Path $exe) -and ((Get-FileHash $exe -Algorithm SHA256).Hash -eq $sha256)) {
  Write-Host "luacheck $version уже установлен: $exe"
  return
}

New-Item -ItemType Directory -Force $bin | Out-Null
$tmp = Join-Path $bin 'luacheck.download'
Invoke-WebRequest "https://github.com/lunarmodules/luacheck/releases/download/$version/luacheck.exe" -OutFile $tmp -UseBasicParsing
$hash = (Get-FileHash $tmp -Algorithm SHA256).Hash
if ($hash -ne $sha256) {
  Remove-Item $tmp -Force
  throw "Хеш luacheck.exe не совпал: $hash (ожидался $sha256)"
}
Move-Item $tmp $exe -Force
Write-Host "luacheck $version установлен: $exe"
