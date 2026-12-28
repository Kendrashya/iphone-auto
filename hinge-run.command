#!/bin/bash
# Double-click this to run Hinge automation in one go.
cd "$(dirname "$0")" || exit 1
./hinge "$@"
rc=$?
echo
read -n 1 -s -r -p "Press any key to close..."
exit $rc
