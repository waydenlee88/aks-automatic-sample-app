# Loads the settings and points kubectl at this sample cluster only.
# Dot-source it:  . .\scripts\context.ps1
. (Join-Path $PSScriptRoot 'config.ps1')

foreach ($Tool in 'az', 'kubectl', 'kubelogin') {
    if (-not (Get-Command $Tool -ErrorAction SilentlyContinue)) {
        throw "$Tool is not installed or not on PATH. See the Prerequisites section of the README."
    }
}

if (-not (Test-Path -LiteralPath $env:KUBECONFIG)) {
    Write-Host "Fetching credentials for $Cluster into a sample-only kubeconfig..."
    az aks get-credentials --subscription $Subscription -g $Group -n $Cluster --file $env:KUBECONFIG
    if ($LASTEXITCODE -ne 0) { throw 'az aks get-credentials failed. Check the cluster name, resource group and your access.' }
    kubelogin convert-kubeconfig -l azurecli
    if ($LASTEXITCODE -ne 0) { throw 'kubelogin convert-kubeconfig failed.' }
}
