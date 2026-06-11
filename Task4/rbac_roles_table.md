# Task 4 — Карта ролей RBAC для PropDevelopment

Документ описывает RBAC-модель для кластера Kubernetes, в котором будут жить
сервисы PropDevelopment, включая новую подсистему «Умного доступа»
(см. [Task 3](../Task3/c4_diagrams_ascii.md)). Модель построена по принципу
наименьших привилегий: для пользователей — Role в нужном namespace, для
сервисов — выделенные ServiceAccount с правами только на конкретные
ресурсы.

Файлы манифестов:
- [`users.yaml`](./users.yaml) — namespaces, ServiceAccounts и токены.
- [`roles.yaml`](./roles.yaml) — Role и ClusterRole.
- [`rolebindings.yaml`](./rolebindings.yaml) — RoleBinding и ClusterRoleBinding.
- [`apply.sh`](./apply.sh) — порядок применения.

## 1. Namespaces

| Namespace | Назначение | Метки |
|---|---|---|
| `dev`           | Среда разработки | `environment=development` |
| `stage`         | Среда тестирования и QA | `environment=staging` |
| `prod`          | Production: edge-gateway, общие интеграции | `environment=production`, `pod-security.kubernetes.io/enforce=restricted` |
| `smart-access`  | Подсистема «Умного доступа» (биометрия + ГРЗ) | `environment=production`, `data-classification=confidential`, `pod-security.kubernetes.io/enforce=restricted` |
| `partner-uk`    | Песочница для интеграций с УК | `environment=production`, `tenant-isolation=enabled` |

## 2. Пользовательские роли (по людям и командам)

| Роль | Namespace | Краткое описание |
|---|---|---|
| `app-developer` | `dev` | Разработчик: полный жизненный цикл пода и сопутствующих ресурсов в `dev`. |
| `app-developer-readonly` | `dev`, `stage` | Тот же разработчик с read-only мостом в `stage`, чтобы видеть состояние своих сборок. |
| `qa-tester` | `stage` | QA-инженер: создаёт/удаляет под/деплой/Job для прогонов автотестов. |
| `prod-operator` | `prod`, `smart-access` | Дежурный SRE: чтение + рестарт деплоев, без доступа к секретам. |
| `ir-responder` | `prod`, `smart-access` | Инцидент-респондер: чтение всего + удаление пода + exec для расследования. |
| `uk-partner-reader` | `partner-uk` | Аккаунт УК-партнёра: read-only к своим сервисам в выделенном namespace. |
| `smart-access-admin` | `smart-access` | Владелец подсистемы «Умный доступ»: управление конфигурациями и обновлениями. |

## 3. Кластерные роли (по горизонтальным функциям)

| ClusterRole | Назначение |
|---|---|
| `cluster-readonly-auditor` | ИБ-аудитор и внешний аудит: read-only ко всем кластерным объектам и политикам безопасности. |
| `cluster-security-officer` | Сотрудник ИБ: управление NetworkPolicy и RBAC во всех namespaces (без доступа к данным внутри подов). |
| `cluster-node-viewer` | Дополнение для дежурного SRE и инцидент-респондера: просмотр узлов, namespaces, PV/SC. |

## 4. Матрица прав по namespace × роль

| Роль | dev | stage | prod | smart-access | partner-uk |
|---|---|---|---|---|---|
| `app-developer` | Full | RO (через `app-developer-readonly`) | — | — | — |
| `qa-tester` | — | Full (ограниченно verbs) | — | — | — |
| `prod-operator` | — | — | RO + restart | RO + restart | — |
| `ir-responder` | — | — | RO + delete pod + exec | RO + delete pod + exec | — |
| `uk-partner-reader` | — | — | — | — | RO |
| `smart-access-admin` | — | — | — | Update | — |
| `cluster-readonly-auditor` | RO (через ClusterRoleBinding) во всех namespaces | | | | |
| `cluster-security-officer` | RW на NetworkPolicy / RoleBindings во всех namespaces | | | | |

Расшифровка:
- **Full** — get/list/watch/create/update/delete;
- **Update** — get/list/watch/update;
- **RO** — только get/list/watch;
- **— ** — доступа нет.

## 5. ServiceAccount-ы (по сервисам PropDevelopment)

| ServiceAccount | Namespace | Что от него ожидаем |
|---|---|---|
| `sa-app-developer` | `dev` | Используется в kubeconfig разработчиков |
| `sa-qa-tester` | `stage` | kubeconfig для QA |
| `sa-prod-operator` | `prod` | kubeconfig SRE |
| `sa-ir-responder` | `prod` | kubeconfig дежурного по инцидентам |
| `sa-uk-partner` | `partner-uk` | API-токен для интеграционного агента УК |
| `sa-smart-access-admin` | `smart-access` | kubeconfig владельца подсистемы |
| `sa-security-auditor` | `default` | ClusterRoleBinding к `cluster-readonly-auditor` |
| `sa-security-officer` | `default` | ClusterRoleBinding к `cluster-security-officer` |
| `sa-face-recognizer` | `smart-access` | Workload identity для `face-recognizer` |
| `sa-anpr-recognizer` | `smart-access` | Workload identity для `anpr-recognizer` |
| `sa-access-decision` | `smart-access` | Workload identity для `access-decision` |
| `sa-visitor-passes` | `smart-access` | Workload identity для `visitor-passes` |
| `sa-access-audit` | `smart-access` | Сервис аудита, читает Kafka-события и пишет в SIEM |
| `sa-edge-gateway` | `prod` | Edge API Gateway, читает TLS-сертификаты и OAuth-секреты |
| `sa-crm-integration` | `prod` | Интеграционный коннектор с CRM PropDevelopment |

## 6. Принципы, использованные при проектировании

1. **Least privilege**: для каждого сервиса задана отдельная Role, в `rules`
   перечислены только нужные `resourceNames`.
2. **Сегментация namespaces по средам и доменам**: `dev / stage / prod /
   smart-access / partner-uk`. Никаких широких `*` в `resources`.
3. **Глобальные функции через ClusterRole**: только три — аудит,
   безопасность и просмотр инфры. Никому из людей не выдаётся
   `cluster-admin`.
4. **Read-only для аудитора и партнёров**: подтверждение требований
   152-ФЗ и контроля доступа в подсистеме «Умного доступа».
5. **ServiceAccounts отдельно от людей**: исключаем смешивание интерактивных
   и сервисных идентификаторов; ротация токенов происходит по своим правилам.

## 7. Что проверить после применения

```bash
kubectl get ns
kubectl get sa -A
kubectl get roles,clusterroles -A | grep -E "app-developer|qa-tester|prod-operator|ir-responder|smart-access-admin|cluster-readonly-auditor|cluster-security-officer"
kubectl get rolebindings,clusterrolebindings -A
kubectl auth can-i list pods --as=system:serviceaccount:smart-access:sa-prod-operator -n smart-access
kubectl auth can-i exec pods --as=system:serviceaccount:smart-access:sa-prod-operator -n smart-access   # должно быть no
kubectl auth can-i delete pods --as=system:serviceaccount:prod:sa-ir-responder -n smart-access         # должно быть yes
```
