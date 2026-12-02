#!/usr/bin/env bash
# Mirror the GATK GRCh38 iGenomes reference (used by sarek --genome GATK.GRCh38) into the bench bucket,
# so every run reads the reference from the same region as the compute instead of eu-west-1.
# Skips indexes sarek's default germline path does not use (BWA-MEM2, DragMap, MSIsensor2): ~37 GB copied.
# Run on the head node inside tmux. Usage: infra/mirror_reference.sh <bucket-name>
set -eu
BUCKET=${1:?bucket name}
PREFIX=igenomes/Homo_sapiens/GATK/GRCh38/
aws s3api list-objects-v2 --bucket ngi-igenomes --prefix "$PREFIX" --no-sign-request --region eu-west-1 \
  --query 'Contents[].Key' --output text | tr '\t' '\n' \
  | grep -vE 'MSIsensor2/|BWAmem2Index/|dragmap/|/$' > /tmp/osb-ref-keys.txt
echo "$(wc -l < /tmp/osb-ref-keys.txt) files to copy"
xargs -P 8 -I{} sh -c 'aws s3 cp "s3://ngi-igenomes/{}" - --no-sign-request --region eu-west-1 --only-show-errors \
  | aws s3 cp - "s3://'"$BUCKET"'/{}" --region us-east-2 --expected-size 20000000000 --only-show-errors && echo "ok {}"' \
  < /tmp/osb-ref-keys.txt
aws s3 ls "s3://$BUCKET/$PREFIX" --recursive --summarize --human-readable | tail -2
