# AGENTS.md

Reglas operativas para trabajar en el monorepo `Gestion-de-Tareas`.

## Stack
- **Backend**: Go (`chi` + `pgx` + `sqlc`) en `backend/`.
- **Base de datos**: PostgreSQL 16. Usar siempre `INT GENERATED ALWAYS AS IDENTITY` para claves primarias autoincrementales (no usar `SERIAL`).
- **Cliente**: Flutter en `app/`.

## Comandos de verificación
- Levantar entorno local: `docker compose up -d`
- Tests del backend: `cd backend && go test -race ./...`
- Análisis del cliente: `cd app && flutter analyze`

## Límites y buenas prácticas
- No editar migraciones SQL ya aplicadas; crear siempre una nueva migración incremental.
- No commitear secretos ni archivos `.env`.
- Mantener cambios pequeños y enfocados: una responsabilidad por rama.

## Skills bajo demanda
Consultar antes de implementar cambios en cada área:
- Backend Go: `skills/go-backend/SKILL.md`
- Cliente Flutter: `skills/flutter-client/SKILL.md`
