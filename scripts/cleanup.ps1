. (Join-Path $PSScriptRoot 'context.ps1')
$StatePath = Join-Path $StateDir 'deployment-state.json'
if (-not (Test-Path -LiteralPath $StatePath)) { throw 'No deployment-state.json found, so there is nothing this script can safely delete.' }
$State = Get-Content -Raw -LiteralPath $StatePath | ConvertFrom-Json
$Profile = az aks show --subscription $State.subscription -g $State.group -n $State.cluster -o json
if ($LASTEXITCODE -ne 0) { throw 'Cannot verify cluster ownership.' }
$Profile = ($Profile -join [Environment]::NewLine) | ConvertFrom-Json
$Server = kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}'
if ($LASTEXITCODE -ne 0 -or $Profile.id -ine $State.clusterId -or ([uri]$Server).Host -ine $Profile.fqdn) {
    throw 'Selected cluster differs from the sample deployment.'
}
$NamespaceJson = kubectl get namespace $State.namespace --ignore-not-found -o json
if ($LASTEXITCODE -ne 0) { throw 'Cannot verify namespace ownership.' }
if (-not $NamespaceJson) { Write-Output 'Sample namespace already absent.'; return }
$NamespaceObject = ($NamespaceJson -join [Environment]::NewLine) | ConvertFrom-Json
if ($NamespaceObject.metadata.uid -ne $State.namespaceUid -or $NamespaceObject.metadata.labels.'sample-run-id' -ne $State.runId) {
    throw 'Namespace UID or ownership changed; do not delete.'
}
Write-Host 'This deletes sample notes and the Delete-policy data disk. It does not delete the AKS cluster.'
if ((Read-Host "Type DELETE $($State.namespace) to delete this sample") -cne "DELETE $($State.namespace)") {
    throw 'Cleanup not approved.'
}
kubectl delete namespace $State.namespace --wait=true --timeout=180s
if ($LASTEXITCODE -ne 0) { throw 'Sample cleanup is incomplete; inspect finalizers and backing disk.' }
