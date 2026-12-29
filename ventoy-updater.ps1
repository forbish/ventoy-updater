<#
.SYNOPSIS
Update images on one Ventoy USB from a trusted Windows host.
.DESCRIPTION
Use -Update -DryRun to preview or -Update to refresh. The updater checks
the manifest and the drive before writing. For Ventoy itself use Linux.
.PARAMETER Update
Refresh images on a mounted Ventoy USB.
.PARAMETER DryRun
Preview changes without writing to the drive.
.PARAMETER Generate
Create a starter YAML manifest without writing to USB.
.PARAMETER Deploy
Schedule weekly image updates with Task Scheduler.
.PARAMETER Version
Show the version.
.PARAMETER Help
Show common commands.
.PARAMETER Action
Validate checks the YAML. Doctor checks host requirements and optionally
the USB. Check compares images. Apply refreshes the partition. WriteLock
records a verified reference on the host. The default is Check.
.PARAMETER DriveLetter
Current drive letter of the exFAT data partition, without a colon.
.PARAMETER PartitionId
Expected GPT partition GUID recorded after verifying the physical USB.
.PARAMETER Locked
Use the trusted host lockfile instead of resolving live release metadata.
Incompatible with WriteLock.
.PARAMETER Reference
Directory of exact output files for locked replay. Defaults to
VENTOY_LOCK_SOURCE. Ignored during live refresh.
.PARAMETER Python
Python executable with PyYAML available in isolated mode. Defaults to python.
.EXAMPLE
.\ventoy-updater.ps1 -Update -DryRun
.EXAMPLE
.\ventoy-updater.ps1 -Update
.EXAMPLE
.\ventoy-updater.ps1 -Deploy
#>

#requires -Version 7.3
[CmdletBinding()]
param(
    [Alias('u')][switch]$Update,
    [Alias('n')][switch]$DryRun,
    [Alias('d')][switch]$Deploy,
    [Alias('g')][switch]$Generate,
    [switch]$Version,
    [Alias('h')][switch]$Help,
    [Parameter(Position=0)]
    [ValidateSet('Validate','Doctor','Check','Apply','WriteLock')]
    [string]$Action = 'Check',
    [ValidatePattern('^[A-Za-z]$')][string]$DriveLetter,
    [guid]$PartitionId,
    [switch]$Locked,
    [string]$Reference = $env:VENTOY_LOCK_SOURCE,
    [string]$Python = 'python'
)

# Run the shared, duplicate-key rejecting parser in isolated Python mode.
function Read-VentoyManifest($Directory, $Interpreter) {
    $parser = Join-Path $Directory 'ventoy-manifest.py'
    $manifest = Join-Path $Directory 'ventoy-manifest.yaml'
    $exe = (Get-Command $Interpreter -CommandType Application -ErrorAction Stop)[0].Source
    $json = & $exe -I $parser $manifest --fingerprint
    if ($LASTEXITCODE -ne 0) { throw 'Manifest validation failed.' }
    $json | ConvertFrom-Json -AsHashtable
}

# Require an exact match before trusting any path or checksum from the host lock.
function Read-VentoyLock($Config, $Path) {
    $item = Get-Item -LiteralPath $Path -Force
    if ($item.LinkType -or $item.Length -gt 1MB) { throw 'Unsafe lock file.' }
    $data = [IO.File]::ReadAllText($Path) | ConvertFrom-Json -AsHashtable
    if ($data.version -ne 1 -or $data.'manifest-sha256' -cne $Config.'manifest-sha256' -or
        $data.images -isnot [array] -or $data.images.Count -ne $Config.images.Count) {
        throw 'Invalid lock or changed manifest.'
    }
    for ($i = 0; $i -lt $Config.images.Count; $i++) {
        $row = $Config.images[$i]
        $entry = $data.images[$i]
        $converted = $row.transform -ne 'none' -or $row['download'] -eq 'esd'
        $hex = '\A[0-9a-f]{' + ($row.sha / 4) + '}\z'
        if ($entry.file -cne $row.file -or $entry.sha -ne $row.sha -or
            $entry.bytes -isnot [long] -or $entry.bytes -lt 1 -or $entry.bytes -gt 999999999999 -or
            $entry.converted -isnot [bool] -or $entry.converted -ne $converted -or
            $entry.checksum -isnot [string] -or $entry.checksum -cnotmatch $hex -or
            $entry.'source-checksum' -isnot [string] -or $entry.'source-checksum' -cnotmatch $hex -or
            ($row['approved_sha256'] -and $row.approved_sha256 -cne $entry.'source-checksum') -or
            (!$converted -and $entry.checksum -cne $entry.'source-checksum') -or
            ($converted -and $entry.url -ne '-') -or $entry.url -isnot [string] -or
            $entry.url -cnotmatch '\A(-|https://[^\s\p{Cc}]+)\z' -or $entry.release -notmatch '\A[^\s\p{Cc}]+\z') {
            throw "Invalid lock entry for $($row.file)"
        }
    }
    $data
}

# Identify a physical USB by GPT partition GUID, then pin the disk identity for this run.
function Get-VentoyIdentity($Media) {
    $part = Get-Partition -DriveLetter $Media.Letter
    $disk = Get-Disk -Number $part.DiskNumber
    $volume = Get-Volume -DriveLetter $Media.Letter
    if (!$part.Guid -or [guid]$part.Guid -ne $Media.Id -or $part.PartitionNumber -ne 1 -or
        $disk.BusType -ne 'USB' -or $disk.PartitionStyle -ne 'GPT' -or $disk.IsBoot -or $disk.IsSystem -or
        [string]::IsNullOrWhiteSpace($disk.UniqueId) -or $volume.FileSystem -ne 'exFAT') {
        throw 'Expected the specified GPT data partition on an exFAT Ventoy USB.'
    }
    # Disk numbers can change on reconnect. Only the hardware ID is durable.
    @{ DiskId=[string]$disk.UniqueId; Number=$disk.Number; VolumeId=$volume.UniqueId }
}

# Recheck both the device and the strict policy before changing the filesystem.
function Assert-VentoyMedia($Media) {
    $live = Get-VentoyIdentity $Media
    if ($live.DiskId -cne $Media.Identity.DiskId -or $live.Number -ne $Media.Identity.Number -or
        $live.VolumeId -cne $Media.Identity.VolumeId) { throw 'USB identity changed.' }
    $policy = Join-Path $Media.Root 'ventoy/ventoy.json'
    $expected = '{"control":[{"VTOY_SECURE_BOOT_POLICY":"1"}]}'
    if ((Get-Item -LiteralPath $policy).Length -gt 4096 -or
        [Text.Encoding]::ASCII.GetString([IO.File]::ReadAllBytes($policy)) -cnotmatch
            ('\A' + [regex]::Escape($expected) + '(?:\r?\n)?\z')) {
        throw 'Expected the strict Ventoy Secure Boot policy.'
    }
}

# Retain existing layouts. Split empty media only for manifests with non-ISO entries.
function Get-VentoyLayout($Root, $Rows) {
    $flat = @{iso=''; disk=''}
    $split = @{iso='iso-files'; disk='qcow2-files'}
    if ([IO.Directory]::Exists("$Root/iso-files") -or [IO.Directory]::Exists("$Root/qcow2-files")) { return $split }
    if ([IO.Directory]::Exists("$Root/ISO") -or [IO.Directory]::Exists("$Root/Cluster")) {
        return @{iso='ISO/Managed'; disk='Cluster/Managed'}
    }
    if (@($Rows.file) -notmatch '\.iso$' -and
        !(Get-ChildItem -LiteralPath $Root -Force -File | Where-Object Name -Match '\.(iso|img|qcow2)(\.part)?$')) {
        return $split
    }
    $flat
}

# Use curl's TLS and redirect restrictions for both discovery and image retrieval.
function Invoke-VentoyFetch {
    $result = & curl.exe -q --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --connect-timeout 20 --retry 2 @args
    if ($LASTEXITCODE -ne 0) { throw "Publisher request failed ($LASTEXITCODE)." }
    $result -join [Environment]::NewLine
}

# Select the newest safe filename with numeric version components.
function Select-VentoyRelease($Names, $Pattern) {
    $selected = $Names | Where-Object {
        $_ -cmatch '\A[A-Za-z0-9][A-Za-z0-9._-]*\z' -and $_ -cmatch $Pattern
    } | Sort-Object { [regex]::Replace($_, '\d+', { param($m) $m.Value.PadLeft(24,'0') }) } | Select-Object -Last 1
    if (!$selected) { throw 'No matching publisher release.' }
    $selected
}

# Resolve direct artifacts using publisher metadata or a host-approved SHA-256.
function Resolve-VentoySource($Row) {
    if ($Row.transform -ne 'none' -or $Row['download'] -eq 'esd') {
        throw "Use -Locked and -Reference with the Linux conversion of $($Row.file)."
    }
    $name = $Row.provider
    $hash = $Row['approved_sha256']
    $url = $Row.base
    $digits = $Row.sha / 4
    if ($name -in 'sums','sidecar','windows11','github') {
        $catalog = Invoke-VentoyFetch --max-time 90 --max-filesize 2097152 $Row.index
    }
    switch ($Row.provider) {
        'local' { $url = '-' }
        'pinned' {}
        'sums' {
            $sums = [Collections.Generic.Dictionary[string,string]]::new()
            foreach ($line in $catalog -split '\r?\n') {
                if ($line -match "^([a-f0-9]{$digits})\s+\*?(\S+)\s*$") { $sums.Add($Matches[2],$Matches[1]) }
            }
            $name = Select-VentoyRelease $sums.Keys $Row.selector
            $hash = $sums[$name]
            $url = "$($Row.base)/$name"
        }
        'sidecar' {
            $names = [regex]::Matches($catalog,'href="([A-Za-z0-9._-]+)"') | ForEach-Object { $_.Groups[1].Value }
            $name = Select-VentoyRelease $names $Row.selector
            $url = "$($Row.base)/$name"
            $sum = Invoke-VentoyFetch --max-time 90 --max-filesize 4096 "$url.sha$($Row.sha)"
            if ($sum -cnotmatch ('\A\s*([a-fA-F0-9]{'+$digits+'})(?:[ \t]+\*?'+[regex]::Escape($name)+')?\s*\z')) { throw 'Invalid sidecar.' }
            $hash = $Matches[1]
        }
        'github' {
            $release = $catalog | ConvertFrom-Json
            $name = $release.tag_name
            $url = "$($Row.base)/$name/$($Row.selector)"
            $asset = @($release.assets | Where-Object { $_.name -ceq $Row.selector -and $_.browser_download_url -ceq $url })
            if ($release.draft -ne $false -or $release.prerelease -ne $false -or $name -cnotmatch '^v\d+\.\d+\.\d+$' -or
                $asset.Count -ne 1 -or $asset[0].size -le 0 -or $asset[0].digest -cnotmatch '^sha256:([0-9a-f]{64})$') {
                throw 'Invalid release metadata.'
            }
            $hash = $Matches[1]
        }
        'server-eval' {
            $name = $Row.selector
            $url = Invoke-VentoyFetch --head --max-time 90 --output NUL --write-out '%{url_effective}' $Row.base
            if ($url -cnotmatch ('\Ahttps://software-static\.download\.prss\.microsoft\.com/.+/'+[regex]::Escape($name)+'\z')) {
                throw 'Server evaluation release changed. Review its filename and SHA-256.'
            }
        }
        'windows11' {
            $rows = [regex]::Matches($catalog,'(?i)<td>\s*English 64-bit\s*</td>\s*<td>([a-f0-9]{64})</td>')
            if ($rows.Count -ne 1) { throw 'Expected one English x64 ISO checksum.' }
            $hash = $rows[0].Groups[1].Value
            $url = '-'
        }
        default { throw "Unsupported provider $name" }
    }
    if ($hash -notmatch ('\A[a-f0-9]{'+$digits+'}\z')) { throw 'Missing or invalid digest.' }
    @{file=$Row.file; sha=$Row.sha; checksum=$hash.ToLowerInvariant(); 'source-checksum'=$hash.ToLowerInvariant()
      bytes=0; release=$name; url=$url; converted=$false}
}

# Check the installed artifact, including the locked length when supplied.
function Test-VentoyImage($Path, $Entry) {
    if (![IO.File]::Exists($Path)) { return $false }
    $length = (Get-Item -LiteralPath $Path -Force).Length
    if (!$length -or ($Entry.bytes -and $Entry.bytes -ne $length)) { return $false }
    (Get-FileHash -LiteralPath $Path -Algorithm "SHA$($Entry.sha)").Hash -eq $Entry.checksum
}

# Rollback represents exact prior filesystem state, including a zero-byte
# placeholder. Installable images still require nonempty verified content.
function Test-VentoyPrevious($Path, $Snapshot) {
    if (![IO.File]::Exists($Path) -or $Snapshot.sha -ne 256 -or
        (Get-Item -LiteralPath $Path -Force).Length -ne $Snapshot.bytes) { return $false }
    (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash -eq $Snapshot.checksum
}

# Leave the same free-space reserve for host copies as for downloads.
function Copy-VentoyHostImage($Source, $Stage) {
    $bytes = (Get-Item -LiteralPath $Source).Length
    if ((Get-VentoySpace ([IO.Path]::GetDirectoryName($Stage))) -lt ($bytes + 512MB)) { throw 'Insufficient host space.' }
    [IO.File]::Copy($Source,$Stage)
}

# Locate a local reference or stage a bounded HTTPS download on the host.
function Save-VentoyImage($Plan, $Directory, $ReferenceRoot, $Stage) {
    $row = $Plan.Row
    $entry = $Plan.Entry
    if ($ReferenceRoot) {
        foreach ($folder in '', 'iso-files', 'qcow2-files', 'ISO/Managed', 'Cluster/Managed') {
            $candidate = Join-Path $ReferenceRoot $folder $row.file
            if ([IO.File]::Exists($candidate)) { return Copy-VentoyHostImage $candidate $Stage }
        }
    }
    if ($row.provider -eq 'local') {
        return Copy-VentoyHostImage ([IO.Path]::GetFullPath($row.selector,$Directory)) $Stage
    }
    if ($row.provider -eq 'windows11' -and !$entry.converted -and $env:VENTOY_WINDOWS11_ISO) {
        return Copy-VentoyHostImage $env:VENTOY_WINDOWS11_ISO $Stage
    }
    if ($entry.url -eq '-') { throw "Missing exact reference for $($row.file)" }
    $limit = (Get-VentoySpace ([IO.Path]::GetDirectoryName($Stage))) - 512MB
    if ($limit -le 0 -or $entry.bytes -gt $limit) { throw 'Insufficient host space.' }
    if ($entry.bytes) { $limit = $entry.bytes }
    Receive-VentoyImage $entry $Stage $limit
}

# Retry interrupted transfers only when curl appended data. The caller always
# verifies the complete SHA, including a disconnect after the last byte.
function Receive-VentoyImage($Entry, $Stage, $Limit) {
    $before = 0
    for ($resume = 0; $resume -le 3; $resume++) {
        try {
            $null = Invoke-VentoyFetch --retry 0 --max-time 7200 --max-filesize $Limit --continue-at - --output $Stage $Entry.url
            return
        } catch {
            if (![IO.File]::Exists($Stage)) { throw }
            $after = [IO.FileInfo]::new($Stage).Length
            if ($Entry.bytes -and $after -eq $Entry.bytes) { return }
            if ($after -le $before -or $resume -eq 3 -or $after -ge $Limit) { throw }
            $before = $after
        }
    }
}

# Only verification failures and failed USB writes allow a fresh transaction.
function Stop-VentoyTransfer($Reason) {
    $failure = [IO.IOException]::new($Reason)
    $failure.Data['VentoyRetry'] = $true
    throw $failure
}

# Use exclusive creation and flush before validating either a host or USB copy.
function Copy-VentoyFile($Source, $Destination) {
    $out = [IO.File]::Open($Destination,'CreateNew','Write','None')
    try {
        $stream = [IO.File]::OpenRead($Source)
        try { $stream.CopyTo($out); $out.Flush($true) } finally { $stream.Dispose() }
    } finally { $out.Dispose() }
}

# Commit the partition-relative destination and digests before any USB changes.
# Keep signed URLs and source paths out of the per-user recovery record.
function Start-VentoyTransaction($Media, $Target, $Old, $Entry, $Reclaim) {
    [void][IO.Directory]::CreateDirectory($Media.State)
    $record = @{
        id = [string]$Media.Id
        diskId = $Media.Identity.DiskId
        relative = [IO.Path]::GetRelativePath($Media.Root,$Target).Replace('\','/')
        token = [guid]::NewGuid().ToString('N')
        old = $Old
        image = @{sha=$Entry.sha; bytes=$Entry.bytes; checksum=$Entry.checksum}
        reclaim = $Reclaim
    }
    $path = Join-Path $Media.State 'pending.json'
    $temp = Join-Path $Media.State "$($record.token).tmp"
    $data = [Text.Encoding]::UTF8.GetBytes(($record | ConvertTo-Json))
    $out = [IO.File]::Open($temp,'CreateNew','Write','None')
    try {
        try { $out.Write($data); $out.Flush($true) } finally { $out.Dispose() }
        [IO.File]::Move($temp,$path)
    } finally { [IO.File]::Delete($temp) }
    $record
}

# Reconstruct the journal's sibling name without exceeding exFAT's leaf limit.
# Preserve existing transactions wherever the original name could have existed.
function Get-VentoyPartialPath($Target, $Token) {
    $suffix = ".$Token.part"
    if ([IO.Path]::GetFileName($Target).Length + $suffix.Length -le 255) {
        return "$Target$suffix"
    }
    Join-Path ([IO.Path]::GetDirectoryName($Target)) "ventoy-$Token.part"
}

# Under the partition mutex, finish a prior publish or restore a verified backup.
# An unexpected destination or missing evidence leaves the journal intact.
function Repair-VentoyTransaction($Media, $Mode) {
    $path = Join-Path $Media.State 'pending.json'
    if (!(Test-Path -LiteralPath $path)) { return }
    if ($Mode -ne 'Apply') { throw "Pending recovery at $path. Run -Update first." }
    $record = [IO.File]::ReadAllText($path) | ConvertFrom-Json -AsHashtable
    # A cloned GPT can present the same partition GUID on different hardware.
    if ($record['diskId'] -isnot [string] -or $record.diskId -cne $Media.Identity.DiskId) {
        throw "Cannot confirm original disk identity. Preserve and inspect $path"
    }
    if ($record.id -ne [string]$Media.Id -or $record.token -cnotmatch '\A[a-f0-9]{32}\z' -or
        $record.relative -notmatch '\A(?:(?:iso-files|qcow2-files|ISO/Managed|Cluster/Managed)/)?[a-z0-9][a-z0-9 ._()+&''-]*\.(iso|img|qcow2)\z') {
        throw "Inspect invalid recovery record at $path"
    }
    $target = Join-Path $Media.Root $record.relative
    $partial = Get-VentoyPartialPath $target $record.token
    $backup = Join-Path $Media.State "$($record.token).rollback"
    Assert-VentoyMedia $Media
    if ([IO.File]::Exists($target)) {
        if (!(Test-VentoyImage $target $record.image) -and
            (!$record.old -or !(Test-VentoyPrevious $target $record.old))) {
            throw "Destination changed. Inspect $path before continuing."
        }
    } elseif ($record.old) {
        if (!$record.reclaim -or !(Test-VentoyPrevious $backup $record.old)) {
            throw "Cannot verify rollback at $backup"
        }
        Assert-VentoyMedia $Media
        [IO.File]::Delete($partial)
        Copy-VentoyFile $backup $partial
        if (!(Test-VentoyPrevious $partial $record.old)) { throw "Rollback copy failed. Inspect $path" }
        Assert-VentoyMedia $Media
        [IO.File]::Move($partial,$target)
        Write-Host "Restored: $target"
    }
    Assert-VentoyMedia $Media
    [IO.File]::Delete($partial)
    [IO.File]::Delete($backup)
    [IO.File]::Delete($path)
}

# Verify staging first. Reclaim space only after durable rollback verification.
function Publish-VentoyImage($Media, $Plan, $Stage) {
    $target = $Plan.Target
    $entry = $Plan.Entry
    $old = $null
    if (!(Test-VentoyImage $Stage $entry)) { Stop-VentoyTransfer 'Source verification failed.' }
    Assert-VentoyMedia $Media
    if ([IO.Path]::Exists("$target.part")) { throw "Inspect existing partial at $target.part" }
    $size = (Get-Item -LiteralPath $Stage).Length
    $free = Get-VentoySpace $Media.Root
    $existing = [IO.File]::Exists($target)
    $available = $free
    if ($existing) {
        $old = @{sha=256; bytes=(Get-Item -LiteralPath $target).Length; checksum=(Get-FileHash -LiteralPath $target).Hash}
        $available += $old.bytes
    }
    if ($available -lt $size + 512MB) { throw 'Insufficient USB space.' }
    $reclaim = $free -lt $size + 512MB
    $record = Start-VentoyTransaction $Media $target $old $entry $reclaim
    $partial = Get-VentoyPartialPath $target $record.token
    $backup = Join-Path $Media.State "$($record.token).rollback"
    try {
        if ($reclaim) {
            if ((Get-VentoySpace $Media.State) -lt ($old.bytes + 512MB)) { throw 'Insufficient host rollback space.' }
            Copy-VentoyFile $target $backup
            if (!(Test-VentoyPrevious $backup $old)) { throw 'Rollback verification failed.' }
            Assert-VentoyMedia $Media
            [IO.File]::Delete($target)
        }
        Assert-VentoyMedia $Media
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        try { Copy-VentoyFile $Stage $partial }
        catch [IO.IOException] { Stop-VentoyTransfer 'USB copy failed.' }
        if (!(Test-VentoyImage $partial $entry)) { Stop-VentoyTransfer 'USB verification failed.' }
        if ($existing -and !$reclaim -and !(Test-VentoyPrevious $target $old)) { throw 'Destination changed.' }
        Assert-VentoyMedia $Media
        [IO.File]::Move($partial,$target,($existing -and !$reclaim))
    } finally {
        Repair-VentoyTransaction $Media Apply
    }
}

# Return usable filesystem bytes for the data partition.
function Get-VentoySpace($Root) { [IO.DriveInfo]::new($Root).AvailableFreeSpace }

# Record a summary on the verified volume without exposing paths or signed URLs.
function Write-VentoyFailure($Media, $Plan, $Attempt, $Reason) {
    try {
        Assert-VentoyMedia $Media
        $path = Join-Path $Media.Root 'ventoy-updater.log'
        $name = [IO.Path]::GetFileName($Plan.Target)
        $stamp = [datetime]::UtcNow.ToString('u')
        [IO.File]::AppendAllText($path, "$stamp image=`"$name`" attempts=$Attempt reason=`"$Reason`"`n")
    } catch { Write-Warning 'Could not record the failure on the expected USB.' }
}

# Publish-VentoyImage repairs its journal before returning. Retry only after
# successful recovery, with a fresh scratch directory and the same approved SHA.
function Update-VentoyImage($Media, $Plan, $Directory, $ReferenceRoot) {
    for ($attempt = 1; $attempt -le 2; $attempt++) {
        Assert-VentoyMedia $Media
        $scratch = [IO.Directory]::CreateTempSubdirectory("ventoy-$($Media.Id)-").FullName
        $stage = Join-Path $scratch 'image'
        try {
            Save-VentoyImage $Plan $Directory $ReferenceRoot $stage
            Publish-VentoyImage $Media $Plan $stage
            return
        } catch {
            $retry = $_.Exception.Data['VentoyRetry']
            if ($retry -and $attempt -eq 1) { continue }
            $reason = if ($retry) { $_.Exception.Message } else { 'Image transaction failed. See host diagnostics.' }
            Write-VentoyFailure $Media $Plan $attempt $reason
            throw
        } finally {
            [IO.File]::Delete($stage)
            [IO.Directory]::Delete($scratch)
        }
    }
}

# Check live inputs only after any pending USB transaction has been repaired.
function Assert-VentoyInputs($Config, $Directory) {
    $null = Get-Command curl.exe
    foreach ($row in $config.images) {
        if ($row.transform -ne 'none' -or $row['download'] -eq 'esd') { throw "Use Linux to convert $($row.file), or run -Update -Locked with a prepared reference." }
        if ($row.provider -eq 'local' -and !(Test-VentoyImage ([IO.Path]::GetFullPath($row.selector,$Directory)) @{
            sha=256; bytes=0; checksum=$row.approved_sha256
        })) { throw "Bad local image for $($row.file)" }
    }
}

# Resolve the entire set before starting writes. Never prune unrelated or legacy media.
function Invoke-VentoyPlan($Config, $Media, $Mode, $Directory, $Lock, $ReferenceRoot, $Preflight = $false) {
    # Only a validated lock authorizes reference lookup, even when inherited from the environment.
    if (!$Lock) { $ReferenceRoot = $null }
    Repair-VentoyTransaction $Media $Mode
    if ($Preflight -and !$Lock) { Assert-VentoyInputs $Config $Directory }
    $layout = Get-VentoyLayout $Media.Root $Config.images
    $plans = for ($i = 0; $i -lt $Config.images.Count; $i++) {
        $row = $Config.images[$i]
        $entry = if ($Lock) { $Lock.images[$i] } else { Resolve-VentoySource $row }
        $target = Join-Path $Media.Root $layout[$row.folder] $row.file
        @{Row=$row; Entry=$entry; Target=$target}
    }
    foreach ($plan in $plans) {
        Assert-VentoyMedia $Media
        if (Test-VentoyImage $plan.Target $plan.Entry) {
            $plan.Entry.bytes = (Get-Item -LiteralPath $plan.Target).Length
            Write-Host "Current: $($plan.Target)"
        } elseif ($Mode -eq 'Apply') {
            Update-VentoyImage $Media $plan $Directory $ReferenceRoot
            Write-Host "Updated: $($plan.Target)"
        } elseif ($Mode -eq 'WriteLock') {
            throw "Cannot lock an unverified image at $($plan.Target)"
        } else { Write-Host "Available: $($plan.Target)" }
    }
    if ($Mode -eq 'WriteLock') {
        Assert-VentoyMedia $Media
        $data = @{version=1; 'manifest-sha256'=$Config.'manifest-sha256'; images=@($plans | ForEach-Object { $_.Entry })}
        $path = Join-Path $Directory 'ventoy-manifest.lock.json'
        $temp = Join-Path $Directory ".ventoy-lock.$([guid]::NewGuid())"
        try {
            [IO.File]::WriteAllText($temp, ($data | ConvertTo-Json -Depth 6))
            $null = Read-VentoyLock $Config $temp
            [IO.File]::Move($temp,$path,$true)
        } finally { [IO.File]::Delete($temp) }
    }
}

# Match mounted USB data volumes with a Ventoy EFI sibling. A scheduled
# run follows the partition GUID even when Windows reassigns drive letters.
function Find-VentoyPartition([string]$Letter, [guid]$Expected) {
    $candidates = @(foreach ($part in Get-Partition) {
        if (!$part.DriveLetter -or $part.PartitionNumber -ne 1 -or !$part.Guid) { continue }
        if ($Letter -and $part.DriveLetter -ne $Letter) { continue }
        if ($Expected -ne [guid]::Empty -and [guid]$part.Guid -ne $Expected) { continue }
        $disk = Get-Disk -Number $part.DiskNumber
        if ($disk.BusType -ne 'USB' -or $disk.PartitionStyle -ne 'GPT' -or $disk.IsBoot -or $disk.IsSystem) { continue }
        if ((Get-Volume -DriveLetter $part.DriveLetter).FileSystem -ne 'exFAT') { continue }
        $efi = Get-Partition -DiskNumber $part.DiskNumber -PartitionNumber 2 -ErrorAction SilentlyContinue
        if (!$efi) { continue }
        $volume = Get-Volume -Partition $efi -ErrorAction SilentlyContinue
        if ($volume -and $volume.FileSystemLabel -eq 'VTOYEFI') { $part }
    })
    if (!$candidates.Count) { throw 'No matching mounted Ventoy USB found.' }
    if ($candidates.Count -ne 1) { throw 'Several Ventoy sticks found. Supply -DriveLetter or -PartitionId.' }
    $candidates[0]
}

# Keep the scheduled command under the signed-in account and pin its partition.
function Install-VentoySchedule($Media, $Interpreter) {
    $name = "ventoy-refresh-$($Media.Id)"
    $marker = "Managed by ventoy-updater for $($Media.Id)"
    $existing = Get-ScheduledTask -TaskPath '\' | Where-Object TaskName -eq $name
    if ($existing -and $existing.Description -cne $marker) { throw "Unrecognized task $name." }
    $exe = (Get-Command $Interpreter -CommandType Application -ErrorAction Stop)[0].Source
    $arguments = '-NoProfile -NonInteractive -File "{0}" -Update -PartitionId {1} -Python "{2}"' -f $PSCommandPath,$Media.Id,$exe
    $job = New-ScheduledTaskAction -Execute (Join-Path $PSHOME 'pwsh.exe') -Argument $arguments
    $when = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At '03:25'
    $account = [Security.Principal.WindowsIdentity]::GetCurrent().Name
    $owner = New-ScheduledTaskPrincipal -UserId $account -LogonType Interactive -RunLevel Limited
    $null = Register-ScheduledTask -TaskName $name -TaskPath '\' -Action $job -Trigger $when -Principal $owner -Description $marker -Force:([bool]$existing)
    "Scheduled $name on Sundays at 03:25 while signed in."
}

# Serialize runs per partition and keep all trusted inputs and scratch on the host.
function Invoke-VentoyUpdater {
    $ErrorActionPreference = 'Stop'
    Set-StrictMode -Version Latest
    if ($Help) {
        return 'ventoy-updater.ps1 -Update [-DryRun] [-DriveLetter X]
ventoy-updater.ps1 -Deploy [-DriveLetter X]

  -u  -Update   Refresh managed images
  -n  -DryRun   Preview changes
  -g  -Generate Choose starter images and preview a new manifest
  -d  -Deploy   Schedule weekly image updates
  -Verbose  -Debug  -Version  -Help'
    }
    if ($Version) { return 'forbish/ventoy-updater v0.1.0-dev' }
    if ($Generate) {
        if ($legacyAction -or $Update -or $DryRun -or $Deploy -or $Locked -or $PartitionId -or $DriveLetter) {
            throw 'Choose -Generate by itself.'
        }
        $exe = (Get-Command $Python -CommandType Application -ErrorAction Stop)[0].Source
        & $exe -I (Join-Path $PSScriptRoot 'ventoy-manifest.py') (Join-Path $PSScriptRoot 'ventoy-manifest.yaml') --generate
        if ($LASTEXITCODE -ne 0) { throw 'Manifest was not created.' }
        return
    }
    $routine = $Update -or $DryRun -or $Deploy
    if ($routine) {
        if ($legacyAction -or ($Deploy -and ($Update -or $DryRun -or $Locked))) {
            throw 'Choose -Update [-DryRun] or -Deploy.'
        }
        $Action = if ($DryRun) { 'Check' } else { 'Apply' }
    }
    if ($Locked -and $Action -eq 'WriteLock') { throw 'WriteLock requires live sources.' }
    $config = Read-VentoyManifest $PSScriptRoot $Python
    $lock = if ($Locked) { Read-VentoyLock $config (Join-Path $PSScriptRoot 'ventoy-manifest.lock.json') }
    if ($Action -eq 'Validate') { return "Valid manifest ($($config.images.Count) images)." }
    if (!$IsWindows) { throw 'Use the POSIX command on Linux.' }
    if ($routine -or $Action -eq 'Doctor') {
        foreach ($tool in 'Get-Partition','Get-Volume','Get-Disk') { $null = Get-Command $tool }
        if (!$Locked -and ($Deploy -or $Action -eq 'Doctor')) { Assert-VentoyInputs $config $PSScriptRoot }
        if (!$routine -and !$DriveLetter -and !$PartitionId) { return 'Host checks passed.' }
        if ($routine) {
            $expected = if ($PartitionId) { $PartitionId } else { [guid]::Empty }
            $selected = Find-VentoyPartition $DriveLetter $expected
            $DriveLetter = $selected.DriveLetter
            $PartitionId = [guid]$selected.Guid
            Write-Verbose "Selected drive $DriveLetter for $PartitionId"
            Write-Debug "Operation $Action, manifest contains $($config.images.Count) images"
        }
    }
    if (!$DriveLetter -or !$PartitionId -or $PartitionId -eq [guid]::Empty) { throw 'Supply -DriveLetter and -PartitionId.' }
    $media = @{Root=($DriveLetter + ':\'); Letter=$DriveLetter; Id=$PartitionId}
    $media.State = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'ventoy-updater/state' ([string]$PartitionId)
    foreach ($path in $PSScriptRoot,[IO.Path]::GetTempPath(),$media.State) {
        if ([IO.Path]::GetPathRoot($path) -eq $media.Root) { throw 'Keep tools and temporary storage off the target.' }
    }
    $mutex = [Threading.Mutex]::new($false,"Global\ventoy-updater-$PartitionId")
    try {
        if (!$mutex.WaitOne(0)) { throw 'Another updater is running.' }
        try {
            $media.Identity = Get-VentoyIdentity $media
            Assert-VentoyMedia $media
            if ($Action -eq 'Doctor') { Repair-VentoyTransaction $media $Action; return 'Host and media checks passed.' }
            if ($Deploy) {
                Repair-VentoyTransaction $media Check
                return Install-VentoySchedule $media $Python
            }
            Invoke-VentoyPlan $config $media $Action $PSScriptRoot $lock $Reference $routine
        } finally { $mutex.ReleaseMutex() }
    } finally { $mutex.Dispose() }
}

if ($MyInvocation.InvocationName -ne '.') {
    if (!$PSBoundParameters.Count) { $Help = $true }
    $legacyAction = $PSBoundParameters.ContainsKey('Action')
    Invoke-VentoyUpdater
}
