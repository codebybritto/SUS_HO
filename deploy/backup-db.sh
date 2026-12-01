#!/usr/bin/env bash
set -euo pipefail

# Script de backup diário do PostgreSQL (mantém os últimos 14 dias)
BACKUP_DIR="/opt/backups/controle-paciente"
RETENTION_DAYS=14
TIMESTAMP="$(date +%Y-%m-%d_%H-%M-%S)"
BACKUP_FILE="${BACKUP_DIR}/controle_paciente_${TIMESTAMP}.sql.gz"

mkdir -p "$BACKUP_DIR"

echo "[$(date '+%Y-%m-%d %H:%M:%S')] Iniciando backup do banco PostgreSQL..."

docker exec controle_db pg_dump -U postgres --clean --if-exists --schema=public --schema=auth postgres | gzip > "$BACKUP_FILE"

if [ -s "$BACKUP_FILE" ]; then
  SIZE="$(du -h "$BACKUP_FILE" | cut -f1)"
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] Backup concluído com sucesso: $BACKUP_FILE ($SIZE)"
else
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] ERRO: Arquivo de backup vazio!" >&2
  rm -f "$BACKUP_FILE"
  exit 1
fi

# Remove backups mais antigos que RETENTION_DAYS dias
find "$BACKUP_DIR" -name "controle_paciente_*.sql.gz" -type f -mtime +${RETENTION_DAYS} -delete
echo "[$(date '+%Y-%m-%d %H:%M:%S')] Limpeza de backups antigos (> ${RETENTION_DAYS} dias) concluída."
