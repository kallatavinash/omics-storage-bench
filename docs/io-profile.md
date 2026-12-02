# I/O profile of nf-core/sarek germline (what storage sees)

Sizes are approximate for a 30x human genome.

| Step | Per-task pattern | What storage sees in aggregate | Volume |
|---|---|---|---|
| FASTQC | Large sequential read, tiny write | A few streaming readers | ~89 GB read |
| BWA-MEM alignment (scattered by FASTQ chunk) | Sequential read of the FASTQ chunk; index (~5.6 GB) read sequentially once into RAM; sequential write of sorted BAM plus sort spill | Many parallel streaming readers/writers; repeated index fan-out reads | High CPU; index read × number of tasks |
| MarkDuplicates | Full sequential re-read and rewrite, plus temp spill | One heavy stream per sample | ~15–20 GB read + written (CRAM) |
| BQSR (BaseRecalibrator + ApplyBQSR, scattered by region) | Indexed seek to region, then sequential read; sequential write per region | Dozens of concurrent streams at scattered offsets of the same file: looks random in aggregate | Whole CRAM read across tasks |
| HaplotypeCaller (scattered by region) | Indexed region read, CPU-bound, small write | Concurrent scattered reads, low write volume | ~1 GB VCF out |

## Two effects that dominate the storage comparison

1. **Metadata and small files.** Nextflow writes ~10 small files per task (`.command.sh`, `.command.run`,
   `.command.log`, `.exitcode`, input symlinks...). Hundreds of tasks make this a metadata-heavy workload,
   which stresses NFS-style storage (EFS) more than raw bandwidth does.
2. **Whole-file staging on the S3 baseline.** A region-scattered task that needs one slice of a 15–20 GB
   CRAM still downloads the entire file (plus index) to its worker; dozens of tasks repeat that.
   POSIX storage (EFS, FSx for Lustre) and Fusion read only the byte ranges each task touches.

## How it is measured

- **Read amplification per task** = staged input bytes (sum of input file sizes) ÷ `rchar` (bytes the tool
  actually read, from the Nextflow trace). `rchar` covers the tool only, not the staging copy.
- **Staging overhead** = `duration − realtime` per task (scheduling + copy in/out).
- **Prediction to test:** the S3 baseline loses most on BQSR and HaplotypeCaller (amplification), EFS loses on
  metadata-heavy phases, FSx for Lustre and Fusion are closest to local-disk behaviour.
