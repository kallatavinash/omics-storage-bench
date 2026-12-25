#!/usr/bin/env bash
# Run N genomes at once through one sarek launch, on one storage design.
# Usage: scripts/run_multi.sh <s3nvme|s3nvme30|fsx> <wgs3x|wgs30x> <N> <replicate> [extra nextflow args, e.g. -resume]
# Each genome is its own sample with its own copy of the FASTQs (inputs/multi/sK_R1.fastq.gz), so no
# genome gets another one's input from cache. Results go to results/<config>_<dataset>xN_r<rep>/.
set -euo pipefail
CONFIG=${1:?config}; DATASET=${2:?dataset}; N=${3:?N}; REP=${4:?replicate}; shift 4
export NXF_SYNTAX_PARSER=${NXF_SYNTAX_PARSER:-v1}
BUCKET_URL=$(grep -o "s3://[^']*" conf/site.config | head -1)
RUN_ID="${CONFIG}_${DATASET}x${N}_r${REP}"; OUT="results/$RUN_ID"; mkdir -p "$OUT"

if [ "$CONFIG" = fsx ]; then
  ROOT=/fsx; PROFILE=singularity
  export NXF_SINGULARITY_CACHEDIR=/fsx/containers APPTAINER_TMPDIR=/fsx/tmp
  EXTRA="--publish_dir_mode link"      # publish inside Lustre without a second copy
else
  ROOT=$BUCKET_URL; PROFILE=docker; EXTRA=""
fi
if [ "$DATASET" = wgs3x ]; then SPLIT=5000000; else SPLIT=50000000; fi

SHEET="$OUT/samples.csv"
echo "patient,sex,status,sample,lane,fastq_1,fastq_2" > "$SHEET"
for K in $(seq 1 "$N"); do
  if [ "$DATASET" = wgs3x ]; then F="$ROOT/inputs/multi/s${K}_R"; else F="$ROOT/inputs/HG002_HiSeq30x_subsampled_R"; fi
  echo "HG002_$K,XY,0,HG002_${DATASET}_$K,L001,${F}1.fastq.gz,${F}2.fastq.gz" >> "$SHEET"
done

# One merged file, because Nextflow evaluates each -c file on its own: params set in site.config are not
# visible to ${params.bench_bucket} in another file. It also records exactly what the run used.
cat conf/site.config conf/base.config "conf/storage/$CONFIG.config" > "$OUT/run.config"
export NXF_OPTS=${NXF_OPTS:--Xms256m -Xmx1200m}   # the Batch head node has only 2 GB of memory

RC=0
nextflow run nf-core/sarek -r 3.5.1 -profile $PROFILE -qs 500 \
  -c "$OUT/run.config" -w "$ROOT/work/$CONFIG" \
  --input "$SHEET" --genome GATK.GRCh38 --igenomes_base "$ROOT/igenomes/" \
  --tools haplotypecaller --split_fastq $SPLIT $EXTRA \
  --outdir "$ROOT/outputs/$RUN_ID" \
  -with-trace "$OUT/trace.txt" -with-report "$OUT/report.html" -with-timeline "$OUT/timeline.html" \
  "$@" 2>&1 | tee "$OUT/nextflow.log" || RC=$?
echo "$RUN_ID finished, exit code $RC" | tee -a "$OUT/nextflow.log"
aws s3 cp --only-show-errors --recursive "$OUT" "$BUCKET_URL/results/$RUN_ID"   # the cluster's disk goes away
exit $RC
