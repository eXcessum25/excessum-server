import json, os, re

H = os.path.expanduser("~")
RA = f"{H}/.config/retroarch"
for d in ("playlists", "saves", "states", "system", "thumbnails", "config"):
    os.makedirs(f"{RA}/{d}", exist_ok=True)

cfg = f"{RA}/retroarch.cfg"
if not os.path.exists(cfg):
    open(cfg, "w").write("""# Written by Hermes 2026-11-13. ROMs are on a READ-ONLY mount, so saves/states live here.
video_fullscreen = "true"
menu_driver = "ozone"
libretro_directory = "/usr/lib/libretro"
libretro_info_path = "/usr/share/libretro/info"
assets_directory = "/usr/share/retroarch/assets"
rgui_browser_directory = "/home/tv/ROMs"
savefile_directory = "%s/saves"
savestate_directory = "%s/states"
system_directory = "%s/system"
sort_savefiles_enable = "true"
sort_savestates_enable = "true"
quit_press_twice = "false"
config_save_on_exit = "true"
input_autodetect_enable = "true"
""" % (RA, RA, RA))

R = f"{H}/ROMs"
SYSTEMS = [
    ("Nintendo - Nintendo Entertainment System", f"{R}/NES Roms and Emulator", {".nes"},
     "/usr/lib/libretro/nestopia_libretro.so", "Nintendo - NES / Famicom (Nestopia UE)"),
    ("Nintendo - Super Nintendo Entertainment System", f"{R}/SNES Roms and Emulator/Super Nintendo Roms", None,
     "/usr/lib/libretro/snes9x_libretro.so", "Nintendo - SNES / SFC (Snes9x - Current)"),
    ("Nintendo - Nintendo 64", f"{R}/Nintendo  64 Roms + Emulator", {".z64", ".v64", ".n64"},
     "/usr/lib/libretro/mupen64plus_next_libretro.so", "Nintendo - Nintendo 64 (Mupen64Plus-Next)"),
]

def label(path):
    n = os.path.splitext(os.path.basename(path))[0] if os.path.splitext(path)[1].lower() in {".nes", ".z64", ".v64", ".n64"} else os.path.basename(path)
    return n.strip()

for name, root, exts, core, core_name in SYSTEMS:
    items, seen = [], set()
    for dp, dn, fn in os.walk(root):
        if "Emulator" in os.path.relpath(dp, root).split(os.sep)[0] and exts is not None:
            continue  # skip bundled Windows emulator folders
        for f in fn:
            p = os.path.join(dp, f)
            ext = os.path.splitext(f)[1].lower()
            if exts is not None:
                if ext not in exts:
                    continue
            else:  # SNES: extension-less, headered ROMs; skip saves and tiny files
                if ext in (".srm", ".txt", ".sav", ".bak") or os.path.getsize(p) < 128 * 1024:
                    continue
            items.append({"path": p, "label": label(p), "core_path": core, "core_name": core_name,
                          "crc32": "00000000|crc", "db_name": name + ".lpl"})
    items.sort(key=lambda i: i["label"].lower())
    pl = {"version": "1.5", "default_core_path": core, "default_core_name": core_name,
          "label_display_mode": 0, "right_thumbnail_mode": 0, "left_thumbnail_mode": 0,
          "thumbnail_match_mode": 0, "sort_mode": 0, "items": items}
    json.dump(pl, open(f"{RA}/playlists/{name}.lpl", "w"), indent=2)
    print(f"{len(items):5d}  {name}")
