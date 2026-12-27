-- name: CrearTarea :one
INSERT INTO tareas (
    titulo,
    descripcion,
    prioridad,
    vence_en
) VALUES (
    $1,
    $2,
    $3,
    $4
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
    actualizado_en;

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
    actualizado_en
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
    actualizado_en
FROM tareas
WHERE estado = $1
ORDER BY prioridad ASC, vence_en ASC NULLS LAST, id ASC;

-- name: ActualizarEstadoTarea :one
UPDATE tareas
SET
    estado = $2,
    completada_en = CASE
        WHEN $2 = 'hecha' THEN COALESCE(completada_en, NOW())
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
    actualizado_en;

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
