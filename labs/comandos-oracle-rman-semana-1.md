# Comandos Oracle y RMAN — Semana 1 (Fase 1, 1Z0-083)

Fecha: 10 de diciembre de 2026
Contenedor: `oracledb-free` (Oracle 23ai Free)
CDB: `FREE` · PDBs: `pdb1` (con_id 4) y `pdb1_clone` (con_id 6)

> Sin contraseñas en este archivo. Donde dice `<tu_clave_del_.env>`
> usa la clave de SYS guardada en tu `.env` local, que no se sube a Git.

## Conexión

```bash
docker exec -it oracledb-free sqlplus sys/<tu_clave_del_.env> as sysdba
docker exec -it oracledb-free rman target sys/<tu_clave_del_.env>@//localhost:1521/FREE
```

## Verificación inicial

```sql
SHOW PDBS;
SELECT log_mode FROM v$database;
SELECT name, creation_scn, creation_time FROM v$pdbs;
SELECT CURRENT_SCN FROM v$database;
```

## Memoria del contenedor

El contenedor venía con límite de 1 GB y estaba al 90% (929 MB).
Oracle 23ai Free necesita al menos 2 GB.

```bash
docker stats --no-stream
docker update --memory 4g --memory-swap 4g oracledb-free
docker stats --no-stream
```

En `docker-compose.yml`, el límite persistente es `mem_limit: 4g`
a nivel del servicio `oracle-db:`. Ojo: el archivo ya tenía 4G bajo
`deploy.resources.limits`, pero `docker compose` normal ignora
`deploy` (solo vale en Swarm), por eso seguía en 1 GB.

```yaml
oracle-db:
  mem_limit: 4g
```

No usar nunca `docker compose down -v`: los datos viven en los volúmenes.

## Clon de pdb1 a pdb1_clone

```sql
CREATE PLUGGABLE DATABASE pdb1_clone FROM pdb1;
ALTER PLUGGABLE DATABASE pdb1_clone OPEN;
ALTER PLUGGABLE DATABASE pdb1_clone SAVE STATE;
SHOW PDBS;
```

Comprobación de datos (la tabla `empleados` es de SYS, no de `app_user`):

```sql
ALTER SESSION SET CONTAINER = pdb1_clone;
SELECT * FROM sys.empleados;
```

Esperado: `(1, 'Jovanni')`.

## Unplug / Plug del clon

```sql
ALTER SESSION SET CONTAINER = CDB$ROOT;
ALTER PLUGGABLE DATABASE pdb1_clone UNPLUG INTO '/tmp/pdb1_clone.xml';
DROP PLUGGABLE DATABASE pdb1_clone KEEP DATAFILES;
CREATE PLUGGABLE DATABASE pdb1_clone USING '/tmp/pdb1_clone.xml';
ALTER PLUGGABLE DATABASE pdb1_clone OPEN;
ALTER PLUGGABLE DATABASE pdb1_clone SAVE STATE;
```

## Paralelismo

Advertencia del alert log: `parallel_max_servers` insuficiente.

```sql
SHOW PARAMETER parallel_max_servers;
ALTER SYSTEM SET parallel_max_servers = 4 SCOPE=BOTH;
SHOW PARAMETER parallel_max_servers;
```

## Pasar la CDB a ARCHIVELOG

El backup de un PDB en 23ai exige ARCHIVELOG. Cerrar el PDB no basta:
con `pdb1` en MOUNTED el backup seguía fallando con RMAN-06817.

```sql
SHUTDOWN IMMEDIATE;
STARTUP MOUNT;
ALTER DATABASE ARCHIVELOG;
ALTER DATABASE OPEN;
SELECT log_mode FROM v$database;
SHOW PDBS;
```

## Backup RMAN de pdb1

```text
BACKUP PLUGGABLE DATABASE pdb1;
LIST BACKUP OF PLUGGABLE DATABASE pdb1;
VALIDATE BACKUPSET <n>;
```

## Backup del clon

```text
BACKUP PLUGGABLE DATABASE pdb1_clone;
LIST BACKUP OF PLUGGABLE DATABASE pdb1_clone;
```

Ejemplo del 10 dic: BS Key 3, Full 542.41M, tag `TAG20261210T153859`,
Ckp SCN `4927235`, archivos 31, 32 y 33.

## Restore: recuperación a un punto en el tiempo (PITR)

Simulación de pérdida, solo en el clon:

```sql
ALTER SESSION SET CONTAINER = pdb1_clone;
DELETE FROM sys.empleados;
COMMIT;
SELECT * FROM sys.empleados;
```

Un `RESTORE` + `RECOVER` normal es recuperación completa: vuelve a
aplicar el `DELETE` y la tabla sale vacía. Para un borrado lógico hay
que parar el redo antes del `DELETE`, con `SET UNTIL SCN` o
`SET UNTIL TIME`.

Si el `UNTIL` es anterior al `CREATION_SCN` del clon actual, RMAN
falla con RMAN-20513. El clon se volvió a crear al hacer el plug, así
que el punto tiene que ser posterior a su creación. En este lab el
punto válido fue el Ckp SCN del backup del clon.

```sql
ALTER SESSION SET CONTAINER = CDB$ROOT;
ALTER PLUGGABLE DATABASE pdb1_clone CLOSE IMMEDIATE;
```

```text
RUN {
  SET UNTIL SCN = 4927235;
  RESTORE PLUGGABLE DATABASE pdb1_clone;
  RECOVER PLUGGABLE DATABASE pdb1_clone;
}
```

Tras una recuperación incompleta la apertura es con `RESETLOGS`:

```sql
ALTER PLUGGABLE DATABASE pdb1_clone OPEN RESETLOGS;
ALTER PLUGGABLE DATABASE pdb1_clone SAVE STATE;
ALTER SESSION SET CONTAINER = pdb1_clone;
SELECT * FROM sys.empleados;
```

Esperado: vuelve la fila `(1, 'Jovanni')`.

Tras el `OPEN RESETLOGS` conviene un backup nuevo, porque se abrió
una nueva encarnación. Ejemplo del 10 dic: nuevo backup del clon,
BS Key 6.

```text
BACKUP PLUGGABLE DATABASE pdb1_clone;
LIST BACKUP OF PLUGGABLE DATABASE pdb1_clone;
VALIDATE BACKUPSET <n>;
```

## Qué NO hacer

- No hacer `RESTORE DATABASE` en este lab (eso es la CDB entera).
- No restaurar sobre `pdb1`.
- No hacer `RESTORE` + `RECOVER` sin `SET UNTIL` para un borrado lógico.
- No abrir con `OPEN` normal tras una recuperación incompleta: es `OPEN RESETLOGS`.
- No borrar el backup con `DELETE BACKUP`.
- No usar `docker compose down -v`.
- No publicar contraseñas ni el `.env` en el repositorio.
