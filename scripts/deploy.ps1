. (Join-Path $PSScriptRoot 'context.ps1')

function K {
    & kubectl @args
    if ($LASTEXITCODE -ne 0) { throw "kubectl failed: $($args -join ' ')" }
}

# 1. Make sure we are talking to the intended AKS Automatic cluster.
$Profile = az aks show --subscription $Subscription -g $Group -n $Cluster -o json
if ($LASTEXITCODE -ne 0) { throw 'Cannot inspect the intended cluster.' }
$Profile = ($Profile -join [Environment]::NewLine) | ConvertFrom-Json
$Server = K config view --minify -o jsonpath='{.clusters[0].cluster.server}'
if (([uri]$Server).Host -ine $Profile.fqdn) { throw 'Kubeconfig does not match the intended cluster.' }
if ($Profile.sku.name -ne 'Automatic') { throw 'The selected cluster is not AKS Automatic.' }

# 2. Create the namespace once, and record who owns it so cleanup stays safe.
$Existing = K get namespace $Namespace --ignore-not-found -o name
$StatePath = Join-Path $StateDir 'deployment-state.json'
if ($Existing) {
    if (-not (Test-Path -LiteralPath $StatePath)) { throw 'Existing namespace has no local ownership record.' }
    $State = Get-Content -Raw -LiteralPath $StatePath | ConvertFrom-Json
    $NamespaceObject = (K get namespace $Namespace -o json) | ConvertFrom-Json
    if ($State.clusterId -ine $Profile.id -or $State.namespace -ne $Namespace -or
        $NamespaceObject.metadata.uid -ne $State.namespaceUid -or
        $NamespaceObject.metadata.labels.'sample-run-id' -ne $State.runId) {
        throw 'Existing namespace ownership does not match this deployment.'
    }
} else {
    $Run = [guid]::NewGuid().ToString()
    K create namespace $Namespace
    K label namespace $Namespace app.kubernetes.io/part-of=aks-lab-notes "sample-run-id=$Run" pod-security.kubernetes.io/enforce=restricted
    $NamespaceObject = (K get namespace $Namespace -o json) | ConvertFrom-Json
    $State = @{
        subscription=$Subscription; group=$Group; cluster=$Cluster; clusterId=$Profile.id;
        namespace=$Namespace; namespaceUid=$NamespaceObject.metadata.uid; runId=$Run
    }
    $State | ConvertTo-Json | Set-Content -LiteralPath $StatePath -Encoding utf8
}

# 3. Ship the app code to the cluster as a ConfigMap (no container registry needed).
$AppPath  = Join-Path $Root 'app\app.py'
$HtmlPath = Join-Path $Root 'app\index.html'
$Config = K create configmap notes-code -n $Namespace "--from-file=$AppPath" "--from-file=$HtmlPath" --dry-run=client -o yaml
$ConfigPath = Join-Path $StateDir 'code-configmap.yaml'
$Config | Set-Content -LiteralPath $ConfigPath -Encoding utf8

# 4. Validate on the server first, then apply.
$Manifest = Join-Path $Root 'k8s\deployment.yaml'
K apply --dry-run=server -f $ConfigPath -f $Manifest
K apply -f $ConfigPath -f $Manifest
K get 'pods,pvc,svc' -n $Namespace -o wide
Write-Output 'Manifests applied. Automatic node provisioning and disk binding may take several minutes.'
Write-Output 'The backend is intentionally one SQLite writer. Do not scale notes-api above one replica.'
