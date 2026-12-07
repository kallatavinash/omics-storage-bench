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

> v1 status (Dec 7): S3 baseline on the 3x subset is done (1 clean run of 3 planned). EFS, FSx for Lustre and Fusion runs are next, followed by a concurrency-scaling study (N pipelines in flight).

### S3 baseline, 3x subset (run `s3_wgs3x_r2`, sarek 3.5.1, Spot workers)

| Metric | Value |
|---|---|
| Wall time | 1 h 44 m |
| CPU reserved | 37.8 CPU-hours allocated (39.2 including retried attempts) |
| Task time, submit to finish vs. tool running | 14.2 h vs. 6.1 h |
| Overhead share (queue wait, container start, S3 staging) | **57%** |
| Tasks | 116 completed; 3 Spot reclaims, retried successfully |
| Bytes requested by tools (`rchar` / `wchar`) | 269.5 GiB read / 61.1 GiB written |
| Bytes that reached the disk (`read_bytes` / `write_bytes`) | 67.0 GiB read / 33.6 GiB written |
| Reads served from page cache | ~75% |
| Largest step | HaplotypeCaller: 205 of 364 task-minutes (56%) |

**What this shows.** Two things. First, the tools themselves are CPU-bound: HaplotypeCaller dominates run time and about 75% of reads hit the page cache. Second, 57% of each task's time was spent outside the tool: waiting for a Batch worker, starting the container, and copying inputs from S3 and outputs back. That overhead, not raw storage bandwidth, is the biggest cost in the S3 baseline. The next step splits it into queue wait vs. staging, then measures how EFS, FSx for Lustre and Fusion (which avoid whole-file copies) change it, and how it grows as more pipelines run in parallel.

### Accuracy check

Calls from `s3_wgs3x_r2` were compared with the GIAB HG002 truth set, inside its high-confidence regions, using hap.py.

| Type | Recall | Precision | F1 |
|---|---|---|---|
| SNP (PASS) | 0.450 | 0.877 | 0.595 |
| INDEL (PASS) | 0.364 | 0.828 | 0.506 |

Low recall is expected at about 3x mean coverage, where many true variants have too few reads to call. Precision near 88% confirms the pipeline (alignment, BQSR, HaplotypeCaller) produces valid calls. This subset is sized for storage benchmarking, not clinical accuracy.

### Comparison across storage designs (to be filled)

| Config | Wall time | CPU-hours | Task I/O wait share | Storage $ | Compute $ | Total $ |
|---|---|---|---|---|---|---|
| s3 | 1 h 44 m | 37.8 | | | | |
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
