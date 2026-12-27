CREATE TABLE IF NOT EXISTS subtareas (
    id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tarea_id INT NOT NULL REFERENCES tareas(id) ON DELETE CASCADE,
    titulo VARCHAR(160) NOT NULL CHECK (char_length(btrim(titulo)) > 0),
    completada BOOLEAN NOT NULL DEFAULT FALSE,
    orden INT NOT NULL DEFAULT 0,
    creado_en TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_subtareas_tarea_id_orden
    ON subtareas (tarea_id, orden ASC, id ASC);
