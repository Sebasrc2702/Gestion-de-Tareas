CREATE TABLE tareas (
    id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    titulo VARCHAR(160) NOT NULL CHECK (char_length(btrim(titulo)) > 0),
    descripcion TEXT NOT NULL DEFAULT '',
    estado VARCHAR(20) NOT NULL DEFAULT 'pendiente'
        CHECK (estado IN ('pendiente', 'en_curso', 'hecha', 'archivada')),
    prioridad SMALLINT NOT NULL DEFAULT 2
        CHECK (prioridad BETWEEN 1 AND 5),
    vence_en TIMESTAMPTZ NULL,
    completada_en TIMESTAMPTZ NULL,
    creado_en TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    actualizado_en TIMESTAMPTZ NOT NULL DEFAULT NOW(),
    CONSTRAINT chk_completada_consistente CHECK (
        (estado = 'hecha' AND completada_en IS NOT NULL)
        OR (estado <> 'hecha' AND completada_en IS NULL)
    )
);

CREATE INDEX idx_tareas_estado_prioridad_vence_en
    ON tareas (estado, prioridad, vence_en NULLS LAST);

CREATE TABLE tarea_eventos (
    id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tarea_id INT NOT NULL REFERENCES tareas(id) ON DELETE CASCADE,
    estado_anterior VARCHAR(20) NULL,
    estado_nuevo VARCHAR(20) NOT NULL,
    motivo VARCHAR(240) NOT NULL DEFAULT '',
    creado_en TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_tarea_eventos_tarea_id_creado_en
    ON tarea_eventos (tarea_id, creado_en DESC);
