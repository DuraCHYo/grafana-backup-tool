# grafana-backup-tool Helm chart

Deploys [grafana-backup-tool](https://github.com/durachyo/grafana-backup-tool) as a Kubernetes
CronJob. The chart is release-scoped, supports multiple isolated environments in the same or
different namespaces, and can optionally run a one-off restore Job.

| | |
| --- | --- |
| Chart version | `2.1.0` |
| App version | `v2.0.0` |
| Kubernetes | `>= 1.27` recommended (required only for `cronjob.timeZone`) |

---

## TL;DR

```bash
helm install grafana-backup ./charts/grafana-backup-tool \
  --namespace grafana-backup --create-namespace \
  --set grafana.url=https://grafana.example.com \
  --set grafana.token=glsa_xxx \
  --set backup.s3.bucket=grafana-backups
```

For two environments, install the chart twice — resources are namespaced by release:

```bash
# dev
helm install grafana-backup-dev ./charts/grafana-backup-tool \
  --namespace grafana-dev --create-namespace \
  -f values-dev.yaml

# prod
helm install grafana-backup-prod ./charts/grafana-backup-tool \
  --namespace grafana-prod --create-namespace \
  -f values-prod.yaml
```

This produces `grafana-backup-dev-grafana-backup-tool` in `grafana-dev` and
`grafana-backup-prod-grafana-backup-tool` in `grafana-prod`. Neither release can overwrite the
other's ConfigMap, Secret or CronJob.

> Migrating from `2.0.x`? See [Breaking changes](#breaking-changes-in-210).

---

## Authentication

The tool supports two authentication modes. A service account token wins when both are present.

### Service account token (recommended)

```yaml
grafana:
  url: https://grafana.example.com
  token: glsa_xxxxxxxxxxxxxxxxxxxx
```

### Basic auth

```yaml
grafana:
  url: https://grafana.example.com
  admin:
    account: backup
    password: super-secret
```

### Existing Secret

Use this with External Secrets, Sealed Secrets, SOPS, etc. The Secret must contain the keys
configured in `secret.secretKeys` (`GRAFANA_TOKEN`, `GRAFANA_ADMIN_PASSWORD`,
`AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY` by default).

```yaml
secret:
  useExisting: true
  existingSecret: grafana-backup-credentials
```

### ArgoCD Vault Plugin (AVP)

Keep `useExisting: false`, put AVP placeholders directly into the values and annotate the
generated Secret:

```yaml
grafana:
  token: "<infrastructure/data/grafana-backup#token>"
backup:
  s3:
    accessKey: "<infrastructure/data/grafana-backup#access_key>"
    secretKey: "<infrastructure/data/grafana-backup#secret_key>"
secret:
  annotations:
    avp.kubernetes.io/path: "infrastructure/data/grafana-backup"
```

The chart writes credentials through `stringData`, so AVP values are replaced before
Kubernetes base64-encodes them. The old `secret.isVault` flag is no longer needed.

---

## Object storage (S3 / MinIO / Garage / R2)

Upload is enabled by setting a bucket. Leave the access keys empty to use IAM roles / IRSA /
instance profiles.

```yaml
backup:
  s3:
    endpoint: https://minio.example.com      # omit for AWS S3
    bucket: grafana-backups
    key: daily                               # object key prefix
    region: us-east-1
    accessKey: minioadmin
    secretKey: minioadmin
```

When the archive is missing locally during a restore, the tool downloads it from the bucket
automatically.

If S3 is **not** configured, enable local persistence — otherwise the archive is written to the
ephemeral container filesystem and disappears when the pod finishes:

```yaml
backup:
  persistence:
    enabled: true
    size: 20Gi
    storageClass: fast
    # existingClaim: grafana-backups-pvc   # use an existing PVC instead
    # keepOnDelete: true                  # keep the PVC on helm uninstall
```

When persistence is enabled, `BACKUP_DIR` defaults to the mount path (`/backup`). Override it with
`backup.dir` if needed.

---

## Scheduling

```yaml
cronjob:
  enabled: true
  schedule: "0 4 * * *"
  timeZone: "Europe/Berlin"     # Kubernetes >= 1.27
  concurrencyPolicy: Forbid
  suspend: false
  startingDeadlineSeconds: 300
  successfulJobsHistoryLimit: 3
  failedJobsHistoryLimit: 3
  backoffLimit: 2
  activeDeadlineSeconds: null
  ttlSecondsAfterFinished: null
```

Back up only selected components:

```yaml
backup:
  components:
    - dashboards
    - folders
    - alert-rules
```

This renders `args: [save, --components, dashboards,folders,alert-rules]`. Use `cronjob.args`
to take full control of the container arguments.

### Run a backup immediately

```bash
kubectl create job --from=cronjob/grafana-backup-prod-grafana-backup-tool \
  --namespace grafana-prod grafana-backup-manual

kubectl logs --namespace grafana-prod -l job-name=grafana-backup-manual -f
```

---

## Restore

The chart can create a one-off restore Job. It is disabled by default.

```yaml
restore:
  enabled: true
  archive: 2026-12-01-04-00.tgz
  components: [dashboards]      # optional; dependencies are added automatically
  hook: true                    # run as a Helm post-install/post-upgrade hook
```

With `hook: true` the restore runs on install **and on every upgrade while it stays enabled**,
which is usually what you want for an explicit, temporary `helm upgrade --set restore.enabled=true`.
Set `restore.hook: false` to render a plain Job instead and manage it yourself.

The archive is read from `BACKUP_DIR` and downloaded from S3 when it is not present locally.

---

## Resources, scheduling and security

The chart exposes the usual pod controls:

```yaml
image:
  repository: ghcr.io/durachyo/grafana-backup-tool
  tag: ""                    # defaults to .Chart.AppVersion
  digest: ""                 # takes precedence over tag
  pullPolicy: IfNotPresent

imagePullSecrets: []

serviceAccount:
  create: true
  name: ""
  annotations: {}            # e.g. eks.amazonaws.com/role-arn for IRSA
  automountServiceAccountToken: true

cronjob:
  resources:
    requests:
      cpu: 100m
      memory: 256Mi
    limits:
      cpu: 500m
      memory: 512Mi
  podSecurityContext:
    fsGroup: 1000
  securityContext:
    allowPrivilegeEscalation: false
    readOnlyRootFilesystem: true
    capabilities:
      drop: ["ALL"]
  nodeSelector: {}
  tolerations: []
  affinity: {}
  priorityClassName: ""
  topologySpreadConstraints: []
```

> If you enable `readOnlyRootFilesystem`, mount a writable `emptyDir` at `/tmp` through
> `extraVolumes`/`extraVolumeMounts` if your environment needs it.

Additional environment variables and volumes shared by the backup and restore pods:

```yaml
extraEnv:
  - name: HTTP_PROXY
    value: http://proxy:3128
extraEnvFrom:
  - secretRef:
      name: my-extra-secret
extraVolumes:
  - name: custom-ca
    configMap:
      name: custom-ca
extraVolumeMounts:
  - name: custom-ca
    mountPath: /etc/ssl/certs/custom-ca.crt
    subPath: ca.crt
```

---

## Values

| Key | Type | Default | Description |
| --- | --- | --- | --- |
| `nameOverride` | string | `""` | Override the chart name used in resource names. |
| `fullnameOverride` | string | `""` | Fully override the generated resource name. |
| `image.repository` | string | `ghcr.io/durachyo/grafana-backup-tool` | Container image repository. |
| `image.tag` | string | `""` | Image tag; defaults to `appVersion`. |
| `image.digest` | string | `""` | Image digest; takes precedence over the tag. |
| `image.pullPolicy` | string | `IfNotPresent` | Image pull policy. |
| `imagePullSecrets` | list | `[]` | Image pull secrets. |
| `namespace.create` | bool | `false` | Create the target namespace when it differs from the release namespace. |
| `namespace.name` | string | `""` | Target namespace; defaults to the release namespace. |
| `serviceAccount.create` | bool | `true` | Create a ServiceAccount. |
| `serviceAccount.name` | string | `""` | ServiceAccount name; defaults to the fullname. |
| `serviceAccount.annotations` | object | `{}` | ServiceAccount annotations (IRSA, Workload Identity, ...). |
| `serviceAccount.automountServiceAccountToken` | bool | `true` | Mount the ServiceAccount token. |
| `commonLabels` | object | `{}` | Extra labels for all resources. |
| `commonAnnotations` | object | `{}` | Extra annotations for all resources. |
| `grafana.url` | string | `http://grafana.grafana.svc.cluster.local:80` | Grafana URL (no trailing slash). |
| `grafana.verifySSL` | bool | `false` | Verify Grafana TLS certificates. |
| `grafana.token` | string | `""` | Service account token (preferred). |
| `grafana.admin.account` | string | `"backup"` | Basic auth username. |
| `grafana.admin.password` | string | `""` | Basic auth password. |
| `backup.components` | list | `[]` | Components to back up; empty means all. |
| `backup.dir` | string | `""` | Backup directory; defaults to the PVC mount or `_OUTPUT_`. |
| `backup.fileFormat` | string | `"%Y-%m-%d-%H-%M"` | Archive timestamp format. |
| `backup.prettyPrint` | bool | `false` | Pretty-print generated JSON files. |
| `backup.logLevel` | string | `INFO` | Log level (`DEBUG`, `INFO`, `WARNING`, `ERROR`). |
| `backup.s3.endpoint` | string | `http://gitlab-minio-svc.gitlab.svc.cluster.local:9000` | S3-compatible endpoint. |
| `backup.s3.bucket` | string | `grafana-backup` | Bucket name; empty disables upload. |
| `backup.s3.key` | string | `daily` | Object key prefix. |
| `backup.s3.region` | string | `us-east-1` | S3 region. |
| `backup.s3.accessKey` | string | `""` | S3 access key (empty = IAM role). |
| `backup.s3.secretKey` | string | `""` | S3 secret key (empty = IAM role). |
| `backup.persistence.enabled` | bool | `false` | Create/use a PVC for local archives. |
| `backup.persistence.existingClaim` | string | `""` | Use an existing PVC. |
| `backup.persistence.mountPath` | string | `/backup` | PVC mount path. |
| `backup.persistence.accessModes` | list | `[ReadWriteOnce]` | PVC access modes. |
| `backup.persistence.size` | string | `10Gi` | PVC size. |
| `backup.persistence.storageClass` | string | `""` | PVC storage class; empty uses the default. |
| `backup.persistence.annotations` | object | `{}` | PVC annotations. |
| `backup.persistence.keepOnDelete` | bool | `false` | Keep the PVC on `helm uninstall`. |
| `cronjob.enabled` | bool | `true` | Create the CronJob. |
| `cronjob.schedule` | string | `0 4 * * *` | Cron schedule. |
| `cronjob.timeZone` | string | `""` | IANA time zone (Kubernetes >= 1.27). |
| `cronjob.suspend` | bool | `false` | Suspend the CronJob. |
| `cronjob.concurrencyPolicy` | string | `Forbid` | `Allow`, `Forbid` or `Replace`. |
| `cronjob.startingDeadlineSeconds` | int | `300` | Starting deadline. |
| `cronjob.successfulJobsHistoryLimit` | int | `3` | Retained successful jobs. |
| `cronjob.failedJobsHistoryLimit` | int | `3` | Retained failed jobs. |
| `cronjob.backoffLimit` | int | `2` | Job retries. |
| `cronjob.activeDeadlineSeconds` | int | `null` | Job deadline. |
| `cronjob.ttlSecondsAfterFinished` | int | `null` | Automatic Job cleanup TTL. |
| `cronjob.restartPolicy` | string | `Never` | Pod restart policy. |
| `cronjob.args` | list | `[]` | Override the generated container arguments. |
| `cronjob.annotations` | object | `{}` | CronJob annotations. |
| `cronjob.labels` | object | `{}` | Extra CronJob labels. |
| `cronjob.jobAnnotations` | object | `{}` | Job template annotations. |
| `cronjob.podAnnotations` | object | `{}` | Pod annotations. |
| `cronjob.podLabels` | object | `{}` | Extra pod labels. |
| `cronjob.resources` | object | `{}` | Container resources. |
| `cronjob.podSecurityContext` | object | `{}` | Pod security context. |
| `cronjob.securityContext` | object | `{}` | Container security context. |
| `cronjob.nodeSelector` | object | `{}` | Node selector. |
| `cronjob.tolerations` | list | `[]` | Tolerations. |
| `cronjob.affinity` | object | `{}` | Affinity rules. |
| `cronjob.priorityClassName` | string | `""` | Priority class. |
| `cronjob.topologySpreadConstraints` | list | `[]` | Topology spread constraints. |
| `restore.enabled` | bool | `false` | Create the restore Job. |
| `restore.archive` | string | `""` | Archive name to restore (required when enabled). |
| `restore.components` | list | `[]` | Components to restore; empty means all. |
| `restore.hook` | bool | `true` | Run as a Helm post-install/post-upgrade hook. |
| `restore.backoffLimit` | int | `0` | Restore Job retries. |
| `restore.activeDeadlineSeconds` | int | `null` | Restore Job deadline. |
| `restore.ttlSecondsAfterFinished` | int | `null` | Restore Job cleanup TTL. |
| `restore.annotations` | object | `{}` | Restore Job annotations. |
| `restore.labels` | object | `{}` | Extra restore Job labels. |
| `restore.podAnnotations` | object | `{}` | Restore pod annotations. |
| `restore.podLabels` | object | `{}` | Extra restore pod labels. |
| `secret.useExisting` | bool | `false` | Use an existing Secret instead of creating one. |
| `secret.existingSecret` | string | `""` | Existing Secret name. |
| `secret.name` | string | `""` | Generated Secret name; defaults to the fullname. |
| `secret.annotations` | object | `{}` | Generated Secret annotations (AVP, etc.). |
| `secret.secretKeys.grafanaToken` | string | `GRAFANA_TOKEN` | Secret key for the Grafana token. |
| `secret.secretKeys.grafanaAdminPassword` | string | `GRAFANA_ADMIN_PASSWORD` | Secret key for the admin password. |
| `secret.secretKeys.awsAccessKeyId` | string | `AWS_ACCESS_KEY_ID` | Secret key for the S3 access key. |
| `secret.secretKeys.awsSecretAccessKey` | string | `AWS_SECRET_ACCESS_KEY` | Secret key for the S3 secret key. |
| `secret.extraData` | object | `{}` | Extra entries in the generated Secret. |
| `configMap.extraData` | object | `{}` | Extra entries in the generated ConfigMap. |
| `extraEnv` | list | `[]` | Extra container environment variables. |
| `extraEnvFrom` | list | `[]` | Extra `envFrom` sources. |
| `extraVolumes` | list | `[]` | Extra pod volumes. |
| `extraVolumeMounts` | list | `[]` | Extra container volume mounts. |

---

## Breaking changes in 2.1.0

`2.0.x` had two issues that made multi-environment installs unsafe and could prevent the
container from starting at all:

1. **Hardcoded namespace and names.** Templates always used
   `namespace.name` (default `grafana-backup-tool`) and fixed resource names, ignoring the Helm
   release namespace/name. Installing the chart for two environments made the second release
   overwrite the first release's ConfigMap and Secret, so CronJob pods mounted the wrong
   environment's credentials.
   *Now:* names are `<release>-grafana-backup-tool`, and the namespace defaults to
   `.Release.Namespace`. Set `namespace.name` explicitly only if you really want to decouple it.
2. **`command: ["save"]`.** In Kubernetes `command` replaces the image ENTRYPOINT, so the pod
   tried to execute a nonexistent binary called `save`.
   *Now:* `command: ["grafana-backup"]` with `args: ["save", ...]`.
3. `secret.isVault` was removed. Credentials are always rendered through `stringData`, which works
   for both Helm and ArgoCD Vault Plugin.
4. `namespace.create` now defaults to `false`. Prefer `helm install --create-namespace`.
5. `cronjob.image.*` moved to the top-level `image.*`.

Existing values files remain valid for the common keys (`grafana.*`, `backup.s3.*`,
`cronjob.schedule`, `secret.secretKeys`, ...).

---

## Development

```bash
helm lint charts/grafana-backup-tool
helm template test charts/grafana-backup-tool --namespace test
helm template test charts/grafana-backup-tool -f my-values.yaml | kubectl apply --dry-run=server -f -
```

To package the chart:

```bash
helm package charts/grafana-backup-tool -d dist
```
