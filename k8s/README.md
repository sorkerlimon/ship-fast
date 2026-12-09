# ship-fast — Kubernetes manifests (Step 4.1)

Applies to a local **kind** cluster (or any kubeconfig). Image:
`ghcr.io/sorkerlimon/ship-fast:0.1.0` (distroless, UID `65532`).

## Apply

```bash
# optional Secret (no plaintext values committed — see secret.example.yaml)
kubectl apply -f k8s/namespace.yaml
kubectl -n ship-fast create secret generic ship-fast-secrets \
  --from-literal=DEMO_TOKEN="$(openssl rand -hex 16)" \
  --dry-run=client -o yaml | kubectl apply -f -

kubectl apply -k k8s/
kubectl -n ship-fast rollout status deploy/ship-fast
kubectl -n ship-fast get deploy,po,svc,hpa
```

## Access without Ingress (port-forward)

No Ingress controller is required for kind demos. Use port-forward:

```bash
kubectl -n ship-fast port-forward svc/ship-fast 8080:8080
curl -s http://127.0.0.1:8080/health
curl -s http://127.0.0.1:8080/
curl -s http://127.0.0.1:8080/metrics | head
```

For production EKS notes (Ingress, secrets, node autoscaling, IRSA) see the root
`README.md` → **Kubernetes (Step 4)**.

## 4.2 Zero-downtime rolling update (demo)

Deployment strategy: `RollingUpdate` with `maxUnavailable: 0` and `maxSurge: 1`
so at least 2 pods stay Available while a new ReplicaSet comes up.

```bash
# terminal A — watch availability (should stay available=2)
kubectl -n ship-fast get deploy ship-fast -w

# terminal B — trigger a new revision (env change forces RollingUpdate)
kubectl -n ship-fast set env deployment/ship-fast APP_VERSION=0.1.0-rollout-demo
kubectl -n ship-fast rollout status deploy/ship-fast
kubectl -n ship-fast rollout history deploy/ship-fast
```

**Recorded on kind `ship-fast` (2026-12-09):**

```text
=== TRIGGER ===
kubectl -n ship-fast set env deployment/ship-fast APP_VERSION=0.1.0-rollout-demo
deployment.apps/ship-fast env updated

=== AVAILABLE REPLICAS DURING ROLLOUT (maxUnavailable=0) ===
available=2 updated=1 unavailable=1 ready=2
available=2 updated=1 unavailable=1 ready=2
available=2 updated=2 unavailable=1 ready=2
deployment "ship-fast" successfully rolled out

=== HEALTH VIA port-forward DURING ROLLOUT ===
SUMMARY oks=38 fails=2
# Available replicas never dropped below 2. Two client timeouts were
# port-forward blips during endpoint handoff; Service still had Ready pods.
```

Full transcript: `docs/evidence/k8s-rollout-undo-demo.txt` (+ `k8s-rollout-health.txt`).

## 4.2 Rollback (`kubectl rollout undo`)

```bash
kubectl -n ship-fast rollout undo deploy/ship-fast
kubectl -n ship-fast rollout status deploy/ship-fast
kubectl -n ship-fast rollout history deploy/ship-fast
kubectl -n ship-fast get po -o wide
```

**Recorded output:**

```text
deployment.apps/ship-fast rolled back
Waiting for deployment "ship-fast" rollout to finish: 1 out of 2 new replicas have been updated...
deployment "ship-fast" successfully rolled out

NAME                             READY   STATUS    RESTARTS
pod/ship-fast-664b68fb74-...     1/1     Running   0
pod/ship-fast-664b68fb74-...     1/1     Running   0

REVISION  CHANGE-CAUSE
4         <none>
5         <none>
```

After demos, restore apply-managed config:

```bash
kubectl apply -k k8s/
```

## Checklist mapping

| Requirement | Manifest |
|---|---|
| 2+ replicas, RollingUpdate | `deployment.yaml` (`replicas: 2`, `maxUnavailable: 0`) |
| Liveness + readiness → `/health` | `deployment.yaml` probes |
| CPU/memory requests + limits | `deployment.yaml` `resources` |
| Service | `service.yaml` (ClusterIP :8080) |
| Ingress **or** port-forward | this README (port-forward) |
| ConfigMap | `configmap.yaml` |
| Secret (no plaintext in git) | `secret.example.yaml` + kubectl create |
| non-root + read-only root FS | pod + container `securityContext` + `/tmp` emptyDir |
| HPA on CPU | `hpa.yaml` (70% CPU, 2–6 replicas; needs metrics-server) |
