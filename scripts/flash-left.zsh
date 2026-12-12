#!/bin/zsh
# Flash the newest main build to the LEFT half.
# Bootloader: double-tap the left half's reset button when prompted.
# When both halves need flashing, run this first, then flash-right.zsh.
exec zsh "${0:A:h}/flash.zsh" left
