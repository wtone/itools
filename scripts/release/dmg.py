# Settings evaluated by dmgbuild. Finder positions are in points from the top left.
app = defines["stage"] + "/iTools.app"
format = "UDZO"
files = [app]
symlinks = {"Applications": "/Applications"}
icon = app + "/Contents/Resources/AppIcon.icns"
background = defines["stage"] + "/installer.png"
window_rect = ((180, 140), (600, 484))
icon_locations = {"iTools.app": (150, 175), "Applications": (450, 175)}
icon_size = 106
text_size = 13
