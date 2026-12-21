variable "name" {
  description = "Function name, e.g. mlops-iris-dev."
  type        = string
}

variable "image_uri" {
  description = "Full ECR image URI including tag."
  type        = string
}

variable "memory_size" {
  description = "Lambda memory in MB. CPU scales with it; scikit-learn imports are slow below ~1 GB."
  type        = number
  default     = 1024
}

variable "timeout" {
  description = "Seconds. Must cover a cold start (container start + importing scikit-learn)."
  type        = number
  default     = 15
}

variable "log_retention_days" {
  description = "How long CloudWatch keeps logs. Never leave this unset: the default is forever."
  type        = number
  default     = 7
}
