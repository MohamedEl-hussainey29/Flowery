# Proposal: Terraform IRSA, EBS CSI Driver, Jenkins `kubectl`, and ACM

> **Status:** Proposal only — not applied.

## 1. Fix `app_irsa` Namespace Trust Mismatch (`terraform/irsa.tf`)

All Flowery pods and the Ansible-created `flowery-app` `ServiceAccount` live in
namespace `flowery`, but `terraform/irsa.tf` trusts `default:flowery-app`. AWS
STS `AssumeRoleWithWebIdentity` will reject tokens from namespace `flowery`
until the trust policy is updated.

```diff
--- a/terraform/irsa.tf
+++ b/terraform/irsa.tf
@@ -21,7 +21,7 @@ module "app_irsa" {
   oidc_providers = {
     main = {
       provider_arn               = module.eks.oidc_provider_arn
-      namespace_service_accounts = ["default:flowery-app"]
+      namespace_service_accounts = ["flowery:flowery-app"]
     }
   }
 }
```

## 2. Add `aws-ebs-csi-driver` Add-on and Default `gp3` StorageClass (`terraform/eks.tf` + `terraform/irsa.tf`)

`terraform/eks.tf` does not configure `cluster_addons` for
`aws-ebs-csi-driver` (nor an IRSA role for it). On modern EKS clusters without
the EBS CSI driver and a default `StorageClass`, every `PersistentVolumeClaim`
stays `Pending` forever:
- `k8s/sqlserver-pvc.yaml` (if `use_rds=false`)
- `k8s/monitoring/prometheus-pvc.yaml` (if `apply_monitoring=true`)
- `k8s/monitoring/grafana-pvc.yaml` (if `apply_monitoring=true`)

Proposed additions:

1. Add an EBS CSI IRSA module in `terraform/irsa.tf`:
   ```hcl
   module "ebs_csi_irsa" {
     source  = "terraform-aws-modules/iam/aws//modules/iam-role-for-service-accounts-eks"
     version = "~> 5.44"

     role_name             = "${var.name}-ebs-csi"
     attach_ebs_csi_policy = true

     oidc_providers = {
       main = {
         provider_arn               = module.eks.oidc_provider_arn
         namespace_service_accounts = ["kube-system:ebs-csi-controller-sa"]
       }
     }
   }
   ```
2. Register the managed add-on in `terraform/eks.tf`:
   ```hcl
   cluster_addons = {
     aws-ebs-csi-driver = {
       most_recent              = true
       service_account_role_arn = module.ebs_csi_irsa.iam_role_arn
     }
   }
   ```
3. Define a default `gp3` `StorageClass` (either via Kubernetes provider or an
   Ansible/k8s manifest) with `provisioner: ebs.csi.aws.com`,
   `volumeBindingMode: WaitForFirstConsumer`, and
   `storageclass.kubernetes.io/is-default-class: "true"`.

## 3. Update `kubectl` Version on Jenkins EC2 (`terraform/jenkins.tf`)

`terraform/eks.tf` sets `cluster_version = "1.37"`, while `terraform/jenkins.tf`
downloads `kubectl` `v1.30.0`. Kubernetes only supports `+/- 1` minor version
skew between `kubectl` and the API server (`1.36`–`1.38` for a `1.37` cluster).

```diff
--- a/terraform/jenkins.tf
+++ b/terraform/jenkins.tf
@@ -47,7 +47,7 @@ resource "aws_instance" "jenkins" {
     usermod -aG docker jenkins
     systemctl enable --now jenkins
 
-    curl -L -o /usr/local/bin/kubectl https://dl.k8s.io/release/v1.30.0/bin/linux/amd64/kubectl
+    curl -L -o /usr/local/bin/kubectl https://dl.k8s.io/release/v1.37.0/bin/linux/amd64/kubectl
     chmod +x /usr/local/bin/kubectl
   USERDATA
```

(If the team also runs Ansible from the Jenkins box, consider installing
`helm`, `awscli`, and `ansible` via `user_data` or a dedicated Ansible playbook.)

## 4. Optional: Document or Automate ACM DNS Validation (`terraform/acm.tf`)

If DNS is hosted in Route 53, add `aws_route53_record` +
`aws_acm_certificate_validation` so `terraform apply` waits until the cert is
`ISSUED`. If DNS is external, keep `acm.tf` as-is and document the manual step:
create the CNAME records printed by `terraform output acm_validation_records`
and wait for ACM status `ISSUED` before passing `acm_certificate_arn` to
Ansible.
