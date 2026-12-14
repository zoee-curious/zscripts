# ~/.config/zsc/profiles/updaters.fish — zsc catalog profile "updaters"
# Installed by: zsc profile install updaters
# (source of truth: scripts/cachyos/profiles/updaters.fish in the zscripts repo)
#
# The fish counterparts of the pacs / yays / parus helpers defined in
# updaters.sh (fish syntax: $argv, function ... end).
#
# This file is yours — edit it freely (zsc profile edit updaters). New shells
# pick up changes automatically; for the current session run:
#   source ~/.config/zsc/profiles/updaters.fish

function pacs --description "sudo pacman -Syu --needed --noconfirm"
    sudo pacman -Syu --needed --noconfirm $argv
end

function yays --description "yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop"
    yay -Syu --needed --noconfirm --answerclean None --answerdiff None --sudoloop $argv
end

function parus --description "paru -Syu --needed --noconfirm --skipreview --sudoloop"
    paru -Syu --needed --noconfirm --skipreview --sudoloop $argv
end