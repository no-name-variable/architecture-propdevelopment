# Task 5 — Сетевые политики для кластера PropDevelopment

В Kubernetes PropDevelopment по умолчанию используется NetworkPolicy в режиме
**default-deny** на каждом namespace. Ниже — описание разрешённого трафика
и схема взаимодействий, соответствующая [Task 3](../Task3/c4_diagrams_ascii.md)
и [Task 4](../Task4/rbac_roles_table.md).

Файл манифестов: [`network-policies.yaml`](./network-policies.yaml).

## Принципы

1. **Default deny** на каждый namespace отдельно (`prod`, `smart-access`).
   Без явного allow ни ingress, ни egress не работают.
2. **Принцип «знать только нужное»**: разрешения только между конкретными
   подами по labels или конкретными namespaces.
3. **Изоляция чувствительных БД**: `biometric-vault` доступен только
   `face-recognizer`, `vehicle-registry` — только `anpr-recognizer`.
   Egress у обеих БД пуст.
4. **DNS-исключение**: всем сервисам разрешён UDP/53 к `kube-system/kube-dns`.
5. **Admin-плоскость отделена** от пользовательской: `admin-front` и
   `admin-back` принимают трафик только из подсетей офисов и VPN.

## Карта взаимодействий

```
                                       Internet
                                          │
                                          ▼
                                 ingress-nginx (NS=ingress-nginx)
                                          │
              ┌───────────────────────────┼───────────────────────────┐
              ▼                                                       ▼
        ──────────────────────────  NS = prod  ──────────────────────────
        │                                                              │
        │   front-end  ───►  back-end-api  ───►  postgresql / redis /  │
        │                          │              rabbitmq             │
        │                          │                                   │
        │                          │     (cross-ns по labels)          │
        │                          ├────────────────────────────┐      │
        │                          ▼                            ▼      │
        │   admin-front ─► admin-back ─► back-end-api    edge-gateway  │
        │                          │                            │      │
        │   (доступ только из      │                            │      │
        │    10.0.0.0/8 и          ▼                            ▼      │
        │    192.168.0.0/16)       siem-collector       ────────┼─────►
        │                                                       │      │
        ────────────────────────────────────────────────────────┘      │
                                                                       │
                          через access-decision и API gateway          │
                                                                       │
        ─────────────────────  NS = smart-access  ─────────────────────│
        │                                                              │
        │  intercom ──►  face-recognizer ───►  biometric-vault         │
        │                  (only)              (egress = ∅)            │
        │                                                              │
        │  gate-cam ──►  anpr-recognizer ───►  vehicle-registry        │
        │                  (only)              (egress = ∅)            │
        │                                                              │
        │  face/anpr ──►  access-decision ──►  events-bus (Kafka)      │
        │                                              │               │
        │                                              ├──► visitor-passes
        │                                              └──► access-audit
        │                                                       │      │
        │                                                       ▼      │
        │                                                  external SIEM
        ────────────────────────────────────────────────────────────────
```

## Сводная матрица политик

### Namespace `prod`

| Pod / app | Принимает трафик от | Делает запросы к |
|---|---|---|
| `front-end` | `ingress-nginx` (HTTPS 443) | `back-end-api:8080`, DNS |
| `back-end-api` | `front-end`, `edge-gateway`, `admin-back` | `postgresql:5432`, `redis:6379`, `rabbitmq:5672`, `smart-access/access-decision:8080`, наружу TCP/443 (CIDR без приватных подсетей), DNS |
| `admin-front` | офисные подсети `10.0.0.0/8` и `192.168.0.0/16`, `ingress-nginx` | `admin-back:8080`, DNS |
| `admin-back` | `admin-front` | `back-end-api:8080`, `postgresql:5432`, `redis:6379`, `rabbitmq:5672`, `siem-collector:514/443`, `smart-access` namespace, DNS |
| `edge-gateway` | `ingress-nginx` (443) | `back-end-api`, `smart-access/face-recognizer`, `smart-access/anpr-recognizer`, `smart-access/access-decision`, DNS |
| `postgresql`, `redis`, `rabbitmq` | поды с `tier=backend` | репликация / собственные внутренние TCP |
| `siem-collector` | `prod/*`, `smart-access/access-audit` (TCP/514, /443) | внешний SIEM (TCP/443) |

### Namespace `smart-access`

| Pod / app | Принимает трафик от | Делает запросы к |
|---|---|---|
| `face-recognizer` | `prod/edge-gateway`, `intercom-controller` | `biometric-vault:5432`, `access-decision:8080`, DNS |
| `anpr-recognizer` | `prod/edge-gateway`, `gate-controller` | `vehicle-registry:5432`, `access-decision:8080`, DNS |
| `access-decision` | `face-recognizer`, `anpr-recognizer`, `prod/back-end-api`, `prod/edge-gateway` | `events-bus:9092` (Kafka), `prod/crm-integration:8080`, `hardware-controller:8080`, DNS |
| `visitor-passes` | `prod/edge-gateway`, `events-bus` | `events-bus:9092`, DNS |
| `access-audit` | `events-bus` | `opensearch:9200`, `prod/siem-collector:514`, DNS |
| `events-bus` | `face-recognizer`, `anpr-recognizer`, `access-decision`, `visitor-passes`, `access-audit` | внутри namespace (Kafka brokers) |
| `biometric-vault` | **только** `face-recognizer:5432` | **нет** (`egress: []`) |
| `vehicle-registry` | **только** `anpr-recognizer:5432` | **нет** (`egress: []`) |

## Проверка

```bash
kubectl get networkpolicies -n prod
kubectl get networkpolicies -n smart-access

# проверить, что под из admin-front не может ходить в front-end
kubectl describe networkpolicy npol-admin-front -n prod

# симуляция трафика (требуется plugin)
kubectl exec -n smart-access deploy/face-recognizer -- \
  curl -s --max-time 2 http://vehicle-registry.smart-access.svc:5432 || echo "blocked, как и планировали"
```
