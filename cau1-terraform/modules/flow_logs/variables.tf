variable "ten_du_an" {
  description = "Tien to dat ten cho tai nguyen"
  type        = string
}

variable "so_ngay_giu_log" {
  description = "So ngay giu log trong S3 truoc khi tu xoa"
  type        = number
  default     = 30

  validation {
    condition     = var.so_ngay_giu_log >= 1
    error_message = "so_ngay_giu_log phai lon hon hoac bang 1."
  }
}
