-- name: CrearTarea :one
INSERT INTO tareas (
    titulo,
    descripcion,
    prioridad,
    vence_en,
    proyecto_id,
    recurrencia
) VALUES (
    $1,
    $2,
    $3,
    $4,
    $5,
    $6
)
RETURNING
    id,
    titulo,
    descripcion,
    estado,
    prioridad,
    vence_en,
    completada_en,
    creado_en,
    actualizado_en,
    proyecto_id,
    recurrencia;

-- name: ObtenerTarea :one
SELECT
    id,
    titulo,
    descripcion,
    estado,
    prioridad,
    vence_en,
    completada_en,
    creado_en,
    actualizado_en,
    proyecto_id,
    recurrencia
FROM tareas
WHERE id = $1;

-- name: ListarTareasPorEstado :many
SELECT
    id,
    titulo,
    descripcion,
    estado,
    prioridad,
    vence_en,
    completada_en,
    creado_en,
    actualizado_en,
    proyecto_id,
    recurrencia
FROM tareas
WHERE estado = sqlc.arg(estado)
  AND (sqlc.narg(proyecto_id)::int IS NULL OR proyecto_id = sqlc.narg(proyecto_id)::int)
ORDER BY prioridad ASC, vence_en ASC NULLS LAST, id ASC;

-- name: ListarTareasActivasParaHoy :many
SELECT
    id,
    titulo,
    descripcion,
    estado,
    prioridad,
    vence_en,
    completada_en,
    creado_en,
    actualizado_en,
    proyecto_id,
    recurrencia
FROM tareas
WHERE estado IN ('pendiente', 'en_curso')
  AND (sqlc.narg(proyecto_id)::int IS NULL OR proyecto_id = sqlc.narg(proyecto_id)::int)
ORDER BY vence_en ASC NULLS LAST, prioridad ASC, id ASC;

-- name: ActualizarEstadoTarea :one
UPDATE tareas
SET
    estado = sqlc.arg(estado)::text,
    completada_en = CASE
        WHEN sqlc.arg(estado)::text = 'hecha' THEN COALESCE(completada_en, NOW())
        ELSE NULL
    END,
    actualizado_en = NOW()
WHERE id = $1
RETURNING
    id,
    titulo,
    descripcion,
    estado,
    prioridad,
    vence_en,
    completada_en,
    creado_en,
    actualizado_en,
    proyecto_id,
    recurrencia;

-- name: RegistrarEventoTarea :one
INSERT INTO tarea_eventos (
    tarea_id,
    estado_anterior,
    estado_nuevo,
    motivo
) VALUES (
    $1,
    $2,
    $3,
    $4
)
RETURNING
    id,
    tarea_id,
    estado_anterior,
    estado_nuevo,
    motivo,
    creado_en;

-- name: ActualizarTarea :one
UPDATE tareas
SET
    titulo = $2,
    descripcion = $3,
    prioridad = $4,
    vence_en = $5,
    proyecto_id = $6,
    recurrencia = $7,
    actualizado_en = NOW()
WHERE id = $1
RETURNING
    id,
    titulo,
    descripcion,
    estado,
    prioridad,
    vence_en,
    completada_en,
    creado_en,
    actualizado_en,
    proyecto_id,
    recurrencia;

-- name: ListarEventosTarea :many
SELECT
    id,
    tarea_id,
    estado_anterior,
    estado_nuevo,
    motivo,
    creado_en
FROM tarea_eventos
WHERE tarea_id = $1
ORDER BY creado_en DESC, id DESC;

-- name: RegistrarSesionFoco :one
INSERT INTO sesiones_foco (
    tarea_id,
    duracion_seg,
    completada
) VALUES (
    $1,
    $2,
    $3
)
RETURNING
    id,
    tarea_id,
    duracion_seg,
    completada,
    creado_en;

-- name: ListarSesionesFocoPorTarea :many
SELECT
    id,
    tarea_id,
    duracion_seg,
    completada,
    creado_en
FROM sesiones_foco
WHERE tarea_id = $1
ORDER BY creado_en DESC, id DESC;

-- name: EliminarTarea :execrows
DELETE FROM tareas
WHERE id = $1;
