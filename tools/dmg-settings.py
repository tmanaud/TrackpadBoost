# Layout of the release DMG window, for dmgbuild (see build.sh release).
# dmgbuild writes the window's .DS_Store directly: no Finder scripting, no
# window opened while building. Defines: app (path to TrackpadBoost.app),
# background (tools/dmg-background.tiff, 640 × 400 pt at 1× and 2×).
app = defines["app"]  # noqa: F821 (provided by dmgbuild)

format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}

background = defines["background"]  # noqa: F821
window_rect = ((200, 120), (640, 428))  # 400 pt of background + the title bar
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

icon_size = 128
text_size = 13
# Centres of the icons, matching the arrow drawn in the background.
icon_locations = {"TrackpadBoost.app": (160, 188), "Applications": (480, 188)}
