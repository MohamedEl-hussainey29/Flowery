variable "region" {
  type    = string
  default = "us-east-1"
}

variable "name" {
  type    = string
  default = "flowery"
}

variable "key_name" {
  type        = string
  description = "Existing EC2 key pair name for SSH to Jenkins"
}

variable "my_ip_cidr" {
  type        = string
  description = "Your public IP for SSH, e.g. 1.2.3.4/32"
}

variable "domain_name" {
  type        = string
  default     = ""
  description = "Domain you control (e.g. shop.example.com). Leave empty to skip ACM."
}
