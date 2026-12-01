# omics-storage-bench

**How much does the storage layer cost a real genomics pipeline, in hours and in dollars?**

This repo benchmarks [nf-core/sarek](https://nf-co.re/sarek) (germline variant calling) on AWS Batch across four storage designs for the Nextflow work directory:

| Config | Work dir | What it represents |
|---|---|---|
| `s3` | Amazon S3 (staged by the AWS CLI) | The default cloud baseline: cheap object storage, copy in and copy out per task |
| `efs` | Amazon EFS (NFS) | Managed shared POSIX file system |
| `fsx` | FSx for Lustre (scratch, linked to S3) | Parallel file system for HPC-style I/O |
| `fusion` | Seqera Fusion over S3 + local NVMe | POSIX view of object storage with node-local caching |

Data: GIAB HG002 (NA24385). Most runs use a ~3x whole-genome subset (first ~31M read pairs of the GIAB 30x PCR-free HiSeq data), repeated 3 times per config; one full 30x genome per config gives the headline numbers.

> Status: **v1 in progress** (CPU-only). v2 adds a GPU stage (ESMFold via nf-core/proteinfold).

## Results

_To be filled in from `results/summary.csv`._

| Config | Wall time | CPU-hours | Task I/O wait share | Storage $ | Compute $ | Total $ |
|---|---|---|---|---|---|---|
| s3 | | | | | | |
| efs | | | | | | |
| fsx | | | | | | |
| fusion | | | | | | |

## What is measured

- **Wall time** of the whole run (Nextflow `workflow.duration`).
- **Per-task `realtime` vs `duration`**: `duration` includes scheduling and staging, `realtime` is the process itself. The gap is the cost of staging data in and out.
- **I/O volume** from `rchar`, `wchar`, `read_bytes` and `write_bytes` in the Nextflow trace.
- **Cost** from AWS Cost Explorer, filtered by the `project=omics-storage-bench` and `config=<name>` tags.

Limits: Nextflow traces do not directly measure time a task spends blocked on I/O. The analysis reports what the trace can support and says where it infers.

## Reproduce

1. Set up AWS (see [infra/README.md](infra/README.md)): budget alerts, S3 bucket, Batch compute environments and job queues.
2. Copy `conf/site.config.example` to `conf/site.config` and fill in your bucket, queues and file system paths.
3. Run one config: `scripts/run.sh s3 wgs3x 1`
4. Summarize: `python3 scripts/parse_trace.py results/ > results/summary.csv`

## Repo layout

```
conf/
  base.config            trace, report and timeline settings shared by all runs
  storage/<config>.config  work dir and mounts for each storage design
  site.config.example    your account-specific values (copy to site.config)
infra/                   AWS setup notes and scripts
samplesheets/            sarek input sheets (3x subset, full 30x genome)
scripts/                 run wrapper and trace parser
results/                 trace/report output per run (large files are gitignored)
docs/                    methodology notes
```
