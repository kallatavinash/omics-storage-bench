#!/usr/bin/env bash
# Create the private, tagged bench bucket in us-east-2. Prints the bucket name.
set -eu
ACCT=$(aws sts get-caller-identity --query Account --output text)
BUCKET=osb-$ACCT-use2
aws s3 mb "s3://$BUCKET" --region us-east-2
aws s3api put-bucket-tagging --bucket "$BUCKET" --tagging 'TagSet=[{Key=project,Value=omics-storage-bench}]'
echo "$BUCKET"
