Hoy practiqué RMAN y Data Guard en mi laboratorio Oracle Database 23ai Free.

Primero verifiqué el estado de las PDB y el modo ARCHIVELOG:

```sql
select name, open_mode from v$pdbs;
select log_mode from v$database;
```

Después revisé la configuración y los backups existentes en RMAN:

```rman
show all;
list backup summary;
```

Creé un backup comprimido de PDB1:

```rman
backup as compressed backupset pluggable database PDB1 tag 'CLASE_25DIC';
```

El backup terminó correctamente, incluyó los datafiles 25, 26 y 27, ocupó 91.88 MB comprimido y RMAN realizó automáticamente el autobackup del control file y SPFILE.

Luego validé que el backup pudiera utilizarse para restaurar, sin sobrescribir la PDB:

```rman
restore pluggable database PDB1 validate;
list backup tag 'CLASE_25DIC';
```

También revisé la preparación para Data Guard:

```sql
select database_role, protection_mode, switchover_status from v$database;

select dest_id, status, destination, target, archiver
from v$archive_dest
where status <> 'INACTIVE';

select name, db_unique_name, force_logging from v$database;

select group#, thread#, bytes/1024/1024 mb, status from v$log;
select count(*) standby_logs from v$standby_log;

show parameter log_archive_config
show parameter log_archive_dest_2
show parameter fal_server
```

La base está como PRIMARY, en ARCHIVELOG y con FORCE_LOGGING activado. Todavía no tiene standby, standby redo logs ni destino remoto configurado, por lo que el siguiente paso sería preparar una segunda base para completar la práctica de Data Guard.

Un backup no está completo hasta que validamos que puede restaurarse.

#Oracle #OracleDBA #RMAN #DataGuard #DatabaseAdministration #HighAvailability #DisasterRecovery
