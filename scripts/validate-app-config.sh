#!/usr/bin/env bash

set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

APPLICATION_FILE="${1:?Usage: validate-app-config.sh <rendered-application.yaml> <rendered-project.yaml>}"
PROJECT_FILE="${2:?Rendered AppProject file is required}"

: "${GITHUB_REPOSITORY:?GITHUB_REPOSITORY is required}"

: "${APP_NAMESPACE:?APP_NAMESPACE is required}"
: "${ARGOCD_NAMESPACE:?ARGOCD_NAMESPACE is required}"
: "${ARGOCD_APP_NAME:?ARGOCD_APP_NAME is required}"
: "${APP_SYNC_TIMEOUT:?APP_SYNC_TIMEOUT is required}"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

check_equal() {
  local description="$1"
  local expected="$2"
  local actual="$3"

  if [[ "$expected" != "$actual" ]]; then
    fail "$description: expected '$expected', got '$actual'"
  fi

  echo "PASS: $description"
}

command -v yq >/dev/null 2>&1 || fail "yq is required"

[[ "$APP_SYNC_TIMEOUT" =~ ^[1-9][0-9]*$ ]] ||
  fail "APP_SYNC_TIMEOUT must be a positive integer"

echo "PASS: Application synchronization timeout"

for file in "$PROJECT_FILE" "$APPLICATION_FILE"; do
  [[ -s "$file" ]] || fail "Missing or empty file: $file"
done

echo "=== Validating GitOps configuration ==="

check_equal \
  "Application resource kind" \
  "Application" \
  "$(yq '.kind' "$APPLICATION_FILE")"

check_equal \
  "AppProject resource kind" \
  "AppProject" \
  "$(yq '.kind' "$PROJECT_FILE")"

check_equal \
  "Application name" \
  "$ARGOCD_APP_NAME" \
  "$(yq '.metadata.name' "$APPLICATION_FILE")"

check_equal \
  "Application metadata namespace" \
  "$ARGOCD_NAMESPACE" \
  "$(yq '.metadata.namespace' "$APPLICATION_FILE")"

check_equal \
  "AppProject metadata namespace" \
  "$ARGOCD_NAMESPACE" \
  "$(yq '.metadata.namespace' "$PROJECT_FILE")"

check_equal \
  "Application destination namespace" \
  "$APP_NAMESPACE" \
  "$(yq '.spec.destination.namespace' "$APPLICATION_FILE")"

check_equal \
  "Application project reference" \
  "$(yq '.metadata.name' "$PROJECT_FILE")" \
  "$(yq '.spec.project' "$APPLICATION_FILE")"

check_equal \
  "Application destination cluster" \
  "https://kubernetes.default.svc" \
  "$(yq '.spec.destination.server' "$APPLICATION_FILE")"

if ! yq -e '
  .spec.destinations[] |
  select(
    .namespace == strenv(APP_NAMESPACE) and
    .server == "https://kubernetes.default.svc"
  )
' "$PROJECT_FILE" >/dev/null; then
  fail "Application destination is not permitted by AppProject"
fi

echo "PASS: AppProject destination authorization"

[[ "$GITHUB_REPOSITORY" =~ ^[A-Za-z0-9-]+/[A-Za-z0-9._-]+$ ]] ||
  fail "GITHUB_REPOSITORY must use owner/repository format"

EXPECTED_REPO="https://github.com/${GITHUB_REPOSITORY}.git"
SOURCE_REPO=$(yq '.spec.source.repoURL' "$APPLICATION_FILE")

check_equal \
  "Application source repository" \
  "$EXPECTED_REPO" \
  "$SOURCE_REPO"

check_equal \
  "AppProject allowed repository count" \
  "1" \
  "$(yq '.spec.sourceRepos | length' "$PROJECT_FILE")"

if ! SOURCE_REPO="$SOURCE_REPO" yq -e '
  .spec.sourceRepos[] |
  select(. == strenv(SOURCE_REPO))
' "$PROJECT_FILE" >/dev/null; then
  fail "Application repository is not explicitly permitted by AppProject"
fi

echo "PASS: AppProject source repository authorization"

for file in "$PROJECT_FILE" "$APPLICATION_FILE"; do
  if grep -qF '${' "$file"; then
    fail "Manifest contains unresolved variable placeholders: $file"
  fi
done

echo "PASS: No unresolved GitOps variables"

check_equal \
  "Application Helm parameter count" \
  "7" \
  "$(yq '.spec.source.helm.parameters | length' "$APPLICATION_FILE")"

[[ -x "${PROJECT_ROOT}/scripts/bootstrap-app-secrets.sh" ]] ||
  fail "Application credential bootstrap script is not executable"

echo "PASS: Application credential bootstrap script"

echo "=== Application configuration validated successfully ==="
