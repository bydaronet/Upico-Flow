# dev-down.ps1 — tears down the local dev stack started by dev-up.ps1.
# Pass -Volumes to also drop the Postgres data (fresh DB next time).
param(
  [switch]$Volumes
)
docker rm -f upico-pg upico-mock upico-bff 2>$null | Out-Null
docker network rm upico-dev 2>$null | Out-Null
if ($Volumes) {
  docker volume rm upico_gomod 2>$null | Out-Null
}
Write-Host "[dev-down] local stack stopped"
