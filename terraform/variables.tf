variable "aws_region" {
  type        = string
  description = "AWS region for all resources"
  default     = "ap-southeast-1"
}

variable "environment" {
  type        = string
  description = "Environment name (staging | production)"
  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "environment must be staging or production."
  }
}

variable "instance_type" {
  type        = string
  description = "EC2 instance type (Free Tier: t3.micro / t2.micro)"
  default     = "t3.micro"
}

variable "key_name" {
  type        = string
  description = "Existing EC2 key pair name in this region (for SSH)"
}

variable "ssh_ingress_cidr" {
  type        = string
  description = "CIDR allowed to SSH (prefer your /32; 0.0.0.0/0 only for short demos)"
  default     = "0.0.0.0/0"
}

variable "app_ingress_cidr" {
  type        = string
  description = "CIDR allowed to reach the app port (8080)"
  default     = "0.0.0.0/0"
}

variable "app_port" {
  type        = number
  description = "Host port published for the app"
  default     = 8080
}

variable "app_image" {
  type        = string
  description = "Container image to run (GHCR tag from CI)"
  default     = "ghcr.io/sorkerlimon/ship-fast:0.1.0"
}

variable "app_version" {
  type        = string
  description = "APP_VERSION env injected into the container"
  default     = "0.1.0"
}

variable "log_retention_days" {
  type        = number
  description = "CloudWatch Logs retention for container logs"
  default     = 30
}
