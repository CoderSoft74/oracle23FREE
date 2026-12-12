# Clase Oracle — Rendimiento: AWR, ADDM y SQL Tuning Advisor (12 dic 2026)

Laboratorio: Oracle Database 23ai Free en Docker, CDB con `pdb1` y `pdb1_clone` en READ WRITE.
Conexión como SYS (clave en el `.env` local, nunca en este archivo).

## 1. Verificar estado

```sql
SHOW PDBS;
SELECT log_mode FROM v$database;
SELECT name, open_mode FROM v$pdbs;
SELECT SYS_CONTEXT('USERENV','CON_NAME') FROM dual;  -- debe decir CDB$ROOT
```

## 2. Configuración AWR

```sql
SET LINESIZE 200
SET PAGESIZE 100

SELECT dbid, snap_interval, retention FROM dba_hist_wr_control;
-- Resultado: snap_interval +00000 01:00:00 (cada 1 hora)
--            retention     +00008 00:00:00 (8 días) — valores por defecto

SELECT snap_id, begin_interval_time, end_interval_time
FROM dba_hist_snapshot
ORDER BY snap_id DESC
FETCH FIRST 5 ROWS ONLY;
```

Notas:
- Oracle también crea snapshot al arrancar y al apagar la base.
- Si el contenedor pasa apagado, no se acumulan los snapshots de cada hora.

## 3. Snapshot manual

El `EXEC` dio ORA-06550 por sintaxis; el paquete existe y está VALID en la edición Free.
La forma que funcionó, en la raíz del CDB:

```sql
BEGIN
  DBMS_WORKLOAD_REPOSITORY.CREATE_SNAPSHOT();
END;
/

SELECT snap_id, TO_CHAR(end_interval_time,'DD-MON HH24:MI') AS fin
FROM dba_hist_snapshot ORDER BY snap_id DESC FETCH FIRST 3 ROWS ONLY;
-- Snapshot 6 creado (12-DIC 13:42 hora del contenedor)
```

Comprobación del paquete:

```sql
SELECT object_name, object_type, status
FROM dba_objects
WHERE object_name = 'DBMS_WORKLOAD_REPOSITORY';
-- PACKAGE / PACKAGE BODY / SYNONYM, todos VALID
```

## 4. Carga medible en pdb1

```sql
ALTER SESSION SET CONTAINER = pdb1;

CREATE TABLE carga_awr AS
SELECT LEVEL AS id, 'fila_' || LEVEL AS texto, SYSDATE AS fecha
FROM dual CONNECT BY LEVEL <= 50000;

SELECT COUNT(*) FROM carga_awr WHERE texto LIKE '%999%';

SELECT /*+ FULL(c) */ COUNT(*) FROM carga_awr c, carga_awr d
WHERE c.id = d.id AND MOD(c.id, 100) = 0;

COMMIT;
```

Cerrar el intervalo desde la raíz:

```sql
ALTER SESSION SET CONTAINER = CDB$ROOT;

BEGIN
  DBMS_WORKLOAD_REPOSITORY.CREATE_SNAPSHOT();
END;
/
-- Snapshot 7
```

## 5. Reporte AWR del intervalo 6→7

```sql
@?/rdbms/admin/awrrpt.sql
-- report_type: text | num_days: 1 | begin_snap: 6 | end_snap: 7
-- report_name: awr_6_7.txt
```

El archivo queda en la carpeta desde donde se lanzó SQL*Plus (dentro del contenedor).
Localizarlo y copiarlo al host:

```bash
docker exec oracledb-free find /opt/oracle -name 'awr_6_7.txt' 2>/dev/null
docker cp oracledb-free:/ruta/awr_6_7.txt ~/awr_6_7.txt
grep -n -i -A 15 -E "Top (5|10).*Foreground Events" ~/awr_6_7.txt
```

### Interpretación del reporte (awr_6_7.txt)

- **Top 10 Foreground Events**: DB CPU 59,2 % primero (la base trabajando, no esperando);
  direct path write 18,4 % (el CTAS escribe directo a datafiles, saltando la buffer cache);
  db file sequential read 8,4 % (272 lecturas, 2 ms promedio, sanas);
  luego log file switch completion y direct path sync, típicos de carga que genera redo.
- **SQL ordered by Elapsed Time**: el CTAS encabeza con 1,0 s (15,2 % del DB time, 67 % I/O);
  segundo el propio CREATE_SNAPSHOT con 0,8 s (crear el snapshot también cuesta).
- **Load Profile**: DB Time total del intervalo ≈ 7 segundos. Carga pequeña, intervalo sano.

## 6. ADDM del mismo intervalo

```sql
@?/rdbms/admin/addmrpt.sql
-- begin_snap: 6 | end_snap: 7 | report_name: addm_6_7.txt
```

### Resultado (addm_6_7.txt)

- "There are no findings to report."
- DB time 7 segundos, sesiones activas promedio (AAS) 0,01.
- ADDM solo reporta hallazgos sobre un umbral de impacto en DB time;
  con poca actividad concluye que no hubo actividad significativa.
- Si el AAS es menor que el número de CPUs, la base no está saturada.

## 7. SQL Tuning Advisor

Sobre la consulta con comodín inicial, que no puede usar índice. En `pdb1`:

```sql
ALTER SESSION SET CONTAINER = pdb1;

DECLARE
  v_task VARCHAR2(30);
BEGIN
  v_task := DBMS_SQLTUNE.CREATE_TUNING_TASK(
    sql_text    => 'SELECT COUNT(*) FROM carga_awr WHERE texto LIKE ''%999%''' ,
    task_name   => 'tune_carga_like',
    description => 'Clase 12 dic - LIKE con comodin inicial');
  DBMS_SQLTUNE.EXECUTE_TUNING_TASK(task_name => 'tune_carga_like');
END;
/

SELECT DBMS_SQLTUNE.REPORT_TUNING_TASK('tune_carga_like') FROM dual;
```

Nota: el primer intento dio ORA-01756 por una comilla faltante al final del LIKE.
Al meter una cadena dentro de otra, cada comilla interna se duplica y al final van tres seguidas.
Si el nombre de tarea ya existe, usar otro (p. ej. `tune_carga_like2`) en los tres sitios.

## Resumen de la clase

1. AWR por defecto: snapshot cada 1 hora, retención 8 días.
2. Snapshot manual con bloque BEGIN...END en CDB$ROOT.
3. Carga medida entre dos snapshots y reporte AWR interpretado por eventos, SQL y Load Profile.
4. ADDM sin hallazgos con AAS 0,01: poca actividad, base sana.
5. SQL Tuning Advisor ejecutado sobre el LIKE con comodín inicial.
