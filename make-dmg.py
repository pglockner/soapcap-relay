# /// script
# requires-python = ">=3.12"
# dependencies = ["ds_store==1.3.4", "mac_alias==2.2.4"]
# ///
"""Makes the disk image an app is installed from, without opening a Finder window.

    uv run make-dmg.py APP.app BACKGROUND.tiff OUTPUT.dmg

The volume takes the app's name. Its window shows the app, a link to Applications
and the background picture. The image is compressed and not signed: sign it,
have Apple notarize it and staple the ticket before handing it out.
"""

import os
import plistlib
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from ds_store import DSStore
from mac_alias import Alias

# Window layout, in points. The background pictures are drawn to these numbers.
WINDOW = (660, 380)
TITLE_BAR = 32  # macOS 26 and later
ICON_SIZE = 128
APP_AT = (170, 205)  # centers of the two icons
APPLICATIONS_AT = (490, 205)


def run(*command):
    done = subprocess.run(command, capture_output=True)
    if done.returncode:
        sys.exit(f"make-dmg: {' '.join(command[:2])} failed: {done.stderr.decode(errors='replace').strip()}")
    return done.stdout


def write_layout(volume, app_name):
    """Writes the volume's .DS_Store: the window, the background and where the icons sit."""
    window = {
        "WindowBounds": f"{{{{200, 120}}, {{{WINDOW[0]}, {WINDOW[1] + TITLE_BAR}}}}}",
        "ShowSidebar": False,
        "ContainerShowSidebar": False,
        "ShowToolbar": False,
        "ShowStatusBar": False,
        "ShowPathbar": False,
        "ShowTabView": False,
        "PreviewPaneVisibility": False,
        "SidebarWidth": 0,
    }
    icons = {
        "viewOptionsVersion": 1,
        "backgroundType": 2,  # a picture
        "backgroundImageAlias": Alias.for_file(str(volume / ".background.tiff")).to_bytes(),
        "backgroundColorRed": 1.0,
        "backgroundColorGreen": 1.0,
        "backgroundColorBlue": 1.0,
        "iconSize": float(ICON_SIZE),
        "textSize": 13.0,
        "labelOnBottom": True,
        "arrangeBy": "none",
        "gridOffsetX": 0.0,
        "gridOffsetY": 0.0,
        "gridSpacing": 100.0,
        "showIconPreview": True,
        "showItemInfo": False,
        "scrollPositionX": 0.0,
        "scrollPositionY": 0.0,
    }
    with DSStore.open(str(volume / ".DS_Store"), "w+") as store:
        store["."]["vSrn"] = ("long", 1)
        store["."]["bwsp"] = window
        store["."]["icvp"] = icons
        store["."]["icvl"] = (b"type", b"icnv")  # open as icons
        store[app_name]["Iloc"] = APP_AT
        store["Applications"]["Iloc"] = APPLICATIONS_AT


def detach(device):
    for attempt in range(5):
        if subprocess.run(["hdiutil", "detach", device], capture_output=True).returncode == 0:
            return
        time.sleep(attempt + 1)  # something is still reading it, Spotlight perhaps
    # Not left mounted, but not trusted either: no image is made.
    subprocess.run(["hdiutil", "detach", "-force", device], capture_output=True)
    sys.exit(f"make-dmg: {device} would not detach")


def main():
    if len(sys.argv) != 4:
        sys.exit("usage: make-dmg.py APP.app BACKGROUND.tiff OUTPUT.dmg")
    app, background, output = (Path(a).resolve() for a in sys.argv[1:])
    if app.suffix != ".app" or not (app / "Contents/Info.plist").is_file():
        sys.exit(f"make-dmg: {app} is not an app")
    if not background.is_file():
        sys.exit(f"make-dmg: no background at {background}")
    name = app.stem
    # A second volume of the same name would be mounted under another path, and the background's alias would record it.
    volume = Path("/Volumes") / name
    if os.path.lexists(volume):
        sys.exit(f"make-dmg: a volume named {name} is mounted: eject it first")

    with tempfile.TemporaryDirectory() as work:
        writable = Path(work) / "writable.dmg"
        size = sum(f.lstat().st_size for f in app.rglob("*")) // 1_000_000 + 40
        run("hdiutil", "create", "-size", f"{size}m", "-fs", "HFS+", "-volname", name, str(writable))
        attached = plistlib.loads(run("hdiutil", "attach", "-nobrowse", "-noautoopen", "-plist", str(writable)))
        entities = attached["system-entities"]
        # The whole disk, /dev/disk9 rather than /dev/disk9s1: there whether or not anything was mounted.
        device = min((e["dev-entry"] for e in entities), key=len)
        try:
            # Another volume of the name, mounted since the look above, would have pushed this one aside.
            mount = next((Path(e["mount-point"]) for e in entities if "mount-point" in e), None)
            if mount != volume:
                sys.exit(f"make-dmg: expected the new volume at {volume}, got {mount or 'no mount point'}: "
                         "eject what is in the way and run again")
            run("ditto", str(app), str(mount / app.name))
            os.symlink("/Applications", mount / "Applications")
            shutil.copyfile(background, mount / ".background.tiff")
            write_layout(mount, app.name)
            shutil.rmtree(mount / ".fseventsd", ignore_errors=True)  # the system's notes on this mount
            os.sync()
        finally:
            detach(device)
        run("hdiutil", "convert", str(writable), "-format", "ULFO", "-ov", "-o", str(output))
    print(output)


if __name__ == "__main__":
    main()
