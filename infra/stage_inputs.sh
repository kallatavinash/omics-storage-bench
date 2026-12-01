#!/usr/bin/env bash
# Stage GIAB HG002 inputs into the bench bucket. Run in AWS CloudShell (no local disk needed).
# Usage: infra/stage_inputs.sh <bucket-name>
#
# 1. Full 30x: streamed copy of the GIAB PCR-free HiSeq 30x FASTQs (~89 GB, us-east-1 -> bucket region).
# 2. 3x subset: the first 31M read pairs of the same FASTQs (~10% of reads). Reads in these files are in
#    flowcell order, not genome order, so the first N pairs are spread across the whole genome.
set -eu
BUCKET=${1:?bucket name}
SRC=s3://giab/data/AshkenazimTrio/HG002_NA24385_son/Illumina_PCRfree_downsampled
DST=s3://$BUCKET/inputs
LINES=124000000   # 31M reads x 4 lines

# The GIAB bucket is public. Read it anonymously (--no-sign-request): signed reads from some
# accounts get 403 Forbidden, which also rules out a server-side copy, so both files stream through.
for R in R1 R2; do
  ( aws s3 cp "$SRC/HG002_HiSeq30x_subsampled_$R.fastq.gz" - --region us-east-1 --no-sign-request \
      | aws s3 cp - "$DST/HG002_HiSeq30x_subsampled_$R.fastq.gz" --expected-size 50000000000 ) &
done

for R in R1 R2; do
  ( aws s3 cp "$SRC/HG002_HiSeq30x_subsampled_$R.fastq.gz" - --region us-east-1 --no-sign-request \
      | gunzip | head -n "$LINES" | gzip -1 \
      | aws s3 cp - "$DST/hg002_3x_$R.fastq.gz" --expected-size 6000000000 ) &
done
wait
aws s3 ls "$DST/" --human-readable
