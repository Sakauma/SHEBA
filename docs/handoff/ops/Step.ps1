#requires -Version 7.2
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^P[0-7]\.[0-9]{2,3}$')][string]$Step,
    [Parameter(Mandatory)][string]$Branch,
    [Parameter(Mandatory)][ValidateLength(1,120)][string]$Message,
    [Parameter(Mandatory)][string[]]$Files,
    [string]$ExpectedOrigin,
    [switch]$Publish,[switch]$Verified,[switch]$Resume,[switch]$Bootstrap
)
. "$PSScriptRoot/Common.ps1"
Assert-Repo
$Step = $Step.ToUpperInvariant()
if ($Branch -notmatch '^[A-Za-z0-9][A-Za-z0-9._/-]*$' -or $Message -match '[\x00-\x1f]' -or $Message.Trim() -cne $Message) { throw '分支名或提交说明异常。' }
Check-Text $Message '提交说明'
$null = Invoke-RepoGit @('check-ref-format',"refs/heads/$Branch")
if ((Invoke-RepoGit @('symbolic-ref','--short','HEAD')) -cne $Branch) { throw '分支不匹配。' }
$ref = "refs/heads/$Branch"
$subject = "[$Step] $Message"
$receiptPath = Local-Path ".local/sheba/receipts/$Step.json"
$pendingPath = Local-Path '.local/sheba/pending.json'
if (Test-Path -LiteralPath $receiptPath) { throw '本步骤已推送，后续修复请另起步骤。' }
if (Test-Path -LiteralPath $pendingPath) {
    $pending = Get-Content -Raw -LiteralPath $pendingPath | ConvertFrom-Json
    if (!$Resume -or $pending.step -cne $Step -or $pending.sha -cne (Invoke-RepoGit @('rev-parse','HEAD'))) {
        throw '存在待推送提交，请先按原参数 -Resume。'
    }
}
$null = Invoke-RepoGit @('diff','--quiet','--')
$null = Invoke-RepoGit @('diff','--cached','--check','--')
if ($Publish -and (!$Verified -or !$ExpectedOrigin)) { throw '发布要求先通过验收并明确 -Verified 和 -ExpectedOrigin。' }
if ($Publish -and !$Resume) { $tree = Invoke-RepoGit @('write-tree') }
$head = Invoke-RepoGit @('for-each-ref','--format=%(objectname)',$ref)
if ($head -and $head -notmatch '^[a-f0-9]{40,64}$') { throw '分支引用不唯一。' }
$base = $head
$diffArgs = @('diff','--cached','--no-renames','--name-only','-z','--')
if ($Resume) {
    $null = Invoke-RepoGit @('diff','--cached','--quiet','--')
    if ((Invoke-RepoGit @('log','-1','--format=%s')) -cne $subject) { throw 'HEAD 不是指定的步骤提交。' }
    $base = Invoke-RepoGit @('log','-1','--format=%P')
    if ($base.Contains(' ')) { throw '拒绝恢复合并提交。' }
    $diffArgs = @('diff-tree','--root','-r','--no-commit-id','--no-renames','--name-only','-z','HEAD')
}
$actual = (Invoke-RepoGit $diffArgs).Split([char]0,[StringSplitOptions]::RemoveEmptyEntries)
Confirm-Index @($Files | ForEach-Object { $_.Replace('\','/') }) $actual
if (!$Publish) { Write-Host "PREVIEW $subject：本地检查通过，未访问远端、提交或推送。"; return }
if ($ExpectedOrigin -notmatch '^(https://[A-Za-z0-9.-]+/[\w./-]+|git@[A-Za-z0-9.-]+:[\w./-]+|[A-Za-z]:[\\/].+|/[^/].*)$') { throw '远端仅接受无凭据的 HTTPS、git@ 主机或本地绝对路径。' }
foreach ($args2 in @(@('remote','get-url','--all','origin'),@('remote','get-url','--push','--all','origin'))) {
    if ((Invoke-RepoGit $args2) -cne $ExpectedOrigin) { throw 'origin 读写地址与批准值不完全相符。' }
}
function Read-RemoteHead {
    $script:remoteRefs = Invoke-RepoGit @('ls-remote','origin')
    foreach ($line in ($script:remoteRefs -split '\r?\n')) {
        if ($line.EndsWith(([char]9).ToString()+$ref,[StringComparison]::Ordinal)) { return $line.Split([char]9)[0] }
    }
    return ''
}
$remote = Read-RemoteHead
$already = $Resume -and $remote -ceq $head
if (!$already) {
    if (!$remote) {
        if (!$Bootstrap -or $base -or $remoteRefs) { throw '首次发布仅限空远端和无父提交；确认后指定 -Bootstrap。' }
    } elseif ($remote -cne $base) { throw '远端不是本步骤直接父提交；先协调历史，勿强推。' }
}
$null = [IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($receiptPath))
if (!$Resume) {
    if ((Invoke-RepoGit @('write-tree')) -cne $tree -or (Invoke-RepoGit @('symbolic-ref','--short','HEAD')) -cne $Branch) {
        throw '预检后分支或索引已变化，重新审阅。'
    }
    $null = Invoke-RepoGit @('commit','-m',$subject)
    $head = Invoke-RepoGit @('rev-parse','HEAD')
    if ((Invoke-RepoGit @('log','-1','--format=%P')) -cne $base -or
        (Invoke-RepoGit @('log','-1','--format=%T')) -cne $tree -or
        (Invoke-RepoGit @('log','-1','--format=%s')) -cne $subject) {
        throw '提交与预检不符，未推送，请核查 hooks 和历史。'
    }
}
$data = [ordered]@{step=$Step;branch=$Branch;sha=$head}
$data | ConvertTo-Json | Set-Content -LiteralPath $pendingPath -Encoding utf8NoBOM
if (!$already) {
    $null = Invoke-RepoGit @('-c','remote.origin.mirror=false','-c','push.followTags=false','push','--no-recurse-submodules','origin',($head+':'+$ref))
}
if ((Read-RemoteHead) -cne $head) { throw '回读远端未匹配，保持待推送状态。' }
$data['verifiedAtUtc'] = [DateTime]::UtcNow.ToString('o')
$data | ConvertTo-Json | Set-Content -LiteralPath $pendingPath -Encoding utf8NoBOM
[IO.File]::Move($pendingPath,$receiptPath)
Write-Host "PUBLISHED $Step $ref $head"
