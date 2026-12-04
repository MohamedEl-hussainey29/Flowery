output "vpc_id" {
  value = data.aws_vpc.default.id
}

output "cluster_name" {
  value = module.eks.cluster_name
}

output "rds_endpoint" {
  value = aws_db_instance.shop.address
}

output "rds_secret_arn" {
  value = aws_db_instance.shop.master_user_secret[0].secret_arn
}

output "s3_bucket" {
  value = aws_s3_bucket.media.id
}

output "app_irsa_role_arn" {
  value = module.app_irsa.iam_role_arn
}

output "lb_controller_role_arn" {
  value = module.lb_controller_irsa.iam_role_arn
}

output "jenkins_public_ip" {
  value = aws_instance.jenkins.public_ip
}

output "acm_certificate_arn" {
  value = try(aws_acm_certificate.this[0].arn, "")
}

output "acm_validation_records" {
  description = "Add these CNAMEs at your DNS provider to validate the certificate"
  value       = try(aws_acm_certificate.this[0].domain_validation_options, [])
}
