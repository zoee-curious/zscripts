# shellcheck disable=SC2148
# (sourced snippet, not an executed script — no shebang needed)
# ~/.config/zsc/profiles/updaters.sh — zsc catalog profile "updaters"
# Installed by: zsc profile install updaters
# (source of truth: scripts/cachyos/profiles/updaters.sh in the zscripts repo)
#
# Shell helper commands that keep the system and the AUR packages up to date:
#
#   pacs    sudo pacman -Syu --needed --noconfirm "$@"
#   yays    yay  -Syu (AUR, no prompts, sudo keep-alive) "$@"
#   parus   paru -Syu (AUR, skip review, sudo keep-alive) "$@"
#
# This file is yours — edit it freely (zsc profile edit updaters). New shells
# pick up changes automatically; for the current session run:
#   source ~/.config/zsc/profiles/updaters.sh

pacs()  { sudo pacman -Syu --needed --noconfirm "$@"; }
yays()  { yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop "$@"; }
parus() { paru -Syu --needed --noconfirm --skipreview --sudoloop "$@"; }