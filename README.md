# Gestión de Tareas

Aplicación monorepo de productividad personal construida con **Go** (`chi/v5` + `pgx/v5` + `sqlc`), **PostgreSQL 16** y **Flutter** (Linux Desktop y responsive móvil/APK).

Diseñada con una interfaz oscura sobria estilo terminal/IDE (`#0D1117` / `#161B22` / `#3FB950`), enfocada en velocidad operativa, trazabilidad de cambios de estado y captura rápida por texto natural o voz.

---

## Características principales

- **Vistas múltiples**:
  - **Hoy y vencimientos**: agrupación automática en *Vencidas*, *Hoy*, *Próximos 7 días* y *Sin fecha* con acordeones compactos.
  - **Lista** y **Tablero Kanban** (3 columnas: *Pendientes*, *En curso*, *Hechas*) con búsqueda local y barra de métricas proporcionales.
- **Organización completa**:
  - **Proyectos** con color y filtrado en sidebar.
  - **Etiquetas** (`#etiqueta`) con asignación múltiple por tarea.
  - **Subtareas / Checklist** con barra de progreso (`x/y`), alta rápida, toggle y eliminación.
- **Escala oficial de prioridades (P1–P5)** con tooltips y guía integrada (`?`):
  - **P1 — Crítica**: bloqueante o urgente del día; atender primero.
  - **P2 — Alta**: importante con impacto directo o vencimiento cercano.
  - **P3 — Media**: prioridad por defecto; trabajo regular planificado.
  - **P4 — Baja**: deseable o diferible sin urgencia inmediata.
  - **P5 — Backlog / Algún día**: idea o pendiente sin fecha ni presión.
- **Recurrencia automática**: al completar (`hecha`) una tarea con recurrencia (`diaria`, `semanal` o `mensual`), se crea transaccionalmente la siguiente instancia pendiente desplazando `vence_en` y conservando proyecto y etiquetas.
- **Pomodoro y Modo Enfoque**:
  - Alterna entre bloques de **25m Foco** y **5m Pausa** con anillo circular, reloj tabular y Modo Enfoque que atenúa sidebar y canvas mientras corre.
  - Al llegar a `00:00` en foco se guarda automáticamente la sesión de 25 min; el botón **Registrar** guarda manualmente el tiempo transcurrido (`>= 1 min`) o un bloque completo de 25 min en `POST /api/v1/tareas/{id}/sesiones-foco` y actualiza el contador acumulado (`ses. · min`) y el historial reciente.
- **Historial de estados (`tarea_eventos`)**: cada transición valida las reglas de dominio y guarda auditoría en PostgreSQL dentro de la misma transacción.
- **Captura rápida (Texto / Voz)** con vista previa editable antes de crear la tarea.
- **Responsive**: layout de escritorio (`>= 700px` con sidebar fijo e inspector lateral) y móvil (`< 700px` con `Drawer` y detalle a pantalla completa), además de tutorial inicial de bienvenida con opción **Omitir**.

---

## Arquitectura del monorepo

```text
Gestion-de-Tareas/
├── backend/
│   ├── cmd/api/main.go               # Entrypoint HTTP (chi/v5, pgxpool, .env, shutdown ordenado)
│   ├── db/
│   │   ├── migrations/               # Migraciones SQL incrementales (001..004)
│   │   └── queries/                  # Consultas SQL para sqlc (tareas.sql, organizacion.sql)
│   ├── internal/
│   │   ├── platform/db/              # Código Go generado por sqlc (pgx/v5)
│   │   ├── tareas/                   # Dominio puro, intérprete texto/voz, servicio, handlers y tests
│   │   └── organizacion/             # Proyectos, etiquetas y subtareas (servicio, handlers y tests)
│   ├── scripts/transcribir.sh        # Script CLI de transcripción local (whisper / whisper-venv)
│   ├── .env.example                  # Plantilla de variables de entorno
│   └── sqlc.yaml
├── app/
│   ├── lib/
│   │   ├── main.dart
│   │   ├── theme/app_theme.dart      # Tokens dark UI tipo terminal/IDE y tipografía tabular
│   │   └── features/tareas/
│   │       ├── models/tarea.dart     # Modelos y escala oficial P1–P5
│   │       ├── data/tareas_api.dart  # Cliente HTTP REST (BASE_URL vía --dart-define)
│   │       └── presentation/tareas_page.dart
│   └── pubspec.yaml
├── docker-compose.yml                # PostgreSQL 16 local
└── AGENTS.md                         # Reglas operativas del monorepo
```

### API REST principal (`/api/v1`)

| Recurso | Endpoints |
| :--- | :--- |
| Salud | `GET /healthz` |
| Tareas | `GET/POST /api/v1/tareas`, `GET/PATCH/DELETE /api/v1/tareas/{id}`, `PATCH /api/v1/tareas/{id}/estado`, `GET /api/v1/tareas/hoy`, `GET /api/v1/tareas/{id}/eventos` |
| Captura | `POST /api/v1/tareas/interpretar`, `POST /api/v1/tareas/voz` (`multipart/form-data`, campo `audio`) |
| Pomodoro | `GET/POST /api/v1/tareas/{id}/sesiones-foco` |
| Proyectos | `GET/POST /api/v1/proyectos`, `DELETE /api/v1/proyectos/{id}` |
| Etiquetas | `GET/POST /api/v1/etiquetas`, `GET/PUT /api/v1/tareas/{id}/etiquetas` |
| Subtareas | `GET/POST /api/v1/tareas/{id}/subtareas`, `PATCH/DELETE /api/v1/subtareas/{id}` |

---

## Pipeline de captura inteligente (Texto y Voz)

1. **Texto natural (`POST /api/v1/tareas/interpretar`)**:
   - Recibe `{"texto": "..."}` y devuelve un borrador estructurado sin persistirlo todavía.
   - Extrae prioridad (`P1`–`P5`, `urgente`, `crítica`, `alta`, `baja`, `backlog`), fecha (`hoy`, `mañana`, `pasado mañana`, `YYYY-MM-DD`, `DD/MM/YYYY`), proyecto existente por nombre y etiquetas por `#etiqueta`.
2. **Voz (`POST /api/v1/tareas/voz`)**:
   - Desde Flutter Linux Desktop se graba un clip corto `.wav` usando `arecord` o `ffmpeg` (con fallback para seleccionar un archivo `.wav`/`.m4a`/`.ogg`).
   - El backend valida tamaño (`<= 15 MB`) y formato, guarda temporalmente el audio y ejecuta `WHISPER_CMD` (por ejemplo `backend/scripts/transcribir.sh`, que invoca `WHISPER_BIN` o `whisper` en `PATH` sobre un `whisper-venv`).
   - La transcripción pasa exactamente por el mismo intérprete de texto y se muestra en la **vista previa editable** antes de confirmar con `POST /api/v1/tareas`.
3. **Fallback limpio `503`**:
   - Si `WHISPER_CMD` no está definida o no existe un motor Whisper instalado, el endpoint responde `503 Service Unavailable` con un mensaje claro (nunca `500`), y Flutter muestra un aviso no bloqueante manteniendo operativas las capturas **Texto / Interpretar** y **Manual**.

---

## Variables de entorno

### Backend (`backend/.env`, basado en `backend/.env.example`)

| Variable | Obligatoria | Valor por defecto local | Descripción |
| :--- | :---: | :--- | :--- |
| `DATABASE_URL` | No (en local) / Sí (prod) | `postgres://tareas_user:change_me_local@localhost:5434/gestion_tareas?sslmode=disable` | Cadena de conexión PostgreSQL 16 |
| `PORT` | No | `8080` | Puerto HTTP de la API |
| `WHISPER_CMD` | No | *(vacía)* | Comando/script para transcripción de voz (soporta `{file}` o argumento final) |
| `WHISPER_BIN` | No | `command -v whisper` | Ruta opcional al binario `whisper` dentro de un virtualenv (usada por `scripts/transcribir.sh`) |

> El servidor carga `.env` al iniciar **sin sobrescribir** variables ya exportadas en el entorno. `backend/.env` está ignorado en `.gitignore`.

### Cliente Flutter (`app/`)

| Variable (`--dart-define`) | Valor por defecto | Descripción |
| :--- | :--- | :--- |
| `BASE_URL` | `http://localhost:8080` | URL base del backend REST |

---

## Arranque local y migraciones

### 1. Levantar PostgreSQL 16
```bash
docker compose up -d
```
*(Si usás puerto `5434` en local, asegurate de que coincida con `DATABASE_URL` en `backend/.env`.)*

### 2. Aplicar migraciones SQL (en orden, idempotentes a partir de 003)
```bash
for f in backend/db/migrations/001_init.sql \
         backend/db/migrations/002_organizacion.sql \
         backend/db/migrations/003_hoy_recurrencia_foco.sql \
         backend/db/migrations/004_subtareas.sql; do
  PGPASSWORD=change_me_local psql -h localhost -p 5434 -U tareas_user -d gestion_tareas -f "$f"
done
```

### 3. Levantar backend Go
```bash
cd backend
cp -n .env.example .env
go run ./cmd/api
```

### 4. Levantar cliente Flutter (Linux Desktop)
```bash
cd app
flutter pub get
flutter run -d linux --dart-define=BASE_URL=http://localhost:8080
```

### 5. Verificación y pruebas
```bash
# Backend
cd backend && go test -race ./... && go vet ./...

# Cliente Flutter
cd app && flutter analyze
```

---

## Estado actual y notas para despliegue en producción

- **Listo en local**: API REST completa en Go, migraciones `001`–`004`, `sqlc`, tests unitarios con `-race`, y cliente Flutter Linux Desktop / responsive.
- **Pendiente para despliegue a producción**:
  1. **Docker / Render (Backend)**: agregar `backend/Dockerfile` (multi-stage) y `backend/.dockerignore`, habilitar CORS si se habilita cliente Web, y configurar `DATABASE_URL` y `PORT` en Render.
  2. **Supabase (PostgreSQL)**: ejecutar las migraciones `001`–`004` sobre la instancia de Supabase y conectar con `sslmode=require`.
  3. **Android APK (Flutter)**: inicializar plataforma Android (`flutter create . --platforms=android`), agregar permiso `INTERNET` en `AndroidManifest.xml`, configurar firma release y compilar con:
     ```bash
     cd app
     flutter build apk --release --dart-define=BASE_URL=https://<tu-backend>.onrender.com
     ```
