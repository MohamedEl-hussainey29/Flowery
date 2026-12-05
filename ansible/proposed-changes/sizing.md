# Proposal: Cluster and RDS Sizing Risk Assessment

> **Status:** Analysis & proposal only — not applied.

## 1. EKS Worker Nodes: `2x t3.medium` (`terraform/eks.tf`)

Each `t3.medium` provides **2 vCPU / 4 GiB RAM**, of which EKS reserves ~0.7
GiB for OS + kubelet (`~3.3 GiB` allocatable RAM) and AWS VPC CNI enforces a
hard limit of **17 pods per node** (`34` pods total across 2 nodes, assuming no
prefix delegation).

### Estimated Pod Count and Memory Footprint

| Component | Pods | Est. Memory (steady / peak) |
|---|---|---|
| `kube-system` (`aws-node` x2, `kube-proxy` x2, `coredns` x2, `aws-load-balancer-controller` x2) | ~8 | ~0.7–1.0 GiB |
| Flowery app (6 `.NET 8` services + `frontend` + `redis` + `rabbitmq`) | 9 | ~1.9–3.2 GiB |
| Optional monitoring (`prometheus`, `grafana`, `alertmanager`, `kube-state-metrics`, `node-exporter` x2) | 6 | ~0.9–1.8 GiB |
| **Total (app + kube-system + monitoring)** | **~23** | **~3.5–6.0 GiB** |

### Risks

1. **Tight memory headroom (`~6.6 GiB` allocatable across 2 nodes)**:
   - Running the app **plus** `k8s/monitoring/` leaves almost no headroom for
     rolling updates (surge pods) or Prometheus scrape/compaction spikes.
   - `t3.medium` is burstable CPU; sustained `.NET` JIT compilation + cold-start
     EF Core migrations + Prometheus scraping can exhaust CPU credits.
2. **In-cluster SQL Server will NOT fit**: If anyone runs with `use_rds=false`,
   `k8s/sqlserver-stateful-set.yaml` requires `2–4 GiB` RAM on a single node,
   which leaves almost nothing for other pods on `t3.medium`.
3. **Pod cap near rolling updates**: At ~23 steady-state pods out of 34 max
   (with 2 nodes), a single node loss drops capacity to 17 pods — **below** the
   steady-state pod count, causing pods to remain `Pending` until the
   Auto Scaling Group launches a replacement node.

### Proposed Options (for team decision)

- **Option A (Recommended if monitoring runs in-cluster):** Increase node group
  to `t3.large` (2 vCPU / 8 GiB, 35 pods/node) with `desired_size = 2`,
  `min_size = 2`, `max_size = 4`.
- **Option B (Lower change if staying on `t3.medium`):** Bump `desired_size`
  from `2` to `3` (`~10 GiB` allocatable, 51 max pods) and set strict memory
  requests/limits on app and monitoring pods.
- **Option C (Minimal cost / dev-only):** Keep `2x t3.medium`, leave
  `apply_monitoring: false`, and rely on RDS (`use_rds: true`).

## 2. RDS Instance: `sqlserver-ex` on `db.t3.micro` (`terraform/rds.tf`)

`terraform/rds.tf` provisions:
- `engine = "sqlserver-ex"` `15.00` (SQL Server Express Edition)
- `instance_class = "db.t3.micro"` (2 vCPU burstable, **1 GiB RAM**)
- `allocated_storage = 20` GiB, `backup_retention_period = 1`,
  `skip_final_snapshot = true`, `deletion_protection = false`, Single-AZ.

### Risks

1. **1 GiB RAM for 5 databases**: Flowery hosts 5 separate databases
   (`FloweAppAuthDb`, `FloweAppCatalogDb`, `FloweAppAddressCartDb`,
   `FloweAppOrdersDb`, `FloweAppPaymentDb`) on one SQL Server instance. SQL
   Server Express itself is capped at 1,410 MiB buffer pool and 10 GiB per
   database, and on `db.t3.micro` the OS + SQL Server share only **1 GiB RAM**.
   Concurrent startup EF Core migrations across all 5 pods can trigger severe
   paging, connection timeouts, or slow queries.
2. **AWS RDS `db.t3.micro` availability/support for SQL Server**: Verify in
   `us-east-1` that `db.t3.micro` is supported for `sqlserver-ex` `15.00` (some
   regions/versions require `db.t3.small` = 2 GiB RAM as the minimum class for
   SQL Server Express).
3. **No high availability / data durability safeguards**: `sqlserver-ex` does
   not support Multi-AZ, `backup_retention_period = 1` gives only 1 day of
   backups, and `skip_final_snapshot = true` + `deletion_protection = false`
   means `terraform destroy` permanently deletes all data.

### Proposed Options (for team decision)

- **Dev / Demo:** Upgrade at least to `db.t3.small` (2 GiB RAM) if `db.t3.micro`
  is unsupported or thrashes during 5-service startup migrations.
- **Production:** Move to `sqlserver-web` or `sqlserver-se` (if Multi-AZ is
  needed), enable `deletion_protection = true`, `skip_final_snapshot = false`,
  and increase `backup_retention_period` (e.g. 7+ days).
