# Clase Oracle — Despliegue, parcheo y actualización (12 dic 2026)

Laboratorio: Oracle Database 23ai Free 23.6 en Docker.
ORACLE_HOME: `/opt/oracle/product/23ai/dbhomeFree`
Conexión como SYS (clave en el `.env` local, nunca en este archivo).

## 1. OPatch en la edición Free

```bash
docker exec oracledb-free bash -lc '$ORACLE_HOME/OPatch/opatch lsinventory'
# Error: no such file or directory

docker exec oracledb-free bash -lc 'echo "ORACLE_HOME=$ORACLE_HOME"; ls /opt/oracle'
docker exec oracledb-free ls /opt/oracle/product/23ai/dbhomeFree/OPatch/
# OPatch no existe en la imagen Free
```

Conclusión:
- En producción (Enterprise/Standard) los parches se aplican con **OPatch**
  sobre el Oracle Home y después se corre **datapatch** para la parte SQL.
- En Free/contenedor no se parchea: se actualiza cambiando la **imagen**
  por una más nueva, conservando el volumen de datos.
  Es el principio de parcheo *out-of-place*: home nuevo, datos intactos.

## 2. Inventario desde dentro de la base

```sql
SELECT banner_full FROM v$version;

SELECT patch_id, patch_uid, version, status, action_time
FROM dba_registry_sqlpatch
ORDER BY action_time;

SELECT comp_id, version, status FROM dba_registry;
```

Resultado en el laboratorio (todo 23.0.0.0.0):
- VALID: CATALOG, CATPROC, XDB, CONTEXT, SDO, OLS, DV
- RAC: OPTION OFF (Free no incluye RAC)
- REMOVED: JAVAVM, XML, CATJAVA (imagen Free recortada, sin Java en la base)

## 3. Release Updates (RU)

- Desde 18c no hay *patch sets* como en 11g: hay **RU trimestrales**
  (enero, abril, julio, octubre).
- La versión cuenta la RU: en 19c, 19.3 fue la primera RU, luego 19.4, 19.5...
  El tercer número es la RU aplicada (ej. producción 19.21.0.0.0).
- Free dice 23.0.0.0.0 porque no recibe RU por OPatch.
- Orden en producción: OPatch apply → arrancar la base → datapatch →
  revisar `dba_registry_sqlpatch`.
- En clúster con Grid Infrastructure: **opatchauto** parchea GI y base
  nodo a nodo en rolling, sin tumbar todo el servicio.

## 4. Chequeo pre-upgrade: objetos inválidos

```sql
SELECT owner, object_name, object_type, status
FROM dba_objects
WHERE status = 'INVALID';

SELECT COUNT(*) AS invalidos FROM dba_objects WHERE status = 'INVALID';
-- Resultado: 0 — base sana para parchear o actualizar
```

## 5. AutoUpgrade y vías de upgrade

AutoUpgrade es la herramienta moderna: un solo `.jar` que hace chequeos
previos, correcciones automáticas, el upgrade y los pasos posteriores.
Complementa a DBUA (vía gráfica).

Flujo:
1. **Preupgrade**: compatibilidad, objetos inválidos, espacio, parámetros obsoletos.
2. **GRP (Guaranteed Restore Point)**: seguro antes de tocar nada;
   si el upgrade falla, vuelta atrás con Flashback.
3. **Upgrade** del diccionario con home nuevo, *out-of-place*.
4. **Post-upgrade**: recompilar inválidos con `utlrp.sql`, estadísticas, registro.

Vías que compara el examen 1Z0-083:
- DBUA / AutoUpgrade en el sitio.
- Data Pump export/import: bases pequeñas o cambio de plataforma.
- Plug-in de PDB: mover una PDB a un CDB de versión mayor
  (practicado en Semana 1 con unplug/plug).

## 6. Parámetro compatible

```sql
SHOW PARAMETER compatible;
SELECT name, value FROM v$parameter WHERE name = 'compatible';
-- compatible = 23.6.0
-- noncdb_compatible = FALSE (multitenant real)
```

`compatible` marca el nivel mínimo de compatibilidad de los archivos.
Tras un upgrade se sube solo cuando ya no se piensa volver atrás:
subirlo es irreversible.

## Resumen de la clase

1. Free no trae OPatch: actualización por imagen, principio out-of-place.
2. Registro sano: 23.0.0.0.0 VALID, RAC OFF, Java removido por ser Free.
3. RU trimestrales; la versión cuenta la RU aplicada.
4. Orden de parcheo: OPatch → datapatch → dba_registry_sqlpatch; opatchauto en GI.
5. AutoUpgrade con GRP como seguro; vías DBUA, Data Pump y plug-in de PDB.
6. Chequeos reales: 0 inválidos, compatible 23.6.0.
