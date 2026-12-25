#!/usr/bin/env bash
set -euo pipefail

CONTAINER="${CONTAINER:-oracle}"
PDB="${PDB:-PDB1}"
TAG="BACKUP_$(date +%Y%m%d_%H%M%S)"
LOG_FILE="rman-backup-${TAG}.log"

echo "Contenedor: ${CONTAINER}"
echo "PDB: ${PDB}"
echo "Etiqueta: ${TAG}"

docker exec -i "${CONTAINER}" rman target / <<RMAN | tee "${LOG_FILE}"
backup as compressed backupset pluggable database ${PDB} tag '${TAG}';
restore pluggable database ${PDB} validate;
list backup tag '${TAG}';
exit;
RMAN

echo "Backup y validación terminados. Registro: ${LOG_FILE}"
