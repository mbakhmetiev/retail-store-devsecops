#!/usr/bin/env bash

set +x
set -euo pipefail

NAMESPACE="${APP_NAMESPACE:-retail-store}"

for cmd in kubectl openssl jq; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: Required command not found: $cmd" >&2
    exit 1
  fi
done

generate_password() {
  openssl rand -hex 32
}

ensure_namespace() {
  local existing

  existing=$(kubectl get namespace "$NAMESPACE" \
    --ignore-not-found -o name)

  if [[ -z "$existing" ]]; then
    kubectl create namespace "$NAMESPACE"
  else
    echo "Namespace $NAMESPACE already exists"
  fi
}

validate_secret() {
  local name="$1"
  shift

  local key

  for key in "$@"; do
    if ! kubectl -n "$NAMESPACE" get secret "$name" -o json \
      | jq -e --arg key "$key" \
        '.data[$key] | strings | length > 0' >/dev/null; then
      echo "ERROR: Secret $name has missing or empty key: $key" >&2
      return 1
    fi
  done

  echo "Secret $name validated"
}

ensure_secret() {
  local name="$1"
  shift

  local existing

  existing=$(kubectl -n "$NAMESPACE" get secret "$name" \
    --ignore-not-found -o name)

  if [[ -n "$existing" ]]; then
    echo "Secret $name already exists; preserving credentials"
    validate_secret "$name" "$@"
    return
  fi

  echo "Creating Secret $name"

  local key
  local value

  {
    for key in "$@"; do
      case "$key" in
        RETAIL_CATALOG_PERSISTENCE_USER)
          value="catalog"
          ;;
        RETAIL_ORDERS_PERSISTENCE_USERNAME)
          value="orders"
          ;;
        *)
          value=$(generate_password)
          ;;
      esac

      printf '%s=%s\n' "$key" "$value"
    done
  } | kubectl -n "$NAMESPACE" create secret generic "$name" \
        --from-env-file=/dev/stdin

  validate_secret "$name" "$@"
}

echo "Bootstrapping application credentials in namespace $NAMESPACE"

ensure_namespace

ensure_secret catalog-db \
  RETAIL_CATALOG_PERSISTENCE_USER \
  RETAIL_CATALOG_PERSISTENCE_PASSWORD

ensure_secret catalog-db-root \
  MYSQL_ROOT_PASSWORD

ensure_secret orders-db \
  RETAIL_ORDERS_PERSISTENCE_USERNAME \
  RETAIL_ORDERS_PERSISTENCE_PASSWORD

echo "Application credential bootstrap completed successfully"

