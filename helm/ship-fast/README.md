# ship-fast Helm chart

Packages the same workload as `k8s/` for staging/production value overlays.

```bash
# Staging
helm upgrade --install ship-fast ./helm/ship-fast \
  -f ./helm/ship-fast/values-staging.yaml \
  -n ship-fast --create-namespace

# Production
helm upgrade --install ship-fast ./helm/ship-fast \
  -f ./helm/ship-fast/values-production.yaml \
  -n ship-fast --create-namespace

# Secret still created out-of-band (never from git plaintext)
kubectl -n ship-fast create secret generic ship-fast-secrets \
  --from-literal=DEMO_TOKEN=replace-me --dry-run=client -o yaml | kubectl apply -f -
```

kind demos can keep using `kubectl apply -k k8s/`; Helm is the production-shaped path.
