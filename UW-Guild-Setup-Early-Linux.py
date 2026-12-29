#!/usr/bin/env python3
# UW Guild addon setup for Linux: WoW Forever run through Wine, Proton (Steam), Lutris or Bottles.
# Free, from the guild's own site, no account. Run it once from a terminal:   python3 -I ~/Downloads/UW-Guild-Setup-Linux.py
# (-I: Python then loads nothing from the Downloads folder but this file, so a stray .py there can't run first.)
#
# The same setup as the Windows one (site/UW-Guild-Setup.cmd), with the same rules. What it does, and nothing else:
#   - finds WoW Forever's AddOns folder inside your Wine prefix (Lutris, Steam's Proton, Bottles, plain Wine, or the
#     Battle.net app's own list in that prefix), or asks once;
#   - downloads version.json and UW_Guild.zip from https://unbotheredwarlords.github.io, checks version.json's
#     signature against the guild's key below, the zip's size and SHA-256 against version.json, and that every file in
#     it is a WoW addon file inside UW_Guild/, then swaps the new UW_Guild folder in (the old one comes back if
#     anything fails);
#   - before replacing UW_Guild, looks for files in it that you changed or added. Yours stay unless you say otherwise, and
#     then a copy of your folder is kept first (--put-back brings it back);
#   - writes down what was there before its first change, so --undo can put that back;
#   - turns on a systemd timer for your user (no sudo) that checks once an hour, and installs an update only while
#     WoW Forever is closed, so the game never loads half an update;
#   - lists the guild kit's main addons missing from AddOns, with our addon page's address. It never opens a web page.
# It never touches WTF (your settings and progress), never downgrades, never downloads or runs any program, and never
# updates itself: a new version of this setup is a new download. Its own files live in ~/.local/share/uw-guild (copy of
# this script, settings, log). Remove it with your app menu's "Stop UW Guild addon automatic updates", or run this file
# with --remove (the addon stays).
#
# Python 3.8 or newer, standard library only (Linux Mint 20 and later ship it). Options: --quiet (the timer: no output,
# no questions), --remove, --use-guild (the guild's UW_Guild instead of your changed one; yours is copied first),
# --put-back (your last copied folder back), --undo (undo UW changes; it says what it does first), --text (no window), --addons <folder> (skip the search), --no-schedule (install once, set up nothing),
# --test-run (tests only: needs --addons, --state-dir and --source, sets up nothing).
from __future__ import annotations

import argparse
import base64
import contextlib
import datetime
import hashlib
import http.client
import io
import json
import os
import re
import shlex
import shutil
import stat
import subprocess
import sys
import time
import urllib.parse
import urllib.request
import zipfile
from pathlib import Path

ADDON = "UW_Guild"
SOURCE = "https://unbotheredwarlords.github.io/early"
UNIT = "uw-guild-updater"
# Only file types WoW loads (bot/uwbot/addonzip.py SHIP): nothing else is ever written.
SHIP = (".toc", ".lua", ".xml", ".tga", ".blp", ".ttf", ".ogg", ".mp3", ".md", ".txt")
MAX_ZIP = 20 * 1024 * 1024
MAX_UNPACKED = 60 * 1024 * 1024
# Fingerprints of every UW_Guild file ever shipped (bot/uwbot/knownfiles.py), so your own edits can be told from ours.
KNOWN = "UW_Guild-files.txt"
MAX_KNOWN = 5 * 1024 * 1024
TEXT = (".toc", ".lua", ".xml", ".md", ".txt")
OURS_IN_TOC = re.compile(rb"^[ \t]*##[ \t]*(?:Version|X-UW-[A-Za-z]+)[ \t]*:")
JUNK = ("thumbs.db", "desktop.ini", ".ds_store")
PICKS_FILE = "SetupPicks.lua"                    # what was picked in the window, written for the game: not an edit
LOOK_FILE = "UW-Guild-Setup-look.zip"           # the window's fonts and pictures (installer/look)
MAX_LOOK = 2 * 1024 * 1024
WINDOW_ON = True                                # scripts/build_site.py turns it on in the early setup
# The site's signing key, the same one UW-Guild-Setup.cmd pins (public half; the private half lives only on the officer
# PC, where the site is published). version.json.sig = base64 RSA PKCS#1 v1.5 SHA-256 signature over version.json's
# exact bytes, and version.json pins the zip's SHA-256, so a push to the site repo without that key can't reach any
# install. Empty would mean hash checks only, and no timer.
PUBKEY = "<RSAKeyValue><Modulus>vKrTz422+MtsdZWaacw7a9rs22gmMvEOKfyaUnFdWLeoJJL2RaKEiOAvAIfu5l08HZADSBEd3m/tdIPqOYalv9NVo6ThuqOSVJgbHvK5PHCTmIbCIxt6q3miXHsL0OL8wAL8rEOwXUaux5tnyiehij7ZZXhycVh0AkBNGRVaUnc+C5eS15Ku7kbDrX9a9RTvWUeoUF4kxboAVQQ7hnRx+ArqZNMnFDnKbwJrTYwoa1se42hr+4mbZoONzoYauHPleqAI102ysNb/TllJwO7G0hlHCU6j0PoW5Vt1yHjK2u5h01xf+O/tJ7y4gbdSX7pyo1muRUwEKf1+i04TfocVMVYWCM2fiaRj5CZezNl88QxceyCyvXCDClavTWYHmjWx6Ces/V/B1ejfRBJL4xQaeKVCablvnT7JaQCtRnJDuRWmZbrHodSnXO7EVj/SRtOa2fNko6xCjuR7Fz6IRZAThGE91vLRmGp9ybwfUzBvTiuPpm8RhG1dlU+vTrOJSEPx</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>"
VERSION_RX = re.compile(r"^(\d{4})\.(\d{2})\.(\d{2})(?:\.(\d{4}))?-([0-9a-f]{7})$")
# A Forever client in the process list. Under Wine its command line is the Windows path (C:\...\_forever_\Wow.exe).
GAME_RX = re.compile(rb"[\\/]_forever_[\\/][^\\/\x00]*\.exe", re.IGNORECASE)

LOCK_FILE = "update.lock"
BUSY = "UW Guild is being updated right now. Try again in a minute"
held = None                                                   # the open lock file, while this program works (lock)

args: argparse.Namespace
STATE: Path
PRACTICE: Path                                                # see start_practice
LOG: Path
CONFIG: Path
SCRIPT_COPY: Path
HOME = Path.home()
UNIT_DIR = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "systemd" / "user"
MENU_DIR = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local" / "share") / "applications"
MENU = {"uw-guild-update.desktop": ("Update UW Guild addon now", "Check for a new UW_Guild and install it now", ""),
        "uw-guild-stop.desktop": ("Stop UW Guild addon automatic updates",
                                  "Stop updating UW_Guild automatically (the addon stays)", " --remove")}
# Where the window can be drawn, one entry opens it again; elsewhere undo gets an entry of its own.
MENU_WINDOW = {"uw-guild-setup.desktop": ("UW Guild setup", "Change what you picked, or undo UW changes", " --window")}
MENU_TEXT = {"uw-guild-undo.desktop": ("Undo UW changes", "Take UW Guild out, or put back the one you had", " --undo")}


class Problem(Exception):
    pass


def say(text: str = "") -> None:
    if not args.quiet:
        print(text, flush=True)


def log(text: str) -> None:
    try:
        STATE.mkdir(parents=True, exist_ok=True)
        old = LOG.read_text(encoding="utf-8").splitlines()[-199:] if LOG.exists() else []
        line = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d %H:%M:%S") + "Z " + text
        LOG.write_text("\n".join(old + [line]) + "\n", encoding="utf-8")
    except OSError:
        pass


# The kit's Everyone addons (ns.KIT; the Windows setup's $KIT), by AddOns folder: name and what it's for. Only listed.
KIT = {
    "EllesmereUI": ("EllesmereUI", "the whole interface"),
    "OpenMap": ("OpenMap", "world map"),
    "ForeverDungeonJournal": ("Forever Dungeon Journal", "dungeon and raid journal"),
    "DialogueUI": ("DialogueUI", "quest text"),
}


# The window's kit, by AddOns folder (the same nine as the Windows setup), and other addons that do the same job.
KIT_FOLDERS = ("EllesmereUI", "OpenMap", "DialogueUI", "ForeverDungeonJournal", "Questie", "Auctionator", "RareScanner",
               "Attune", "Spoken")
TWINS = {"OpenMap": ("Leatrix_Maps",), "EllesmereUI": ("ElvUI",), "Auctionator": ("Auctioneer", "TradeSkillMaster"),
         "RareScanner": ("SilverDragon",)}


def missing_kit(addons: Path) -> list[str]:
    out = []
    for name in KIT:
        if (addons / name).is_dir():
            continue
        if any((addons / twin).is_dir() for twin in TWINS.get(name, ())):     # does the same job, like ElvUI
            continue
        out.append(name)
    return out


def lock(wait: float = 60) -> bool:
    """The hourly check, the setup window and the app menu share one staging folder and one addon folder. Two at once left
    an addon without four of its files (Windows, 28 Dec 2026), so only the one holding this file may work. The system lets
    go of it when the program ends, however it ends. True when this call took it: only that one calls let_go."""
    global held
    if held:
        return False
    STATE.mkdir(parents=True, exist_ok=True)
    until = time.monotonic() + wait
    import fcntl                                               # here: build_site.py reads this file on Windows, which has none
    file = open(STATE / LOCK_FILE, "ab")                       # stays open: that is the lock
    while True:
        try:
            if not old_check_runs():
                fcntl.flock(file, fcntl.LOCK_EX | fcntl.LOCK_NB)
                held = file
                return True
        except BlockingIOError:
            pass
        if time.monotonic() >= until:
            file.close()
            raise Problem(BUSY)
        time.sleep(0.5)


def my_turn() -> None:
    # For someone at the screen: said before the wait, so a minute of nothing doesn't look stuck.
    try:
        lock(0)
    except Problem:
        say("An update is already running. Waiting for it to finish.")
        lock()


def let_go() -> None:
    global held
    if held:
        held.close()
    held = None


@contextlib.contextmanager
def one_at_a_time(wait: float = 60):
    took = lock(wait)
    try:
        yield
    finally:
        if took:
            let_go()


def old_check_runs() -> bool:
    # The hourly check runs the copy an earlier setup made. One from before the lock doesn't know it, so ask systemd if it's
    # running. Installing replaces that copy, and then this costs nothing.
    if args.test_run or args.no_schedule or (args.quiet and not args.window) or not SCRIPT_COPY.is_file():
        return False
    if LOCK_FILE in SCRIPT_COPY.read_text(encoding="utf-8", errors="replace") or not shutil.which("systemctl"):
        return False
    try:
        r = subprocess.run(["systemctl", "--user", "is-active", UNIT + ".service"], capture_output=True, text=True,
                           timeout=10, check=False)
    except (OSError, subprocess.SubprocessError):
        return False
    return r.stdout.strip() in ("active", "activating")


def done(code: int) -> None:
    let_go()                                                   # a terminal left open must not stop the updates
    # From the app menu the terminal closes on exit: give it time to be read. Typed in a terminal, it just ends.
    if args.from_menu and not args.quiet:
        print()
        if code == 0:
            print("This window closes in 20 seconds.", flush=True)
            time.sleep(20)
        else:
            try:
                input("Press Enter to close")
            except EOFError:
                pass
    sys.exit(code)


def fail(text: str) -> None:
    log("FAILED: " + text)
    say()
    say(text)
    done(1)


def version_key(v: str) -> int:
    # 2026.11.08.1553-61841f3 -> 202611081553 (older builds without the time read as 0000). Anything else: 0.
    m = VERSION_RX.match(str(v or ""))
    if not m:
        return 0
    return int(m.group(1) + m.group(2) + m.group(3) + (m.group(4) or "0000"))


def toc_version(toc: Path) -> str:
    try:
        for line in toc.read_text(encoding="utf-8", errors="replace").splitlines():
            m = re.match(r"^\s*##\s*Version\s*:\s*(\S+)", line)
            if m:
                return m.group(1)
    except OSError:
        pass
    return ""


def read_config() -> dict:
    try:
        cfg = json.loads(CONFIG.read_text(encoding="utf-8"))
        return cfg if isinstance(cfg, dict) else {}
    except (OSError, ValueError):
        return {}


# --- Finding WoW Forever ------------------------------------------------------------------------------------------
# Linux folders are case-sensitive and Wine's are not, so every step below matches names the way Wine does.

def child(folder: Path, name: str) -> Path | None:
    """folder/name, matched without regard to case (an existing exact match first)."""
    exact = folder / name
    if exact.exists():
        return exact
    try:
        for entry in os.scandir(folder):
            if entry.name.lower() == name.lower():
                return folder / entry.name
    except OSError:
        pass
    return None


def ci_path(folder: Path, rel: str) -> Path | None:
    p: Path | None = folder
    for part in [x for x in re.split(r"[\\/]", rel) if x]:
        p = child(p, part) if p else None
    return p


def forever_from(path: Path | str | None) -> Path | None:
    """A folder somewhere inside a World of Warcraft install -> its _forever_ folder, if there is one."""
    if not path:
        return None
    p = Path(str(path).strip().strip("'\"")).expanduser()
    for _ in range(4):
        if p.name.lower() == "_forever_" and p.is_dir():
            return p
        f = child(p, "_forever_")
        if f and f.is_dir():
            return f
        if p.parent == p:
            break
        p = p.parent
    return None


def prefix_drive(prefix: Path, letter: str) -> Path | None:
    """A Wine prefix's drive (C: -> prefix/drive_c; others through dosdevices)."""
    d = child(prefix / "dosdevices", letter.lower() + ":") if (prefix / "dosdevices").is_dir() else None
    if d:
        try:
            return d.resolve()
        except OSError:
            pass
    return prefix / "drive_c" if letter.lower() == "c" else None


def in_prefix(prefix: Path) -> list[Path]:
    found = []
    drive_c = prefix / "drive_c"
    if not drive_c.is_dir():
        return found
    for rel in ("Program Files (x86)/World of Warcraft", "Program Files/World of Warcraft", "World of Warcraft",
                "Games/World of Warcraft", "Battle.net/World of Warcraft", "Blizzard/World of Warcraft"):
        found.append(forever_from(ci_path(drive_c, rel)))
    # The Battle.net app's list of installed games (a binary file; the install folders are plain text in it).
    db = ci_path(drive_c, "ProgramData/Battle.net/Agent/product.db")
    if db and db.is_file():
        try:
            text = db.read_bytes().decode("utf-8", errors="replace")
            for m in re.finditer(r'([A-Za-z]):[\\/]([^\x00-\x1f"<>|?*]{0,200}?World of Warcraft)', text):
                drive = prefix_drive(prefix, m.group(1))
                if drive:
                    found.append(forever_from(ci_path(drive, m.group(2))))
        except OSError:
            pass
    return [f for f in found if f]


def subdirs(folder: Path) -> list[Path]:
    try:
        return sorted(p for p in folder.iterdir() if p.is_dir())
    except OSError:
        return []


def lutris_prefixes() -> list[Path]:
    out = []
    for d in (HOME / ".config/lutris/games", HOME / ".local/share/lutris/games",
              HOME / ".var/app/net.lutris.Lutris/config/lutris/games",
              HOME / ".var/app/net.lutris.Lutris/data/lutris/games"):
        try:
            ymls = sorted(d.glob("*.yml"))
        except OSError:
            continue
        for y in ymls:
            try:
                text = y.read_text(encoding="utf-8", errors="replace")
            except OSError:
                continue
            for m in re.finditer(r"^\s*(prefix|exe)\s*:\s*['\"]?(/[^'\"\n]+?)['\"]?\s*$", text, re.MULTILINE):
                p = Path(m.group(2))
                if m.group(1) == "exe":   # .../drive_c/... -> the prefix
                    parts = p.parts
                    low = [x.lower() for x in parts]
                    if "drive_c" not in low:
                        continue
                    p = Path(*parts[:low.index("drive_c")])
                out.append(p)
    return out


def steam_prefixes() -> list[Path]:
    roots = [HOME / ".steam/steam", HOME / ".steam/root", HOME / ".local/share/Steam",
             HOME / ".var/app/com.valvesoftware.Steam/.local/share/Steam", HOME / "snap/steam/common/.local/share/Steam"]
    libs = []
    for r in roots:
        libs.append(r)
        try:
            vdf = (r / "steamapps/libraryfolders.vdf").read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        libs += [Path(m.replace("\\\\", "\\")) for m in re.findall(r'"path"\s+"([^"]+)"', vdf)]
    out = []
    for lib in libs:
        out += [d / "pfx" for d in subdirs(lib / "steamapps/compatdata")]
    return out


def find_forever() -> list[Path]:
    prefixes = []
    if os.environ.get("WINEPREFIX"):
        prefixes.append(Path(os.environ["WINEPREFIX"]))
    prefixes.append(HOME / ".wine")
    prefixes += lutris_prefixes()
    prefixes += subdirs(HOME / "Games")                                   # Lutris' default: ~/Games/battlenet
    prefixes += steam_prefixes()                                          # Battle.net added to Steam, run with Proton
    prefixes += subdirs(HOME / ".local/share/bottles/bottles")
    prefixes += subdirs(HOME / ".var/app/com.usebottles.bottles/data/bottles/bottles")
    prefixes += subdirs(HOME / ".local/share/wineprefixes") + subdirs(HOME / "Faugus")
    seen, found = set(), []
    for pre in prefixes:
        for f in in_prefix(pre):
            try:
                key = f.resolve()
            except OSError:
                key = f
            if key not in seen:
                seen.add(key)
                found.append(f)
    return found


def ask_for_folder() -> Path | None:
    if args.quiet or not sys.stdin.isatty():
        return None
    say("I couldn't find WoW Forever. Drag your World of Warcraft folder (the one with _forever_ inside) into this")
    say("window, then press Enter. Or type its path.")
    try:
        typed = input("> ").strip()
    except EOFError:
        return None
    if typed.startswith("file://"):
        typed = urllib.parse.unquote(urllib.parse.urlparse(typed).path)
    try:
        words = shlex.split(typed)            # terminals quote a dropped path, or escape its spaces
        typed = words[0] if len(words) == 1 else typed
    except ValueError:
        pass
    return forever_from(typed)


def resolve_addons() -> Path | None:
    if args.addons:
        return Path(args.addons).expanduser()
    cfg = read_config()
    if cfg.get("addons") and Path(cfg["addons"]).parent.is_dir():
        return Path(cfg["addons"])
    found = find_forever()
    forever = found[0] if found else None
    if len(found) > 1:
        say("Found more than one WoW Forever; using " + str(forever) + ".")
        say("Another one? Run this again with --addons \"<its _forever_/Interface/AddOns folder>\".")
    if not forever:
        forever = ask_for_folder()
    if not forever:
        return None
    return addons_in(forever)


def addons_in(forever: Path) -> Path:
    interface = child(forever, "Interface") or forever / "Interface"
    return child(interface, "AddOns") or interface / "AddOns"


# --- Guards -------------------------------------------------------------------------------------------------------

def is_officer_pc(addons: Path) -> bool:
    # The officer PC gets UW_Guild from the bot's Update-Bot.cmd, a build ahead of the site: never touch it there.
    return (addons / ADDON / ".uw-local-tests.txt").exists()


def game_running() -> bool:
    proc = Path(args.proc_root)
    try:
        pids = [p for p in proc.iterdir() if p.name.isdigit()]
    except OSError:
        return False
    for p in pids:
        try:
            if GAME_RX.search((p / "cmdline").read_bytes()):
                return True
        except OSError:
            continue
    return False


# --- Files --------------------------------------------------------------------------------------------------------

def safe_remove(p: Path) -> None:
    # A link is removed itself, never followed (rmtree never descends into one).
    if p.is_symlink() or p.is_file():
        p.unlink()
    elif p.exists():
        shutil.rmtree(p)


def mark_toc(addons: Path, on: bool) -> None:
    # "## X-UW-Updater: <date>" in the installed TOC tells UW_Guild in game that this copy updates itself (Onboarding.lua
    # hasUpdater): its newer-version line then needs no link, and it never suggests the Windows setup.
    folder = addons / ADDON
    toc = folder / (ADDON + ".toc")
    if folder.is_symlink() or not toc.is_file():
        return
    # Only that line comes and goes: without it the file is byte for byte what it was.
    old = toc.read_bytes()
    new = re.sub(rb"(?m)^[ \t]*##[ \t]*X-UW-Updater[ \t]*:[^\n]*(\n|\Z)", b"", old)
    if on:
        mark = datetime.datetime.now(datetime.timezone.utc).strftime("## X-UW-Updater: %Y-%m-%d").encode("ascii")
        after = re.search(rb"(?m)^[ \t]*##[ \t]*Version[ \t]*:[^\n]*\n", new)
        at = after.end() if after else 0
        new = new[:at] + mark + (b"\r\n" if b"\r\n" in new else b"\n") + new[at:]
    if new != old:
        toc.write_bytes(new)


# --- Your own changes ---------------------------------------------------------------------------------------------
# Standing rule: a member's own change wins (Louis, 24 Dec 2026: the setup "needs to detect ... manual adjustments").

def fingerprint(rel: str, data: bytes) -> str:
    # The same rule as bot/uwbot/knownfiles.py: line endings, blank ends and the TOC lines we stamp are not edits.
    if rel.lower().endswith(TEXT):
        if data.startswith(b"\xef\xbb\xbf"):
            data = data[3:]
        lines = [ln.rstrip(b" \t\r") for ln in data.split(b"\n")]
        if rel.lower() == ADDON.lower() + ".toc":
            lines = [ln for ln in lines if not OURS_IN_TOC.match(ln)]
        data = b"\n".join(lines).rstrip(b"\n")
    return hashlib.sha256(data).hexdigest()[:16]


def files_in(folder: Path) -> list[str]:
    """Every file and link under folder, as paths with /. A link is listed, never followed."""
    out = []
    for root, dirs, names in os.walk(folder):
        for name in names + [d for d in dirs if os.path.islink(os.path.join(root, d))]:
            out.append(os.path.relpath(os.path.join(root, name), folder).replace(os.sep, "/"))
    return sorted(out)


def read_known(text: str) -> dict[str, set[str]]:
    known = {}
    for line in text.splitlines():
        path, _, prints = line.partition("\t")
        if prints:
            known.setdefault(path.lower(), set()).update(prints.split())
    return known


def not_an_edit(rel: str) -> bool:
    return rel.lower() == PICKS_FILE.lower() or rel.rsplit("/", 1)[-1].lower() in JUNK


def own_files(here: Path, known: dict[str, set[str]]) -> list[str]:
    """The files in an installed UW_Guild that no version of ours ever held: edited by the member, or added."""
    mine = []
    for rel in files_in(here):
        if not_an_edit(rel):
            continue
        path = rel
        while path.lower().startswith(ADDON.lower() + "/"):     # unzipped one folder too deep
            path = path[len(ADDON) + 1:]
        p = here / rel
        if p.is_symlink() or fingerprint(path, p.read_bytes()) not in known.get(path.lower(), ()):
            mine.append(rel)
    return mine


def same_folder(a: Path, b: Path) -> bool:
    files = files_in(a)
    return files == files_in(b) and not any(
        (a / f).is_symlink() or (b / f).is_symlink() or (a / f).read_bytes() != (b / f).read_bytes() for f in files)


def to_disk(folder: Path) -> None:
    """Everything in it is on the disk itself, not only in memory: a power cut right after can't leave empty files."""
    for top, _, files in os.walk(folder):
        for name in [*files, "."]:
            fd = os.open(os.path.join(top, name), os.O_RDONLY)
            try:
                os.fsync(fd)
            finally:
                os.close(fd)


def copy_folder(src: Path, dst: Path) -> None:
    """A plain copy, then checked file by file. A link inside is refused: what it points to isn't ours to copy or drop."""
    for rel in files_in(src):
        if (src / rel).is_symlink():
            raise Problem(rel + " in it is a link to somewhere else; replace it by hand")
    shutil.copytree(src, dst)
    to_disk(dst)
    if not same_folder(src, dst):
        raise Problem("the copy didn't match")


def save_copy(here: Path, version: str, end: str = "") -> Path:
    """A checked copy of the whole folder in the state folder, before another takes its place. It gets its name only once
    it's whole: one that stopped half way (.part) is never put back, and goes here."""
    if (STATE / "saved").is_dir():
        for half in (STATE / "saved").glob("*.part"):
            safe_remove(half)
    stamp = datetime.datetime.now(datetime.timezone.utc).strftime("%Y%m%d-%H%M%S")
    name = stamp + "-" + (re.sub(r"[^0-9A-Za-z.-]", "", version)[:24] or "unknown")
    saved, n = STATE / "saved" / (name + end), 1
    while saved.exists():
        n += 1
        saved = STATE / "saved" / (name + "-" + str(n) + end)
    part = saved.with_name(saved.name + ".part")
    try:
        copy_folder(here, part / ADDON)
        os.rename(part, saved)
        to_disk(saved.parent)
    except (Problem, OSError) as err:       # shutil.Error is an OSError
        safe_remove(part)
        raise Problem("couldn't copy your UW_Guild folder first: " + str(err)) from None
    return saved / ADDON


def saved_copies() -> list[Path]:
    # Oldest first. A "-replaced" one is what --put-back took out, so it is never what --put-back brings back.
    try:
        return sorted(p / ADDON for p in (STATE / "saved").iterdir()
                      if not p.name.endswith(("-replaced", ".part")) and (p / ADDON).is_dir())
    except OSError:
        return []


def drop_whole_copies(known: dict[str, set[str]]) -> None:
    """Copies made only because the site had no list to compare with. Now that there is one, those that hold nothing of
    yours go; a copy with even one file of yours stays."""
    for copy in saved_copies():
        if not copy.parent.name.endswith("-whole"):
            continue
        try:
            if not own_files(copy, known):
                safe_remove(copy.parent)
        except (Problem, OSError):      # one that can't be read stays
            pass


def swap_in(addons: Path, stage: Path) -> None:
    """The staged folder becomes AddOns/UW_Guild; the old one comes back if that fails."""
    here, backup = addons / ADDON, addons.parent / (ADDON + ".uw-old")
    addons.mkdir(parents=True, exist_ok=True)
    moved = False
    try:
        if here.exists():
            safe_remove(backup)
            os.rename(here, backup)
            moved = True
        os.rename(stage, here)
    except OSError as err:
        if moved and not here.exists():
            os.rename(backup, here)
        safe_remove(stage)
        raise Problem("couldn't swap the addon folder: " + str(err)) from None
    try:
        safe_remove(backup)
    except OSError:
        pass


def finish_cut_swap(addons: Path) -> None:
    # The PC went off between the swap's two renames: the only copy is the old one, so it goes back first. One left
    # beside a finished update goes, or a UW_Guild you delete later would come back from it.
    clear_stages(addons)
    here, backup = addons / ADDON, addons.parent / (ADDON + ".uw-old")
    if not backup.is_dir() or backup.is_symlink():
        return
    if os.path.lexists(here):
        try:
            safe_remove(backup)
        except (Problem, OSError):
            pass
        return
    addons.mkdir(parents=True, exist_ok=True)
    os.rename(backup, here)


def clear_stages(addons: Path) -> None:
    # Whatever a stopped run unpacked. "uw-next" is ours alone while we hold the lock. Setups from before the lock unpack in
    # "uw-new" and may be busy with it right now, so that one goes only after an hour (28 Dec 2026).
    older = addons.parent / (ADDON + ".uw-new")
    with contextlib.suppress(Problem, OSError):
        safe_remove(addons.parent / (ADDON + ".uw-next"))
    with contextlib.suppress(Problem, OSError):
        if older.lstat().st_mtime < time.time() - 3600:
            safe_remove(older)


def put_back(addons: Path) -> str:
    """The member's last copied folder back into AddOns. The copy stays, and so does a copy of the folder it replaces."""
    copies = saved_copies()
    if not copies:
        raise Problem("there's no copy of your own UW_Guild to put back")
    here, toc = addons / ADDON, ADDON + ".toc"
    if here.is_symlink():
        raise Problem("AddOns/" + ADDON + " is a link to another folder; replace it by hand")
    if here.exists():
        if same_folder(here, copies[-1]):
            return toc_version(here / toc)
        args.saved = str(save_copy(here, toc_version(here / toc), "-replaced"))
    stage = addons.parent / (ADDON + ".uw-next")
    safe_remove(stage)
    try:
        copy_folder(copies[-1], stage)
    except (Problem, OSError):
        safe_remove(stage)
        raise
    swap_in(addons, stage)
    return toc_version(here / toc)


def names(mine: list[str]) -> str:
    return ", ".join(mine[:3]) + ("" if len(mine) <= 3 else " and " + str(len(mine) - 3) + " more")


def keep_mine(mine: list[str], own: str) -> bool:
    """Whether the member's own files stay. Keeping them is the answer to everything but a clear no."""
    if own == "Guild":
        return False
    if own == "Keep" or args.quiet:
        return True
    files = str(len(mine)) + (" file" if len(mine) == 1 else " files")
    say("You changed " + files + " in UW_Guild: " + names(mine) + ".")
    say("Yours stay unless you pick the guild's. Updates wait while you keep them.")
    try:
        return input("Use the guild's instead? We copy yours first. [y/N] ").strip().lower() not in ("y", "yes")
    except EOFError:
        return True


# --- Download and check -------------------------------------------------------------------------------------------

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):   # a redirect could leave https or the site: never follow one
        raise Problem("the site answered with a redirect")


def fetch(name: str, most: int = MAX_ZIP) -> bytes:
    # From the site (https only), or from a folder (tests). No cache: a fresh deploy shows up at once.
    src = args.source
    if src.startswith("https://"):
        url = src.rstrip("/") + "/" + name + "?t=" + str(int(time.time() * 1000))
        req = urllib.request.Request(url, headers={"Cache-Control": "no-cache", "User-Agent": "UW-Guild-Setup-Linux"})
        try:
            with urllib.request.build_opener(NoRedirect).open(req, timeout=60) as r:
                return r.read(most + 1)
        except http.client.HTTPException as err:   # a cut-off download (IncompleteRead) isn't an OSError
            raise Problem("the download was cut off (" + type(err).__name__ + ")") from None
        except OSError as err:
            log(name + ": " + str(err))
            raise Problem("the guild's site didn't answer") from None
    if re.match(r"^[a-z]+://", src):
        raise Problem("only https:// sources are allowed, not " + src)
    try:
        return (Path(src) / name).read_bytes()
    except OSError:
        raise Problem("the guild's site didn't answer") from None


def rsa_key(xml: str) -> tuple[int, int]:
    def field(tag: str) -> int:
        m = re.search("<" + tag + ">([^<]+)</" + tag + ">", xml)
        if not m:
            raise Problem("the guild's key is unreadable")
        return int.from_bytes(base64.b64decode(m.group(1)), "big")
    return field("Modulus"), field("Exponent")


# DER prefix of a SHA-256 DigestInfo (RFC 8017, section 9.2, note 1).
SHA256_INFO = bytes.fromhex("3031300d060960864801650304020105000420")


def signature_ok(data: bytes, sig: bytes, xml: str) -> bool:
    """RSASSA-PKCS1-v1_5 verify with SHA-256 (RFC 8017, 8.2.2), as .NET's RSA VerifyData does on Windows."""
    n, e = rsa_key(xml)
    k = (n.bit_length() + 7) // 8
    if len(sig) != k:
        return False
    s = int.from_bytes(sig, "big")
    if s >= n:
        return False
    em = pow(s, e, n).to_bytes(k, "big")
    want = b"\x00\x01" + b"\xff" * (k - 3 - len(SHA256_INFO) - 32) + b"\x00" + SHA256_INFO + hashlib.sha256(data).digest()
    return k >= len(SHA256_INFO) + 32 + 11 and hashlib.sha256(em).digest() == hashlib.sha256(want).digest()


def check_entries(z: zipfile.ZipFile, want: str) -> None:
    # Every entry must be a WoW addon file inside UW_Guild/, with no way out of it (zip-slip) and no links.
    total, toc = 0, None
    for info in z.infolist():
        n = info.filename.replace("\\", "/")
        if not n.startswith(ADDON + "/"):
            raise Problem("unexpected entry " + n)
        if re.search(r"(^|/)\.\.(/|$)", n) or ":" in n or n.startswith("/") or "\x00" in n:
            raise Problem("unsafe entry " + n)
        if stat.S_ISLNK(info.external_attr >> 16):
            raise Problem("a link in the zip: " + n)
        if n.endswith("/"):
            continue
        if os.path.splitext(n)[1].lower() not in SHIP:
            raise Problem("not an addon file: " + n)
        total += info.file_size
        if n == ADDON + "/" + ADDON + ".toc":
            toc = info
    if total > MAX_UNPACKED:
        raise Problem("the zip unpacks to more than 60 MB")
    if toc is None:
        raise Problem("no " + ADDON + ".toc in the zip")
    m = re.search(r"(?m)^\s*##\s*Version\s*:\s*(\S+)", z.read(toc).decode("utf-8", errors="replace"))
    if not m or m.group(1) != want:
        raise Problem("the zip's version doesn't match version.json")


def unpack(z: zipfile.ZipFile, dest: Path) -> None:
    root = os.path.realpath(dest) + os.sep
    for info in z.infolist():
        rel = info.filename.replace("\\", "/")[len(ADDON) + 1:]
        if not rel:
            continue
        target = os.path.realpath(os.path.join(dest, rel))
        if not target.startswith(root):
            raise Problem("unsafe entry " + info.filename)
        if rel.endswith("/"):
            os.makedirs(target, exist_ok=True)
            continue
        os.makedirs(os.path.dirname(target), exist_ok=True)
        with z.open(info) as src, open(target, "wb") as out:
            shutil.copyfileobj(src, out)
    to_disk(dest)


def check_stage(z: zipfile.ZipFile, stage: Path) -> None:
    """Every file of the zip, whole, right before the folder goes in: something else may have taken one meanwhile."""
    for e in z.infolist():
        rel = e.filename.replace("\\", "/")[len(ADDON) + 1:]
        if rel and not rel.endswith("/"):
            file = stage / rel
            if not file.is_file() or file.stat().st_size != e.file_size:
                raise Problem(rel + " went missing while the update was unpacked")


def known_files(info: dict) -> dict[str, set[str]]:
    """The list of every file we ever shipped, pinned by the signed version.json; {} when this site has none. One that
    doesn't arrive whole stops the update: without it, a member's edits can't be told from ours."""
    sha = str(info.get("known_sha256", "")).lower()
    if not re.fullmatch(r"[0-9a-f]{64}", sha):
        return {}
    raw = fetch(KNOWN, MAX_KNOWN)
    if hashlib.sha256(raw).hexdigest() != sha:
        raise Problem("the guild's file list doesn't match version.json")
    return read_known(raw.decode("utf-8", errors="replace"))


def read_site() -> dict:
    """The site's version.json, once its signature and every field we use check out. Raises Problem when they don't."""
    raw = fetch("version.json")
    if args.pubkey:
        try:
            sig = base64.b64decode(fetch("version.json.sig").decode("ascii").strip(), validate=True)
        except (Problem, OSError, ValueError):
            raise Problem("the site's version.json has no signature") from None
        try:
            ok = signature_ok(raw, sig, args.pubkey)
        except (Problem, ValueError):
            ok = False
        if not ok:
            raise Problem("the site's version.json signature doesn't match the guild's key")
    try:
        info = json.loads(raw.decode("utf-8-sig"))
    except ValueError:
        raise Problem("version.json is unreadable") from None
    want = str(info.get("version", ""))
    if not VERSION_RX.match(want):
        raise Problem("version.json has no valid version")
    if info.get("zip") != ADDON + ".zip":
        raise Problem("version.json names an unexpected file")
    sha = str(info.get("zip_sha256", "")).lower()
    if not re.fullmatch(r"[0-9a-f]{64}", sha):
        raise Problem("version.json has no valid SHA-256")
    size = info.get("zip_bytes")
    if not isinstance(size, int) or size <= 0 or size > MAX_ZIP:
        raise Problem("version.json has an unexpected size")
    return info


def update(addons: Path, own: str = "") -> str:
    """install_files, and when a first install changed nothing, its note for undo goes too: there's nothing to undo."""
    try:
        return install_files(addons, own)
    except BaseException:
        before = read_before(addons)
        if before and not before["copy"] and not (addons / ADDON).exists() \
                and not state_file("installed", addons).exists():
            try:
                safe_remove(addons.parent / (ADDON + ".uw-next"))
                drop_file(state_file("before", addons))
            except (Problem, OSError):
                pass                                     # still there: undo stays, and clears it
        raise


def install_files(addons: Path, own: str = "") -> str:
    """'updated', 'current', 'newer' or 'kept' (the member's own changes stay). Raises Problem with a reason when it
    can't. own: "Keep" or "Guild" for a folder the member changed; "" asks them."""
    STATE.mkdir(parents=True, exist_ok=True)
    finish_cut_swap(addons)
    info = read_site()
    want, sha, size = str(info["version"]), str(info["zip_sha256"]).lower(), info["zip_bytes"]

    here = addons / ADDON
    if here.is_symlink():
        raise Problem("AddOns/" + ADDON + " is a link to another folder; replace it by hand")
    have = toc_version(here / (ADDON + ".toc"))
    if version_key(have) > version_key(want):
        return "newer"
    before = read_before(addons) or start_before(addons)
    if before["had"] == "folder" and not before["copy"] and not here.exists():
        before["had"] = "nothing"                      # they deleted it before we ever changed it: nothing to copy or bring back
        write_state(state_file("before", addons), before)
    # Someone who runs the setup because the addon looks broken gets lost files back, though the version is right.
    if have == want and own != "Guild" and ((args.quiet and not args.window) or not files_gone(addons)):
        return "current"

    copy_first, known, there = False, {}, here.exists()
    if here.exists():
        known = known_files(info)
        mine = own_files(here, known) if known else []
        if mine and keep_mine(mine, own):
            log("kept " + (have or "?") + ", waiting with " + want + ": " + names(mine))
            return "kept"
        # Ours from an older setup, with their edits in it: undo brings that one back, not just takes ours out.
        if mine and not state_file("installed", addons).exists():
            before["had"] = "folder"
        copy_first = bool(mine) or not known     # no list to compare with: copy everything, so nothing can be lost

    data = fetch(ADDON + ".zip")
    if len(data) != size:
        raise Problem(f"the download is {len(data)} bytes, version.json says {size}")
    if hashlib.sha256(data).hexdigest() != sha:
        raise Problem("the download's SHA-256 doesn't match version.json")

    interface = addons.parent
    stage = interface / (ADDON + ".uw-next")       # outside AddOns, same disk: the swap is two renames
    backup = interface / (ADDON + ".uw-old")
    for d in (stage, backup):
        safe_remove(d)
    with zipfile.ZipFile(io.BytesIO(data)) as z:
        check_entries(z, want)
        stage.mkdir(parents=True)
        unpack(z, stage)
    # Once more, right before the swap: something may have been saved in it while the zip came down.
    if here.exists() and not copy_first:
        late = own_files(here, known) if there else [ADDON]
        if late:
            safe_remove(stage)
            log("kept " + (have or "?") + ", changed during the update to " + want + ": " + names(late))
            return "kept"
    if there and game_running():                     # opened while the zip came down
        safe_remove(stage)
        raise Problem("WoW Forever was opened during the update")
    # Undo needs the folder from before our first change, so that one is copied even when nobody edited it.
    for_undo = before["had"] == "folder" and not before["copy"]
    if (copy_first or for_undo) and here.exists() and files_in(here):
        try:
            copy = str(save_copy(here, have, "" if known or for_undo else "-whole"))
        except Problem:
            safe_remove(stage)
            raise
        if copy_first:
            args.saved = copy
        if for_undo:
            before["copy"] = copy
            write_state(state_file("before", addons), before)
        log("copied the folder to " + copy)
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as z:
            check_stage(z, stage)
    except Problem:
        safe_remove(stage)
        raise
    swap_in(addons, stage)
    note_installed(addons)
    write_picks(addons)
    if known:
        drop_whole_copies(known)
    return "updated"


# --- Undo ---------------------------------------------------------------------------------------------------------
# "Part of the installer should keep an easy 'revert all changes' function" (Louis, 24 Dec 2026). The same as the Windows
# setup's: before setup first changes a game folder it writes down what was there. Undo puts that back, keeps a copy of
# anything changed since, and turns updates off.

def state_file(what: str, addons: Path) -> Path:
    # One file per game folder, so a second WoW Forever has its own undo.
    return STATE / (what + "-" + hashlib.sha256(str(addons).rstrip("/").encode("utf-8", "surrogateescape")).hexdigest()[:8]
                    + ".json")


def read_state(file: Path) -> dict | None:
    try:
        got = json.loads(file.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    return got if isinstance(got, dict) else None


def write_state(file: Path, value: dict) -> None:
    # Written beside, then moved over: a PC that goes off in the middle never leaves half a file.
    STATE.mkdir(parents=True, exist_ok=True)
    beside = file.with_name(file.name + ".new")
    with open(beside, "w", encoding="utf-8") as out:
        out.write(json.dumps(value, indent=2) + "\n")
        out.flush()
        os.fsync(out.fileno())
    os.replace(beside, file)


def ours_already(addons: Path) -> bool:
    """Whether an earlier setup of ours, from before undo existed, installed this copy."""
    try:
        text = (addons / ADDON / (ADDON + ".toc")).read_text(encoding="utf-8", errors="replace")
    except OSError:
        text = ""
    if re.search(r"^\s*##\s*X-UW-Updater\s*:", text, re.MULTILINE):
        return True
    cfg = read_config()
    return bool(cfg.get("auto")) and cfg.get("addons") == str(addons)


def read_before(addons: Path) -> dict | None:
    b = read_state(state_file("before", addons))
    if not b or b.get("had") not in ("nothing", "folder"):
        return None
    return {**b, "copy": str(b.get("copy") or ""), "kit": list(b.get("kit") or [])}


def start_before(addons: Path) -> dict:
    # had: "nothing" (no UW_Guild, or an unedited one our older setup put there) or "folder"; copy: where that folder is kept, once
    # something replaced it; kit: the kit addons that were there, so undo and "switch off" never count those as ours.
    folder = (addons / ADDON).exists() and not ours_already(addons)
    before = {"addons": str(addons), "at": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
              "had": "folder" if folder else "nothing", "copy": "",
              "kit": [f for f in KIT_FOLDERS if (addons / f).exists()]}
    write_state(state_file("before", addons), before)
    return before


def note_installed(addons: Path) -> None:
    """What we just installed, file by file, so undo can tell what was changed since without asking the site."""
    here = addons / ADDON
    write_state(state_file("installed", addons),
                {"files": {rel: fingerprint(rel, (here / rel).read_bytes()) for rel in files_in(here)}})


def files_gone(addons: Path) -> bool:
    """True when a file its own TOC loads isn't there, or one we installed has gone missing since. The TOC comes first: two
    updates at once could leave files out of our list too."""
    here = addons / ADDON
    toc = here / (ADDON + ".toc")
    lines = toc.read_text(encoding="utf-8", errors="replace").splitlines() if toc.is_file() else []
    loads = [x.strip().replace("\\", "/") for x in lines if re.fullmatch(r"\s*[^#\[]+\.(lua|xml)\s*", x, re.IGNORECASE)]
    listed = (read_state(state_file("installed", addons)) or {}).get("files")
    return any(ci_path(here, rel) is None for rel in loads) or \
        any(not (here / rel).exists() for rel in (listed if isinstance(listed, dict) else ()))


def changed_since(addons: Path) -> list[str] | None:
    """Files changed or added since our last install; None when that install left no list (an older setup of ours)."""
    listed = read_state(state_file("installed", addons))
    if not listed or not isinstance(listed.get("files"), dict):
        return None
    here = addons / ADDON
    return [rel for rel in files_in(here) if not not_an_edit(rel) and
            ((here / rel).is_symlink() or listed["files"].get(rel) != fingerprint(rel, (here / rel).read_bytes()))]


def has_picks(folder: Path | None) -> bool:
    # Builds from before the setup window have no such file, and the game would never read one.
    return bool(folder) and (folder / PICKS_FILE).is_file()


def undo_plan(addons: Path) -> dict:
    """What undo would do, and what it can't, in plain words. Changes nothing."""
    here, before = addons / ADDON, read_before(addons)
    if not before:
        if not ours_already(addons):
            return {"Can": False, "Lines": [], "Cannot": []}
        before = {"had": "nothing", "copy": "", "kit": []}
    lines, cannot, there = [], [], here.exists()
    stays = before["had"] == "folder" and not before["copy"]
    if stays:
        lines.append("Your UW Guild folder stays as it is. Setup never replaced it.")
    elif before["copy"]:
        lines.append("The UW Guild you had before setup comes back.")
    elif there:
        lines.append("UW Guild leaves WoW Forever.")
    if there and not stays:
        changed = changed_since(addons)
        if changed is None:
            lines.append("The UW Guild folder you have now is copied first.")
        elif changed:
            lines.append("What you changed since is copied first: " + names(changed) + ".")
    cfg = read_config()
    if cfg.get("auto") and cfg.get("addons") == str(addons):
        lines.append("UW Guild stops updating itself.")
    if there:
        # The UW_Guild folder that's in the game after undo, or none.
        back = (Path(before["copy"]) if before["copy"] else here) if before["had"] == "folder" else None
        if has_picks(back):
            lines.append("At your next login, UW Guild offers to put your game settings back.")
        else:
            cannot.append("Settings you changed with UW Guild in the game. First log in and press Undo UW changes there.")
    if any((addons / f).exists() and f not in before["kit"] for f in KIT_FOLDERS):
        cannot.append("The other addons stay. Remove them where you got them, like the CurseForge app.")
    return {"Can": True, "Lines": lines, "Cannot": cannot}


def undo(addons: Path) -> dict:
    with one_at_a_time():
        return undo_now(addons)


def undo_now(addons: Path) -> dict:
    """Each step leaves either the old folder or the new one in place, and undo can be run again if it stops halfway."""
    if game_running():
        raise Problem("WoW Forever is open. Close it first, then press Undo UW changes again")
    here, before = addons / ADDON, read_before(addons)
    if not before:
        if not ours_already(addons):
            raise Problem("There's nothing here that setup can undo")
        before = {"had": "nothing", "copy": "", "kit": []}
    finish_cut_swap(addons)
    if here.is_symlink():
        raise Problem("AddOns/" + ADDON + " is a link to another folder; replace it by hand")
    stage = addons.parent / (ADDON + ".uw-next")
    safe_remove(stage)                                   # what a setup or an undo that stopped halfway left
    lines, copy, there = [], "", here.exists()
    stays = before["had"] == "folder" and not before["copy"]
    old = Path(before["copy"]) if before["copy"] else None
    if old and not old.is_dir():
        raise Problem("The copy of your UW Guild is gone from " + str(old) + ", so nothing was changed")
    if there and not stays:
        changed = changed_since(addons)
        if (changed is None or changed) and not (old and same_folder(here, old)):
            copy = str(save_copy(here, toc_version(here / (ADDON + ".toc")), "-replaced"))
    if stays:
        lines.append("Your UW Guild folder is as you left it.")
    elif old:
        try:
            copy_folder(old, stage)
        except (Problem, OSError):
            safe_remove(stage)
            raise
        swap_in(addons, stage)
        lines.append("The UW Guild you had before setup is back.")
    elif there:
        os.rename(here, stage)                           # out of AddOns in one move: the game never sees half of it
        safe_remove(stage)
        lines.append("UW Guild is out of WoW Forever.")
    cfg = read_config()
    if cfg.get("auto") and cfg.get("addons") == str(addons):
        turn_off_updates()
        lines.append("UW Guild no longer updates itself.")
    mark_toc(addons, False)                              # a folder that's still there is theirs, and nothing updates it
    if has_picks(here):
        write_setup_picks(here, "undo = true")
        lines.append("At your next login, UW Guild offers to put your game settings back.")
    for what in ("picks", "installed", "before"):
        drop_file(state_file(what, addons))
    log("undone (" + str(addons) + ")")
    return {"Lines": lines, "SavedCopy": copy}


def drop_file(p: Path) -> None:
    try:
        p.unlink()
    except OSError:
        pass


# --- What was picked ----------------------------------------------------------------------------------------------
# Outside the game nobody can switch an addon off or try a layout, so the picks go to UW Guild, which asks at login.

def write_setup_picks(folder: Path, what: str, at: int = 0) -> None:
    (folder / PICKS_FILE).write_text(
        "-- Written by the guild's setup. UW Guild reads it once, at your next login.\nlocal _, ns = ...\n"
        "ns.SETUP_PICKS = { at = " + str(at or int(time.time())) + ", " + what + " }\n", encoding="utf-8")


def write_picks(addons: Path) -> None:
    # Again after every install: the new folder comes with an empty one. The game acts once on each "at".
    here, picks = addons / ADDON, read_state(state_file("picks", addons))
    if not picks or not has_picks(here):
        return
    off = ", ".join('"' + f + '"' for f in picks.get("off") or [] if f in KIT_FOLDERS)
    write_setup_picks(here, "layout = " + ("true" if picks.get("layout") == "guild" else "false")
                      + ", off = { " + off + " }", int(picks.get("at") or 0))


def save_picks(addons: Path, picks: dict) -> None:
    # off: only what the guild's set would add. An addon that was there before setup is never switched off for them.
    # Quiet (Only UW Guild): none at all, and the ticks are kept for the next time setup opens.
    had = (read_before(addons) or {"kit": []})["kit"]
    on = {f: bool(picks["Addons"].get(f)) for f in KIT_FOLDERS}
    write_state(state_file("picks", addons),
                {"at": int(time.time()), "layout": "guild" if picks.get("Layout") == "guild" else "own",
                 "off": [f for f in KIT_FOLDERS if not on[f] and f not in had and not picks.get("Quiet")], "addons": on})
    write_picks(addons)


# --- What the window asks -----------------------------------------------------------------------------------------
# installer/window.py calls only find_forever, game_state, start_practice, install, undo_plan, undo and save_picks. None of them prints,
# asks or exits; they raise one plain sentence. The keys are the Windows setup's (Get-UWState and the rest).

def start_practice() -> Path:
    # For someone whose UW Guild is a test copy: an empty game folder, with setup's own files beside it and no automatic
    # updates, so every screen and Undo can be tried without touching the game. show_window deletes it at the end.
    safe_remove(PRACTICE)
    addons = PRACTICE / "World of Warcraft" / "_forever_" / "Interface" / "AddOns"
    addons.mkdir(parents=True)
    keep_files_in(PRACTICE / "setup")
    args.no_schedule, args.proc_root = True, str(PRACTICE / "none")    # no updates, and an open game doesn't matter
    return addons


def game_state(addons: Path) -> dict:
    with one_at_a_time():                                # never while the hourly check is swapping the folder
        return game_state_now(addons)


def game_state_now(addons: Path) -> dict:
    game = addons.parent.parent
    if addons.name.lower() != "addons" or game.name.lower() != "_forever_" or not game.is_dir():
        raise Problem("There's no WoW Forever in that folder")
    here = addons / ADDON
    have, there = toc_version(here / (ADDON + ".toc")), here.exists()
    kit = {}
    for f in KIT_FOLDERS:
        twin = next((t for t in TWINS.get(f, ()) if (addons / t).exists()), "")
        kit[f] = "have" if (addons / f).exists() else "twin:" + twin if twin else "missing"
    picks = read_state(state_file("picks", addons))
    state = {"Kind": "none", "Version": have, "Latest": "", "Mine": [], "Running": game_running(),
             "Layout": "own" if kit["EllesmereUI"] == "have" else "none",
             "HasUndo": bool(read_before(addons)) or (there and ours_already(addons)), "Addons": kit,
             "Picks": {"Addons": picks.get("addons") or {}, "Layout": picks.get("layout", "")} if picks else None,
             "Reads": has_picks(here)}                   # this UW Guild reads what was picked here
    if here.is_symlink():
        return {**state, "Kind": "dev"}
    if (here / ".uw-local-tests.txt").exists():
        toc = (here / (ADDON + ".toc")).read_text(encoding="utf-8", errors="replace")
        app = re.search(r"^\s*##\s*X-UW-Source\s*:\s*curseforge", toc, re.MULTILINE | re.IGNORECASE)
        return {**state, "Kind": "app" if app else "dev"}
    if have.startswith(("dev", "@")):
        return {**state, "Kind": "dev"}
    info = read_site()
    state["Latest"] = str(info["version"])
    if not there:
        half = (addons.parent / (ADDON + ".uw-old")).exists()
        return {**state, "Kind": "halfway" if half else "none"}
    if version_key(have) > version_key(state["Latest"]):
        return {**state, "Kind": "newer"}
    known = known_files(info)
    state["Mine"] = own_files(here, known) if known else []
    return {**state, "Kind": "changed" if state["Mine"] else "ours"}


def install(addons: Path, own: str = "Keep") -> dict:
    with one_at_a_time():
        return install_now(addons, own)


def install_now(addons: Path, own: str) -> dict:
    if game_running():
        raise Problem("WoW Forever is open. Close it first, then try again")
    args.saved = ""
    result = update(addons, own)
    version = toc_version(addons / ADDON / (ADDON + ".toc"))
    if result != "kept":
        log(result + " " + version + " (" + str(addons) + ")")
    updates = True
    if not args.no_schedule:
        try:
            turn_on_updates(addons)
        except (Problem, OSError, subprocess.SubprocessError) as err:
            updates = False
            log("schedule failed: " + str(err))
        if updates and result in ("updated", "current"):
            try:
                mark_toc(addons, True)
            except OSError as err:
                log("couldn't mark the TOC: " + str(err))
    return {"Result": result, "Version": version, "SavedCopy": args.saved, "Updates": updates,
            "Reads": has_picks(addons / ADDON)}


def get_look() -> Path | None:
    """The folder with the window's fonts and pictures, fetched once and pinned by the signed version.json; None without
    them, and then the window draws with this PC's own fonts and flat panels."""
    new = STATE / "look.new"
    took = False
    try:
        took = lock(10)
        sha = str(read_site().get("look_sha256", "")).lower()
        if not re.fullmatch(r"[0-9a-f]{64}", sha):
            return None
        look = STATE / ("look-" + sha[:12])
        if look.is_dir():
            return look
        raw = fetch(LOOK_FILE, MAX_LOOK)
        if len(raw) > MAX_LOOK or hashlib.sha256(raw).hexdigest() != sha:
            return None
        safe_remove(new)
        new.mkdir(parents=True)
        with zipfile.ZipFile(io.BytesIO(raw)) as z:
            for e in z.infolist():
                if not re.fullmatch(r"[A-Za-z][A-Za-z-]*\.(ttf|jpg|png|txt)", e.filename) or e.file_size > MAX_LOOK:
                    return None
                (new / e.filename).write_bytes(z.read(e))
        for old in STATE.glob("look-*"):
            safe_remove(old)
        os.rename(new, look)
        return look
    except (Problem, OSError, ValueError, zipfile.BadZipFile) as err:
        log("no look files: " + str(err))
        return None
    finally:
        if took:
            let_go()


# --- Automatic updates --------------------------------------------------------------------------------------------

def quoted(p: Path) -> str:
    # One argument for systemd's ExecStart and a .desktop Exec line. The two escape differently, so a path that would
    # need escaping (rare: a quote, backslash, $, ` or % in a folder name) gets no timer rather than a wrong one.
    s = str(p)
    if re.search(r'["\\`$%\x00-\x1f]', s):
        raise Problem("the folder " + s + " has a character the timer can't take")
    return '"' + s + '"'


def python() -> Path:
    return Path("/usr/bin/python3") if Path("/usr/bin/python3").exists() else Path(sys.executable)


def systemctl(*a: str) -> None:
    r = subprocess.run(["systemctl", "--user"] + list(a), stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
                       timeout=60, check=False)
    if r.returncode != 0:
        raise Problem("systemctl --user " + " ".join(a) + ": " + r.stderr.decode(errors="replace").strip())


def schedule(window: bool = False) -> None:
    if not shutil.which("systemctl"):
        raise Problem("this Linux has no systemd")
    run = quoted(python()) + " -I " + quoted(SCRIPT_COPY)
    UNIT_DIR.mkdir(parents=True, exist_ok=True)
    (UNIT_DIR / (UNIT + ".service")).write_text(
        "[Unit]\nDescription=Keeps the UW_Guild WoW addon up to date from unbotheredwarlords.github.io. "
        "Installs only while WoW Forever is closed.\n\n"
        "[Service]\nType=oneshot\nExecStart=" + run + " --quiet\nNice=10\nIOSchedulingClass=idle\n"
        "TimeoutStartSec=10min\n", encoding="utf-8")
    # Hourly, at a random minute (spreads the guild's checks); Persistent runs a check missed while the PC was off.
    (UNIT_DIR / (UNIT + ".timer")).write_text(
        "[Unit]\nDescription=Check for a new UW_Guild once an hour\n\n"
        "[Timer]\nOnCalendar=hourly\nRandomizedDelaySec=50min\nPersistent=true\n\n"
        "[Install]\nWantedBy=timers.target\n", encoding="utf-8")
    systemctl("daemon-reload")
    systemctl("enable", "--now", UNIT + ".timer")
    MENU_DIR.mkdir(parents=True, exist_ok=True)
    for name in (*MENU_WINDOW, *MENU_TEXT):
        drop_file(MENU_DIR / name)
    for name, (title, what, extra) in {**MENU, **(MENU_WINDOW if window else MENU_TEXT)}.items():
        plain_run = extra == " --window"
        (MENU_DIR / name).write_text(
            "[Desktop Entry]\nType=Application\nName=" + title + "\nComment=" + what + "\nExec=" + run
            + ("" if plain_run else " --from-menu") + extra + "\nTerminal=" + ("false" if plain_run else "true")
            + "\nIcon=applications-games\nCategories=Game;\n", encoding="utf-8")


def turn_on_updates(addons: Path) -> None:
    me = Path(os.path.abspath(sys.argv[0])) if sys.argv and sys.argv[0] else SCRIPT_COPY
    STATE.mkdir(parents=True, exist_ok=True)
    if me != Path(os.path.abspath(str(SCRIPT_COPY))):    # the app menu's setup runs from the copy itself
        SCRIPT_COPY.write_bytes(me.read_bytes())
    schedule(args.window)
    CONFIG.write_text(json.dumps({"addons": str(addons), "auto": True}, indent=2) + "\n", encoding="utf-8")
    log("automatic updates on")


def turn_off_updates() -> None:
    if not args.test_run:
        unschedule()
    for f in (SCRIPT_COPY, CONFIG):
        drop_file(f)
    log("automatic updates removed")


def unschedule() -> None:
    if shutil.which("systemctl"):
        try:
            systemctl("disable", "--now", UNIT + ".timer")
        except (Problem, OSError, subprocess.SubprocessError):
            pass
    for f in (UNIT_DIR / (UNIT + ".timer"), UNIT_DIR / (UNIT + ".service"), 
              *(MENU_DIR / n for n in (*MENU, *MENU_WINDOW, *MENU_TEXT))):
        try:
            f.unlink()
        except OSError:
            pass
    if shutil.which("systemctl"):
        try:
            systemctl("daemon-reload")
        except (Problem, OSError, subprocess.SubprocessError):
            pass


# --- The window (installer/window.py, put here by scripts/join_setup.py) -----------------------------------------

SET_PAGE = ""                                                 # the guild's CurseForge set; empty until it exists
ADDON_PAGE = "https://unbotheredwarlords.github.io/addon"
DISCORD = "https://discord.gg/D5EZm3gAcZ"                       # the one permanent invite

# --- 1. Words and decisions ---------------------------------------------------------------------------------------

# AddOns folder, name, what it does, ticked for someone who doesn't have it.
CATALOG = (
    ("EllesmereUI", "EllesmereUI", "Bars, health frames, bags and chat", True),
    ("OpenMap", "OpenMap", "World map", True),
    ("DialogueUI", "DialogueUI", "Quest text you can read", True),
    ("ForeverDungeonJournal", "Dungeon Journal", "Bosses and their loot", True),
    ("Questie", "Questie", "Quests on your map", True),
    ("Auctionator", "Auctionator", "Auction house", True),
    ("RareScanner", "RareScanner", "Rare monsters nearby", True),
    ("Attune", "Attune", "Raid attunements", True),
    ("Spoken", "Spoken", "Quests read aloud, 2.8 GB", False),
)
WELCOME = ("Play with the guild's setup", "Our Guild Master's addons and look.")


def join_names(names: list) -> str:
    """"A", "A and B", "A, B and C"."""
    n = [str(x) for x in names if x]
    return " and ".join(n) if len(n) < 3 else ", ".join(n[:-1]) + " and " + n[-1]


def join_some(names: list, most: int) -> str:
    """The first few names, then "5 more"."""
    if len(names) <= most:
        return join_names(names)
    return ", ".join(names[:most - 1]) + " and " + str(len(names) - most + 1) + " more"


def count(n: int, one: str, many: str) -> str:
    return "1 " + one if n == 1 else str(n) + " " + many


def first_up(text: str) -> str:
    return text[:1].upper() + text[1:]


def sentence(text: str) -> str:
    """An engine error as one line that ends in a period."""
    lines = [ln.strip() for ln in str(text).splitlines() if ln.strip()]
    if not lines:
        return "Setup stopped, and gave no reason."
    s = lines[0]
    if len(s) > 240:
        s = s[:237].rstrip() + "..."
    return first_up(s if s[-1] in ".!?" else s + ".")


def game_folder(addons: str) -> str:
    return re.sub(r"/+Interface/+AddOns/*$", "", addons, flags=re.IGNORECASE)


def tidy(path: str) -> str:
    """A path the way people read it: ~ for the home folder."""
    home = str(HOME).rstrip("/")
    return "~" + path[len(home):] if home and path.startswith(home + "/") else path


def addons_from(picked: str) -> str:
    """The AddOns folder for whatever folder someone picked in or around the game."""
    m = re.match(r"(.*?/_forever_)(?:/|$)", picked, re.IGNORECASE)
    forever = Path(m.group(1)) if m else forever_from(picked)
    return str(addons_in(forever or Path(picked) / "_forever_"))


def new_model(addons: str = "", opened: str = "", set_page: bool = False) -> dict:
    """Everything the window knows. view() turns it into a screen; step() is the only thing that changes it."""
    return {
        "Screen": "opening", "AddOns": addons, "Opened": opened, "SetPage": set_page,
        "Found": [], "Selected": "", "State": {}, "First": {},
        "Whole": True, "Picks": {}, "Layout": "Keep", "Files": "Keep",
        "Result": {}, "Updated": False, "SavedCopy": "", "PageOpened": False,
        "Undo": {}, "Undone": {}, "From": "start", "UndoFrom": "start",
        "Error": "", "FolderError": "", "ByHand": False, "Practice": False, "Retry": None, "Resume": "",
        "Call": None, "After": "", "Ask": "",
    }


def twin(state: dict, folder: str) -> str:
    """The name of the member's other addon that does the same job, or ''."""
    has = str((state.get("Addons") or {}).get(folder) or "")
    return has[5:].strip().replace("_", " ") if has.startswith("twin:") else ""


def have(state: dict, folder: str) -> bool:
    return (state.get("Addons") or {}).get(folder) == "have"


def first_picks(state: dict) -> dict:
    """What is ticked when the list first shows: what they picked last time, else the guild's list. An addon that does
    the same job as one of theirs starts unticked."""
    before = (state.get("Picks") or {}).get("Addons") or {}
    picks = {}
    for folder, _, _, tick in CATALOG:
        on = tick or have(state, folder)
        if before.get(folder) is not None:
            on = bool(before[folder])
        picks[folder] = on and not twin(state, folder)
    return picks


def choices(m: dict) -> list:
    """What setup found of theirs: a layout, another addon for the same job, files they edited. Side is Keep until they
    say otherwise."""
    rows = []
    if m["Whole"]:
        if m["State"].get("Layout") == "own" and m["Picks"].get("EllesmereUI"):
            rows.append({"Id": "layout", "Title": "Your EllesmereUI layout", "Side": m["Layout"],
                         "Text": "You made your own. The guild's would sit beside it."})
        for folder, name, _, _ in CATALOG:
            other = twin(m["State"], folder)
            if other:
                rows.append({"Id": "addon:" + folder, "Title": other, "Side": "Guild" if m["Picks"].get(folder) else "Keep",
                             "Text": "It does the same job as " + name + ", so you only need one."})
    mine = m["State"].get("Mine") or []
    if mine:
        leaf = [re.split(r"[\\/]", f)[-1] for f in mine]
        rows.append({"Id": "files", "Side": m["Files"],
                     "Title": count(len(mine), "UW Guild file you edited", "UW Guild files you edited"),
                     "Text": join_some(leaf, 3) + ". Updates pause while you keep "
                             + ("it" if len(mine) == 1 else "them") + "."})
    return rows


def wanted(m: dict) -> list:
    """The addons they ticked and don't have yet, by name."""
    if not m["Whole"]:
        return []
    return [name for folder, name, _, _ in CATALOG if m["Picks"].get(folder) and not have(m["State"], folder)]


def picks_to_save(m: dict) -> dict:
    if not m["Whole"]:
        # Only UW Guild: the game has nothing to offer, and the ticks of the last setup stay for the next one.
        return {"Addons": first_picks(m["State"]), "Layout": "own", "Quiet": True}
    addons = {folder: bool(m["Picks"].get(folder)) for folder, _, _, _ in CATALOG}
    guild = addons["EllesmereUI"] and (m["State"].get("Layout") != "own" or m["Layout"] == "Guild")
    return {"Addons": addons, "Layout": "guild" if guild else "own", "Quiet": False}


def set_side(m: dict, id_: str, side: str) -> None:
    if id_ == "layout":
        m["Layout"] = side
    elif id_ == "files":
        m["Files"] = side
    elif id_.startswith("addon:"):
        m["Picks"][id_[6:]] = side == "Guild"


def open_screen(state: dict) -> str:
    """The first screen, by what is on this PC. A copy we never touch needs no closed game."""
    kind = state.get("Kind", "")
    if kind in ("app", "dev", "newer"):
        return kind
    return "running" if state.get("Running") else "start"


# Engine function: what the window says meanwhile. The last three write to this PC, so a member who closes the window
# hears when one goes wrong.
CALLS = {"find_forever": "Looking for WoW Forever...", "game_state": "Looking at your addons...",
         "start_practice": "Making the practice folder...", "undo_plan": "Checking what can be undone...", "install": "Installing UW Guild...",
         "save_picks": "Saving what you picked...", "undo": "Undoing UW changes..."}
CHANGES = ("install", "undo", "save_picks")


def call(m: dict, name: str, after: str) -> None:
    """What to run next, and what its answer is for (after, read by receive)."""
    extra = {"install": [m["Files"]], "save_picks": [picks_to_save(m)]}.get(name, []) if name in CHANGES else []
    m["Call"] = {"Name": name, "With": [] if name in ("find_forever", "start_practice") else [m["AddOns"], *extra], "Text": CALLS[name]}
    m["After"] = after


def receive(m: dict, answer) -> None:
    """The engine answered: what that means for the window."""
    after, m["After"] = m["After"], ""
    if after == "found":
        m["Found"] = [str(f) for f in answer]
        if not m["Found"]:
            m["Screen"] = "nofolder"
            return
        m["AddOns"] = addons_from(m["Found"][0])
        call(m, "game_state", "opened")
    elif after == "practice":
        m.update(Practice=True, Opened="", AddOns=str(answer), Found=[game_folder(str(answer))])
        call(m, "game_state", "opened")
    elif after == "opened":
        m.update(State=answer, First=answer, ByHand=False, FolderError="", Picks=first_picks(answer), Layout="Keep",
                 Files="Keep", Screen=open_screen(answer), Resume="opened")
    elif after == "install":
        # Looked again right before changing anything: the game may be open by now.
        m["State"] = answer
        screen = open_screen(answer)
        if screen in ("app", "dev", "newer"):
            m["Screen"] = screen
        elif screen == "running":
            m.update(Screen="running", Resume="install")
        else:
            call(m, "install", "installed")
    elif after == "installed":
        m["Result"] = answer
        m["Updated"] = m["Updated"] or answer["Result"] == "updated"
        m["SavedCopy"] = answer.get("SavedCopy") or m["SavedCopy"]
        # Whether the game reads what was picked depends on the copy that's there now, not the one from before.
        m["State"]["Reads"] = answer.get("Reads", m["State"].get("Reads"))
        if m["State"].get("Kind") == "halfway":
            call(m, "game_state", "finished")
        else:
            complete(m)
    elif after == "finished":
        # A setup that had stopped halfway: only now can we see whether they had changed files of their own.
        m["State"] = answer
        if m["Result"]["Result"] == "kept":
            m.update(First=answer, Screen="start")
        else:
            complete(m)
    elif after == "saved":
        m["Screen"] = "ready"
    elif after == "undo":
        m.update(Undo=answer, Screen="undo")
    elif after == "undoing":
        if answer.get("Running"):
            m.update(Screen="running", Resume="undoing")
        else:
            call(m, "undo", "undone")
    elif after == "undone":
        m.update(Undone=answer, Screen="undone")


def complete(m: dict) -> None:
    # Only UW Guild has nothing to save, unless an earlier setup left picks the game could still offer.
    if m["Whole"] or m["State"].get("Picks"):
        call(m, "save_picks", "saved")
    else:
        m["Screen"] = "ready"


def step(m: dict, action: str, value=None) -> None:
    """Everything that can happen: a click, a picked folder, an answer from the engine. Afterwards the window looks at
    m["Call"], an engine call to run, and m["Ask"]: 'browse', 'page', 'discord', 'close' or ''."""
    was, m["Call"], m["Ask"] = m["Call"], None, ""
    if action == "open":
        call(m, *(("game_state", "opened") if m["AddOns"] else ("find_forever", "found")))
    elif action == "answer":
        receive(m, value)
    elif action == "failed":
        m["Error"] = sentence(value)
        if m["After"] == "opened" and m["ByHand"]:
            m.update(FolderError=m["Error"], Screen="nofolder")
            return
        # A failed install or undo starts again from the look at the game: it may be what was in the way.
        m["Retry"] = {"install": ("game_state", "install"), "undo": ("game_state", "undoing")}.get(
            was["Name"], (was["Name"], m["After"]))
        if m["Screen"] not in ("problem", "running"):
            m["From"] = m["Screen"]
        m["Screen"] = "problem"
    elif action == "retry":
        if m["Screen"] == "running":
            call(m, "game_state", m["Resume"])
        else:
            m["Screen"] = m["From"]
            call(m, *m["Retry"])
    elif action == "pick":
        m["Screen"] = "pick"
    elif action == "whole":
        m.update(Whole=True, Picks=first_picks(m["State"]), Screen="start")
    elif action == "only":
        # Nothing but UW Guild. A tick on the list turns the rest on again.
        m["Picks"].update({f: False for f, _, _, _ in CATALOG if not have(m["State"], f)})
        m.update(Whole=False, Layout="Keep", Screen="start")
    elif action == "tick":
        m["Picks"][value["Folder"]] = bool(value["On"])
        m["Whole"] = True
    elif action == "choose":
        set_side(m, value["Id"], value["Side"])
    elif action in ("guilds", "mine"):                       # everything of theirs at once
        for r in choices(m):
            set_side(m, r["Id"], "Guild" if action == "guilds" else "Keep")
    elif action == "next":
        if m["Screen"] != "running":
            m["From"] = m["Screen"]
        call(m, "game_state", "install")
    elif action == "back":
        m["Screen"] = "start"
    elif action in ("page", "discord", "browse", "close"):
        m["Ask"] = action
        m["PageOpened"] = m["PageOpened"] or action == "page"
    elif action == "change":
        if len(m["Found"]) > 1:
            m.update(Selected=game_folder(m["AddOns"]), Screen="folders")
        else:
            m["Ask"] = "browse"
    elif action == "select":
        m["Selected"] = str(value)
    elif action == "use":
        m["AddOns"] = addons_from(m["Selected"])
        call(m, "game_state", "opened")
    elif action == "folder":
        if value:
            m.update(AddOns=addons_from(str(value)), ByHand=True)
            call(m, "game_state", "opened")
    elif action == "practice":
        call(m, "start_practice", "practice")
    elif action == "undo":
        m["UndoFrom"] = m["Screen"]
        call(m, "undo_plan", "undo")
    elif action == "undonow":
        m["From"] = "undo"
        call(m, "game_state", "undoing")
    elif action == "cancel":
        m["Screen"] = m["UndoFrom"] if m["Screen"] == "undo" else m["From"]


def when_closing(m: dict, done: dict | None) -> str:
    """The member closed the window while the engine worked, and that call has now finished. 'go on': finish what they
    already asked for. 'stay': something went wrong while changing their PC, so show it. 'close': leave."""
    if m["Screen"] == "problem" and done and done["Name"] in CHANGES:
        return "stay"
    if m["Call"] and (m["Call"]["Name"] == "save_picks" or m["After"] == "finished"):
        return "go on"
    return "close"


def button(text: str, action: str) -> dict:
    return {"Text": text, "Action": action}


UNDO_BUTTON = button("Undo UW changes", "undo")
ASKS_WHERE = "If CurseForge asks where the game is"


def new_view(name: str, title: str, sub: str, **parts) -> dict:
    """One screen, as data. Every part the window can draw is here, empty when the screen doesn't use it."""
    return {"Name": name, "Title": title, "Sub": sub, "Art": False,
            "Options": [], "Found": None, "Picks": [], "Side": None, "Choices": [], "Cards": [], "Facts": [], "Lists": [],
            "Note": "", "Step": "", "Primary": None, "Second": None, "Quiet": None, "Esc": "close", **parts}


def start_view(m: dict) -> dict:
    """The one screen most people see: what Install does, line by line, with every choice behind a link."""
    s = m["State"]
    files_stay = bool(s.get("Mine")) and m["Files"] != "Guild"
    newest = bool(s.get("Latest")) and s["Latest"] == s.get("Version")
    v = new_view("start", WELCOME[0], WELCOME[1] + " Here's what Install does.", Art=True, Primary=button("Install", "next"))
    if any(has != "missing" for has in (s.get("Addons") or {}).values()):
        v["Sub"] = WELCOME[1] + " What you already have stays yours."
    if s.get("Kind") == "halfway":
        v.update(Title="Let's finish your setup", Primary=button("Finish setup", "next"),
                 Sub="It stopped before it was done, so UW Guild isn't all there yet.")
    elif s.get("Kind") in ("ours", "changed") and (m["Opened"] == "again" or s.get("HasUndo")):
        v["Title"] = "Change your setup"
        v["Sub"] = "UW Guild is on this PC. Update it, or change what you picked."
        if newest:
            v["Sub"] = "UW Guild is on this PC and up to date. You can change what you picked."
        v["Primary"] = button("Save" if files_stay or (newest and m["Files"] != "Guild") else "Update", "next")

    def card(title: str, text: str, link: dict | None = None) -> None:
        v["Cards"].append({"Title": title, "Text": text, "Button": link})

    text = "The guild's own addon. It updates itself while WoW is closed."
    if m["Practice"]:
        text = "The guild's own addon. In practice, it doesn't update itself."
    card("UW Guild", "Yours stays as it is, so updates pause." if files_stay else text)
    if m["Whole"] and picks_to_save(m)["Layout"] == "guild":
        card("The guild's look", "You see it in the game before you keep it.")
    names, choose = wanted(m), button("Choose", "pick")
    if not m["Whole"]:
        card("Only UW Guild", "No other addons. Your screen stays as it is.", choose)
    elif not names:
        card("No more addons", "You have all the ones you picked.", choose)
    else:
        card(count(len(names), "more addon", "more addons"),
             "You get " + ("it" if len(names) == 1 else "them") + " next: " + join_some(names, 3) + ".", choose)
    rows = choices(m)
    if kept(m):
        card("Yours stays", first_up(join_names(kept(m))) + ".", button("Use the guild's", "guilds"))
    elif rows:
        edited = any(r["Id"] == "files" for r in rows)
        card("The guild's instead of yours",
             "We save a copy of your files first." if edited else "Yours stays in the game beside it.",
             button("Keep mine", "mine"))

    title = "World of Warcraft Forever found"
    if len(m["Found"]) > 1:
        title = str(len(m["Found"])) + " World of Warcraft Forever folders found"
    v["Found"] = {"Title": title, "Path": tidy(game_folder(m["AddOns"])), "Button": button("Change", "change")}
    if m["Practice"]:                                        # never another folder from here
        v["Found"].update(Title="Practice folder", Button=None)
    # Said before anything is installed (docs/house-style.md, rule 9): how to stop what keeps running.
    v["Second"] = UNDO_BUTTON if s.get("HasUndo") else None
    v["Step"] = " ".join(([] if s.get("HasUndo") else ["To undo later, open setup again."])
                         + ([] if files_stay else ["To stop updates, use your app menu."]))
    return v


def pick_view(m: dict) -> dict:
    v = new_view("pick", "Choose what goes in", "It's all picked for you. Untick anything you don't want.",
                 Second=button("Only UW Guild", "only") if m["Whole"] else button("The whole setup", "whole"),
                 Primary=button("Use these", "back"), Esc="back")
    v["Choices"] = [r for r in choices(m) if not r["Id"].startswith("addon:")]      # those have a tick below
    if any(r["Id"] == "files" for r in v["Choices"]):
        v["Note"] = "If you pick the guild's, we save a copy of your files first."
    for folder, name, does, _ in CATALOG:
        other = twin(m["State"], folder)
        note = "Already yours" if have(m["State"], folder) else "You have " + other if other else ""
        v["Picks"].append({"Folder": folder, "Name": name, "Does": does, "Note": note, "On": bool(m["Picks"].get(folder))})
    v["Side"] = {"Title": "The guild's look",
                 "Text": "This is where things sit on your screen. You'll see it in the game before you keep it.",
                 "Picture": "The guild's screen: health bars left and center, action bars at the bottom, map top right."}
    return v


def kept(m: dict) -> list:
    """What stays theirs."""
    out = []
    for r in choices(m):
        if r["Side"] == "Keep":
            edited = count(len(m["State"].get("Mine") or []), "file you edited", "files you edited")
            out.append({"layout": "your layout", "files": edited}.get(r["Id"], r["Title"]))
    return out


def ready_view(m: dict) -> dict:
    v = new_view("ready", "You're ready", "Log in to WoW Forever. Your setup is waiting there.",
                 Step="To undo later, open setup again.", Quiet=button("Our Discord", "discord"), Second=UNDO_BUTTON,
                 Primary=button("Done", "close"))
    look = m["Whole"] and picks_to_save(m)["Layout"] == "guild"      # someone who keeps theirs isn't asked again
    if not look:
        v["Sub"] = "Log in to WoW Forever. UW Guild is waiting there."
    facts = v["Facts"]
    if m["Updated"]:
        new = m["First"].get("Kind") in ("none", "halfway")
        facts.append({"Label": "Added" if new else "Updated", "Text": "UW Guild"})
    elif m["Result"].get("Result") == "current":
        facts.append({"Label": "Already the newest", "Text": "UW Guild"})
    left = wanted(m)
    if left:
        facts.append({"Label": "Still to get", "Text": join_names(left)})
    if kept(m):
        facts.append({"Label": "Kept as yours", "Text": first_up(join_names(kept(m)))})
    if m["SavedCopy"]:
        facts.append({"Label": "A copy of your files", "Text": m["SavedCopy"], "Path": True})
    if look and m["State"].get("Reads"):
        facts.append({"Label": "Next, in the game",
                      "Text": "See the guild's look on your own screen, then keep it or put yours back."})
    if m["Result"].get("Result") and m["Result"].get("Updates") is False:
        facts.append({"Label": "Updates",
                      "Text": "This PC didn't accept the automatic check. Open setup again to update."})
    v["Art"] = not left
    if left:
        open_ = button("Open the addon page", "page")
        v["Title"] = "Now the other addons"
        v["Sub"] = "They come from their own authors. Our addon page has a link to each one."
        if m["SetPage"]:
            open_ = button("Open CurseForge", "page")
            v["Title"] = "One click for the rest"
            v["Sub"] = ("They come from their own authors. CurseForge opens on our set: press Install there, "
                        "and it keeps them updated.")
        # The CurseForge app doesn't look inside Wine by itself, and that folder is hard to find by hand.
        facts.append({"Label": ASKS_WHERE, "Text": game_folder(m["AddOns"]), "Path": True})
        # Opened once, the page's button steps back: there's nothing more to do here.
        if m["PageOpened"]:
            v["Quiet"] = button("Open it again", "page")
        else:
            v["Quiet"], v["Primary"] = v["Primary"], open_
    return v


def undo_view(m: dict) -> dict:
    does, cannot = m["Undo"].get("Lines") or [], m["Undo"].get("Cannot") or []
    stays = [{"Title": "What it can't undo", "Lines": cannot}] if cannot else []
    if not m["Undo"].get("Can"):
        return new_view("undo", "There's nothing to undo", "Setup hasn't changed anything here that it can put back.",
                        Lists=stays, Primary=button("Back", "cancel"), Esc="cancel")
    return new_view("undo", "Undo UW changes", "Here's what happens. Nothing changes until you press the button.",
                    Lists=([{"Title": "What it does", "Lines": does}] if does else []) + stays,
                    Quiet=button("Cancel", "cancel"), Primary=button("Undo UW changes", "undonow"), Esc="cancel")


def undone_view(m: dict) -> dict:
    v = new_view("undone", "UW changes are undone", "You can run setup again any time.", Art=True,
                 Primary=button("Done", "close"))
    if m["Undone"].get("Lines"):
        v["Lists"] = [{"Title": "What it did", "Lines": m["Undone"]["Lines"]}]
    if m["Undone"].get("SavedCopy"):
        v["Facts"] = [{"Label": "We kept a copy here", "Text": m["Undone"]["SavedCopy"], "Path": True}]
    return v


def what_to_try(why: str) -> str:
    """What someone can do about it: only a download has to do with the internet."""
    do = "Press Try again."
    if re.search(r"\b(site|download)\b", why):
        do = "Check that your internet works, then press Try again."
    if "open in another program" in why:
        do = "Something else has your addon files open. Close WoW, CurseForge and any open AddOns folder window, then press Try again."
    return do + " Still stuck? Whisper an officer in the game."


def stop_view(m: dict) -> dict:
    """The screens where setup can't go on, or has nothing to do."""
    screen, close = m["Screen"], button("Close", "close")
    if screen == "opening":
        v = new_view(screen, *WELCOME, Primary=button("Install", ""))
    elif screen == "nofolder":
        v = new_view(screen, "Where is WoW Forever?", "We couldn't find it on this PC. Pick your World of Warcraft folder.",
                     Note="It's the folder with _forever_ inside. No game yet? Install it with the Battle.net app first.",
                     Primary=button("Pick a folder", "browse"), Quiet=close)
        if m["FolderError"]:
            v["Sub"] = m["FolderError"] + " Pick another folder."
    elif screen == "folders":
        v = new_view(screen, "Which game folder?", "Setup uses the one you pick here.",
                     Second=button("Pick another", "browse"), Quiet=button("Back", "back"),
                     Primary=button("Use this folder", "use"), Esc="back")
        v["Options"] = [{"Id": f, "Title": "Folder " + str(n), "Text": tidy(f), "On": f == m["Selected"]}
                        for n, f in enumerate(m["Found"], 1)]
    elif screen == "running":
        v = new_view(screen, "Close WoW first", "World of Warcraft Forever is open. Close the game, then press Try again.",
                     Note="If setup changes files while WoW runs, the game can load half an update.",
                     Primary=button("Try again", "retry"))
        if m["Resume"] == "opened":
            v["Quiet"] = close
        else:
            v.update(Quiet=button("Cancel" if m["Resume"] == "undoing" else "Back", "cancel"), Esc="cancel")
    elif screen == "app":
        v = new_view(screen, "Nothing to do here", "CurseForge keeps UW Guild updated on this PC.", Primary=close)
    elif screen == "dev":
        v = new_view(screen, "This is a test copy", "UW Guild on this PC is a copy someone works on. Setup leaves it alone.",
                     Note="Practice uses a folder of its own. Your game isn't touched, and the folder is deleted when you "
                          "close setup.", Primary=button("Use a practice folder", "practice"), Quiet=close)
    elif screen == "newer":
        v = new_view(screen, "Your UW Guild is newer",
                     "It's newer than the one on the guild's site. Setup leaves it alone.", Primary=close)
    else:
        v = new_view("problem", "That didn't work", m["Error"], Primary=button("Try again", "retry"), Quiet=close,
                     Note=what_to_try(m["Error"]))
    v["Art"] = True
    if screen in ("app", "newer") and m["State"].get("HasUndo"):      # never from a test copy: setup leaves it alone
        v["Second"] = UNDO_BUTTON
    return v


def view(m: dict) -> dict:
    """The model -> the screen to draw. In practice, every screen says so at the bottom."""
    v = {"start": start_view, "pick": pick_view, "ready": ready_view,
            "undo": undo_view, "undone": undone_view}.get(m["Screen"], stop_view)(m)
    if m["Practice"]:
        if v["Name"] == "ready":
            if not wanted(m):
                v["Sub"] = "That was practice, so your game hasn't changed."
            v["Facts"] = [f for f in v["Facts"] if f["Label"] not in ("Next, in the game", ASKS_WHERE)]
        v["Step"] = "Practice: your game isn't touched"
    return v


def fit(work_w: float, work_h: float, text_scale: float) -> dict:
    """The window's size for this screen and text size. Text grows as asked; what no longer fits scrolls. Below 900
    across, the picture goes and side by side parts stack (Narrow)."""
    s = max(1.0, min(2.25, text_scale))
    s = max(1.0, min(s, work_w / 480, work_h / 340))
    w, h = min(960 * s, work_w), min(640 * s, work_h)
    return {"Scale": s, "Width": int(w), "Height": int(h), "Narrow": w / s < 900}


# --- 2. The look --------------------------------------------------------------------------------------------------

def css(s: float, look: Path | None) -> str:
    """Colors and sizes of the Windows window: #120d0b behind everything, #f08a48 the only accent. s: how much larger."""
    def px(m) -> str:
        return str(round(float(m.group(1)) * s, 1)) + "px"

    def picture(name: str) -> str:
        return 'url("' + (look / name).as_uri() + '")' if look and (look / name).is_file() else "none"

    text = """
window.uw, window.uw * { all: unset; }
window.uw { background-color: #120d0b; color: #f6ede1; font-family: "Barlow Semi Condensed", sans-serif; font-size: 17@; }
.body { color: #cdbba6; }
.strong { font-weight: bold; }
.cardtitle { font-weight: bold; font-size: 19@; }
.large { color: #cdbba6; font-size: 18@; }
.small { color: #cdbba6; font-size: 15@; }
.sixteen { font-size: 16@; }
.fact { font-size: 19@; }
.heading { font-family: "Cinzel", serif; font-weight: bold; font-size: 30@; }
.art { background: #1b1411 IMAGE_ART no-repeat center / cover; }
.layout { background: #1b1411 IMAGE_LAYOUT no-repeat center / contain; border-radius: 6@; min-height: 187@; }
.emblem { background: IMAGE_MARK no-repeat center / contain; min-width: 24@; min-height: 24@; }
.card { background-color: #1b1411; border-radius: 8@; padding: 10@ 18@; }
.act { border-radius: 6@; min-height: 44@; padding: 0 26@; font-weight: bold; background-color: #2a1f1a; }
.act.go { background-color: #f08a48; color: #1a0f08; }
.act.quiet { background-color: transparent; color: #cdbba6; font-weight: normal; padding: 0 14@; }
.act:hover, .act:active { opacity: 0.88; }
.act:disabled { opacity: 0.4; }
.link { color: #ffa268; font-size: 16@; padding: 2@ 4@; border-radius: 4@; }
.link label { text-decoration-line: underline; }
.caption { min-width: 46@; min-height: 44@; color: #cdbba6; font-size: 26@; }
.caption:hover { background-color: #2a1f1a; }
.shade { background-color: rgba(18, 13, 11, 0.72); }
.option { background-color: #1b1411; border-radius: 8@; padding: 16@ 18@; }
.option:checked { background-color: #2a1f1a; }
.option .dot { min-width: 18@; min-height: 18@; border-radius: 50%; border: 2@ solid #7d6a5b; }
.option:checked .dot { min-width: 10@; min-height: 10@; border: 6@ solid #f08a48; }
.sides { background-color: #120d0b; border-radius: 6@; padding: 3@; }
.side { color: #cdbba6; min-height: 34@; padding: 0 16@; border-radius: 4@; border-bottom: 2@ solid transparent; }
.side:checked { color: #f6ede1; font-weight: bold; background-color: #2a1f1a; border-bottom-color: #f08a48; }
.tick { min-height: 42@; border-radius: 4@; }
.box { min-width: 18@; min-height: 18@; border-radius: 4@; border: 2@ solid #7d6a5b; }
.box label { color: transparent; font-size: 14@; font-weight: bold; }
.tick:checked .box { background-color: #f08a48; border-color: #f08a48; }
.tick:checked .box label { color: #1a0f08; }
.path { color: #f6ede1; }
.path selection { background-color: #f08a48; color: #1a0f08; }
.act:focus, .link:focus, .caption:focus, .option:focus, .side:focus, .tick:focus, .path:focus, .page:focus {
  outline: 2@ solid #f6ede1; outline-offset: 1@; -gtk-outline-radius: 8@; }
progressbar trough { min-height: 2@; }
progressbar progress { min-height: 2@; background-color: #f08a48; }
scrollbar { min-width: 12@; }
scrollbar slider { min-width: 8@; min-height: 40@; margin: 2@; border-radius: 4@; background-color: #7d6a5b; }
"""
    text = re.sub(r"([\d.]+)@", px, text)
    # Each rule only inside this window, and stronger than the line that clears the desktop's own style.
    text = re.sub(r"(?m)^(?!window|\s)[^{]+", lambda m: ", ".join("window.uw " + x.strip() for x in m.group().split(",")) + " ",
                  text)
    for word, name in (("IMAGE_ART", "camp-side.jpg"), ("IMAGE_LAYOUT", "layout.jpg"), ("IMAGE_MARK", "mark.png")):
        text = text.replace(word, picture(name))
    return text


def add_fonts(look: Path | None) -> None:
    """The window's fonts, for this program only: nothing is installed. Without them GTK uses this PC's own."""
    if look:
        try:
            import ctypes
            fc = ctypes.CDLL("libfontconfig.so.1")
            fc.FcConfigAppFontAddDir.argtypes = [ctypes.c_void_p, ctypes.c_char_p]
            fc.FcConfigAppFontAddDir(None, os.fsencode(str(look)))
        except (OSError, AttributeError):
            pass


# --- 3. The window ------------------------------------------------------------------------------------------------

class Window:
    """Draws what part 1 says, and runs the engine in a thread of its own."""

    def __init__(self, engine: dict, addons: str = "", opened: str = "", look: Path | None = None):
        add_fonts(look)                                      # before GTK reads the font list
        import gi
        gi.require_version("Gtk", "3.0")
        gi.require_version("Gdk", "3.0")
        from gi.repository import Gdk, GLib, Gtk, Pango
        self.Gdk, self.GLib, self.Gtk, self.Pango = Gdk, GLib, Gtk, Pango
        if not Gtk.init_check(None)[0]:
            raise Problem("this PC has no screen to draw a window on")
        self.engine, self.look = engine, look
        self.model = new_model(addons, opened, bool(SET_PAGE))
        self.busy = self.opened = self.close_wanted = self.held = self.filling = False
        self.esc = "close"
        self.build()

    # Small makers

    def px(self, n: float) -> int:
        return int(round(n * self.scale))

    def label(self, text: str, *classes: str, wrap: bool = True):
        w = self.Gtk.Label(label=text, xalign=0)
        w.set_line_wrap(wrap)
        w.set_line_wrap_mode(self.Pango.WrapMode.WORD_CHAR)
        for c in classes:
            w.get_style_context().add_class(c)
        return w

    def vbox(self, gap: float = 0):
        return self.Gtk.Box(orientation=self.Gtk.Orientation.VERTICAL, spacing=self.px(gap))

    def hbox(self, gap: float = 0):
        return self.Gtk.Box(spacing=self.px(gap))

    def margins(self, w, left: float, top: float, right: float, bottom: float):
        w.set_margin_start(self.px(left))
        w.set_margin_top(self.px(top))
        w.set_margin_end(self.px(right))
        w.set_margin_bottom(self.px(bottom))
        return w

    def panel(self, *classes: str):
        w = self.Gtk.Box()
        for c in classes:
            w.get_style_context().add_class(c)
        return w

    def says(self, w, name: str):
        """What a screen reader says for it."""
        got = w.get_accessible()
        if got:
            got.set_name(name)
        return w

    def pair(self, title: str, text: str):
        b = self.vbox(3)
        b.set_valign(self.Gtk.Align.CENTER)
        b.pack_start(self.label(title, "cardtitle"), False, False, 0)
        b.pack_start(self.label(text, "body"), False, False, 0)
        return b

    def button(self, *classes: str):
        w = self.Gtk.Button()
        for c in classes:
            w.get_style_context().add_class(c)
        w.uw_action = ""
        w.connect("clicked", lambda b: self.act(b.uw_action))
        return w

    # Building it once

    def build(self) -> None:
        Gtk, Gdk = self.Gtk, self.Gdk
        settings = Gtk.Settings.get_default()
        dpi = settings.get_property("gtk-xft-dpi")           # text size from the desktop's settings; 96 is plain
        monitor = Gdk.Display.get_default().get_primary_monitor() or Gdk.Display.get_default().get_monitor(0)
        area = monitor.get_workarea()
        size = fit(area.width, area.height, dpi / 1024 / 96 if dpi and dpi > 0 else 1.0)
        self.scale, self.narrow = size["Scale"], size["Narrow"]
        self.moves = bool(settings.get_property("gtk-enable-animations"))
        provider = Gtk.CssProvider()
        provider.load_from_data(css(self.scale, self.look).encode())
        # Above the desktop's own theme, and above the member's own gtk.css.
        Gtk.StyleContext.add_provider_for_screen(Gdk.Screen.get_default(), provider, Gtk.STYLE_PROVIDER_PRIORITY_USER + 1)

        win = self.window = Gtk.Window(title="Unbothered Warlords setup")
        win.get_style_context().add_class("uw")
        win.set_decorated(False)
        same = Gdk.Geometry()                                # one size: a long line wraps, it never widens the window
        same.min_width = same.max_width = size["Width"]
        same.min_height = same.max_height = size["Height"]
        win.set_geometry_hints(None, same, Gdk.WindowHints.MIN_SIZE | Gdk.WindowHints.MAX_SIZE)
        win.set_default_size(size["Width"], size["Height"])
        win.set_position(Gtk.WindowPosition.CENTER)
        mark = self.look / "mark.png" if self.look else None
        if mark and mark.is_file():
            win.set_icon_from_file(str(mark))
        else:
            win.set_icon_name("applications-games")

        self.status = self.label("", "small")
        self.status.set_ellipsize(self.Pango.EllipsizeMode.END)      # with set_lines: a long line never makes the window grow
        self.status.set_lines(4)
        self.heading = self.label("", "heading")
        self.sub = self.label("", "large")
        self.page = self.vbox()
        self.page.get_style_context().add_class("page")
        self.primary, self.second, self.quiet = self.button("act", "go"), self.button("act"), self.button("act", "quiet")
        self.progress = Gtk.ProgressBar()

        top = self.margins(self.hbox(10), 16, 0, 0, 0)
        top.set_size_request(-1, self.px(44))
        if mark and mark.is_file():
            emblem = self.panel("emblem")
            emblem.set_valign(Gtk.Align.CENTER)
            top.pack_start(emblem, False, False, 0)
        top.pack_start(self.label("Unbothered Warlords setup", "small", wrap=False), False, False, 0)
        grip = Gtk.EventBox()                                # the title bar: drag it to move the window
        grip.add(top)
        grip.connect("button-press-event", lambda _, e: e.button == 1 and win.begin_move_drag(
            e.button, int(e.x_root), int(e.y_root), e.time))

        scroll = self.scroll = Gtk.ScrolledWindow()
        scroll.set_policy(Gtk.PolicyType.NEVER, Gtk.PolicyType.AUTOMATIC)
        scroll.set_overlay_scrolling(False)
        view_ = Gtk.Viewport()
        view_.add(self.page)
        scroll.add(view_)

        foot = self.foot_row = self.hbox(12)
        self.margins(foot, *((20, 12, 20, 12) if self.narrow else (40, 18, 40, 20)))
        foot.pack_start(self.status, True, True, 0)
        for b in (self.second, self.quiet, self.primary):
            b.set_valign(Gtk.Align.CENTER)
            foot.pack_start(b, False, False, 0)
        left = self.vbox()
        left.pack_start(grip, False, False, 0)
        left.pack_start(scroll, True, True, 0)
        left.pack_start(self.progress, False, False, 0)
        left.pack_start(foot, False, False, 0)

        self.art = self.panel("art")
        self.art.set_size_request(self.px(350), -1)
        row = self.hbox()
        row.pack_start(left, True, True, 0)
        row.pack_start(self.art, False, False, 0)
        self.captions = self.hbox()
        self.captions.set_halign(Gtk.Align.END)
        self.captions.set_valign(Gtk.Align.START)
        for text, name, does in (("\u2013", "Minimize", win.iconify), ("\u00d7", "Close", self.wants_close)):
            b = Gtk.Button()
            b.get_style_context().add_class("caption")
            b.add(Gtk.Label(label=text))
            b.connect("clicked", lambda _, does=does: does())
            self.captions.pack_start(self.says(b, name), False, False, 0)
        over = Gtk.Overlay()
        over.add(row)
        over.add_overlay(self.captions)
        win.add(over)

        win.connect("delete-event", lambda *_: self.wants_close() or True)
        win.connect("key-press-event", self.key)
        win.connect("key-release-event", self.key_up)
        win.connect("map-event", self.first_shown)

    def first_shown(self, *_) -> bool:
        if not self.opened:
            self.opened = True
            self.act("open")
        return False

    # Drawing one screen

    def fill(self, v: dict) -> None:
        """Draws one screen from its data."""
        Gtk = self.Gtk
        art = v["Art"] and not self.narrow
        self.art.set_visible(art)
        shade = self.captions.get_style_context()
        (shade.add_class if art else shade.remove_class)("shade")
        for w in self.page.get_children():
            self.page.remove(w)
            if w not in (self.heading, self.sub):
                w.destroy()
        side = 20 if self.narrow else 40
        self.margins(self.page, side, 36 if art else 20, 32 if art else side, 16)
        self.foot_row.set_margin_end(self.px(32 if art else side))
        self.window.set_title(v["Title"] + " - Unbothered Warlords setup")
        self.heading.set_text(v["Title"])
        self.sub.set_text(v["Sub"])
        self.first = None

        def put(w, above: float) -> None:
            w.set_margin_top(self.px(above))
            self.page.pack_start(w, False, False, 0)

        put(self.heading, 0)
        put(self.sub, 6)
        for name, draw, above, gap in (("Options", self.options, 28, 10), ("Choices", self.choice, 20, 8),
                                       ("Picks", self.picks, 18, 0), ("Cards", self.card, 18, 8),
                                       ("Lists", self.lines, 24, 10), ("Facts", self.fact, 30, 16)):
            if v[name]:
                box = self.vbox(gap)
                if name in ("Options", "Picks"):
                    draw(box, v)
                else:
                    for x in v[name]:
                        box.pack_start(draw(x), False, False, 0)
                put(box, above)
        if v["Found"]:
            put(self.found(v["Found"]), 16)
        if v["Note"]:
            note = self.label(v["Note"], "body")
            note.set_max_width_chars(88)
            put(note, 18)
        self.foot(v)
        self.page.show_all()
        self.scroll.get_vadjustment().set_value(0)

    def foot(self, v: dict) -> None:
        self.status.set_text(v["Step"])
        for w, spec in ((self.primary, v["Primary"]), (self.second, v["Second"]), (self.quiet, v["Quiet"])):
            w.set_visible(bool(spec))
            if spec:
                w.set_label(spec["Text"])
                w.uw_action = spec["Action"]
        self.esc = v["Esc"]

    def options(self, box, v: dict) -> None:
        group = None
        for o in v["Options"]:
            r = self.Gtk.RadioButton.new_from_widget(group)
            group = group or r
            r.set_mode(False)
            r.get_style_context().add_class("option")
            row = self.hbox(16)
            dot = self.panel("dot")
            dot.set_valign(self.Gtk.Align.CENTER)
            row.pack_start(dot, False, False, 0)
            row.pack_start(self.pair(o["Title"], o["Text"]), True, True, 0)
            r.add(row)
            r.set_active(bool(o["On"]))
            if o["On"] or not self.first:
                self.first = r
            r.connect("toggled", lambda b, id_=o["Id"]: b.get_active() and self.act("select", id_))
            box.pack_start(self.says(r, o["Title"] + ". " + o["Text"]), False, False, 0)

    def tick_box(self):
        b = self.panel("box")
        b.set_valign(self.Gtk.Align.CENTER)
        b.pack_start(self.Gtk.Label(label="\u2713"), True, True, 0)
        return b

    def picks(self, box, v: dict) -> None:
        Gtk = self.Gtk
        rows, names_ = self.vbox(), Gtk.SizeGroup(mode=Gtk.SizeGroupMode.HORIZONTAL)
        for p in v["Picks"]:
            c = Gtk.CheckButton()
            c.set_mode(False)
            c.get_style_context().add_class("tick")
            name = self.label(p["Name"], "strong", wrap=False)
            names_.add_widget(name)
            row = self.hbox(12)
            row.pack_start(self.tick_box(), False, False, 0)
            row.pack_start(name, False, False, 0)
            row.pack_start(self.label(p["Does"], "body"), True, True, 0)
            row.pack_start(self.label(p["Note"], "small", wrap=False), False, False, 0)
            c.add(row)
            c.set_active(p["On"])
            c.connect("toggled", lambda b, f=p["Folder"]: self.act("tick", {"Folder": f, "On": b.get_active()}))
            self.first = self.first or c
            rows.pack_start(self.says(c, p["Name"] + ". " + p["Does"] + "." + (" " + p["Note"] + "." if p["Note"] else "")),
                            False, False, 0)
        side = self.vbox(4)
        side.pack_start(self.label(v["Side"]["Title"], "strong"), False, False, 0)
        picture = self.panel("layout")
        picture.set_size_request(self.px(332), self.px(187))
        self.says(picture, v["Side"]["Picture"])
        picture.set_margin_top(self.px(4))
        picture.set_margin_bottom(self.px(6))
        side.pack_start(picture, False, False, 0)
        side.pack_start(self.label(v["Side"]["Text"], "body"), False, False, 0)
        if self.narrow:
            box.pack_start(rows, False, False, 0)
            side.set_margin_top(self.px(20))
            picture.set_halign(Gtk.Align.START)
            box.pack_start(side, False, False, 0)
        else:
            both = self.hbox(28)
            rows.set_size_request(self.px(508), -1)          # 12 less than it gets: a scroll bar may want them
            side.set_size_request(self.px(332), -1)
            both.pack_start(rows, True, True, 0)
            both.pack_start(side, False, False, 0)
            box.pack_start(both, False, False, 0)

    def choice(self, c: dict):
        Gtk = self.Gtk
        sides, group = self.panel("sides"), None
        for side, text, width in (("Keep", "Keep mine", 112), ("Guild", "Use the guild's", 142)):
            r = Gtk.RadioButton.new_with_label_from_widget(group, text)
            group = group or r
            r.set_mode(False)
            r.get_style_context().add_class("side")
            r.set_size_request(self.px(width), -1)
            r.set_active(c["Side"] == side)
            r.connect("toggled", lambda b, side=side: b.get_active() and self.act("choose", {"Id": c["Id"], "Side": side}))
            sides.pack_start(self.says(r, c["Title"] + ": " + text), False, False, 0)
        sides.set_valign(Gtk.Align.CENTER)
        if self.narrow:
            sides.set_halign(Gtk.Align.START)
            row = self.vbox(10)
        else:
            row = self.hbox(12)
        row.pack_start(self.pair(c["Title"], c["Text"]), True, True, 0)
        row.pack_start(sides, False, False, 0)
        return self.in_card(row, 76 - 20)

    def in_card(self, w, height: float = 0):
        card = self.panel("card")
        card.set_size_request(-1, self.px(height) if height else -1)
        card.pack_start(w, True, True, 0)
        return card

    def link(self, spec: dict, says: str):
        b = self.button("link")
        b.set_label(spec["Text"])
        b.uw_action = spec["Action"]
        return self.says(b, says)

    def card(self, c: dict):
        """One line of what Install does, with its choice behind a link on the right."""
        row = self.hbox(12)
        row.pack_start(self.pair(c["Title"], c["Text"]), True, True, 0)
        if c["Button"]:
            b = self.link(c["Button"], c["Button"]["Text"] + ": " + c["Title"])
            b.set_valign(self.Gtk.Align.CENTER)
            row.pack_start(b, False, False, 0)
        return self.in_card(row, 70 - 20)

    def lines(self, x: dict):
        b = self.vbox(6)
        b.pack_start(self.label(x["Title"], "cardtitle"), False, False, 0)
        for line in x["Lines"]:
            b.pack_start(self.label(line, "body"), False, False, 0)
        return self.in_card(b)

    def fact(self, f: dict):
        b = self.vbox(2)
        b.pack_start(self.label(f["Label"], "body", "sixteen"), False, False, 0)
        text = self.label(f["Text"], "path" if f.get("Path") else "fact")
        if f.get("Path"):                                    # a path can be selected and copied
            text.set_selectable(True)
            self.says(text, f["Label"] + ": " + f["Text"])
        b.pack_start(text, False, False, 0)
        return b

    def found(self, f: dict):
        row = self.hbox(12)
        b = self.vbox(2)
        b.pack_start(self.label(f["Title"], "strong", "sixteen"), False, False, 0)
        b.pack_start(self.label(f["Path"], "body", "sixteen"), False, False, 0)
        row.pack_start(b, True, True, 0)
        if not f["Button"]:
            return row
        change = self.link(f["Button"], "Change the game folder")
        change.set_valign(self.Gtk.Align.END)
        row.pack_start(change, False, False, 0)
        return row

    # What happens

    def set_busy(self, text: str) -> None:
        """Working: a quiet line and nothing to press. '' ends it."""
        on = bool(text)
        if on and not self.busy and self.moves:
            self.GLib.timeout_add(80, self.pulse)
        self.busy = on
        for w in (self.scroll, self.primary, self.second, self.quiet):
            w.set_sensitive(not on)
        self.progress.set_opacity(1 if on else 0)
        if on:
            self.status.set_text(text)

    def pulse(self) -> bool:
        if self.busy:
            self.progress.pulse()
        return self.busy

    def start(self) -> None:
        """One engine call in the background; its answer comes back to this thread."""
        import threading
        c = self.model["Call"]
        self.set_busy(c["Text"])

        def work() -> None:
            try:
                with_ = [Path(c["With"][0]), *c["With"][1:]] if c["With"] else []
                got, wrong = self.engine[c["Name"]](*with_), None
            except Exception as err:                         # every one of them is shown, in one sentence
                log(c["Name"] + ": " + type(err).__name__ + ": " + str(err))
                got, wrong = None, plain(err)
            self.GLib.idle_add(self.done, c, got, wrong)

        threading.Thread(target=work).start()

    def done(self, c: dict, got, wrong: str | None) -> bool:
        if wrong is None:
            step(self.model, "answer", got)
        else:
            self.model["Call"] = c
            step(self.model, "failed", wrong)
        if self.close_wanted:
            what = when_closing(self.model, c)
            if what == "close":
                self.busy = False
                self.leave()
                return False
            self.close_wanted = what == "go on"
        self.now()
        return False

    def now(self) -> None:
        """After any step: run the next engine call, or draw."""
        if self.model["Call"]:
            self.start()
            return
        self.set_busy("")
        self.filling = True
        self.fill(view(self.model))
        self.filling = False
        # The first thing to choose, else the main button. Enter presses the main button from either.
        (self.first or self.primary).grab_focus()

    def act(self, action: str, value=None) -> None:
        """Every click and key ends up here."""
        if self.busy or self.filling or not action:
            return
        step(self.model, action, value)
        ask = self.model["Ask"]
        if ask == "close":
            self.leave()
            return
        if ask in ("page", "discord"):
            self.browser(DISCORD if ask == "discord" else SET_PAGE or ADDON_PAGE)
        elif ask == "browse":
            path = self.pick_folder()
            if not path:
                return
            step(self.model, "folder", path)
        # A tick or a choice only changes the footer: redrawing its row would take the keyboard focus away.
        if action in ("tick", "choose", "select"):
            self.foot(view(self.model))
        else:
            self.now()

    def browser(self, page: str) -> None:
        """The only thing this window ever starts: the browser, on one of the three addresses above."""
        try:
            self.Gtk.show_uri_on_window(self.window, page, self.Gdk.CURRENT_TIME)
        except self.GLib.Error as err:
            log("no browser: " + str(err))

    def pick_folder(self) -> str:
        """The desktop's own folder picker. '' when they cancel. Wine keeps its folders hidden, so those show."""
        Gtk = self.Gtk
        d = Gtk.FileChooserNative.new("Pick your World of Warcraft folder", self.window,
                                      Gtk.FileChooserAction.SELECT_FOLDER, "Use this folder", "Cancel")
        d.set_show_hidden(True)
        d.set_current_folder(str(HOME))
        try:
            return d.get_filename() or "" if d.run() == Gtk.ResponseType.ACCEPT else ""
        finally:
            d.destroy()

    def key(self, _, e) -> bool:
        if e.keyval == self.Gdk.KEY_Escape:
            self.act(self.esc)
            return True
        if e.keyval in (self.Gdk.KEY_Return, self.Gdk.KEY_KP_Enter, self.Gdk.KEY_ISO_Enter):
            at = self.window.get_focus()
            if self.held:                                    # a held Enter would press its way through every screen
                return True
            self.held = True
            if isinstance(at, self.Gtk.Button) and not isinstance(at, self.Gtk.ToggleButton):
                return False
            if not self.busy:
                self.act(self.primary.uw_action)
            return True
        return False

    def key_up(self, _, e) -> bool:
        if e.keyval in (self.Gdk.KEY_Return, self.Gdk.KEY_KP_Enter, self.Gdk.KEY_ISO_Enter):
            self.held = False
        return False

    def wants_close(self) -> None:
        if self.busy:
            self.close_wanted = True
            self.status.set_text("Finishing this first. Then the window closes.")
        else:
            self.leave()

    def leave(self) -> None:
        self.window.hide()
        self.Gtk.main_quit()

    def run(self) -> str:
        """Shows the window and waits until it closes. Gives back the last screen's name."""
        self.window.get_child().show_all()                   # from here on fill() and foot() show and hide parts
        self.set_busy("")
        self.fill(view(self.model))
        self.window.present()
        self.Gtk.main()
        return self.model["Screen"]


def plain(err: Exception) -> str:
    """What went wrong, for a person: our own sentence, or the system's without its error number."""
    if isinstance(err, Problem):
        return str(err)
    if isinstance(err, OSError) and err.strerror:
        return err.strerror + (": " + str(err.filename) if err.filename else "")
    return "something unexpected happened (" + type(err).__name__ + ")"


# --- End of the window -------------------------------------------------------------------------------------------

# --- Main ---------------------------------------------------------------------------------------------------------

def show_window() -> bool:
    """Opens the setup window and waits until it closes. False when this PC can't draw one: the setup then runs in text."""
    import signal
    signal.signal(signal.SIGHUP, signal.SIG_IGN)         # closing the terminal must not stop it halfway
    was, args.window, args.quiet = args.quiet, True, True
    try:
        cfg = read_config()
        start = args.addons or (cfg.get("addons") if cfg.get("addons") and Path(cfg["addons"]).parent.is_dir() else "")
        print("The setup window is opening. You can leave this terminal alone.", flush=True)
        Window({f.__name__: f for f in (find_forever, game_state, start_practice, install, undo_plan, undo, save_picks)},
               str(start), "again" if cfg.get("auto") else "", get_look()).run()
        try:
            safe_remove(PRACTICE)
        except OSError as err:
            log("practice folder: " + str(err))
        return True
    except (ImportError, ValueError, Problem) as err:    # no GTK, an older one, or no screen
        log("no window: " + str(err))
        args.window, args.quiet = False, was
        signal.signal(signal.SIGHUP, signal.SIG_DFL)
        return False


def undo_in_text(addons: Path) -> None:
    try:
        plan = undo_plan(addons)
        if not plan["Can"]:
            say("There's nothing to undo. Setup hasn't changed anything here that it can put back.")
            done(0)
        for title, lines in (("What it does:", plan["Lines"]), ("What it can't undo:", plan["Cannot"])):
            if lines:
                say(title)
                for line in lines:
                    say("  " + line)
                say()
        try:
            yes = input("Undo UW changes? [y/N] ").strip().lower() in ("y", "yes")
        except EOFError:
            yes = False
        if not yes:
            say("Nothing changed.")
            done(0)
        did = undo(addons)
    except (Problem, OSError) as err:
        fail("Couldn't undo: " + str(err) + ".")
    say()
    for line in did["Lines"]:
        say(line)
    if did["SavedCopy"]:
        say("We kept a copy here: " + did["SavedCopy"])
    done(0)


def keep_files_in(folder: Path) -> None:
    global STATE, LOG, CONFIG, SCRIPT_COPY
    STATE = folder
    LOG, CONFIG, SCRIPT_COPY = STATE / "update.log", STATE / "config.json", STATE / "uw-update.py"


def parse(argv: list[str] | None = None) -> argparse.Namespace:
    """The options, and where this run keeps its own files."""
    global PRACTICE
    ap = argparse.ArgumentParser(description="Install UW_Guild for WoW Forever on Linux and keep it up to date.")
    ap.add_argument("--quiet", action="store_true")
    ap.add_argument("--remove", action="store_true")
    ap.add_argument("--no-schedule", action="store_true")
    ap.add_argument("--use-guild", action="store_true", help="the guild's UW_Guild, not your changed one (yours is copied)")
    ap.add_argument("--put-back", action="store_true", help="your last copied UW_Guild folder back")
    ap.add_argument("--undo", action="store_true", help="undo UW changes: says what it does first, then asks")
    ap.add_argument("--text", action="store_true", help="no window, only this terminal")
    ap.add_argument("--window", action="store_true", help=argparse.SUPPRESS)
    ap.add_argument("--from-menu", action="store_true", help=argparse.SUPPRESS)
    ap.add_argument("--test-run", action="store_true", help=argparse.SUPPRESS)
    ap.add_argument("--addons", default="")
    ap.add_argument("--source", default=SOURCE, help=argparse.SUPPRESS)
    ap.add_argument("--state-dir", default="", help=argparse.SUPPRESS)
    ap.add_argument("--test-pubkey", default="", help=argparse.SUPPRESS)
    ap.add_argument("--proc-root", default="/proc", help=argparse.SUPPRESS)
    args = ap.parse_args(argv)
    args.pubkey, args.saved = PUBKEY, ""
    if args.test_run:
        if not (args.addons and args.state_dir):
            print("--test-run needs --addons and --state-dir.")
            sys.exit(2)
        args.no_schedule = True
        if args.test_pubkey:          # a key the test made, never honoured outside --test-run
            args.pubkey = args.test_pubkey
    else:
        args.source, args.proc_root = SOURCE, "/proc"
    data_home = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local" / "share")
    state = Path(args.state_dir).expanduser() if args.state_dir else data_home / "uw-guild"
    PRACTICE = state.with_name(state.name + "-practice")
    keep_files_in(state)
    return args


def main(argv: list[str] | None = None) -> None:
    global args
    args = parse(argv)
    if not args.test_run and hasattr(os, "geteuid") and os.geteuid() == 0:
        fail("Run this without sudo: it only changes your own files (WoW's AddOns folder and your own timer).")
    if args.window or (WINDOW_ON and not (args.text or args.quiet or args.remove or args.use_guild or args.put_back
                                          or args.undo or args.from_menu or args.test_run)):
        from_menu = args.window
        if show_window():
            sys.exit(0)
        if from_menu:                                    # no terminal to go on in
            sys.exit(9)
    say("UW Guild addon setup")
    say()
    if args.remove:
        with contextlib.suppress(Problem, OSError):      # one that's still busy after a minute doesn't keep them on
            my_turn()
        cfg = read_config()
        if cfg.get("addons"):
            try:
                mark_toc(Path(cfg["addons"]), False)
            except OSError:
                pass
        turn_off_updates()
        drop_file(STATE / "version.json")
        say("Automatic updates are off. The addon stays in WoW; to remove it too, delete the UW_Guild folder in AddOns.")
        done(0)

    found = resolve_addons()
    if not found:
        fail("Couldn't find WoW Forever. Install it with the Battle.net app first, or whisper an officer in game.")
    addons = Path(os.path.abspath(str(found)))
    if addons.name.lower() != "addons" or addons.parent.name.lower() != "interface":
        fail(str(addons) + " isn't an Interface/AddOns folder.")
    if not args.test_run and is_officer_pc(addons):
        log("officer PC: skipped (Update-Bot.cmd installs UW_Guild here)")
        say("This PC gets UW_Guild from the bot's Update-Bot.cmd. Nothing changed.")
        done(0)
    say("WoW Forever: " + str(addons.parent.parent))

    try:
        if args.quiet:
            lock(0)
        else:
            my_turn()
    except (Problem, OSError) as err:
        if args.quiet and str(err) == BUSY:
            log("another update is running: checked later")
            sys.exit(0)
        fail("Couldn't update UW_Guild: " + str(err) + ". Nothing changed.")

    fresh = not (addons / ADDON).exists()
    # Someone who deleted the addon's folder meant it: the hourly check leaves it deleted. Running this setup, or Update
    # now, installs it again. A UW_Guild.uw-old folder means our own update stopped half way, so that one is finished.
    if args.quiet and fresh and read_config().get("auto") and not (addons.parent / (ADDON + ".uw-old")).exists():
        log("removed by hand: left alone")
        sys.exit(0)
    if game_running() and not fresh:
        if args.quiet:
            log("WoW is running: checked later")
            sys.exit(0)
        fail("WoW Forever is open. Close it first (an update while it runs would load half of it), then run this again.")

    if args.undo:
        undo_in_text(addons)
    if args.put_back:
        try:
            finish_cut_swap(addons)
            now = put_back(addons)
        except (Problem, OSError) as err:
            fail("Couldn't put your UW_Guild back: " + str(err) + ".")
        log("put back " + (now or "?"))
        say("Your own UW_Guild is back. Updates wait while you keep it.")
        if args.saved:
            say("What was there is kept in " + args.saved + ".")
        done(0)

    try:
        result = update(addons, "Guild" if args.use_guild else "")
    except (Problem, OSError, zipfile.BadZipFile) as err:
        fail("Couldn't update UW_Guild: " + str(err) + ". Nothing changed; it tries again within the hour.")
    now = toc_version(addons / ADDON / (ADDON + ".toc"))
    if result != "kept":
        log(f"{result} {now} ({addons})")
    say({"updated": "UW_Guild " + now + " is installed.",
         "current": "UW_Guild " + now + " is already the newest.",
         "kept": "Your own UW_Guild stays. To take the guild's later, run this again with --use-guild.",
         "newer": "This PC has a newer UW_Guild (" + now + ") than the site. Nothing changed."}[result])
    if args.saved:
        say("A copy of your old folder is in " + args.saved + ".")
        say("To put it back, run this again with --put-back.")
    if result == "updated" and fresh and game_running():
        say("WoW Forever is open: restart WoW to load UW_Guild.")

    # Automatic updates, on by default (Louis, 8 Nov 2026: one button, zero clicks for updates), said in plain words
    # before the timer is set up. Only from the downloaded setup: the menu's "Update now" runs the installed copy and
    # leaves the timer as it is. The timer runs a static copy of this file made here; nothing ever replaces it from the
    # network, so a new setup is always a new download someone chose to run.
    me = Path(os.path.abspath(sys.argv[0])) if sys.argv and sys.argv[0] else None
    from_copy = me is not None and me == Path(os.path.abspath(str(SCRIPT_COPY)))
    cfg = read_config()
    auto = bool(cfg.get("auto"))
    if not args.pubkey and not args.no_schedule and not args.quiet and not from_copy:
        say("To update later, download and run this setup again.")
    elif not args.no_schedule and not args.quiet and not from_copy and me is not None:
        say()
        say("Turning on automatic updates: a timer named \"" + UNIT + "\" checks unbotheredwarlords.github.io")
        say("once an hour and, while WoW is closed, replaces only the UW_Guild addon folder with the newest one.")
        say("Stop it any time: your app menu, Stop UW Guild addon automatic updates.")
        try:
            turn_on_updates(addons)
            auto = True
            say("Automatic updates: on.")
        except (Problem, OSError, subprocess.SubprocessError) as err:
            log("schedule failed: " + str(err))
            say("The addon is installed, but automatic updates couldn't be set up (" + str(err) + ").")
            say("Run this setup again later to update.")
    if auto and result not in ("newer", "kept"):
        try:
            mark_toc(addons, True)
        except OSError as err:
            log("couldn't mark the TOC: " + str(err))

    if result == "updated":
        say()
        say("Next: start WoW. A welcome window opens when you log in.")
        say("Not there? On the character screen, click AddOns, tick UW Guild (and Load out of date AddOns if it asks).")
    if not args.quiet and result != "newer":
        missing = missing_kit(addons)
        if missing:
            say()
            installed = "UW Guild is installed. " if result == "updated" else ""
            say(installed + "The guild also uses these, and you don't have them yet:")
            for name in missing:
                say("  " + KIT[name][0] + ": " + KIT[name][1])
            say("Get them here: https://unbotheredwarlords.github.io/addon")
    # Last on every path a person sees (Louis 22 Nov: all roads lead to Discord; 23 Nov: raids need it).
    if not args.quiet:
        say()
        say("Groups and events: our Discord, https://discord.gg/D5EZm3gAcZ")
    done(0)


if __name__ == "__main__":
    main()
