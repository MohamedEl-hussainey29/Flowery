# Proposal: Wire `k8s/` Deployments to RDS (`flowery-rds` Secret)

> **Status:** Proposal only — not applied.
>
> When `use_rds: true` (the new Ansible default matching `terraform/rds.tf`),
> Ansible skips `k8s/sqlserver-*.yaml` and creates Kubernetes Secret
> `flowery-rds` in namespace `flowery` with keys:
> - `endpoint` (from `terraform output rds_endpoint`)
> - `port` (`"1433"`)
> - `username` (from AWS Secrets Manager, Terraform sets `"shopadmin"`)
> - `password` (from AWS Secrets Manager, RDS-managed master password)

## Current Problem

Five Deployments in `k8s/` currently hardcode the in-cluster SQL Server service
and `sa` user:

| File | Env Var | Database Name |
|---|---|---|
| `k8s/identity-deployment.yaml` | `ConnectionStrings__AuthDatabase` | `FloweAppAuthDb` |
| `k8s/catalog-deployment.yaml` | `ConnectionStrings__CatalogDatabase` | `FloweAppCatalogDb` |
| `k8s/payment-deployment.yaml` | `ConnectionStrings__PaymentDatabase` | `FloweAppPaymentDb` |
| `k8s/address-cart-deployment.yaml` | `ConnectionStrings__AddressCartDatabase` | `FloweAppAddressCartDb` |
| `k8s/orders-deployment.yaml` | `ConnectionStrings__OrdersDatabase` | `FloweAppOrdersDb` |

And `k8s/configmap.yaml` sets `SQL_SERVER: "sqlserver-cluster-ip-service"`.

If `use_rds=true` is deployed without updating these manifests, pods will fail
to connect to `sqlserver-cluster-ip-service` (which is no longer deployed).

## Proposed Diff Pattern (apply to all 5 Deployments)

Example for `k8s/identity-deployment.yaml` (repeat with each service's
`ConnectionStrings__*` key and database name from the table above):

```diff
--- a/k8s/identity-deployment.yaml
+++ b/k8s/identity-deployment.yaml
@@ -25,13 +25,28 @@ spec:
                   name: flowery-config
                   key: ASPNETCORE_ENVIRONMENT
 
-            - name: MSSQL_SA_PASSWORD
+            - name: RDS_ENDPOINT
               valueFrom:
                 secretKeyRef:
-                  name: flowery-secrets
-                  key: MSSQL_SA_PASSWORD
+                  name: flowery-rds
+                  key: endpoint
+            - name: RDS_PORT
+              valueFrom:
+                secretKeyRef:
+                  name: flowery-rds
+                  key: port
+            - name: RDS_USERNAME
+              valueFrom:
+                secretKeyRef:
+                  name: flowery-rds
+                  key: username
+            - name: RDS_PASSWORD
+              valueFrom:
+                secretKeyRef:
+                  name: flowery-rds
+                  key: password
             - name: ConnectionStrings__AuthDatabase
-              value: "Server=sqlserver-cluster-ip-service;Database=FloweAppAuthDb;User Id=sa;Password=$(MSSQL_SA_PASSWORD);TrustServerCertificate=True"
+              value: "Server=$(RDS_ENDPOINT),$(RDS_PORT);Database=FloweAppAuthDb;User Id=$(RDS_USERNAME);Password=$(RDS_PASSWORD);Encrypt=True;TrustServerCertificate=True"
```

And in `k8s/configmap.yaml`, remove the unused `SQL_SERVER` key (or update it
if any script reads it) so it does not mislead operators.

## Important Caveats to Check Before Applying

1. **Env var ordering matters for `$(VAR)` expansion**: Kubernetes only expands
   `$(RDS_ENDPOINT)`, `$(RDS_PORT)`, `$(RDS_USERNAME)`, and `$(RDS_PASSWORD)`
   if they are defined **earlier** in the same container's `env:` list.
2. **Special characters in RDS-managed password**: AWS RDS
   `manage_master_user_password = true` excludes `/`, `@`, `"`, and space,
   but **can** generate `;` or `'` depending on engine rules. In ADO.NET /
   Microsoft.Data.SqlClient connection strings, an unquoted `;` inside
   `Password=...` breaks parsing. Either build the connection string in code
   with `SqlConnectionStringBuilder` (best) or wrap the password value in
   double quotes (or verify the generated secret contains no `;`).
3. **Removing `MSSQL_SA_PASSWORD` reference**: Once the 5 Deployments switch to
   `flowery-rds`, `MSSQL_SA_PASSWORD` is no longer needed by those pods (it is
   still required only if running in-cluster SQL Server with `use_rds=false` or
   `local_test=true`). Consider using Kustomize overlays (`base/` + `eks-rds/`
   vs `local-sqlserver/`) so local `kind` testing keeps working without manual
   edits.
4. **Startup EF Core migrations**: All 5 services call
   `context.Database.MigrateAsync()` on startup. The RDS master user
   `shopadmin` has permissions to create databases and tables on
   `sqlserver-ex`, so initial boot will create all 5 databases automatically,
   but simultaneous cold-start migrations against `db.t3.micro` may time out
   (see `sizing.md`).
5. **TLS verification**: `Encrypt=True;TrustServerCertificate=True` encrypts
   in-transit traffic without bundling the AWS RDS root CA bundle into the
   container image. For strict certificate validation in production, install
   the AWS RDS regional CA bundle into the `.NET` container trust store and set
   `TrustServerCertificate=False`.
6. **Secret rotation**: RDS managed secrets rotate in AWS Secrets Manager
   (default 7 days if enabled). Re-running `ansible-playbook eks.yml --tags app`
   refreshes `flowery-rds` (pods still need a rollout restart to pick up new
   env values). For automatic sync without re-running Ansible, consider
   External Secrets Operator (ESO) or the AWS Secrets Store CSI Driver.
