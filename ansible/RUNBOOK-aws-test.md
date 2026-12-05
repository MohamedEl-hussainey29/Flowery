# AWS Paid Test Window Runbook (EKS + RDS + ALB)

Short, ordered checklist for the **AWS account owner** running a time-boxed
paid test of Flowery in `us-east-1`. Keep the window tight and follow the
teardown order at the end so no billable resources are left behind.

---

## 1. Before You Start (Account, Billing Alert & Window Timer)

- [ ] **Pull latest code** and check your working tree:
  ```bash
  git pull
  git status
  ```
- [ ] **Confirm AWS account identity and region (`us-east-1`)**:
  ```bash
  export AWS_DEFAULT_REGION=us-east-1
  aws sts get-caller-identity
  aws configure get region
  ```
  Verify the `Account` ID is your intended test account and the region is
  `us-east-1`.
  > **Profile note:** `aws_profile` in `ansible/vars/eks.yml` defaults to `""`
  > (empty), which uses the default AWS credentials chain or SSO. If you use a
  > named profile, pass `-e aws_profile=NAME` to `ansible-playbook` commands
  > and `--profile NAME` to `aws` CLI commands.
- [ ] **Set a billing alert BEFORE creating anything**:
  In the AWS Management Console (**Billing and Cost Management -> Budgets** or
  **CloudWatch Billing Alarms** in `us-east-1`), create a low-threshold cost
  budget with email notifications for actual and forecasted spend.
- [ ] **Record the start time** (so you can track exact billable duration):
  ```bash
  date -u +"Start UTC: %Y-%m-%dT%H:%M:%SZ"
  ```
  `Start time: ___________________________`

---

## 2. Provision AWS Infrastructure (`terraform apply`)

> **Tip:** Apply the two Terraform-side blockers from **Section 4** (IRSA trust
> `flowery:flowery-app` and the `aws-ebs-csi-driver` add-on) *before* running
> `terraform apply` so you do not have to apply twice.

- [ ] **Apply Terraform** from `terraform/`:
  ```bash
  cd terraform
  terraform init
  terraform apply
  ```
- [ ] **Wait for EKS to become `ACTIVE` and RDS to become `available`**:
  ```bash
  aws eks wait cluster-active --name flowery-eks --region us-east-1
  aws eks describe-cluster --name flowery-eks --region us-east-1 \
    --query 'cluster.status' --output text
  # Expect: ACTIVE

  aws rds wait db-instance-available --db-instance-identifier flowery-db --region us-east-1
  aws rds describe-db-instances --db-instance-identifier flowery-db --region us-east-1 \
    --query 'DBInstances[0].DBInstanceStatus' --output text
  # Expect: available
  ```

---

## 3. Configure `kubeconfig` & Verify Cluster Context

- [ ] **Update local `kubeconfig`** for `flowery-eks` (add `--profile NAME`
  if using a named profile):
  ```bash
  aws eks update-kubeconfig --name flowery-eks --region us-east-1
  ```
- [ ] **Confirm worker nodes are `Ready`** (`2x t3.medium`):
  ```bash
  kubectl get nodes -o wide
  ```
- [ ] **Confirm the current context is EKS and NOT a `kind` context**:
  ```bash
  kubectl config current-context
  # Must contain ':cluster/flowery-eks' and MUST NOT start with 'kind-'
  ```

---

## 4. Known Blockers to Fix BEFORE Running Ansible

Review [`proposed-changes/README.md`](proposed-changes/README.md). Resolve all
blockers below before running Ansible `--tags app`:

- [ ] **IRSA trust must be `flowery:flowery-app`** —
  [`proposed-changes/terraform-irsa-and-cluster.md`](proposed-changes/terraform-irsa-and-cluster.md)
  & [`proposed-changes/service-account.md`](proposed-changes/service-account.md):
  `terraform/irsa.tf` currently trusts `default:flowery-app`, while Ansible
  creates `ServiceAccount` `flowery-app` in namespace `flowery`. Update
  `namespace_service_accounts = ["flowery:flowery-app"]` in `terraform/irsa.tf`
  (re-run `terraform apply` if already applied), and attach
  `serviceAccountName: flowery-app` to Deployments that access S3.
- [ ] **EBS CSI driver add-on & default `StorageClass`** —
  [`proposed-changes/terraform-irsa-and-cluster.md`](proposed-changes/terraform-irsa-and-cluster.md):
  `terraform/eks.tf` does not yet provision the `aws-ebs-csi-driver` add-on
  (or its IRSA role `kube-system:ebs-csi-controller-sa` and a default `gp3`
  `StorageClass`). Without it, any `PersistentVolumeClaim` (`apply_monitoring=true`
  or `use_rds=false`) stays `Pending` indefinitely.
- [ ] **Backend connection strings pointing to RDS** —
  [`proposed-changes/rds-connection-strings.md`](proposed-changes/rds-connection-strings.md):
  With default `use_rds: true`, Ansible skips `k8s/sqlserver-*.yaml` and creates
  Secret `flowery-rds` from AWS Secrets Manager. However, the five backend
  Deployments in `k8s/` (`identity`, `catalog`, `payment`, `address-cart`,
  `orders`) still hardcode `Server=sqlserver-cluster-ip-service;...;User Id=sa`
  and will crash on startup `Database.MigrateAsync()` until updated to read
  `flowery-rds`. (Also review
  [`proposed-changes/probes-resources.md`](proposed-changes/probes-resources.md)
  and [`proposed-changes/sizing.md`](proposed-changes/sizing.md) if `db.t3.micro`
  struggles with five simultaneous cold-start migrations.)
- [ ] **Real `vars/vault.prod.yml` filled & encrypted outside git** —
  [`vars/vault.prod.yml.example`](vars/vault.prod.yml.example):
  Copy `vars/vault.prod.yml.example` to `vars/vault.prod.yml` (gitignored in
  `ansible/.gitignore`, or keep the file outside the repository tree), replace
  every `REPLACE_WITH_*` / `CHANGE_ME` placeholder with real values
  (`MSSQL_SA_PASSWORD` >= 8 chars, >= 3 character classes, no `;` or `=`;
  `Jwt__SecretKey` >= 32 chars; valid `firebase_credentials_json`), and encrypt.
  Never run the real cluster with `vars/vault.yml` (local `kind` dummy data only):
  ```bash
  cd ansible
  cp vars/vault.prod.yml.example vars/vault.prod.yml
  # Edit vars/vault.prod.yml with real credentials (never commit; never use vars/vault.yml or vars/vault.yml.example)
  ansible-vault encrypt vars/vault.prod.yml
  ```
- [ ] **Single Ingress owner (never apply both Ingresses)** —
  [`proposed-changes/terraform-k8s-ingress-yaml.md`](proposed-changes/terraform-k8s-ingress-yaml.md):
  Only **one** Ingress must own traffic. Applying both
  `terraform/k8s/ingress.yaml` (`Ingress/flowery`) and Ansible's default
  `Ingress/flowery-web` provisions **two separate internet-facing ALBs** (double
  cost). Either let Ansible own Ingress (default — do **not** apply
  `terraform/k8s/ingress.yaml`), or pass `-e apply_ansible_ingress=false` on
  Step 5.4 if using `terraform/k8s/ingress.yaml` (note its `/api` target-group
  health check path is still unverified on AWS).

---

## 5. Ansible Run Order (One Stage at a Time)

Run all commands below from `ansible/` (`cd ansible`). By default `aws_profile`
is empty (default AWS credentials chain / SSO); if you use a named profile,
pass `-e aws_profile=NAME` to `ansible-playbook` (and `--profile NAME` to
`aws` CLI commands).

### Step 5.1 — Import Terraform Outputs

- [ ] Run:
  ```bash
  ./scripts/import-terraform-outputs.sh ../terraform
  ```
- [ ] **Check after**:
  - `vars/terraform_outputs.yml` is written with mode `0600` (gitignored).
  - The printed summary shows `non-empty` for `vpc_id`, `cluster_name`,
    `rds_endpoint`, `rds_secret_arn`, `s3_bucket`, `app_irsa_role_arn`, and
    `lb_controller_role_arn` (`acm_certificate_arn` may be `empty` for HTTP-only
    testing). Never print secret contents in logs.

### Step 5.2 — Cluster Preflight (`--tags cluster`, read-only)

- [ ] Run:
  ```bash
  ansible-playbook eks.yml --tags cluster
  ```
  > With default `create_cluster: false`, `--tags cluster` is read-only against
  > AWS and EKS: it validates local CLI tools, `aws sts get-caller-identity`,
  > EKS `ACTIVE` status, kubeconfig context (rejects `kind-*`), and node
  > readiness.
- [ ] **Check after**:
  - Play finishes with `failed=0`.
  - Context targets `flowery-eks` and all worker nodes report `Ready`.

### Step 5.3 — Ingress Controller (`--tags ingress`)

- [ ] Run:
  ```bash
  ansible-playbook eks.yml --tags ingress
  ```
- [ ] **Check after**:
  - Play finishes with `failed=0`.
  - AWS Load Balancer Controller Helm release is deployed and controller pods
    are `Running` and `Ready` in `kube-system`:
    ```bash
    helm list -n kube-system
    kubectl get pods -n kube-system -l app.kubernetes.io/name=aws-load-balancer-controller
    ```

### Step 5.4 — Application Stack (`--tags app`)

- [ ] Run:
  ```bash
  ansible-playbook eks.yml --tags app -e @vars/vault.prod.yml --ask-vault-pass
  ```
- [ ] **Check after**:
  - Play finishes with `failed=0`.
  - Confirm `ServiceAccount` `flowery-app` and Secrets (`flowery-secrets`,
    `firebase-credentials`, `flowery-rds`) exist (metadata only — never dump
    secret values):
    ```bash
    kubectl get sa,secret -n flowery
    ```
  - All pods in `flowery` (`redis`, `rabbitmq`, 5 backend `.NET` services,
    `api-gateway`, `frontend`) are `Running` / `Ready` with zero crash-loops.
  - `Ingress/flowery-web` received an ALB DNS hostname (or skipped when
    `-e apply_ansible_ingress=false` is used).

---

## 6. Verification Commands

- [ ] **Check pods, ingress address, and HTTP endpoints**:
  ```bash
  # 1. All application pods Ready
  kubectl get pods -n flowery -o wide

  # 2. Ingress resource and ALB hostname
  #    Default (Ansible Ingress): query 'flowery-web'.
  #    If terraform/k8s/ingress.yaml was used (-e apply_ansible_ingress=false),
  #    replace 'flowery-web' below with 'flowery' (Ingress/flowery).
  kubectl get ingress -n flowery
  ALB_HOST="$(kubectl get ingress flowery-web -n flowery \
    -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"
  echo "ALB DNS: ${ALB_HOST}"

  # 3. Wait ~1-3 minutes for DNS + ALB target group health checks, then test:
  curl -i "http://${ALB_HOST}/"
  curl -i "http://${ALB_HOST}/api/catalog/"
  ```
  Expected: `GET /` returns `HTTP/1.1 200 OK` (React SPA via `frontend` Nginx),
  and `GET /api/catalog/` reaches the YARP API Gateway / CatalogService (no
  `502`/`503`/`504` gateway errors).

---

## 7. After Testing: Teardown & Console Verification

> **CRITICAL — Run `eks-destroy.yml` BEFORE `terraform destroy`!**
> The AWS Load Balancer Controller provisions an internet-facing ALB, Target
> Groups, and Security Group rules *outside* Terraform state. If you run
> `terraform destroy` first (or delete the controller before namespace
> `flowery`), the ALB can survive in AWS, block VPC/subnet deletion, and **keep
> costing money**.

- [ ] **Step 7.1 — Delete Kubernetes workloads & ALB cleanly via Ansible**:
  First, check that no leftover Ingress remains in the `default` namespace from
  older (pre-`a5f7b7d`) applies of `terraform/k8s/ingress.yaml` — delete it
  *before* running `eks-destroy.yml` while `aws-load-balancer-controller` is
  still active:
  ```bash
  kubectl get ingress -n default
  # If 'flowery' is present in 'default', remove it first so its ALB is deleted:
  # kubectl delete ingress flowery -n default
  ```
  Then run `eks-destroy.yml`:
  ```bash
  cd ansible
  ansible-playbook eks-destroy.yml
  # Pass '-e apply_monitoring=true' if monitoring was enabled during the test
  ```
  Wait until no `k8s-flowery-*` ALB remains in `us-east-1`:
  ```bash
  aws elbv2 describe-load-balancers --region us-east-1 \
    --query 'LoadBalancers[].{Name:LoadBalancerName,State:State.Code,DNS:DNSName}' \
    --output table
  ```
- [ ] **Step 7.2 — Empty the S3 media bucket** if any test objects were
  uploaded (otherwise `terraform destroy` may fail to delete a non-empty bucket).
- [ ] **Step 7.3 — Destroy Terraform-managed AWS resources**:
  ```bash
  cd ../terraform
  terraform destroy
  ```
- [ ] **Step 7.4 — Confirm in the AWS Console (region: `us-east-1`)** that
  **everything** is gone:
  - [ ] **EKS -> Clusters**: `flowery-eks` and its managed node group are deleted.
  - [ ] **EC2 -> Instances**: Worker nodes (`t3.medium`) and Jenkins EC2 host
    are `Terminated` (none `Running` or `Stopped`).
  - [ ] **EC2 -> Load Balancers & Target Groups**: Zero ALBs / NLBs and zero
    orphaned `k8s-flowery-*` Target Groups remain.
  - [ ] **EC2 -> Elastic Block Store -> Volumes & Snapshots**: Zero `available`
    or orphaned EBS volumes remain.
  - [ ] **RDS -> Databases & Snapshots** (plus **Secrets Manager**):
    `flowery-db` is deleted and no unwanted snapshots remain.
  - [ ] **S3 -> Buckets**: `flowery-images-*` bucket is deleted.
  - [ ] *(Quick extra check)*: **EC2 -> Elastic IPs / NAT Gateways** and
    **CloudWatch -> Log groups** (`/aws/eks/flowery-eks/*`) have no leftover
    billable resources.
- [ ] **Record the end time**:
  ```bash
  date -u +"End UTC: %Y-%m-%dT%H:%M:%SZ"
  ```
  `End time: ___________________________`

---

## 8. Estimated Billable AWS Items (No Prices — Check Current `us-east-1` Rates)

All items below accrue charges while provisioned (check the AWS Pricing
Calculator / Cost Explorer for current `us-east-1` rates):

- **Amazon EKS Control Plane**: Hourly per-cluster charge while `flowery-eks`
  exists (plus extended-support hourly surcharge if applicable to the cluster's
  Kubernetes version).
- **Amazon EC2 Worker Nodes**: Compute charges for the `2x t3.medium` managed
  node group instances (plus `t3` Unlimited CPU credit surcharges if credits are
  exhausted).
- **Amazon EC2 Jenkins Instance**: Compute charges for the Jenkins EC2 host
  provisioned by `terraform/jenkins.tf`.
- **Amazon EBS Volumes**: Prorated storage (`gp2`/`gp3`) for EKS worker node
  root volumes, Jenkins root volume, and any EBS CSI PVC volumes (e.g., if
  monitoring or in-cluster SQL Server is enabled).
- **Public IPv4 Addresses**: Hourly per-IP charge for public IPv4 addresses
  attached to public-subnet worker nodes, the Jenkins instance, and
  internet-facing ALB ENIs.
- **AWS Application Load Balancer (ALB)** *(or NLB if `ingress_controller=nginx`)*:
  Hourly load balancer charge + Load Balancer Capacity Unit (LCU) usage while
  `Ingress/flowery-web` (or `Ingress/flowery`) exists.
- **Amazon RDS for SQL Server Express (`flowery-db`)**: Hourly DB instance
  charge (`db.t3.micro` or configured class) + allocated DB storage + backup
  storage beyond allowance.
- **AWS Secrets Manager**: Prorated per-secret monthly charge + API request
  charges for the RDS-managed master password secret.
- **Amazon S3 (`flowery-images-*`)**: Storage and `PUT`/`GET`/`LIST` request
  charges.
- **Data Transfer, CloudWatch Logs & KMS**: Cross-AZ traffic (ALB/pods/RDS),
  internet egress, CloudWatch log ingestion/retention (if enabled), and KMS API
  requests beyond free tier.
