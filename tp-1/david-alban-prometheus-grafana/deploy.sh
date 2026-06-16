#!/bin/bash
set -e

CLUSTER_NAME="monitoring-tp"
IMAGE_NAME="http-app"
IMAGE_TAG="v1.0.0"

echo "==> Création du cluster kind..."
kind create cluster --name "$CLUSTER_NAME" 2>/dev/null || echo "Cluster déjà existant, on continue."

echo "==> Construction de l'image Docker..."
docker build -t "${IMAGE_NAME}:${IMAGE_TAG}" ./app

echo "==> Chargement de l'image dans kind..."
kind load docker-image "${IMAGE_NAME}:${IMAGE_TAG}" --name "$CLUSTER_NAME"

echo "==> Application des manifests Kubernetes..."
kubectl apply -f manifests/00-namespace.yaml
kubectl apply -f manifests/01-prometheus-rbac.yaml
kubectl apply -f manifests/02-kube-state-metrics-rbac.yaml
kubectl apply -f manifests/03-node-exporter.yaml
kubectl apply -f manifests/04-kube-state-metrics.yaml
kubectl apply -f manifests/05-prometheus-config.yaml
kubectl apply -f manifests/06-alertmanager-config.yaml
kubectl apply -f manifests/07-prometheus.yaml
kubectl apply -f manifests/08-alertmanager.yaml
kubectl apply -f manifests/09-app.yaml
kubectl apply -f manifests/10-grafana-config.yaml

echo "==> Création du ConfigMap pour le dashboard Grafana..."
kubectl create configmap grafana-dashboard \
  --from-file=dashboard.json=grafana/dashboard.json \
  -n monitoring \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -f manifests/11-grafana.yaml

echo "==> Attente que les pods soient prêts..."
kubectl wait --for=condition=ready pod -l app=prometheus -n monitoring --timeout=120s
kubectl wait --for=condition=ready pod -l app=alertmanager -n monitoring --timeout=120s
kubectl wait --for=condition=ready pod -l app=http-app -n monitoring --timeout=120s
kubectl wait --for=condition=ready pod -l app=grafana -n monitoring --timeout=120s

echo ""
echo "==> Déploiement terminé !"
echo ""
echo "Accès aux interfaces (après port-forward ou via NodePort) :"
echo "  Prometheus   : http://localhost:9090  (NodePort 30090)"
echo "  Alertmanager : http://localhost:9093  (NodePort 30093)"
echo "  Grafana      : http://localhost:3000  (NodePort 30030)  admin/admin"
echo "  Application  : http://localhost:8080  (NodePort 30080)"
echo ""
echo "Pour activer le port-forward :"
echo "  kubectl port-forward svc/prometheus    9090:9090 -n monitoring &"
echo "  kubectl port-forward svc/alertmanager  9093:9093 -n monitoring &"
echo "  kubectl port-forward svc/grafana       3000:3000 -n monitoring &"
echo "  kubectl port-forward svc/http-app      8080:8080 -n monitoring &"
echo ""
echo "Pour générer du trafic depuis le cluster :"
echo "  kubectl apply -f manifests/12-traffic-generator.yaml"
