# Builds both apps and installs them in minikube
$ErrorActionPreference = 'Stop'
function Invoke-Step { & $args[0] $args[1..($args.Count - 1)]; if ($LASTEXITCODE -ne 0) { throw "Failed: $args" } }

# A new tag for every build, so Kubernetes notices the change
$tag = Get-Date -Format 'yyyyMMdd-HHmmss'
$root = Split-Path $PSScriptRoot

minikube status | Out-Null
if ($LASTEXITCODE -ne 0) { Invoke-Step minikube start }

Invoke-Step docker build -t "portfolio-frontend:$tag" "$root\portfolio_frontend"
Invoke-Step docker build -t "portfolio-backend:$tag" "$root\portfolio_backend"
Invoke-Step minikube image load "portfolio-frontend:$tag"
Invoke-Step minikube image load "portfolio-backend:$tag"

Invoke-Step helm upgrade --install portfolio "$PSScriptRoot\helm\portfolio" `
    -n portfolio --create-namespace `
    -f "$PSScriptRoot\helm\portfolio\values-local.yaml" `
    --set "frontend.image=portfolio-frontend:$tag" `
    --set "backend.image=portfolio-backend:$tag" `
    --wait --timeout 5m

kubectl get pods -n portfolio