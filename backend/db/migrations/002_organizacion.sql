CREATE TABLE proyectos (
    id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre VARCHAR(80) NOT NULL UNIQUE CHECK (char_length(btrim(nombre)) > 0),
    color VARCHAR(20) NOT NULL DEFAULT '#6366F1',
    creado_en TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE tareas
    ADD COLUMN proyecto_id INT NULL REFERENCES proyectos(id) ON DELETE SET NULL;

ALTER TABLE tareas
    ALTER COLUMN prioridad SET DEFAULT 3;

CREATE INDEX idx_tareas_proyecto_id ON tareas (proyecto_id);

CREATE TABLE etiquetas (
    id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    nombre VARCHAR(40) NOT NULL UNIQUE CHECK (char_length(btrim(nombre)) > 0),
    color VARCHAR(20) NOT NULL DEFAULT '#22D3EE'
);

CREATE TABLE tarea_etiquetas (
    tarea_id INT NOT NULL REFERENCES tareas(id) ON DELETE CASCADE,
    etiqueta_id INT NOT NULL REFERENCES etiquetas(id) ON DELETE CASCADE,
    PRIMARY KEY (tarea_id, etiqueta_id)
);

CREATE TABLE subtareas (
    id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tarea_id INT NOT NULL REFERENCES tareas(id) ON DELETE CASCADE,
    titulo VARCHAR(160) NOT NULL CHECK (char_length(btrim(titulo)) > 0),
    completada BOOLEAN NOT NULL DEFAULT FALSE,
    orden INT NOT NULL DEFAULT 0,
    creado_en TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_subtareas_tarea_id_orden ON subtareas (tarea_id, orden ASC, id ASC);
