{{- $longhorn := get .Data "longhorn" | default dict }}
{{- if get $longhorn "enabled" }}
apiVersion: v1alpha1
kind: UserVolumeConfig
name: longhorn
provisioning:
  diskSelector:
    match: '!system_disk'
  minSize: {{ $longhorn.minDiskSize }}
  grow: false
{{- end }}
