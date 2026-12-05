# Proposal: Add Health Probes, Startup Retry / Ordering, and Resource Budgets to `k8s/`

> **Status:** Proposal only — not applied (`k8s/` and `backend/` are read-only
> outside `ansible/`).

## Confirmed Findings from Real `kind` Test Run

1. **False-positive `rollout status` without probes**:
   In `k8s/`, only `sqlserver-stateful-set.yaml` defines probes and resources.
   All nine Deployments (`frontend`, `api-gateway`, `identity`, `catalog`,
   `payment`, `address-cart`, `orders`, `redis`, `rabbitmq`) have **no**
   `startupProbe`, **no** `readinessProbe`, and **no** `livenessProbe`. As a
   result, `kubectl rollout status deployment` reports `successfully rolled out`
   as soon as the container process starts — even while the `.NET` process exits
   seconds later into `CrashLoopBackOff`.
2. **Confirmed startup crash-loop before SQL Server / RabbitMQ / Redis are ready**:
   All five database-backed `.NET 8` microservices (`identity`, `catalog`,
   `orders`, `address-cart`, `payment`) call
   `await context.Database.MigrateAsync();` synchronously in `Program.cs`
   **before** `app.Run()` (without `EnableRetryOnFailure` or a startup retry
   loop). Whenever those Deployments are applied before SQL Server (`:1433`),
   RabbitMQ (`:5672`), and Redis (`:6379`) are accepting connections, the pods
   immediately crash and enter exponential `CrashLoopBackOff` (`10s`, `20s`,
   `40s`, `80s`...).

> **Mitigation already implemented inside `ansible/`**:
> `roles/flowery_k8s/tasks/main.yml` now deploys in four strict phases — waiting
> for `sqlserver-stateful-set`, `redis` (`redis-cli ping`), and `rabbitmq`
> (`rabbitmq-diagnostics -q check_port_connectivity`) in Phase 2 before creating
> any application Deployment in Phase 3, plus settling and verifying every pod
> is Ready. However, fixing `k8s/` and `backend/` directly is still essential so
> pods also survive cold cluster reboots, node rescheduling, or `kubectl apply`
> runs outside Ansible.

---

## 1. Add `initContainers` or EF Core Retry Policy for Dependency Readiness

### Option A — Kubernetes `initContainers` in the 5 DB-backed `k8s/*-deployment.yaml` files

Add lightweight TCP wait `initContainers` so kubelet holds the `.NET` container
until SQL Server (`:1433`) and RabbitMQ (`:5672`) accept connections:

```yaml
      initContainers:
        - name: wait-for-sqlserver
          image: busybox:1.36
          command:
            - sh
            - -c
            - >-
              until nc -z sqlserver-cluster-ip-service 1433; do
                echo "Waiting for SQL Server on 1433...";
                sleep 3;
              done
        - name: wait-for-rabbitmq
          image: busybox:1.36
          command:
            - sh
            - -c
            - >-
              until nc -z rabbitmq-cluster-ip-service 5672; do
                echo "Waiting for RabbitMQ on 5672...";
                sleep 3;
              done
```

*(When migrating to RDS per `rds-connection-strings.md`, replace
`sqlserver-cluster-ip-service` with `$(RDS_ENDPOINT)` and `$(RDS_PORT)` from
Secret `flowery-rds`.)*

### Option B — Application-level resilience in `backend/` (Recommended alongside Option A)

1. Enable transient SQL Server retries in every `UseSqlServer(...)` call:
   ```csharp
   options.UseSqlServer(connectionString, sql =>
       sql.EnableRetryOnFailure(
           maxRetryCount: 6,
           maxRetryDelay: TimeSpan.FromSeconds(10),
           errorNumbersToAdd: null));
   ```
2. Wrap startup `await context.Database.MigrateAsync()` in `Program.cs` with a
   bounded backoff retry (e.g. 10 attempts over ~60s) so cold boots against
   SQL Server or RDS `db.t3.micro` never crash the process on the first attempt.

---

## 2. Verified Health Endpoints & Probe Design

`backend/src/Shared/Extensions/HealthCheckExtensions.cs` maps an anonymous
`GET /health` endpoint across the `.NET` services (`MapSharedHealthChecks`):
- `api-gateway`: `/health` checks only the gateway process (does not fan out).
- `identity` (and DB-backed services): `/health` includes `AddDbContextCheck`
  (returns HTTP `503` when SQL Server/RDS is unreachable).
  - **Caution:** Do **not** use a DB-checking `/health` endpoint as a
    `livenessProbe`, or a brief DB blip will cause Kubernetes to restart all
    backend pods simultaneously. Use `/health` for `startupProbe` and
    `readinessProbe`, and use `tcpSocket` on `:8080` (or a DB-free
    `/health/live` endpoint) for `livenessProbe`.

### `.NET 8` Microservices (`identity`, `catalog`, `payment`, `address-cart`, `orders`) and `api-gateway`

```yaml
          startupProbe:
            httpGet:
              path: /health
              port: 8080
            failureThreshold: 30
            periodSeconds: 5
          readinessProbe:
            httpGet:
              path: /health
              port: 8080
            periodSeconds: 10
            timeoutSeconds: 3
            failureThreshold: 3
          livenessProbe:
            tcpSocket:
              port: 8080
            periodSeconds: 20
            timeoutSeconds: 3
            failureThreshold: 3
          resources:
            requests:
              cpu: "100m"
              memory: "256Mi"
            limits:
              cpu: "500m"
              memory: "512Mi"
```

### `frontend` (Nginx serving React SPA on port `80`)

```yaml
          readinessProbe:
            httpGet:
              path: /
              port: 80
            periodSeconds: 10
          livenessProbe:
            httpGet:
              path: /
              port: 80
            periodSeconds: 20
          resources:
            requests:
              cpu: "25m"
              memory: "32Mi"
            limits:
              cpu: "200m"
              memory: "128Mi"
```

### `redis` (port `6379`)

```yaml
          readinessProbe:
            exec:
              command: ["redis-cli", "ping"]
            periodSeconds: 10
          livenessProbe:
            tcpSocket:
              port: 6379
            periodSeconds: 20
          resources:
            requests:
              cpu: "50m"
              memory: "64Mi"
            limits:
              cpu: "250m"
              memory: "256Mi"
```

### `rabbitmq` (port `5672`)

```yaml
          startupProbe:
            exec:
              command: ["rabbitmq-diagnostics", "-q", "check_port_connectivity"]
            failureThreshold: 24
            periodSeconds: 5
          readinessProbe:
            exec:
              command: ["rabbitmq-diagnostics", "-q", "check_port_connectivity"]
            periodSeconds: 15
            timeoutSeconds: 5
          livenessProbe:
            tcpSocket:
              port: 5672
            initialDelaySeconds: 30
            periodSeconds: 20
          resources:
            requests:
              cpu: "100m"
              memory: "256Mi"
            limits:
              cpu: "500m"
              memory: "512Mi"
```

Total app baseline requests with these numbers: **~0.88 vCPU, ~1.9 GiB RAM**
(see [sizing.md](sizing.md) for node headroom with `kube-system` + monitoring).
