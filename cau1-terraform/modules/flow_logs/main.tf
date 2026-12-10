data "aws_caller_identity" "hien_tai" {}

data "aws_region" "hien_tai" {}

data "aws_partition" "hien_tai" {}

resource "aws_s3_bucket" "flow_logs" {
  #checkov:skip=CKV_AWS_18:Day la bucket dich chua log, bat access logging cho no se can them mot bucket log khac
  #checkov:skip=CKV_AWS_144:Bai lab chi dung mot region, khong can sao chep log sang region khac
  #checkov:skip=CKV_AWS_145:Ma hoa SSE-S3 (AES256) la du; KMS key rieng ton phi va Learner Lab han che quyen KMS
  #checkov:skip=CKV2_AWS_62:Khong co he thong nao can nhan su kien khi log moi duoc ghi
  bucket        = "${var.ten_du_an}-flow-logs-${data.aws_caller_identity.hien_tai.account_id}"
  force_destroy = true

  tags = {
    Name = "${var.ten_du_an}-flow-logs"
  }
}

resource "aws_s3_bucket_public_access_block" "flow_logs" {
  bucket                  = aws_s3_bucket.flow_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id

  rule {
    id     = "xoa-log-cu"
    status = "Enabled"

    filter {}

    expiration {
      days = var.so_ngay_giu_log
    }

    noncurrent_version_expiration {
      noncurrent_days = 1
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

data "aws_iam_policy_document" "ghi_flow_log" {
  statement {
    sid       = "AWSLogDeliveryWrite"
    effect    = "Allow"
    actions   = ["s3:PutObject"]
    resources = ["${aws_s3_bucket.flow_logs.arn}/AWSLogs/${data.aws_caller_identity.hien_tai.account_id}/*"]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.hien_tai.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.hien_tai.partition}:logs:${data.aws_region.hien_tai.region}:${data.aws_caller_identity.hien_tai.account_id}:*"]
    }
  }

  statement {
    sid       = "AWSLogDeliveryAclCheck"
    effect    = "Allow"
    actions   = ["s3:GetBucketAcl"]
    resources = [aws_s3_bucket.flow_logs.arn]

    principals {
      type        = "Service"
      identifiers = ["delivery.logs.amazonaws.com"]
    }

    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [data.aws_caller_identity.hien_tai.account_id]
    }

    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = ["arn:${data.aws_partition.hien_tai.partition}:logs:${data.aws_region.hien_tai.region}:${data.aws_caller_identity.hien_tai.account_id}:*"]
    }
  }

  statement {
    sid       = "ChiChoPhepHttps"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.flow_logs.arn, "${aws_s3_bucket.flow_logs.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "flow_logs" {
  bucket = aws_s3_bucket.flow_logs.id
  policy = data.aws_iam_policy_document.ghi_flow_log.json

  depends_on = [aws_s3_bucket_public_access_block.flow_logs]
}
