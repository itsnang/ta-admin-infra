$ErrorActionPreference = "Stop"
Push-Location $PSScriptRoot
try {
  $env:GOOS = "linux"
  $env:GOARCH = "arm64"
  $env:CGO_ENABLED = "0"
  go build -tags lambda.norpc -ldflags="-s -w" -o bootstrap .
  Write-Host "Built ARM64 Lambda binary: $(Join-Path $PSScriptRoot 'bootstrap')"
} finally {
  Pop-Location
}
