import {
  to = aws_s3_bucket.bench
  id = var.bench_bucket
}

import {
  to = aws_s3_bucket_lifecycle_configuration.bench
  id = var.bench_bucket
}

resource "aws_s3_bucket" "bench" {
  bucket = var.bench_bucket

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "bench" {
  bucket = aws_s3_bucket.bench.id

  rule {
    id     = "abort-incomplete-mpu"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }

  rule {
    id     = "expire-work"
    status = "Enabled"

    filter {
      prefix = "work/"
    }

    expiration {
      days = 3
    }
  }
}
