import os, shutil

H = os.path.expanduser("~")
R = f"{H}/ROMs"
E = f"{H}/ES-DE/ROMs"
os.makedirs(E, exist_ok=True)

def link(src, dst):
    if os.path.lexists(dst):
        os.remove(dst) if os.path.islink(dst) else None
    os.symlink(src, dst)

# NES / N64: ES-DE wants system-named folders. Point them at the game folders (read-only originals untouched).
nes_src = f"{R}/NES Roms and Emulator/NESRen"
n64_root = f"{R}/Nintendo  64 Roms + Emulator"
n64_dirs = [d for d in sorted(os.listdir(n64_root)) if os.path.isdir(f"{n64_root}/{d}") and "emulator" not in d.lower()]
link(nes_src, f"{E}/nes")
print("nes ->", nes_src)

os.makedirs(f"{E}/n64", exist_ok=True)
n = 0
for d in n64_dirs:
    for f in sorted(os.listdir(f"{n64_root}/{d}")):
        if os.path.splitext(f)[1].lower() in (".z64", ".v64", ".n64"):
            link(f"{n64_root}/{d}/{f}", f"{E}/n64/{f}"); n += 1
print("n64 files linked:", n, "from", n64_dirs)

# SNES: the ROMs have no file extension, so ES-DE would ignore them. Link each with a .smc name.
snes_src = f"{R}/SNES Roms and Emulator/Super Nintendo Roms"
sd = f"{E}/snes"
shutil.rmtree(sd, ignore_errors=True)
os.makedirs(sd)
n = 0
for f in sorted(os.listdir(snes_src)):
    p = f"{snes_src}/{f}"
    if not os.path.isfile(p) or os.path.splitext(f)[1].lower() in (".srm", ".txt", ".sav", ".bak") or os.path.getsize(p) < 128 * 1024:
        continue
    os.symlink(p, f"{sd}/{f}.smc"); n += 1
print("snes files linked:", n)

# PlayStation folder placeholder for later
os.makedirs(f"{E}/psx", exist_ok=True)

# Settings: point ES-DE at this ROM dir, start fullscreen.
os.makedirs(f"{H}/ES-DE/settings", exist_ok=True)
sp = f"{H}/ES-DE/settings/es_settings.xml"
if not os.path.exists(sp):
    open(sp, "w").write(f'<?xml version="1.0"?>\n<string name="ROMDirectory" value="{E}" />\n<string name="MediaDirectory" value="{H}/ES-DE/downloaded_media" />\n')
print(open(sp).read())
for s in ("nes", "snes", "n64"):
    print(s, len(os.listdir(f"{E}/{s}")) if os.path.isdir(f"{E}/{s}") else "link")
