# Monitoring on Kubernetes (bonus)

Local graded path stays on Docker Compose (`docker-compose.monitoring.yml`).
For a cluster-native stack, use **kube-prometheus-stack**:

```bash
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
helm upgrade --install kps prometheus-community/kube-prometheus-stack \
  -n monitoring --create-namespace \
  -f monitoring/k8s/kube-prometheus-values.yaml

kubectl -n monitoring port-forward svc/kps-grafana 3000:80
```

`additionalScrapeConfigs` targets `ship-fast.ship-fast.svc:8080/metrics` (install the app via `k8s/` or Helm first).
Rotate the example Grafana password before any shared environment.
