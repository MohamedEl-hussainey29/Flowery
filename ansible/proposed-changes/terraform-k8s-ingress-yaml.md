# Proposal: Align or Retire `terraform/k8s/ingress.yaml` and `install-alb-controller.ps1`

> **Status:** Proposal only — not applied. Verified against `origin/main` at
> commit `a5f7b7d` (*"Switch ALB ingress to HTTP and align services with
> flowery namespace"*). Ansible does **not** apply `terraform/k8s/ingress.yaml`
> (nor `k8s/ingress-service.yaml`); by default,
> `roles/flowery_k8s/templates/ingress-alb.yml.j2` renders `Ingress/flowery-web`.

> **WARNING: Never apply both `terraform/k8s/ingress.yaml` (`Ingress/flowery`)
> and Ansible's Ingress (`Ingress/flowery-web`) at the same time.** Because
> `terraform/k8s/ingress.yaml` has no `alb.ingress.kubernetes.io/group.name`
> annotation while Ansible sets `group.name: flowery`, AWS Load Balancer
> Controller will provision **two separate internet-facing ALBs** (doubling
> hourly ALB, LCU, and public IPv4 charges and creating two DNS entry points).

## Status of Issues in `terraform/k8s/ingress.yaml` (at `a5f7b7d`)

1. **[FIXED in `a5f7b7d`] Missing `metadata.namespace`**: `namespace: flowery`
   is now set.
2. **[FIXED in `a5f7b7d`] Nonexistent backend Service `flowery-web`**: Paths
   now point to real Services in `flowery` (`/api` ->
   `api-gateway-cluster-ip-service:8080`, `/` ->
   `frontend-cluster-ip-service:80`).
3. **[FIXED in `a5f7b7d`] Unreplaced placeholder `ACM_CERT_ARN`**: Removed.
4. **[FIXED in `a5f7b7d`] Forced HTTPS when `domain_name` is empty**:
   `listen-ports` is now `'[{"HTTP":80}]'` and `ssl-redirect` was removed.
5. **[STILL OPEN — dormant while HTTP-only] ACM validation not automated**:
   `terraform/acm.tf` creates the certificate with `validation_method = "DNS"`
   but defines no `aws_acm_certificate_validation` resource. Once `domain_name`
   is set and HTTPS `:443` is re-enabled, DNS CNAME records from
   `terraform output acm_validation_records` must be validated (`ISSUED`)
   before attaching `certificate-arn`.
6. **[NEW in `a5f7b7d` — unverified, needs AWS] No `healthcheck-path` for the
   `/api` target group**: `ingress.yaml` routes `/api` directly to
   `api-gateway-cluster-ip-service:8080` without setting
   `alb.ingress.kubernetes.io/healthcheck-path`. ALB target groups default to
   `GET /` expecting HTTP `200`, whereas the gateway's health endpoint is
   `/health`. If YARP responds `404` on `/`, the `/api` target group will be
   marked `unhealthy` (`503` on `/api`) unless `/api` uses
   `healthcheck-path: /health` (via a separate Ingress in an `IngressGroup` or
   Service-level annotation) or `alb.ingress.kubernetes.io/success-codes`
   includes `404`. *(Unverified; requires live AWS ALB test.)*
7. **[NEW in `a5f7b7d`] No `group.name` annotation (creates its own ALB)**:
   `Ingress/flowery` sets no `alb.ingress.kubernetes.io/group.name`, so it
   provisions its own standalone ALB and cannot share one ALB with a separate
   `/api` Ingress (for per-service `healthcheck-path`) or with Ansible's
   `Ingress/flowery-web`.

## Problems Found in `terraform/k8s/install-alb-controller.ps1` (STILL OPEN)

- **[STILL OPEN]** Hardcodes `--set clusterName=flowery-eks` instead of reading
  `terraform output -raw cluster_name`.
- **[STILL OPEN]** Omits `--set region=...` (relies on IMDS from worker nodes;
  explicit `region` is safer and required in IMDSv2 hop-limit-1 setups).
- **[STILL OPEN]** Does not pin `--version` for the
  `eks/aws-load-balancer-controller` Helm chart.
- **[STILL OPEN]** Uses `helm install` (fails on re-runs instead of skipping or
  using `helm upgrade --install`).

## Recommended Action

Pick **one** Ingress owner before testing on AWS (never apply both):

- **Option A — Ansible owns Ingress (default)**: Do not run
  `kubectl apply -f terraform/k8s/ingress.yaml` (remove it and
  `install-alb-controller.ps1`, or mark them reference-only). `ansible/eks.yml`
  installs `aws-load-balancer-controller` (`3.7.1`) and renders
  `Ingress/flowery-web` (plus optional `Ingress/flowery-api` with
  `healthcheck-path: /health` in `group.name: flowery` when
  `alb_route_api_directly=true`).
- **Option B — `terraform/k8s/ingress.yaml` owns Ingress**: Run Ansible with
  `-e apply_ansible_ingress=false` so Ansible skips `Ingress/flowery-web`, and
  configure a valid `/health` check for the `/api` target group (for example by
  splitting `/api` and `/` into two Ingresses sharing `group.name: flowery`).
