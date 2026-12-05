#!/usr/bin/env bash
# Reads Terraform outputs via `terraform output -json` (never state files) and
# writes gitignored `vars/terraform_outputs.yml` for Flowery Ansible playbooks.
# Prints only key names and whether each value is empty — never secret values.

set -euo pipefail

CALLER_PWD="$(pwd)"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ANSIBLE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"

TF_DIR=""
TF_DIR_EXPLICIT=false
FROM_JSON=""
OUT_FILE="${ANSIBLE_DIR}/vars/terraform_outputs.yml"
OUT_DISPLAY="vars/terraform_outputs.yml"
AUTO_YES=false

usage() {
  cat <<'EOF'
Usage: ./scripts/import-terraform-outputs.sh [OPTIONS] [TERRAFORM_DIR]

Runs `terraform output -json` in TERRAFORM_DIR (default: ../terraform) and
writes vars/terraform_outputs.yml with the keys required by Ansible:
  vpc_id, cluster_name, rds_endpoint, rds_secret_arn, s3_bucket,
  app_irsa_role_arn, lb_controller_role_arn, acm_certificate_arn

Never reads Terraform state files (*.tfstate). Prints only key names and
whether each value is empty (never prints values or secret ARNs).

Options:
  --from-json <FILE>  Read `terraform output -json` payload from FILE instead
                      of running `terraform` (for offline fixture testing).
  -o, --output <FILE> Write YAML to FILE instead of vars/terraform_outputs.yml.
  -y, --yes           Overwrite existing output file without prompting.
  -h, --help          Show this help message and exit.
EOF
}

resolve_caller_path() {
  local p="$1"
  if [[ "${p}" == /* ]]; then
    printf '%s\n' "${p}"
  else
    printf '%s/%s\n' "${CALLER_PWD}" "${p}"
  fi
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --from-json)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "ERROR: --from-json requires a file path." >&2
        exit 2
      fi
      FROM_JSON="$(resolve_caller_path "$2")"
      shift 2
      ;;
    -o|--output)
      if [[ $# -lt 2 || -z "$2" ]]; then
        echo "ERROR: $1 requires a file path." >&2
        exit 2
      fi
      OUT_DISPLAY="$2"
      OUT_FILE="$(resolve_caller_path "$2")"
      shift 2
      ;;
    -y|--yes)
      AUTO_YES=true
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      break
      ;;
    -*)
      echo "ERROR: Unknown option '$1'. Use --help for usage." >&2
      exit 2
      ;;
    *)
      if [[ "${TF_DIR_EXPLICIT}" == "true" ]]; then
        echo "ERROR: Unexpected extra argument '$1'. Use --help for usage." >&2
        exit 2
      fi
      TF_DIR="$(resolve_caller_path "$1")"
      TF_DIR_EXPLICIT=true
      shift
      ;;
  esac
done

if [[ $# -gt 0 ]]; then
  if [[ "${TF_DIR_EXPLICIT}" == "true" || $# -gt 1 ]]; then
    echo "ERROR: Unexpected extra arguments. Use --help for usage." >&2
    exit 2
  fi
  TF_DIR="$(resolve_caller_path "$1")"
  TF_DIR_EXPLICIT=true
fi

if [[ "${TF_DIR_EXPLICIT}" != "true" ]]; then
  TF_DIR="${ANSIBLE_DIR}/../terraform"
fi

# Never allow Terraform state files to be passed via --from-json.
if [[ -n "${FROM_JSON}" ]]; then
  FROM_JSON_BASE="$(basename "${FROM_JSON}")"
  if [[ "${FROM_JSON_BASE}" == *tfstate* || "${FROM_JSON}" == *.tfstate* ]]; then
    echo "ERROR: Refusing to read Terraform state files; pass only 'terraform output -json' output." >&2
    exit 1
  fi
  if [[ ! -f "${FROM_JSON}" ]]; then
    echo "ERROR: JSON input file not found: '${FROM_JSON}'." >&2
    exit 1
  fi
fi

# Select JSON parser: prefer python3, fall back to jq, fail clearly if neither.
PARSER=""
if [[ -n "${IMPORT_TF_PARSER:-}" ]]; then
  case "${IMPORT_TF_PARSER}" in
    python3|jq)
      if ! command -v "${IMPORT_TF_PARSER}" >/dev/null 2>&1; then
        echo "ERROR: Requested parser '${IMPORT_TF_PARSER}' is not installed." >&2
        exit 1
      fi
      PARSER="${IMPORT_TF_PARSER}"
      ;;
    *)
      echo "ERROR: Invalid IMPORT_TF_PARSER='${IMPORT_TF_PARSER}' (must be 'python3' or 'jq')." >&2
      exit 2
      ;;
  esac
elif command -v python3 >/dev/null 2>&1; then
  PARSER="python3"
elif command -v jq >/dev/null 2>&1; then
  PARSER="jq"
else
  echo "ERROR: Neither 'python3' nor 'jq' is installed. Install python3 or jq to parse 'terraform output -json'." >&2
  exit 1
fi

# Warn and ask before overwriting an existing output file.
if [[ -f "${OUT_FILE}" ]]; then
  echo "WARNING: '${OUT_DISPLAY}' already exists." >&2
  if [[ "${AUTO_YES}" != "true" ]]; then
    printf "Overwrite '%s'? [y/N]: " "${OUT_DISPLAY}" >&2
    if ! IFS= read -r reply; then
      reply=""
    fi
    if [[ ! "${reply}" =~ ^[Yy]([Ee][Ss])?$ ]]; then
      echo "Aborted; existing '${OUT_DISPLAY}' was not modified." >&2
      exit 1
    fi
  fi
fi

umask 077
TMP_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "${TMP_DIR}"
}
trap cleanup EXIT INT TERM

TMP_JSON="${TMP_DIR}/tf_outputs.json"
TMP_YAML="${TMP_DIR}/terraform_outputs.yml"
TMP_SUMMARY="${TMP_DIR}/summary.txt"

if [[ -n "${FROM_JSON}" ]]; then
  cat "${FROM_JSON}" > "${TMP_JSON}"
else
  if [[ ! -d "${TF_DIR}" ]]; then
    echo "ERROR: Terraform directory not found: '${TF_DIR}'." >&2
    exit 1
  fi
  if ! command -v terraform >/dev/null 2>&1; then
    echo "ERROR: 'terraform' CLI is not installed or not on PATH." >&2
    exit 1
  fi
  if ! (cd "${TF_DIR}" && terraform output -json) > "${TMP_JSON}"; then
    echo "ERROR: 'terraform output -json' failed in '${TF_DIR}'." >&2
    exit 1
  fi
fi

ALL_EMPTY=false

if [[ "${PARSER}" == "python3" ]]; then
  TF_JSON_PATH="${TMP_JSON}" \
  TF_YAML_PATH="${TMP_YAML}" \
  TF_SUMMARY_PATH="${TMP_SUMMARY}" \
  python3 - <<'PY'
import json
import os
import sys

keys = [
    "vpc_id",
    "cluster_name",
    "rds_endpoint",
    "rds_secret_arn",
    "s3_bucket",
    "app_irsa_role_arn",
    "lb_controller_role_arn",
    "acm_certificate_arn",
]

json_path = os.environ["TF_JSON_PATH"]
yaml_path = os.environ["TF_YAML_PATH"]
summary_path = os.environ["TF_SUMMARY_PATH"]

try:
    with open(json_path, "r", encoding="utf-8") as fh:
        data = json.load(fh)
except Exception as exc:
    sys.stderr.write(
        f"ERROR: Failed to parse JSON from 'terraform output -json' ({exc.__class__.__name__}).\n"
    )
    sys.exit(1)

if not isinstance(data, dict):
    sys.stderr.write("ERROR: Expected a JSON object from 'terraform output -json'.\n")
    sys.exit(1)

yaml_lines = [
    "---",
    "# Generated by scripts/import-terraform-outputs.sh (terraform output -json).",
    "# Gitignored in ansible/.gitignore — do not commit.",
    "# yamllint disable rule:line-length",
]
summary_lines = []

for key in keys:
    entry = data.get(key)
    raw_val = entry.get("value") if isinstance(entry, dict) else None
    if raw_val is None:
        val_str = ""
    elif isinstance(raw_val, str):
        val_str = raw_val
    else:
        val_str = str(raw_val)

    is_empty = len(val_str.strip()) == 0
    yaml_lines.append(f"{key}: {json.dumps(val_str)}")
    summary_lines.append(f"{key}\t{'empty' if is_empty else 'non-empty'}")

with open(yaml_path, "w", encoding="utf-8") as out:
    out.write("\n".join(yaml_lines) + "\n")

with open(summary_path, "w", encoding="utf-8") as summary:
    summary.write("\n".join(summary_lines) + "\n")
PY
else
  if ! jq -e 'type == "object"' "${TMP_JSON}" >/dev/null 2>&1; then
    echo "ERROR: Expected a valid JSON object from 'terraform output -json'." >&2
    exit 1
  fi

  {
    echo "---"
    echo "# Generated by scripts/import-terraform-outputs.sh (terraform output -json)."
    echo "# Gitignored in ansible/.gitignore — do not commit."
    echo "# yamllint disable rule:line-length"
    jq -r '
      [
        "vpc_id",
        "cluster_name",
        "rds_endpoint",
        "rds_secret_arn",
        "s3_bucket",
        "app_irsa_role_arn",
        "lb_controller_role_arn",
        "acm_certificate_arn"
      ][] as $k
      | (if (.[$k] | type) == "object" then .[$k].value else null end) as $v
      | (if $v == null then "" elif ($v | type) == "string" then $v else ($v | tostring) end) as $s
      | "\($k): \($s | tojson)"
    ' "${TMP_JSON}"
  } > "${TMP_YAML}"

  jq -r '
    [
      "vpc_id",
      "cluster_name",
      "rds_endpoint",
      "rds_secret_arn",
      "s3_bucket",
      "app_irsa_role_arn",
      "lb_controller_role_arn",
      "acm_certificate_arn"
    ][] as $k
    | (if (.[$k] | type) == "object" then .[$k].value else null end) as $v
    | (if $v == null then "" elif ($v | type) == "string" then $v else ($v | tostring) end) as $s
    | (if ($s | gsub("^\\s+|\\s+$"; "") | length) == 0 then "empty" else "non-empty" end) as $state
    | "\($k)\t\($state)"
  ' "${TMP_JSON}" > "${TMP_SUMMARY}"
fi

mkdir -p "$(dirname "${OUT_FILE}")"
install -m 0600 "${TMP_YAML}" "${OUT_FILE}"

echo "Wrote ${OUT_DISPLAY}:"
NON_EMPTY_COUNT=0
while IFS=$'\t' read -r key state; do
  printf '  %-22s : %s\n' "${key}" "${state}"
  if [[ "${state}" == "non-empty" ]]; then
    NON_EMPTY_COUNT=$((NON_EMPTY_COUNT + 1))
  fi
done < "${TMP_SUMMARY}"

if [[ "${NON_EMPTY_COUNT}" -eq 0 ]]; then
  ALL_EMPTY=true
fi

if [[ "${ALL_EMPTY}" == "true" ]]; then
  echo "WARNING: All imported keys are empty. Has 'terraform apply' been run in the target directory?" >&2
fi
