# shellcheck disable=SC2148
# (sourced snippet, not an executed script — no shebang needed)
# ~/.config/zsc/profiles/zoee.sh — zsc catalog profile "zoee"
# Installed by: zsc profile install zoee
# (source of truth: scripts/cachyos/profiles/zoee.sh in the zscripts repo)
#
# Personal profile (zoee) — bash/zsh. Currently holds the shell helper
# commands that keep the system and the AUR packages up to date:
#
#   pacs    sudo pacman -Syu --needed --noconfirm "$@"
#   yays    yay  -Syu (AUR, no prompts, sudo keep-alive) "$@"
#   parus   paru -Syu (AUR, skip review, sudo keep-alive) "$@"
#
# NOTE: pacs/yays/parus duplicate the catalog profile "updaters" — install
# ONE of the two (zoee or updaters), not both, or the later-sourced one wins.
#
# This file is yours — edit it freely (zsc profile edit zoee). New shells
# pick up changes automatically; for the current session run:
#   source ~/.config/zsc/profiles/zoee.sh

pacs()  { sudo pacman -Syu --needed --noconfirm "$@"; }
yays()  { yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop "$@"; }
parus() { paru -Syu --needed --noconfirm --skipreview --sudoloop "$@"; }