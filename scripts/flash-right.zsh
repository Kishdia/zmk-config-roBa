#!/bin/zsh
# Flash the newest main build to the RIGHT half (central).
# Keymap-only changes need just this one.
# Bootloader: hold [ + ] (BLT layer) and press L when prompted.
exec zsh "${0:A:h}/flash.zsh" right
