#!/usr/bin/env bash
# ML4W Theme Glass

# Set waybar
echo "/ml4w-transparent-centered;/ml4w-transparent-centered/default" > $HOME/.config/kash/settings/waybar-theme.sh
$HOME/.config/waybar/launch.sh &

# Set nwg-dock-hyprland
echo "transparent" > $HOME/.config/kash/settings/dock-theme
$HOME/.config/nwg-dock-hyprland/launch.sh &

# Set swaync
echo '@import "themes/glass/style.css";' > $HOME/.config/swaync/style.css
swaync-client -rs

# Set launcher
echo 'rofi' > $HOME/.config/kash/settings/launcher

# Set walker theme
echo 'glass' > $HOME/.config/kash/settings/walker-theme

# Set Window Border
echo -e 'local name = "transparent.lua"\nload_variant(name,"windows")' > $HOME/.config/hypr/conf/window.lua

# Set rofi
echo '* { border-width: 1px; }' > $HOME/.config/kash/settings/rofi-border.rasi

echo ":: Theme set to Transparent"