<# : UW Guild addon setup
@echo off
rem Double-click to install the UW_Guild addon for WoW Forever; it then keeps itself up to date.
rem This file is a batch file and a PowerShell script in one: cmd runs these few lines, which start PowerShell on
rem this same file, and PowerShell reads the whole file and skips these lines as a comment.
set "UWSELF=%~f0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "& ([ScriptBlock]::Create([IO.File]::ReadAllText($env:UWSELF))) %*"
exit /b %errorlevel%
#>
# UW Guild addon installer and updater for Windows (WoW Forever). Free, from the guild's own site, no account.
#
# What it does, and nothing else:
#   - finds WoW Forever's AddOns folder (Battle.net's records, the usual folders, or asks once);
#   - downloads version.json and UW_Guild.zip from https://unbotheredwarlords.github.io, checks the zip's size and
#     SHA-256 against version.json and that every file in it is a WoW addon file inside UW_Guild\, then swaps the
#     new UW_Guild folder in (the old one comes back if anything fails);
#   - before replacing UW_Guild, looks for files in it that you changed or added. Yours stay unless you say otherwise, and
#     then a checked copy of your folder is kept first (Start menu: "Put my own UW Guild back");
#   - registers a task for this Windows user (no admin) that checks once an hour, and installs an update only while
#     WoW Forever is closed, so the game never loads half an update.
#   - names the guild kit's main addons missing from AddOns, with our addon page's address. It never opens a web page.
# It never touches WTF (your settings and progress), never downgrades, never downloads or runs any program, and
# never updates itself: a new version of this setup is a new download. Its own files live in
# %LOCALAPPDATA%\UW-Guild (copy of this script, settings, log). Remove it with the Start menu's
# "UW Guild addon\Stop automatic updates" (the addon stays).
#
# Options: -Quiet (the hourly task: no output, no questions), -Remove, -UseGuild (the guild's UW_Guild instead of your
# changed one; yours is copied first), -PutBack (your last copied folder back), -AddOns <folder> (skip the search),
# -Source <https URL or folder> (tests: where version.json and the zip come from), -StateDir <folder> (tests: instead of
# %LOCALAPPDATA%\UW-Guild), -NoSchedule (install once, register nothing), -TestRun (scripts/Test-Updater.ps1 only:
# needs -AddOns and -StateDir, registers nothing, and runs on the officer PC too, in its temp folders).
# Through the .cmd, arguments ride inside one quoted PowerShell command, so a path with spaces breaks there: for those,
# copy this file to a .ps1 and run it with powershell -File (as scripts/Test-Updater.ps1 does). Members pass none.

param(
  [switch]$Quiet,
  [switch]$Remove,
  [switch]$NoSchedule,
  [switch]$TestRun,
  [switch]$UseGuild,
  [switch]$PutBack,
  [string]$AddOns = "",
  [string]$Source = "https://unbotheredwarlords.github.io/early",
  [string]$StateDir = "",
  [string]$TestPublicKey = ""
)

$ErrorActionPreference = "Stop"
$ProgressPreference = "SilentlyContinue"   # Windows PowerShell 5.1 downloads many times slower with the progress bar
try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }

$ADDON = "UW_Guild"
$TASK = "UW_Guild updater"
# Only file types WoW loads (bot/uwbot/addonzip.py SHIP): nothing else is ever written.
$SHIP = @(".toc", ".lua", ".xml", ".tga", ".blp", ".ttf", ".ogg", ".mp3", ".md", ".txt")
$MAX_ZIP = 20MB
$MAX_UNPACKED = 60MB
# Fingerprints of every UW_Guild file ever shipped (bot/uwbot/knownfiles.py), so your own edits can be told from ours.
$KNOWN_FILE = "UW_Guild-files.txt"
$MAX_KNOWN = 5MB
$TEXT_TYPES = @(".toc", ".lua", ".xml", ".md", ".txt")
$JUNK = @("thumbs.db", "desktop.ini", ".ds_store")
$SEP = [string][IO.Path]::DirectorySeparatorChar
# The site's signing key (public half; the private half lives only on the officer PC, where the site is published).
# version.json.sig = base64 RSA PKCS#1 v1.5 SHA-256 signature over version.json's exact bytes, and version.json pins
# the zip's SHA-256, so a push to the site repo without that key can't reach any install (red team, 8 Nov 2026).
# Made 8 Nov 2026 on the officer PC (scripts/New-SiteKey.ps1, 3072-bit). Empty would mean hash checks only, and no task.
$PUBKEY = "<RSAKeyValue><Modulus>vKrTz422+MtsdZWaacw7a9rs22gmMvEOKfyaUnFdWLeoJJL2RaKEiOAvAIfu5l08HZADSBEd3m/tdIPqOYalv9NVo6ThuqOSVJgbHvK5PHCTmIbCIxt6q3miXHsL0OL8wAL8rEOwXUaux5tnyiehij7ZZXhycVh0AkBNGRVaUnc+C5eS15Ku7kbDrX9a9RTvWUeoUF4kxboAVQQ7hnRx+ArqZNMnFDnKbwJrTYwoa1se42hr+4mbZoONzoYauHPleqAI102ysNb/TllJwO7G0hlHCU6j0PoW5Vt1yHjK2u5h01xf+O/tJ7y4gbdSX7pyo1muRUwEKf1+i04TfocVMVYWCM2fiaRj5CZezNl88QxceyCyvXCDClavTWYHmjWx6Ces/V/B1ejfRBJL4xQaeKVCablvnT7JaQCtRnJDuRWmZbrHodSnXO7EVj/SRtOa2fNko6xCjuR7Fz6IRZAThGE91vLRmGp9ybwfUzBvTiuPpm8RhG1dlU+vTrOJSEPx</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>"
# The kit's Everyone addons (ns.KIT), by AddOns folder: name and what it's for. Only listed, never opened (Louis, 24 Dec
# 2026, on four pages opening at once: "so clunky"). The rest of the kit is /uw kit's in game, so a newcomer isn't swamped.
$KIT = [ordered]@{
  "EllesmereUI"           = @("EllesmereUI", "the whole interface")
  "OpenMap"               = @("OpenMap", "world map")
  "ForeverDungeonJournal" = @("Forever Dungeon Journal", "dungeon and raid journal")
  "DialogueUI"            = @("DialogueUI", "quest text")
}
$VERSION_RX = '^(\d{4})\.(\d{2})\.(\d{2})(?:\.(\d{4}))?-([0-9a-f]{7})$'

if ($TestRun) {
  if (-not $AddOns -or -not $StateDir) { Write-Host "-TestRun needs -AddOns and -StateDir."; exit 2 }
  $NoSchedule = $true
  # A key the test made, never honoured outside -TestRun (the environment form is for the cmd entry-point test,
  # where cmd would read the key's < and > as redirections).
  if (-not $TestPublicKey -and $env:UW_TEST_PUBKEY) { $TestPublicKey = $env:UW_TEST_PUBKEY }
  if ($TestPublicKey) { $PUBKEY = $TestPublicKey }
}
if (-not $StateDir) { $StateDir = Join-Path $env:LOCALAPPDATA "UW-Guild" }
$LOG = Join-Path $StateDir "update.log"
$CONFIG = Join-Path $StateDir "config.json"
$SCRIPT_COPY = Join-Path $StateDir "uw-update.ps1"
$SAVED_DIR = Join-Path $StateDir "saved"
$MENU = [IO.Path]::Combine([Environment]::GetFolderPath("Programs"), "UW Guild addon")
$script:SavedCopy = ""

function Say([string]$text) { if (-not $Quiet) { Write-Host $text } }

function Log([string]$text) {
  try {
    if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
    $line = "{0:yyyy-MM-dd HH:mm:ss}Z {1}" -f [DateTime]::UtcNow, $text
    $old = @()
    if (Test-Path -LiteralPath $LOG) { $old = @(Get-Content -LiteralPath $LOG -Tail 199) }
    Set-Content -LiteralPath $LOG -Value (@($old) + $line) -Encoding UTF8
  } catch { }
}

function Done([int]$code) {
  # Success closes by itself (one click in all: the download); a problem waits, so it can be read.
  if (-not $Quiet -and -not $TestRun) {
    Write-Host ""
    if ($code -eq 0) { Write-Host "This window closes in 20 seconds."; Start-Sleep -Seconds 20 }
    else { Read-Host "Press Enter to close" | Out-Null }
  }
  exit $code
}

function MissingKit([string]$addonsDir) {
  $out = @()
  foreach ($name in $KIT.Keys) {
    $has = Test-Path -LiteralPath (Join-Path $addonsDir $name) -PathType Container
    if (-not $has -and $name -eq "OpenMap") {
      $has = Test-Path -LiteralPath (Join-Path $addonsDir "Leatrix_Maps") -PathType Container
    }
    if (-not $has) { $out += $name }
  }
  return ,$out
}

function Fail([string]$text) {
  Log "FAILED: $text"
  if (-not $Quiet) { Write-Host ""; Write-Host $text -ForegroundColor Yellow }
  Done 1
}

# 2026.11.08.1553-61841f3 -> 202611081553 (older builds without the time read as 0000). Anything else: 0.
function VersionKey([string]$v) {
  $m = [regex]::Match([string]$v, $VERSION_RX)
  if (-not $m.Success) { return [int64]0 }
  $hm = "0000"
  if ($m.Groups[4].Success) { $hm = $m.Groups[4].Value }
  return [int64]($m.Groups[1].Value + $m.Groups[2].Value + $m.Groups[3].Value + $hm)
}

function TocVersion([string]$toc) {
  if (-not (Test-Path -LiteralPath $toc)) { return "" }
  foreach ($line in [IO.File]::ReadAllLines($toc)) {
    $m = [regex]::Match($line, '^\s*##\s*Version\s*:\s*(\S+)')
    if ($m.Success) { return $m.Groups[1].Value }
  }
  return ""
}

function ReadConfig {
  try { if (Test-Path -LiteralPath $CONFIG) { return (Get-Content -LiteralPath $CONFIG -Raw | ConvertFrom-Json) } } catch { }
  return $null
}

# --- Finding WoW Forever --------------------------------------------------------------------------------------

function ForeverFrom([string]$path) {
  # A folder somewhere inside a World of Warcraft install -> its _forever_ folder, if there is one.
  if (-not $path) { return $null }
  $p = $path.Trim().Trim('"').TrimEnd('\', '/')
  for ($i = 0; $i -lt 4 -and $p; $i++) {
    $leaf = Split-Path -Leaf $p
    if ($leaf -ieq "_forever_" -and (Test-Path -LiteralPath $p -PathType Container)) { return $p }
    $f = Join-Path $p "_forever_"
    if (Test-Path -LiteralPath $f -PathType Container) { return $f }
    $p = Split-Path -Parent $p
  }
  return $null
}

function FindForever {
  $seen = New-Object System.Collections.Generic.List[string]
  $add = { param($x) if ($x -and -not ($seen -contains $x)) { $seen.Add($x) } }
  # 1. What Blizzard's installer wrote to the registry.
  foreach ($key in @("HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft",
                     "HKLM:\SOFTWARE\Blizzard Entertainment\World of Warcraft")) {
    try { & $add (ForeverFrom (Get-ItemProperty -LiteralPath $key -ErrorAction Stop).InstallPath) } catch { }
  }
  foreach ($root in @("HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall",
                      "HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall")) {
    try {
      Get-ChildItem -LiteralPath $root -ErrorAction Stop | ForEach-Object {
        $p = Get-ItemProperty -LiteralPath $_.PSPath -ErrorAction SilentlyContinue
        if ($p -and [string]$p.DisplayName -like "World of Warcraft*") { & $add (ForeverFrom $p.InstallLocation) }
      }
    } catch { }
  }
  # 2. The Battle.net app's list of installed games (a binary file; the install folders are plain text in it).
  $db = Join-Path $env:ProgramData "Battle.net\Agent\product.db"
  if (Test-Path -LiteralPath $db) {
    try {
      $text = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($db))
      foreach ($m in [regex]::Matches($text, '[A-Za-z]:[\\/][^\x00-\x1f"<>|?*]{0,200}?World of Warcraft')) {
        & $add (ForeverFrom ($m.Value -replace '/', '\'))
      }
    } catch { }
  }
  # 3. The usual folders on every local drive.
  foreach ($d in [IO.DriveInfo]::GetDrives()) {
    if ($d.DriveType -ne "Fixed" -or -not $d.IsReady) { continue }
    foreach ($rel in @("Program Files (x86)\World of Warcraft", "Program Files\World of Warcraft", "World of Warcraft",
                       "Games\World of Warcraft", "Battle.net\World of Warcraft", "Blizzard\World of Warcraft")) {
      & $add (ForeverFrom (Join-Path $d.RootDirectory.FullName $rel))
    }
  }
  return ,$seen
}

function AskForFolder {
  if ($Quiet) { return $null }
  Say "I couldn't find WoW Forever. Pick your World of Warcraft folder (the one with _forever_ inside)."
  try {
    Add-Type -AssemblyName System.Windows.Forms
    $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
    $dlg.Description = "Pick your World of Warcraft folder (the one with _forever_ inside)"
    if ($dlg.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { return (ForeverFrom $dlg.SelectedPath) }
  } catch { }
  return $null
}

function ResolveAddOns {
  if ($AddOns) { return $AddOns }
  $cfg = ReadConfig
  if ($cfg -and $cfg.addons -and (Test-Path -LiteralPath (Split-Path -Parent ([string]$cfg.addons)))) { return [string]$cfg.addons }
  $found = FindForever
  $forever = $null
  if ($found.Count -ge 1) { $forever = $found[0] }
  if ($found.Count -gt 1) { Say ("Found more than one WoW Forever; using " + $forever + ".") }
  if (-not $forever) { $forever = AskForFolder }
  if (-not $forever) { return $null }
  return (Join-Path $forever "Interface\AddOns")
}

# --- Guards ---------------------------------------------------------------------------------------------------

function IsOfficerPc([string]$addonsDir) {
  # The officer PC gets UW_Guild from the bot's Update-Bot.cmd, a build ahead of the site: never touch it there.
  if (Test-Path -LiteralPath (Join-Path $addonsDir "$ADDON\.uw-local-tests.txt")) { return $true }
  $docs = [Environment]::GetFolderPath("MyDocuments")
  if ($docs -and (Test-Path -LiteralPath (Join-Path $docs "Unbothered-Warlords\bot\running.txt"))) { return $true }
  return $false
}

function GameRunning([string]$addonsDir) {
  $forever = Split-Path -Parent (Split-Path -Parent $addonsDir)
  try {
    foreach ($p in Get-Process -ErrorAction SilentlyContinue) {
      $path = $null
      try { $path = $p.Path } catch { }
      if ($path -and $path.StartsWith($forever + $SEP, [StringComparison]::OrdinalIgnoreCase)) { return $true }
    }
  } catch { }
  return $false
}

# --- Files ------------------------------------------------------------------------------------------------------

function IsLink([string]$p) {
  try { return [bool]((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) } catch { return $false }
}

function SafeRemove([string]$p) {
  # Windows PowerShell 5.1's Remove-Item -Recurse empties a junction's target: remove a link itself, never descend.
  if (-not (Test-Path -LiteralPath $p)) { return }
  $item = Get-Item -LiteralPath $p -Force
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
    if ($item.PSIsContainer) { [IO.Directory]::Delete($p, $false) } else { [IO.File]::Delete($p) }
    return
  }
  if ($item.PSIsContainer) {
    foreach ($c in [IO.Directory]::GetFileSystemEntries($p)) { SafeRemove $c }
    [IO.Directory]::Delete($p, $false)
  } else {
    $item.Attributes = [IO.FileAttributes]::Normal
    [IO.File]::Delete($p)
  }
}

function MarkToc([string]$addonsDir, [bool]$on) {
  # "## X-UW-Updater: <date>" in the installed TOC tells UW_Guild in game that this copy updates itself (Onboarding.lua
  # hasUpdater): its newer-version line then needs no link, and it never suggests this setup.
  $toc = Join-Path $addonsDir "$ADDON\$ADDON.toc"
  if (-not (Test-Path -LiteralPath $toc) -or (IsLink (Join-Path $addonsDir $ADDON))) { return }
  $out = New-Object System.Collections.Generic.List[string]
  $placed = -not $on
  foreach ($line in [IO.File]::ReadAllLines($toc)) {
    if ($line -match '^\s*##\s*X-UW-Updater\s*:') { continue }
    $out.Add($line)
    if (-not $placed -and $line -match '^\s*##\s*Version\s*:') {
      $out.Add("## X-UW-Updater: " + [DateTime]::UtcNow.ToString("yyyy-MM-dd")); $placed = $true
    }
  }
  if (-not $placed) { $out.Insert(0, "## X-UW-Updater: " + [DateTime]::UtcNow.ToString("yyyy-MM-dd")) }
  [IO.File]::WriteAllText($toc, ($out -join "`r`n") + "`r`n", (New-Object Text.UTF8Encoding($false)))
}

# --- Your own changes -------------------------------------------------------------------------------------------
# Standing rule: a member's own change wins (Louis, 24 Dec 2026: the setup "needs to detect ... manual adjustments").

function HexSha([byte[]]$data) {
  $h = [Security.Cryptography.SHA256]::Create()
  try { return ([BitConverter]::ToString($h.ComputeHash($data)) -replace '-', '').ToLowerInvariant() } finally { $h.Dispose() }
}

function Fingerprint([string]$rel, [byte[]]$data) {
  # The same rule as bot/uwbot/knownfiles.py: line endings, blank ends and the TOC lines we stamp are not edits. The bytes
  # go through Latin-1, which keeps every one of them.
  if ($TEXT_TYPES -contains [IO.Path]::GetExtension($rel).ToLowerInvariant()) {
    $latin = [Text.Encoding]::GetEncoding(28591)
    $s = $latin.GetString($data)
    if ($s.StartsWith([string][char]0xEF + [char]0xBB + [char]0xBF, [StringComparison]::Ordinal)) { $s = $s.Substring(3) }
    $s = [regex]::Replace($s, '[ \t\r]+(?=\n|\z)', '')
    if ($rel -ieq "$ADDON.toc") {
      $s = @($s.Split([char]10) | Where-Object { $_ -cnotmatch '^[ \t]*##[ \t]*(?:Version|X-UW-[A-Za-z]+)[ \t]*:' }) -join "`n"
    }
    $data = $latin.GetBytes($s.TrimEnd([char]10))
  }
  return (HexSha $data).Substring(0, 16)
}

function FilesIn([string]$folder, [string]$under = "") {
  # Every file and link under folder, as paths with /. A link is listed, never followed.
  foreach ($p in [IO.Directory]::GetFileSystemEntries($folder)) {
    $rel = $under + [IO.Path]::GetFileName($p)
    if ((IsLink $p) -or -not [IO.Directory]::Exists($p)) { $rel } else { FilesIn $p ($rel + "/") }
  }
}

function ReadKnown([string]$text) {
  $known = @{}
  foreach ($line in $text.Split([char]10)) {
    $part = $line.TrimEnd("`r").Split("`t")
    if ($part.Count -lt 2) { continue }
    $path = $part[0].ToLowerInvariant()
    if (-not $known.ContainsKey($path)) { $known[$path] = @{} }
    foreach ($print in $part[1].Split(' ')) { if ($print) { $known[$path][$print] = $true } }
  }
  return $known
}

function OwnFiles([string]$here, $known) {
  # The files in an installed UW_Guild that no version of ours ever held: edited by the member, or added.
  foreach ($rel in @(FilesIn $here | Sort-Object)) {
    if ($JUNK -contains $rel.Substring($rel.LastIndexOf('/') + 1).ToLowerInvariant()) { continue }
    $path = $rel
    while ($path -like "$ADDON/*") { $path = $path.Substring($ADDON.Length + 1) }     # unzipped one folder too deep
    $full = Join-Path $here $rel
    $prints = $known[$path.ToLowerInvariant()]
    if ((IsLink $full) -or -not $prints -or -not $prints.ContainsKey((Fingerprint $path ([IO.File]::ReadAllBytes($full))))) { $rel }
  }
}

function SameFolder([string]$a, [string]$b) {
  $files = @(FilesIn $a | Sort-Object)
  if (($files -join "|") -cne (@(FilesIn $b | Sort-Object) -join "|")) { return $false }
  foreach ($rel in $files) {
    $one = Join-Path $a $rel
    $two = Join-Path $b $rel
    if ((IsLink $one) -or (IsLink $two)) { return $false }
    if ((HexSha ([IO.File]::ReadAllBytes($one))) -ne (HexSha ([IO.File]::ReadAllBytes($two)))) { return $false }
  }
  return $true
}

function ToDisk([string]$file, [byte[]]$data) {
  # Written through to the disk itself, not only to memory: a power cut right after can't leave an empty file.
  $out = New-Object IO.FileStream($file, [IO.FileMode]::CreateNew)
  try { $out.Write($data, 0, $data.Length); $out.Flush($true) } finally { $out.Dispose() }
}

function CopyFolder([string]$from, [string]$to) {
  # A plain copy, then checked file by file. A link inside is refused: what it points to isn't ours to copy or drop.
  New-Item -ItemType Directory -Path $to -Force | Out-Null
  foreach ($rel in @(FilesIn $from)) {
    $src = Join-Path $from $rel
    if (IsLink $src) { throw "$rel in it is a link to somewhere else; replace it by hand" }
    $dst = Join-Path $to $rel
    New-Item -ItemType Directory -Path (Split-Path -Parent $dst) -Force | Out-Null
    ToDisk $dst ([IO.File]::ReadAllBytes($src))
    [IO.File]::SetLastWriteTimeUtc($dst, [IO.File]::GetLastWriteTimeUtc($src))
  }
  if (-not (SameFolder $from $to)) { throw "the copy didn't match" }
}

function SaveCopy([string]$here, [string]$version, [string]$end = "") {
  # A checked copy of the whole folder in the state folder, before another takes its place. It gets its name only once
  # it's whole: one that stopped half way (.part) is never put back, and goes here.
  if (Test-Path -LiteralPath $SAVED_DIR -PathType Container) {
    foreach ($half in [IO.Directory]::GetDirectories($SAVED_DIR, "*.part")) { SafeRemove $half }
  }
  $v = $version -replace '[^0-9A-Za-z.-]', ''
  if (-not $v) { $v = "unknown" }
  if ($v.Length -gt 24) { $v = $v.Substring(0, 24) }
  $name = [DateTime]::UtcNow.ToString("yyyyMMdd-HHmmss") + "-" + $v
  $folder = Join-Path $SAVED_DIR ($name + $end)
  for ($n = 2; Test-Path -LiteralPath $folder; $n++) { $folder = Join-Path $SAVED_DIR "$name-$n$end" }
  $dest = Join-Path $folder $ADDON
  $part = "$folder.part"
  try {
    CopyFolder $here (Join-Path $part $ADDON)
    [IO.Directory]::Move($part, $folder)
  } catch {
    SafeRemove $part
    throw "couldn't copy your UW_Guild folder first: $($_.Exception.Message)"
  }
  return $dest
}

function SavedCopies {
  # Oldest first. A "-replaced" one is what Put back took out, so it is never what Put back brings back.
  if (-not (Test-Path -LiteralPath $SAVED_DIR -PathType Container)) { return }
  foreach ($d in @([IO.Directory]::GetDirectories($SAVED_DIR) | Sort-Object)) {
    $f = Join-Path $d $ADDON
    if (-not $d.EndsWith("-replaced") -and -not $d.EndsWith(".part") -and (Test-Path -LiteralPath $f -PathType Container)) { $f }
  }
}

function DropWholeCopies($known) {
  # Copies made only because the site had no list to compare with. Now that there is one, those that hold nothing of
  # the member's go; a copy with even one file of theirs stays.
  foreach ($copy in @(SavedCopies)) {
    $folder = Split-Path -Parent $copy
    if ($folder.EndsWith("-whole") -and @(OwnFiles $copy $known).Count -eq 0) { try { SafeRemove $folder } catch { } }
  }
}

function SwapIn([string]$addonsDir, [string]$stage) {
  # The staged folder becomes AddOns\UW_Guild; the old one comes back if that fails.
  $here = Join-Path $addonsDir $ADDON
  $backup = Join-Path (Split-Path -Parent $addonsDir) "$ADDON.uw-old"
  if (-not (Test-Path -LiteralPath $addonsDir)) { New-Item -ItemType Directory -Path $addonsDir -Force | Out-Null }
  $moved = $false
  try {
    if (Test-Path -LiteralPath $here) {
      SafeRemove $backup
      Move-Item -LiteralPath $here -Destination $backup
      $moved = $true
    }
    Move-Item -LiteralPath $stage -Destination $here
  } catch {
    if ($moved -and -not (Test-Path -LiteralPath $here)) { Move-Item -LiteralPath $backup -Destination $here }
    SafeRemove $stage
    throw "couldn't swap the addon folder (is a file in it open?): $($_.Exception.Message)"
  }
  try { SafeRemove $backup } catch { }
}

function FinishCutSwap([string]$addonsDir) {
  # The PC went off between the swap's two renames: the only copy is the old one, so it goes back first. One left
  # beside a finished update goes, or a UW_Guild deleted later would come back from it.
  $here = Join-Path $addonsDir $ADDON
  $backup = Join-Path (Split-Path -Parent $addonsDir) "$ADDON.uw-old"
  if (-not (Test-Path -LiteralPath $backup -PathType Container) -or (IsLink $backup)) { return }
  if ((Test-Path -LiteralPath $here) -or (IsLink $here)) {
    try { SafeRemove $backup } catch { }
    return
  }
  if (-not (Test-Path -LiteralPath $addonsDir)) { New-Item -ItemType Directory -Path $addonsDir -Force | Out-Null }
  Move-Item -LiteralPath $backup -Destination $here
}

function PutMineBack([string]$addonsDir) {
  # The member's last copied folder back into AddOns. The copy stays, and so does a copy of the folder it replaces.
  $copies = @(SavedCopies)
  if ($copies.Count -eq 0) { throw "there's no copy of your own UW_Guild to put back" }
  $here = Join-Path $addonsDir $ADDON
  if (IsLink $here) { throw "AddOns\$ADDON is a link to another folder; replace it by hand" }
  if (Test-Path -LiteralPath $here) {
    if (SameFolder $here $copies[-1]) { return }
    $script:SavedCopy = SaveCopy $here (TocVersion (Join-Path $here "$ADDON.toc")) "-replaced"
  }
  $stage = Join-Path (Split-Path -Parent $addonsDir) "$ADDON.uw-new"
  SafeRemove $stage
  try { CopyFolder $copies[-1] $stage } catch { SafeRemove $stage; throw }
  SwapIn $addonsDir $stage
}

function SomeNames($mine) {
  $n = @($mine)
  $s = @($n | Select-Object -First 3) -join ", "
  if ($n.Count -gt 3) { $s += " and " + ($n.Count - 3) + " more" }
  return $s
}

function KeepMine($mine) {
  # Whether the member's own files stay. Keeping them is the answer to everything but a clear no, and the hourly check
  # never asks.
  if ($UseGuild) { return $false }
  if ($Quiet) { return $true }
  $n = @($mine).Count
  $files = "files"
  if ($n -eq 1) { $files = "file" }
  Say "You changed $n $files in UW_Guild: $(SomeNames $mine)."
  Say "Yours stay unless you pick the guild's. Updates wait while you keep them."
  $answer = ""
  try { $answer = "$(Read-Host "Press Enter to keep yours, or type G for the guild's (we copy yours first)")" } catch { }
  return ($answer.Trim() -notin @("g", "guild"))
}

function KnownFiles($info, [string]$file) {
  # The list of every file we ever shipped, pinned by the signed version.json; $null when this site has none. One that
  # doesn't arrive whole stops the update: without it, your edits can't be told from ours.
  $sha = ([string]$info.known_sha256).ToLowerInvariant()
  if ($sha -notmatch '^[0-9a-f]{64}$') { return $null }
  Fetch "$KNOWN_FILE" $file
  if ((Get-Item -LiteralPath $file).Length -gt $MAX_KNOWN) { throw "the guild's file list has an unexpected size" }
  $raw = [IO.File]::ReadAllBytes($file)
  if ((HexSha $raw) -ne $sha) { throw "the guild's file list doesn't match version.json" }
  return (ReadKnown ([Text.Encoding]::UTF8.GetString($raw)))
}

# --- Download and check ---------------------------------------------------------------------------------------

function Fetch([string]$name, [string]$dest) {
  # Remove any stale file from an earlier run first so a failed fetch can never leave it behind to be read.
  if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue }
  # From the site (https only), or from a folder (tests). No cache: a fresh deploy shows up at once.
  if ($Source -match '^https://') {
    $url = $Source.TrimEnd('/') + "/" + $name + "?t=" + [DateTime]::UtcNow.Ticks
    # No redirects: .NET Framework would follow one from https to http.
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dest -Headers @{ "Cache-Control" = "no-cache" } -TimeoutSec 60 -MaximumRedirection 0
  } elseif ($Source -match '^[a-z]+://') {
    throw "Only https:// sources are allowed, not $Source"
  } else {
    Copy-Item -LiteralPath (Join-Path $Source $name) -Destination $dest -Force
  }
}

function CheckEntries($zip, [string]$want) {
  # Every entry must be a WoW addon file inside UW_Guild/, with no way out of it (zip-slip).
  $total = [int64]0
  $toc = $null
  foreach ($e in $zip.Entries) {
    $n = $e.FullName -replace '\\', '/'
    if ($n -notlike "$ADDON/*") { throw "unexpected entry $n" }
    if ($n -match '(^|/)\.\.(/|$)' -or $n -match ':' -or $n.StartsWith('/')) { throw "unsafe entry $n" }
    if ($n.EndsWith('/')) { continue }
    $ext = [IO.Path]::GetExtension($n).ToLowerInvariant()
    if ($SHIP -notcontains $ext) { throw "not an addon file: $n" }
    $total += $e.Length
    if ($n -eq "$ADDON/$ADDON.toc") { $toc = $e }
  }
  if ($total -gt $MAX_UNPACKED) { throw "the zip unpacks to more than 60 MB" }
  if (-not $toc) { throw "no $ADDON.toc in the zip" }
  $r = New-Object IO.StreamReader($toc.Open())
  try { $text = $r.ReadToEnd() } finally { $r.Dispose() }
  $m = [regex]::Match($text, '(?m)^\s*##\s*Version\s*:\s*(\S+)')
  if (-not $m.Success -or $m.Groups[1].Value -ne $want) { throw "the zip's version doesn't match version.json" }
}

function Unpack($zip, [string]$dest) {
  $root = [IO.Path]::GetFullPath($dest).TrimEnd('\', '/') + $SEP
  foreach ($e in $zip.Entries) {
    $rel = ($e.FullName -replace '[\\/]', $SEP).Substring($ADDON.Length + 1)
    if (-not $rel) { continue }
    $target = [IO.Path]::GetFullPath((Join-Path $dest $rel))
    if (-not $target.StartsWith($root, [StringComparison]::OrdinalIgnoreCase)) { throw "unsafe entry $($e.FullName)" }
    if ($e.FullName.EndsWith('/')) { New-Item -ItemType Directory -Path $target -Force | Out-Null; continue }
    New-Item -ItemType Directory -Path (Split-Path -Parent $target) -Force | Out-Null
    $in = $e.Open()
    try {
      $out = [IO.File]::Create($target)
      try { $in.CopyTo($out); $out.Flush($true) } finally { $out.Dispose() }
    } finally { $in.Dispose() }
  }
}

function Update([string]$addonsDir) {
  # Returns "updated", "current", "newer" or "kept" (the member's own changes stay). Throws with a reason when it can't.
  if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
  FinishCutSwap $addonsDir
  $vfile = Join-Path $StateDir "version.json"
  $sfile = Join-Path $StateDir "version.json.sig"
  $zipFile = Join-Path $StateDir "$ADDON.zip"
  $knownFile = Join-Path $StateDir $KNOWN_FILE
  try {
    Fetch "version.json" $vfile
    $raw = [IO.File]::ReadAllBytes($vfile)
    if ($PUBKEY) {
      try { Fetch "version.json.sig" $sfile } catch { throw "the site's version.json has no signature" }
      $ok = $false
      try {
        $sig = [Convert]::FromBase64String(([IO.File]::ReadAllText($sfile)).Trim())
        $rsa = New-Object Security.Cryptography.RSACryptoServiceProvider
        try { $rsa.FromXmlString($PUBKEY); $ok = $rsa.VerifyData($raw, "SHA256", $sig) } finally { $rsa.Dispose() }
      } catch { $ok = $false }
      if (-not $ok) { throw "the site's version.json signature doesn't match the guild's key" }
    }
    $info = [Text.Encoding]::UTF8.GetString($raw) | ConvertFrom-Json
    $want = [string]$info.version
    if (-not [regex]::IsMatch($want, $VERSION_RX)) { throw "version.json has no valid version" }
    if ([string]$info.zip -ne "$ADDON.zip") { throw "version.json names an unexpected file" }
    $sha = ([string]$info.zip_sha256).ToLowerInvariant()
    if ($sha -notmatch '^[0-9a-f]{64}$') { throw "version.json has no valid SHA-256" }
    $bytes = [int64]$info.zip_bytes
    if ($bytes -le 0 -or $bytes -gt $MAX_ZIP) { throw "version.json has an unexpected size" }

    $here = Join-Path $addonsDir $ADDON
    $have = TocVersion (Join-Path $here "$ADDON.toc")
    $haveKey = VersionKey $have
    $wantKey = VersionKey $want
    if ($have -eq $want -and -not $UseGuild) { return "current" }
    if ($haveKey -gt $wantKey) { return "newer" }

    if (IsLink $here) { throw "AddOns\$ADDON is a link to another folder; replace it by hand" }
    $copyFirst = $false
    $known = $null
    $there = Test-Path -LiteralPath $here
    if ($there) {
      $known = KnownFiles $info $knownFile
      $mine = @()
      if ($known) { $mine = @(OwnFiles $here $known) }
      if ($mine.Count -gt 0 -and (KeepMine $mine)) {
        Log "kept $have, waiting with ${want}: $(SomeNames $mine)"
        return "kept"
      }
      $copyFirst = $mine.Count -gt 0 -or -not $known     # no list to compare with: copy it all, so nothing can be lost
    }

    Fetch "$ADDON.zip" $zipFile
    $len = (Get-Item -LiteralPath $zipFile).Length
    if ($len -ne $bytes) { throw "the download is $len bytes, version.json says $bytes" }
    $got = (Get-FileHash -LiteralPath $zipFile -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($got -ne $sha) { throw "the download's SHA-256 doesn't match version.json" }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $interface = Split-Path -Parent $addonsDir
    $stage = Join-Path $interface "$ADDON.uw-new"     # outside AddOns, same drive: the swap is two renames
    $backup = Join-Path $interface "$ADDON.uw-old"
    foreach ($d in @($stage, $backup)) { SafeRemove $d }
    $zip = [IO.Compression.ZipFile]::OpenRead($zipFile)
    try {
      CheckEntries $zip $want
      New-Item -ItemType Directory -Path $stage -Force | Out-Null
      Unpack $zip $stage
    } finally { $zip.Dispose() }
    # Once more, right before the swap: something may have been saved in it while the zip came down.
    if (-not $copyFirst -and (Test-Path -LiteralPath $here)) {
      $late = @($ADDON)
      if ($there) { $late = @(OwnFiles $here $known) }
      if ($late.Count -gt 0) {
        SafeRemove $stage
        Log "kept $have, changed during the update to ${want}: $(SomeNames $late)"
        return "kept"
      }
    }
    if ($copyFirst -and @(FilesIn $here).Count -gt 0) {
      $end = ""
      if (-not $known) { $end = "-whole" }
      try { $script:SavedCopy = SaveCopy $here $have $end } catch { SafeRemove $stage; throw }
      Log "copied the folder to $($script:SavedCopy)"
    }
    SwapIn $addonsDir $stage
    if ($known) { DropWholeCopies $known }
    return "updated"
  } finally {
    foreach ($tmpFile in @($vfile, $sfile, $zipFile, $knownFile)) {
      if (Test-Path -LiteralPath $tmpFile) { Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue }
    }
  }
}

# --- Automatic updates ------------------------------------------------------------------------------------------

function Shortcut([string]$lnk, [string]$target, [string]$arguments, [string]$what) {
  $sh = New-Object -ComObject WScript.Shell
  $s = $sh.CreateShortcut($lnk)
  $s.TargetPath = $target
  $s.Arguments = $arguments
  $s.WorkingDirectory = $StateDir
  $s.Description = $what
  $s.Save()
}

function Schedule {
  $ps = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
  $run = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$SCRIPT_COPY`" -Quiet"
  # conhost --headless (Windows 10 2004 and later) runs it with no window at all, so a check never pulls
  # focus from a game; older Windows gets a hidden PowerShell window instead.
  $exe = $ps
  $arg = $run
  $conhost = Join-Path $env:SystemRoot "System32\conhost.exe"
  if ([Environment]::OSVersion.Version.Build -ge 19041 -and (Test-Path -LiteralPath $conhost)) {
    $exe = $conhost
    $arg = "--headless `"$ps`" $run"
  }
  try {
    $action = New-ScheduledTaskAction -Execute $exe -Argument $arg -WorkingDirectory $StateDir
    # Daily at midnight, repeated hourly for the day (what Task Scheduler's own "Repeat every 1 hour" makes);
    # StartWhenAvailable runs a check missed while the PC was off as soon as it's back.
    $trigger = New-ScheduledTaskTrigger -Daily -At "00:00"
    $trigger.Repetition = (New-ScheduledTaskTrigger -Once -At "00:00" -RepetitionInterval (New-TimeSpan -Hours 1) -RepetitionDuration (New-TimeSpan -Days 1)).Repetition
    $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Minutes 10) -MultipleInstances IgnoreNew
    $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
    Register-ScheduledTask -TaskName $TASK -Action $action -Trigger $trigger -Settings $settings -Principal $principal -Description "Keeps the UW_Guild WoW addon up to date from unbotheredwarlords.github.io. Installs only while WoW Forever is closed." -Force | Out-Null
  } catch {
    # Older Windows or a locked-down ScheduledTasks module: the classic tool does the same, without catch-up runs.
    & schtasks.exe /Create /F /SC HOURLY /TN $TASK /TR "`"$exe`" $arg" | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Windows didn't accept the hourly update task" }
  }
  if (-not (Test-Path -LiteralPath $MENU)) { New-Item -ItemType Directory -Path $MENU -Force | Out-Null }
  $base = "-NoProfile -ExecutionPolicy Bypass -File `"$SCRIPT_COPY`""
  Shortcut (Join-Path $MENU "Update UW Guild addon now.lnk") $ps $base "Check for a new UW_Guild and install it now"
  Shortcut (Join-Path $MENU "Stop automatic updates.lnk") $ps "$base -Remove" "Stop updating UW_Guild automatically (the addon stays)"
}

function Unschedule {
  try { Unregister-ScheduledTask -TaskName $TASK -Confirm:$false -ErrorAction Stop } catch { & schtasks.exe /Delete /F /TN $TASK 2>$null | Out-Null }
  try { SafeRemove $MENU } catch { }
}

# --- Main -------------------------------------------------------------------------------------------------------

if (-not $Quiet) { Write-Host "UW Guild addon setup" -ForegroundColor Cyan; Write-Host "" }

if ($Remove) {
  $cfg = ReadConfig
  if ($cfg -and $cfg.addons) { try { MarkToc ([string]$cfg.addons) $false } catch { } }
  Unschedule
  foreach ($f in @($SCRIPT_COPY, $CONFIG, (Join-Path $StateDir "version.json"), (Join-Path $StateDir "version.json.sig"), (Join-Path $StateDir "$ADDON.zip"))) {
    if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force -ErrorAction SilentlyContinue }
  }
  Log "automatic updates removed"
  Say "Automatic updates are off. The addon stays in WoW; to remove it too, delete the UW_Guild folder in AddOns."
  Done 0
}

$dir = ResolveAddOns
if (-not $dir) { Fail "Couldn't find WoW Forever. Install it with the Battle.net app first, or whisper an officer in game." }
$dir = [IO.Path]::GetFullPath($dir)
if ((Split-Path -Leaf $dir) -ine "AddOns" -or (Split-Path -Leaf (Split-Path -Parent $dir)) -ine "Interface") {
  Fail "$dir isn't an Interface\AddOns folder."
}
if (-not $TestRun -and (IsOfficerPc $dir)) {
  Log "officer PC: skipped (Update-Bot.cmd installs UW_Guild here)"
  Say "This PC gets UW_Guild from the bot's Update-Bot.cmd. Nothing changed."
  Done 0
}
Say "WoW Forever: $(Split-Path -Parent (Split-Path -Parent $dir))"

$fresh = -not (Test-Path -LiteralPath (Join-Path $dir $ADDON))
# Someone who deleted the addon's folder meant it: the hourly check leaves it deleted. Running this setup, or Update now,
# installs it again. A UW_Guild.uw-old folder means our own update stopped half way, so that one is finished.
$saved = ReadConfig
if ($Quiet -and $fresh -and $saved -and $saved.auto -and
    -not (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $dir) "$ADDON.uw-old"))) {
  Log "removed by hand: left alone"
  exit 0
}
if ($Quiet -and (GameRunning $dir) -and -not $fresh) { Log "WoW is running: checked later"; exit 0 }
if (-not $Quiet -and (GameRunning $dir) -and -not $fresh) {
  Say "WoW Forever is open. Close it first (an update while it runs would load half of it), then run this again."
  Done 1
}

if ($PutBack) {
  try { FinishCutSwap $dir; PutMineBack $dir } catch { Fail ("Couldn't put your UW_Guild back: " + $_.Exception.Message + ".") }
  Log "put back $(TocVersion (Join-Path $dir "$ADDON\$ADDON.toc"))"
  Say "Your own UW_Guild is back. Updates wait while you keep it."
  if ($script:SavedCopy) { Say "What was there is kept in $($script:SavedCopy)." }
  Done 0
}

try { $result = Update $dir } catch { Fail ("Couldn't update UW_Guild: " + $_.Exception.Message + ". Nothing changed; it tries again within the hour.") }
$now = TocVersion (Join-Path $dir "$ADDON\$ADDON.toc")
if ($result -ne "kept") { Log "$result $now ($dir)" }
switch ($result) {
  "updated" {
    Say "UW_Guild $now is installed."
    if ($fresh -and (GameRunning $dir)) {
      Say "WoW Forever is open: restart WoW to load UW_Guild."
    }
  }
  "current" { Say "UW_Guild $now is already the newest." }
  "kept"    { Say "Your own UW_Guild stays. To take the guild's later, run this setup again." }
  "newer"   { Say "This PC has a newer UW_Guild ($now) than the site. Nothing changed." }
}

# Automatic updates, on by default (Louis, 8 Nov 2026: one button, zero clicks for updates), said in plain words
# before the task is registered. Only from the downloaded setup: the Start menu's "Update now" runs the installed
# copy and leaves the task as it is. The task runs a static copy of this file made here; nothing ever replaces it
# from the network, so a new setup is always a new download someone chose to run.
$fromCopy = $PSCommandPath -and ([IO.Path]::GetFullPath($PSCommandPath) -eq [IO.Path]::GetFullPath($SCRIPT_COPY))
$cfg = ReadConfig
$auto = [bool]($cfg -and $cfg.auto)
# Only with the signing key pinned: an hourly task without it would carry one bad site push to every install.
if (-not $PUBKEY -and -not $NoSchedule -and -not $Quiet -and -not $fromCopy) {
  Say "To update later, download and run this setup again."
} elseif (-not $NoSchedule -and -not $Quiet -and -not $fromCopy -and $env:UWSELF) {
  Say ""
  Say "Turning on automatic updates: a Windows task named ""$TASK"" checks unbotheredwarlords.github.io"
  Say "once an hour and, while WoW is closed, replaces only the UW_Guild addon folder with the newest one."
  Say "Stop it any time: Start menu, UW Guild addon, Stop automatic updates."
  try {
    if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
    # A fresh write, not a copy: the copy carries no "downloaded from the internet" mark, and no other stream.
    [IO.File]::WriteAllText($SCRIPT_COPY, [IO.File]::ReadAllText($env:UWSELF), (New-Object Text.UTF8Encoding($false)))
    Schedule
    @{ addons = $dir; auto = $true } | ConvertTo-Json | Set-Content -LiteralPath $CONFIG -Encoding UTF8
    $auto = $true
    Log "automatic updates on"
    Say "Automatic updates: on."
  } catch {
    Log "schedule failed: $($_.Exception.Message)"
    Say "The addon is installed, but automatic updates couldn't be set up. Run this setup again later to update."
  }
}
if ($script:SavedCopy) {
  Say "A copy of your old folder is in $($script:SavedCopy)."
  $lnk = Join-Path $MENU "Put my own UW Guild back.lnk"
  if (-not $TestRun -and (Test-Path -LiteralPath $SCRIPT_COPY) -and (Test-Path -LiteralPath $MENU)) {
    try {
      $ps = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
      Shortcut $lnk $ps "-NoProfile -ExecutionPolicy Bypass -File `"$SCRIPT_COPY`" -PutBack" "Put your last copied UW_Guild folder back"
      Say "To put it back: Start menu, UW Guild addon, Put my own UW Guild back."
    } catch { Log "no shortcut: $($_.Exception.Message)" }
  }
}
if ($auto -and $result -notin @("newer", "kept")) { try { MarkToc $dir $true } catch { Log "couldn't mark the TOC: $($_.Exception.Message)" } }

if ($result -eq "updated" -and -not $Quiet) {
  Say ""
  Say "Next: start WoW. A welcome window opens when you log in."
  Say "Not there? On the character screen, click AddOns, tick UW Guild (and Load out of date AddOns if it asks)."
}
if (-not $Quiet -and $result -ne "newer") {
  # No @() around it: MissingKit returns ,$out, so @() would make one item of every name (24 Dec 2026).
  $missing = MissingKit $dir
  if ($missing.Count -gt 0) {
    Say ""
    $done = ""
    if ($result -eq "updated") { $done = "UW Guild is installed. " }
    Say ($done + "The guild also uses these, and you don't have them yet:")
    foreach ($name in $missing) { Say ("  " + $KIT[$name][0] + ": " + $KIT[$name][1]) }
    Say "Get them here: https://unbotheredwarlords.github.io/addon"
  }
}
# Last on every path a person sees (Louis 22 Nov: all roads lead to Discord, never required).
if (-not $Quiet) {
  Say ""
  Say "Groups and events: our Discord, https://discord.gg/D5EZm3gAcZ"
}
Done 0
