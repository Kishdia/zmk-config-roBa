#!/bin/zsh
# Flash the newest main build from GitHub Actions to roBa
# (waits for it if it is still running).
#
#   zsh scripts/flash.zsh          # right half (central; enough for keymap changes)
#   zsh scripts/flash.zsh left     # left half
#   zsh scripts/flash.zsh reset    # settings_reset
#
# Bootloader: right half = hold [ + ] (BLT layer) and press L.
#             left half  = double-tap its reset button.
set -euo pipefail

side=${1:-right}
case $side in
  right) pattern='roBa_R-*.uf2' ;;
  left)  pattern='roBa_L-*.uf2' ;;
  reset) pattern='settings_reset-*.uf2' ;;
  *) print -u2 "usage: zsh scripts/flash.zsh [right|left|reset]"; exit 2 ;;
esac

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
uf2=( $tmp/${~pattern}(N) )
if (( ${#uf2} != 1 )); then
  print -u2 "Firmware file $pattern not found in the artifact."
  exit 1
fi

print "Put the $side half into the bootloader now. Waiting up to 120 s..."
volume=""
for i in {1..240}; do
  for v in /Volumes/*(N/); do
    if [[ -f $v/INFO_UF2.TXT ]]; then volume=$v; break 2; fi
  done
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
  print "Done."
else
  print "cp reported an error; this is usual when the board reboots right after the copy."
  print "If the keyboard works, flashing succeeded."
fi
