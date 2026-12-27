-- name: ListarProyectos :many
SELECT
    id,
    nombre,
    color,
    creado_en
FROM proyectos
ORDER BY nombre ASC, id ASC;

-- name: CrearProyecto :one
INSERT INTO proyectos (
    nombre,
    color
) VALUES (
    $1,
    $2
)
RETURNING
    id,
    nombre,
    color,
    creado_en;

-- name: EliminarProyecto :execrows
DELETE FROM proyectos
WHERE id = $1;

-- name: ListarEtiquetas :many
SELECT
    id,
    nombre,
    color
FROM etiquetas
ORDER BY nombre ASC, id ASC;

-- name: CrearEtiqueta :one
INSERT INTO etiquetas (
    nombre,
    color
) VALUES (
    $1,
    $2
)
RETURNING
    id,
    nombre,
    color;

-- name: ListarEtiquetasPorTarea :many
SELECT
    e.id,
    e.nombre,
    e.color
FROM etiquetas e
INNER JOIN tarea_etiquetas te ON te.etiqueta_id = e.id
WHERE te.tarea_id = $1
ORDER BY e.nombre ASC, e.id ASC;

-- name: EliminarEtiquetasDeTarea :exec
DELETE FROM tarea_etiquetas
WHERE tarea_id = $1;

-- name: AsignarEtiquetaATarea :exec
INSERT INTO tarea_etiquetas (
    tarea_id,
    etiqueta_id
) VALUES (
    $1,
    $2
)
ON CONFLICT DO NOTHING;

-- name: ListarSubtareasPorTarea :many
SELECT
    id,
    tarea_id,
    titulo,
    completada,
    orden,
    creado_en
FROM subtareas
WHERE tarea_id = $1
ORDER BY orden ASC, id ASC;

-- name: CrearSubtarea :one
INSERT INTO subtareas (
    tarea_id,
    titulo,
    orden
) VALUES (
    $1,
    $2,
    $3
)
RETURNING
    id,
    tarea_id,
    titulo,
    completada,
    orden,
    creado_en;

-- name: ObtenerSubtarea :one
SELECT
    id,
    tarea_id,
    titulo,
    completada,
    orden,
    creado_en
FROM subtareas
WHERE id = $1;

-- name: ActualizarSubtarea :one
UPDATE subtareas
SET
    titulo = $2,
    completada = $3,
    orden = $4
WHERE id = $1
RETURNING
    id,
    tarea_id,
    titulo,
    completada,
    orden,
    creado_en;

-- name: EliminarSubtarea :execrows
DELETE FROM subtareas
WHERE id = $1;
