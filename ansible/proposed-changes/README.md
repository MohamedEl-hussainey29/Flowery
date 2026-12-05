# Proposed Changes Outside `ansible/`

> **Important:** Nothing in this directory has been applied. These documents
> are review-only proposals for changes needed in `terraform/`, `k8s/`,
> `frontend/`, and `backend/` so the rest of the repository aligns with the
> Terraform-provisioned AWS stack and the Ansible deployment workflow.

## Proposal Index

1. [terraform-k8s-ingress-yaml.md](terraform-k8s-ingress-yaml.md) — Review of
   `terraform/k8s/ingress.yaml` (verified at `a5f7b7d`: `namespace: flowery`,
   Service names, and HTTP-only listener fixed; missing `/api`
   `healthcheck-path`, missing `group.name` / two-ALB conflict if applied with
   Ansible, dormant ACM validation, and `install-alb-controller.ps1` issues
   still open).
2. [terraform-irsa-and-cluster.md](terraform-irsa-and-cluster.md) — IRSA
   namespace mismatch (`default:flowery-app` vs `flowery:flowery-app`), missing
   EBS CSI driver / default `StorageClass` for PVCs, Jenkins `kubectl` version
   skew (`v1.30` vs EKS `1.37`), and optional ACM DNS validation.
3. [rds-connection-strings.md](rds-connection-strings.md) — Wiring the five
   backend Deployments and `k8s/configmap.yaml` to the `flowery-rds` Secret
   created by Ansible instead of hardcoded in-cluster SQL Server.
4. [service-account.md](service-account.md) — Attaching
   `serviceAccountName: flowery-app` to Deployments that will access S3 via
   IRSA, plus backend/config prerequisites.
5. [probes-resources.md](probes-resources.md) — Adding startup/readiness/liveness
   probes, `initContainers` / EF Core DB retry resilience (confirmed services
   crash-loop on `MigrateAsync()` until SQL Server is Ready), and CPU/memory
   requests & limits to the application Deployments in `k8s/`.
6. [client-ip-rate-limiting.md](client-ip-rate-limiting.md) — Why the API
   Gateway rate limiter currently sees the proxy pod IP instead of the real
   client IP behind ALB/frontend nginx or `ingress-nginx`, and how to fix it.
7. [sizing.md](sizing.md) — Capacity and reliability risks of running the app +
   monitoring on `2x t3.medium` EKS nodes and 5 SQL Server databases on RDS
   `sqlserver-ex` `db.t3.micro`.
