# Shared settings for every script in this folder.
# Override any value with an environment variable before running, for example:
#   $env:AKS_SAMPLE_GROUP = 'rg-my-cluster'
$ErrorActionPreference = 'Stop'

$Root = Split-Path -Parent $PSScriptRoot
$StateDir = Join-Path $Root '.state'          # local only, listed in .gitignore
New-Item -ItemType Directory -Force -Path $StateDir | Out-Null

$Group     = if ($env:AKS_SAMPLE_GROUP)     { $env:AKS_SAMPLE_GROUP }     else { 'rg-aks-auto-demo' }
$Cluster   = if ($env:AKS_SAMPLE_CLUSTER)   { $env:AKS_SAMPLE_CLUSTER }   else { 'aks-auto-demo' }
$Namespace = 'aks-sample-notes'

# Use the subscription you are signed in to, unless you set one explicitly.
if ($env:AKS_SAMPLE_SUBSCRIPTION) {
    $Subscription = $env:AKS_SAMPLE_SUBSCRIPTION
} else {
    $Subscription = az account show --query id -o tsv
    if ($LASTEXITCODE -ne 0 -or -not $Subscription) { throw 'Run "az login" first.' }
}

# A dedicated kubeconfig keeps this sample away from your other clusters.
$env:KUBECONFIG = Join-Path $StateDir 'kubeconfig'
