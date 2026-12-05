# Proposal: Attach `serviceAccountName: flowery-app` for S3 / IRSA

> **Status:** Proposal only — not applied.
>
> Ansible creates `ServiceAccount` `flowery-app` in namespace `flowery`
> annotated with `eks.amazonaws.com/role-arn: <app_irsa_role_arn>`.

## Current State

- None of the Deployments in `k8s/` specify `spec.template.spec.serviceAccountName`,
  so pods run with the `default` ServiceAccount and receive **no** IRSA
  credentials.
- `terraform/irsa.tf` currently trusts `default:flowery-app` instead of
  `flowery:flowery-app` (see [terraform-irsa-and-cluster.md](terraform-irsa-and-cluster.md)
  — **must be fixed first**, otherwise STS AssumeRoleWithWebIdentity fails).
- Currently, the backend microservices do not yet call AWS S3 (media storage is
  not wired to the Terraform S3 bucket `flowery-images-<hex>`).

## Proposed Manifest Diff

Add `serviceAccountName: flowery-app` to every Deployment that needs S3 access
(primarily `catalog-deployment.yaml` for product images, and any other service
uploading/reading media):

```diff
--- a/k8s/catalog-deployment.yaml
+++ b/k8s/catalog-deployment.yaml
@@ -13,6 +13,7 @@ spec:
       labels:
         component: catalog
     spec:
+      serviceAccountName: flowery-app
       containers:
         - name: catalog
           image: amrnagy74/flowery-catalogservice:latest
```

## Additional Config & Backend Prerequisites

1. **Pass S3 bucket & region to pods**: Add keys (for example
   `Aws__S3Bucket` and `Aws__Region`) to `k8s/configmap.yaml` (or an Ansible-
   managed ConfigMap populated from `s3_bucket` and `aws_region` in
   `vars/terraform_outputs.yml`).
2. **Backend AWS SDK integration**: Use `AWSSDK.S3` with the default credential
   provider chain (`new AmazonS3Client()`). When `serviceAccountName: flowery-app`
   is set on EKS, the SDK automatically picks up `AWS_WEB_IDENTITY_TOKEN_FILE`
   and `AWS_ROLE_ARN` injected by the EKS Pod Identity webhook — no static AWS
   access keys are needed in `flowery-secrets`.
3. **Least privilege**: Only attach `serviceAccountName: flowery-app` to pods
   that actually require S3 access, rather than every microservice.
