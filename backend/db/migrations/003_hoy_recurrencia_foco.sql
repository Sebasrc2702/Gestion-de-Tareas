ALTER TABLE tareas
    ADD COLUMN IF NOT EXISTS recurrencia VARCHAR(20) NULL;

DO $$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM pg_constraint
        WHERE conname = 'chk_tareas_recurrencia'
    ) THEN
        ALTER TABLE tareas
            ADD CONSTRAINT chk_tareas_recurrencia
            CHECK (recurrencia IS NULL OR recurrencia IN ('diaria', 'semanal', 'mensual'));
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS sesiones_foco (
    id INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    tarea_id INT NOT NULL REFERENCES tareas(id) ON DELETE CASCADE,
    duracion_seg INT NOT NULL CHECK (duracion_seg > 0),
    completada BOOLEAN NOT NULL DEFAULT TRUE,
    creado_en TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_sesiones_foco_tarea_id
    ON sesiones_foco (tarea_id, creado_en DESC);
