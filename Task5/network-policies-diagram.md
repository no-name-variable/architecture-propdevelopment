# Task 5 — Сетевые политики для кластера PropDevelopment

Вместо политики на каждый под используем универсальные правила
по лейблам `tier`.

Файл манифестов: [`network-policies.yaml`](./network-policies.yaml).

## Принципы

1. **Default deny** на каждом namespace (`prod`, `smart-access`).
2. **Лейбл `tier`** определяет, как с подом разрешено общаться:
   - prod: `frontend / backend / database / cache / messaging / edge / siem`
   - smart-access: `smart-svc / smart-db / smart-bus / hw-controller`
3. **Одно общее правило DNS** на namespace вместо повторения этого блока
   в каждом egress.
4. **Изоляция критичных БД** биометрии и ТС — точечной политикой
   с пустым `egress`.
5. **Admin-плоскость** ограничивается дополнительной политикой
   `npol-admin-from-office-only` поверх обычных правил frontend/backend.

## Карта политик

| # | Namespace | Имя | Зачем |
|---|---|---|---|
| 0a | prod         | `npol-default-deny`            | базовый запрет всего |
| 0b | smart-access | `npol-default-deny`            | базовый запрет всего |
| 1a | prod         | `npol-allow-dns`               | разрешить kube-dns всем подам NS |
| 1b | smart-access | `npol-allow-dns`               | разрешить kube-dns всем подам NS |
| 2  | prod         | `npol-frontend`                | приём от ingress-nginx, egress → backend |
| 3  | prod         | `npol-backend`                 | приём от frontend/edge, egress → data/cache/messaging/SIEM/access-decision |
| 4  | prod         | `npol-data-tier`               | postgres/redis/rabbitmq принимают только от backend |
| 5  | prod         | `npol-admin-from-office-only`  | role=admin принимает только из 10.0.0.0/8 и 192.168.0.0/16 |
| 6  | prod         | `npol-edge-gateway`            | приём 443 от ingress-nginx, egress → backend + smart-svc |
| 7  | smart-access | `npol-smart-services`          | tier=smart-svc: ingress от prod/edge и hw-controller; egress → Kafka, OpenSearch, SIEM |
| 8  | smart-access | `npol-biometric-vault`         | принимает только от `face-recognizer`; egress=[] |
| 9  | smart-access | `npol-vehicle-registry`        | принимает только от `anpr-recognizer`; egress=[] |

Добавление нового сервиса в существующий tier не требует менять YAML —
достаточно навесить правильный лейбл `tier` на под.

## Схема потоков

```
                                Internet
                                   │
                                   ▼
                          ingress-nginx (NS=ingress-nginx)
                                   │
        ┌──────────────────────────┼──────────────────────────┐
        │                          ▼                          │
        │  NS = prod                                          │
        │                                                     │
        │  tier=frontend ───► tier=backend ───► tier=database │
        │  (front-end,        (back-end-api,    cache,        │
        │   admin-front)       admin-back)      messaging     │
        │                          │                          │
        │                          ▼                          │
        │                     siem-collector                  │
        │                                                     │
        │  tier=edge (edge-gateway) ──┐                       │
        │                             │                       │
        └─────────────────────────────┼───────────────────────┘
                                      │ cross-ns
                                      ▼
        ┌─────────────────────────────────────────────────────┐
        │  NS = smart-access                                  │
        │                                                     │
        │  tier=smart-svc ◄── intercom / gate (hw-controller) │
        │  (face/anpr/access-decision/visitor/audit)          │
        │       │                                             │
        │       ├──► tier=smart-bus (Kafka)                   │
        │       │                                             │
        │       ├──► biometric-vault   (только face-svc)      │
        │       ├──► vehicle-registry  (только anpr-svc)      │
        │       │                                             │
        │       └──► prod/siem-collector (через NS-границу)   │
        └─────────────────────────────────────────────────────┘
```

## Проверка

```bash
kubectl get networkpolicies -n prod
kubectl get networkpolicies -n smart-access

# админка должна отбиваться, если ходить с public-IP
kubectl describe networkpolicy npol-admin-from-office-only -n prod

# хранилище биометрии не должно ходить никуда
kubectl exec -n smart-access deploy/biometric-vault -- \
  curl -s --max-time 2 https://example.com || echo "egress=[] работает"
```
