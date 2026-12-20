
# Start the local cluster
minikube start
if ($LASTEXITCODE -ne 0) { exit 1 }

# Copy the local image into minikube
minikube image load portfolio-frontend:latest
if ($LASTEXITCODE -ne 0) { exit 1 }

# Send all YAML files from this folder to the cluster
kubectl apply -f $PSScriptRoot
kubectl get pods