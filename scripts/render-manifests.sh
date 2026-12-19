#!/usr/bin/env bash
# Gera k8s/manifests/ a partir do Helm chart, para a instalação sem Helm (kubectl apply).
#  - guess-game.yaml: a aplicação, sem o Secret (a senha é criada na instalação, fora do Git)
#  - image-policy.yaml: a política de admission de imagens (exige Kubernetes 1.30+)
# Usa o helm local ou, se não houver, o helm numa imagem Docker.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/k8s/manifests"
mkdir -p "$OUT"

if command -v helm >/dev/null; then
  HELM=(helm); CHART="$ROOT/k8s/helm/guess-game"
else
  HELM=(docker run --rm -v "$ROOT/k8s/helm:/charts" alpine/helm:3.16.3); CHART=/charts/guess-game
fi
HEADER="# GERADO por scripts/render-manifests.sh a partir de k8s/helm/guess-game. Não edite à mão."

{ echo "$HEADER"
  "${HELM[@]}" template guess-game "$CHART" -n guess-game --skip-tests \
    --set postgres.auth.existingSecret=true --set imagePolicy.enabled=false
} > "$OUT/guess-game.yaml"

{ echo "$HEADER"
  "${HELM[@]}" template guess-game "$CHART" -n guess-game \
    --api-versions admissionregistration.k8s.io/v1/ValidatingAdmissionPolicy \
    --show-only templates/imagepolicy.yaml
} > "$OUT/image-policy.yaml"

echo "Gerado: $OUT/guess-game.yaml e $OUT/image-policy.yaml"
