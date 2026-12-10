param([ValidateRange(1024,65535)][int]$Port = 18080)
. (Join-Path $PSScriptRoot 'context.ps1')
if (Get-NetTCPConnection -LocalPort $Port -State Listen -ErrorAction SilentlyContinue) {
    throw "Port $Port is already listening. If the sample is running, open http://127.0.0.1:$Port; otherwise choose a free port."
}
$Raw = az aks show --subscription $Subscription -g $Group -n $Cluster --query fqdn -o tsv
if ($LASTEXITCODE -ne 0) { throw 'Selected sample cluster cannot be inspected.' }
$Server = kubectl config view --minify -o jsonpath='{.clusters[0].cluster.server}'
if ($LASTEXITCODE -ne 0 -or ([uri]$Server).Host -ine $Raw) { throw 'Sample kubeconfig points to a different cluster.' }
Write-Host "Open http://127.0.0.1:$Port. Keep this terminal open; Ctrl+C stops only this local connection."
kubectl -n $Namespace port-forward service/notes-web "${Port}:8080" --address 127.0.0.1
if ($LASTEXITCODE -ne 0) { throw 'Port-forward failed; inspect sample readiness and local access.' }
