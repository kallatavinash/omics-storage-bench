#!/usr/bin/env bash
# What can this Lustre file system deliver? Sequential 1 MiB direct I/O from 1, 2 and 4 nodes, with files
# striped over 1 or 2 storage targets. Run on the cluster head node; about 25 minutes. Prints CSV.
set -euo pipefail
OUT=${1:-results/fio_lustre.csv}; mkdir -p "$(dirname "$OUT")"
echo "op,nodes,stripe,MBps" | tee "$OUT"
for NODES in 1 2 4; do for STRIPE in 1 2; do
  D=/fsx/fio/n${NODES}_s${STRIPE}; rm -rf "$D"; mkdir -p "$D"; lfs setstripe -c $STRIPE "$D"
  for OP in write read; do
    srun -p bench -N $NODES --ntasks-per-node=1 -c 32 bash -c \
      "fio --name=\$(hostname) --directory=$D --rw=$OP --bs=1M --size=4G --numjobs=8 --direct=1 --ioengine=libaio \
       --iodepth=8 --time_based --runtime=60 --group_reporting --output-format=json --output=$D/$OP.\$(hostname).json"
    cat "$D/$OP".*.json | jq -s --arg op $OP "map(.jobs[0][\$op].bw_bytes) | add / 1e6 | round" \
      | sed "s/^/$OP,$NODES,$STRIPE,/" | tee -a "$OUT"
  done
  rm -rf "$D"
done; done
