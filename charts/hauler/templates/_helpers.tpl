{{/*
Expand the name of the chart.
*/}}
{{- define "hauler.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create the prefix for every resource name, defaults to "hauler".
*/}}
{{- define "hauler.fullname" -}}
{{- default "hauler" .Values.fullnameOverride | trunc 40 | trimSuffix "-" }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
*/}}
{{- define "hauler.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Selector labels
*/}}
{{- define "hauler.selectorLabels" -}}
app.kubernetes.io/name: {{ include "hauler.name" . }}
app.kubernetes.io/instance: {{ .Release.Name }}
{{- end }}

{{/*
Common labels
*/}}
{{- define "hauler.labels" -}}
helm.sh/chart: {{ include "hauler.chart" . }}
{{ include "hauler.selectorLabels" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- with .Values.global.labels }}
{{ include "hauler.stringMap" . | trim }}
{{- end }}
{{- end }}

{{/*
Render a map of labels or annotations with every key and value quoted, since kubernetes only takes strings.
*/}}
{{- define "hauler.stringMap" -}}
{{- range $k, $v := . }}
{{ $k | quote }}: {{ $v | toString | quote }}
{{- end }}
{{- end }}

{{/*
Common annotations, call with (dict "root" $ "extra" $moreAnnotations).
*/}}
{{- define "hauler.annotations" -}}
{{- with merge (deepCopy (default dict .extra)) (deepCopy (default dict .root.Values.global.annotations)) }}
annotations:
  {{- include "hauler.stringMap" . | trim | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Create an image reference with the optional registry prefix, call with (dict "root" $ "image" $image).
*/}}
{{- define "hauler.image" -}}
{{- $tag := .image.tag | default .root.Chart.AppVersion | toString }}
{{- with .root.Values.global.imageRegistry }}
{{- printf "%s/%s:%s" (trimSuffix "/" .) $.image.repository $tag }}
{{- else }}
{{- printf "%s:%s" .image.repository $tag }}
{{- end }}
{{- end }}

{{- define "hauler.imagePullPolicy" -}}
{{- .Values.global.imagePullPolicy | default "IfNotPresent" }}
{{- end }}

{{- define "hauler.imagePullSecrets" -}}
{{- with .Values.global.imagePullSecrets }}
imagePullSecrets:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}

{{- define "hauler.serviceAccountName" -}}
{{- printf "%s-service-account" (include "hauler.fullname" .) }}
{{- end }}

{{- define "hauler.dataClaimName" -}}
{{- .Values.hauler.data.pvc.existingClaim | default (printf "%s-data" (include "hauler.fullname" .)) }}
{{- end }}

{{- define "hauler.ha" -}}
{{- if eq (.Values.global.mode | default "standalone") "ha" }}true{{- end }}
{{- end }}

{{/*
Create the access mode of the data pvc, ReadWriteOnce for standalone and ReadWriteMany for ha, unless set.
*/}}
{{- define "hauler.accessMode" -}}
{{- .Values.hauler.data.pvc.accessModes | default (ternary "ReadWriteMany" "ReadWriteOnce" (eq (include "hauler.ha" .) "true")) }}
{{- end }}

{{/*
Create the replicas of a server, 1 for standalone and 3 for ha, unless set. Call with (dict "root" $ "cfg" $server).
*/}}
{{- define "hauler.replicas" -}}
{{- if and (ne (toString .cfg.replicas) "") (ne (toString .cfg.replicas) "<nil>") }}
{{- .cfg.replicas | int }}
{{- else }}
{{- ternary 3 1 (eq (include "hauler.ha" .root) "true") }}
{{- end }}
{{- end }}

{{/*
Check if the hauler jobs read anything from the local node.
*/}}
{{- define "hauler.jobs.usesLocal" -}}
{{- $j := .Values.haulerJobs }}
{{- if or (dig "local" "hauls" list $j) (dig "local" "manifests" list $j) $j.store }}true{{- end }}
{{- end }}

{{/*
Create the name of the hauler jobs, a new job for every install, upgrade, and rollback.
*/}}
{{- define "hauler.jobs.name" -}}
{{- printf "%s-loader-%d" (include "hauler.fullname" .) .Release.Revision }}
{{- end }}

{{/*
Create the path of the file the hauler jobs write in the store once it's loaded, which the servers wait for... store save leaves it out of hauls.
*/}}
{{- define "hauler.jobs.marker" -}}
{{- printf "/store/.loaded-%d" .Release.Revision }}
{{- end }}

{{/*
Common pod security context
*/}}
{{- define "hauler.podSecurityContext" -}}
securityContext:
  runAsUser: 1001
  runAsGroup: 1001
  runAsNonRoot: true
  fsGroup: 1001
  fsGroupChangePolicy: OnRootMismatch
  seccompProfile:
    type: RuntimeDefault
{{- end }}

{{/*
Common container security context
*/}}
{{- define "hauler.containerSecurityContext" -}}
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: true
  capabilities:
    drop: ["ALL"]
{{- end }}

{{/*
Common hauler environment variables, the home on the pod's own pvc plus hauler's global flags from global.
*/}}
{{- define "hauler.env" -}}
{{- $g := .Values.global -}}
# matches the hauler image's own home, for images that set none
- name: HOME
  value: /home/hauler
{{- with $g.logLevel }}
- name: HAULER_LOG_LEVEL
  value: {{ . | quote }}
{{- end }}
{{- with $g.auditLevel }}
- name: HAULER_AUDIT_LEVEL
  value: {{ . | quote }}
{{- end }}
{{- if $g.ignoreErrors }}
- name: HAULER_IGNORE_ERRORS
  value: "true"
{{- end }}
{{- with $g.retries }}
- name: HAULER_RETRIES
  value: {{ . | quote }}
{{- end }}
{{- with $g.concurrency }}
- name: HAULER_CONCURRENCY
  value: {{ . | quote }}
{{- end }}
{{- with $g.blobConcurrency }}
- name: HAULER_BLOB_CONCURRENCY
  value: {{ . | quote }}
{{- end }}
{{- if or $g.caBundle.configMapName $g.caBundle.secretName }}
# adds the ca bundle to the image's own trusted certificates
- name: SSL_CERT_FILE
  value: /etc/hauler/ca/{{ $g.caBundle.key | default "ca.crt" }}
{{- end }}
{{- end }}

{{/*
Common mounts on the hauler image's own paths... the data pvc at /store, and the pod's own pvc at /home/hauler, /tmp, and the server's directory. Call with (dict "root" $ "serve" "registry").
*/}}
{{- define "hauler.mounts" -}}
- name: hauler-data
  mountPath: /store
- name: work
  mountPath: /home/hauler
  subPath: home
- name: work
  mountPath: /tmp
  subPath: tmp
{{- with .serve }}
- name: work
  mountPath: /{{ . }}
  subPath: {{ . }}
{{- end }}
{{- with .root.Values.global.caBundle }}
{{- if or .configMapName .secretName }}
- name: ca-bundle
  mountPath: /etc/hauler/ca
  readOnly: true
{{- end }}
{{- end }}
{{- end }}

{{/*
Common volumes, the data pvc and the pod's own pvc created and deleted with the pod. Call with (dict "root" $ "storage" $storage).
*/}}
{{- define "hauler.volumes" -}}
{{- $root := .root -}}
- name: hauler-data
  persistentVolumeClaim:
    claimName: {{ include "hauler.dataClaimName" $root }}
- name: work
  ephemeral:
    volumeClaimTemplate:
      metadata:
        labels:
          {{- include "hauler.selectorLabels" $root | nindent 10 }}
      spec:
        accessModes: ["ReadWriteOnce"]
        {{- with (.storage.storageClass | default $root.Values.hauler.data.pvc.storageClass) }}
        storageClassName: {{ . }}
        {{- end }}
        resources:
          requests:
            storage: {{ .storage.storageRequest }}
{{- with $root.Values.global.caBundle }}
{{- if and .configMapName .secretName }}
{{- fail "global.caBundle takes configMapName or secretName, not both" }}
{{- else if .configMapName }}
- name: ca-bundle
  configMap:
    name: {{ .configMapName }}
{{- else if .secretName }}
- name: ca-bundle
  secret:
    secretName: {{ .secretName }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Common pod metadata, the selector labels plus the component's podLabels and podAnnotations. Call with (dict "root" $ "cfg" $component "app" $app "annotations" $extra).
*/}}
{{- define "hauler.podMetadata" -}}
labels:
  app: {{ .app }}
  {{- include "hauler.selectorLabels" .root | nindent 2 }}
  {{- with omit (default dict .cfg.podLabels) "app" "app.kubernetes.io/name" "app.kubernetes.io/instance" }}
  {{- include "hauler.stringMap" . | trim | nindent 2 }}
  {{- end }}
{{- with merge (deepCopy (default dict .annotations)) (deepCopy (default dict .cfg.podAnnotations)) }}
annotations:
  {{- include "hauler.stringMap" . | trim | nindent 2 }}
{{- end }}
{{- end }}

{{/*
Common priority class, from the component or else global. Call with (dict "root" $ "cfg" $component).
*/}}
{{- define "hauler.priorityClassName" -}}
{{- with (.cfg.priorityClassName | default .root.Values.global.priorityClassName) }}
priorityClassName: {{ . }}
{{- end }}
{{- end }}

{{/*
Common scheduling, keeps every pod on one node when the data pvc is ReadWriteOnce. Call with (dict "root" $ "cfg" $component "isJob" true).
*/}}
{{- define "hauler.scheduling" -}}
{{- $root := .root -}}
{{- $rwo := eq (include "hauler.accessMode" $root) "ReadWriteOnce" }}
{{- $nodeSelector := deepCopy (default (default dict $root.Values.global.nodeSelector) .cfg.nodeSelector) }}
{{- if and $root.Values.haulerJobs.localNode (eq (include "hauler.jobs.usesLocal" $root) "true") (or $rwo .isJob) }}
{{- $_ := set $nodeSelector "kubernetes.io/hostname" $root.Values.haulerJobs.localNode }}
{{- end }}
{{- with $nodeSelector }}
nodeSelector:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with (default $root.Values.global.tolerations .cfg.tolerations) }}
tolerations:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- if $rwo }}
affinity:
  podAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      - topologyKey: kubernetes.io/hostname
        labelSelector:
          matchLabels:
            {{- include "hauler.selectorLabels" $root | nindent 12 }}
{{- end }}
{{- end }}

{{/*
Common init container that waits for the hauler jobs to load the store.
*/}}
{{- define "hauler.jobs.wait" -}}
- name: wait-for-hauler-jobs
  image: {{ include "hauler.image" (dict "root" . "image" .Values.hauler.debug.image) }}
  imagePullPolicy: {{ include "hauler.imagePullPolicy" . }}
  command: ["/bin/sh", "-c"]
  args:
    - |
      echo "waiting for {{ include "hauler.jobs.name" . }} to load the store"
      timeout {{ .Values.haulerJobs.timeout }} sh -c 'until [ -f {{ include "hauler.jobs.marker" . }} ]; do sleep 5; done'
  {{- include "hauler.containerSecurityContext" . | nindent 2 }}
  volumeMounts:
    - name: hauler-data
      mountPath: /store
      readOnly: true
{{- end }}
