#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^P[0-7]\.[0-9]{2,3}$')][string]$Step,
    [Parameter(Mandatory)][string[]]$Files,
    [switch]$Save,[switch]$Verified
)
. "$PSScriptRoot/Common.ps1"
Assert-Repo
$Step = $Step.ToUpperInvariant()
$receipt = Get-Content -Raw -LiteralPath (Local-Path ".local/sheba/receipts/$Step.json") | ConvertFrom-Json
$sha = $receipt.sha
if ($receipt.step -cne $Step -or $sha -notmatch '^[a-f0-9]{40,64}$' -or !$receipt.verifiedAtUtc) { throw '收据异常。' }
$null = Invoke-RepoGit @('merge-base','--is-ancestor',$sha,'HEAD')
$dest = Local-Path "archive/$Step/$sha"
if (Test-Path -LiteralPath $dest) { throw '归档已存在，不覆盖。' }
if (!$Files.Count -or @($Files | Sort-Object -Unique).Count -ne $Files.Count) { throw '空清单或重复文件。' }
$items = foreach ($file in $Files) {
    if ($file -notmatch '^(verification\.md|checks\.json|test-results\.xml|build-info\.txt|SHEBA-[A-Za-z0-9._-]+\.zip)\z') { throw '仅接受列明的报告和制品文件名。' }
    $path = Local-Path "artifacts/$Step/$file"
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "文件不存在：$file" }
    if ($file -notlike '*.zip') { Check-Text ([IO.File]::ReadAllText($path)) $file }
    [ordered]@{name=$file;sha256=(Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash}
}
$items | Format-Table
if (!$Save) { Write-Host "PREVIEW $Step $sha"; return }
if (!$Verified) { throw '请独立验收并检查 ZIP 内容，再指定 -Verified。' }
$tmp = Local-Path "archive/$Step/$([Guid]::NewGuid().ToString('N')).partial"
$null = [IO.Directory]::CreateDirectory($tmp)
foreach ($item in $items) {
    $out = Join-Path $tmp $item.name
    [IO.File]::Copy((Local-Path "artifacts/$Step/$($item.name)"),$out,$false)
    if ((Get-FileHash -LiteralPath $out -Algorithm SHA256).Hash -cne $item.sha256) { throw '复制后校验不符。' }
}
[ordered]@{receipt=$receipt;archivedUtc=[DateTime]::UtcNow.ToString('o');files=@($items)} |
    ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $tmp 'manifest.json') -Encoding utf8NoBOM
[IO.Directory]::Move($tmp,$dest)
Write-Host "ARCHIVED $Step $sha"
