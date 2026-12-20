#requires -Version 7.3
# Offline filesystem tests. Substitute Windows storage discovery, never a real drive.
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$project = Split-Path $PSScriptRoot
$command = Join-Path $project 'ventoy-updater.ps1'
if ((& $command) -cne (& $command -Help)) { throw 'Expected short help without arguments.' }
$help = Get-Help (Join-Path $project 'ventoy-updater.ps1') -Full
foreach ($parameter in 'Update','DryRun','Deploy','Generate','Help','Version','Action','DriveLetter','PartitionId','Locked','Reference','Python') {
    if ($parameter -notin $help.parameters.parameter.name) { throw "Missing help for $parameter" }
}
. (Join-Path $project 'ventoy-updater.ps1')
function Assert-Rejected([scriptblock]$Operation, $Pattern) {
    try { & $Operation } catch {
        if ($_.Exception.Message -match $Pattern) { return }
        throw
    }
    throw "Expected rejection matching $Pattern"
}
function Get-Partition { @{Guid=$id; DiskNumber=$diskNumber; PartitionNumber=1} }
function Get-Disk { @{Number=$diskNumber; UniqueId=$serial; BusType='USB'; PartitionStyle='GPT'; IsBoot=$false; IsSystem=$false} }
function Get-Volume { @{UniqueId='fixture'; FileSystem='exFAT'} }
function Get-VentoySpace($Root) {
    if ($Root -eq $media.Root) { return $space }
    return $hostSpace
}
$hostSpace = 1GB

$lab = [IO.Directory]::CreateTempSubdirectory('ventoy-test-').FullName
try {
    $id = [guid]::NewGuid()
    $diskNumber = 7
    $serial = 'first'
    # Discover only GPT USBs with a matching EFI sibling and reject ambiguity.
    & {
        $two = [guid]::NewGuid()
        function Get-Partition {
            param($DiskNumber,$PartitionNumber)
            if ($PartitionNumber -eq 2) { return @{DiskNumber=$DiskNumber} }
            @{DriveLetter='Z';Guid=[guid]::NewGuid();DiskNumber=9;PartitionNumber=1}
            @{DriveLetter='X';Guid=$id;DiskNumber=7;PartitionNumber=1}
            @{DriveLetter='Y';Guid=$two;DiskNumber=8;PartitionNumber=1}
        }
        function Get-Volume {
            param($DriveLetter,$Partition)
            if ($Partition -and $Partition.DiskNumber -eq 9) { return }
            if ($DriveLetter) { return @{FileSystem='exFAT'} }
            @{FileSystemLabel='VTOYEFI'}
        }
        Assert-Rejected { Find-VentoyPartition Z ([guid]::Empty) } 'No matching'
        Assert-Rejected { Find-VentoyPartition '' ([guid]::Empty) } 'Several'
        Assert-Rejected { Find-VentoyPartition X $two } 'No matching'
        if ((Find-VentoyPartition '' $two).DriveLetter -ne 'Y') { throw 'Wrong scheduled target.' }
        if ((Find-VentoyPartition X ([guid]::Empty)).Guid -ne $id) { throw 'Wrong letter.' }
        if ($IsWindows) {
            # Exercise the public switches through PowerShell's parameter binder.
            $cli = Join-Path $project 'ventoy-updater.ps1'
            function Invoke-MockedCommand {
                . $cli @args
                $legacyAction = $false
                function Read-VentoyManifest { @{images=@()} }
                function Read-VentoyLock { @{version=1} }
                function Get-VentoyIdentity { @{DiskId='fixture'} }
                function Assert-VentoyMedia { }
                function Repair-VentoyTransaction { }
                function Invoke-VentoyPlan { "$($args[2]) $($args[1].Letter)" }
                function Install-VentoySchedule { "Install $($args[0].Id)" }
                Invoke-VentoyUpdater
            }
            if ((Invoke-MockedCommand -u -n -DriveLetter X) -ne 'Check X') { throw 'Preview dispatch failed.' }
            if ((Invoke-MockedCommand -Update -PartitionId $two) -ne 'Apply Y') { throw 'Update dispatch failed.' }
            if ((Invoke-MockedCommand -Update -Locked -DriveLetter X) -ne 'Apply X') { throw 'Replay dispatch failed.' }
            if ((Invoke-MockedCommand -d -DriveLetter X) -ne "Install $id") { throw 'Install dispatch failed.' }
            Assert-Rejected { Invoke-MockedCommand -g -u } 'Choose'
            Assert-Rejected { Invoke-MockedCommand -Update -Deploy } 'Choose'
            Assert-Rejected { Invoke-MockedCommand -Deploy -Locked } 'Choose'
        }
    }
    $space = 1GB
    $media = @{Id=$id; Letter='X'; State=(Join-Path $lab 'state'); Root=(Join-Path $lab 'media')}
    $media.Identity = Get-VentoyIdentity $media
    if ($IsWindows) {
        # No Task Scheduler writes. Inspect the registered argument list.
        & {
            function Get-ScheduledTask { }
            function New-ScheduledTaskAction { param($Execute,$Argument) $Argument }
            function New-ScheduledTaskTrigger { 'weekly' }
            function New-ScheduledTaskPrincipal { 'account' }
            function Register-ScheduledTask {
                param($TaskName,$TaskPath,$Action,$Trigger,$Principal,$Description,[switch]$Force)
                if ($Force -or $TaskName -ne "ventoy-refresh-$id" -or
                    !$Action.Contains("-Update -PartitionId $id ") -or $Action.Contains('-DriveLetter')) {
                    throw 'Wrong scheduled identity.'
                }
                $seen.Add($Action)
            }
            $seen = [Collections.Generic.List[string]]::new()
            $null = Install-VentoySchedule $media python
            if ($seen.Count -ne 1) { throw 'Expected one registration.' }
            function Get-ScheduledTask { @{TaskName="ventoy-refresh-$id";Description='other'} }
            Assert-Rejected { Install-VentoySchedule $media python } 'Unrecognized task'
        }
    }
    $policy = Join-Path $media.Root 'ventoy/ventoy.json'
    [void][IO.Directory]::CreateDirectory((Split-Path $policy))
    [IO.File]::WriteAllText($policy,'{"control":[{"VTOY_SECURE_BOOT_POLICY":"1"}]}')
    Copy-Item -LiteralPath (Join-Path $project 'ventoy-manifest.py') -Destination $lab
    # Run the real interactive generator in an isolated directory.
    if ($IsWindows) {
        Copy-Item -LiteralPath $command -Destination $lab
        "1,2","y" | & (Join-Path $PSHOME 'pwsh.exe') -NoProfile -File (Join-Path $lab 'ventoy-updater.ps1') -g
        if ($LASTEXITCODE -or (Read-VentoyManifest $lab python).images.Count -ne 2) {
            throw 'Windows generator failed.'
        }
    }
    $image = Join-Path $lab 'local'
    [IO.File]::WriteAllText($image,'good')
    $digest = (Get-FileHash $image).Hash.ToLowerInvariant()
    $yaml = "version: 2
sources:
  sample:
    provider: local
    path: local
    file: Sample.iso
    approved-sha256: '$digest'"
    [IO.File]::WriteAllText((Join-Path $lab 'ventoy-manifest.yaml'),$yaml)
    $interpreter = if ($IsWindows) { 'python' } else { 'python3' }
    $config = Read-VentoyManifest $lab $interpreter
    $target = Join-Path $media.Root 'Sample.iso'
    Invoke-VentoyPlan $config $media Check $lab $null ''
    if (Test-Path $target) { throw 'Check wrote to media.' }
    # Range retries must make progress and must stop after three resumes.
    & {
        $stage = Join-Path $lab 'download'
        $transfer = @{count=0; stall=$false}
        function Invoke-VentoyFetch {
            $transfer.count++
            if ($args -notcontains '--continue-at') { throw 'Missing range flag' }
            if (!$transfer.stall) { [IO.File]::AppendAllText($stage,'x') }
            throw 'Disconnected'
        }
        $entry = @{url='https://example.org/test'; bytes=4}
        Receive-VentoyImage $entry $stage 4
        if ($transfer.count -ne 4 -or [IO.File]::ReadAllText($stage) -ne 'xxxx') { throw 'Resume failed.' }
        [IO.File]::Delete($stage)
        $transfer.count = 0
        $entry.bytes = 8
        Assert-Rejected { Receive-VentoyImage $entry $stage 8 } 'Disconnected'
        if ($transfer.count -ne 4) { throw 'Resume count exceeded.' }
        [IO.File]::Delete($stage)
        $transfer.count = 0
        $transfer.stall = $true
        Assert-Rejected { Receive-VentoyImage $entry $stage 8 } 'Disconnected'
        if ($transfer.count -ne 1) { throw 'Retried without progress.' }
    }
    # Reproduce a previous locked run leaving a stale reference in the environment.
    $referenceDir = Join-Path $lab 'reference'
    [void][IO.Directory]::CreateDirectory($referenceDir)
    $stale = Join-Path $referenceDir 'Sample.iso'
    [IO.File]::WriteAllText($stale,'stale')
    $savedReference = $env:VENTOY_LOCK_SOURCE
    try {
        $env:VENTOY_LOCK_SOURCE = $referenceDir
        # Reload only the environment default. Keep storage and space mocks in scope.
        $inherited = & {
            . (Join-Path $project 'ventoy-updater.ps1')
            $Reference
        }
        if ($inherited -ne $referenceDir) { throw 'Reference default was not inherited.' }
        Invoke-VentoyPlan $config $media Apply $lab $null $inherited
    } finally { $env:VENTOY_LOCK_SOURCE = $savedReference }
    if ([IO.File]::ReadAllText($target) -ne 'good') { throw 'Live apply used the reference.' }
    Invoke-VentoyPlan $config $media WriteLock $lab $null ''
    $lock = Read-VentoyLock $config (Join-Path $lab 'ventoy-manifest.lock.json')
    $space = 512MB
    [IO.File]::WriteAllText($target,'previous')
    $hostSpace = 512MB
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'Insufficient host space'
    $hostSpace = 512MB + 4
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'Insufficient host rollback space'
    if ([IO.File]::ReadAllText($target) -ne 'previous') { throw 'Low host space lost original.' }
    [IO.File]::Delete((Join-Path $media.Root 'ventoy-updater.log'))
    $hostSpace = 1GB
    # Locked replay must still use the reference and reject its incorrect bytes.
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock $referenceDir } 'Source verification'
    $log = Join-Path $media.Root 'ventoy-updater.log'
    $lines = [IO.File]::ReadAllLines($log)
    if ($lines.Count -ne 1 -or $lines[0] -notmatch 'image="Sample.iso" attempts=2 reason="Source verification failed."$') {
        throw 'Missing or duplicated failure log.'
    }
    if ([IO.File]::ReadAllText($target) -ne 'previous') { throw 'Stale reference was published.' }
    [IO.File]::WriteAllText($image,'bad')
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'Source verification'
    if ([IO.File]::ReadAllText($target) -ne 'previous') { throw 'Lost previous version.' }
    [IO.File]::WriteAllText($image,'good')
    $serial = 'second'
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'identity changed'
    $serial = 'first'
    [IO.File]::WriteAllText("$target.part",'unowned')
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'existing partial'
    if ([IO.File]::ReadAllText("$target.part") -ne 'unowned') { throw 'Partial changed.' }
    [IO.File]::Delete("$target.part")
    # Fail USB verification after the old file has moved to host rollback.
    & {
        $original = (Get-Item Function:Test-VentoyImage).ScriptBlock
        function Test-VentoyImage($Path,$Entry) {
            if ($Path -like '*.part' -and $Entry.checksum -eq $digest) { return $false }
            & $original $Path $Entry
        }
        Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'USB verification'
    }
    if ([IO.File]::ReadAllLines($log)[-1] -notmatch 'attempts=2 reason="USB verification failed."') {
        throw 'Expected two attempts after USB verification failed.'
    }
    if ([IO.File]::ReadAllText($target) -ne 'previous') { throw 'Rollback failed.' }
    Invoke-VentoyPlan $config $media Apply $lab $lock ''
    if ([IO.File]::ReadAllText($target) -ne 'good') { throw 'Replay failed.' }
    # A full-length exFAT leaf must support both reclaim rollback and publication.
    $longTarget = Join-Path $media.Root (('a' * 251) + '.iso')
    $longPlan = @{Target=$longTarget; Entry=$lock.images[0]}
    [IO.File]::WriteAllText($longTarget,'previous')
    & {
        $copy = (Get-Item Function:Copy-VentoyFile).ScriptBlock
        function Copy-VentoyFile($Source,$Destination) {
            & $copy $Source $Destination
            if ($Source -eq $image) { throw 'Interrupted long copy' }
        }
        Assert-Rejected { Publish-VentoyImage $media $longPlan $image } 'Interrupted long copy'
    }
    if ([IO.File]::ReadAllText($longTarget) -ne 'previous') { throw 'Long name rollback failed.' }
    Publish-VentoyImage $media $longPlan $image
    if ([IO.File]::ReadAllText($longTarget) -ne 'good' -or (Get-ChildItem -Force $media.State) -or
        (Get-ChildItem -Force $media.Root -Filter '*.part')) { throw 'Long name publication left invalid state.' }
    [IO.File]::Delete($longTarget)
    # A failed write must leave a prior empty placeholder recognizable.
    $space = 1GB
    [IO.File]::WriteAllText($target,'')
    $empty = @{sha=256; bytes=0; checksum=(Get-FileHash -LiteralPath $target).Hash}
    if (Test-VentoyImage $target $empty) { throw 'Empty image accepted.' }
    & {
        function Copy-VentoyFile { throw 'Simulated copy interruption' }
        Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'Simulated copy interruption'
    }
    if (![IO.File]::Exists($target) -or (Get-Item $target).Length -ne 0 -or (Get-ChildItem -Force $media.State)) {
        throw 'Empty placeholder blocked recovery.'
    }
    Invoke-VentoyPlan $config $media Apply $lab $lock ''
    if ([IO.File]::ReadAllText($target) -ne 'good') { throw 'Empty placeholder replacement failed.' }
    # Simulate power loss after reclaiming the old image, before publishing.
    $old = @{sha=256; bytes=4; checksum=$digest}
    $next = @{sha=256; bytes=6; checksum=('b' * 64)}
    $journal = Start-VentoyTransaction $media $target $old $next $true
    $partial = "$target.$($journal.token).part"
    $backup = Join-Path $media.State "$($journal.token).rollback"
    [IO.File]::Move($target,$backup)
    [IO.File]::WriteAllText($partial,'incomplete')
    [IO.File]::WriteAllText("$target.part",'unrelated')
    Assert-Rejected { Invoke-VentoyPlan $config $media Check $lab $lock '' } 'Pending recovery'
    [IO.File]::WriteAllText($backup,'corrupt')
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'Cannot verify rollback'
    [IO.File]::WriteAllText($backup,'good')
    [IO.File]::WriteAllText($target,'changed')
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'Destination changed'
    [IO.File]::Delete($target)
    $serial = 'swapped'
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'identity changed'
    # A new process pins the clone as its session disk. Only the recorded
    # hardware ID distinguishes it from the original with the same GPT GUID.
    $media.Identity = Get-VentoyIdentity $media
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'original disk identity'
    if ([IO.File]::Exists($target) -or ![IO.File]::Exists($partial)) { throw 'Clone was modified.' }
    $serial = 'first'
    $diskNumber = 12
    $media.Identity = Get-VentoyIdentity $media
    $pending = Join-Path $media.State 'pending.json'
    $saved = [IO.File]::ReadAllText($pending)
    $legacy = $saved | ConvertFrom-Json -AsHashtable
    $legacy.Remove('diskId')
    [IO.File]::WriteAllText($pending,($legacy | ConvertTo-Json))
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'original disk identity'
    [IO.File]::WriteAllText($pending,$saved)
    if (![IO.File]::Exists($backup)) { throw 'Lost recovery evidence.' }
    # Restore the old USB file before reporting that a local source is offline.
    & {
        function curl.exe { throw 'Unexpected download' }
        [IO.File]::Move($image,"$image.offline")
        try {
            Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $null '' $true } 'Bad local image'
        } finally { [IO.File]::Move("$image.offline",$image) }
    }
    if ([IO.File]::ReadAllText($target) -ne 'good' -or [IO.File]::Exists($partial) -or
        [IO.File]::ReadAllText("$target.part") -ne 'unrelated' -or (Get-ChildItem -Force $media.State)) {
        throw 'Restart recovery lost data or left state behind.'
    }
    [IO.File]::Delete("$target.part")
    # A completed rename survives a crash before journal retirement.
    $journal = Start-VentoyTransaction $media $target $next $old $true
    Invoke-VentoyPlan $config $media Apply $lab $lock ''
    if (Get-ChildItem -Force $media.State) { throw 'Completed publication was not retired.' }
    # Exact replay of a converted artifact must verify the output digest, not the input.
    $space = 1GB
    $config.images[0].transform = 'qcow2'
    $config.images[0].provider = 'github'
    $config.images[0].file = 'Converted.qcow2'
    $config.images[0].folder = 'disk'
    $lock.images[0].file = 'Converted.qcow2'
    $lock.images[0].converted = $true
    $lock.images[0].'source-checksum' = '0' * 64
    [void][IO.Directory]::CreateDirectory((Join-Path $lab 'qcow2-files'))
    Copy-Item $image (Join-Path $lab 'qcow2-files/Converted.qcow2')
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $null '' } 'Linux conversion'
    Assert-Rejected { Invoke-VentoyPlan $config $media Apply $lab $lock '' } 'Missing exact reference'
    Invoke-VentoyPlan $config $media Apply $lab $lock $lab
    if (!(Test-VentoyImage (Join-Path $media.Root 'Converted.qcow2') $lock.images[0])) { throw 'Bad conversion replay.' }
    $layout = Get-VentoyLayout (Join-Path $lab 'qcow2-files') $config.images
    if ($layout.disk -ne '') { throw 'Lost flat layout.' }
    & {
        function Invoke-VentoyFetch { $catalog }
        $catalog = "$digest  test-9.iso
$digest  test-10.iso"
        $row = @{provider='sums'; base='https://example.org'; index='https://example.org/index'; sha=256
                 transform='none'; selector='^test-[0-9]+\.iso$'; file='Test.iso'}
        if ((Resolve-VentoySource $row).release -ne 'test-10.iso') { throw 'Version selection failed.' }
        $row.provider = 'sidecar'
        function Invoke-VentoyFetch {
            if ($args[-1] -eq $row.index) { return '<a href="test-10.iso">' }
            "$digest  test-10.iso"
        }
        if ((Resolve-VentoySource $row).checksum -ne $digest) { throw 'Sidecar selection failed.' }
        function Invoke-VentoyFetch {
            if ($args[-1] -eq $row.index) { return '<a href="test-10.iso">' }
            $sumText
        }
        $sumText = $digest
        if ((Resolve-VentoySource $row).checksum -ne $digest) { throw 'Bare checksum failed.' }
        $sumText = "$digest  other.iso"
        Assert-Rejected { Resolve-VentoySource $row } 'Invalid sidecar'
        function Invoke-VentoyFetch { 'bad' }
        Assert-Rejected { Resolve-VentoySource $row } 'No matching publisher'
    }
    & {
        function Invoke-VentoyFetch { $catalog }
        $row = @{provider='windows11'; download='iso'; transform='none'; sha=256
                 base='https://example.org'; index='https://example.org/index'; file='Windows.iso'}
        $other = '0' * 64
        $catalog = "<td>English Arm64</td><td>$other</td>
<td>English International 64-bit</td><td>$other</td>
<td>English 64-bit</td><td>$digest</td>"
        if ((Resolve-VentoySource $row).checksum -ne $digest) { throw 'Wrong Windows edition.' }
        $catalog += "<td>English 64-bit</td><td>$other</td>"
        Assert-Rejected { Resolve-VentoySource $row } 'one English x64'
        $row = @{provider='server-eval'; transform='none'; selector='server.iso'; file='Server.iso'
                 approved_sha256=$digest; sha=256; base='https://example.org'}
        $catalog = 'https://software-static.download.prss.microsoft.com/example/server.iso'
        if ((Resolve-VentoySource $row).checksum -ne $digest) { throw 'Wrong Server digest.' }
        $catalog = 'https://software-static.download.prss.microsoft.com/example/changed.iso'
        Assert-Rejected { Resolve-VentoySource $row } 'release changed'
    }
    $valid = [IO.File]::ReadAllText($policy)
    [IO.File]::WriteAllText($policy,"$valid`r`n")
    Assert-VentoyMedia $media
    [IO.File]::WriteAllText($policy,$valid.Insert(24,"`r"))
    Assert-Rejected { Assert-VentoyMedia $media } 'strict Ventoy'
    [IO.File]::WriteAllText($policy,'{}')
    Assert-Rejected { Invoke-VentoyPlan $config $media Check $lab $lock '' } 'strict Ventoy'
    $config['manifest-sha256'] = 'invalid'
    Assert-Rejected { Read-VentoyLock $config (Join-Path $lab 'ventoy-manifest.lock.json') } 'changed manifest'
    if (Get-ChildItem ([IO.Path]::GetTempPath()) -Filter "ventoy-$id-*") { throw 'Scratch retained.' }
    'PowerShell offline tests passed.'
} finally {
    if ((Split-Path $lab -Leaf) -like 'ventoy-test-*') { Remove-Item -LiteralPath $lab -Recurse -Force }
}
