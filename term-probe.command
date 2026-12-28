#!/bin/zsh
# Diagnostic: can a freshly launched app capture the iPhone Mirroring window?
cd ~/iphone-auto || exit 1
LOG="$HOME/iphone-auto/term-probe.log"
exec > >(tee "$LOG") 2>&1

echo "== probe started: $(date) =="
echo "== host app: $TERM_PROGRAM (pid $$) =="
./winid perms

ok=0
for i in 1 2 3 4; do
  echo "-- attempt $i --"
  if out=$(./phone.sh shot "term-probe-$i" 2>&1); then
    echo "SUCCESS: $out"
    ok=1
    break
  else
    echo "failed: $out"
  fi
  sleep 2
done

if [[ $ok -eq 1 ]]; then
  echo "== RESULT: capture works from this app =="
else
  echo "== RESULT: capture still blocked =="
  echo "If macOS asked for Screen Recording: click Allow, then quit & reopen this Terminal and re-run:"
  echo "  ~/iphone-auto/term-probe.command"
fi
echo "== end: $(date) =="
echo
echo "Press Enter to close..."
read -r
