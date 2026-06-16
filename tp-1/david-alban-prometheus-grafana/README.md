# TP Prometheus et Grafana — David Alban

Stack de monitoring complète sur un cluster Kubernetes local (kind), sans Helm ni Prometheus Operator.

## Structure du projet

```
david-alban-prometheus-grafana/
├── README.md
├── deploy.sh               # Script de déploiement complet
├── generate-traffic.sh     # Génération de trafic depuis l'hôte
├── app/
│   ├── main.py             # Application Flask instrumentée
│   ├── Dockerfile
│   └── requirements.txt
├── manifests/
│   ├── 00-namespace.yaml
│   ├── 01-prometheus-rbac.yaml
│   ├── 02-kube-state-metrics-rbac.yaml
│   ├── 03-node-exporter.yaml
│   ├── 04-kube-state-metrics.yaml
│   ├── 05-prometheus-config.yaml   # Config Prometheus + règles d'alerte
│   ├── 06-alertmanager-config.yaml
│   ├── 07-prometheus.yaml
│   ├── 08-alertmanager.yaml
│   ├── 09-app.yaml
│   ├── 10-grafana-config.yaml
│   ├── 11-grafana.yaml
│   └── 12-traffic-generator.yaml   # Générateur de trafic in-cluster
└── grafana/
    └── dashboard.json
```

## Prérequis

- `kind` ≥ 0.23
- `kubectl`
- `docker`
- `curl` (pour les tests depuis l'hôte)

## Procédure de déploiement

```bash
# Déploiement complet en une commande
chmod +x deploy.sh
./deploy.sh
```

Le script effectue dans l'ordre :
1. Création du cluster kind `monitoring-tp`
2. Build de l'image Docker `http-app:v1.0.0`
3. Chargement de l'image dans kind (`kind load docker-image`)
4. Application de tous les manifests Kubernetes
5. Création du ConfigMap Grafana depuis `grafana/dashboard.json`
6. Attente de disponibilité des pods

### Déploiement manuel (pas à pas)

```bash
kind create cluster --name monitoring-tp
docker build -t http-app:v1.0.0 ./app
kind load docker-image http-app:v1.0.0 --name monitoring-tp

kubectl apply -f manifests/

kubectl create configmap grafana-dashboard \
  --from-file=dashboard.json=grafana/dashboard.json \
  -n monitoring --dry-run=client -o yaml | kubectl apply -f -
```

## Image de l'application

- **Image** : `http-app:v1.0.0`
- **Tag figé** : `v1.0.0`
- **Construction** : `docker build -t http-app:v1.0.0 ./app`
- **Chargement dans kind** : `kind load docker-image http-app:v1.0.0 --name monitoring-tp`
- **`imagePullPolicy: Never`** dans le manifest — l'image est chargée localement dans kind, elle ne doit pas être pullée depuis un registry.

## Accès aux interfaces

Après déploiement, ouvrir des port-forwards dans des terminaux séparés :

```bash
kubectl port-forward svc/prometheus    9090:9090 -n monitoring &
kubectl port-forward svc/alertmanager  9093:9093 -n monitoring &
kubectl port-forward svc/grafana       3000:3000 -n monitoring &
kubectl port-forward svc/http-app      8080:8080 -n monitoring &
```

| Interface    | URL                        | Identifiants |
|---|---|---|
| Prometheus   | http://localhost:9090       | —            |
| Alertmanager | http://localhost:9093       | —            |
| Grafana      | http://localhost:3000       | admin / admin |
| Application  | http://localhost:8080       | —            |

Les services sont aussi exposés via NodePort si on connaît l'IP du nœud kind :
- Prometheus : 30090, Alertmanager : 30093, Grafana : 30030, App : 30080

## Génération de trafic

### Depuis la machine hôte

```bash
# Après avoir ouvert le port-forward sur 8080
chmod +x generate-traffic.sh
./generate-traffic.sh
```

Le script envoie en boucle :
- `GET /` et `GET /process` → réponses **2xx**
- `GET /not-found` et `GET /bad-request` → réponses **4xx**
- `GET /error` (1 fois sur 4) → réponses **5xx**

### Depuis le cluster (générateur intégré)

```bash
kubectl apply -f manifests/12-traffic-generator.yaml
# Pour arrêter :
kubectl delete -f manifests/12-traffic-generator.yaml
```

### Tests manuels (curl)

```bash
curl http://localhost:8080/           # 200
curl http://localhost:8080/process    # 200 + mise à jour de app_queue_size
curl http://localhost:8080/not-found  # 404
curl http://localhost:8080/bad-request # 400
curl http://localhost:8080/error      # 500
curl http://localhost:8080/metrics    # Métriques Prometheus
```

## Instrumentation de l'application

L'application est écrite en Python avec Flask et `prometheus-client`.

### Métriques exposées

| Métrique | Type | Labels | Description |
|---|---|---|---|
| `http_requests_total` | Counter | `method`, `endpoint`, `status` | Nombre total de requêtes HTTP |
| `http_request_duration_seconds` | Histogram | `method`, `endpoint` | Durée des requêtes |
| `app_queue_size` | Gauge | — | Taille simulée de la file de traitement interne |

La métrique `app_queue_size` est une **métrique applicative spécifique** : elle simule une file de traitement interne dont la taille varie aléatoirement entre 0 et 100 à chaque appel de `/process`. Elle représente un indicateur fonctionnel (saturation de la file) distinct du simple comptage HTTP.

### Endpoints de l'application

| Endpoint | Famille | Description |
|---|---|---|
| `GET /` | 2xx | Page d'accueil |
| `GET /process` | 2xx | Simule un traitement, met à jour `app_queue_size` |
| `GET /not-found` | 4xx (404) | Ressource inexistante |
| `GET /bad-request` | 4xx (400) | Paramètres invalides |
| `GET /error` | 5xx (500) | Erreur interne simulée |
| `GET /health` | 2xx | Liveness/readiness probe |
| `GET /metrics` | 2xx | Endpoint Prometheus |

## Découverte des cibles Prometheus

Prometheus utilise la **découverte automatique via l'API Kubernetes** (`kubernetes_sd_configs`, rôle `endpoints`). Il scrape tous les Services du namespace `monitoring` annotés avec :

```yaml
annotations:
  prometheus.io/scrape: "true"
  prometheus.io/port: "<port>"
  prometheus.io/path: "/metrics"   # optionnel, /metrics par défaut
```

Le label `job` est dérivé du nom du Service via une règle de relabeling, ce qui donne des labels clairs dans Prometheus (`job="prometheus"`, `job="alertmanager"`, etc.).

## Requêtes PromQL principales

### Dashboard

| Panel | PromQL |
|---|---|
| A — Erreurs 5xx (5 min) | `sum(increase(http_requests_total{status=~"5.."}[5m]))` |
| B — Erreurs 4xx (5 min) | `sum(increase(http_requests_total{status=~"4.."}[5m]))` |
| B — Erreurs 5xx (5 min) | `sum(increase(http_requests_total{status=~"5.."}[5m]))` |
| C — Trafic 2xx (req/s) | `sum(rate(http_requests_total{status=~"2.."}[1m]))` |
| C — Trafic 4xx (req/s) | `sum(rate(http_requests_total{status=~"4.."}[1m]))` |
| C — Trafic 5xx (req/s) | `sum(rate(http_requests_total{status=~"5.."}[1m]))` |
| D — Camembert 2xx | `sum(increase(http_requests_total{status=~"2.."}[5m]))` |
| E — File de traitement | `app_queue_size` |

### Alertes

| Alerte | PromQL |
|---|---|
| ComponentDown | `up == 0` |
| TooMany5xxErrors | `sum(increase(http_requests_total{status=~"5.."}[5m])) > 10` |
| AlertmanagerUnavailableInKubernetes | `kube_deployment_status_replicas_available{deployment="alertmanager", namespace="monitoring"} == 0` |
| HighQueueSize | `app_queue_size > 80` |

## Seuil X pour l'alerte 5xx

**X = 10 erreurs sur 5 minutes.**

Justification : avec un trafic normal de ~2 req/s (dont ~20 % d'erreurs 5xx), on attend environ 12 erreurs 5xx par minute, soit 60 sur 5 minutes. En contexte nominal de TP sans trafic intensif, 10 erreurs sur 5 minutes représente un seuil bas volontairement sensible pour permettre de tester l'alerte facilement, sans pour autant se déclencher sur quelques appels isolés.

## Tests des alertes

### 1. Alerte TooMany5xxErrors (trop d'erreurs 5xx)

Générer rapidement plus de 10 erreurs 5xx en moins de 5 minutes :

```bash
for i in $(seq 1 20); do
  curl -sf http://localhost:8080/error > /dev/null
done
```

Vérifier dans Prometheus → Alerts que `TooMany5xxErrors` passe en état `PENDING` puis `FIRING` après 1 minute.

### 2. Alerte ComponentDown (composant indisponible)

Supprimer le déploiement de l'application :

```bash
kubectl scale deployment http-app --replicas=0 -n monitoring
```

Après ~15 s (un cycle de scrape), la cible `http-app` passe à `up=0`. Après 1 minute, l'alerte `ComponentDown{job="http-app"}` se déclenche.

Pour restaurer :
```bash
kubectl scale deployment http-app --replicas=1 -n monitoring
```

### 3. Alerte AlertmanagerUnavailableInKubernetes

Mettre Alertmanager à 0 réplicas :

```bash
kubectl scale deployment alertmanager --replicas=0 -n monitoring
```

La métrique `kube_deployment_status_replicas_available{deployment="alertmanager"}` passe à 0. Après 1 minute, l'alerte se déclenche dans Prometheus.

Pour restaurer :
```bash
kubectl scale deployment alertmanager --replicas=1 -n monitoring
```

### 4. Alerte HighQueueSize (file saturée)

La métrique `app_queue_size` varie aléatoirement entre 0 et 100 à chaque appel de `/process`. Pour forcer le déclenchement, appeler `/process` en boucle jusqu'à obtenir une valeur > 80, puis maintenir ce trafic pendant 2 minutes. En pratique avec le générateur de trafic actif, l'alerte se déclenche naturellement.

Pour vérifier la valeur courante :
```bash
curl -s http://localhost:8080/metrics | grep app_queue_size
```

## Hypothèses et limites

- **Persistance** : Les données Prometheus et Grafana utilisent `emptyDir` — elles sont perdues au redémarrage des pods. Acceptable pour un TP.
- **Grafana admin** : Le mot de passe admin est en clair dans le manifest (`admin`). À ne pas faire en production.
- **app_queue_size** : La file de traitement est simulée avec des valeurs aléatoires. Dans une vraie application, cette métrique représenterait la taille réelle d'une queue (Redis, RabbitMQ, etc.).
- **node-exporter** : Sans `hostNetwork: true`, les métriques réseau de l'hôte ne sont pas disponibles. Les métriques CPU, mémoire et filesystem du nœud kind fonctionnent correctement.
- **Alertmanager receiver** : Le receiver est configuré en mode "log only" (sans notification externe). Pour une vraie intégration, configurer un webhook, Slack, ou email.
