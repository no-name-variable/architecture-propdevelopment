#!/usr/bin/env bash
# Task 4 — раскатка RBAC для PropDevelopment.
#
# Порядок применения важен:
#   1) Namespaces + ServiceAccounts (users.yaml)
#   2) Role и ClusterRole (roles.yaml)
#   3) RoleBinding и ClusterRoleBinding (rolebindings.yaml)
#
# Запуск:
#   ./apply.sh                # применить
#   ./apply.sh --dry-run      # проверка манифестов без изменения кластера
#   ./apply.sh --verify       # применить и сразу запустить sanity-проверки

set -euo pipefail

MODE="apply"
RUN_VERIFY=0
for arg in "$@"; do
  case "$arg" in
    --dry-run) MODE="dry-run" ;;
    --verify)  RUN_VERIFY=1 ;;
    *) echo "unknown arg: $arg"; exit 2 ;;
  esac
done

KUBECTL_FLAGS=()
if [ "$MODE" = "dry-run" ]; then
  KUBECTL_FLAGS=(--dry-run=client)
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

echo "==> [1/3] Namespaces и ServiceAccounts"
kubectl apply "${KUBECTL_FLAGS[@]}" -f users.yaml

echo "==> [2/3] Role и ClusterRole"
kubectl apply "${KUBECTL_FLAGS[@]}" -f roles.yaml

echo "==> [3/3] RoleBinding и ClusterRoleBinding"
kubectl apply "${KUBECTL_FLAGS[@]}" -f rolebindings.yaml

echo "==> RBAC применён."

if [ "$RUN_VERIFY" -eq 1 ] && [ "$MODE" != "dry-run" ]; then
  echo
  echo "==> sanity-checks:"
  set -x
  kubectl auth can-i list pods   --as=system:serviceaccount:smart-access:sa-prod-operator   -n smart-access
  kubectl auth can-i delete pods --as=system:serviceaccount:smart-access:sa-prod-operator   -n smart-access || true
  kubectl auth can-i delete pods --as=system:serviceaccount:prod:sa-ir-responder            -n smart-access
  kubectl auth can-i get  secrets --as=system:serviceaccount:smart-access:sa-prod-operator  -n smart-access || true
  kubectl auth can-i list pods   --as=system:serviceaccount:default:sa-security-auditor    --all-namespaces
  set +x
fi

cat <<'EOF'

Готово. Полезные команды для ручной проверки:

  kubectl get ns
  kubectl get sa -A
  kubectl get roles,clusterroles -A
  kubectl get rolebindings,clusterrolebindings -A
  kubectl describe role  app-developer       -n dev
  kubectl describe role  smart-access-admin  -n smart-access
EOF
