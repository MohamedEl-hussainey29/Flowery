#!/usr/bin/env bash
# End-to-end local kind test runner for Flowery Ansible playbooks.
# - Installs NOTHING automatically; prints exact install hints if tools are missing.
# - Creates kind cluster 'flowery-test' if absent, verifies context is strictly
#   'kind-flowery-test', deploys twice (checking idempotency), and runs HTTP
#   smoke + rate-limit tests via a trapped kubectl port-forward.
# - Leaves the cluster running for inspection unless '--cleanup' (or
#   '--cleanup-only') is passed.

set -euo pipefail

CLUSTER_NAME="flowery-test"
EXPECTED_CONTEXT="kind-${CLUSTER_NAME}"
LOCAL_PORT="${LOCAL_TEST_PORT:-18080}"
CLEANUP_AFTER=false
CLEANUP_ONLY=false

for arg in "$@"; do
  case "${arg}" in
    --cleanup)
      CLEANUP_AFTER=true
      ;;
    --cleanup-only)
      CLEANUP_ONLY=true
      ;;
    -h|--help)
      cat <<'EOF'
Usage: ./scripts/local-test.sh [--cleanup | --cleanup-only]

Options:
  --cleanup       Delete the 'flowery-test' kind cluster after tests finish.
  --cleanup-only  Delete the 'flowery-test' kind cluster immediately and exit.
  -h, --help      Show this help message.
EOF
      exit 0
      ;;
    *)
      echo "ERROR: Unknown argument '${arg}'. Use --help for usage." >&2
      exit 2
      ;;
  esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANSIBLE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
cd "${ANSIBLE_DIR}"

# Automatically wire pipx Ansible collections path if present on this machine.
if [[ -z "${ANSIBLE_COLLECTIONS_PATH:-}" ]]; then
  PIPX_SITE="$(compgen -G "${HOME}/.local/share/pipx/venvs/ansible/lib/python*/site-packages" | head -n 1 || true)"
  if [[ -n "${PIPX_SITE}" && -d "${PIPX_SITE}/ansible_collections" ]]; then
    export ANSIBLE_COLLECTIONS_PATH="${PIPX_SITE}"
  fi
fi

PF_PID=""
TMP_DIR="$(mktemp -d)"

cleanup_trap() {
  if [[ -n "${PF_PID}" ]] && kill -0 "${PF_PID}" 2>/dev/null; then
    kill "${PF_PID}" 2>/dev/null || true
    wait "${PF_PID}" 2>/dev/null || true
  fi
  rm -rf "${TMP_DIR}"
  if [[ "${CLEANUP_AFTER}" == "true" ]] && command -v kind >/dev/null 2>&1; then
    echo ""
    echo "[cleanup] Deleting kind cluster '${CLUSTER_NAME}' (--cleanup passed)..."
    kind delete cluster --name "${CLUSTER_NAME}" || true
  fi
}
trap cleanup_trap EXIT INT TERM

print_missing_tool_help() {
  local tool="$1"
  echo "ERROR: Required CLI tool '${tool}' is not installed." >&2
  case "${tool}" in
    kind)
      cat >&2 <<'EOF'
Install 'kind' manually (note: kind.sigs.k8s.io may be blocked; use GitHub directly):
  curl -fLo ./kind https://github.com/kubernetes-sigs/kind/releases/latest/download/kind-linux-amd64
  chmod +x ./kind
  sudo mv ./kind /usr/local/bin/kind

Fallback via apt (Ubuntu 24.04+ / Debian repos where packaged):
  sudo apt-get update && sudo apt-get install -y kind
EOF
      ;;
    docker)
      echo "  Install Docker Engine or Docker Desktop and ensure 'docker info' succeeds." >&2
      ;;
    kubectl)
      echo "  Install kubectl: sudo snap install kubectl --classic  (or via apt / curl dl.k8s.io)" >&2
      ;;
    helm)
      echo "  Install Helm 3: https://github.com/helm/helm/releases" >&2
      ;;
    ansible-playbook)
      echo "  Install Ansible: pipx install --include-deps ansible && ansible-galaxy collection install -r requirements.yml" >&2
      ;;
    curl)
      echo "  Install curl: sudo apt-get update && sudo apt-get install -y curl" >&2
      ;;
  esac
}

if [[ "${CLEANUP_ONLY}" == "true" ]]; then
  if ! command -v kind >/dev/null 2>&1; then
    print_missing_tool_help kind
    exit 1
  fi
  echo "[cleanup] Deleting kind cluster '${CLUSTER_NAME}'..."
  kind delete cluster --name "${CLUSTER_NAME}"
  exit 0
fi

echo "=== 1. Checking required local CLI tools ==="
MISSING=0
for bin in docker kubectl helm ansible-playbook curl kind; do
  if ! command -v "${bin}" >/dev/null 2>&1; then
    print_missing_tool_help "${bin}"
    MISSING=1
  fi
done
if [[ "${MISSING}" -ne 0 ]]; then
  exit 1
fi

if ! docker info >/dev/null 2>&1; then
  echo "ERROR: Docker daemon is not reachable. Start Docker ('sudo service docker start' or Docker Desktop) and retry." >&2
  exit 1
fi
echo "All required tools found (docker, kubectl, helm, ansible-playbook, curl, kind)."

# Warn early if ansible/ is group- or world-writable (causes Ansible to ignore ansible.cfg).
ANSIBLE_PERM="$(stat -c '%a' "${ANSIBLE_DIR}" 2>/dev/null || echo '755')"
if [[ "${ANSIBLE_PERM: -1}" =~ [2367] || "${ANSIBLE_PERM: -2:1}" =~ [2367] ]]; then
  echo "WARNING: '${ANSIBLE_DIR}' has mode ${ANSIBLE_PERM} (group/world-writable); Ansible will ignore ansible.cfg." >&2
  echo "         Fix with: chmod -R go-w \"${ANSIBLE_DIR}\"" >&2
fi

echo ""
echo "=== 2. Ensuring kind cluster '${CLUSTER_NAME}' exists ==="
if kind get clusters 2>/dev/null | grep -Fxq "${CLUSTER_NAME}"; then
  echo "kind cluster '${CLUSTER_NAME}' already exists; exporting kubeconfig context..."
  kind export kubeconfig --name "${CLUSTER_NAME}" >/dev/null
else
  echo "Creating kind cluster '${CLUSTER_NAME}'..."
  kind create cluster --name "${CLUSTER_NAME}" --wait 120s
fi

CURRENT_CONTEXT="$(kubectl config current-context 2>/dev/null || true)"
if [[ "${CURRENT_CONTEXT}" != "${EXPECTED_CONTEXT}" ]]; then
  echo "SAFETY ABORT: Expected kubectl context '${EXPECTED_CONTEXT}', got '${CURRENT_CONTEXT}'." >&2
  exit 1
fi
echo "Confirmed safe kubectl context: ${CURRENT_CONTEXT}"

echo ""
echo "=== 3. Preparing local vars files ==="
if [[ ! -f "vars/terraform_outputs.yml" ]]; then
  cp "vars/terraform_outputs.yml.example" "vars/terraform_outputs.yml"
  echo "Created vars/terraform_outputs.yml from vars/terraform_outputs.yml.example."
fi

if [[ ! -f "vars/vault.yml" ]]; then
  cp "vars/vault.yml.example" "vars/vault.yml"
  echo "Created vars/vault.yml from local-only vars/vault.yml.example."
fi

VAULT_ARGS=()
if head -n 1 "vars/vault.yml" | grep -q '^\$ANSIBLE_VAULT;'; then
  if [[ -z "${ANSIBLE_VAULT_PASSWORD_FILE:-}" ]]; then
    VAULT_ARGS+=(--ask-vault-pass)
  fi
fi

PLAYBOOK_CMD=(
  ansible-playbook eks.yml
  --tags ingress,app
  -e local_test=true
  -e ingress_controller=nginx
  -e use_rds=false
  -e @vars/vault.yml
  "${VAULT_ARGS[@]}"
)

echo ""
echo "=== 4. First Ansible run (deploy ingress-nginx + Flowery stack) ==="
FIRST_RUN_STATUS="FAIL"
if "${PLAYBOOK_CMD[@]}"; then
  FIRST_RUN_STATUS="PASS"
else
  echo "ERROR: First Ansible playbook run failed." >&2
  exit 1
fi

echo ""
echo "=== 5. Second Ansible run (idempotency check) ==="
RUN2_LOG="${TMP_DIR}/run2.log"
IDEMPOTENCY_STATUS="FAIL"
CHANGED_COUNT="?"
if "${PLAYBOOK_CMD[@]}" | tee "${RUN2_LOG}"; then
  CHANGED_COUNT="$(grep -Eo 'changed=[0-9]+' "${RUN2_LOG}" | tail -n 1 | cut -d= -f2 || echo '?')"
  if [[ "${CHANGED_COUNT}" =~ ^[0-9]+$ ]] && (( CHANGED_COUNT <= 2 )); then
    IDEMPOTENCY_STATUS="PASS (changed=${CHANGED_COUNT}, low)"
  else
    IDEMPOTENCY_STATUS="WARN (changed=${CHANGED_COUNT}; expected <= 2)"
  fi
else
  echo "ERROR: Second Ansible playbook run failed." >&2
  exit 1
fi

echo ""
echo "=== 6. HTTP & Rate-Limit Smoke Tests ==="
kubectl -n ingress-nginx port-forward svc/ingress-nginx-controller "${LOCAL_PORT}:80" \
  >"${TMP_DIR}/port-forward.log" 2>&1 &
PF_PID=$!

PF_READY=false
for _ in $(seq 1 20); do
  if ! kill -0 "${PF_PID}" 2>/dev/null; then
    echo "ERROR: kubectl port-forward exited unexpectedly:" >&2
    cat "${TMP_DIR}/port-forward.log" >&2
    exit 1
  fi
  if curl -sS -o /dev/null "http://127.0.0.1:${LOCAL_PORT}/" 2>/dev/null; then
    PF_READY=true
    break
  fi
  sleep 1
done

if [[ "${PF_READY}" != "true" ]]; then
  echo "ERROR: Timed out waiting for port-forward on 127.0.0.1:${LOCAL_PORT}." >&2
  cat "${TMP_DIR}/port-forward.log" >&2
  exit 1
fi

BASE_URL="http://127.0.0.1:${LOCAL_PORT}"

# Smoke Test A: GET / -> 200
WEB_CODE="$(curl -sS -o /dev/null -w '%{http_code}' "${BASE_URL}/" || echo '000')"
if [[ "${WEB_CODE}" == "200" ]]; then
  SMOKE_WEB="PASS (HTTP ${WEB_CODE})"
else
  SMOKE_WEB="FAIL (expected HTTP 200, got ${WEB_CODE})"
fi

# Smoke Test B: GET /api/catalog/ -> reaches API gateway (not an nginx 404 or 502/504)
API_BODY="${TMP_DIR}/api_body.txt"
API_CODE="$(curl -sS -o "${API_BODY}" -w '%{http_code}' "${BASE_URL}/api/catalog/" || echo '000')"
if [[ "${API_CODE}" == "000" || "${API_CODE}" == "502" || "${API_CODE}" == "504" ]]; then
  SMOKE_API="FAIL (gateway unreachable: HTTP ${API_CODE})"
elif [[ "${API_CODE}" == "404" ]] && grep -qi 'nginx' "${API_BODY}"; then
  SMOKE_API="FAIL (got ingress-nginx default 404 instead of API gateway)"
else
  SMOKE_API="PASS (reached API gateway, HTTP ${API_CODE})"
fi

# Smoke Test C: 40 rapid concurrent requests to /api/catalog/ -> expect 503 rate-limit responses
CODES_FILE="${TMP_DIR}/rate_codes.txt"
: > "${CODES_FILE}"
for i in $(seq 1 40); do
  (
    code="$(curl -sS -o /dev/null -w '%{http_code}' "${BASE_URL}/api/catalog/?burst=${i}" || echo '000')"
    printf '%s\n' "${code}" >> "${CODES_FILE}"
  ) &
done
wait

COUNT_503="$(grep -Fc '503' "${CODES_FILE}" || true)"
if (( COUNT_503 > 0 )); then
  SMOKE_RATELIMIT="PASS (${COUNT_503}/40 requests returned HTTP 503)"
else
  SMOKE_RATELIMIT="FAIL (0/40 requests returned HTTP 503; check limit-rps / limit-burst-multiplier)"
fi

OVERALL="PASS"
if [[ "${SMOKE_WEB}" == FAIL* || "${SMOKE_API}" == FAIL* || "${SMOKE_RATELIMIT}" == FAIL* ]]; then
  OVERALL="FAIL"
fi

echo ""
echo "============================================================="
echo " Flowery Local kind Test Summary (${EXPECTED_CONTEXT})"
echo "============================================================="
echo "  1. First deploy run       : ${FIRST_RUN_STATUS}"
echo "  2. Second run idempotency : ${IDEMPOTENCY_STATUS}"
echo "  3. GET / (SPA 200)        : ${SMOKE_WEB}"
echo "  4. GET /api/catalog/      : ${SMOKE_API}"
echo "  5. 40-req rate limit (503): ${SMOKE_RATELIMIT}"
echo "-------------------------------------------------------------"
echo "  OVERALL RESULT            : ${OVERALL}"
echo "============================================================="
if [[ "${CLEANUP_AFTER}" != "true" ]]; then
  echo "Cluster '${CLUSTER_NAME}' was kept running for inspection."
  echo "Cleanup command:"
  echo "  ./scripts/local-test.sh --cleanup-only"
  echo "  # or: kind delete cluster --name ${CLUSTER_NAME}"
fi

[[ "${OVERALL}" == "PASS" ]]
