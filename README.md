# Oracle 23 Free — Base de datos lista en un comando

Oracle Database 23ai Free (imagen `gvenzl/oracle-free:23`) levantada con Docker Compose, con inicialización de parámetros y persistencia de datos.

## Arranque

```bash
docker-compose up -d
```

| Dato | Valor |
|---|---|
| Puerto de base de datos | 1521 |
| Base de datos por defecto | `FREEPDB1` (configurable con `ORACLE_DATABASE`) |
| Persistencia | Volumen Docker `oracle_datadev` |
| Límites | 1 CPU, 4 GB de RAM |
| Healthcheck | `healthcheck.sh` cada 10 s |

## Configuración

La contraseña de SYS y el usuario de aplicación se definen por variables de entorno en el `docker-compose.yml`. **No publiques contraseñas reales en el repositorio**: usa un archivo `.env` que no se suba a Git.

La inicialización de parámetros está en `init_params.sql`, que se ejecuta al crear la base de datos (paralelismo y recuperación rápida, entre otros).

## Uso típico

Entorno local de desarrollo y pruebas para aplicaciones que usan Oracle: levanta la base de datos, conéctate por el puerto 1521 y destrúyela sin tocar tu instalación principal.

## Experiencia detrás

Senior Oracle DBA con más de 25 años: administración de Oracle 9i a 23c, migraciones (incluida 11g a 19c de 90 GB), Data Guard y RMAN con 99.9% de disponibilidad, y recuperación ante desastres para más de 35 bases de datos.

## Autor

Jovanni Segura Isla — Senior DevOps Engineer | Senior Oracle DBA.
