<# : UW Guild addon setup
@echo off
rem Double-click to install the UW_Guild addon for WoW Forever; it then keeps itself up to date.
rem A batch file and a PowerShell script in one: cmd runs these lines, and PowerShell skips them as a comment.
set "UWSELF=%~f0"
set "UWRUN=& ([ScriptBlock]::Create([IO.File]::ReadAllText($env:UWSELF)))"
rem UWWINDOW=1 opens the setup in a window. Only the early setup has it on so far (scripts/build_site.py).
set "UWWINDOW=1"
if "%~1%UWWINDOW%"=="1" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Minimized -Command "%UWRUN%"
if "%~1%UWWINDOW%"=="1" if "%errorlevel%"=="0" exit /b 0
powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Normal -Command "%UWRUN% -Text %*"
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
# "UW Guild addon\Stop automatic updates" (the addon stays), or put everything back with "UW Guild setup", Undo UW changes.
#
# The early setup opens a window (the part "The window" below) and minimizes this one. Where Windows can't draw it, and in
# the normal setup, it asks here in text.
#
# Options: -Text (no window), -Quiet (the hourly task: no output, no questions), -Remove, -UseGuild (the guild's UW_Guild instead of your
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
  [switch]$Text,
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
$LOOK_FILE = "UW-Guild-Setup-look.zip"           # the window's fonts and pictures (installer/look)
$MAX_LOOK = 2MB
$TEXT_TYPES = @(".toc", ".lua", ".xml", ".md", ".txt")
# Not a member's edit: what Windows and a Mac leave in folders, and the picks this setup writes for the game.
$JUNK = @("thumbs.db", "desktop.ini", ".ds_store")
$PICKS_FILE = "SetupPicks.lua"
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
# Another addon that does the same job, by AddOns folder: theirs stays, it's never listed as missing, and ours starts
# unticked (Core.lua ns.KIT, docs/suite).
$TWINS = @{ "OpenMap" = @("Leatrix_Maps"); "EllesmereUI" = @("ElvUI"); "Auctionator" = @("Auctioneer", "TradeSkillMaster")
  "RareScanner" = @("SilverDragon") }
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
$PRACTICE = "$StateDir-practice"                  # see Start-UWPractice
$LOG = Join-Path $StateDir "update.log"
$CONFIG = Join-Path $StateDir "config.json"
$SCRIPT_COPY = Join-Path $StateDir "uw-update.ps1"
$SAVED_DIR = Join-Path $StateDir "saved"
$MENU = [IO.Path]::Combine([Environment]::GetFolderPath("Programs"), "UW Guild addon")
$script:SavedCopy = ""
$LOCK_FILE = "update.lock"
$BUSY = "UW Guild is being updated right now. Try again in a minute"
$script:Lock = $null
$WINDOW_ON = $true                      # as UWWINDOW above: the Start menu runs this file without those lines
$script:HasWindow = $false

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

function OneAtATime([int]$wait = 60) {
  # The hourly check, the setup window and the Start menu share the same download, staging folder and addon folder. Two at
  # once left an addon without four of its files (28 Dec 2026), so only the one holding this file may work. Windows lets go
  # of it when the program ends, however it ends. $true when this call took it: only that one calls LetGo.
  if ($script:Lock) { return $false }
  if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
  $until = [DateTime]::UtcNow.AddSeconds($wait)
  while ($true) {
    if (-not (OldCheckRuns)) {
      try {
        $script:Lock = [IO.File]::Open((Join-Path $StateDir $LOCK_FILE), "OpenOrCreate", "ReadWrite", "None")
        return $true
      } catch {
        $why = $_.Exception.GetBaseException()
        if ($why.GetType() -ne [IO.IOException]) { throw $why.Message }       # not in use: this PC won't let us write there
      }
    }
    if ([DateTime]::UtcNow -ge $until) { throw $BUSY }
    Start-Sleep -Milliseconds 500
  }
}

function MyTurn {
  # For someone at the screen: said before the wait, so a minute of nothing doesn't look stuck.
  try { $null = OneAtATime 0 } catch {
    if ($_.Exception.Message -ne $BUSY) { throw }
    Say "An update is already running. Waiting for it to finish."
    $null = OneAtATime
  }
}

function LetGo {
  if ($script:Lock) { $script:Lock.Dispose() }
  $script:Lock = $null
}

function OldCheckRuns {
  # The hourly check runs the copy an earlier setup made. One from before the lock doesn't know it, so ask Windows if it's
  # running. Installing replaces that copy, and then this costs nothing.
  if ($TestRun -or $Quiet -or $NoSchedule -or -not (Test-Path -LiteralPath $SCRIPT_COPY)) { return $false }
  try {
    if ([IO.File]::ReadAllText($SCRIPT_COPY).Contains($LOCK_FILE)) { return $false }
    return [string](Get-ScheduledTask -TaskName $TASK -ErrorAction Stop).State -eq "Running"
  } catch { return $false }
}

function Done([int]$code) {
  LetGo                                            # before the wait below: a window left open must not stop the updates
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
    foreach ($twin in @($TWINS[$name])) {              # another addon that does the same job, like ElvUI
      if ($twin -and (Test-Path -LiteralPath (Join-Path $addonsDir $twin) -PathType Container)) { $has = $true }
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
  if ($addonsDir.StartsWith($PRACTICE + $SEP, [StringComparison]::OrdinalIgnoreCase)) { return $false }
  if (Test-Path -LiteralPath (Join-Path $addonsDir "$ADDON\.uw-local-tests.txt")) { return $true }
  $docs = [Environment]::GetFolderPath("MyDocuments")
  if ($docs -and (Test-Path -LiteralPath (Join-Path $docs "Unbothered-Warlords\bot\running.txt"))) { return $true }
  return $false
}

function GameRunning([string]$addonsDir) {
  # Windows hides where a program is when it runs as administrator or for someone else on this PC, but never its name.
  # Then one with the game's own name counts as open: waiting an hour is better than an update the game loads half of.
  if ($addonsDir.StartsWith($PRACTICE + $SEP, [StringComparison]::OrdinalIgnoreCase)) { return $false }
  $forever = Split-Path -Parent (Split-Path -Parent $addonsDir)
  $names = @("Wow") + @(Get-ChildItem -LiteralPath $forever -Filter "*.exe" -ErrorAction SilentlyContinue | ForEach-Object { $_.BaseName })
  $all = @(Get-Process -ErrorAction SilentlyContinue)
  foreach ($p in $all) {
    $path = $null
    try { $path = $p.Path } catch { }
    if (-not $path) { if ($p.ProcessName -in $names) { return $true } }
    elseif ($path.StartsWith($forever + $SEP, [StringComparison]::OrdinalIgnoreCase)) { return $true }
  }
  return ($all.Count -eq 0)                            # no list at all: nobody can tell, so not now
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
    if ($item.Attributes -band [IO.FileAttributes]::ReadOnly) {           # Windows won't delete a read-only folder
      $item.Attributes = [IO.FileAttributes]::Normal
    }
    foreach ($c in [IO.Directory]::GetFileSystemEntries($p)) { SafeRemove $c }
    [IO.Directory]::Delete($p, $false)
  } else {
    $item.Attributes = [IO.FileAttributes]::Normal
    [IO.File]::Delete($p)
  }
}

function MoveFolder([string]$from, [string]$to) {
  # One rename: the whole folder moves or nothing does. Move-Item goes file by file when something in the folder is open,
  # stops half way and leaves both halves. A virus scanner lets go of new files within a second or two, so it tries again.
  for ($n = 1; ; $n++) {
    try { [IO.Directory]::Move($from, $to); return } catch {
      if ($n -ge 4) { throw $_.Exception.GetBaseException().Message }
      Start-Sleep -Milliseconds 500
    }
  }
}

function MarkToc([string]$addonsDir, [bool]$on) {
  # "## X-UW-Updater: <date>" in the installed TOC tells UW_Guild in game that this copy updates itself (Onboarding.lua
  # hasUpdater): its newer-version line then needs no link, and it never suggests this setup.
  $toc = Join-Path $addonsDir "$ADDON\$ADDON.toc"
  if (-not (Test-Path -LiteralPath $toc) -or (IsLink (Join-Path $addonsDir $ADDON))) { return }
  # Only that line comes and goes: without it the file is byte for byte what it was.
  $text = [IO.File]::ReadAllText($toc)
  $new = [regex]::Replace($text, '(?m)^[ \t]*##[ \t]*X-UW-Updater[ \t]*:[^\n]*(\n|\z)', '')
  if ($on) {
    $nl = "`n"
    if ($new.Contains("`r`n")) { $nl = "`r`n" }
    $after = [regex]::Match($new, '(?m)^[ \t]*##[ \t]*Version[ \t]*:[^\n]*\n')
    $new = $new.Insert($after.Index + $after.Length, "## X-UW-Updater: " + [DateTime]::UtcNow.ToString("yyyy-MM-dd") + $nl)
  }
  if ($new -cne $text) { [IO.File]::WriteAllText($toc, $new, (New-Object Text.UTF8Encoding($false))) }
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

function ReadBytes([string]$file) {
  # A backup or a virus scanner can hold a file for a moment, so it tries again, as MoveFolder does.
  for ($n = 1; ; $n++) {
    try { return ,[IO.File]::ReadAllBytes($file) } catch {
      $why = $_.Exception.GetBaseException()
      if ($why.GetType() -ne [IO.IOException]) { throw $why.Message }
      if ($n -ge 4) { throw "$(Split-Path -Leaf $file) is open in another program" }
      Start-Sleep -Milliseconds 500
    }
  }
}

function NotAnEdit([string]$rel) {
  return ($rel -ieq $PICKS_FILE) -or ($JUNK -contains $rel.Substring($rel.LastIndexOf('/') + 1).ToLowerInvariant())
}

function OwnFiles([string]$here, $known) {
  # The files in an installed UW_Guild that no version of ours ever held: edited by the member, or added.
  foreach ($rel in @(FilesIn $here | Sort-Object)) {
    if (NotAnEdit $rel) { continue }
    $path = $rel
    while ($path -like "$ADDON/*") { $path = $path.Substring($ADDON.Length + 1) }     # unzipped one folder too deep
    $full = Join-Path $here $rel
    $prints = $known[$path.ToLowerInvariant()]
    if ((IsLink $full) -or -not $prints -or -not $prints.ContainsKey((Fingerprint $path (ReadBytes $full)))) { $rel }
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
    if (-not $folder.EndsWith("-whole")) { continue }
    try { if (@(OwnFiles $copy $known).Count -eq 0) { SafeRemove $folder } } catch { }     # can't be read: it stays
  }
}

function BesideAddOns([string]$addonsDir) {
  # Where the new folder waits to go in, and the old one until the new one is in: outside AddOns. An AddOns that is a link
  # can be on another drive, which a rename can't cross, so there it's inside (the game loads no folder without its own .toc).
  if (IsLink $addonsDir) { return $addonsDir }
  return (Split-Path -Parent $addonsDir)
}

function ClearOld([string]$addonsDir) {
  # The folder an update replaced goes. One that Windows won't delete gets another name, so it never blocks the next update
  # and never comes back as the addon.
  $beside = BesideAddOns $addonsDir
  $backup = Join-Path $beside "$ADDON.uw-old"
  foreach ($stuck in @([IO.Directory]::GetDirectories($beside, "$ADDON.uw-old-*"))) { try { SafeRemove $stuck } catch { } }
  try { SafeRemove $backup } catch { MoveFolder $backup ("$backup-" + [DateTime]::UtcNow.Ticks) }
}

function SwapIn([string]$addonsDir, [string]$stage) {
  # The staged folder becomes AddOns\UW_Guild; the old one comes back if that fails.
  $here = Join-Path $addonsDir $ADDON
  $backup = Join-Path (BesideAddOns $addonsDir) "$ADDON.uw-old"
  if (-not (Test-Path -LiteralPath $addonsDir)) { New-Item -ItemType Directory -Path $addonsDir -Force | Out-Null }
  $moved = $false
  try {
    if (Test-Path -LiteralPath $here) {
      ClearOld $addonsDir
      # Windows can allow taking a folder out of AddOns and refuse putting one in: find out while the old one is still there.
      $try = Join-Path $addonsDir "$ADDON.uw-try"
      New-Item -ItemType Directory -Path $try -Force | Out-Null
      SafeRemove $try
      MoveFolder $here $backup
      $moved = $true
    }
    MoveFolder $stage $here
  } catch {
    $why = $_.Exception.Message.TrimEnd('.')
    if ($moved) {
      try { MoveFolder $backup $here } catch { $why += ". Your UW_Guild is safe in $backup. The next update will put it back" }
    }
    try { SafeRemove $stage } catch { }
    throw "couldn't swap the addon folder (is a file in it open?): $why"
  }
  try { ClearOld $addonsDir } catch { }
}

function FinishCutSwap([string]$addonsDir) {
  # The PC went off between the swap's two renames: the only copy is the old one, so it goes back first. One left
  # beside a finished update goes, or a UW_Guild deleted later would come back from it.
  ClearStages $addonsDir
  $here = Join-Path $addonsDir $ADDON
  $backup = Join-Path (BesideAddOns $addonsDir) "$ADDON.uw-old"
  if (-not (Test-Path -LiteralPath $backup -PathType Container) -or (IsLink $backup)) { return }
  if ((Test-Path -LiteralPath $here) -or (IsLink $here)) {
    try { ClearOld $addonsDir } catch { }
    return
  }
  if (-not (Test-Path -LiteralPath $addonsDir)) { New-Item -ItemType Directory -Path $addonsDir -Force | Out-Null }
  MoveFolder $backup $here
}

function ClearStages([string]$addonsDir) {
  # Whatever a stopped run unpacked. "uw-next" is ours alone while we hold the lock. Setups from before the lock unpack in
  # "uw-new" and may be busy with it right now, so that one goes only after an hour (28 Dec 2026).
  $beside = BesideAddOns $addonsDir
  try { SafeRemove (Join-Path $beside "$ADDON.uw-next") } catch { }
  try {
    $older = Get-Item -LiteralPath (Join-Path $beside "$ADDON.uw-new") -Force -ErrorAction Stop
    if ($older.LastWriteTimeUtc -lt [DateTime]::UtcNow.AddHours(-1)) { SafeRemove $older.FullName }
  } catch { }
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
  $stage = Join-Path (BesideAddOns $addonsDir) "$ADDON.uw-next"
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

function KeepMine($mine, [string]$own) {
  # Whether the member's own files stay. Keeping them is the answer to everything but a clear no, and the hourly check
  # never asks.
  if ($own -eq "Guild") { return $false }
  if ($own -eq "Keep" -or $Quiet) { return $true }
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
    try {
      Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $dest -Headers @{ "Cache-Control" = "no-cache" } -TimeoutSec 60 -MaximumRedirection 0
    } catch {
      Log "${name}: $($_.Exception.Message)"
      throw "the guild's site didn't answer"
    }
  } elseif ($Source -match '^[a-z]+://') {
    throw "Only https:// sources are allowed, not $Source"
  } else {
    try { Copy-Item -LiteralPath (Join-Path $Source $name) -Destination $dest -Force } catch { throw "the guild's site didn't answer" }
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

function CheckStage($sizes, [string]$stage) {
  # Every file of the zip, whole, right before the folder goes in: something else on this PC may have taken one meanwhile.
  foreach ($rel in $sizes.Keys) {
    $file = New-Object IO.FileInfo((Join-Path $stage $rel))
    if (-not $file.Exists -or $file.Length -ne $sizes[$rel]) { throw "$rel went missing while the update was unpacked" }
  }
}

function ReadSite {
  # The site's version.json, once its signature and every field we use check out. Throws with a reason when they don't.
  if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
  $vfile = Join-Path $StateDir "version.json"
  $sfile = Join-Path $StateDir "version.json.sig"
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
    if (-not [regex]::IsMatch([string]$info.version, $VERSION_RX)) { throw "version.json has no valid version" }
    if ([string]$info.zip -ne "$ADDON.zip") { throw "version.json names an unexpected file" }
    if (([string]$info.zip_sha256) -notmatch '^[0-9a-fA-F]{64}$') { throw "version.json has no valid SHA-256" }
    if ([int64]$info.zip_bytes -le 0 -or [int64]$info.zip_bytes -gt $MAX_ZIP) { throw "version.json has an unexpected size" }
    return $info
  } finally {
    foreach ($tmpFile in @($vfile, $sfile)) { DropFile $tmpFile }
  }
}

function Update([string]$addonsDir, [string]$own = "") {
  # Returns "updated", "current", "newer" or "kept" (the member's own changes stay). Throws with a reason when it can't.
  # own: "Keep" or "Guild" for a folder the member changed; "" asks them.
  FinishCutSwap $addonsDir
  $zipFile = Join-Path $StateDir "$ADDON.zip"
  $knownFile = Join-Path $StateDir $KNOWN_FILE
  $firstTry = $false
  try {
    $info = ReadSite
    $want = [string]$info.version
    $sha = ([string]$info.zip_sha256).ToLowerInvariant()
    $bytes = [int64]$info.zip_bytes

    $here = Join-Path $addonsDir $ADDON
    if (IsLink $here) { throw "AddOns\$ADDON is a link to another folder; replace it by hand" }
    $have = TocVersion (Join-Path $here "$ADDON.toc")
    $haveKey = VersionKey $have
    $wantKey = VersionKey $want
    if ($haveKey -gt $wantKey) { return "newer" }
    $before = ReadBefore $addonsDir
    if (-not $before) { $before = StartBefore $addonsDir }
    if ($before.had -eq "folder" -and -not $before.copy -and -not (Test-Path -LiteralPath $here)) {
      $before.had = "nothing"                          # they deleted it before we ever changed it: nothing to copy or bring back
      SaveBefore $before
    }
    $firstTry = -not ((Test-Path -LiteralPath $here) -or $before.copy -or (Test-Path -LiteralPath (StateFile "installed" $addonsDir)))
    # Someone who runs the setup because the addon looks broken gets lost files back, though the version is right.
    if ($have -eq $want -and $own -ne "Guild" -and ($Quiet -or -not (FilesGone $addonsDir))) { return "current" }

    $copyFirst = $false
    $known = $null
    $there = Test-Path -LiteralPath $here
    if ($there) {
      $known = KnownFiles $info $knownFile
      $mine = @()
      if ($known) { $mine = @(OwnFiles $here $known) }
      if ($mine.Count -gt 0 -and (KeepMine $mine $own)) {
        Log "kept $have, waiting with ${want}: $(SomeNames $mine)"
        return "kept"
      }
      # Ours from an older setup, with their edits in it: undo brings that one back, not just takes ours out.
      if ($mine.Count -gt 0 -and -not (Test-Path -LiteralPath (StateFile "installed" $addonsDir))) { $before.had = "folder" }
      $copyFirst = $mine.Count -gt 0 -or -not $known     # no list to compare with: copy it all, so nothing can be lost
    }

    Fetch "$ADDON.zip" $zipFile
    $len = (Get-Item -LiteralPath $zipFile).Length
    if ($len -ne $bytes) { throw "the download is $len bytes, version.json says $bytes" }
    $got = (Get-FileHash -LiteralPath $zipFile -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($got -ne $sha) { throw "the download's SHA-256 doesn't match version.json" }

    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $stage = Join-Path (BesideAddOns $addonsDir) "$ADDON.uw-next"          # same drive: the swap is two renames
    SafeRemove $stage
    $zip = [IO.Compression.ZipFile]::OpenRead($zipFile)
    $sizes = @{}
    try {
      CheckEntries $zip $want
      foreach ($e in $zip.Entries) {
        if (-not ($e.FullName -match '[\\/]$')) { $sizes[($e.FullName -replace '[\\/]', $SEP).Substring($ADDON.Length + 1)] = $e.Length }
      }
      New-Item -ItemType Directory -Path $stage -Force | Out-Null
      Unpack $zip $stage
    } catch { SafeRemove $stage; throw } finally { $zip.Dispose() }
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
    if ($there -and (GameRunning $addonsDir)) {        # opened while the zip came down
      SafeRemove $stage
      throw "WoW Forever was opened during the update"
    }
    # Undo needs the folder from before our first change, so that one is copied even when nobody edited it.
    $forUndo = $before.had -eq "folder" -and -not $before.copy
    if (($copyFirst -or $forUndo) -and (Test-Path -LiteralPath $here) -and @(FilesIn $here).Count -gt 0) {
      $copy = ""
      $end = ""
      if (-not $known -and -not $forUndo) { $end = "-whole" }
      try { $copy = SaveCopy $here $have $end } catch { SafeRemove $stage; throw }
      if ($copyFirst) { $script:SavedCopy = $copy }
      if ($forUndo) { $before.copy = $copy; SaveBefore $before }
      Log "copied the folder to $copy"
    }
    try { CheckStage $sizes $stage } catch { SafeRemove $stage; throw }
    SwapIn $addonsDir $stage
    NoteInstalled $addonsDir
    WritePicks $addonsDir
    if ($known) { DropWholeCopies $known }
    return "updated"
  } catch {
    # A first install that put nothing in: what it unpacked goes, and then there's nothing for undo to offer.
    $why = $_
    if ($firstTry -and -not (Test-Path -LiteralPath $here)) {
      try {
        SafeRemove (Join-Path (BesideAddOns $addonsDir) "$ADDON.uw-next")
        DropFile (StateFile "before" $addonsDir)
      } catch { }                                      # still there: undo stays, and clears it
    }
    throw $why
  } finally {
    foreach ($tmpFile in @($zipFile, $knownFile)) { DropFile $tmpFile }
  }
}

# --- Undo -------------------------------------------------------------------------------------------------------
# "Part of the installer should keep an easy 'revert all changes' function" (Louis, 24 Dec 2026). Before setup first
# changes a game folder it writes down what was there. Undo puts that back, keeps a copy of anything changed since, and
# turns updates off.

function DropFile([string]$p) {
  if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force -ErrorAction SilentlyContinue }
}

function StateFile([string]$what, [string]$addonsDir) {
  # One file per game folder, so a second WoW Forever has its own undo.
  $id = (HexSha ([Text.Encoding]::UTF8.GetBytes($addonsDir.TrimEnd('\', '/').ToLowerInvariant()))).Substring(0, 8)
  return (Join-Path $StateDir "$what-$id.json")
}

function ReadState([string]$file) {
  if (-not (Test-Path -LiteralPath $file)) { return $null }
  try { return ([IO.File]::ReadAllText($file) | ConvertFrom-Json) } catch { return $null }
}

function WriteState([string]$file, $value) {
  # Written beside, then moved over: a PC that goes off in the middle never leaves half a file.
  if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
  [IO.File]::WriteAllText("$file.new", ($value | ConvertTo-Json -Depth 5), (New-Object Text.UTF8Encoding($false)))
  Move-Item -LiteralPath "$file.new" -Destination $file -Force
}

function OursAlready([string]$addonsDir) {
  # Whether an earlier setup of ours, from before undo existed, installed this copy.
  $toc = Join-Path $addonsDir "$ADDON\$ADDON.toc"
  if (Test-Path -LiteralPath $toc) {
    foreach ($line in [IO.File]::ReadAllLines($toc)) { if ($line -match '^\s*##\s*X-UW-Updater\s*:') { return $true } }
  }
  $cfg = ReadConfig
  return [bool]($cfg -and $cfg.auto -and ([string]$cfg.addons) -ieq $addonsDir)
}

function ReadBefore([string]$addonsDir) {
  $b = ReadState (StateFile "before" $addonsDir)
  if ($b -and [string]$b.had -in @("nothing", "folder")) { return $b }
  return $null
}

function SaveBefore($before) { WriteState (StateFile "before" ([string]$before.addons)) $before }

function StartBefore([string]$addonsDir) {
  # had: "nothing" (no UW_Guild, or an unedited one our older setup put there) or "folder"; copy: where that folder is kept, once
  # something replaced it; kit: the kit addons that were there, so undo and "switch off" never count those as ours.
  $had = "nothing"
  if ((Test-Path -LiteralPath (Join-Path $addonsDir $ADDON)) -and -not (OursAlready $addonsDir)) { $had = "folder" }
  $before = [pscustomobject]@{ addons = $addonsDir; at = [DateTime]::UtcNow.ToString("yyyy-MM-ddTHH:mm:ssZ"); had = $had
    copy = ""; kit = @(KitFolders | Where-Object { Test-Path -LiteralPath (Join-Path $addonsDir $_) }) }
  SaveBefore $before
  return $before
}

function NoteInstalled([string]$addonsDir) {
  # What we just installed, file by file, so undo can tell what was changed since without asking the site.
  $here = Join-Path $addonsDir $ADDON
  $files = @{}
  foreach ($rel in @(FilesIn $here)) { $files[$rel] = Fingerprint $rel ([IO.File]::ReadAllBytes((Join-Path $here $rel))) }
  WriteState (StateFile "installed" $addonsDir) @{ files = $files }
}

function FilesGone([string]$addonsDir) {
  # True when a file its own TOC loads isn't there, or one we installed has gone missing since. The TOC comes first: two
  # updates at once could leave files out of our list too.
  $here = Join-Path $addonsDir $ADDON
  $toc = Join-Path $here "$ADDON.toc"
  if (Test-Path -LiteralPath $toc) {
    foreach ($line in [IO.File]::ReadAllLines($toc)) {
      $rel = $line.Trim() -replace '[\\/]', $SEP
      if ($rel -match '^[^#\[]+\.(lua|xml)$' -and -not (Test-Path -LiteralPath (Join-Path $here $rel))) { return $true }
    }
  }
  $list = ReadState (StateFile "installed" $addonsDir)
  if (-not $list) { return $false }
  foreach ($file in $list.files.PSObject.Properties) {
    if (-not (Test-Path -LiteralPath (Join-Path $here $file.Name))) { return $true }
  }
  return $false
}

function ChangedSince([string]$addonsDir) {
  # Files changed or added since our last install; $null when that install left no list (an older setup of ours).
  $list = ReadState (StateFile "installed" $addonsDir)
  if (-not $list) { return $null }
  $here = Join-Path $addonsDir $ADDON
  $out = @()
  foreach ($rel in @(FilesIn $here | Sort-Object)) {
    if (NotAnEdit $rel) { continue }
    $full = Join-Path $here $rel
    if ((IsLink $full) -or ([string]$list.files.$rel) -ne (Fingerprint $rel ([IO.File]::ReadAllBytes($full)))) { $out += $rel }
  }
  return ,$out
}

function Get-UWUndo([string]$AddOns) {
  # What undo would do, and what it can't, in plain words. Changes nothing.
  $here = Join-Path $AddOns $ADDON
  $before = ReadBefore $AddOns
  $can = [bool]$before
  if (-not $before -and (OursAlready $AddOns)) { $can = $true; $before = @{ had = "nothing"; copy = "" } }
  if (-not $can) { return @{ Can = $false; Lines = @(); Cannot = @() } }
  $lines = @()
  $cannot = @()
  $there = Test-Path -LiteralPath $here
  if ($before.had -eq "folder" -and $before.copy) {
    $lines += "The UW Guild you had before setup comes back."
  } elseif ($before.had -eq "folder") {
    $lines += "Your UW Guild folder stays as it is. Setup never replaced it."
  } elseif ($there) {
    $lines += "UW Guild leaves WoW Forever."
  }
  if ($there -and -not ($before.had -eq "folder" -and -not $before.copy)) {
    $changed = ChangedSince $AddOns
    if ($null -eq $changed) { $lines += "The UW Guild folder you have now is copied first." }
    elseif ($changed.Count -gt 0) { $lines += "What you changed since is copied first: $(SomeNames $changed)." }
  }
  $cfg = ReadConfig
  if ($cfg -and $cfg.auto) { $lines += "UW Guild stops updating itself." }
  if ($there) {
    if (HasPicks (GoesBack $before $here)) { $lines += "At your next login, UW Guild offers to put your game settings back." }
    else { $cannot += "Settings you changed with UW Guild in the game. First log in and press Undo UW changes there." }
  }
  $new = @(KitFolders | Where-Object { (Test-Path -LiteralPath (Join-Path $AddOns $_)) -and $_ -notin @($before.kit) })
  if ($new.Count -gt 0) { $cannot += "The other addons stay. Remove them where you got them, like the CurseForge app." }
  return @{ Can = $true; Lines = $lines; Cannot = $cannot }
}

function GoesBack($before, [string]$here) {
  # The UW_Guild folder that's in the game after undo, or "" when none is.
  if ($before.had -ne "folder") { return "" }
  if ($before.copy) { return [string]$before.copy }
  return $here
}

function Undo-UW([string]$AddOns) {
  $took = OneAtATime
  try { return (UndoNow $AddOns) } finally { if ($took) { LetGo } }
}

function UndoNow([string]$AddOns) {
  # Each step leaves either the old folder or the new one in place, and undo can be pressed again if it stops halfway.
  if (GameRunning $AddOns) { throw "WoW Forever is open. Close it first, then press Undo UW changes again" }
  $here = Join-Path $AddOns $ADDON
  $before = ReadBefore $AddOns
  if (-not $before) {
    if (-not (OursAlready $AddOns)) { throw "There's nothing here that setup can undo" }
    $before = @{ had = "nothing"; copy = "" }
  }
  FinishCutSwap $AddOns
  if (IsLink $here) { throw "AddOns\$ADDON is a link to another folder; replace it by hand" }
  $stage = Join-Path (BesideAddOns $AddOns) "$ADDON.uw-next"
  SafeRemove $stage                                   # what a setup or an undo that stopped halfway left
  $lines = @()
  $copy = ""
  $there = Test-Path -LiteralPath $here
  $stays = $before.had -eq "folder" -and -not $before.copy
  if ($before.copy -and -not (Test-Path -LiteralPath ([string]$before.copy) -PathType Container)) {
    throw "The copy of your UW Guild is gone from $($before.copy), so nothing was changed"
  }
  if ($there -and -not $stays) {
    $changed = ChangedSince $AddOns
    if (($null -eq $changed -or $changed.Count -gt 0) -and -not ($before.copy -and (SameFolder $here ([string]$before.copy)))) {
      $copy = SaveCopy $here (TocVersion (Join-Path $here "$ADDON.toc")) "-replaced"
    }
  }
  if ($stays) {
    $lines += "Your UW Guild folder is as you left it."
  } elseif ($before.copy) {
    try { CopyFolder ([string]$before.copy) $stage } catch { SafeRemove $stage; throw }
    SwapIn $AddOns $stage
    $lines += "The UW Guild you had before setup is back."
  } elseif ($there) {
    # Out of AddOns in one move, so the game never sees half of it.
    try { MoveFolder $here $stage } catch {
      throw "Couldn't take UW Guild out (is a file in it open?): $($_.Exception.Message)"
    }
    SafeRemove $stage
    $lines += "UW Guild is out of WoW Forever."
  }
  $cfg = ReadConfig
  if ($cfg -and $cfg.auto -and ([string]$cfg.addons) -ieq $AddOns) {
    TurnOffUpdates
    $lines += "UW Guild no longer updates itself."
  }
  MarkToc $AddOns $false                              # a folder that's still there is theirs, and nothing updates it now
  if (HasPicks $here) {
    WriteSetupPicks $here "undo = true"
    $lines += "At your next login, UW Guild offers to put your game settings back."
  }
  foreach ($what in @("picks", "installed", "before")) { DropFile (StateFile $what $AddOns) }
  Log "undone ($AddOns)"
  return @{ Lines = $lines; SavedCopy = $copy }
}

# --- What was picked --------------------------------------------------------------------------------------------
# Outside the game nobody can switch an addon off or try a layout, so the picks go to UW Guild, which asks at login.

function KitFolders {
  if (Get-Command Get-UWCatalog -ErrorAction SilentlyContinue) { return @(Get-UWCatalog | ForEach-Object { $_.Folder }) }
  return @($KIT.Keys)
}

function HasPicks([string]$folder) {
  # Builds from before the setup window have no such file, and the game would never read one.
  return [bool]($folder -and (Test-Path -LiteralPath (Join-Path $folder $PICKS_FILE) -PathType Leaf))
}

function WriteSetupPicks([string]$folder, [string]$what, [long]$at = 0) {
  if (-not $at) { $at = [long]([DateTime]::UtcNow - [DateTime]"1970-01-01").TotalSeconds }
  $lua = "-- Written by the guild's setup. UW Guild reads it once, at your next login.`nlocal _, ns = ...`n" +
    "ns.SETUP_PICKS = { at = $at, $what }`n"
  [IO.File]::WriteAllText((Join-Path $folder $PICKS_FILE), $lua, (New-Object Text.UTF8Encoding($false)))
}

function WritePicks([string]$addonsDir) {
  # Again after every install: the new folder comes with an empty one. The game acts once on each "at".
  $here = Join-Path $addonsDir $ADDON
  $picks = ReadState (StateFile "picks" $addonsDir)
  if (-not $picks -or -not (HasPicks $here)) { return }
  $layout = "false"
  if ([string]$picks.layout -eq "guild") { $layout = "true" }
  $off = @($picks.off | Where-Object { $_ -match '^[A-Za-z0-9_-]+$' } | ForEach-Object { "`"$_`"" }) -join ", "
  WriteSetupPicks $here "layout = $layout, off = { $off }" ([long]$picks.at)
}

function Set-UWPicks([string]$AddOns, $Picks) {
  # off: only what the guild's set would add. An addon that was there before setup is never switched off for them.
  # Quiet (Only UW Guild): none at all, and the ticks are kept for the next time setup opens.
  $before = ReadBefore $AddOns
  $had = @()
  if ($before) { $had = @($before.kit) }
  $on = @{}
  $off = @()
  foreach ($f in @(KitFolders)) {
    $on[$f] = [bool]$Picks.Addons.$f
    if (-not $on[$f] -and $f -notin $had -and -not $Picks.Quiet) { $off += $f }
  }
  $layout = "own"
  if ([string]$Picks.Layout -eq "guild") { $layout = "guild" }
  $at = [long]([DateTime]::UtcNow - [DateTime]"1970-01-01").TotalSeconds
  WriteState (StateFile "picks" $AddOns) @{ at = $at; layout = $layout; off = $off; addons = $on }
  WritePicks $AddOns
}

# --- What the window asks ---------------------------------------------------------------------------------------
# installer/window.ps1 calls only Get-UWFound, Get-UWState, Install-UW, Get-UWUndo, Undo-UW and Set-UWPicks. None of them
# prints, asks or exits; they throw one plain sentence.

function Get-UWFound { return @(FindForever | ForEach-Object { $_ }) }

function Start-UWPractice {
  # For someone whose UW Guild is a test copy: an empty game folder, with setup's own files beside it and no automatic
  # updates, so every screen and Undo can be tried without touching the game. Main deletes it when the window closes.
  SafeRemove $PRACTICE
  $dir = Join-Path $PRACTICE "World of Warcraft\_forever_\Interface\AddOns"
  New-Item -ItemType Directory -Path $dir -Force | Out-Null
  $script:StateDir = Join-Path $PRACTICE "setup"
  $script:LOG = Join-Path $StateDir "update.log"
  $script:CONFIG = Join-Path $StateDir "config.json"
  $script:SCRIPT_COPY = Join-Path $StateDir "uw-update.ps1"
  $script:SAVED_DIR = Join-Path $StateDir "saved"
  $script:NoSchedule = $true
  return $dir
}

function Get-UWState([string]$AddOns) {
  $game = ($AddOns -replace '[\\/]+Interface[\\/]+AddOns[\\/]*$', '')
  if ($game -eq $AddOns -or (Split-Path -Leaf $game) -ine "_forever_" -or -not (Test-Path -LiteralPath $game -PathType Container)) {
    throw "There's no WoW Forever in that folder"
  }
  $here = Join-Path $AddOns $ADDON
  $have = TocVersion (Join-Path $here "$ADDON.toc")
  $there = Test-Path -LiteralPath $here
  $before = ReadBefore $AddOns
  $state = @{ Kind = "none"; Version = $have; Latest = ""; Mine = @(); Running = (GameRunning $AddOns); Layout = "none"
    HasUndo = [bool]($before -or ($there -and (OursAlready $AddOns))); Addons = @{}; Picks = $null
    Reads = (HasPicks $here) }                    # this UW Guild reads what was picked here
  foreach ($f in @(KitFolders)) {
    $state.Addons[$f] = "missing"
    if (Test-Path -LiteralPath (Join-Path $AddOns $f)) { $state.Addons[$f] = "have"; continue }
    foreach ($twin in @($TWINS[$f])) {
      if ($twin -and (Test-Path -LiteralPath (Join-Path $AddOns $twin))) { $state.Addons[$f] = "twin:$twin"; break }
    }
  }
  $picks = ReadState (StateFile "picks" $AddOns)
  if ($picks) { $state.Picks = @{ Addons = $picks.addons; Layout = [string]$picks.layout } }
  if ($state.Addons["EllesmereUI"] -eq "have") { $state.Layout = "own" }

  if (IsLink $here) { $state.Kind = "dev"; return $state }
  if (Test-Path -LiteralPath (Join-Path $here ".uw-local-tests.txt")) {
    $state.Kind = "dev"
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $here "$ADDON.toc"))) {
      if ($line -match '^\s*##\s*X-UW-Source\s*:\s*curseforge') { $state.Kind = "app" }
    }
    return $state
  }
  if ((-not $TestRun -and (IsOfficerPc $AddOns)) -or $have -match '^(dev|@)') { $state.Kind = "dev"; return $state }
  $took = OneAtATime                             # what it fetches goes in the files the hourly check uses
  try {
    $info = ReadSite
    $have = TocVersion (Join-Path $here "$ADDON.toc")                       # an update may have just finished
    $there = Test-Path -LiteralPath $here
    $state.Version = $have
    $state.Latest = [string]$info.version
    if (-not $there) {
      if (Test-Path -LiteralPath (Join-Path (BesideAddOns $AddOns) "$ADDON.uw-old")) { $state.Kind = "halfway" }
      return $state
    }
    if ((VersionKey $have) -gt (VersionKey $state.Latest)) { $state.Kind = "newer"; return $state }
    $file = Join-Path $StateDir $KNOWN_FILE
    try { $known = KnownFiles $info $file } finally { DropFile $file }
    $state.Kind = "ours"
    if ($known) { $state.Mine = @(OwnFiles $here $known) }
    if ($state.Mine.Count -gt 0) { $state.Kind = "changed" }
    return $state
  } finally { if ($took) { LetGo } }
}

function Install-UW([string]$AddOns, [string]$Mine = "Keep") {
  $took = OneAtATime
  try { return (InstallNow $AddOns $Mine) } finally { if ($took) { LetGo } }
}

function InstallNow([string]$AddOns, [string]$Mine) {
  if (GameRunning $AddOns) { throw "WoW Forever is open. Close it first, then try again" }
  $script:SavedCopy = ""
  $result = Update $AddOns $Mine
  $version = TocVersion (Join-Path $AddOns "$ADDON\$ADDON.toc")
  if ($result -ne "kept") { Log "$result $version ($AddOns)" }
  $updates = $true
  if (-not $NoSchedule) {
    try { TurnOnUpdates $AddOns } catch { $updates = $false; Log "schedule failed: $($_.Exception.Message)" }
  }
  if ($updates -and -not $NoSchedule -and $result -in @("updated", "current")) {
    try { MarkToc $AddOns $true } catch { Log "couldn't mark the TOC: $($_.Exception.Message)" }
  }
  return @{ Result = $result; Version = $version; SavedCopy = $script:SavedCopy; Updates = $updates
    Reads = (HasPicks (Join-Path $AddOns $ADDON)) }
}

# --- Automatic updates ------------------------------------------------------------------------------------------

function Shortcut([string]$lnk, [string]$target, [string]$arguments, [string]$what, [int]$window = 1) {
  $sh = New-Object -ComObject WScript.Shell
  $s = $sh.CreateShortcut($lnk)
  $s.TargetPath = $target
  $s.Arguments = $arguments
  $s.WorkingDirectory = $StateDir
  $s.Description = $what
  $s.WindowStyle = $window                         # 1 normal, 7 minimized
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
  Shortcut (Join-Path $MENU "Update UW Guild addon now.lnk") $ps "$base -Text" "Check for a new UW_Guild and install it now"
  if ($HasWindow) {        # only where it opened just now: the Start menu has no text setup to fall back to
    Shortcut (Join-Path $MENU "UW Guild setup.lnk") $ps "-NoProfile -STA -ExecutionPolicy Bypass -File `"$SCRIPT_COPY`"" "Change what you picked, or undo UW changes" 7
  }
  Shortcut (Join-Path $MENU "Stop automatic updates.lnk") $ps "$base -Remove" "Stop updating UW_Guild automatically (the addon stays)"
}

function TurnOnUpdates([string]$addonsDir) {
  if (-not (Test-Path -LiteralPath $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
  # A fresh write, not a copy: the copy carries no "downloaded from the internet" mark, and no other stream. The Start
  # menu's setup runs from the copy itself, which is then already there.
  if ($env:UWSELF) {
    [IO.File]::WriteAllText($SCRIPT_COPY, [IO.File]::ReadAllText($env:UWSELF), (New-Object Text.UTF8Encoding($false)))
  }
  if (-not (Test-Path -LiteralPath $SCRIPT_COPY)) { throw "setup couldn't find its own file" }
  Schedule
  @{ addons = $addonsDir; auto = $true } | ConvertTo-Json | Set-Content -LiteralPath $CONFIG -Encoding UTF8
  Log "automatic updates on"
}

function TurnOffUpdates {
  if (-not $TestRun) { Unschedule }
  foreach ($f in @($SCRIPT_COPY, $CONFIG)) { DropFile $f }
  Log "automatic updates removed"
}

function Unschedule {
  try { Unregister-ScheduledTask -TaskName $TASK -Confirm:$false -ErrorAction Stop } catch { & schtasks.exe /Delete /F /TN $TASK 2>$null | Out-Null }
  try { SafeRemove $MENU } catch { }
}

# --- The window's fonts and pictures ----------------------------------------------------------------------------

function GetLook {
  # The folder with the window's fonts and pictures, fetched once and pinned by the signed version.json; "" without them,
  # and then the window draws with Windows' own fonts and flat panels.
  $zipFile = Join-Path $StateDir $LOOK_FILE
  $new = Join-Path $StateDir "look.new"
  $took = $false
  $turn = $false
  try {
    $took = OneAtATime 10
    $turn = $true
    $info = ReadSite
    $sha = ([string]$info.look_sha256).ToLowerInvariant()
    if ($sha -notmatch '^[0-9a-f]{64}$') { return "" }
    $look = Join-Path $StateDir ("look-" + $sha.Substring(0, 12))
    if (Test-Path -LiteralPath $look) { return $look }
    Fetch "$LOOK_FILE" $zipFile
    if ((Get-Item -LiteralPath $zipFile).Length -gt $MAX_LOOK) { return "" }
    if ((Get-FileHash -LiteralPath $zipFile -Algorithm SHA256).Hash.ToLowerInvariant() -ne $sha) { return "" }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    SafeRemove $new
    New-Item -ItemType Directory -Path $new -Force | Out-Null
    $zip = [IO.Compression.ZipFile]::OpenRead($zipFile)
    try {
      foreach ($e in $zip.Entries) {
        if ($e.FullName -notmatch '^[A-Za-z][A-Za-z-]*\.(ttf|jpg|png|txt)$' -or $e.Length -gt $MAX_LOOK) { return "" }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($e, (Join-Path $new $e.FullName), $true)
      }
    } finally { $zip.Dispose() }
    foreach ($old in @([IO.Directory]::GetDirectories($StateDir, "look-*"))) { SafeRemove $old }
    MoveFolder $new $look
    return $look
  } catch {
    Log "no look files: $($_.Exception.Message)"
    return ""
  } finally { if ($turn) { DropFile $zipFile }; if ($took) { LetGo } }
}

# --- The window (installer/window.ps1, put here by scripts/join_setup.py) ----------------------------------------

$UW_SET_PAGE = ''                                               # the guild's CurseForge set; empty until it exists
$UW_ADDON_PAGE = 'https://unbotheredwarlords.github.io/addon'
$UW_DISCORD = 'https://discord.gg/D5EZm3gAcZ'                   # the one permanent invite

# --- 1. Words and decisions -------------------------------------------------------------------------------------

function Get-UWCatalog {
  # The addons the guild's setup offers: AddOns folder, name, what it does, ticked for someone who doesn't have it.
  return @(
    @{ Folder = 'EllesmereUI'; Name = 'EllesmereUI'; Does = 'Bars, health frames, bags and chat'; Tick = $true },
    @{ Folder = 'OpenMap'; Name = 'OpenMap'; Does = 'World map'; Tick = $true },
    @{ Folder = 'DialogueUI'; Name = 'DialogueUI'; Does = 'Quest text you can read'; Tick = $true },
    @{ Folder = 'ForeverDungeonJournal'; Name = 'Dungeon Journal'; Does = 'Bosses and their loot'; Tick = $true },
    @{ Folder = 'Questie'; Name = 'Questie'; Does = 'Quests on your map'; Tick = $true },
    @{ Folder = 'Auctionator'; Name = 'Auctionator'; Does = 'Auction house'; Tick = $true },
    @{ Folder = 'RareScanner'; Name = 'RareScanner'; Does = 'Rare monsters nearby'; Tick = $true },
    @{ Folder = 'Attune'; Name = 'Attune'; Does = 'Raid attunements'; Tick = $true },
    @{ Folder = 'Spoken'; Name = 'Spoken'; Does = 'Quests read aloud, 2.8 GB'; Tick = $false }
  )
}

function Join-UWNames($names) {
  # "A", "A and B", "A, B and C".
  $n = @($names | Where-Object { $_ })
  if ($n.Count -eq 0) { return '' }
  if ($n.Count -eq 1) { return [string]$n[0] }
  return (($n[0..($n.Count - 2)] -join ', ') + ' and ' + $n[-1])
}

function Join-UWSome($names, [int]$most) {
  # The first few names, then "5 more".
  $n = @($names | Where-Object { $_ })
  if ($n.Count -le $most) { return (Join-UWNames $n) }
  return ((@($n[0..($most - 2)]) -join ', ') + ' and ' + ($n.Count - $most + 1) + ' more')
}

function Format-UWCount([int]$n, [string]$one, [string]$many) {
  if ($n -eq 1) { return "1 $one" }
  return "$n $many"
}

function Format-UWFirst([string]$text) {
  if (-not $text) { return '' }
  return $text.Substring(0, 1).ToUpperInvariant() + $text.Substring(1)
}

function Format-UWSentence($text) {
  # An engine error as one line that ends in a period.
  $line = @(([string]$text) -split "[\r\n]+" | Where-Object { $_.Trim() })
  if ($line.Count -eq 0) { return 'Setup stopped, and Windows gave no reason.' }
  $s = ([string]$line[0]).Trim()
  if ($s.Length -gt 240) { $s = $s.Substring(0, 237).TrimEnd() + '...' }
  if ($s -notmatch '[.!?]$') { $s += '.' }
  return (Format-UWFirst $s)
}

function Get-UWGameFolder([string]$addOns) {
  # ...\_forever_\Interface\AddOns -> ...\_forever_
  return ($addOns -replace '[\\/]+Interface[\\/]+AddOns[\\/]*$', '')
}

function Get-UWAddOnsFrom([string]$picked) {
  # The AddOns folder for whatever folder someone picked in or around the game. Text only: the engine looks at the disk.
  $p = $picked.Trim().Trim('"').TrimEnd('\', '/')
  if (-not $p) { return '' }
  $m = [regex]::Match($p, '^(.*?[\\/]_forever_)(?:[\\/].*)?$', 'IgnoreCase')
  if ($m.Success) { return ($m.Groups[1].Value + '\Interface\AddOns') }
  $m = [regex]::Match($p, '^(.*?[\\/]World of Warcraft)(?:[\\/].*)?$', 'IgnoreCase')
  if ($m.Success) { $p = $m.Groups[1].Value }
  return ($p + '\_forever_\Interface\AddOns')
}

function New-UWModel([string]$addOns, [string]$opened, [bool]$setPage) {
  # Everything the window knows. Get-UWView turns it into a screen; Step-UWModel is the only thing that changes it.
  return @{
    Screen = 'opening'; AddOns = $addOns; Opened = $opened; SetPage = $setPage
    Found = @(); Selected = ''; State = $null; First = $null
    Whole = $true; Picks = @{}; Layout = 'Keep'; Files = 'Keep'
    Result = $null; Updated = $false; SavedCopy = ''; PageOpened = $false
    Undo = $null; Undone = $null; From = 'start'; UndoFrom = 'start'
    Error = ''; FolderError = ''; ByHand = $false; Practice = $false; Retry = $null; Resume = $null
    Call = $null; After = ''; Ask = ''
  }
}

function Get-UWTwin($state, [string]$folder) {
  # The name of the member's other addon that does the same job, or ''.
  $has = ''
  if ($state -and $state.Addons) { $has = [string]$state.Addons.$folder }
  if ($has -like 'twin:*') { return $has.Substring(5).Trim().Replace('_', ' ') }
  return ''
}

function Test-UWHave($state, [string]$folder) {
  return [bool]($state -and $state.Addons -and ([string]$state.Addons.$folder) -eq 'have')
}

function Get-UWFirstPicks($state) {
  # What is ticked when the list first shows: what they picked last time if the engine knows, else the guild's list.
  # An addon that does the same job as one of theirs starts unticked.
  $picks = @{}
  $before = $null
  if ($state -and $state.Picks -and $state.Picks.Addons) { $before = $state.Picks.Addons }
  foreach ($a in Get-UWCatalog) {
    $f = $a.Folder
    $on = [bool]$a.Tick
    if (Test-UWHave $state $f) { $on = $true }
    if ($before -and $null -ne $before.$f) { $on = [bool]$before.$f }
    if (Get-UWTwin $state $f) { $on = $false }
    $picks[$f] = $on
  }
  return $picks
}

function Get-UWMine($state) {
  if (-not $state) { return @() }
  return @($state.Mine | Where-Object { $_ })
}

function Get-UWChoices($m) {
  # What setup found of theirs: a layout, another addon for the same job, files they edited. Side is Keep until they
  # say otherwise.
  $rows = @()
  if ($m.Whole) {
    if ([string]$m.State.Layout -eq 'own' -and $m.Picks['EllesmereUI']) {
      $rows += @{ Id = 'layout'; Title = 'Your EllesmereUI layout'; Side = $m.Layout
        Text = "You made your own. The guild's would sit beside it." }
    }
    foreach ($a in Get-UWCatalog) {
      $twin = Get-UWTwin $m.State $a.Folder
      if (-not $twin) { continue }
      $side = 'Keep'
      if ($m.Picks[$a.Folder]) { $side = 'Guild' }
      $rows += @{ Id = 'addon:' + $a.Folder; Title = $twin; Side = $side
        Text = "It does the same job as $($a.Name), so you only need one." }
    }
  }
  $mine = @(Get-UWMine $m.State)
  if ($mine.Count -gt 0) {
    $leaf = @($mine | ForEach-Object { ([string]$_ -split '[\\/]')[-1] })
    $them = 'them'
    if ($mine.Count -eq 1) { $them = 'it' }
    $rows += @{ Id = 'files'; Side = $m.Files
      Title = (Format-UWCount $mine.Count 'UW Guild file you edited' 'UW Guild files you edited')
      Text = "$(Join-UWSome $leaf 3). Updates pause while you keep $them." }
  }
  return $rows
}

function Get-UWWanted($m) {
  # The addons they ticked and don't have yet.
  if (-not $m.Whole) { return @() }
  return @(Get-UWCatalog | Where-Object { $m.Picks[$_.Folder] -and -not (Test-UWHave $m.State $_.Folder) })
}

function Get-UWPicksToSave($m) {
  # What Set-UWPicks gets: @{ Addons = @{ <folder> = $true|$false }; Layout = 'guild'|'own'; Quiet = $true|$false }
  # Quiet, for Only UW Guild: the game has nothing to offer, and the ticks of the last setup stay for the next one.
  if (-not $m.Whole) { return @{ Addons = (Get-UWFirstPicks $m.State); Layout = 'own'; Quiet = $true } }
  $addons = @{}
  foreach ($a in Get-UWCatalog) { $addons[$a.Folder] = [bool]$m.Picks[$a.Folder] }
  $layout = 'own'
  if ($addons['EllesmereUI'] -and ([string]$m.State.Layout -ne 'own' -or $m.Layout -eq 'Guild')) { $layout = 'guild' }
  return @{ Addons = $addons; Layout = $layout; Quiet = $false }
}

function Set-UWSides($m, [string]$side) {
  # Everything of theirs at once: 'Keep' or 'Guild'.
  foreach ($r in @(Get-UWChoices $m)) { Set-UWSide $m $r.Id $side }
}

function Set-UWSide($m, [string]$id, [string]$side) {
  if ($id -eq 'layout') { $m.Layout = $side }
  elseif ($id -eq 'files') { $m.Files = $side }
  elseif ($id -like 'addon:*') { $m.Picks[$id.Substring(6)] = ($side -eq 'Guild') }
}

function Get-UWOpenScreen($state) {
  # The first screen, by what is on this PC. A copy we never touch needs no closed game.
  $kind = [string]$state.Kind
  if ($kind -in @('app', 'dev', 'newer')) { return $kind }
  if ($state.Running) { return 'running' }
  return 'start'
}

function New-UWCall([string]$name, [hashtable]$with, [string]$text) {
  # One engine call. Changes: it writes to this PC, so a member who closes the window hears when it goes wrong.
  return @{ Name = $name; With = $with; Text = $text; Changes = ($name -in @('Install-UW', 'Undo-UW', 'Set-UWPicks')) }
}

function Set-UWCall($m, [string]$name, [string]$after) {
  # What to run next, and what its answer is for ($after, read by Receive-UWAnswer).
  $with = @{ AddOns = $m.AddOns }
  $text = ''
  switch ($name) {
    'Get-UWFound' { $with = @{}; $text = 'Looking for WoW Forever...' }
    'Get-UWState' { $text = 'Looking at your addons...' }
    'Start-UWPractice' { $with = @{}; $text = 'Making the practice folder...' }
    'Install-UW' { $with.Mine = $m.Files; $text = 'Installing UW Guild...' }
    'Set-UWPicks' { $with.Picks = (Get-UWPicksToSave $m); $text = 'Saving what you picked...' }
    'Get-UWUndo' { $text = 'Checking what can be undone...' }
    'Undo-UW' { $text = 'Undoing UW changes...' }
  }
  $m.Call = New-UWCall $name $with $text
  $m.After = $after
}

function Receive-UWAnswer($m, $answer) {
  # The engine answered: what that means for the window.
  $after = $m.After
  $m.After = ''
  switch ($after) {
    'found' {
      $m.Found = @($answer | Where-Object { $_ })
      if ($m.Found.Count -eq 0) { $m.Screen = 'nofolder'; return }
      $m.AddOns = Get-UWAddOnsFrom ([string]$m.Found[0])
      Set-UWCall $m 'Get-UWState' 'opened'
    }
    'practice' {
      $m.Practice = $true; $m.Opened = ''
      $m.AddOns = [string]$answer; $m.Found = @(Get-UWGameFolder $m.AddOns)
      Set-UWCall $m 'Get-UWState' 'opened'
    }
    'opened' {
      $m.State = $answer; $m.First = $answer
      $m.ByHand = $false; $m.FolderError = ''
      $m.Picks = Get-UWFirstPicks $answer
      $m.Layout = 'Keep'; $m.Files = 'Keep'
      $m.Screen = Get-UWOpenScreen $answer
      $m.Resume = 'opened'
    }
    'install' {
      # Looked again right before changing anything: the game may be open by now.
      $m.State = $answer
      $screen = Get-UWOpenScreen $answer
      if ($screen -in @('app', 'dev', 'newer')) { $m.Screen = $screen; return }
      if ($screen -eq 'running') { $m.Screen = 'running'; $m.Resume = 'install'; return }
      Set-UWCall $m 'Install-UW' 'installed'
    }
    'installed' {
      $m.Result = $answer
      if ([string]$answer.Result -eq 'updated') { $m.Updated = $true }
      if ($answer.SavedCopy) { $m.SavedCopy = [string]$answer.SavedCopy }
      # Whether the game reads what was picked depends on the copy that's there now, not the one from before.
      if ($null -ne $answer.Reads) { $m.State.Reads = [bool]$answer.Reads }
      if ([string]$m.State.Kind -eq 'halfway') { Set-UWCall $m 'Get-UWState' 'finished'; return }
      Complete-UWInstall $m
    }
    'finished' {
      # A setup that had stopped halfway: only now can we see whether they had changed files of their own.
      $m.State = $answer
      if ([string]$m.Result.Result -eq 'kept') { $m.First = $answer; $m.Screen = 'start'; return }
      Complete-UWInstall $m
    }
    'saved' { $m.Screen = 'ready' }
    'undo' { $m.Undo = $answer; $m.Screen = 'undo' }
    'undoing' {
      if ($answer.Running) { $m.Screen = 'running'; $m.Resume = 'undoing'; return }
      Set-UWCall $m 'Undo-UW' 'undone'
    }
    'undone' { $m.Undone = $answer; $m.Screen = 'undone' }
  }
}

function Complete-UWInstall($m) {
  # Only UW Guild has nothing to save, unless an earlier setup left picks the game could still offer.
  if ($m.Whole -or $m.State.Picks) { Set-UWCall $m 'Set-UWPicks' 'saved' } else { $m.Screen = 'ready' }
}

function Step-UWModel($m, [string]$action, $value) {
  # Everything that can happen: a click, a picked folder, an answer from the engine. Afterwards the window looks at
  #   $m.Call   an engine call to run, or nothing
  #   $m.Ask    'browse' (show the folder picker), 'page' or 'discord' (open it in the browser), 'close', or ''
  $done = $m.Call
  $m.Call = $null
  $m.Ask = ''
  switch ($action) {
    'open' { if ($m.AddOns) { Set-UWCall $m 'Get-UWState' 'opened' } else { Set-UWCall $m 'Get-UWFound' 'found' } }
    'answer' { Receive-UWAnswer $m $value }
    'failed' {
      $m.Error = Format-UWSentence $value
      if ($m.After -eq 'opened' -and $m.ByHand) { $m.FolderError = $m.Error; $m.Screen = 'nofolder'; return }
      $m.Retry = @{ Name = $done.Name; After = $m.After }
      # A failed install or undo starts again from the look at the game: it may be what was in the way.
      if ($done.Name -eq 'Install-UW') { $m.Retry = @{ Name = 'Get-UWState'; After = 'install' } }
      if ($done.Name -eq 'Undo-UW') { $m.Retry = @{ Name = 'Get-UWState'; After = 'undoing' } }
      if ($m.Screen -notin @('problem', 'running')) { $m.From = $m.Screen }
      $m.Screen = 'problem'
    }
    'retry' {
      if ($m.Screen -eq 'running') { Set-UWCall $m 'Get-UWState' $m.Resume; return }
      $m.Screen = $m.From
      Set-UWCall $m $m.Retry.Name $m.Retry.After
    }
    'pick' { $m.Screen = 'pick' }
    'whole' { $m.Whole = $true; $m.Picks = Get-UWFirstPicks $m.State; $m.Screen = 'start' }
    'only' {
      # Nothing but UW Guild. A tick on the list turns the rest on again.
      foreach ($a in Get-UWCatalog) { if (-not (Test-UWHave $m.State $a.Folder)) { $m.Picks[$a.Folder] = $false } }
      $m.Whole = $false; $m.Layout = 'Keep'; $m.Screen = 'start'
    }
    'tick' {
      $m.Picks[[string]$value.Folder] = [bool]$value.On
      $m.Whole = $true
    }
    'choose' { Set-UWSide $m ([string]$value.Id) ([string]$value.Side) }
    'guilds' { Set-UWSides $m 'Guild' }
    'mine' { Set-UWSides $m 'Keep' }
    'next' {
      if ($m.Screen -ne 'running') { $m.From = $m.Screen }
      Set-UWCall $m 'Get-UWState' 'install'
    }
    'back' { $m.Screen = 'start' }
    'page' { $m.PageOpened = $true; $m.Ask = 'page' }
    'discord' { $m.Ask = 'discord' }
    'change' {
      if ($m.Found.Count -gt 1) { $m.Selected = Get-UWGameFolder $m.AddOns; $m.Screen = 'folders' } else { $m.Ask = 'browse' }
    }
    'browse' { $m.Ask = 'browse' }
    'select' { $m.Selected = [string]$value }
    'use' { $m.AddOns = Get-UWAddOnsFrom $m.Selected; Set-UWCall $m 'Get-UWState' 'opened' }
    'folder' {
      $dir = Get-UWAddOnsFrom ([string]$value)
      if (-not $dir) { return }
      $m.AddOns = $dir; $m.ByHand = $true
      Set-UWCall $m 'Get-UWState' 'opened'
    }
    'practice' { Set-UWCall $m 'Start-UWPractice' 'practice' }
    'undo' { $m.UndoFrom = $m.Screen; Set-UWCall $m 'Get-UWUndo' 'undo' }
    'undonow' { $m.From = 'undo'; Set-UWCall $m 'Get-UWState' 'undoing' }
    'cancel' { if ($m.Screen -eq 'undo') { $m.Screen = $m.UndoFrom } else { $m.Screen = $m.From } }
    'close' { $m.Ask = 'close' }
  }
}

function Get-UWWhenClosing($m, $done) {
  # The member closed the window while the engine worked, and that call ($done) has now finished. 'go on': finish what
  # they already asked for. 'stay': something went wrong while changing their PC, so show it. 'close': leave.
  if ($m.Screen -eq 'problem' -and $done -and $done.Changes) { return 'stay' }
  if ($m.Call -and ($m.Call.Name -eq 'Set-UWPicks' -or $m.After -eq 'finished')) { return 'go on' }
  return 'close'
}

function New-UWButton([string]$text, [string]$action) { return @{ Text = $text; Action = $action } }

function New-UWView([string]$name, [string]$title, [string]$sub) {
  # One screen, as data. Every part the window can draw is here, empty when the screen doesn't use it.
  return @{
    Name = $name; Title = $title; Sub = $sub; Art = $false
    Options = @(); Found = $null; Picks = @(); Side = $null; Choices = @(); Cards = @(); Facts = @(); Lists = @()
    Note = ''; Step = ''; Primary = $null; Second = $null; Quiet = $null; Esc = 'close'
  }
}

function Get-UWStartView($m) {
  # The one screen most people see: what Install does, line by line, with every choice behind a link.
  $kind = [string]$m.State.Kind
  $filesStay = @(Get-UWMine $m.State).Count -gt 0 -and $m.Files -ne 'Guild'
  $newest = $m.State.Latest -and [string]$m.State.Latest -eq [string]$m.State.Version
  $v = New-UWView 'start' "Play with the guild's setup" "Our Guild Master's addons and look. Here's what Install does."
  $v.Primary = New-UWButton 'Install' 'next'
  if ($m.State.Addons -and @(Get-UWCatalog | Where-Object { [string]$m.State.Addons[$_.Folder] -ne 'missing' }).Count -gt 0) {
    $v.Sub = "Our Guild Master's addons and look. What you already have stays yours."
  }
  if ($kind -eq 'halfway') {
    $v.Title = "Let's finish your setup"
    $v.Sub = "It stopped before it was done, so UW Guild isn't all there yet."
    $v.Primary = New-UWButton 'Finish setup' 'next'
  } elseif ($kind -in @('ours', 'changed') -and ($m.Opened -eq 'again' -or $m.State.HasUndo)) {
    $v.Title = 'Change your setup'
    $v.Sub = 'UW Guild is on this PC. Update it, or change what you picked.'
    if ($newest) { $v.Sub = 'UW Guild is on this PC and up to date. You can change what you picked.' }
    $v.Primary = New-UWButton 'Update' 'next'
    if ($filesStay -or ($newest -and $m.Files -ne 'Guild')) { $v.Primary = New-UWButton 'Save' 'next' }
  }
  $v.Art = $true

  $text = "The guild's own addon. It updates itself while WoW is closed."
  if ($m.Practice) { $text = "The guild's own addon. In practice, it doesn't update itself." }
  if ($filesStay) { $text = 'Yours stays as it is, so updates pause.' }
  $v.Cards += @{ Title = 'UW Guild'; Text = $text; Button = $null }
  if ($m.Whole -and (Get-UWPicksToSave $m).Layout -eq 'guild') {
    $v.Cards += @{ Title = "The guild's look"; Text = 'You see it in the game before you keep it.'; Button = $null }
  }
  $names = @(Get-UWWanted $m | ForEach-Object { $_.Name })
  $card = @{ Title = (Format-UWCount $names.Count 'more addon' 'more addons'); Button = (New-UWButton 'Choose' 'pick')
    Text = "You get them next: $(Join-UWSome $names 3)." }
  if ($names.Count -eq 1) { $card.Text = "You get it next: $($names[0])." }
  if ($names.Count -eq 0) { $card.Title = 'No more addons'; $card.Text = 'You have all the ones you picked.' }
  if (-not $m.Whole) { $card.Title = 'Only UW Guild'; $card.Text = 'No other addons. Your screen stays as it is.' }
  $v.Cards += $card
  $rows = @(Get-UWChoices $m)
  $kept = @(Get-UWKept $m)
  if ($kept.Count -gt 0) {
    $v.Cards += @{ Title = 'Yours stays'; Text = "$(Format-UWFirst (Join-UWNames $kept))."
      Button = (New-UWButton "Use the guild's" 'guilds') }
  } elseif ($rows.Count -gt 0) {
    $text = 'Yours stays in the game beside it.'
    if (@($rows | Where-Object { $_.Id -eq 'files' }).Count -gt 0) { $text = 'We save a copy of your files first.' }
    $v.Cards += @{ Title = "The guild's instead of yours"; Text = $text; Button = (New-UWButton 'Keep mine' 'mine') }
  }

  $title = 'World of Warcraft Forever found'
  if ($m.Found.Count -gt 1) { $title = "$($m.Found.Count) World of Warcraft Forever folders found" }
  $v.Found = @{ Title = $title; Path = (Get-UWGameFolder $m.AddOns); Button = (New-UWButton 'Change' 'change') }
  if ($m.Practice) { $v.Found.Title = 'Practice folder'; $v.Found.Button = $null }      # never another folder from here
  # Said before anything is installed (docs/house-style.md, rule 9): how to stop what keeps running.
  $foot = @()
  if ($m.State.HasUndo) { $v.Second = New-UWButton 'Undo UW changes' 'undo' } else { $foot += 'To undo later, open setup again.' }
  if (-not $filesStay) { $foot += 'To stop updates, use the Start menu.' }
  $v.Step = $foot -join ' '
  return $v
}

function Get-UWPickView($m) {
  $v = New-UWView 'pick' 'Choose what goes in' "It's all picked for you. Untick anything you don't want."
  $v.Choices = @(Get-UWChoices $m | Where-Object { $_.Id -notlike 'addon:*' })      # those have a tick below
  if (@($v.Choices | Where-Object { $_.Id -eq 'files' }).Count -gt 0) {
    $v.Note = "If you pick the guild's, we save a copy of your files first."
  }
  foreach ($a in Get-UWCatalog) {
    $twin = Get-UWTwin $m.State $a.Folder
    $note = ''
    if (Test-UWHave $m.State $a.Folder) { $note = 'Already yours' } elseif ($twin) { $note = "You have $twin" }
    $v.Picks += @{ Folder = $a.Folder; Name = $a.Name; Does = $a.Does; Note = $note; On = [bool]$m.Picks[$a.Folder] }
  }
  $v.Side = @{ Title = "The guild's look"
    Text = "This is where things sit on your screen. You'll see it in the game before you keep it."
    Picture = "The guild's screen: health bars left and center, action bars at the bottom, map top right." }
  $v.Second = New-UWButton 'Only UW Guild' 'only'
  if (-not $m.Whole) { $v.Second = New-UWButton 'The whole setup' 'whole' }
  $v.Primary = New-UWButton 'Use these' 'back'
  $v.Esc = 'back'
  return $v
}

function Get-UWKept($m) {
  # What stays theirs.
  $kept = @()
  foreach ($r in @(Get-UWChoices $m)) {
    if ($r.Side -ne 'Keep') { continue }
    if ($r.Id -eq 'layout') { $kept += 'your layout' }
    elseif ($r.Id -eq 'files') { $kept += (Format-UWCount @(Get-UWMine $m.State).Count 'file you edited' 'files you edited') }
    else { $kept += $r.Title }
  }
  return $kept
}

function Get-UWReadyView($m) {
  $look = $m.Whole -and (Get-UWPicksToSave $m).Layout -eq 'guild'      # someone who keeps theirs isn't asked again
  $v = New-UWView 'ready' "You're ready" 'Log in to WoW Forever. Your setup is waiting there.'
  if (-not $look) { $v.Sub = 'Log in to WoW Forever. UW Guild is waiting there.' }
  if ($m.Updated -and [string]$m.First.Kind -in @('none', 'halfway')) { $v.Facts += @{ Label = 'Added'; Text = 'UW Guild' } }
  elseif ($m.Updated) { $v.Facts += @{ Label = 'Updated'; Text = 'UW Guild' } }
  elseif ([string]$m.Result.Result -eq 'current') { $v.Facts += @{ Label = 'Already the newest'; Text = 'UW Guild' } }
  $left = @(Get-UWWanted $m | ForEach-Object { $_.Name })
  if ($left.Count -gt 0) { $v.Facts += @{ Label = 'Still to get'; Text = (Join-UWNames $left) } }
  $kept = @(Get-UWKept $m)
  if ($kept.Count -gt 0) { $v.Facts += @{ Label = 'Kept as yours'; Text = (Format-UWFirst (Join-UWNames $kept)) } }
  if ($m.SavedCopy) { $v.Facts += @{ Label = 'A copy of your files'; Text = $m.SavedCopy; Path = $true } }
  if ($look -and $m.State.Reads) {
    $v.Facts += @{ Label = 'Next, in the game'
      Text = "See the guild's look on your own screen, then keep it or put yours back." }
  }
  if ($m.Result.Result -and $m.Result.Updates -eq $false) {
    $v.Facts += @{ Label = 'Updates'; Text = "Windows didn't accept the automatic check. Open setup again to update." }
  }
  $v.Step = 'To undo later, open setup again.'
  $v.Second = New-UWButton 'Undo UW changes' 'undo'
  $v.Primary = New-UWButton 'Done' 'close'
  $v.Quiet = New-UWButton 'Our Discord' 'discord'
  $v.Art = ($left.Count -eq 0)
  if ($left.Count -gt 0) {
    $open = New-UWButton 'Open the addon page' 'page'
    $v.Title = 'Now the other addons'
    $v.Sub = 'They come from their own authors. Our addon page has a link to each one.'
    if ($m.SetPage) {
      $open = New-UWButton 'Open CurseForge' 'page'
      $v.Title = 'One click for the rest'
      $v.Sub = 'They come from their own authors. CurseForge opens on our set: press Install there, and it keeps them updated.'
    }
    # Opened once, the page's button steps back: there's nothing more to do here.
    if ($m.PageOpened) { $v.Quiet = $open; $v.Quiet.Text = 'Open it again' } else { $v.Quiet = $v.Primary; $v.Primary = $open }
  }
  return $v
}

function Get-UWUndoView($m) {
  $does = @($m.Undo.Lines | Where-Object { $_ })
  $cannot = @($m.Undo.Cannot | Where-Object { $_ })
  if (-not $m.Undo.Can) {
    $v = New-UWView 'undo' "There's nothing to undo" "Setup hasn't changed anything here that it can put back."
    if ($cannot.Count -gt 0) { $v.Lists += @{ Title = "What it can't undo"; Lines = $cannot } }
    $v.Primary = New-UWButton 'Back' 'cancel'
    $v.Esc = 'cancel'
    return $v
  }
  $v = New-UWView 'undo' 'Undo UW changes' "Here's what happens. Nothing changes until you press the button."
  if ($does.Count -gt 0) { $v.Lists += @{ Title = 'What it does'; Lines = $does } }
  if ($cannot.Count -gt 0) { $v.Lists += @{ Title = "What it can't undo"; Lines = $cannot } }
  $v.Quiet = New-UWButton 'Cancel' 'cancel'
  $v.Primary = New-UWButton 'Undo UW changes' 'undonow'
  $v.Esc = 'cancel'
  return $v
}

function Get-UWUndoneView($m) {
  $v = New-UWView 'undone' 'UW changes are undone' 'You can run setup again any time.'
  $v.Art = $true
  $did = @($m.Undone.Lines | Where-Object { $_ })
  if ($did.Count -gt 0) { $v.Lists += @{ Title = 'What it did'; Lines = $did } }
  if ($m.Undone.SavedCopy) { $v.Facts += @{ Label = 'We kept a copy here'; Text = [string]$m.Undone.SavedCopy; Path = $true } }
  $v.Primary = New-UWButton 'Done' 'close'
  return $v
}

function Get-UWWhatToTry([string]$why) {
  # What someone can do about it: only a download has to do with the internet.
  $try = 'Press Try again.'
  if ($why -cmatch '\b(site|download)\b') { $try = 'Check that your internet works, then press Try again.' }
  if ($why -match 'file in it open|open in another program') { $try = 'Something else has your addon files open. Close WoW, CurseForge and any open AddOns folder window, then press Try again.' }
  return "$try Still stuck? Whisper an officer in the game."
}

function Get-UWStopView($m) {
  # The screens where setup can't go on, or has nothing to do.
  $v = $null
  switch ($m.Screen) {
    'opening' {
      $v = New-UWView 'opening' "Play with the guild's setup" "Our Guild Master's addons and look."
      $v.Primary = New-UWButton 'Install' ''
    }
    'nofolder' {
      $v = New-UWView 'nofolder' 'Where is WoW Forever?' "We couldn't find it on this PC. Pick your World of Warcraft folder."
      if ($m.FolderError) { $v.Sub = $m.FolderError + ' Pick another folder.' }
      $v.Note = "It's the folder with _forever_ inside. No game yet? Install it with the Battle.net app first."
      $v.Primary = New-UWButton 'Pick a folder' 'browse'
      $v.Quiet = New-UWButton 'Close' 'close'
    }
    'folders' {
      $v = New-UWView 'folders' 'Which game folder?' 'Setup uses the one you pick here.'
      $n = 0
      foreach ($f in $m.Found) {
        $n++
        $v.Options += @{ Id = [string]$f; Title = "Folder $n"; Text = [string]$f; On = ([string]$f -eq $m.Selected) }
      }
      $v.Second = New-UWButton 'Pick another' 'browse'
      $v.Quiet = New-UWButton 'Back' 'back'
      $v.Primary = New-UWButton 'Use this folder' 'use'
      $v.Esc = 'back'
    }
    'running' {
      $v = New-UWView 'running' 'Close WoW first' 'World of Warcraft Forever is open. Close the game, then press Try again.'
      $v.Note = 'If setup changes files while WoW runs, the game can load half an update.'
      $v.Primary = New-UWButton 'Try again' 'retry'
      if ($m.Resume -eq 'opened') { $v.Quiet = New-UWButton 'Close' 'close' }
      elseif ($m.Resume -eq 'undoing') { $v.Quiet = New-UWButton 'Cancel' 'cancel'; $v.Esc = 'cancel' }
      else { $v.Quiet = New-UWButton 'Back' 'cancel'; $v.Esc = 'cancel' }
    }
    'app' {
      $v = New-UWView 'app' 'Nothing to do here' 'CurseForge keeps UW Guild updated on this PC.'
      $v.Primary = New-UWButton 'Close' 'close'
    }
    'dev' {
      $v = New-UWView 'dev' 'This is a test copy' "UW Guild on this PC is a copy someone works on. Setup leaves it alone."
      $v.Note = "Practice uses a folder of its own. Your game isn't touched, and the folder is deleted when you close setup."
      $v.Primary = New-UWButton 'Use a practice folder' 'practice'
      $v.Quiet = New-UWButton 'Close' 'close'
    }
    'newer' {
      $v = New-UWView 'newer' 'Your UW Guild is newer' "It's newer than the one on the guild's site. Setup leaves it alone."
      $v.Primary = New-UWButton 'Close' 'close'
    }
    default {
      $v = New-UWView 'problem' "That didn't work" $m.Error
      $v.Note = Get-UWWhatToTry $m.Error
      $v.Primary = New-UWButton 'Try again' 'retry'
      $v.Quiet = New-UWButton 'Close' 'close'
    }
  }
  $v.Art = $true
  if ($m.Screen -in @('app', 'newer') -and $m.State.HasUndo) {      # never from a test copy: setup leaves it alone
    $v.Second = New-UWButton 'Undo UW changes' 'undo'
  }
  return $v
}

function Get-UWView($m) {
  # The model -> the screen to draw. In practice, every screen says so at the bottom.
  $v = Get-UWScreen $m
  if ($m.Practice) {
    if ($v.Name -eq 'ready') {
      if (@(Get-UWWanted $m).Count -eq 0) { $v.Sub = "That was practice, so your game hasn't changed." }
      $v.Facts = @($v.Facts | Where-Object { $_.Label -ne 'Next, in the game' })
    }
    $v.Step = "Practice: your game isn't touched"
  }
  return $v
}

function Get-UWScreen($m) {
  switch ($m.Screen) {
    'start' { return (Get-UWStartView $m) }
    'pick' { return (Get-UWPickView $m) }
    'ready' { return (Get-UWReadyView $m) }
    'undo' { return (Get-UWUndoView $m) }
    'undone' { return (Get-UWUndoneView $m) }
  }
  return (Get-UWStopView $m)
}

function Test-UWRedraw([string]$action) {
  # A tick or a choice only changes the footer: redrawing its row would take the keyboard focus away.
  return ($action -notin @('tick', 'choose', 'select'))
}

function Get-UWFit([double]$workWidth, [double]$workHeight, [double]$textScale) {
  # The window's size for this screen and Windows' text size. Text grows as asked; what no longer fits scrolls. Below
  # 900 across, the picture goes and side by side parts stack (Narrow). Text shrinks back only when fewer than 480 by
  # 340 would be left to read in.
  $s = [Math]::Max(1.0, [Math]::Min(2.25, $textScale))
  $s = [Math]::Max(1.0, [Math]::Min($s, [Math]::Min($workWidth / 480, $workHeight / 340)))
  $w = [Math]::Min(960 * $s, $workWidth)
  $h = [Math]::Min(640 * $s, $workHeight)
  return @{ Scale = $s; Width = $w; Height = $h; Narrow = [bool](($w / $s) -lt 900) }
}

function Get-UWJobValue([string]$name, $output) {
  # The engine's answer out of whatever its function wrote: every folder for Get-UWFound, else the last object.
  $all = @()
  foreach ($o in @($output)) {
    if ($null -eq $o) { continue }
    if ($o -is [Collections.IEnumerable] -and $o -isnot [string] -and $o -isnot [Collections.IDictionary]) { $all += @($o) }
    else { $all += $o }
  }
  if ($name -eq 'Get-UWFound') { return @($all | ForEach-Object { [string]$_ }) }
  if ($all.Count -eq 0) { return $null }
  return $all[-1]
}

# --- 2. The look ------------------------------------------------------------------------------------------------

function Get-UWXaml {
  # Colors and sizes from the approved pictures: #120d0b behind everything, #f08a48 the only accent.
  return @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Unbothered Warlords setup" WindowStyle="SingleBorderWindow" ResizeMode="CanMinimize"
        WindowStartupLocation="CenterScreen" Background="#120d0b" Foreground="#f6ede1" FontSize="17" FontStretch="SemiCondensed"
        UseLayoutRounding="True" SnapsToDevicePixels="True">
  <Window.Resources>
    <SolidColorBrush x:Key="Ground" Color="#120d0b"/>
    <SolidColorBrush x:Key="Card" Color="#1b1411"/>
    <SolidColorBrush x:Key="CardOn" Color="#2a1f1a"/>
    <SolidColorBrush x:Key="Text" Color="#f6ede1"/>
    <SolidColorBrush x:Key="Muted" Color="#cdbba6"/>
    <SolidColorBrush x:Key="Ring" Color="#7d6a5b"/>
    <SolidColorBrush x:Key="Ember" Color="#f08a48"/>
    <SolidColorBrush x:Key="Ink" Color="#1a0f08"/>

    <Style x:Key="Focus">
      <Setter Property="Control.Template">
        <Setter.Value>
          <ControlTemplate>
            <Rectangle Margin="-3" StrokeThickness="2" Stroke="#f6ede1" RadiusX="8" RadiusY="8"/>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Body" TargetType="TextBlock">
      <Setter Property="Foreground" Value="{StaticResource Muted}"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="LineHeight" Value="24"/>
      <Setter Property="LineStackingStrategy" Value="BlockLineHeight"/>
    </Style>
    <Style x:Key="Strong" TargetType="TextBlock" BasedOn="{StaticResource Body}">
      <Setter Property="Foreground" Value="{StaticResource Text}"/>
      <Setter Property="FontWeight" Value="Bold"/>
    </Style>
    <Style x:Key="CardTitle" TargetType="TextBlock" BasedOn="{StaticResource Strong}">
      <Setter Property="FontSize" Value="19"/>
      <Setter Property="LineHeight" Value="26"/>
    </Style>
    <Style x:Key="Large" TargetType="TextBlock" BasedOn="{StaticResource Body}">
      <Setter Property="FontSize" Value="18"/>
      <Setter Property="LineHeight" Value="25"/>
    </Style>
    <Style x:Key="Small" TargetType="TextBlock" BasedOn="{StaticResource Body}">
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="LineHeight" Value="21"/>
    </Style>
    <Style x:Key="Fact" TargetType="TextBlock" BasedOn="{StaticResource Body}">
      <Setter Property="Foreground" Value="{StaticResource Text}"/>
      <Setter Property="FontSize" Value="19"/>
      <Setter Property="LineHeight" Value="26"/>
    </Style>
    <Style x:Key="Path" TargetType="TextBox">
      <Setter Property="Foreground" Value="{StaticResource Text}"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="IsReadOnly" Value="True"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="SelectionBrush" Value="{StaticResource Ember}"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
    </Style>

    <Style x:Key="Second" TargetType="Button">
      <Setter Property="MinHeight" Value="44"/>
      <Setter Property="Padding" Value="26,0"/>
      <Setter Property="FontWeight" Value="Bold"/>
      <Setter Property="Foreground" Value="{StaticResource Text}"/>
      <Setter Property="Background" Value="{StaticResource CardOn}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Face" CornerRadius="6" Background="{TemplateBinding Background}" Padding="{TemplateBinding Padding}">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Face" Property="Opacity" Value="0.88"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="Face" Property="Opacity" Value="0.7"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Face" Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Go" TargetType="Button" BasedOn="{StaticResource Second}">
      <Setter Property="Foreground" Value="{StaticResource Ink}"/>
      <Setter Property="Background" Value="{StaticResource Ember}"/>
    </Style>
    <Style x:Key="Quiet" TargetType="Button" BasedOn="{StaticResource Second}">
      <Setter Property="Padding" Value="14,0"/>
      <Setter Property="FontWeight" Value="Normal"/>
      <Setter Property="Foreground" Value="{StaticResource Muted}"/>
      <Setter Property="Background" Value="Transparent"/>
    </Style>
    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Foreground" Value="#ffa268"/>
      <Setter Property="FontSize" Value="16"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border Background="Transparent" Padding="4,2">
              <TextBlock TextDecorations="Underline" Text="{Binding Content, RelativeSource={RelativeSource TemplatedParent}}"/>
            </Border>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Caption" TargetType="Button">
      <Setter Property="Width" Value="46"/>
      <Setter Property="Height" Value="44"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="Face" Background="Transparent">
              <Path Data="{Binding Tag, RelativeSource={RelativeSource TemplatedParent}}" Stroke="{StaticResource Muted}" StrokeThickness="1.2" Width="12" Height="12"
                    HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Face" Property="Background" Value="{StaticResource CardOn}"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Option" TargetType="RadioButton">
      <Setter Property="Margin" Value="0,0,0,10"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="Face" CornerRadius="8" Background="{StaticResource Card}" Padding="18,16">
              <DockPanel>
                <Ellipse x:Name="Dot" DockPanel.Dock="Left" Width="22" Height="22" Margin="0,0,16,0" VerticalAlignment="Center"
                         Stroke="{StaticResource Ring}" StrokeThickness="1.5"/>
                <ContentPresenter VerticalAlignment="Center"/>
              </DockPanel>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Face" Property="Background" Value="{StaticResource CardOn}"/>
                <Setter TargetName="Dot" Property="Stroke" Value="{StaticResource Ember}"/>
                <Setter TargetName="Dot" Property="StrokeThickness" Value="6"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Side" TargetType="RadioButton">
      <Setter Property="Foreground" Value="{StaticResource Muted}"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="Face" CornerRadius="4" Background="Transparent" BorderThickness="0,0,0,2" BorderBrush="Transparent"
                    MinHeight="36" Padding="16,0">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Face" Property="Background" Value="{StaticResource CardOn}"/>
                <Setter TargetName="Face" Property="BorderBrush" Value="{StaticResource Ember}"/>
                <Setter Property="Foreground" Value="{StaticResource Text}"/>
                <Setter Property="FontWeight" Value="Bold"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style x:Key="Tick" TargetType="CheckBox">
      <Setter Property="MinHeight" Value="42"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="FocusVisualStyle" Value="{StaticResource Focus}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <DockPanel Background="Transparent">
              <Border x:Name="Box" DockPanel.Dock="Left" Width="22" Height="22" Margin="0,0,12,0" CornerRadius="4"
                      VerticalAlignment="Center" BorderThickness="1.5" BorderBrush="{StaticResource Ring}">
                <Path x:Name="Mark" Data="M2.5,7.5 L5.6,10.5 L11.5,3.8" Stroke="{StaticResource Ink}" StrokeThickness="2.6"
                      Width="14" Height="14" HorizontalAlignment="Center" VerticalAlignment="Center" Visibility="Hidden"/>
              </Border>
              <ContentPresenter VerticalAlignment="Center"/>
            </DockPanel>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="Box" Property="Background" Value="{StaticResource Ember}"/>
                <Setter TargetName="Box" Property="BorderThickness" Value="0"/>
                <Setter TargetName="Mark" Property="Visibility" Value="Visible"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Thumb" TargetType="Thumb">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Thumb"><Border CornerRadius="4" Margin="2" Background="{StaticResource Ring}"/></ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="12"/>
      <Setter Property="MinWidth" Value="12"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Grid Background="Transparent">
              <Track x:Name="PART_Track" IsDirectionReversed="True">
                <Track.Thumb><Thumb Style="{StaticResource Thumb}"/></Track.Thumb>
              </Track>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>
  </Window.Resources>

  <Grid x:Name="Root">
    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
    <Grid.RowDefinitions><RowDefinition Height="44"/><RowDefinition Height="*"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>

    <Border x:Name="Art" Grid.Column="1" Grid.RowSpan="3" Width="350" Background="{StaticResource Card}" ClipToBounds="True">
      <Image x:Name="ArtPicture" Stretch="UniformToFill" HorizontalAlignment="Center" VerticalAlignment="Center"/>
    </Border>

    <StackPanel Orientation="Horizontal" Margin="16,0,0,0" VerticalAlignment="Center">
      <Image x:Name="Emblem" Width="24" Height="24" Margin="0,0,10,0"/>
      <TextBlock Text="Unbothered Warlords setup" FontSize="15" Foreground="{StaticResource Muted}" VerticalAlignment="Center"/>
    </StackPanel>

    <ScrollViewer x:Name="Scroll" Grid.Row="1" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled"
                  Focusable="True" IsTabStop="False" FocusVisualStyle="{StaticResource Focus}"
                  AutomationProperties.Name="This page, scrolls">
      <StackPanel x:Name="Page" Margin="40,20,40,16">
        <TextBlock x:Name="Heading" FontSize="30" LineHeight="36" LineStackingStrategy="BlockLineHeight" FontWeight="Bold"
                   TextWrapping="Wrap"/>
        <TextBlock x:Name="Sub" Style="{StaticResource Large}" Margin="0,8,0,0"/>
        <StackPanel x:Name="Options" Margin="0,30,0,0"/>
        <StackPanel x:Name="Cards" Margin="0,18,0,0"/>
        <DockPanel x:Name="Found" Margin="0,16,0,0">
          <TextBlock x:Name="FoundTitle" DockPanel.Dock="Top" Style="{StaticResource Strong}" FontSize="16"/>
          <Button x:Name="Change" DockPanel.Dock="Right" Style="{StaticResource Link}" VerticalAlignment="Top"
                  AutomationProperties.Name="Change the game folder"/>
          <TextBlock x:Name="FoundPath" Style="{StaticResource Body}" FontSize="16"/>
        </DockPanel>
        <StackPanel x:Name="Choices" Margin="0,22,0,0"/>
        <Grid x:Name="PickArea" Margin="0,20,0,0">
          <Grid.ColumnDefinitions>
            <ColumnDefinition x:Name="PickLeft" Width="520"/><ColumnDefinition Width="*"/>
          </Grid.ColumnDefinitions>
          <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
          <StackPanel x:Name="Picks" Grid.IsSharedSizeScope="True"/>
          <StackPanel x:Name="Side" Grid.Column="1" Margin="28,0,0,0">
            <TextBlock x:Name="SideTitle" Style="{StaticResource Strong}"/>
            <Border Background="{StaticResource Card}" CornerRadius="6" MinHeight="187" Margin="0,8,0,10">
              <Image x:Name="LayoutPicture" Stretch="Uniform"/>
            </Border>
            <TextBlock x:Name="SideText" Style="{StaticResource Body}"/>
          </StackPanel>
        </Grid>
        <StackPanel x:Name="Lists" Margin="0,26,0,0"/>
        <StackPanel x:Name="Facts" Margin="0,34,0,0"/>
        <TextBlock x:Name="Note" Style="{StaticResource Body}" Margin="0,18,0,0" MaxWidth="640" HorizontalAlignment="Left"/>
      </StackPanel>
    </ScrollViewer>

    <Grid x:Name="FootRow" Grid.Row="2" MinHeight="84">
      <ProgressBar x:Name="Progress" Height="2" VerticalAlignment="Top" IsIndeterminate="True" Visibility="Hidden"
                   Foreground="{StaticResource Ember}" Background="Transparent" BorderThickness="0"
                   AutomationProperties.Name="Setup is working"/>
      <DockPanel x:Name="Foot" Margin="40,20,40,20">
        <StackPanel DockPanel.Dock="Right" Orientation="Horizontal" VerticalAlignment="Center">
          <Button x:Name="Second" Style="{StaticResource Second}" Margin="12,0,0,0" AutomationProperties.Name="Undo UW changes"/>
          <Button x:Name="Quiet" Style="{StaticResource Quiet}" Margin="12,0,0,0" AutomationProperties.Name="Back"/>
          <Button x:Name="Primary" Style="{StaticResource Go}" Margin="12,0,0,0" IsDefault="True" AutomationProperties.Name="Next"/>
        </StackPanel>
        <TextBlock x:Name="Status" Style="{StaticResource Small}" VerticalAlignment="Center"/>
      </DockPanel>
    </Grid>

    <StackPanel x:Name="CaptionButtons" Grid.ColumnSpan="2" Orientation="Horizontal" HorizontalAlignment="Right"
                VerticalAlignment="Top">
      <Button x:Name="Minimize" Style="{StaticResource Caption}" WindowChrome.IsHitTestVisibleInChrome="True"
              AutomationProperties.Name="Minimize">
        <Button.Tag><Geometry>M1,6.5 L11,6.5</Geometry></Button.Tag>
      </Button>
      <Button x:Name="Close" Style="{StaticResource Caption}" WindowChrome.IsHitTestVisibleInChrome="True"
              AutomationProperties.Name="Close">
        <Button.Tag><Geometry>M1.5,1.5 L10.5,10.5 M10.5,1.5 L1.5,10.5</Geometry></Button.Tag>
      </Button>
    </StackPanel>
  </Grid>
</Window>
'@
}

# --- 3. The window ----------------------------------------------------------------------------------------------

function New-UWRunspace {
  # A background runspace that knows everything the engine knows: the functions and values of whoever called
  # Show-UWWindow (scope 0 is this function, 1 is Show-UWWindow, 2 and up are the engine).
  $iss = [Management.Automation.Runspaces.InitialSessionState]::CreateDefault()
  $known = @{}
  foreach ($c in $iss.Commands) { $known[$c.Name] = $true }
  foreach ($f in @(Get-Command -CommandType Function -ListImported)) {
    if ($f.ModuleName -or $known.ContainsKey($f.Name)) { continue }
    $iss.Commands.Add((New-Object Management.Automation.Runspaces.SessionStateFunctionEntry($f.Name, $f.Definition)))
  }
  $skip = @('?', '^', '$', '_', 'args', 'input', 'this', 'PSItem', 'foreach', 'switch', 'Matches', 'MyInvocation', 'Error',
    'PSBoundParameters', 'PSCommandPath', 'PSScriptRoot', 'PSCmdlet', 'LASTEXITCODE', 'StackTrace', 'NestedPromptLevel',
    'Host', 'ExecutionContext', 'ConsoleFileName', 'OutputEncoding', 'ErrorActionPreference', 'ProgressPreference')
  $rs = [Management.Automation.Runspaces.RunspaceFactory]::CreateRunspace($iss)
  $rs.Open()
  $done = @{}
  $scope = 2
  while ($true) {
    $vars = $null
    try { $vars = @(Get-Variable -Scope $scope -ErrorAction Stop) } catch { break }
    foreach ($v in $vars) {
      if ($done.ContainsKey($v.Name) -or $v.Name -in $skip) { continue }
      $done[$v.Name] = $true
      # A script block belongs to the runspace it was made in, so it can't come along.
      if ($v.Options -match 'ReadOnly|Constant|AllScope' -or $v.Value -is [scriptblock]) { continue }
      try { $rs.SessionStateProxy.SetVariable($v.Name, $v.Value) } catch { }
    }
    $scope++
  }
  $rs.SessionStateProxy.SetVariable('ErrorActionPreference', 'Stop')
  $rs.SessionStateProxy.SetVariable('ProgressPreference', 'SilentlyContinue')
  return $rs
}

function Start-UWJob($runspace, $call) {
  # One engine call in the background. It always answers @{ Ok; Value; Error }, so nothing is lost on the way back.
  $ps = [Management.Automation.PowerShell]::Create()
  $ps.Runspace = $runspace
  [void]$ps.AddScript({
      param($name, $with)
      try { @{ Ok = $true; Value = @(& $name @with); Error = '' } }
      catch { @{ Ok = $false; Value = $null; Error = [string]$_.Exception.Message } }
    }.ToString()).AddArgument($call.Name).AddArgument($call.With)
  return @{ Shell = $ps; Handle = $ps.BeginInvoke(); Call = $call }
}

function Receive-UWJob($job) {
  # Only once $job.Handle.IsCompleted.
  try {
    $out = @($job.Shell.EndInvoke($job.Handle))
    if ($out.Count -eq 0) { return @{ Ok = $false; Value = $null; Error = '' } }
    $r = $out[-1]
    $value = Get-UWJobValue $job.Call.Name $r.Value
    if ($r.Ok -and $null -eq $value -and $job.Call.Name -notin @('Get-UWFound', 'Set-UWPicks')) {
      return @{ Ok = $false; Value = $null; Error = '' }
    }
    return @{ Ok = [bool]$r.Ok; Value = $value; Error = [string]$r.Error }
  } catch {
    return @{ Ok = $false; Value = $null; Error = [string]$_.Exception.Message }
  } finally {
    $job.Shell.Dispose()
  }
}

function Open-UWPage {
  # The only thing this window ever starts: the browser, on our Discord, the guild's set or the guild's addon page.
  param([string]$what)
  if ($what -eq 'discord') { Start-Process $UW_DISCORD }
  elseif ($UW_SET_PAGE) { Start-Process $UW_SET_PAGE }
  else { Start-Process $UW_ADDON_PAGE }
}

function Select-UWFolder($ui) {
  # Windows' own folder picker, in front of the window. '' when they cancel.
  $dialog = New-Object Windows.Forms.FolderBrowserDialog
  $owner = New-Object Windows.Forms.NativeWindow
  try {
    $dialog.Description = 'Pick your World of Warcraft folder (the one with _forever_ inside).'
    $dialog.ShowNewFolderButton = $false
    $owner.AssignHandle((New-Object Windows.Interop.WindowInteropHelper($ui.Window)).Handle)
    if ([string]$dialog.ShowDialog($owner) -eq 'OK') { return [string]$dialog.SelectedPath }
    return ''
  } finally {
    $owner.ReleaseHandle()
    $dialog.Dispose()
  }
}

function Get-UWPicture([string]$name) {
  # A picture from the look folder, or nothing: the panel behind it stays flat.
  if (-not $UWLookDir) { return $null }
  try {
    $b = New-Object Windows.Media.Imaging.BitmapImage
    $b.BeginInit()
    $b.CacheOption = 'OnLoad'
    $b.UriSource = New-Object Uri(([string]$UWLookDir).TrimEnd('\', '/') + '\' + $name)
    $b.EndInit()
    $b.Freeze()
    return $b
  } catch { return $null }
}

function Get-UWFont([string]$family, [string]$fallback) {
  # WPF takes the first of the list it can read, so a missing file means the fallback. More than one name with ", ./#".
  if ($UWLookDir) {
    try {
      $base = New-Object Uri(([string]$UWLookDir).TrimEnd('\', '/') + '\')
      return (New-Object Windows.Media.FontFamily($base, "./#$family, $fallback"))
    } catch { }
  }
  return (New-Object Windows.Media.FontFamily($fallback))
}

function Get-UWTextScale {
  # Settings, Accessibility, Text size: 1 to 2.25. WPF doesn't follow it by itself. 1 on a Windows without it.
  try {
    $null = [Windows.UI.ViewManagement.UISettings,Windows.UI.ViewManagement,ContentType=WindowsRuntime]
    return [double](New-Object Windows.UI.ViewManagement.UISettings).TextScaleFactor
  } catch { return 1.0 }
}

function Get-UWWorkArea { return [Windows.SystemParameters]::WorkArea }

function Set-UWFit($ui) {
  # Size, scale and the custom title bar.
  $work = Get-UWWorkArea
  $fit = Get-UWFit $work.Width $work.Height (Get-UWTextScale)
  $ui.Narrow = $fit.Narrow
  $ui.Window.Width = $fit.Width
  $ui.Window.Height = $fit.Height
  $ui.Parts.Root.LayoutTransform = New-Object Windows.Media.ScaleTransform($fit.Scale, $fit.Scale)
  $chrome = New-Object Windows.Shell.WindowChrome
  $chrome.CaptionHeight = 44 * $fit.Scale
  $chrome.ResizeBorderThickness = New-Object Windows.Thickness(0)
  $chrome.CornerRadius = New-Object Windows.CornerRadius(0)
  $chrome.GlassFrameThickness = New-Object Windows.Thickness(0, 0, 0, 1)
  $chrome.UseAeroCaptionButtons = $false
  [Windows.Shell.WindowChrome]::SetWindowChrome($ui.Window, $chrome)
  if ($fit.Narrow) {
    $p = $ui.Parts
    $p.PickLeft.Width = New-Object Windows.GridLength(1, [Windows.GridUnitType]::Star)
    [Windows.Controls.Grid]::SetColumnSpan($p.Picks, 2)
    [Windows.Controls.Grid]::SetColumnSpan($p.Side, 2)
    [Windows.Controls.Grid]::SetColumn($p.Side, 0)
    [Windows.Controls.Grid]::SetRow($p.Side, 1)
    $p.Side.Margin = New-Object Windows.Thickness(0, 20, 0, 0)
    # Closer together, so that a small laptop with large text shows the game folder without scrolling (28 Dec 2026).
    $p.Foot.Margin = New-Object Windows.Thickness(20, 12, 20, 12)
    $p.FootRow.MinHeight = 68
    $p.Cards.Margin = New-Object Windows.Thickness(0, 12, 0, 0)
    $p.Found.Margin = New-Object Windows.Thickness(0, 10, 0, 0)
  }
}

function New-UWText($ui, [string]$text, [string]$style) {
  $t = New-Object Windows.Controls.TextBlock
  $t.Style = $ui.Window.FindResource($style)
  $t.Text = $text
  return $t
}

function New-UWPair($ui, [string]$title, [string]$text, [string]$style) {
  $s = New-Object Windows.Controls.StackPanel
  $s.VerticalAlignment = 'Center'
  [void]$s.Children.Add((New-UWText $ui $title $style))
  [void]$s.Children.Add((New-UWText $ui $text 'Body'))
  return $s
}

function Set-UWName($control, [string]$name) {
  # What a screen reader says for it.
  [Windows.Automation.AutomationProperties]::SetName($control, $name)
}

function Add-UWOption($ui, $option) {
  $r = New-Object Windows.Controls.RadioButton
  $r.Style = $ui.Window.FindResource('Option')
  $r.GroupName = 'option'
  $r.Content = New-UWPair $ui $option.Title $option.Text 'CardTitle'
  $r.Tag = $option.Id
  $r.IsChecked = [bool]$option.On
  Set-UWName $r "$($option.Title). $($option.Text)"
  $r.Add_Checked({ Invoke-UWAction $UWUi 'select' $this.Tag })
  [void]$ui.Parts.Options.Children.Add($r)
}

function Add-UWPick($ui, $pick) {
  $g = New-Object Windows.Controls.Grid
  foreach ($w in @('name', '*', 'Auto')) {
    $c = New-Object Windows.Controls.ColumnDefinition
    if ($w -eq '*') { $c.Width = New-Object Windows.GridLength(1, [Windows.GridUnitType]::Star) } else { $c.Width = [Windows.GridLength]::Auto }
    if ($w -eq 'name') { $c.MinWidth = 140; $c.SharedSizeGroup = 'PickName' }
    $g.ColumnDefinitions.Add($c)
  }
  $at = 0
  foreach ($t in @((New-UWText $ui $pick.Name 'Strong'), (New-UWText $ui $pick.Does 'Body'), (New-UWText $ui $pick.Note 'Small'))) {
    $t.VerticalAlignment = 'Center'
    if ($at -lt 2) { $t.Margin = New-Object Windows.Thickness(0, 0, 12, 0) }
    [Windows.Controls.Grid]::SetColumn($t, $at)
    [void]$g.Children.Add($t)
    $at++
  }
  $b = New-Object Windows.Controls.CheckBox
  $b.Style = $ui.Window.FindResource('Tick')
  $b.HorizontalContentAlignment = 'Stretch'
  $b.Content = $g
  $b.Tag = $pick.Folder
  $b.IsChecked = [bool]$pick.On
  $name = "$($pick.Name). $($pick.Does)."
  if ($pick.Note) { $name += " $($pick.Note)." }
  Set-UWName $b $name
  $b.Add_Click({ Invoke-UWAction $UWUi 'tick' @{ Folder = $this.Tag; On = [bool]$this.IsChecked } })
  [void]$ui.Parts.Picks.Children.Add($b)
}

function Add-UWChoice($ui, $row) {
  $sides = New-Object Windows.Controls.StackPanel
  $sides.Orientation = 'Horizontal'
  foreach ($side in @(@('Keep', 'Keep mine', 112), @('Guild', "Use the guild's", 142))) {
    $r = New-Object Windows.Controls.RadioButton
    $r.Style = $ui.Window.FindResource('Side')
    $r.GroupName = $row.Id
    $r.Content = $side[1]
    $r.MinWidth = $side[2]
    $r.Tag = @{ Id = $row.Id; Side = $side[0] }
    $r.IsChecked = ($row.Side -eq $side[0])
    Set-UWName $r "$($row.Title): $($side[1])"
    $r.Add_Checked({ Invoke-UWAction $UWUi 'choose' $this.Tag })
    [void]$sides.Children.Add($r)
  }
  $box = New-Object Windows.Controls.Border
  $box.Background = $ui.Window.FindResource('Ground')
  $box.CornerRadius = New-Object Windows.CornerRadius(6)
  $box.Padding = New-Object Windows.Thickness(3)
  $box.VerticalAlignment = 'Center'
  $box.HorizontalAlignment = 'Right'
  $box.Margin = New-Object Windows.Thickness(12, 0, 0, 0)
  $box.Child = $sides
  $dock = 'Right'
  if ($ui.Narrow) {
    $dock = 'Bottom'
    $box.HorizontalAlignment = 'Left'
    $box.Margin = New-Object Windows.Thickness(0, 10, 0, 0)
  }
  [Windows.Controls.DockPanel]::SetDock($box, $dock)
  $d = New-Object Windows.Controls.DockPanel
  [void]$d.Children.Add($box)
  [void]$d.Children.Add((New-UWPair $ui $row.Title $row.Text 'CardTitle'))
  [void]$ui.Parts.Choices.Children.Add((New-UWCard $ui $d 76 8))
}

function New-UWCard($ui, $child, [double]$height, [double]$gap) {
  $c = New-Object Windows.Controls.Border
  $c.CornerRadius = New-Object Windows.CornerRadius(8)
  $c.Padding = New-Object Windows.Thickness(18, 10, 18, 10)
  if ($ui.Narrow) {
    $c.Padding = New-Object Windows.Thickness(18, 5, 18, 5)
    $height = [Math]::Min($height, 54)
    $gap = [Math]::Min($gap, 6)
  }
  $c.Margin = New-Object Windows.Thickness(0, 0, 0, $gap)
  $c.MinHeight = $height
  $c.Background = $ui.Window.FindResource('Card')
  $c.Child = $child
  return $c
}

function Add-UWCard($ui, $card) {
  # One line of what Install does, with its choice behind a link on the right.
  $d = New-Object Windows.Controls.DockPanel
  if ($card.Button) {
    $b = New-Object Windows.Controls.Button
    $b.Style = $ui.Window.FindResource('Link')
    $b.VerticalAlignment = 'Center'
    $b.Margin = New-Object Windows.Thickness(12, 0, 0, 0)
    $b.Content = $card.Button.Text
    $b.Tag = $card.Button.Action
    Set-UWName $b "$($card.Button.Text): $($card.Title)"
    $b.Add_Click({ Invoke-UWAction $UWUi $this.Tag $null })
    [Windows.Controls.DockPanel]::SetDock($b, 'Right')
    [void]$d.Children.Add($b)
  }
  [void]$d.Children.Add((New-UWPair $ui $card.Title $card.Text 'CardTitle'))
  [void]$ui.Parts.Cards.Children.Add((New-UWCard $ui $d 70 8))
}

function Add-UWList($ui, $list) {
  $s = New-Object Windows.Controls.StackPanel
  [void]$s.Children.Add((New-UWText $ui $list.Title 'CardTitle'))
  foreach ($line in $list.Lines) {
    $t = New-UWText $ui $line 'Body'
    $t.Margin = New-Object Windows.Thickness(0, 6, 0, 0)
    [void]$s.Children.Add($t)
  }
  [void]$ui.Parts.Lists.Children.Add((New-UWCard $ui $s 0 10))
}

function Add-UWFact($ui, $fact) {
  $label = New-UWText $ui $fact.Label 'Body'
  $label.FontSize = 16
  [void]$ui.Parts.Facts.Children.Add($label)
  $t = $null
  if ($fact.Path) {
    # A path can be selected and copied.
    $t = New-Object Windows.Controls.TextBox
    $t.Style = $ui.Window.FindResource('Path')
    $t.Text = $fact.Text
    Set-UWName $t $fact.Label
  } else { $t = New-UWText $ui $fact.Text 'Fact' }
  $inset = 0
  if ($fact.Path) { $inset = -2 }                     # Windows draws a text box's words 2 to the right
  $t.Margin = New-Object Windows.Thickness($inset, 0, 0, 20)
  [void]$ui.Parts.Facts.Children.Add($t)
}

function Set-UWShown($element, [bool]$shown) {
  if ($shown) { $element.Visibility = 'Visible' } else { $element.Visibility = 'Collapsed' }
}

function Set-UWButton($button, $spec) {
  Set-UWShown $button ([bool]$spec)
  if (-not $spec) { return }
  $button.Content = $spec.Text
  $button.Tag = $spec.Action
  Set-UWName $button $spec.Text
}

function Show-UWFoot($ui, $view) {
  $p = $ui.Parts
  $p.Status.Text = $view.Step
  Set-UWButton $p.Primary $view.Primary
  Set-UWButton $p.Second $view.Second
  Set-UWButton $p.Quiet $view.Quiet
  $ui.Esc = $view.Esc
}

function Show-UWView($ui, $view) {
  # Draws one screen from its data.
  $p = $ui.Parts
  $art = [bool]($view.Art -and -not $ui.Narrow)
  Set-UWShown $p.Art $art
  $p.CaptionButtons.Background = $null
  if ($art) { $p.CaptionButtons.Background = $ui.CaptionShade }
  $side = 40; $top = 20
  if ($ui.Narrow) { $side = 20 }
  if ($art) { $side = 32; $top = 36 }
  $left = 40
  if ($ui.Narrow) { $left = 20 }
  $bottom = 16
  if ($ui.Narrow) { $top = 12; $bottom = 8 }
  $p.Page.Margin = New-Object Windows.Thickness($left, $top, $side, $bottom)
  if (-not $ui.Narrow) { $p.Foot.Margin = New-Object Windows.Thickness($left, 20, $side, 20) }   # the buttons end where the cards do

  $ui.Window.Title = "$($view.Title) - Unbothered Warlords setup"
  $p.Heading.Text = $view.Title
  $p.Sub.Text = $view.Sub
  foreach ($list in @($p.Options, $p.Picks, $p.Choices, $p.Cards, $p.Lists, $p.Facts)) { $list.Children.Clear() }
  foreach ($x in @($view.Options)) { Add-UWOption $ui $x }
  foreach ($x in @($view.Picks)) { Add-UWPick $ui $x }
  foreach ($x in @($view.Choices)) { Add-UWChoice $ui $x }
  foreach ($x in @($view.Cards)) { Add-UWCard $ui $x }
  foreach ($x in @($view.Lists)) { Add-UWList $ui $x }
  foreach ($x in @($view.Facts)) { Add-UWFact $ui $x }
  Set-UWShown $p.Options (@($view.Options).Count -gt 0)
  Set-UWShown $p.PickArea (@($view.Picks).Count -gt 0)
  Set-UWShown $p.Choices (@($view.Choices).Count -gt 0)
  Set-UWShown $p.Cards (@($view.Cards).Count -gt 0)
  Set-UWShown $p.Lists (@($view.Lists).Count -gt 0)
  Set-UWShown $p.Facts (@($view.Facts).Count -gt 0)
  Set-UWShown $p.Found ([bool]$view.Found)
  if ($view.Found) {
    $p.FoundTitle.Text = $view.Found.Title
    $p.FoundPath.Text = $view.Found.Path
    Set-UWShown $p.Change ([bool]$view.Found.Button)
    if ($view.Found.Button) { $p.Change.Content = $view.Found.Button.Text; $p.Change.Tag = $view.Found.Button.Action }
  }
  if ($view.Side) {
    $p.SideTitle.Text = $view.Side.Title
    $p.SideText.Text = $view.Side.Text
    Set-UWName $p.LayoutPicture $view.Side.Picture
  }
  Set-UWShown $p.Note ([bool]$view.Note)
  $p.Note.Text = $view.Note
  Show-UWFoot $ui $view
  $p.Scroll.ScrollToTop()
}

function Set-UWBusy($ui, [string]$text) {
  # Working: a quiet line and nothing to press. '' ends it.
  $p = $ui.Parts
  $on = [bool]$text
  $ui.Busy = $on
  foreach ($c in @($p.Scroll, $p.Primary, $p.Second, $p.Quiet)) { $c.IsEnabled = (-not $on) }
  $p.Progress.Visibility = 'Hidden'
  if ($on) {
    $p.Progress.Visibility = 'Visible'
    $p.Status.Text = $text
    # A screen reader says it (.NET Framework 4.7.1 and later).
    try {
      $peer = [Windows.Automation.Peers.UIElementAutomationPeer]::CreatePeerForElement($p.Status)
      if ($peer) { $peer.RaiseAutomationEvent('LiveRegionChanged') }
    } catch { }
  }
}

function Set-UWFocus($ui) {
  # The first thing to choose, else the main button. Enter presses the main button from either.
  $p = $ui.Parts
  foreach ($list in @($p.Options, $p.Picks)) {
    foreach ($c in @($list.Children)) {
      if ($c.IsChecked -or $list -eq $p.Picks) { [void]$c.Focus(); return }
    }
  }
  [void]$p.Primary.Focus()
}

function Start-UWCall($ui) {
  Set-UWBusy $ui $ui.Model.Call.Text
  try {
    if (-not $ui.Runspace) { throw 'Setup could not start its own helper.' }
    $ui.Job = Start-UWJob $ui.Runspace $ui.Model.Call
    $ui.Timer.Start()
  } catch {
    $ui.Job = $null
    Step-UWModel $ui.Model 'failed' $_.Exception.Message
    Show-UWNow $ui
  }
}

function Show-UWNow($ui) {
  # After any step: ask, run the next engine call, or draw.
  $m = $ui.Model
  if ($m.Call) { Start-UWCall $ui; return }
  Set-UWBusy $ui ''
  Show-UWView $ui (Get-UWView $m)
  Set-UWFocus $ui
}

function Invoke-UWAction($ui, [string]$action, $value) {
  # Every click and key ends up here.
  if ($ui.Busy -or -not $action) { return }
  try {
    Step-UWModel $ui.Model $action $value
    if ($ui.Model.Ask -eq 'close') { $ui.Window.Close(); return }
    if ($ui.Model.Ask -in @('page', 'discord')) { Open-UWPage $ui.Model.Ask }
    if ($ui.Model.Ask -eq 'browse') {
      $path = Select-UWFolder $ui
      if (-not $path) { return }
      Step-UWModel $ui.Model 'folder' $path
    }
    if (Test-UWRedraw $action) { Show-UWNow $ui } else { Show-UWFoot $ui (Get-UWView $ui.Model) }
  } catch {
    # Drawing or the browser went wrong, not the engine: say so at the bottom, and keep the window usable.
    $ui.Parts.Status.Text = Format-UWSentence $_.Exception.Message
  }
}

function Receive-UWTick($ui) {
  # The timer, a few times a second while the engine works.
  if (-not $ui.Job -or -not $ui.Job.Handle.IsCompleted) { return }
  $ui.Timer.Stop()
  $call = $ui.Job.Call
  $r = Receive-UWJob $ui.Job
  $ui.Job = $null
  if ($r.Ok) { Step-UWModel $ui.Model 'answer' $r.Value } else { Step-UWModel $ui.Model 'failed' $r.Error }
  if ($ui.CloseWanted) {
    $what = Get-UWWhenClosing $ui.Model $call
    if ($what -eq 'close') { $ui.Busy = $false; $ui.Window.Close(); return }
    if ($what -eq 'stay') { $ui.CloseWanted = $false }
  }
  try { Show-UWNow $ui } catch { $ui.Parts.Status.Text = Format-UWSentence $_.Exception.Message }
}

function New-UWWindow($ui) {
  # Reads the XAML, finds its parts, and hooks up every control that does something.
  $text = Get-UWXaml
  $ui.Window = [Windows.Markup.XamlReader]::Parse($text)
  $p = $ui.Parts
  foreach ($m in [regex]::Matches($text, 'x:Name="(\w+)"')) {
    $found = $ui.Window.FindName($m.Groups[1].Value)         # names inside a template aren't found, nor needed
    if ($found) { $p[$m.Groups[1].Value] = $found }
  }
  # WPF reads "Semi Condensed" in a name as a width of the family Barlow, and by the full name it drew no bold (seen on
  # Windows, 24 Dec 2026). So the family first, with that width (FontStretch, on the window above).
  $ui.Window.FontFamily = Get-UWFont 'Barlow, ./#Barlow Semi Condensed' 'Segoe UI'
  $p.Heading.FontFamily = Get-UWFont 'Cinzel' 'Georgia'
  $p.ArtPicture.Source = Get-UWPicture 'camp-side.jpg'
  $p.LayoutPicture.Source = Get-UWPicture 'layout.jpg'
  $emblem = Get-UWPicture 'mark.png'
  Set-UWShown $p.Emblem ([bool]$emblem)
  if ($emblem) { $p.Emblem.Source = $emblem; $ui.Window.Icon = $emblem }
  $ui.CaptionShade = (New-Object Windows.Media.BrushConverter).ConvertFromString('#B8120D0B')
  # .NET Framework 4.7.1 and later; older ones go without.
  try { [Windows.Automation.AutomationProperties]::SetLiveSetting($p.Status, 'Polite') } catch { }
  if (-not [Windows.SystemParameters]::ClientAreaAnimation) { $p.Progress.IsIndeterminate = $false }

  foreach ($b in @($p.Primary, $p.Second, $p.Quiet, $p.Change)) { $b.Add_Click({ Invoke-UWAction $UWUi $this.Tag $null }) }
  $p.Minimize.Add_Click({ $UWUi.Window.WindowState = 'Minimized' })
  $p.Close.Add_Click({ $UWUi.Window.Close() })
  # Something to scroll: Tab reaches the page, so the arrow keys and Page Down work.
  $p.Scroll.Add_ScrollChanged({ $UWUi.Parts.Scroll.IsTabStop = ($UWUi.Parts.Scroll.ScrollableHeight -gt 0) })
  $ui.Window.Add_PreviewKeyDown({
      param($from, $e)
      if ([string]$e.Key -eq 'Escape') { $e.Handled = $true; Invoke-UWAction $UWUi $UWUi.Esc $null }
      # A held Enter would press its way through every screen.
      elseif ([string]$e.Key -in @('Return', 'Enter') -and $e.IsRepeat) { $e.Handled = $true }
    })
  $ui.Window.Add_Closing({
      param($from, $e)
      if (-not $UWUi.Busy) { return }
      $e.Cancel = $true
      $UWUi.CloseWanted = $true
      $UWUi.Parts.Status.Text = 'Finishing this first. Then the window closes.'
    })
  $ui.Window.Add_ContentRendered({ if (-not $UWUi.Opened) { $UWUi.Opened = $true; [void]$UWUi.Window.Activate(); Invoke-UWAction $UWUi 'open' $null } })
  $ui.Timer = New-Object Windows.Threading.DispatcherTimer
  $ui.Timer.Interval = [TimeSpan]::FromMilliseconds(80)
  $ui.Timer.Add_Tick({ Receive-UWTick $UWUi })
}

function Show-UWWindow {
  # Shows the setup window and waits until it closes. Gives back the last screen's name ('ready', 'undone', 'start'...).
  # Throws when this PC can't draw a window (no WPF, or not a single-threaded PowerShell), so the caller can say it in text.
  param([string]$AddOns = '', [ValidateSet('', 'again')][string]$Opened = '')
  Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Xaml, System.Windows.Forms
  # The handlers above run while ShowDialog below does, so they find $UWUi here.
  $UWUi = @{ Model = (New-UWModel $AddOns $Opened ([bool]$UW_SET_PAGE)); Window = $null; Parts = @{}; Timer = $null
    Runspace = $null; Job = $null; Busy = $false; Opened = $false; CloseWanted = $false; Narrow = $false; Esc = 'close'
    CaptionShade = $null }
  $UWUi.Runspace = New-UWRunspace
  try {
    New-UWWindow $UWUi
    Set-UWFit $UWUi
    Show-UWView $UWUi (Get-UWView $UWUi.Model)
    $null = $UWUi.Window.ShowDialog()
  } finally {
    if ($UWUi.Timer) { $UWUi.Timer.Stop() }
    if ($UWUi.Runspace) { $UWUi.Runspace.Dispose() }
  }
  return $UWUi.Model.Screen
}

# --- End of the window -------------------------------------------------------------------------------------------

# --- Main -------------------------------------------------------------------------------------------------------

if ($WINDOW_ON -and -not ($Text -or $Quiet -or $Remove -or $UseGuild -or $PutBack -or $TestRun)) {
  # The setup window. Anything but 0 tells the few lines at the top to start again in text: 9 here, 1 when it stops sooner.
  $cfg = ReadConfig
  $opened = ""
  if ($cfg -and $cfg.auto) { $opened = "again" }
  $start = $AddOns
  if (-not $start -and $cfg -and $cfg.addons -and (Test-Path -LiteralPath (Split-Path -Parent ([string]$cfg.addons)))) {
    $start = [string]$cfg.addons
  }
  try {
    $UWLookDir = GetLook
    $script:HasWindow = $true
    $null = Show-UWWindow -AddOns $start -Opened $opened
    try { SafeRemove $PRACTICE } catch { Log "practice folder: $($_.Exception.Message)" }
    exit 0
  } catch {
    Log "no window: $($_.Exception.Message)"
    exit 9
  }
}

if (-not $Quiet) { Write-Host "UW Guild addon setup" -ForegroundColor Cyan; Write-Host "" }

if ($Remove) {
  try { MyTurn } catch { }                       # an update that's still busy after a minute doesn't keep them on
  $cfg = ReadConfig
  if ($cfg -and $cfg.addons) { try { MarkToc ([string]$cfg.addons) $false } catch { } }
  TurnOffUpdates
  foreach ($f in @("version.json", "version.json.sig", "$ADDON.zip")) { DropFile (Join-Path $StateDir $f) }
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

try { if ($Quiet) { $null = OneAtATime 0 } else { MyTurn } } catch {
  $why = $_.Exception.Message
  if ($Quiet -and $why -eq $BUSY) { Log "another update is running: checked later"; exit 0 }
  Fail ("Couldn't update UW_Guild: " + $why.TrimEnd('.') + ". Nothing changed.")
}

$fresh = -not (Test-Path -LiteralPath (Join-Path $dir $ADDON))
# Someone who deleted the addon's folder meant it: the hourly check leaves it deleted. Running this setup, or Update now,
# installs it again. A UW_Guild.uw-old folder means our own update stopped half way, so that one is finished.
$saved = ReadConfig
if ($Quiet -and $fresh -and $saved -and $saved.auto -and
    -not (Test-Path -LiteralPath (Join-Path (BesideAddOns $dir) "$ADDON.uw-old"))) {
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

$own = ""
if ($UseGuild) { $own = "Guild" }
$toc = Join-Path $dir "$ADDON\$ADDON.toc"
$asked = { try { TocVersion $toc } catch { "in use" } }
$had = & $asked
try { $result = Update $dir $own } catch {
  $why = "Couldn't update UW_Guild: " + $_.Exception.Message.TrimEnd('.') + "."
  if ((& $asked) -eq $had) { $why += " Nothing changed." }                # said only when it's so
  $cfg = ReadConfig
  if ($cfg -and $cfg.auto) { $why += " It will try again within the hour." }
  Fail $why
}
$now = TocVersion $toc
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
    TurnOnUpdates $dir
    $auto = $true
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
