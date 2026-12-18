"""Finder layout for the release disk image. Evaluated by dmgbuild."""
import os

application = defines["app"]
files = [application]
symlinks = {"Applications": "/Applications"}
format = "UDZO"
icon = os.path.join(application, "Contents", "Resources", "AppIcon.icns")
background = defines["background"]
window_rect = ((180, 160), (640, 376))
icon_locations = {os.path.basename(application): (163, 187), "Applications": (477, 187)}
icon_size = 110
text_size = 14
show_status_bar = False
show_toolbar = False
default_view = "icon-view"
