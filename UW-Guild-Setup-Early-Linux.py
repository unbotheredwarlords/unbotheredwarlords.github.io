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
# --put-back (your last copied folder back), --addons <folder> (skip the search), --no-schedule (install once, set up nothing),
# --test-run (tests only: needs --addons, --state-dir and --source, sets up nothing).
from __future__ import annotations

import argparse
import base64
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
# The site's signing key, the same one UW-Guild-Setup.cmd pins (public half; the private half lives only on the officer
# PC, where the site is published). version.json.sig = base64 RSA PKCS#1 v1.5 SHA-256 signature over version.json's
# exact bytes, and version.json pins the zip's SHA-256, so a push to the site repo without that key can't reach any
# install. Empty would mean hash checks only, and no timer.
PUBKEY = "<RSAKeyValue><Modulus>vKrTz422+MtsdZWaacw7a9rs22gmMvEOKfyaUnFdWLeoJJL2RaKEiOAvAIfu5l08HZADSBEd3m/tdIPqOYalv9NVo6ThuqOSVJgbHvK5PHCTmIbCIxt6q3miXHsL0OL8wAL8rEOwXUaux5tnyiehij7ZZXhycVh0AkBNGRVaUnc+C5eS15Ku7kbDrX9a9RTvWUeoUF4kxboAVQQ7hnRx+ArqZNMnFDnKbwJrTYwoa1se42hr+4mbZoONzoYauHPleqAI102ysNb/TllJwO7G0hlHCU6j0PoW5Vt1yHjK2u5h01xf+O/tJ7y4gbdSX7pyo1muRUwEKf1+i04TfocVMVYWCM2fiaRj5CZezNl88QxceyCyvXCDClavTWYHmjWx6Ces/V/B1ejfRBJL4xQaeKVCablvnT7JaQCtRnJDuRWmZbrHodSnXO7EVj/SRtOa2fNko6xCjuR7Fz6IRZAThGE91vLRmGp9ybwfUzBvTiuPpm8RhG1dlU+vTrOJSEPx</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>"
VERSION_RX = re.compile(r"^(\d{4})\.(\d{2})\.(\d{2})(?:\.(\d{4}))?-([0-9a-f]{7})$")
# A Forever client in the process list. Under Wine its command line is the Windows path (C:\...\_forever_\Wow.exe).
GAME_RX = re.compile(rb"[\\/]_forever_[\\/][^\\/\x00]*\.exe", re.IGNORECASE)

args: argparse.Namespace
STATE: Path
LOG: Path
CONFIG: Path
SCRIPT_COPY: Path
HOME = Path.home()
UNIT_DIR = Path(os.environ.get("XDG_CONFIG_HOME") or HOME / ".config") / "systemd" / "user"
MENU_DIR = Path(os.environ.get("XDG_DATA_HOME") or HOME / ".local" / "share") / "applications"
MENU = {"uw-guild-update.desktop": ("Update UW Guild addon now", "Check for a new UW_Guild and install it now", ""),
        "uw-guild-stop.desktop": ("Stop UW Guild addon automatic updates",
                                  "Stop updating UW_Guild automatically (the addon stays)", " --remove")}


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


def missing_kit(addons: Path) -> list[str]:
    out = []
    for name in KIT:
        if (addons / name).is_dir():
            continue
        if name == "OpenMap" and (addons / "Leatrix_Maps").is_dir():
            continue
        out.append(name)
    return out


def done(code: int) -> None:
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
    mark = "## X-UW-Updater: " + datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%d")
    out, placed = [], not on
    for line in toc.read_text(encoding="utf-8").splitlines():
        if re.match(r"^\s*##\s*X-UW-Updater\s*:", line):
            continue
        out.append(line)
        if not placed and re.match(r"^\s*##\s*Version\s*:", line):
            out.append(mark)
            placed = True
    if not placed:
        out.insert(0, mark)
    toc.write_text("\n".join(out) + "\n", encoding="utf-8")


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


def own_files(here: Path, known: dict[str, set[str]]) -> list[str]:
    """The files in an installed UW_Guild that no version of ours ever held: edited by the member, or added."""
    mine = []
    for rel in files_in(here):
        if rel.rsplit("/", 1)[-1].lower() in JUNK:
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
    stage = addons.parent / (ADDON + ".uw-new")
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


def keep_mine(mine: list[str]) -> bool:
    """Whether the member's own files stay. Keeping them is the answer to everything but a clear no."""
    if args.use_guild:
        return False
    if args.quiet:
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
    if re.match(r"^[a-z]+://", src):
        raise Problem("only https:// sources are allowed, not " + src)
    return (Path(src) / name).read_bytes()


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


def update(addons: Path) -> str:
    """'updated', 'current', 'newer' or 'kept' (the member's own changes stay). Raises Problem with a reason when it
    can't."""
    STATE.mkdir(parents=True, exist_ok=True)
    finish_cut_swap(addons)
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

    here = addons / ADDON
    have = toc_version(here / (ADDON + ".toc"))
    if have == want and not args.use_guild:
        return "current"
    if version_key(have) > version_key(want):
        return "newer"

    if here.is_symlink():
        raise Problem("AddOns/" + ADDON + " is a link to another folder; replace it by hand")
    copy_first, known, there = False, {}, here.exists()
    if here.exists():
        known = known_files(info)
        mine = own_files(here, known) if known else []
        if mine and keep_mine(mine):
            log("kept " + (have or "?") + ", waiting with " + want + ": " + names(mine))
            return "kept"
        copy_first = bool(mine) or not known     # no list to compare with: copy everything, so nothing can be lost

    data = fetch(ADDON + ".zip")
    if len(data) != size:
        raise Problem(f"the download is {len(data)} bytes, version.json says {size}")
    if hashlib.sha256(data).hexdigest() != sha:
        raise Problem("the download's SHA-256 doesn't match version.json")

    interface = addons.parent
    stage = interface / (ADDON + ".uw-new")        # outside AddOns, same disk: the swap is two renames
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
    if copy_first and files_in(here):
        try:
            args.saved = str(save_copy(here, have, "" if known else "-whole"))
        except Problem:
            safe_remove(stage)
            raise
        log("copied the folder to " + args.saved)
    swap_in(addons, stage)
    if known:
        drop_whole_copies(known)
    return "updated"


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


def schedule() -> None:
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
    for name, (title, what, extra) in MENU.items():
        (MENU_DIR / name).write_text(
            "[Desktop Entry]\nType=Application\nName=" + title + "\nComment=" + what + "\nExec=" + run
            + " --from-menu" + extra + "\nTerminal=true\nIcon=applications-games\nCategories=Game;\n", encoding="utf-8")


def unschedule() -> None:
    if shutil.which("systemctl"):
        try:
            systemctl("disable", "--now", UNIT + ".timer")
        except (Problem, OSError, subprocess.SubprocessError):
            pass
    for f in (UNIT_DIR / (UNIT + ".timer"), UNIT_DIR / (UNIT + ".service"), *(MENU_DIR / n for n in MENU)):
        try:
            f.unlink()
        except OSError:
            pass
    if shutil.which("systemctl"):
        try:
            systemctl("daemon-reload")
        except (Problem, OSError, subprocess.SubprocessError):
            pass


# --- Main ---------------------------------------------------------------------------------------------------------

def main(argv: list[str] | None = None) -> None:
    global args, STATE, LOG, CONFIG, SCRIPT_COPY
    ap = argparse.ArgumentParser(description="Install UW_Guild for WoW Forever on Linux and keep it up to date.")
    ap.add_argument("--quiet", action="store_true")
    ap.add_argument("--remove", action="store_true")
    ap.add_argument("--no-schedule", action="store_true")
    ap.add_argument("--use-guild", action="store_true", help="the guild's UW_Guild, not your changed one (yours is copied)")
    ap.add_argument("--put-back", action="store_true", help="your last copied UW_Guild folder back")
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
    STATE = Path(args.state_dir).expanduser() if args.state_dir else data_home / "uw-guild"
    LOG, CONFIG, SCRIPT_COPY = STATE / "update.log", STATE / "config.json", STATE / "uw-update.py"

    say("UW Guild addon setup")
    say()
    if not args.test_run and hasattr(os, "geteuid") and os.geteuid() == 0:
        fail("Run this without sudo: it only changes your own files (WoW's AddOns folder and your own timer).")
    if args.remove:
        cfg = read_config()
        if cfg.get("addons"):
            try:
                mark_toc(Path(cfg["addons"]), False)
            except OSError:
                pass
        if not args.test_run:
            unschedule()
        for f in (SCRIPT_COPY, CONFIG, STATE / "version.json"):
            try:
                f.unlink()
            except OSError:
                pass
        log("automatic updates removed")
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
        result = update(addons)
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
            STATE.mkdir(parents=True, exist_ok=True)
            SCRIPT_COPY.write_bytes(me.read_bytes())
            schedule()
            CONFIG.write_text(json.dumps({"addons": str(addons), "auto": True}, indent=2) + "\n", encoding="utf-8")
            auto = True
            log("automatic updates on")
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
