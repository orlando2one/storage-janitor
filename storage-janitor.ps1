<#
.SYNOPSIS
  Storage Janitor: finds old junk files and, with -Apply, deletes them.

.DESCRIPTION
  Default run is a DRY RUN: it lists what would be removed and how much space
  that frees. Nothing is deleted unless you pass -Apply.

  What it cleans:
    - Your temp folder (%TEMP%)            files older than -TempDays     (deleted)
    - Windows temp (C:\Windows\Temp)       files older than -TempDays     (deleted; needs admin for most files)
    - Crash dumps (%LOCALAPPDATA%\CrashDumps) older than -TempDays        (deleted)
    - Recycle Bin                          items binned over -RecycleDays ago (deleted for good)
    - Downloads (OFF by default)           files older than -DownloadsDays (sent to Recycle Bin, not deleted)
    - Downloaded clips (Downloads\clip_NN_*.mp4) older than -ClipDays (deleted; only that exact name pattern)
    - GTA 6 clips (clips_dir in config.json, default %USERPROFILE%\GTA6-Clips) .mp4/.wav older than -ClipDays (deleted). Leaves the
      clipper's scripts, state files and the live recording buffer alone.

  Never touches: Documents, Desktop, Pictures, Videos, Music, program folders.
  Protected anywhere (even inside temp or Downloads):
    - Obsidian vaults (read from %APPDATA%\obsidian\obsidian.json) and any folder holding .obsidian
    - Claude folders: ~\.claude, %APPDATA%\Claude, %LOCALAPPDATA%\Claude-Data, %LOCALAPPDATA%\AnthropicClaude, %TEMP%\claude
    - Folders listed under "protect" in config.json (config.example.json protects ~\projects)
    - Any project folder holding .claude, CLAUDE.md or .git
    - Anything passed with -Protect
  Recycle Bin items whose original location is protected are kept too.
  Skips files that are locked or that it lacks rights to. Does not follow links/junctions.

.EXAMPLE
  .\storage-janitor.ps1                          # dry run, shows what would go
  .\storage-janitor.ps1 -Apply                   # really delete
  .\storage-janitor.ps1 -DownloadsDays 90        # also include Downloads older than 90 days (dry run)
  .\storage-janitor.ps1 -ClipDays 1              # GTA 6 clips go after 1 day instead of 3
  .\storage-janitor.ps1 -Install                 # daily automatic run, 03:00
  .\storage-janitor.ps1 -Uninstall               # remove the daily run
#>
[CmdletBinding()]
param(
    [switch]$Apply,
    [switch]$Install,
    [switch]$Uninstall,
    [int]$TempDays = 7,
    [int]$RecycleDays = 30,
    [int]$DownloadsDays = 0,  # 0 = leave Downloads alone
    [int]$ClipDays = 3,       # 0 = leave GTA 6 clips alone
    [string[]]$Protect = @()  # extra folders never to touch
)

$ErrorActionPreference = 'Stop'
$TaskName   = 'StorageJanitor'
# In the user profile, not %LOCALAPPDATA%: packaged apps can see a private copy of AppData,
# and the scheduled task must find the same file Windows sees.
$InstallDir = Join-Path $env:USERPROFILE 'StorageJanitor'
$LogDir     = Join-Path $InstallDir 'logs'

# ---------- settings: config.json next to this script, else config.example.json ----------
$Cfg = $null
foreach ($n in 'config.json', 'config.example.json') {
    $p = Join-Path $PSScriptRoot $n
    if (-not $Cfg -and (Test-Path -LiteralPath $p)) { try { $Cfg = Get-Content -LiteralPath $p -Raw | ConvertFrom-Json } catch { } }
}
function Expand-Home([string]$p) {
    if ($p -like '~*') { return Join-Path $env:USERPROFILE $p.Substring(1).TrimStart('\', '/') }
    return $p
}
# Folder with rendered GTA 6 clips ("" in the config = no clip folder to clean)
$ClipsDir = if ($Cfg -and $null -ne $Cfg.clips_dir) { Expand-Home $Cfg.clips_dir } else { Join-Path $env:USERPROFILE 'GTA6-Clips' }
if ($Cfg -and $Cfg.protect) { $Protect = @($Protect) + @($Cfg.protect | ForEach-Object { Expand-Home $_ }) }

# ---------- install / uninstall ----------
if ($Uninstall) {
    Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
    Write-Host "Scheduled task '$TaskName' removed. Script and logs remain in $InstallDir."
    return
}

if ($Install) {
    New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
    $target = Join-Path $InstallDir 'storage-janitor.ps1'
    if ($PSCommandPath -ne $target) {
        Copy-Item -LiteralPath $PSCommandPath -Destination $target -Force
        foreach ($n in 'config.json', 'config.example.json') {   # the task reads its settings next to the script
            $c = Join-Path $PSScriptRoot $n
            if (Test-Path -LiteralPath $c) { Copy-Item -LiteralPath $c -Destination (Join-Path $InstallDir $n) -Force }
        }
    }

    $taskArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$target`" -Apply " +
                "-TempDays $TempDays -RecycleDays $RecycleDays -DownloadsDays $DownloadsDays -ClipDays $ClipDays"
    if ($Protect) { $taskArgs += ' -Protect ' + (($Protect | ForEach-Object { "`"$_`"" }) -join ',') }
    $action   = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $taskArgs
    $trigger  = New-ScheduledTaskTrigger -Daily -At 3am
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Settings $settings `
        -Description 'Deletes old temp files and old Recycle Bin items. Installed by storage-janitor.ps1.' -Force | Out-Null

    Write-Host "Installed. Runs daily at 03:00 (or next time the PC is on)."
    Write-Host "  Script: $target"
    Write-Host "  Logs:   $LogDir"
    $dl = if ($DownloadsDays -gt 0) { "> $DownloadsDays d (to Recycle Bin)" } else { 'off' }
    Write-Host "  Rules:  temp > $TempDays d, recycle bin > $RecycleDays d, downloads $dl, GTA 6 clips > $ClipDays d"
    return
}

# ---------- helpers ----------
New-Item -ItemType Directory -Force -Path $LogDir -ErrorAction SilentlyContinue | Out-Null
$LogFile = Join-Path $LogDir ("run-{0:yyyyMMdd-HHmmss}.log" -f (Get-Date))

function Write-Log([string]$msg) {
    Write-Host $msg
    try { Add-Content -LiteralPath $LogFile -Value $msg } catch { }
}

function Format-Size([double]$bytes) {
    if ($bytes -ge 1GB) { '{0:N2} GB' -f ($bytes / 1GB) }
    elseif ($bytes -ge 1MB) { '{0:N1} MB' -f ($bytes / 1MB) }
    else { '{0:N0} KB' -f ($bytes / 1KB) }
}

function Get-FreeSpace { (Get-PSDrive -Name ($env:SystemDrive.TrimEnd(':'))).Free }

Add-Type -AssemblyName Microsoft.VisualBasic

function Get-DownloadsPath {
    try { (New-Object -ComObject Shell.Application).NameSpace('shell:Downloads').Self.Path }
    catch { Join-Path $env:USERPROFILE 'Downloads' }
}

# ---------- protected folders ----------
$ProtectedRoots = [System.Collections.Generic.List[string]]::new()
function Add-Protected([string]$p) {
    if ($p) { $ProtectedRoots.Add(([IO.Path]::GetFullPath($p)).TrimEnd('\') + '\') }
}
foreach ($p in @(
    (Join-Path $env:USERPROFILE '.claude'),
    (Join-Path $env:APPDATA 'Claude'),
    (Join-Path $env:LOCALAPPDATA 'Claude-Data'),
    (Join-Path $env:LOCALAPPDATA 'AnthropicClaude'),
    (Join-Path $env:TEMP 'claude')
) + $Protect) { Add-Protected $p }

$obsidianConfig = Join-Path $env:APPDATA 'obsidian\obsidian.json'
if (Test-Path -LiteralPath $obsidianConfig) {
    try {
        (Get-Content -LiteralPath $obsidianConfig -Raw | ConvertFrom-Json).vaults.PSObject.Properties |
            ForEach-Object { Add-Protected $_.Value.path }
    } catch { }
}

# Any folder under $root that holds a project/vault marker becomes protected.
function Add-MarkedFolders([string]$root) {
    Get-ChildItem -LiteralPath $root -Recurse -Force -Attributes !ReparsePoint -ErrorAction SilentlyContinue |
        Where-Object { ($_.PSIsContainer -and $_.Name -in '.obsidian', '.claude', '.git') -or
                       (-not $_.PSIsContainer -and $_.Name -eq 'CLAUDE.md') } |
        ForEach-Object { Add-Protected (Split-Path $_.FullName -Parent) }
}

function Test-Protected([string]$path) {
    $full = ([IO.Path]::GetFullPath($path)).TrimEnd('\') + '\'
    foreach ($root in $ProtectedRoots) {
        if ($full.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
    return $false
}

# ---------- rules ----------
$rules = @(
    @{ Name = 'User temp';    Path = $env:TEMP;                                Days = $TempDays;      Mode = 'Delete';  UseCreation = $false }
    @{ Name = 'Windows temp'; Path = (Join-Path $env:SystemRoot 'Temp');       Days = $TempDays;      Mode = 'Delete';  UseCreation = $false }
    @{ Name = 'Crash dumps';  Path = (Join-Path $env:LOCALAPPDATA 'CrashDumps'); Days = $TempDays;    Mode = 'Delete';  UseCreation = $false }
    # Clips saved from the clipper dashboard land in Downloads as clip_NN_title.mp4. Same retention as GTA6-Clips.
    @{ Name = 'Downloaded clips'; Path = (Get-DownloadsPath);                  Days = $ClipDays;      Mode = 'Delete';  UseCreation = $true
       Extensions = @('.mp4'); NameRegex = '^clip_\d{2}_.+\.mp4$'; NoPrune = $true }
    @{ Name = 'Downloads';    Path = (Get-DownloadsPath);                      Days = $DownloadsDays; Mode = 'Recycle'; UseCreation = $true  }
    # Finished clips only; the live recorder's buffer\ segments and all scripts/state stay.
    @{ Name = 'GTA 6 clips';  Path = $ClipsDir;                               Days = $ClipDays;     Mode = 'Delete';  UseCreation = $false
       Extensions = @('.mp4', '.wav'); ExcludeRegex = '\\buffer\\'; NoPrune = $true }
)

$modeLabel = if ($Apply) { 'APPLY (deleting)' } else { 'DRY RUN (nothing deleted)' }
Write-Log ("Storage Janitor  {0:yyyy-MM-dd HH:mm}  mode: {1}" -f (Get-Date), $modeLabel)
$freeBefore = Get-FreeSpace
Write-Log ("Free space on {0} before: {1}" -f $env:SystemDrive, (Format-Size $freeBefore))
Write-Log ''

$grandBytes = 0; $grandFiles = 0; $grandFailed = 0
$ruleLines = [System.Collections.Generic.List[string]]::new()   # copied into the Obsidian note

foreach ($r in @($rules | Where-Object { $_.Path })) {
    if ($r.Days -le 0) { Write-Log ("[{0}] off" -f $r.Name); continue }
    if (-not $r.Path -or -not (Test-Path -LiteralPath $r.Path)) { Write-Log ("[{0}] folder not found, skipped" -f $r.Name); continue }

    $cutoff = (Get-Date).AddDays(-$r.Days)
    Add-MarkedFolders $r.Path
    $protectedHits = 0
    # Extension filter is done here, not with -Include: Windows PowerShell 5.1 ignores -Include
    # when used with -LiteralPath, which once made this rule delete every file type.
    $files = Get-ChildItem -LiteralPath $r.Path -Recurse -File -Force -Attributes !ReparsePoint -ErrorAction SilentlyContinue |
        Where-Object { -not $r.Extensions -or $r.Extensions -contains $_.Extension.ToLowerInvariant() } |
        Where-Object { -not $r.NameRegex -or $_.Name -match $r.NameRegex } |
        Where-Object { -not $r.ExcludeRegex -or $_.FullName -notmatch $r.ExcludeRegex } |
        Where-Object {
            $age = if ($r.UseCreation) { [datetime[]]@($_.CreationTime, $_.LastWriteTime) | Sort-Object | Select-Object -Last 1 } else { $_.LastWriteTime }
            $age -lt $cutoff
        } |
        Where-Object { if (Test-Protected $_.FullName) { $script:protectedHits++; $false } else { $true } }

    $bytes = 0; $count = 0; $failed = 0
    foreach ($f in $files) {
        if ($Apply) {
            try {
                if ($r.Mode -eq 'Recycle') {
                    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($f.FullName, 'OnlyErrorDialogs', 'SendToRecycleBin')
                } else {
                    Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                }
                $bytes += $f.Length; $count++
            } catch { $failed++ }
        } else {
            $bytes += $f.Length; $count++
        }
    }

    # Remove folders left empty (temp-type rules only; never Downloads)
    if ($Apply -and $r.Mode -eq 'Delete' -and -not $r.NoPrune) {
        Get-ChildItem -LiteralPath $r.Path -Recurse -Directory -Force -Attributes !ReparsePoint -ErrorAction SilentlyContinue |
            Sort-Object { $_.FullName.Length } -Descending |
            Where-Object { $_.LastWriteTime -lt $cutoff -and -not (Test-Protected $_.FullName) -and
                           -not (Get-ChildItem -LiteralPath $_.FullName -Force -ErrorAction SilentlyContinue) } |
            ForEach-Object { try { Remove-Item -LiteralPath $_.FullName -Force -ErrorAction Stop } catch { } }
    }

    $verb = if ($r.Mode -eq 'Recycle') { 'to Recycle Bin' } else { 'deleted' }
    if (-not $Apply) { $verb = "would go $verb" -replace 'go deleted', 'be deleted' }
    $line = "[{0}] {1} files older than {2} d, {3} {4}" -f $r.Name, $count, $r.Days, (Format-Size $bytes), $verb
    if ($failed) { $line += " ($failed skipped: locked or no rights)" }
    if ($protectedHits) { $line += " ($protectedHits protected, kept)" }
    Write-Log $line
    $ruleLines.Add($line)
    $grandBytes += $bytes; $grandFiles += $count; $grandFailed += $failed
}

# ---------- Recycle Bin: purge items binned more than N days ago ----------
if ($RecycleDays -gt 0) {
    $cutoff = (Get-Date).AddDays(-$RecycleDays)
    $bytes = 0; $count = 0; $failed = 0
    try {
        $bin = (New-Object -ComObject Shell.Application).NameSpace(10)
        foreach ($item in @($bin.Items())) {
            $deleted = $item.ExtendedProperty('System.Recycle.DateDeleted')
            if (-not $deleted -or ([datetime]$deleted) -ge $cutoff) { continue }
            $origin = $bin.GetDetailsOf($item, 1)   # "Original Location" column
            if ($origin -and (Test-Protected (Join-Path $origin $item.Name))) { continue }
            $size = [double]($item.ExtendedProperty('System.Size'))
            if ($Apply) {
                try {
                    $rPath = $item.Path
                    Remove-Item -LiteralPath $rPath -Recurse -Force -ErrorAction Stop
                    # matching $I metadata file, so the entry disappears from the bin view
                    $leaf = Split-Path $rPath -Leaf
                    if ($leaf.StartsWith('$R')) {
                        $iPath = Join-Path (Split-Path $rPath -Parent) ('$I' + $leaf.Substring(2))
                        Remove-Item -LiteralPath $iPath -Force -ErrorAction SilentlyContinue
                    }
                    $bytes += $size; $count++
                } catch { $failed++ }
            } else { $bytes += $size; $count++ }
        }
        $line = "[Recycle Bin] {0} items binned over {1} d ago, {2} purged" -f $count, $RecycleDays, (Format-Size $bytes)
        if ($failed) { $line += " ($failed skipped)" }
        Write-Log $line
        $ruleLines.Add($line)
        $grandBytes += $bytes; $grandFiles += $count; $grandFailed += $failed
    } catch {
        Write-Log "[Recycle Bin] could not read: $($_.Exception.Message)"
    }
} else { Write-Log '[Recycle Bin] off' }

Write-Log ''
$verbTotal = if ($Apply) { 'Freed' } else { 'Would free' }
Write-Log ("{0}: {1} across {2} items" -f $verbTotal, (Format-Size $grandBytes), $grandFiles)
if ($Apply) { Write-Log ("Free space on {0} after: {1}" -f $env:SystemDrive, (Format-Size (Get-FreeSpace))) }
else { Write-Log 'Run again with -Apply to delete.' }
Write-Log "Log: $LogFile"

# ---------- Obsidian: rewrite the auto block in Projects\PC Storage.md (real runs only) ----------
function Update-ObsidianNote([double]$freed, [double]$freeAfter, [string[]]$lines) {
    $vault = $null
    try { $vault = (@((Get-Content -LiteralPath $obsidianConfig -Raw | ConvertFrom-Json).vaults.PSObject.Properties)[0]).Value.path } catch { }
    if (-not $vault) { return 'no Obsidian vault found' }
    $note = Join-Path $vault 'Projects\PC Storage.md'
    if (-not (Test-Path -LiteralPath $note)) { return "note not found: $note" }

    $hist = Join-Path $LogDir 'history.csv'
    [pscustomobject]@{ Date = (Get-Date -Format 'yyyy-MM-dd HH:mm'); FreedMB = [math]::Round($freed / 1MB, 1); FreeGB = [math]::Round($freeAfter / 1GB, 2) } |
        Export-Csv -LiteralPath $hist -Append -NoTypeInformation
    $rows = @(Import-Csv -LiteralPath $hist | Select-Object -Last 14); [array]::Reverse($rows)

    $block = @(
        '<!-- auto: updated by the storage janitor after every run -->'
        "_Updated $(Get-Date -Format 'yyyy-MM-dd HH:mm')_"
        ''
        "**Free on C:** $(Format-Size $freeAfter) (this run freed $(Format-Size $freed))"
        ''
    ) + ($lines | ForEach-Object { "- $_" }) + @(
        ''
        '| Run | Freed | Free on C: after |'
        '|---|---|---|'
    ) + ($rows | ForEach-Object { "| $($_.Date) | $($_.FreedMB) MB | $($_.FreeGB) GB |" }) + '<!-- /auto -->'

    $text = [IO.File]::ReadAllText($note)
    $rx = [regex]::new('(?s)<!-- auto: updated by the storage janitor[^>]*-->.*?<!-- /auto -->')
    if (-not $rx.IsMatch($text)) { return 'auto markers missing in note; left unchanged' }
    $joined = $block -join "`n"
    $text = $rx.Replace($text, [System.Text.RegularExpressions.MatchEvaluator] { param($m) $joined }, 1)
    $text = ([regex]::new('(?m)^updated: .*$')).Replace($text, "updated: $(Get-Date -Format 'yyyy-MM-dd')", 1)
    [IO.File]::WriteAllText($note, $text, [Text.UTF8Encoding]::new($false))
    return "Obsidian note updated: $note"
}
if ($Apply) {
    try { Write-Log (Update-ObsidianNote $grandBytes (Get-FreeSpace) $ruleLines.ToArray()) }
    catch { Write-Log "Obsidian note not updated: $($_.Exception.Message)" }
}
