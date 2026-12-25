import os

app_path = defines.get("app", "dist/OfflineCopy.app")
bg_path = defines.get("background", "Resources/dmg-background.tiff")
icon_path = defines.get("icon", os.path.join(app_path, "Contents", "Resources", "AppIcon.icns"))

format = "UDZO"
filesystem = "HFS+"
files = [app_path]
symlinks = {"Applications": "/Applications"}
if os.path.exists(icon_path):
    icon = icon_path
background = bg_path
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
window_rect = ((220, 220), (640, 400))
icon_size = 104
text_size = 13
icon_locations = {
    "OfflineCopy.app": (170, 200),
    "Applications": (470, 200),
}
