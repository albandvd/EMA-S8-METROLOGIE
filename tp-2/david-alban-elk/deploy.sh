#!/bin/bash
set -e

CLUSTER_NAME="logging-tp"
APP_IMAGE="http-app-elk"
APP_TAG="v1.0.0"
AQI_IMAGE="air-quality-importer"
AQI_TAG="v1.0.0"

# -------------------------------------------------------------------
# 0. Dataset
# -------------------------------------------------------------------
if [ ! -f "datasets/Air_Quality.log" ]; then
  if [ -f "../datasets/Air_Quality.log" ]; then
    echo "==> Copie du dataset Air Quality..."
    mkdir -p datasets
    cp ../datasets/Air_Quality.log datasets/
  else
    echo "ERROR: datasets/Air_Quality.log introuvable. Placer le fichier dans datasets/ ou ../datasets/"
    exit 1
  fi
fi

# -------------------------------------------------------------------
# 1. Cluster kind
# -------------------------------------------------------------------
echo "==> Création du cluster kind..."
kind create cluster --name "$CLUSTER_NAME" 2>/dev/null || echo "Cluster déjà existant, on continue."

# -------------------------------------------------------------------
# 2. Build des images Docker
# -------------------------------------------------------------------
echo "==> Construction de l'image de l'application..."
docker build -t "${APP_IMAGE}:${APP_TAG}" ./app

echo "==> Construction de l'image air-quality-importer..."
# Le Dockerfile COPY depuis le contexte courant (root du projet)
cp datasets/Air_Quality.log air-quality-importer/Air_Quality.log
docker build \
  -t "${AQI_IMAGE}:${AQI_TAG}" \
  ./air-quality-importer
rm -f air-quality-importer/Air_Quality.log

# -------------------------------------------------------------------
# 3. Chargement des images dans kind
# -------------------------------------------------------------------
echo "==> Chargement des images dans kind..."
kind load docker-image "${APP_IMAGE}:${APP_TAG}"    --name "$CLUSTER_NAME"
kind load docker-image "${AQI_IMAGE}:${AQI_TAG}"   --name "$CLUSTER_NAME"

# -------------------------------------------------------------------
# 4. Application des manifests
# -------------------------------------------------------------------
echo "==> Application des manifests Kubernetes..."
kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-elasticsearch.yaml
kubectl apply -f manifests/02-kibana.yaml
kubectl apply -f manifests/03-logstash-config.yaml
kubectl apply -f manifests/04-logstash.yaml
kubectl apply -f manifests/05-filebeat-rbac.yaml
kubectl apply -f manifests/06-filebeat-config.yaml
kubectl apply -f manifests/07-filebeat.yaml
kubectl apply -f manifests/08-app.yaml

# -------------------------------------------------------------------
# 5. Attente Elasticsearch
# -------------------------------------------------------------------
echo "==> Attente qu'Elasticsearch soit prêt (peut prendre 2-3 min)..."
kubectl wait --for=condition=available deployment/elasticsearch -n logging --timeout=300s

echo "==> Vérification de la santé d'Elasticsearch..."
kubectl port-forward svc/elasticsearch 9200:9200 -n logging &
ES_PF_PID=$!
sleep 5

for i in $(seq 1 30); do
  STATUS=$(curl -sf http://localhost:9200/_cluster/health 2>/dev/null | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('status','red'))" 2>/dev/null || echo "red")
  if [ "$STATUS" = "green" ] || [ "$STATUS" = "yellow" ]; then
    echo "  Elasticsearch prêt (status: $STATUS)"
    break
  fi
  echo "  Attente Elasticsearch... ($i/30)"
  sleep 10
done

# -------------------------------------------------------------------
# 6. Attente des autres composants
# -------------------------------------------------------------------
echo "==> Attente des composants restants..."
kubectl wait --for=condition=available deployment/kibana    -n logging --timeout=300s
kubectl wait --for=condition=available deployment/logstash  -n logging --timeout=300s
kubectl wait --for=condition=available deployment/http-app  -n logging --timeout=120s

# -------------------------------------------------------------------
# 7. Import Air Quality
# -------------------------------------------------------------------
echo "==> Lancement de l'import Air Quality..."
kubectl apply -f manifests/09-air-quality-job.yaml
echo "  Job lancé. Attente de complétion (peut prendre 2-3 min)..."
kubectl wait --for=condition=complete job/air-quality-importer -n logging --timeout=300s || \
  echo "  (timeout ou job déjà terminé)"

# -------------------------------------------------------------------
# 8. Configuration Kibana (data views)
# -------------------------------------------------------------------
echo "==> Configuration des Data Views Kibana..."
sleep 10

# Port-forward Kibana si pas déjà actif
kubectl port-forward svc/kibana 5601:5601 -n logging &
KB_PF_PID=$!
sleep 5

bash kibana/setup-kibana.sh || echo "  (setup Kibana à faire manuellement, voir kibana/setup-kibana.sh)"

# Nettoyage des port-forwards temporaires
kill "$ES_PF_PID" "$KB_PF_PID" 2>/dev/null || true

# -------------------------------------------------------------------
# Résumé
# -------------------------------------------------------------------
echo ""
echo "==> Déploiement terminé !"
echo ""
echo "Ouvrir les port-forwards (dans des terminaux séparés ou en arrière-plan) :"
echo "  kubectl port-forward svc/elasticsearch  9200:9200  -n logging &"
echo "  kubectl port-forward svc/kibana         5601:5601  -n logging &"
echo "  kubectl port-forward svc/http-app       8080:8080  -n logging &"
echo ""
echo "  Kibana     : http://localhost:5601"
echo "  ES         : http://localhost:9200"
echo "  Application: http://localhost:8080"
echo ""
echo "Générer du trafic depuis l'hôte :"
echo "  APP_URL=http://localhost:8080 ./generate-traffic.sh"
echo ""
echo "Générer du trafic depuis le cluster :"
echo "  kubectl apply -f manifests/10-traffic-generator.yaml"
