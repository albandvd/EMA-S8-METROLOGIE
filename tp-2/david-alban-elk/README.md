# TP ELK Stack — David Alban

Stack ELK complète sur un cluster Kubernetes local (kind), sans Helm.

## Structure du projet

```
david-alban-elk/
├── README.md
├── deploy.sh                     # Script de déploiement complet
├── generate-traffic.sh           # Génération de trafic depuis l'hôte
├── app/
│   ├── main.py                   # Application Flask avec logs JSON
│   ├── Dockerfile
│   └── requirements.txt
├── air-quality-importer/
│   ├── Dockerfile                # FROM logstash:8.19.16
│   └── pipeline.conf             # Pipeline Logstash CSV
├── manifests/
│   ├── 00-namespace.yaml
│   ├── 01-elasticsearch.yaml     # Deployment + Service (NodePort 30920)
│   ├── 02-kibana.yaml            # Deployment + Service (NodePort 30601)
│   ├── 03-logstash-config.yaml   # ConfigMap : config + pipeline beats
│   ├── 04-logstash.yaml          # Deployment + Service
│   ├── 05-filebeat-rbac.yaml     # ServiceAccount + ClusterRole + CRB
│   ├── 06-filebeat-config.yaml   # ConfigMap : filebeat.yml
│   ├── 07-filebeat.yaml          # DaemonSet
│   ├── 08-app.yaml               # Deployment + Service (NodePort 30080)
│   ├── 09-air-quality-job.yaml   # Job Kubernetes (import one-shot)
│   └── 10-traffic-generator.yaml # Deployment générateur de trafic
└── kibana/
    ├── setup-kibana.sh           # Script de création des Data Views via API
    ├── data-views.ndjson         # Export des Data Views pour import
    └── dashboards.ndjson         # Export des dashboards (après création manuelle)
```

## Prérequis

- `kind` ≥ 0.23
- `kubectl`
- `docker`
- `curl` + `python3` (pour les scripts)

## Procédure de déploiement

```bash
# Déploiement complet en une commande (depuis david-alban-elk/)
chmod +x deploy.sh generate-traffic.sh kibana/setup-kibana.sh
./deploy.sh
```

Le script effectue dans l'ordre :
1. Vérification et copie du dataset Air Quality
2. Création du cluster kind `logging-tp`
3. Build des images Docker (`http-app-elk:v1.0.0`, `air-quality-importer:v1.0.0`)
4. Chargement des images dans kind
5. Application de tous les manifests Kubernetes
6. Attente de disponibilité d'Elasticsearch, Kibana, Logstash, App
7. Exécution du Job d'import Air Quality
8. Création des Data Views Kibana via l'API

### Déploiement manuel (pas à pas)

```bash
kind create cluster --name logging-tp

docker build -t http-app-elk:v1.0.0 ./app

cp datasets/Air_Quality.log air-quality-importer/
docker build -t air-quality-importer:v1.0.0 ./air-quality-importer
rm air-quality-importer/Air_Quality.log

kind load docker-image http-app-elk:v1.0.0      --name logging-tp
kind load docker-image air-quality-importer:v1.0.0 --name logging-tp

kubectl apply -f manifests/

# Attendre ES, puis :
kubectl apply -f manifests/09-air-quality-job.yaml
```

## Images de l'application

| Image | Tag | Construction |
|---|---|---|
| `http-app-elk` | `v1.0.0` | `docker build -t http-app-elk:v1.0.0 ./app` |
| `air-quality-importer` | `v1.0.0` | voir deploy.sh |

Les deux images utilisent `imagePullPolicy: Never` — elles sont chargées localement dans kind.

## Accès à Kibana et à l'application

Ouvrir des port-forwards :

```bash
kubectl port-forward svc/elasticsearch  9200:9200  -n logging &
kubectl port-forward svc/kibana         5601:5601  -n logging &
kubectl port-forward svc/http-app       8080:8080  -n logging &
```

| Interface   | URL                      | Identifiants |
|---|---|---|
| Kibana      | http://localhost:5601    | —            |
| Elasticsearch | http://localhost:9200  | —            |
| Application | http://localhost:8080    | —            |

> Les services sont aussi accessibles via NodePort si l'on connaît l'IP du nœud kind :
> ES: 30920, Kibana: 30601, App: 30080

## Génération des logs

### Depuis la machine hôte

```bash
# Après avoir ouvert le port-forward sur 8080
./generate-traffic.sh

# Varier la vitesse :
INTERVAL=0.5 ./generate-traffic.sh
```

Le script envoie en boucle :
- `GET /` et `GET /process` → **2xx**
- `GET /not-found` et `GET /bad-request` → **4xx**
- `GET /error` (1 fois sur 4) → **5xx**

### Depuis le cluster (générateur intégré)

```bash
kubectl apply -f manifests/10-traffic-generator.yaml
# Pour arrêter :
kubectl delete -f manifests/10-traffic-generator.yaml
```

### Tests manuels (curl)

```bash
curl http://localhost:8080/           # 200 — accueil
curl http://localhost:8080/process    # 200 — traitement avec job_id
curl http://localhost:8080/not-found  # 404 — ressource absente
curl http://localhost:8080/bad-request # 400 — paramètres invalides
curl http://localhost:8080/error      # 500 — erreur interne simulée
```

Chaque appel produit une ligne JSON dans stdout, collectée par Filebeat puis indexée par Logstash dans `app-logs-*`.

## Import du dataset Air Quality

Le dataset `Air_Quality.log` est un CSV de qualité de l'air de NYC (2008–2014).

### Méthode

1. Le `deploy.sh` copie le fichier dans `air-quality-importer/` avant le build Docker.
2. L'image `air-quality-importer:v1.0.0` embarque le CSV à `/data/Air_Quality.log`.
3. Le Job Kubernetes `09-air-quality-job.yaml` lance cette image : Logstash lit le CSV, le parse et l'indexe dans `air-quality-YYYY.MM.dd`.

### Import manuel (si le Job doit être relancé)

```bash
# Supprimer l'ancien job si terminé
kubectl delete job air-quality-importer -n logging --ignore-not-found

# Relancer
kubectl apply -f manifests/09-air-quality-job.yaml

# Suivre les logs
kubectl logs -f job/air-quality-importer -n logging
```

### Vérification

```bash
curl http://localhost:9200/air-quality-*/_count
# {"count": <N>, ...}
```

## Structuration des logs

L'application écrit chaque requête sous la forme d'une ligne JSON sur stdout.

### Champs communs

| Champ | Type | Exemple | Description |
|---|---|---|---|
| `@timestamp` | ISO 8601 | `2024-06-01T10:30:00.123Z` | Horodatage UTC de la requête |
| `level` | string | `INFO`, `WARNING`, `ERROR` | Niveau de log |
| `message` | string | `GET /process 200` | Message résumé |
| `request_id` | UUID | `a1b2c3d4-...` | Identifiant unique de la requête |
| `method` | string | `GET` | Méthode HTTP |
| `path` | string | `/process` | Chemin de la requête |
| `status_code` | int | `200`, `404`, `500` | Code de réponse HTTP |
| `duration_ms` | float | `45.2` | Durée de traitement en ms |
| `action` | string | `process_job` | Action applicative (comportement métier) |

### Champs spécifiques

| Endpoint | Champ supplémentaire | Description |
|---|---|---|
| `/process` | `job_id` | Identifiant du job traité (`job-xxxxxxxx`) |
| `/not-found` | `error` | `resource_not_found` |
| `/bad-request` | `error` | `invalid_parameters` |
| `/error` | `error_type`, `error_details` | Type et détail de l'erreur 5xx |

### Niveaux de log

- `INFO` → requêtes réussies (2xx)
- `WARNING` → erreurs client (4xx)
- `ERROR` → erreurs serveur (5xx)

### Choix de conception

- **Pas de logs sur `/health`** : les health probes de Kubernetes ne doivent pas polluer les index.
- **`request_id` UUID** : permet de retrouver une requête précise dans Kibana (recherche par identifiant).
- **`action`** : champ métier permettant de filtrer par comportement fonctionnel, indépendamment du chemin HTTP.
- **`level` textuel** : compatible avec les conventions ES/ECS, facile à filtrer dans Kibana.

## Recherches Kibana principales

### Data View : `app-logs-*`

| Recherche | KQL | Description |
|---|---|---|
| Toutes les erreurs | `level: ERROR` | Recherche par niveau |
| Erreurs 5xx | `status_code >= 500` | Par code HTTP |
| Erreurs 4xx | `status_code >= 400 AND status_code < 500` | Erreurs client |
| Par route | `path: "/error"` | Par chemin |
| Par identifiant | `request_id: "a1b2-..."` | Traçage d'une requête |
| Lenteurs | `duration_ms > 100` | Requêtes lentes |
| Jobs traités | `action: "process_job"` | Comportement métier |

### Recherche temporelle

Dans Discover, sélectionner une plage de temps dans le time picker (ex: Last 15 minutes) pour observer les logs récents après génération de trafic.

### Data View : `air-quality-*`

| Recherche | KQL | Description |
|---|---|---|
| Ozone | `pollutant_name: "Ozone (O3)"` | Par polluant |
| Fortes valeurs | `data_value > 10` | Par seuil |
| Bronx | `geo_place_name: "Bronx"` | Par lieu |
| Combinée | `pollutant_name: "Ozone (O3)" AND data_value > 10` | Multi-critères |

## Description des dashboards

### Dashboard développeur (investigation d'incident)

Contenu :
- **Évolution du taux d'erreur** : graphique ligne `level: ERROR` sur le temps — pour voir quand les erreurs ont commencé
- **Répartition des status codes** : camembert ou bar chart groupé par `status_code`
- **Routes les plus en erreur** : Top N par `path` filtré sur `level: ERROR`
- **Messages d'erreur récurrents** : Top N par `error_type`
- **Logs récents** : tableau Discover avec les champs `@timestamp`, `level`, `path`, `status_code`, `duration_ms`, `request_id`

Ce dashboard permet de répondre à : où sont les erreurs, depuis quand, quelles routes sont concernées, quels messages reviennent.

### Dashboard support (lecture non technique)

Contenu :
- **Indicateur santé** : Metric affichant le taux de succès (2xx / total) en %
- **Requêtes par minute** : graphique ligne du volume de trafic
- **Dernières erreurs** : tableau simplifié avec `@timestamp`, `message`, `path` pour les `level: ERROR`
- **Disponibilité** : compteur de requêtes réussies vs échouées sur 1 h

Ce dashboard est lisible sans connaître l'implémentation : pas de PromQL, pas de termes techniques. Il répond à "le service fonctionne-t-il ?".

### Dashboard Air Quality

Contenu :
- **Time series Lens** : `Average(data_value)` par `@timestamp`, découpé par `pollutant_name`
- **Heatmap ou table** : comparaison par période (année) et par polluant
- **Contrôle Options list** : filtre interactif sur `geo_place_name` (ex: Bronx, Manhattan)
- Période couverte : 2008–2014

## Hypothèses et limites

- **Sécurité Elasticsearch** : `xpack.security.enabled: false` pour simplifier le TP. À activer en production avec TLS et authentification.
- **Persistance** : Les données ES utilisent `emptyDir` — perdues au redémarrage du pod. Acceptable pour un TP.
- **Version des images** : Les images `8.19.16` sont des versions récentes connues. Le sujet spécifie `8.19.16` ; adapter si nécessaire en fonction de la disponibilité sur le registry Elastic.
- **Filebeat path** : Le filtre `/var/log/containers/*http-app*.log` n'indexe que les logs de notre app. Les logs des composants ELK eux-mêmes ne sont pas collectés (ce qui est voulu).
- **vm.max_map_count** : L'init container `increase-vm-max-map` requiert des privileges. Nécessaire pour Elasticsearch sur Linux/kind.
- **Air Quality job** : Le Job Logstash se termine une fois le CSV entièrement lu. Si l'ES n'est pas encore prêt, le Job retry automatiquement (backoffLimit: 3).
