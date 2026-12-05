# Flowery – Ansible (EKS, ALB / Nginx Ingress, RDS, IRSA & Local `kind`)

> **Status:** tested on a local `kind` cluster only. The AWS path (ALB controller, RDS + Secrets Manager, S3/IRSA, HTTPS, Kubernetes 1.37) has NOT been tested yet. Changes needed in `terraform/` and `k8s/` are proposals only (see [`proposed-changes/`](proposed-changes/README.md)).

Ansible configures Kubernetes workloads and ingress controllers on the
Terraform-provisioned AWS EKS cluster (`flowery-eks` in `us-east-1`), and
provides an end-to-end local test harness on `kind` (`scripts/local-test.sh`).

- **Terraform owns AWS infrastructure** (`terraform/`): default VPC subnet tags
  (`kubernetes.io/role/elb=1`, `kubernetes.io/cluster/flowery-eks=shared`),
  EKS `1.37` + `2x t3.medium` node group, RDS SQL Server Express (`flowery-db`
  with Secrets Manager master password), S3 media bucket, IRSA roles, optional
  ACM certificate, and Jenkins EC2.
- **Ansible owns Kubernetes cluster configuration** (`ansible/`): preflight +
  vault secret validation, AWS Load Balancer Controller (default) or
  `ingress-nginx`, phased deployment (`Namespace`/Secrets/`ConfigMap` ->
  SQL Server/Redis/RabbitMQ + readiness waits -> `.NET` apps/frontend +
  rollout/readiness verification -> Ingress), optional `k8s/monitoring/`, and
  actionable failure diagnostics.
- **Read-only boundary**: Ansible never edits `terraform/` or `k8s/`, and never
  applies `terraform/k8s/ingress.yaml`, `k8s/ingress-service.yaml`, or any
  `secret.yaml`. Recommended fixes outside `ansible/` are documented in
  [`proposed-changes/`](proposed-changes/README.md).

---

## Important Warnings

1. **Two vault templates (`vars/vault.yml.example` vs `vars/vault.prod.yml.example`)**:
   - [`vars/vault.yml.example`](vars/vault.yml.example) -> `vars/vault.yml`
     contains **LOCAL `kind` DUMMY VALUES ONLY** so `scripts/local-test.sh`
     works out of the box without a vault password.
   - [`vars/vault.prod.yml.example`](vars/vault.prod.yml.example) ->
     `vars/vault.prod.yml` (encrypted with `ansible-vault`) contains
     `REPLACE_WITH_*` placeholders for real EKS deployments
     (`tasks/validate_secrets.yml` blocks `REPLACE_WITH` / `CHANGE_ME` whenever
     `local_test=false`).
   - **Never run the real cluster with `vars/vault.yml`.**
2. **Cluster-scoped RBAC in `k8s/monitoring/`**: Enabling
   `apply_monitoring: true` applies `k8s/monitoring/prometheus-rbac.yaml` and
   `k8s/monitoring/kube-state-metrics.yaml`, which create **cluster-scoped**
   `ClusterRole` and `ClusterRoleBinding` objects (`prometheus-discovery` and
   `kube-state-metrics`). Prometheus and Grafana PVCs also require a default
   `StorageClass` / `aws-ebs-csi-driver` (not yet provisioned in
   `terraform/eks.tf`).
3. **`use_rds: true` default vs current `k8s/` Deployments**: With
   `use_rds: true` (matching `terraform/rds.tf`), Ansible skips
   `k8s/sqlserver-*.yaml` and creates Secret `flowery-rds` from AWS Secrets
   Manager. However, the five backend Deployments in `k8s/` still hardcode
   `Server=sqlserver-cluster-ip-service;User Id=sa`. Apply
   [`proposed-changes/rds-connection-strings.md`](proposed-changes/rds-connection-strings.md)
   before expecting pods to connect to RDS.
4. **IRSA namespace mismatch**: Ansible creates `ServiceAccount` `flowery-app`
   in namespace `flowery`, while `terraform/irsa.tf` currently trusts
   `default:flowery-app` and `k8s/` Deployments do not yet set
   `serviceAccountName`. See
   [`proposed-changes/terraform-irsa-and-cluster.md`](proposed-changes/terraform-irsa-and-cluster.md)
   and [`proposed-changes/service-account.md`](proposed-changes/service-account.md).
5. **`ingress-nginx` retirement notice**: The Kubernetes community
   ingress-nginx controller was announced as retired: best-effort maintenance
   until March 2026, with no releases, bug fixes or security patches
   afterwards. Existing deployments keep working. Source:
   https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/
   `ingress_controller` defaults to `"alb"` on EKS (`"nginx"` remains
   available).
6. **Teardown order**: Always run `ansible-playbook eks-destroy.yml` **before**
   `terraform destroy`. `eks-destroy.yml` deletes namespace `flowery` **first**
   (before removing `aws-load-balancer-controller` or `ingress-nginx`) so AWS
   cleans up ALBs/NLBs without orphaned load balancers or stuck finalizers.
7. **Single Ingress owner (never apply two Ingresses)**: Only **one** Ingress
   must own cluster traffic. Applying both `terraform/k8s/ingress.yaml`
   (`Ingress/flowery`, no `group.name`) and Ansible's default
   `Ingress/flowery-web` (`group.name: flowery`) provisions **two separate
   internet-facing ALBs** (double cost and two DNS names). If the team's
   `terraform/k8s/ingress.yaml` is used instead of Ansible's Ingress, run with
   `-e apply_ansible_ingress=false` (see
   [`proposed-changes/terraform-k8s-ingress-yaml.md`](proposed-changes/terraform-k8s-ingress-yaml.md)).

---

## 1. Prerequisites & Permissions

On the machine running Ansible:
- `kubectl` (`1.36`–`1.38` for EKS `1.37`)
- `helm`
- `aws` CLI (not needed when `local_test=true`)
- `ansible` + Python `kubernetes` library
- `eksctl` (only if overriding `-e create_cluster=true`)
- `docker` + `kind` + `curl` (only for local testing via `scripts/local-test.sh`)

Install Ansible collections and ensure `ansible/` is not group/world-writable
(otherwise Ansible ignores `ansible.cfg` with a world-writable directory warning):

```bash
cd ansible
chmod -R go-w .
ansible-galaxy collection install -r requirements.yml
```

### Real EKS Setup (`vars/vault.prod.yml` & `vars/terraform_outputs.yml`, both gitignored)

For an ordered paid AWS test-window checklist (account/region verification,
billing alert, known blockers, staged rollout, verification, and safe teardown),
follow [`RUNBOOK-aws-test.md`](RUNBOOK-aws-test.md). Never run the real cluster
with `vars/vault.yml` (local `kind` dummy data only).

Use [`scripts/import-terraform-outputs.sh`](scripts/import-terraform-outputs.sh)
to populate `vars/terraform_outputs.yml` from `terraform output -json` (prints
only key names and whether each value is empty, never secret values):

```bash
cd ansible
cp vars/vault.prod.yml.example vars/vault.prod.yml
# edit vars/vault.prod.yml with real secrets (MSSQL_SA_PASSWORD >= 8 chars, >= 3 of
# upper/lower/digit/symbol, no ';' or '='; Jwt__SecretKey >= 32 chars)
ansible-vault encrypt vars/vault.prod.yml

# Import Terraform outputs into vars/terraform_outputs.yml (default: ../terraform)
./scripts/import-terraform-outputs.sh ../terraform
```

---

## 2. Local Test with `kind` (`scripts/local-test.sh`)

### Prerequisites & Installing `kind` from GitHub

Ensure Docker, `kubectl`, `helm`, `ansible`, and `curl` are installed. If
`kind.sigs.k8s.io` is blocked on your network, download the `kind` binary
directly from **GitHub Releases**:

```bash
curl -fLo ./kind https://github.com/kubernetes-sigs/kind/releases/latest/download/kind-linux-amd64
chmod +x ./kind
sudo mv ./kind /usr/local/bin/kind

# Fallback via apt (on Ubuntu/Debian releases that package kind):
sudo apt-get update && sudo apt-get install -y kind
```

### Running the End-to-End Local Test

```bash
cd ansible
./scripts/local-test.sh

# Optional: run full test and automatically delete 'flowery-test' afterwards
./scripts/local-test.sh --cleanup

# Delete 'flowery-test' later once finished inspecting pods
./scripts/local-test.sh --cleanup-only
# (equivalent to: kind delete cluster --name flowery-test)
```

`scripts/local-test.sh`:
1. Verifies required CLI tools (`docker`, `kubectl`, `helm`, `ansible-playbook`,
   `curl`, `kind`) without installing anything behind your back.
2. Creates the `kind` cluster `flowery-test` if missing and strictly asserts
   `kubectl config current-context` equals `kind-flowery-test` before running.
3. Copies `vars/terraform_outputs.yml.example` and local-only
   `vars/vault.yml.example` if missing.
4. Runs `eks.yml` twice (`--tags ingress,app -e local_test=true -e ingress_controller=nginx -e use_rds=false -e @vars/vault.yml`) and verifies low `changed=` count on the second run.
5. Opens a background `kubectl port-forward` (`trap`-cleaned) and runs smoke
   checks: `GET /` (`200`), `GET /api/catalog/` (reaches YARP API Gateway, not
   an nginx `404`), and a 40-request burst confirming `503` rate limiting.

### What Local `kind` Proves vs What It Does NOT Prove

| Proves (Verified Locally) | Does NOT Prove (Requires Real AWS / EKS) |
|---|---|
| Vault secret completeness & SQL Server / JWT password policies (`tasks/validate_secrets.yml`) | AWS Load Balancer Controller Helm install & internet-facing **ALB** (`ingress-alb.yml.j2`) |
| 4-phase manifest ordering: `sqlserver` + `redis` + `rabbitmq` Ready before `.NET` microservices boot | **Amazon RDS** connectivity, security groups, and **AWS Secrets Manager** secret fetch |
| `.NET 8` startup EF Core migrations (`MigrateAsync`) against SQL Server 2022 + RabbitMQ/Redis wiring | **Amazon S3** bucket access and **EKS IRSA** (`AssumeRoleWithWebIdentity` / namespace trust) |
| `ingress-nginx` routing (`/` -> frontend, `/api` -> YARP gateway) and `503` burst rate limiting | **HTTPS / TLS** termination (AWS ACM certificates on ALB or Let's Encrypt on public DNS) |
| Playbook idempotency and secret-safe failure diagnostics (`collect_diagnostics.yml`) | **Kubernetes `1.37`** control-plane/node behavior and `2x t3.medium` / EBS CSI capacity |

---

## 3. Key Variables (`vars/eks.yml`)

| Variable | Default | Purpose |
|---|---|---|
| `create_cluster` | `false` | `false` = Terraform owns EKS; `true` = create EKS via `eksctl`. |
| `aws_region` / `eks_cluster_name` | `us-east-1` / `flowery-eks` | Matches `terraform/variables.tf` & `terraform/network.tf`. |
| `aws_profile` | `""` | Empty uses the default AWS credentials chain or SSO; pass `-e aws_profile=NAME` to use a named profile. |
| `local_test` | `false` | `true` requires a `kind-*` context, skips AWS/eksctl/ALB/Secrets Manager, forces `ingress-nginx` (`NodePort`, no LB wait) and in-cluster SQL Server. |
| `local_test_allow_not_ready` | `false` | When `true` (only in `local_test`), warns instead of failing if any app pod is still `NotReady` at the final summary. |
| `ingress_controller` | `alb` | `"alb"` (AWS Load Balancer Controller) or `"nginx"` (`ingress-nginx`). |
| `alb_controller_chart_version` | `"3.7.1"` | Pinned `eks/aws-load-balancer-controller` Helm chart (`appVersion v3.7.1`). |
| `alb_route_api_directly` | `false` | `false` routes `/` to `frontend-cluster-ip-service:80` (which proxies `/api/` in `frontend/nginx.conf`). `true` adds a second Ingress in group `flowery` routing `/api` -> `api-gateway-cluster-ip-service:8080`. |
| `apply_ansible_ingress` | `true` | `true` applies Ansible's Ingress (`flowery-web`); pass `-e apply_ansible_ingress=false` if an external Ingress (e.g. `terraform/k8s/ingress.yaml`) owns routing. |
| `ingress_rate_limit_rps` / `ingress_rate_limit_burst_multiplier` | `10` / `2` | `ingress-nginx` `/api` rate limit (`10 rps`, burst `20`, returns `503` above burst). |
| `use_rds` | `true` | `true` skips `k8s/sqlserver-*.yaml`, reads RDS credentials from AWS Secrets Manager (`no_log: true`), and creates Secret `flowery-rds`. Ignored in `local_test`. |
| `apply_monitoring` | `false` | `true` creates namespace `monitoring` and applies the explicit 17-file `k8s/monitoring/` list (includes cluster-scoped RBAC). |
| `flowery_k8s_post_rollout_settle_seconds` | `15` | Post-rollout pause before final readiness check so probe-less `.NET` pods finish startup migrations or surface crashes. |
| `acm_certificate_arn` | `""` | Non-empty enables HTTPS `:443` + HTTP->HTTPS redirect on ALB; empty keeps HTTP `:80` only. |

---

## 4. EKS Commands

See [`RUNBOOK-aws-test.md`](RUNBOOK-aws-test.md) for the full ordered AWS test
checklist (including pre-deploy blockers and `eks-destroy.yml`-before-`terraform
destroy` teardown).

```bash
cd ansible

# Import Terraform outputs into vars/terraform_outputs.yml
./scripts/import-terraform-outputs.sh ../terraform

# Read-only syntax validation
ansible-playbook eks.yml --syntax-check
ansible-playbook eks-destroy.yml --syntax-check
ansible-playbook site.yml --syntax-check

# Default EKS deployment (ALB controller + RDS secret + IRSA SA + Flowery)
ansible-playbook eks.yml -e @vars/vault.prod.yml --ask-vault-pass

# EKS deployment using ingress-nginx instead of ALB
ansible-playbook eks.yml -e ingress_controller=nginx -e @vars/vault.prod.yml --ask-vault-pass

# Run individual stages via tags
ansible-playbook eks.yml --tags cluster
ansible-playbook eks.yml --tags ingress
ansible-playbook eks.yml --tags app -e @vars/vault.prod.yml --ask-vault-pass
ansible-playbook eks.yml --tags monitoring -e apply_monitoring=true

# Destroy Ansible-managed resources BEFORE running `terraform destroy`
ansible-playbook eks-destroy.yml
ansible-playbook eks-destroy.yml -e apply_monitoring=true
```

---

## 5. Traffic Flows

### ALB Mode — Default (`ingress_controller: alb`, `alb_route_api_directly: false`)

```text
Internet
  └──▶ AWS ALB (internet-facing, target-type: ip, HTTP :80 [+ HTTPS :443 if acm_certificate_arn set])
         └── / ──▶ frontend-cluster-ip-service:80 (Nginx SPA)
                     ├── /*     ──▶ React static files (/usr/share/nginx/html)
                     └── /api/  ──▶ api-gateway-cluster-ip-service:8080 (YARP -> 5 .NET microservices)
```

### ALB Mode — Direct API (`ingress_controller: alb`, `alb_route_api_directly: true`)

```text
Internet
  └──▶ AWS ALB (IngressGroup: flowery, target-type: ip)
         ├── /api (order 10, healthcheck /health) ──▶ api-gateway-cluster-ip-service:8080 (YARP)
         └── /    (order 20, healthcheck /)       ──▶ frontend-cluster-ip-service:80 (React SPA)
```

### Nginx Mode (`ingress_controller: nginx` or `local_test: true`)

```text
Internet (NLB) or localhost port-forward (kind NodePort)
  └──▶ ingress-nginx (chart 4.15.1)
         ├── /api/payment/webhook ──▶ api-gateway-cluster-ip-service:8080 (no rate limit, buffering off)
         ├── /api                 ──▶ api-gateway-cluster-ip-service:8080 (10 rps, burst 20 -> HTTP 503)
         └── /                    ──▶ frontend-cluster-ip-service:80      (React SPA)
```

---

## 6. Troubleshooting

| Symptom / Error | Root Cause | Resolution |
|---|---|---|
| `sqlserver-stateful-set-0` in `CrashLoopBackOff` (`Password validation failed ... not complex enough`) | `MSSQL_SA_PASSWORD` had fewer than 8 chars or fewer than 3 of 4 character classes (e.g. old `REPLACE_WITH_STRONG_SA_PASSWORD` had only uppercase + `_`), or contained `;`/`=`. | Use a password with >= 8 chars, >= 3 of `[A-Z]`, `[a-z]`, `[0-9]`, symbol, and no `;` or `=`. `tasks/validate_secrets.yml` now blocks invalid passwords in preflight; delete Secret + StatefulSet/PVC or re-run with fixed `vars/vault.prod.yml` (or `vars/vault.yml` for local `kind`). |
| `.NET` pods (`identity`, `catalog`, `orders`, `address-cart`, `payment`) in `CrashLoopBackOff` right after deploy | Services run `Database.MigrateAsync()` before `app.Run()` with no retry policy and crash if SQL Server / RabbitMQ / Redis are not ready yet. | `roles/flowery_k8s` now waits for SQL Server, Redis (`PING`), and RabbitMQ (`check_port_connectivity`) in Phase 2 before starting app pods. See `proposed-changes/probes-resources.md` to add probes + retries in `k8s/`/`backend/`. |
| `ImagePullBackOff` / `ErrImagePull` on app or infra pods | Docker Hub anonymous pull rate limit (100 pulls/6h), transient WSL DNS issue inside `kind`, or unavailable image tag. | Run `kubectl -n flowery describe pod <pod>` (printed by failure diagnostics). Optionally pre-pull on host and run `kind load docker-image <image> --name flowery-test`. |
| `kind` download hangs or fails from `kind.sigs.k8s.io` | `kind.sigs.k8s.io` is blocked on some networks while `github.com` works. | Download directly from `https://github.com/kubernetes-sigs/kind/releases/latest/download/kind-linux-amd64` (or `sudo apt-get install -y kind`). |
| `[WARNING]: Ansible is being run in a world writable directory, ignoring it as an ansible.cfg source` | Directory has group/world write bits (`0777` is common on WSL `/mnt/c` mounts), causing Ansible to ignore `ansible.cfg` for security. | Keep the repo on the native Linux filesystem (`/home/...`) and run `chmod -R go-w ansible`. |
| `[DEPRECATION WARNING]: Direct access to the environment attribute is deprecated` | Upstream `kubernetes.core` `plugins/action/k8s.py` accesses `self._templar.environment` on `ansible-core >= 2.19/2.22` when `template:` is passed to `kubernetes.core.k8s`. | Fixed in our Ingress tasks by rendering via `lookup('ansible.builtin.template', ...) \| from_yaml_all`. If seen in other `kubernetes.core` modules, it is a harmless upstream collection warning. |

---

## 7. Open Questions (Team Decisions Needed)

1. **ALB vs `ingress-nginx`**: Standardize on AWS Load Balancer Controller (the Kubernetes community ingress-nginx controller was announced as retired: best-effort maintenance until March 2026, with no releases, bug fixes or security patches afterwards; existing deployments keep working; source: https://kubernetes.io/blog/2025/11/11/ingress-nginx-retirement/), or adopt Gateway API? Keep `alb_route_api_directly: false` or switch to `true` with `UseForwardedHeaders`?
2. **RDS details**: Upgrade `db.t3.micro` / `sqlserver-ex` for 5 databases? How should Secrets Manager password rotation sync to Kubernetes (`flowery-rds`)?
3. **ECR vs Docker Hub**: Move `amrnagy74/flowery-*:latest` images to private Amazon ECR with immutable image tags?
4. **Monitoring**: Run `k8s/monitoring/` in-cluster (requires EBS CSI + node sizing bump) or use CloudWatch / Amazon Managed Prometheus?
5. **Jenkins EC2 management**: Should Ansible also configure the Jenkins EC2 host created by `terraform/jenkins.tf`?
6. **Domain and HTTPS**: Which domain will populate `var.domain_name` in Terraform and how will ACM DNS validation be managed?
7. **Ingress ownership and `/api` health check path**: Who owns the ALB `Ingress` — Ansible (`roles/flowery_k8s/templates/ingress-alb.yml.j2`, `Ingress/flowery-web`) or `terraform/k8s/ingress.yaml` (`Ingress/flowery`, requiring `-e apply_ansible_ingress=false`)? If `terraform/k8s/ingress.yaml` is used, how should the `/api` target-group health check path be configured (currently defaults to `/` instead of `/health` on `api-gateway-cluster-ip-service:8080` — unverified on AWS)?

---

## 8. Legacy Single-VM Playbook (`site.yml`)

An earlier single-VM Docker Compose + host Nginx setup (`site.yml`, roles
`common`, `docker`, `flowery_app`, `nginx`) sets `become: true` at the play
level and targets `hosts: flowery_servers`:

```bash
ansible-playbook site.yml --syntax-check
```
