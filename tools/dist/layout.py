"""Finder layout for dmgbuild. Coordinates are in points."""
from pathlib import Path
stage = Path(defines["stage"])
app = stage / "SingBar.app"
files = [str(app)]
symlinks = {"Applications":"/Applications"}
icon_locations = {"SingBar.app": (144, 177), "Applications": (456, 177)}
icon = str(app / "Contents/Resources/SingBar.icns")
icon_size = 104
text_size = 14
background = str(stage / "install.png")
window_rect = ((220,160), (600,354))
format = "UDZO"
filesystem = "HFS+"
