$ErrorActionPreference="Stop"
$goversion=go env GOVERSION
if ($LASTEXITCODE -ne 0 -or $goversion -notmatch '^go(\d+\.\d+)' -or [version]$Matches[1] -lt [version]'1.24') {throw "Go 1.24 or later is required"}
$dest=Join-Path $PSScriptRoot "recovery-windows"
New-Item -Path $dest -ItemType Directory -Force | Out-Null
$engine=Join-Path $dest "recovery.exe"
go build -trimpath -o $engine (Join-Path $PSScriptRoot "recovery.go")
if ($LASTEXITCODE) {throw "Build failed"}
$hash=(Get-FileHash $engine -Algorithm SHA256).Hash
$src=Join-Path $dest "UI.cs"
(Get-Content (Join-Path $PSScriptRoot "RecoveryUI.cs") -Encoding UTF8 -Raw).Replace("ENGINE_SHA256",$hash)|Set-Content $src -Encoding UTF8
& "$env:WINDIR/Microsoft.NET/Framework64/v4.0.30319/csc.exe" /nologo /target:winexe /codepage:65001 "/out:$dest/Mimaji-Recovery.exe" $src
if($LASTEXITCODE){throw "UI compile failed"}
