#!/bin/sh
# Stand-in for slimt-server. The mode is passed as the --model value.
mode=""
while [ $# -gt 0 ]; do
  [ "$1" = "--model" ] && mode=$2
  shift
done
case "$mode" in
  ok)   echo READY; while IFS= read -r line; do printf "OK %s\n" "$line"; done ;;
  slow) sleep 5; echo READY; while IFS= read -r line; do printf "OK %s\n" "$line"; done ;;
  err)  echo "ERR bad model"; exit 1 ;;
  die)  echo READY; IFS= read -r line; echo "fatal: shortlist corrupt" >&2; exit 3 ;;
  warnerr) echo "[warn] Failed to ingest expected load of special:model.yml" >&2; echo "fatal: bad vocabulary" >&2; exit 2 ;;
  hang) echo READY; while IFS= read -r line; do :; done; sleep 100 ;;
  *)    echo "ERR unknown mode $mode"; exit 1 ;;
esac
