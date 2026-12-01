# AWS setup (v1, CPU only)

Budget: $500 for v1. Region: us-east-2 (Ohio). Input data is copied once from the GIAB open-data bucket in us-east-1 (about $2 of transfer for the 30x FASTQs).

## Day 1 checklist

1. **Budget alerts first.** `infra/budget.sh <your-email>` creates an AWS Budget with alerts at $250 and $450.
2. **Cost allocation tags.** Activate `project` and `config` as cost allocation tags in the Billing console, so Cost Explorer can split cost per storage config.
3. **S3 bucket** (`infra/create_bucket.sh`) for inputs, work dirs and outputs, tagged `project=omics-storage-bench`. Add a lifecycle rule that expires `work/` after 14 days.
4. **Input data.** Run `infra/stage_inputs.sh <bucket>` in CloudShell: copies the GIAB HG002 30x FASTQs (~89 GB) and builds the 3x subset.
5. **Batch + head node for the S3 baseline:** run `infra/setup_batch.sh` in CloudShell. It creates the IAM roles, the `osb-s3` launch template, compute environment and job queue, and a t3.small `osb-head` instance that runs Nextflow (connect via Session Manager). The other three configs follow the same pattern.
   Target layout, one compute environment per storage config, all spot, all tagged `project=omics-storage-bench` and `config=<name>`:
   - `osb-s3`: AMI with the AWS CLI at `/home/ec2-user/miniconda/bin/aws`
   - `osb-efs`: launch template mounts EFS at `/mnt/efs`
   - `osb-fsx`: launch template mounts FSx for Lustre at `/fsx`
   - `osb-fusion`: NVMe instance families (c6id, m6id, r6id); launch template formats and mounts the local NVMe
   Use the same instance families everywhere except Fusion's NVMe requirement, and record the exact types in results.
6. **Job queues** named like the compute environments.
7. Smoke test: `scripts/run.sh s3 wgs3x 0` after a `-profile test` run.

## Cost guards

- Create EFS and FSx only for their test window, then delete them.
- Set Batch compute environment max vCPUs to 256 so one runaway run can't spend the budget.
- Check Cost Explorer after each full-genome run.
