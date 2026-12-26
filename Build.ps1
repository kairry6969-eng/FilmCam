#Requires -Version 7
$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
$ghPath = (Get-Command gh -ErrorAction SilentlyContinue).Source
if (!$ghPath) { $ghPath = Join-Path $env:TEMP 'FilmCamDevTools\cli\bin\gh.exe' }
if (!(Test-Path -LiteralPath $ghPath)) { throw 'Install GitHub CLI from https://cli.github.com/' }
$proxy = [System.Net.WebRequest]::DefaultWebProxy.GetProxy([uri]'https://github.com')
if (!$env:HTTPS_PROXY -and $proxy.Host -ne 'github.com') { $env:HTTPS_PROXY = $proxy.AbsoluteUri }
& $ghPath auth status --hostname github.com
if ($LASTEXITCODE) { & $ghPath auth login --web --git-protocol https --hostname github.com }
if ($LASTEXITCODE) { throw 'GitHub sign-in failed.' }
$repo = & $ghPath repo view --json nameWithOwner --jq .nameWithOwner
if ($LASTEXITCODE) { throw 'No GitHub repository linked. Add the correct remote first.' }
$start = [DateTimeOffset]::UtcNow.AddSeconds(-5)
& $ghPath workflow run ios.yml --ref main --repo $repo
if ($LASTEXITCODE) { throw 'Workflow dispatch failed.' }
$id = $null
foreach ($i in 1..20) {
    Start-Sleep 3
    $runs = & $ghPath run list --repo $repo --workflow ios.yml --branch main --event workflow_dispatch --limit 5 --json databaseId,createdAt | ConvertFrom-Json
    $id = $runs | Where-Object { [DateTimeOffset]$_.createdAt -ge $start } | Select-Object -First 1 -ExpandProperty databaseId
    if ($id) { break }
}
if (!$id) { throw 'Check the Actions page for the run.' }
& $ghPath run watch $id --repo $repo --exit-status --interval 15
if ($LASTEXITCODE) { throw 'Build failed. Check the Actions log.' }
& $ghPath run download $id --repo $repo --name FilmCam-iPhone --dir "build/$id"
if ($LASTEXITCODE) { throw 'Artifact download failed.' }
Get-FileHash -LiteralPath "build/$id/FilmCam-unsigned.ipa"
