#!/bin/zsh
# Flash the newest main build from GitHub Actions to roBa
# (waits for it if it is still running).
#
#   zsh scripts/flash.zsh          # flashes whichever half is on USB (roBa / roBa_L)
#   zsh scripts/flash.zsh solo     # right half alone (left half unused, not searched for)
#   zsh scripts/flash.zsh reset    # settings_reset
#
#   No argument flashes the normal right half, so while using solo, pass
#   solo every time (otherwise the left-half search and its lag come back).
#
#   Connect only the half you flash by USB. Keymap changes need the right
#   half only; after a ZMK version bump, run it once for each half.
#
# Bootloader: right half = hold [ + ] (BLT layer) and press L.
#             left half  = double-tap its reset button.
set -euo pipefail

on_usb() {
  ioreg -p IOUSB -l -w0 | grep -q -E "\"(USB Product Name|kUSBProductString)\" = \"$1\""
}
right_on_usb() { on_usb roBa }   # roBa_R.conf sets CONFIG_ZMK_KEYBOARD_NAME="roBa"
left_on_usb()  { on_usb roBa_L }

uf2_drive_present() {
  local v
  for v in /Volumes/*(N/); do
    [[ -f $v/INFO_UF2.TXT ]] && return 0
  done
  return 1
}

# Auto-detect which half is on USB (no argument).
# Each half shows up on USB under its keyboard name: right = "roBa",
# left = "roBa_L" (both confirmed on hardware, 2026-12-12). In the UF2
# bootloader both show as "XIAO nRF52840 Sense", so the half is unknown there.
detect_side() {
  if uf2_drive_present; then
    print -u2 "A UF2 bootloader drive is already mounted, so the half cannot be identified."
    print -u2 "Press its reset button once (or unplug it with the power switch off) to leave the bootloader, then run again."
    print -u2 "Then enter the bootloader only when the script asks."
    exit 1
  fi
  local r=0 l=0
  right_on_usb && r=1
  left_on_usb && l=1
  if (( r && l )); then
    print -u2 "Both halves are on USB. Connect only the half you want to flash."
    exit 1
  elif (( r )); then
    print right
  elif (( l )); then
    print left
  else
    print -u2 "Neither roBa (right) nor roBa_L (left) is on USB. Connect the half you want to flash (running normally)."
    exit 1
  fi
}

target=${1:-auto}
case $target in
  auto)
    target=$(detect_side)
    print "Detected on USB: $target half"
    ;;
  right|left|solo|reset) ;;
  *) print -u2 "usage: zsh scripts/flash.zsh [right|left|solo|reset]   (no argument = auto-detect)"; exit 2 ;;
esac
sides=( $target )

if [[ $target == right || $target == solo ]] && ! right_on_usb; then
  print -u2 "The right half (roBa) is not on USB. Nothing flashed."
  print -u2 "Connect the right half by USB (running normally, not in the bootloader) and run again."
  exit 1
fi
if [[ $target == left ]] && { right_on_usb || ! left_on_usb }; then
  print -u2 "Expected only the left half (roBa_L) on USB. Nothing flashed."
  print -u2 "Connect only the left half (running normally) and run again."
  exit 1
fi

repo_dir=${0:A:h:h}
repo=$(git -C $repo_dir remote get-url origin | sed -E 's#.*github\.com[:/]##; s#\.git$##')

# Newest build on main. If it is still running, wait for it to finish.
read -r run_id run_sha run_status < <(gh run list -R $repo --branch main --workflow build.yml \
  --limit 1 --json databaseId,headSha,status --jq '.[0] | "\(.databaseId) \(.headSha[0:7]) \(.status)"')

if [[ $run_status != completed ]]; then
  print "Build for $run_sha is $run_status; waiting for it to finish..."
  gh run watch $run_id -R $repo --interval 15 > /dev/null || true
fi

conclusion=$(gh run view $run_id -R $repo --json conclusion --jq .conclusion)
if [[ $conclusion != success ]]; then
  print -u2 "Newest build for $run_sha ended with '$conclusion' (run $run_id). Nothing flashed."
  exit 1
fi

print "Firmware: main @ $run_sha (run $run_id)"

tmp=$(mktemp -d)
trap 'rm -rf $tmp' EXIT
gh run download $run_id -R $repo -n firmware -D $tmp

flash_one() {
  local side=$1 pattern
  case $side in
    right) pattern='roBa_R-*.uf2' ;;
    solo)  pattern='roBa_R_solo-*.uf2' ;;
    left)  pattern='roBa_L-*.uf2' ;;
    reset) pattern='settings_reset-*.uf2' ;;
  esac
  local -a uf2=( $tmp/${~pattern}(N) )
  if (( ${#uf2} != 1 )); then
    print -u2 "Firmware file $pattern not found in the artifact."
    exit 1
  fi

  case $side in
    right|solo) print "Right half ($side): hold [ + ] and press L. Waiting up to 120 s..." ;;
    left)  print "Left half: double-tap its reset button. Waiting up to 120 s..." ;;
    reset) print "Put the half to reset into the bootloader. Waiting up to 120 s..." ;;
  esac
  local volume="" v i
  for i in {1..240}; do
    for v in /Volumes/*(N/); do
      if [[ -f $v/INFO_UF2.TXT ]]; then volume=$v; break 2; fi
    done
    # Guard for the left half: if the right half shows up on USB while we
    # wait, the drive that appears next would be the right one.
    if [[ $side == left ]] && (( i % 2 == 0 )) && right_on_usb; then
      print -u2 "The right half (roBa) appeared on USB. Nothing flashed."
      print -u2 "Run again with only the half you want to flash connected."
      exit 1
    fi
    sleep 0.5
  done
  if [[ -z $volume ]]; then
    print -u2 "No UF2 bootloader drive appeared."
    exit 1
  fi

  print "Copying ${uf2:t} to $volume"
  # The board reboots as soon as the copy ends, so macOS may report an error
  # even when flashing succeeded.
  if cp -X $uf2 $volume/; then
    print "Done ($side)."
  else
    print "cp reported an error; this is usual when the board reboots right after the copy."
  fi

  # Wait for the drive to go away so the next half is not mistaken for this one.
  for i in {1..60}; do
    [[ -d $volume ]] || break
    sleep 0.5
  done
}

for side in $sides; do
  flash_one $side
done
print "If the keyboard works, flashing succeeded."
