# ~/.config/zsc/profiles/zoee.fish — zsc catalog profile "zoee"
# Installed by: zsc profile install zoee
# (source of truth: scripts/cachyos/profiles/zoee.fish in the zscripts repo)
#
# Personal profile (zoee) — fish. Currently holds the fish counterparts of
# the pacs / yays / parus helpers (fish syntax: $argv, function ... end),
# plus the CachyOS welcome-banner disable.
#
# NOTE: pacs/yays/parus duplicate the catalog profile "updaters" — install
# ONE of the two (zoee or updaters), not both, or the later-sourced one wins.
#
# This file is yours — edit it freely (zsc profile edit zoee). New shells
# pick up changes automatically; for the current session run:
#   source ~/.config/zsc/profiles/zoee.fish

function pacs --description "sudo pacman -Syu --needed --noconfirm"
    sudo pacman -Syu --needed --noconfirm $argv
end

function yays --description "yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop"
    yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop $argv
end

function parus --description "paru -Syu --needed --noconfirm --skipreview --sudoloop"
    paru -Syu --needed --noconfirm --skipreview --sudoloop $argv
end

# disable the CachyOS welcome banner (fastfetch)
function fish_greeting
end