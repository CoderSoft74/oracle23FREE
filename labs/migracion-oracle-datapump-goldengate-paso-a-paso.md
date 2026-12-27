# Migración Oracle con Data Pump + GoldenGate, paso a paso

## 1. Preparar origen
```sql
ALTER DATABASE FORCE LOGGING;
ALTER DATABASE ADD SUPPLEMENTAL LOG DATA;
SELECT log_mode, force_logging FROM v$database;
SELECT current_scn FROM v$database;
```
ARCHIVELOG debe estar activo.

## 2. Crear y arrancar Extract
Desde el prompt del sistema:
```bash
cd $OGG_HOME
./ggsci
```
En GGSCI origen crear Extract/Pump/trail según instalación y:
```text
START EXTRACT ext1
START EXTRACT pump1
INFO ALL
```
Extract debe capturar antes del export.

## 3. Anotar SCN y exportar
```sql
SELECT current_scn FROM v$database;
```
```bash
expdp "/ as sysdba" schemas=APP1,APP2 directory=DATA_PUMP_DIR dumpfile=apps.dmp logfile=exp.log flashback_scn=<SCN>
```

## 4. Importar en destino
```bash
impdp "/ as sysdba" schemas=APP1,APP2 directory=DATA_PUMP_DIR dumpfile=apps.dmp logfile=imp.log
```
Sin REMAP si mismo esquema/tablespace; REMAP_SCHEMA/REMAP_TABLESPACE si cambia.

## 5. Arrancar Replicat
En GGSCI destino:
```text
START REPLICAT rep1, AFTERCSN <SCN>
INFO REPLICAT rep1
LAG REPLICAT rep1
```

## 6. Validar y cortar
Esperar lag cero, conteos, objetos inválidos, pruebas de aplicación. Parar aplicación origen, último delta, cambiar conexión, validar. Mantener origen como vuelta atrás unos días.

## English B1
I start Extract before the export, export with flashback_scn, import the data, and then start Replicat with AFTERCSN to apply the later changes.
