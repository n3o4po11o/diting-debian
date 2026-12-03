#!/usr/bin/env python3
"""Under-display fingerprint (FOD) guide and illumination overlay for Xiaomi diting."""

import argparse
import re
import signal
import subprocess
import sys

import gi

gi.require_version("Gtk", "3.0")
gi.require_version("Gdk", "3.0")
from gi.repository import Gdk, Gio, GLib, Gtk  # noqa: E402

try:
    gi.require_version("GtkLayerShell", "0.1")
    from gi.repository import GtkLayerShell  # noqa: E402
except (ValueError, ImportError):
    GtkLayerShell = None

# Physical display 1220x2712; FOD sensor center (610, 2444), radius 114px
# (from stock DTBO fts,fod-lx/ly and OLED DDIC LHBM 88 01 02 62 09 8c)
PHYS_W = 1220.0
PHYS_H = 2712.0
FOD_PHYS_X = 610.0
FOD_PHYS_Y = 2444.0
FOD_PHYS_R = 114.0

CSS = b"""
window.fod-win {
    background-color: transparent;
}
.fod-circle {
    background-color: rgba(255, 255, 255, 0.22);
    border: 3px solid rgba(0, 199, 255, 0.9);
    border-radius: 9999px;
}
.fod-label {
    background-color: rgba(20, 25, 35, 0.85);
    color: #ffffff;
    border-radius: 8px;
    padding: 4px 12px;
    font-weight: bold;
    font-size: 13pt;
}
"""


def query_kscreen_geometry():
    """Return (w, h, rotation) from kscreen-doctor -o, or None on failure.

    kscreen Rotation values: 1=0°, 2=90° CCW, 4=180°, 8=90° CW.
    """
    try:
        out = subprocess.check_output(
            ["kscreen-doctor", "-o"],
            stderr=subprocess.DEVNULL,
            text=True,
            timeout=1.0,
        )
    except (OSError, subprocess.SubprocessError):
        return None
    # Strip ANSI color escape sequences
    clean = re.sub(r"\x1b\[[0-9;]*m", "", out)
    geo_m = re.search(r"Geometry:\s*-?\d+,-?\d+\s+(\d+)x(\d+)", clean)
    rot_m = re.search(r"Rotation:\s*(\d+)", clean)
    if not geo_m:
        return None
    w = float(geo_m.group(1))
    h = float(geo_m.group(2))
    rot = int(rot_m.group(1)) if rot_m else (1 if h >= w else 2)
    return w, h, rot


def compute_logical_fod(screen):
    ks = query_kscreen_geometry()
    if ks is not None:
        w, h, rot = ks
    else:
        display = screen.get_display()
        mon = display.get_primary_monitor() or display.get_monitor(0)
        if mon is not None:
            geo = mon.get_geometry()
            w, h = float(geo.width), float(geo.height)
        else:
            w, h = float(screen.get_width()), float(screen.get_height())
        rot = 1 if h >= w else 2

    scale = PHYS_W / max(min(w, h), 1.0)
    if rot == 1:
        px, py = FOD_PHYS_X, FOD_PHYS_Y
    elif rot == 2:
        # 90° CCW: physical bottom (y=2712) moves to screen right
        px, py = FOD_PHYS_Y, PHYS_W - FOD_PHYS_X
    elif rot == 4:
        # 180° inverted portrait
        px, py = PHYS_W - FOD_PHYS_X, PHYS_H - FOD_PHYS_Y
    elif rot == 8:
        # 90° CW: physical bottom (y=2712) moves to screen left
        px, py = PHYS_H - FOD_PHYS_Y, FOD_PHYS_X
    else:
        if h >= w:
            px, py = FOD_PHYS_X, FOD_PHYS_Y
        else:
            px, py = FOD_PHYS_Y, PHYS_W - FOD_PHYS_X

    return px / scale, py / scale, FOD_PHYS_R / scale, rot, w, h


class FodOverlayWindow(Gtk.Window):
    def __init__(self):
        super().__init__(type=Gtk.WindowType.TOPLEVEL)
        self.set_title("diting-fod-overlay")
        self.set_decorated(False)
        self.set_skip_taskbar_hint(True)
        self.set_skip_pager_hint(True)
        self.set_accept_focus(False)
        self.set_focus_on_map(False)
        self.set_keep_above(True)
        self.set_app_paintable(True)
        self.get_style_context().add_class("fod-win")

        screen = self.get_screen()
        visual = screen.get_rgba_visual()
        if visual is not None:
            self.set_visual(visual)

        provider = Gtk.CssProvider()
        provider.load_from_data(CSS)
        Gtk.StyleContext.add_provider_for_screen(
            screen, provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
        )

        box = Gtk.Box(orientation=Gtk.Orientation.VERTICAL, spacing=8)
        box.set_halign(Gtk.Align.CENTER)
        self.add(box)

        self.label = Gtk.Label(label="指纹识别区")
        self.label.get_style_context().add_class("fod-label")
        self.label.set_halign(Gtk.Align.CENTER)
        box.pack_start(self.label, False, False, 0)

        self.circle = Gtk.EventBox()
        self.circle.set_visible_window(True)
        self.circle.set_halign(Gtk.Align.CENTER)
        self.circle.get_style_context().add_class("fod-circle")
        box.pack_start(self.circle, False, False, 0)

        self.use_layer_shell = GtkLayerShell is not None and GtkLayerShell.is_supported()
        if self.use_layer_shell:
            GtkLayerShell.init_for_window(self)
            GtkLayerShell.set_namespace(self, "diting-fod-overlay")
            GtkLayerShell.set_layer(self, GtkLayerShell.Layer.OVERLAY)
            GtkLayerShell.set_exclusive_zone(self, -1)
            GtkLayerShell.set_keyboard_mode(self, GtkLayerShell.KeyboardMode.NONE)
            GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.TOP, True)
            GtkLayerShell.set_anchor(self, GtkLayerShell.Edge.LEFT, True)

        self.update_position()
        screen.connect("size-changed", self.on_screen_changed)
        screen.connect("monitors-changed", self.on_screen_changed)
        self.connect("realize", self.on_realize)

    def on_screen_changed(self, *_args):
        self.update_position()

    def update_position(self):
        screen = self.get_screen()
        cx, cy, r, rot, w, h = compute_logical_fod(screen)
        diam = max(40, int(round(r * 2.0)))
        self.circle.set_size_request(diam, diam)
        if self.use_layer_shell:
            nat_h = max(self.label.get_preferred_size()[1].height, 30) + 8
            left = max(0, int(round(cx - r)))
            top = max(0, int(round(cy - r - nat_h)))
            GtkLayerShell.set_margin(self, GtkLayerShell.Edge.LEFT, left)
            GtkLayerShell.set_margin(self, GtkLayerShell.Edge.TOP, top)
            self.queue_resize()
            print(
                f"FOD overlay pos: rot={rot} screen={int(w)}x{int(h)} "
                f"center=({cx:.1f},{cy:.1f}) r={r:.1f} margin=({left},{top})",
                flush=True,
            )

    def on_realize(self, _widget):
        gdk_win = self.get_window()
        if gdk_win is not None and hasattr(gdk_win, "set_pass_through"):
            gdk_win.set_pass_through(True)

    def show_overlay(self):
        self.update_position()
        if not self.use_layer_shell:
            self.fullscreen()
        self.show_all()

    def hide_overlay(self):
        self.hide()


def is_screen_locked():
    try:
        sbus = Gio.bus_get_sync(Gio.BusType.SESSION, None)
        res = sbus.call_sync(
            "org.freedesktop.ScreenSaver",
            "/ScreenSaver",
            "org.freedesktop.ScreenSaver",
            "GetActive",
            None,
            GLib.VariantType("(b)"),
            Gio.DBusCallFlags.NONE,
            500,
            None,
        )
        return bool(res.unpack()[0])
    except GLib.Error:
        return False


def watch_fprintd(win):
    bus = Gio.bus_get_sync(Gio.BusType.SYSTEM, None)
    win._bus = bus

    def set_needed(needed):
        if needed and is_screen_locked():
            print("FOD overlay finger-needed=True (ignored on lockscreen)", flush=True)
            GLib.idle_add(win.hide_overlay)
            return
        print(f"FOD overlay finger-needed={needed}", flush=True)
        GLib.idle_add(win.show_overlay if needed else win.hide_overlay)

    def on_props_changed(_conn, _sender, _path, _iface, _signal, params):
        iface_name, changed, _invalidated = params.unpack()
        if iface_name == "net.reactivated.Fprint.Device" and "finger-needed" in changed:
            set_needed(bool(changed["finger-needed"]))

    def on_name_owner_changed(_conn, _sender, _path, _iface, _signal, params):
        name, _old, new = params.unpack()
        if name == "net.reactivated.Fprint" and not new:
            set_needed(False)

    bus.signal_subscribe(
        "net.reactivated.Fprint",
        "org.freedesktop.DBus.Properties",
        "PropertiesChanged",
        None,
        "net.reactivated.Fprint.Device",
        Gio.DBusSignalFlags.NONE,
        on_props_changed,
    )
    bus.signal_subscribe(
        "org.freedesktop.DBus",
        "org.freedesktop.DBus",
        "NameOwnerChanged",
        "/org/freedesktop/DBus",
        "net.reactivated.Fprint",
        Gio.DBusSignalFlags.NONE,
        on_name_owner_changed,
    )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--show", action="store_true", help="Show FOD overlay immediately")
    args = parser.parse_args()

    win = FodOverlayWindow()
    signal.signal(signal.SIGINT, lambda *_: Gtk.main_quit())
    signal.signal(signal.SIGTERM, lambda *_: Gtk.main_quit())

    if args.show:
        win.show_overlay()
    else:
        watch_fprintd(win)

    Gtk.main()
    return 0


if __name__ == "__main__":
    sys.exit(main())
