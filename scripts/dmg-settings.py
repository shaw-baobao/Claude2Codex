from pathlib import Path

# Loaded by dmgbuild with the path of the signed, universal app.
app = Path(defines["app"])
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/AppIcon.icns")
format = "UDZO"
background = "builtin-arrow"
window_rect = ((180, 180), (640, 280))
icon_locations = {app.name: (154, 118), "Applications": (486, 118)}
icon_size = 112
text_size = 13
