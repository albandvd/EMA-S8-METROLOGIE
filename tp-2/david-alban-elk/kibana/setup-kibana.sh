#!/bin/bash
# Crée les Data Views Kibana via l'API.
# Prérequis : Kibana accessible sur http://localhost:5601

KB_URL="${KB_URL:-http://localhost:5601}"
HEADERS=(-H "Content-Type: application/json" -H "kbn-xsrf: true")

echo "==> Création de la Data View 'App Logs' (app-logs-*)..."
curl -sf -X POST "$KB_URL/api/data_views/data_view" \
  "${HEADERS[@]}" \
  -d '{
    "data_view": {
      "title": "app-logs-*",
      "name": "App Logs",
      "timeFieldName": "@timestamp"
    }
  }' | python3 -c "import sys,json; d=json.load(sys.stdin); print('  id:', d.get('data_view',{}).get('id','?'))" 2>/dev/null || \
  echo "  (data view app-logs-* déjà existante ou erreur)"

echo "==> Création de la Data View 'Air Quality' (air-quality-*)..."
curl -sf -X POST "$KB_URL/api/data_views/data_view" \
  "${HEADERS[@]}" \
  -d '{
    "data_view": {
      "title": "air-quality-*",
      "name": "Air Quality",
      "timeFieldName": "@timestamp"
    }
  }' | python3 -c "import sys,json; d=json.load(sys.stdin); print('  id:', d.get('data_view',{}).get('id','?'))" 2>/dev/null || \
  echo "  (data view air-quality-* déjà existante ou erreur)"

echo "==> Data Views configurées."
echo ""
echo "Importer les dashboards sauvegardés :"
echo "  curl -X POST '$KB_URL/api/saved_objects/_import?overwrite=true' \\"
echo "    -H 'kbn-xsrf: true' \\"
echo "    --form file=@kibana/dashboards.ndjson"
