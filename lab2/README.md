# Oracle DBA Hands-On Labs — Lab 2

Continuing my Oracle DBA hands-on practice in an Oracle Free 23 container.

## Topics covered
- Exadata: compute nodes, storage cells, Smart Scan offload, HCC for historical data, IORM
- GoldenGate CDC: Extract, Pump, Replicat, trail files, lag monitoring
- Partitioning: range partitioning and partition pruning demonstrated with execution plans
- ASH: Active Session History sampling to find top SQL and wait events

## Example: partition pruning
```sql
create table t_part (id number, fecha date, valor number)
partition by range (fecha)
(partition p2025 values less than (date '2026-01-01'),
 partition p2026 values less than (date '2027-01-01'),
 partition pmax values less than (maxvalue));

explain plan for
select count(*) from t_part
where fecha >= date '2026-01-01' and fecha < date '2027-01-01';
select * from table(dbms_xplan.display);
-- PARTITION RANGE SINGLE: only P2026 is read
```

## Example: ASH top activity
```sql
select sql_id, event, count(*) samples
from v$active_session_history
where sample_time > sysdate - 1/24
group by sql_id, event
order by samples desc fetch first 10 rows only;
```

## Example: index vs full scan (Smart Scan decision)
```sql
create table t_exadata as
select level id, 'cliente_'||level nombre, mod(level,100) grupo
from dual connect by level <= 50000;
create index i_t_exadata on t_exadata(id);
exec dbms_stats.gather_table_stats(user,'T_EXADATA');

explain plan for select * from t_exadata where id = 12345;
select * from table(dbms_xplan.display);
-- INDEX RANGE SCAN, 1 row: Smart Scan adds little

explain plan for select count(*) from t_exadata where grupo = 7;
select * from table(dbms_xplan.display);
-- TABLE ACCESS FULL with filter GRUPO=7:
-- on Exadata this filter runs in the storage cell (Smart Scan)
```

## Example: GoldenGate readiness checks
```sql
select group#, status, bytes/1024/1024 mb from v$log;
select name, value from v$parameter
where name = 'enable_goldengate_replication';
```

## Example: partition row counts
```sql
select partition_name, num_rows
from user_tab_partitions
where table_name = 'T_PART';
-- P2025 6205, P2026 10407, PMAX 3388
```

Next topic: storage/SAN.
