#!/bin/sh
# Adds DAPtimizer to this user's app menu. Run it again if you move the folder. To undo it, delete the file it names.
here="$(cd "$(dirname "$0")" && pwd)" || exit 1
menu="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
mkdir -p "$menu" || exit 1
cat > "$menu/daptimizer.desktop" <<END
[Desktop Entry]
Type=Application
Name=DAPtimizer
Comment=Get your music ready for your player
Exec="$here/DAPtimizer"
Icon=$here/icon.png
Categories=AudioVideo;Audio;
Terminal=false
END
echo "Added: $menu/daptimizer.desktop"
