#!/usr/bin/env bash
# Usage: scripts/run.sh <s3|efs|fsx|fusion> <chr20|wgs30x> <replicate>
set -euo pipefail
CONFIG=${1:?storage config}; DATASET=${2:?chr20 or wgs30x}; REP=${3:?replicate number}
SAREK_VERSION=${SAREK_VERSION:-3.5.1}   # pin to the release you validate; record it in results
RUN_ID="${CONFIG}_${DATASET}_r${REP}"
OUT="results/${RUN_ID}"
mkdir -p "$OUT"

nextflow run nf-core/sarek -r "$SAREK_VERSION" \
  -c conf/base.config -c conf/site.config -c "conf/storage/${CONFIG}.config" \
  --input "samplesheets/hg002_${DATASET}.csv" \
  --genome GATK.GRCh38 \
  --tools haplotypecaller,deepvariant \
  --outdir "$(grep -o "s3://[^']*" conf/site.config | head -1)/outputs/${RUN_ID}" \
  -with-trace "$OUT/trace.txt" -with-report "$OUT/report.html" -with-timeline "$OUT/timeline.html" \
  -name "osb-${RUN_ID}-$(date +%s)" \
  2>&1 | tee "$OUT/nextflow.log"

echo "$SAREK_VERSION" > "$OUT/sarek_version.txt"
