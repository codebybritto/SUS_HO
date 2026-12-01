#!/usr/bin/env bash
set -euo pipefail

# Gera automaticamente deploy/.env com senhas fortes e chaves JWT (ANON_KEY e SERVICE_ROLE_KEY)
# Compatível com Ubuntu Server 24.04 (usa apenas bash + openssl, sem dependências extras)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ENV_FILE="$SCRIPT_DIR/.env"

if [ -f "$ENV_FILE" ]; then
  echo "ATENCAO: O arquivo $ENV_FILE já existe."
  read -r -p "Deseja sobrescrever e gerar novas chaves? (s/N): " CONFIRM
  if [[ ! "$CONFIRM" =~ ^[sS]$ ]]; then
    echo "Operação cancelada. Nenhum arquivo foi alterado."
    exit 0
  fi
fi

read -r -p "Digite a URL final do sistema (ex: https://pacientes.seudominio.com.br): " SITE_URL
SITE_URL="${SITE_URL%/}"
if [ -z "$SITE_URL" ]; then
  SITE_URL="http://localhost:8080"
fi

read -r -p "Cole o CLOUDFLARE_TUNNEL_TOKEN (ou deixe em branco para preencher depois): " CF_TOKEN

b64url() {
  openssl base64 -e -A | tr '+/' '-_' | tr -d '='
}

sign_jwt() {
  local payload="$1"
  local secret="$2"
  local header='{"alg":"HS256","typ":"JWT"}'
  local h64
  local p64
  local sig
  h64="$(printf '%s' "$header" | b64url)"
  p64="$(printf '%s' "$payload" | b64url)"
  sig="$(printf '%s' "${h64}.${p64}" | openssl dgst -binary -sha256 -hmac "$secret" | b64url)"
  printf '%s.%s.%s' "$h64" "$p64" "$sig"
}

POSTGRES_PASSWORD="$(openssl rand -hex 20)"
JWT_SECRET="$(openssl rand -hex 32)"
IAT="$(date +%s)"
EXP="$((IAT + 315360000))" # 10 anos

ANON_KEY="$(sign_jwt "{\"role\":\"anon\",\"iss\":\"supabase\",\"iat\":${IAT},\"exp\":${EXP}}" "$JWT_SECRET")"
SERVICE_ROLE_KEY="$(sign_jwt "{\"role\":\"service_role\",\"iss\":\"supabase\",\"iat\":${IAT},\"exp\":${EXP}}" "$JWT_SECRET")"

cat > "$ENV_FILE" <<EOF
SITE_URL=${SITE_URL}
POSTGRES_PASSWORD=${POSTGRES_PASSWORD}
JWT_SECRET=${JWT_SECRET}
ANON_KEY=${ANON_KEY}
SERVICE_ROLE_KEY=${SERVICE_ROLE_KEY}
CLOUDFLARE_TUNNEL_TOKEN=${CF_TOKEN}
EOF

chmod 600 "$ENV_FILE"

echo ""
echo "Arquivo $ENV_FILE gerado com sucesso!"
echo "Guarde uma cópia segura de $ENV_FILE (ele contém a senha do banco e as chaves JWT)."
