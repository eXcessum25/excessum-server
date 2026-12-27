#!/usr/bin/env python3
# Bedroom media-box launcher: a controller-driven, large-text menu that runs
# directly on the Pi's KMS/DRM (same display path Moonlight uses, via SDL's
# kmsdrm driver -- no X11, no compositor).
#
# It is the "shell": it owns tty1/the display whenever nothing else runs.
# Picking an app starts that app's systemd service, which has
# `Conflicts=menu.service`, so systemd stops this menu (we exit on SIGTERM,
# releasing the display) and starts the app. When the app quits its
# `ExecStopPost` runs `tvbox menu`, bringing us back.
#
#   Jellyfin / Gaming / YouTube / TV   -> tvbox <app>  (takes over the display)
#   Radio                              -> tvbox radio  (the TV app, opened on its Radio tab)
#   Sleep                              -> tvbox sleep30|60|120  (timer: stop + TV standby)
#
# Controller: D-pad / left-stick = move, A = select, B = back.
# Keyboard fallback (e.g. a CEC TV remote): arrows, Enter, Esc/Backspace.
#
# The pad is read DIRECTLY from its evdev node in a background thread, NOT through
# SDL/pygame: under kmsdrm in a systemd service SDL's joystick layer never opens
# the gamepad (it finds only the pad's keyboard/mouse companion nodes), so the
# controller is invisible to pygame here. Raw evdev is how the other apps on this
# box (couchfin-pad, cage-exit-watch) read the pad reliably.

import os, sys, signal, subprocess, struct, time, threading, queue

os.environ.setdefault("SDL_VIDEODRIVER", "kmsdrm")
os.environ.setdefault("SDL_AUDIODRIVER", "dummy")  # the menu makes no sound; don't grab the audio device

import pygame

TVBOX = "/usr/local/sbin/tvbox"
FONT_CANDIDATES = [
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
    "/usr/share/fonts/truetype/noto/NotoSans-Bold.ttf",
]

# Palette (dark, high-contrast, readable across a room).
BG_TOP    = (14, 17, 28)
BG_BOTTOM = (24, 30, 48)
FG        = (235, 238, 245)
DIM       = (140, 148, 168)
ACCENT    = (94, 170, 255)
SEL_BG    = (94, 170, 255)
SEL_FG    = (10, 14, 24)


# ---- direct evdev gamepad reader --------------------------------------------
EV_KEY, EV_ABS = 0x01, 0x03
BTN_SOUTH, BTN_EAST = 304, 305          # A, B
ABS_HAT0Y, ABS_Y = 0x11, 0x01           # d-pad vertical, left-stick vertical
_FMT = "llHHi"
_SZ = struct.calcsize(_FMT)
_STICK = 16000                          # left-stick deadzone (range ~-32768..32767)


def _find_pad_node():
    """Path of the Xbox pad's gamepad evdev node (the one with a 'js' handler)."""
    name = None
    try:
        for line in open("/proc/bus/input/devices"):
            line = line.rstrip("\n")
            if line.startswith("N: Name="):
                name = line.split("=", 1)[1].strip('"').lower()
            elif line.startswith("H: Handlers=") and name and "xbox" in name and " js" in line + " ":
                for h in line.split("=", 1)[1].split():
                    if h.startswith("event"):
                        return "/dev/input/" + h
            elif line == "":
                name = None
    except Exception:
        pass
    return None


class PadReader(threading.Thread):
    """Reads the pad in the background, pushing 'up'/'down'/'select'/'back' actions.
    Re-opens the device whenever it goes away (the Xbox pad sleeps/wakes), so the
    menu never permanently loses the controller."""
    def __init__(self):
        super().__init__(daemon=True)
        self.q = queue.Queue()

    def run(self):
        last_y = 0
        while True:
            path = _find_pad_node()
            if not path:
                time.sleep(1.0); continue
            try:
                f = open(path, "rb", 0)
            except Exception:
                time.sleep(1.0); continue
            last_y = 0
            try:
                while True:
                    data = f.read(_SZ)
                    if not data or len(data) < _SZ:
                        break
                    _s, _us, etype, code, value = struct.unpack(_FMT, data)
                    if etype == EV_KEY and value == 1:
                        if code == BTN_SOUTH:   self.q.put("select")
                        elif code == BTN_EAST:  self.q.put("back")
                    elif etype == EV_ABS:
                        if code == ABS_HAT0Y:
                            if value < 0:   self.q.put("up")
                            elif value > 0: self.q.put("down")
                        elif code == ABS_Y:
                            ny = -1 if value < -_STICK else (1 if value > _STICK else 0)
                            if ny != last_y:
                                last_y = ny
                                if ny < 0:   self.q.put("up")
                                elif ny > 0: self.q.put("down")
            except Exception:
                pass
            finally:
                try: f.close()
                except Exception: pass
            time.sleep(0.5)   # device went away; look for it again


class Menu:
    def __init__(self):
        pygame.init()
        pygame.mouse.set_visible(False)
        try:
            self.screen = pygame.display.set_mode((1920, 1080), pygame.FULLSCREEN)
        except pygame.error:
            self.screen = pygame.display.set_mode((0, 0), pygame.FULLSCREEN)
        self.w, self.h = self.screen.get_size()
        self.clock = pygame.time.Clock()
        self._init_fonts()
        self.bg = self._make_bg()

        self.pad = PadReader(); self.pad.start()

        self.launching = None  # label shown while a display app starts
        self.screen_name = "main"
        self.sel = 0
        self.build_items()

    def _init_fonts(self):
        path = next((p for p in FONT_CANDIDATES if os.path.exists(p)), None)
        mk = lambda sz: pygame.font.Font(path, sz) if path else pygame.font.SysFont(None, sz)
        self.f_title = mk(int(self.h * 0.085))
        self.f_item  = mk(int(self.h * 0.060))
        self.f_hint  = mk(int(self.h * 0.030))

    def _make_bg(self):
        bg = pygame.Surface((self.w, self.h))
        for y in range(self.h):
            t = y / max(1, self.h - 1)
            c = tuple(int(BG_TOP[i] + (BG_BOTTOM[i] - BG_TOP[i]) * t) for i in range(3))
            pygame.draw.line(bg, c, (0, y), (self.w, y))
        return bg

    # ---- menu contents -------------------------------------------------
    def build_items(self):
        if self.screen_name == "main":
            self.title = "Bedroom"
            self.items = [
                ("Jellyfin", ("launch", "jellyfin")),
                ("Gaming",   ("launch", "moonlight")),
                ("YouTube",  ("launch", "vacuumtube")),
                ("TV",       ("launch", "tv")),
                ("Radio",    ("launch", "radio")),
                ("Sleep",    ("goto", "sleep")),
            ]
        elif self.screen_name == "sleep":
            self.title = "Sleep timer"
            self.items = [
                ("30 minutes",   ("sleep", "sleep30")),
                ("60 minutes",   ("sleep", "sleep60")),
                ("120 minutes",  ("sleep", "sleep120")),
                ("Cancel timer", ("sleep", "sleepcancel")),
                ("Back",         ("back", None)),
            ]
        self.sel = min(self.sel, len(self.items) - 1)

    def goto(self, name):
        self.screen_name = name
        self.sel = 0
        self.build_items()

    # ---- actions -------------------------------------------------------
    def activate(self):
        _label, (action, arg) = self.items[self.sel]
        if action == "launch":
            self.launching = self.items[self.sel][0]
            self.draw()
            subprocess.Popen(["sudo", TVBOX, arg])  # Conflicts= stops us; we exit on SIGTERM
        elif action == "goto":
            self.goto(arg)
        elif action == "back":
            self.goto("main")
        elif action == "sleep":
            subprocess.Popen(["sudo", TVBOX, arg])
            self.goto("main")

    # ---- input ---------------------------------------------------------
    def move(self, d):
        self.sel = (self.sel + d) % len(self.items)

    def back_or_main(self):
        if self.screen_name != "main":
            self.goto("main")

    def do_action(self, a):
        if a == "up":       self.move(-1)
        elif a == "down":   self.move(1)
        elif a == "select": self.activate()
        elif a == "back":   self.back_or_main()

    def handle_key(self, e):
        if e.type == pygame.KEYDOWN:
            if e.key in (pygame.K_UP, pygame.K_k):               self.move(-1)
            elif e.key in (pygame.K_DOWN, pygame.K_j):           self.move(1)
            elif e.key in (pygame.K_RETURN, pygame.K_KP_ENTER):  self.activate()
            elif e.key in (pygame.K_ESCAPE, pygame.K_BACKSPACE): self.back_or_main()

    # ---- drawing -------------------------------------------------------
    def draw(self):
        s = self.screen
        s.blit(self.bg, (0, 0))
        s.blit(self.f_title.render(self.title, True, ACCENT), (int(self.w * 0.10), int(self.h * 0.10)))

        top, row, left = int(self.h * 0.30), int(self.h * 0.095), int(self.w * 0.10)
        for i, (label, _) in enumerate(self.items):
            y = top + i * row
            if i == self.sel:
                pad = int(self.h * 0.012)
                rect = pygame.Rect(left - pad * 2, y - pad, int(self.w * 0.80), row - pad)
                pygame.draw.rect(s, SEL_BG, rect, border_radius=14)
                col = SEL_FG
            else:
                col = FG
            s.blit(self.f_item.render(label, True, col), (left, y))

        if self.launching:
            self._center("Launching " + self.launching + "\u2026")
        hint = "A  select      B  back" if self.screen_name != "main" else "A  select"
        s.blit(self.f_hint.render(hint, True, DIM), (left, int(self.h * 0.93)))
        pygame.display.flip()

    def _center(self, msg):
        t = self.f_item.render(msg, True, FG)
        r = t.get_rect(center=(self.w // 2, int(self.h * 0.5)))
        pygame.draw.rect(self.screen, BG_TOP, r.inflate(80, 40))
        self.screen.blit(t, r)
        pygame.display.flip()

    # ---- loop ----------------------------------------------------------
    def run(self):
        while True:
            for e in pygame.event.get():
                if e.type == pygame.QUIT:
                    return
                self.handle_key(e)
            try:
                while True:
                    self.do_action(self.pad.q.get_nowait())
            except queue.Empty:
                pass
            self.draw()
            self.clock.tick(30)


def main():
    m = Menu()
    def term(_s, _f):
        try: pygame.quit()
        finally: sys.exit(0)
    signal.signal(signal.SIGTERM, term)
    signal.signal(signal.SIGINT, term)
    m.run()


if __name__ == "__main__":
    main()
