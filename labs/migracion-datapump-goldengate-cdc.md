# Migración Oracle con Data Pump + GoldenGate CDC — hoja de práctica

Preparada el 20 dic 2026 a partir de la clase de hoy (Exadata, GoldenGate,
CDC, particionamiento, ASH, storage/SAN). Patrón: carga inicial consistente
con Data Pump en un SCN conocido + GoldenGate aplicando solo los cambios
posteriores a ese SCN. Resultado: migración con downtime mínimo (solo el corte).

> Nota de versión: los comandos GGSCI de abajo son los clásicos y sirven para
> entender el flujo. En GoldenGate Microservices / Studio Free la creación de
> Extract/Replicat se hace por interfaz web o REST (receta one-way), pero el
> orden y los conceptos son los mismos. Verifica la sintaxis exacta en tu
> imagen antes de ejecutar. Claves siempre como `<tu_clave>`, nunca en claro
> en archivos que se suban a GitHub.

## La idea en una frase

Extract empieza a capturar **antes** del export; el dump es una foto
consistente en el SCN X; Replicat arranca `aftercsn X` y aplica únicamente
lo que cambió después de la foto. Sin huecos y sin duplicados.

## Paso 0 — Preparación y decisiones

- Qué se migra: normalmente los **esquemas de aplicación**, no SYS/SYSTEM.
  Full solo si es base nueva completa y se revisa qué objetos de sistema
  hacen falta (usuarios, roles, tablespaces, directorios, jobs).
- Inventario previo: tamaño por esquema, tablas sin PK/unique, LOBs,
  secuencias, triggers, jobs, dblinks, dependencias entre esquemas.
- Destino creado y probado: versión, charset, tablespaces, espacio.
- Ventana de corte acordada y plan de vuelta atrás (rollback): el origen
  sigue intacto hasta validar el destino; no se borra nada en el corte.

## Paso 1 — ARCHIVELOG y parámetro de replicación

```sql
select log_mode from v$database;              -- debe decir ARCHIVELOG
alter system set enable_goldengate_replication=true scope=both;
show parameter enable_goldengate_replication;
```

Sin ARCHIVELOG, Extract no puede leer el redo archivado y la captura se
rompe en cuanto el online redo rota. En RAC, el parámetro va en todas las
instancias (`scope=both` con `sid='*'` si hace falta).

## Paso 2 — Supplemental logging

```sql
alter database add supplemental log data;
select supplemental_log_data_min from v$database;   -- YES / IMPLICIT

-- Tablas sin PK ni unique: registrar todas las columnas para que
-- UPDATE/DELETE identifiquen la fila en destino
alter table esquema.tabla add supplemental log data (all) columns;
```

GoldenGate necesita la clave de cada fila cambiada. Sin supplemental
logging, un UPDATE puede llegar a destino sin forma segura de localizar la
fila. Alternativa moderna por tabla: `ADD TRANDATA esquema.*` desde GGSCI,
que activa el logging necesario por tabla.

## Paso 3 — Usuario GoldenGate

```sql
create user ggadmin identified by <tu_clave> default tablespace users;
-- Laboratorio:
grant connect, resource, dba to ggadmin;
-- Producción: privilegios mínimos según la guía de tu versión, no DBA.
exec dbms_goldengate_auth.grant_admin_privilege('GGADMIN');
```

En destino, el usuario de Replicat necesita aplicar DML sobre los esquemas
migrados y su tabla de checkpoint (para saber hasta dónde aplicó si se cae).

## Paso 4 — Extract y Pump en origen (antes del export)

```
add extract ext1, tranlog, begin now
add exttrail ./dirdat/lt, extract ext1
edit params ext1
```
Params de `ext1`:
```
userid ggadmin, password <tu_clave>
exttrail ./dirdat/lt
table esquema.*;
```
```
add extract pump1, exttrailsource ./dirdat/lt
add rmttrail ./dirdat/rt, extract pump1
edit params pump1        -- rmthost <destino>, mgrport <puerto>, passthru
start extract ext1
start extract pump1
info all                 -- ext1 y pump1 en RUNNING, lag bajando a 0
```

Extract captura redo a trail local; Pump envía el trail al destino. Desde
este momento ningún cambio se pierde, aunque el export tarde horas.
Vigila espacio para trails: si Replicat no aplica, el trail crece.

## Paso 5 — SCN y Data Pump (la foto consistente)

```sql
select current_scn from v$database;   -- anota este SCN: es tu punto X
```

```bash
expdp usuario/<tu_clave> schemas=ESQUEMA directory=DATA_PUMP_DIR \
  dumpfile=migracion.dmp logfile=exp.log flashback_scn=<scn>

impdp usuario/<tu_clave> schemas=ESQUEMA directory=DATA_PUMP_DIR \
  dumpfile=migracion.dmp logfile=imp.log
```

- `flashback_scn` da consistencia exactamente en X; todo cambio posterior
  lo trae GoldenGate. Sin esto, el dump mezcla momentos distintos.
- En destino, durante la carga inicial conviene dejar triggers y jobs
  desactivados y revisar constraints/FK al final de la importación.
- Revisa el log de impdp: objetos inválidos, grants que faltan, tablespaces.
- Alternativa sin dumpfile: `network_link` en impdp (copia por dblink),
  útil en laboratorio entre PDBs, más lenta en producción grande.

## Paso 6 — Replicat en destino desde el SCN

```
add replicat rep1, exttrail ./dirdat/rt, checkpointtable ggadmin.chkpt
edit params rep1
```
Params de `rep1`:
```
userid ggadmin, password <tu_clave>
assumetargetdefs
map esquema.*, target esquema.*;
```
```
start replicat rep1, aftercsn <scn>
info replicat rep1       -- vigilar lag hasta 0 y sin errores (abend)
stats replicat rep1      -- filas aplicadas por tabla
```

`aftercsn <scn>` evita duplicar lo que ya vino en el dump. Lag en cero =
destino sincronizado con origen, listo para el corte. Si Replicat abenda,
el error típico es fila no encontrada/duplicada: casi siempre supplemental
logging o un SCN mal anotado.

## Paso 7 — Verificación antes del corte

- Conteos por tabla origen vs destino con el lag en cero.
- Muestreo de filas cambiadas durante la copia (INSERT/UPDATE/DELETE de
  prueba en laboratorio; en producción, tablas críticas acordadas).
- Objetos inválidos: `select count(*) from dba_objects where status='INVALID'`
  por esquema; recompilar y explicar cada uno que quede.
- Secuencias: GoldenGate no garantiza el valor final; tras el corte,
  ajustar cada secuencia destino por encima del máximo usado en origen.
- Jobs/triggers destino: siguen desactivados hasta el corte para que no
  dupliquen trabajo mientras sincroniza.

## Paso 8 — Corte (el único downtime)

1. Parar la aplicación / poner origen en solo lectura.
2. Esperar lag de Extract, Pump y Replicat en cero. Confirmarlo, no suponerlo.
3. Verificación rápida: conteos y una transacción de prueba en destino.
4. Ajustar secuencias, activar triggers y jobs en destino.
5. Cambiar la conexión de la aplicación al destino.
6. Dejar el origen intacto un tiempo acordado como vuelta atrás; el
   desmantelamiento (decommissioning) es un paso posterior y aprobado.

## Errores frecuentes que preguntan en entrevista

- Empezar el export antes que Extract: cambios perdidos entre foto y captura.
- Olvidar supplemental logging en tablas sin PK: UPDATE/DELETE sin clave.
- Anotar mal el SCN o no usar `flashback_scn`: duplicados o huecos.
- No vigilar el espacio de trails durante una carga inicial larga.
- Activar jobs en destino antes del corte: trabajo duplicado.
- Confundir snapshot de storage con backup: RMAN sigue siendo el backup.

## Práctica pequeña en tu contenedor (cuando aceptes la licencia)

- Origen: PDB1 · Destino: PDB1_CLONE (ya existen en tu oracle-free:23).
- Una tabla pequeña de CURSO con PK y otra sin PK, para ver la diferencia
  del supplemental logging.
- Secuencia de la práctica: pasos 1–4, anotar SCN, expdp/impdp de ese
  esquema, INSERT/UPDATE/DELETE en origen **durante** la copia, paso 6,
  y comprobar que los tres cambios llegan una sola vez.
- Cierre: parar Replicat, hacer cambios, ver el trail acumular y el
  catch-up al arrancar. Eso es monitoreo de sincronización en vivo.
- Tu Core i3 va justo: solo Oracle + GoldenGate, pasos pequeños y
  confirmados, `docker stats` a la vista. Nada de `docker compose down -v`.

## Frases de entrevista

ES: «Migro con Data Pump en un SCN consistente y GoldenGate CDC aplicando
los cambios posteriores con `aftercsn`; vigilo el lag hasta cero y el corte
es solo cambiar la conexión, con el origen intacto como vuelta atrás.»

EN (B1): "I migrate with Data Pump at a consistent SCN and GoldenGate CDC
for the changes after that point. I monitor the lag until it is zero, then
the cutover is only switching the connection, keeping the source as
rollback."
