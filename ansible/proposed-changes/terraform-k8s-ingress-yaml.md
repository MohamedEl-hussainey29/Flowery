# Proposal: Fix or Remove `terraform/k8s/ingress.yaml` and `install-alb-controller.ps1`

> **Status:** Proposal only — not applied. Ansible does **not** apply
> `terraform/k8s/ingress.yaml` (nor `k8s/ingress-service.yaml`). Instead,
> `roles/flowery_k8s/templates/ingress-alb.yml.j2` renders the ALB Ingress
> dynamically.

## Problems Found in `terraform/k8s/ingress.yaml`

1. **Missing `metadata.namespace`**: Without `namespace: flowery`, `kubectl apply`
   creates the Ingress in the `default` namespace, where none of Flowery's
   Services exist.
2. **Nonexistent backend Service `flowery-web`**: The actual Service defined in
   `k8s/frontend-cluster-ip-service.yaml` is `frontend-cluster-ip-service` on
   port `80` in namespace `flowery`.
3. **Unreplaced placeholder `ACM_CERT_ARN`**:
   `alb.ingress.kubernetes.io/certificate-arn: ACM_CERT_ARN` is a literal
   placeholder string and will fail ALB reconciliation.
4. **Forced HTTPS when `domain_name` is empty by default**:
   In `terraform/variables.tf`, `domain_name` defaults to `""`, so
   `terraform/acm.tf` creates **0** ACM certificates (`count = 0`). Yet
   `ingress.yaml` hardcodes
   `listen-ports: '[{"HTTP":80},{"HTTPS":443}]'` and `ssl-redirect: "443"`,
   which fails without a valid, **ISSUED** ACM certificate.
5. **ACM validation not automated**: Even when `domain_name` is set, `acm.tf`
   creates the certificate with `validation_method = "DNS"` but has no
   `aws_acm_certificate_validation` resource. Until the CNAME records from
   `terraform output acm_validation_records` are created at the DNS provider
   and ACM status becomes `ISSUED`, the ALB controller cannot attach the
   certificate to port `443`.

## Problems Found in `terraform/k8s/install-alb-controller.ps1`

- Hardcodes `--set clusterName=flowery-eks` instead of reading
  `terraform output -raw cluster_name`.
- Omits `--set region=...` (relies on IMDS from worker nodes; explicit
  `region` is safer and required in IMDSv2 hop-limit-1 setups).
- Does not pin `--version` for the `eks/aws-load-balancer-controller` Helm chart.
- Uses `helm install` (fails on re-runs instead of skipping or using
  `helm upgrade --install`).

## Recommended Action

Delete `terraform/k8s/ingress.yaml` and `terraform/k8s/install-alb-controller.ps1`
(or replace them with a short README pointing to `ansible/eks.yml`, which now
handles both idempotently with pinned chart version `3.7.1`).

If the team wants to keep a standalone reference manifest in
`terraform/k8s/ingress.yaml`, replace it with the HTTP-only baseline below
(add `HTTPS: 443`, `certificate-arn`, and `ssl-redirect: "443"` only after an
ACM certificate is issued):

```yaml
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: flowery-web
  namespace: flowery
  annotations:
    alb.ingress.kubernetes.io/scheme: internet-facing
    alb.ingress.kubernetes.io/target-type: ip
    alb.ingress.kubernetes.io/listen-ports: '[{"HTTP": 80}]'
    alb.ingress.kubernetes.io/healthcheck-path: /
    # Uncomment ONLY after setting var.domain_name and validating ACM DNS:
    # alb.ingress.kubernetes.io/listen-ports: '[{"HTTP": 80}, {"HTTPS": 443}]'
    # alb.ingress.kubernetes.io/certificate-arn: "<ISSUED_ACM_CERT_ARN>"
    # alb.ingress.kubernetes.io/ssl-redirect: "443"
spec:
  ingressClassName: alb
  rules:
    - http:
        paths:
          - path: /
            pathType: Prefix
            backend:
              service:
                name: frontend-cluster-ip-service
                port:
                  number: 80
```
