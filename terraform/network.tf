
data "aws_vpc" "default" {
  default = true
}

data "aws_availability_zones" "az" {
  state = "available"
}

locals {
  cluster_name = "${var.name}-eks"
}

data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

# Tags the ALB Load Balancer Controller needs to discover subnets
resource "aws_ec2_tag" "elb" {
  for_each    = toset(data.aws_subnets.default.ids)
  resource_id = each.value
  key         = "kubernetes.io/role/elb"
  value       = "1"
}

resource "aws_ec2_tag" "cluster" {
  for_each    = toset(data.aws_subnets.default.ids)
  resource_id = each.value
  key         = "kubernetes.io/cluster/${local.cluster_name}"
  value       = "shared"
}
