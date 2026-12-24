#!/usr/bin/env bash
# Load the reference and the 3x inputs from S3 into Lustre before timing anything. Without this, the
# first run pays for S3 reads and the comparison is not Lustre vs S3. Run on the cluster head node.
set -euo pipefail
DIRS="/fsx/igenomes /fsx/inputs/multi"
released () { find $DIRS -type f -print0 | xargs -0 -r lfs hsm_state | grep -c released || true; }
echo "$(released) files still only in S3; restoring"
find $DIRS -type f -print0 | xargs -0 -r -n 1 -P 8 sudo lfs hsm_restore
while N=$(released); [ "$N" != 0 ]; do echo "$(date +%T) $N files left"; sleep 15; done
echo "All loaded."; df -h /fsx; lfs df -h /fsx
