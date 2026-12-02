#!/usr/bin/env bash
# Usage: scripts/run.sh <s3|efs|fsx|fusion> <wgs3x|wgs30x> <replicate>
set -euo pipefail
CONFIG=${1:?storage config}; DATASET=${2:?wgs3x or wgs30x}; REP=${3:?replicate number}
SAREK_VERSION=${SAREK_VERSION:-3.5.1}   # pin to the release you validate; record it in results
# sarek 3.5.x configs use pre-strict syntax; Nextflow 26.x parses strictly by default.
export NXF_SYNTAX_PARSER=${NXF_SYNTAX_PARSER:-v1}
# Match task structure across datasets: sarek splits FASTQs into chunks of --split_fastq reads (default 50M).
# 30x (~314M reads) -> ~7 alignment chunks at the default; the 3x subset (31M) uses 5M chunks to get the same ~7.
if [ "$DATASET" = "wgs3x" ]; then SPLIT=5000000; else SPLIT=50000000; fi
RUN_ID="${CONFIG}_${DATASET}_r${REP}"
OUT="results/${RUN_ID}"
mkdir -p "$OUT"

nextflow run nf-core/sarek -r "$SAREK_VERSION" \
  -c conf/base.config -c conf/site.config -c "conf/storage/${CONFIG}.config" \
  --input "samplesheets/hg002_${DATASET}.csv" -profile docker \
  --genome GATK.GRCh38 --igenomes_base "$(grep -o "s3://[^']*" conf/site.config | head -1)/igenomes/" \
  --tools haplotypecaller --split_fastq "$SPLIT" \
  --outdir "$(grep -o "s3://[^']*" conf/site.config | head -1)/outputs/${RUN_ID}" \
  -with-trace "$OUT/trace.txt" -with-report "$OUT/report.html" -with-timeline "$OUT/timeline.html" \
  -name "osb-${RUN_ID}-$(date +%s)" \
  2>&1 | tee "$OUT/nextflow.log"

echo "$SAREK_VERSION" > "$OUT/sarek_version.txt"
