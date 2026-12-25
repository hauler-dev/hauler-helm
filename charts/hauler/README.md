# Hauler Helm Chart

---

| Type | Chart Version | App Version |
| :---: | :---: | :---: |
| application | `3.0.0` | `2.2.0` |

## Installing the Chart

### Helm Install via Repository

```bash
helm repo add hauler-helm https://hauler-dev.github.io/hauler-helm
helm upgrade -i hauler hauler-helm/hauler-helm -n hauler-system --create-namespace -f values.yaml
```

### Helm Install via Registry

#### via GitHub Container Registry

```bash
helm upgrade -i hauler oci://ghcr.io/hauler-dev/hauler-helm -n hauler-system --create-namespace -f values.yaml
```

#### via DockerHub Container Registry

```bash
helm upgrade -i hauler oci://docker.io/hauler/hauler-helm -n hauler-system --create-namespace -f values.yaml
```

## What Gets Deployed

| Resource | Values | Default | Purpose |
| :---: | :---: | :---: | :---: |
| `hauler-data` | `hauler.data` | always | The hauler store, a pvc shared by every pod |
| `hauler-loader-<revision>` | `haulerJobs` | always | Loads the store from remote and local hauls and manifests |
| `hauler-registry` | `haulerRegistry` | enabled | `hauler store serve registry` |
| `hauler-fileserver` | `haulerFileserver` | enabled | `hauler store serve fileserver` |
| `hauler-git` | `haulerGit` | disabled | (EXPERIMENTAL) `hauler store serve git` |
| `hauler-debug` | `hauler.debug` | disabled | A shell with hauler and the store mounted, for troubleshooting |

Every install, upgrade, and rollback runs a new hauler job that loads the store, then restarts the servers. Each server waits for the hauler job, copies the store onto its own pvc, and serves that copy, so the running servers keep serving until the new ones are ready.

The chart runs the `hauler/hauler` image as built, on its own paths, and uses `hauler/hauler-debug` only for steps that need a shell (preparing the store, marking it loaded, and waiting for the hauler job). It sets `HOME=/home/hauler` so images built without a home directory work too.

See [values.yaml](values.yaml) for every option and its default.

## Storage

| Pvc | Values | Default | Mounted At |
| :---: | :---: | :---: | :---: |
| `hauler-data` | `hauler.data.pvc` | 48Gi | `/store`, the hauler store |
| one per hauler job | `haulerJobs.storage` | 16Gi | `/tmp` and `/home/hauler`... size it to the largest remote haul |
| one per registry pod | `haulerRegistry.storage` | 48Gi | `/registry`, its copy of the store, plus `/tmp` and `/home/hauler` |
| one per fileserver pod | `haulerFileserver.storage` | 16Gi | `/fileserver`, its copy of the files and charts, plus `/tmp` and `/home/hauler` |
| one per git pod | `haulerGit.storage` | 8Gi | `/git`, its copy of the git repositories, plus `/tmp` and `/home/hauler` |
| one per debug pod | `hauler.debug.storage` | 1Gi | `/tmp` and `/home/hauler` |

The pod pvcs are generic ephemeral volumes... Kubernetes creates each one with its pod and deletes it with the pod. They use `hauler.data.pvc.storageClass` unless their own `storageClass` is set, and need a storage class that provisions volumes on demand.

## Standalone and HA

`global.mode` sets the defaults for storage, replicas, and scheduling:

| | `standalone` (default) | `ha` |
| :---: | :---: | :---: |
| `hauler-data` | `ReadWriteOnce` | `ReadWriteMany`, the storage class must support it |
| server replicas | 1 each | 3 each |
| scheduling | every pod on the node with `hauler-data` | spread across nodes, with a PodDisruptionBudget |

`hauler.data.pvc.accessModes` and each server's `replicas` override the mode when set.

## Examples

### Load Remote and Local Content

```yaml
haulerJobs:
  # the node holding the local files
  localNode: node-1
  remote:
    manifests:
      - path: https://raw.githubusercontent.com/hauler-dev/hauler/main/testdata/hauler-manifest.yaml
    hauls:
      - path: https://path/to/haul.tar.zst
  local:
    hauls:
      - path: /opt/hauls/
        name: haul.tar.zst
```

Content is added to the existing store. Set `haulerJobs.reset: true` to empty it first, and a `haulerJobs.store` always replaces it. Local hauls, manifests, and stores are mounted read only from `localNode`, so they are never copied to a staging volume.

### Disconnected and Airgapped Image Mirror

```yaml
global:
  imageRegistry: registry.example.com
  imagePullSecrets:
    - name: registry-credentials
```

### Priority Class, Pod Labels, and Your Own CA

```bash
kubectl create configmap internal-ca -n hauler-system --from-file=ca.crt=internal-ca.pem
```

```yaml
global:
  priorityClassName: high-priority
  caBundle:
    configMapName: internal-ca
haulerRegistry:
  podLabels:
    team: platform
  podAnnotations:
    example.com/scrape: "true"
```

Each component's `priorityClassName` overrides `global.priorityClassName`. The ca bundle is added to the image's own trusted certificates for every hauler command, so remote content behind an internal ca loads without skipping tls verification. Use `secretName` instead of `configMapName` for a secret, and `key` when the file isn't named `ca.crt`.

### Registry with Basic Auth and TLS

```bash
htpasswd -Bc htpasswd admin
kubectl create secret generic registry-auth -n hauler-system --from-file=htpasswd
```

```yaml
haulerRegistry:
  basicAuth:
    secretName: registry-auth
  ingress:
    hostname: registry.example.com
    tls:
      enabled: true
      secretName: registry-tls
```

## Upgrading from 2.x

3.0.0 changes the values, so update the values file first... 2.x values files fail the chart's schema, which names every key that changed. The resource names, selectors, and the store at the root of `hauler-data` are unchanged, so a release upgrades in place once the values match.

- `hauler-data` defaults to `ReadWriteOnce`, and a pvc's access mode can't change... a 2.x release on the old `ReadWriteMany` default sets `global.mode: ha` or `hauler.data.pvc.accessModes: ReadWriteMany`
- the 2.x `hauler-loader` hook Job stays behind after the upgrade... remove it with `kubectl delete job hauler-loader -n hauler-system`
- the hauler job is a regular Job named `hauler-loader-<revision>` instead of a Helm hook, so `helm install --wait` works
- the servers wait for the hauler job with a file on `hauler-data` instead of `kubectl wait`, so the `rancher/kubectl` image, role, and role binding are gone... `hauler.initContainers.timeout` is now `haulerJobs.timeout`
- each server copies the store onto its own pvc instead of its container
- the hauler job only empties the store when `haulerJobs.reset` is true or `haulerJobs.store` is set
- `imagePullPolicy` is set once with `global.imagePullPolicy`, now `IfNotPresent`
- `haulerJobs.image` is gone... the hauler jobs use `hauler.image`, and `hauler.debug.image` for their shell steps
- `hauler.labels` and `hauler.annotations` are now `global.labels` and `global.annotations`
- `hauler.debug.command` and `hauler.debug.args` are gone... the debug pod runs a shell that sleeps
- the servers run with a read only root filesystem, and their probes use tcp so they also work with basic auth and tls
- `delayStart` now counts the 15 second startup checks allowed while a server copies the store, and defaults to 40... drop a 2.x `delayStart: 0`, which allows only 3
- `global` (with `priorityClassName` and `caBundle`) and each server's `tls`, `basicAuth`, `serveArgs`, `storage`, `priorityClassName`, `podLabels`, and `podAnnotations` are new

## Helm Chart Deployment Status

```bash
helm status hauler -n hauler-system
```

## Uninstalling the Chart

```bash
helm delete hauler -n hauler-system
```
