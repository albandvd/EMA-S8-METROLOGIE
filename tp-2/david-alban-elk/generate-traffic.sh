#!/bin/bash
# Génère du trafic HTTP vers l'application depuis la machine hôte.
# Usage : APP_URL=http://localhost:8080 ./generate-traffic.sh

APP_URL="${APP_URL:-http://localhost:8080}"
INTERVAL="${INTERVAL:-1}"

echo "Génération de trafic vers $APP_URL (Ctrl+C pour arrêter)"
echo "Endpoints : /, /process (2xx) | /not-found, /bad-request (4xx) | /error (5xx)"
echo ""

counter=0
while true; do
  curl -sf "$APP_URL/"              > /dev/null 2>&1 || true
  curl -sf "$APP_URL/process"       > /dev/null 2>&1 || true
  curl -sf "$APP_URL/not-found"     > /dev/null 2>&1 || true
  curl -sf "$APP_URL/bad-request"   > /dev/null 2>&1 || true

  # Erreur 5xx environ 1 fois sur 4
  if [ $(( counter % 4 )) -eq 0 ]; then
    curl -sf "$APP_URL/error" > /dev/null 2>&1 || true
  fi

  counter=$((counter + 1))
  if [ $(( counter % 10 )) -eq 0 ]; then
    echo "[$(date '+%H:%M:%S')] $counter cycles envoyés"
  fi

  sleep "$INTERVAL"
done
