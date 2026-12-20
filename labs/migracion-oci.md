# Migración hacia OCI — hoja de estudio (20 dic 2026)

Idea central: es el mismo patrón que ya viste (Data Pump + GoldenGate CDC), pero el destino vive en Oracle Cloud Infrastructure. Lo que cambia es la red, la seguridad (wallet/TDE), dónde van los dump files (Object Storage) y la licencia.

## 1. Elegir el destino en OCI

| Destino | Tú administras | Cuándo |
|---|---|---|
| Autonomous Database (ADB) | Casi nada: Oracle parchea, hace backup y tuning básico | Quieres salir de la administración; cargas OLTP o DW estándar |
| Base Database Service (VM/BM) | Sistema operativo y base, como on-premises | Necesitas control total, versiones o opciones concretas |
| Exadata Database Service | La base; Oracle la infraestructura Exadata | Cargas grandes, Smart Scan, consolidación |

Red: VCN con subred privada, conexión por VPN IPSec o FastConnect desde tu centro de datos. La base nunca se expone a internet; la aplicación se conecta con wallet (mTLS) y cadena TNS del wallet.

## 2. Elegir el método según downtime

- **Data Pump solo (offline):** simple. Downtime = export + subida + import. Bases pequeñas o ventana amplia.
- **Data Pump + GoldenGate CDC (online lógico):** foto inicial + sincronización, corte en minutos. Es el patrón de la hoja anterior, con Replicat en OCI.
- **RMAN / Data Guard (online físico):** standby físico en OCI y switchover al final. Exige misma versión y mismo endian; copia la base entera, no esquemas sueltos.
- **ZDM (Zero Downtime Migration):** herramienta gratuita de Oracle que orquesta todo lo anterior (Data Pump + GoldenGate, o RMAN + Data Guard) siguiendo MAA. En entrevista: "ZDM automatiza la migración; por debajo usa Data Pump y GoldenGate".

## 3. Antes de migrar: inventario y compatibilidad

1. Inventario: tamaño, versión, charset, opciones licenciadas, dependencias (db links, jobs, directorios), usuarios y privilegios.
2. **CPAT (Cloud Premigration Advisor Tool):** se corre en origen y reporta qué objetos no son compatibles con Autonomous Database antes de exportar. Siempre antes, no después del error.
3. Charset: en migración lógica (Data Pump/GoldenGate) origen y destino deben compartir charset; si no, hay conversión y riesgo de pérdida. Revisarlo en el inventario.
4. Licencia: **BYOL** (traes tu licencia Oracle a OCI) o licencia incluida en el servicio. Las opciones (RAC, Partitioning, Diagnostics Pack) se licencian aparte: no asumir que vienen.
5. TDE: en OCI la base va cifrada; si el origen usa TDE, planifica el wallet/claves. Los dump files se cifran con `encryption_pwd_prompt=yes`.

## 4. Preparar origen para CDC (si es online)

Igual que en la hoja de Data Pump + GoldenGate, más un punto que suele olvidarse:

```sql
select log_mode, force_logging from v$database;  -- ARCHIVELOG y YES
alter database force logging;                     -- sin esto, operaciones NOLOGGING no llegan al redo y GoldenGate las pierde
alter system set enable_goldengate_replication=true scope=both;
alter database add supplemental log data;
```

`FORCE LOGGING` es pregunta típica de entrevista: garantiza que todo cambio quede en el redo que lee Extract.

## 5. Carga inicial con Data Pump hacia OCI

Oracle recomienda modo **schemas** (no full) para Autonomous Database:

```bash
expdp usuario/clave schemas=ESQUEMA directory=DATA_PUMP_DIR \
  dumpfile=migracion%l.dmp logfile=exp.log \
  exclude=cluster,db_link parallel=4 \
  flashback_scn=<scn> encryption_pwd_prompt=yes
```

- `exclude=cluster,db_link`: objetos no soportados o que no deben viajar a ADB.
- `parallel` acorde a las CPU del destino; varios dump files con `%l`.
- `flashback_scn`: la foto consistente desde la que Replicat aplicará el delta (solo si hay CDC).

Los dump files se suben a un bucket **privado** de OCI Object Storage en la misma región que la base, y el import los lee desde ahí con la credencial de Object Storage creada en la base destino. Nada de dumps por correo ni buckets públicos.

## 6. Sincronización y corte

1. Extract captura en origen **antes** del export; Pump envía trails a OCI; Replicat aplica desde el SCN del export (`aftercsn`).
2. Vigilar **lag** hasta llegar a cero y revisar errores de Replicat.
3. Pruebas en OCI antes del corte: conteos por tabla, objetos inválidos, rendimiento con AWR/ASH, aplicación conectada por wallet.
4. Corte: parar aplicación en origen, último delta, verificar conteos, cambiar cadena de conexión al destino, validar con la aplicación.
5. Origen queda intacto unos días como vuelta atrás. Solo se apaga cuando el destino lleva días estable.

## 7. Errores frecuentes (entrevista)

- Exportar full incluyendo SYS/SYSTEM en vez de esquemas de aplicación.
- No correr CPAT y descubrir incompatibilidades en el import.
- Olvidar `FORCE LOGGING` o supplemental logging: el CDC pierde cambios en silencio.
- Charset distinto sin plan de conversión.
- Base destino expuesta a internet o dump files en bucket público.
- Asumir que la licencia on-premises cubre OCI sin BYOL, o que las opciones vienen incluidas.
- Apagar el origen el mismo día del corte, sin vuelta atrás.

## Frases de entrevista

Español: "Para migrar a OCI primero hago inventario y CPAT, elijo destino según cuánto quiero administrar, y si el downtime debe ser mínimo uso Data Pump con GoldenGate CDC, red privada y wallet; si hay ventana amplia, Data Pump solo. ZDM puede orquestar todo el proceso."

English B1: "To migrate to OCI, I first check compatibility with CPAT. If downtime must be very low, I use Data Pump for the initial load and GoldenGate CDC to sync the changes, with a private network and a wallet connection. If we have a maintenance window, Data Pump alone is enough."

## Fuentes

- Oracle ZDM: https://docs.oracle.com/en/database/oracle/zero-downtime-migration/zdmna
- Data Pump hacia Autonomous Database: https://docs.oracle.com/en/cloud/paas/autonomous-database/dedicated/adbaa/load-data-using-oracle-data-pump.html
