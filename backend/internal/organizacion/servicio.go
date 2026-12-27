package organizacion

import (
	"context"
	"errors"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/Sebasrc2702/Gestion-de-Tareas/backend/internal/platform/db"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	defaultColorProyecto = "#6366F1"
	defaultColorEtiqueta = "#22D3EE"
)

var (
	ErrNombreInvalido         = errors.New("el nombre es obligatorio y excede el máximo permitido")
	ErrTituloSubtareaInvalido = errors.New("el título de la subtarea es obligatorio y debe tener como máximo 160 caracteres")
	ErrYaExiste               = errors.New("ya existe un registro con ese nombre")
	ErrNoEncontrada           = errors.New("recurso no encontrado")
	ErrReferenciaInvalida     = errors.New("la referencia indicada no existe")
)

type Proyecto struct {
	ID       int32     `json:"id"`
	Nombre   string    `json:"nombre"`
	Color    string    `json:"color"`
	CreadoEn time.Time `json:"creado_en"`
}

type Etiqueta struct {
	ID     int32  `json:"id"`
	Nombre string `json:"nombre"`
	Color  string `json:"color"`
}

type Subtarea struct {
	ID         int32     `json:"id"`
	TareaID    int32     `json:"tarea_id"`
	Titulo     string    `json:"titulo"`
	Completada bool      `json:"completada"`
	Orden      int32     `json:"orden"`
	CreadoEn   time.Time `json:"creado_en"`
}

type Servicio struct {
	pool    *pgxpool.Pool
	queries *db.Queries
}

func NuevoServicio(pool *pgxpool.Pool, queries *db.Queries) *Servicio {
	if queries == nil && pool != nil {
		queries = db.New(pool)
	}
	return &Servicio{
		pool:    pool,
		queries: queries,
	}
}

// --- Proyectos ---

func (s *Servicio) ListarProyectos(ctx context.Context) ([]Proyecto, error) {
	rows, err := s.queries.ListarProyectos(ctx)
	if err != nil {
		return nil, err
	}
	res := make([]Proyecto, 0, len(rows))
	for _, r := range rows {
		res = append(res, Proyecto{
			ID:       r.ID,
			Nombre:   r.Nombre,
			Color:    r.Color,
			CreadoEn: r.CreadoEn.Time,
		})
	}
	return res, nil
}

func (s *Servicio) CrearProyecto(ctx context.Context, nombre, color string) (Proyecto, error) {
	limpio := strings.TrimSpace(nombre)
	if l := utf8.RuneCountInString(limpio); l == 0 || l > 80 {
		return Proyecto{}, ErrNombreInvalido
	}
	c := strings.TrimSpace(color)
	if c == "" {
		c = defaultColorProyecto
	}
	if utf8.RuneCountInString(c) > 20 {
		return Proyecto{}, ErrNombreInvalido
	}

	row, err := s.queries.CrearProyecto(ctx, db.CrearProyectoParams{
		Nombre: limpio,
		Color:  c,
	})
	if err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" {
			return Proyecto{}, ErrYaExiste
		}
		return Proyecto{}, err
	}

	return Proyecto{
		ID:       row.ID,
		Nombre:   row.Nombre,
		Color:    row.Color,
		CreadoEn: row.CreadoEn.Time,
	}, nil
}

func (s *Servicio) EliminarProyecto(ctx context.Context, id int32) error {
	affected, err := s.queries.EliminarProyecto(ctx, id)
	if err != nil {
		return err
	}
	if affected == 0 {
		return ErrNoEncontrada
	}
	return nil
}

// --- Etiquetas ---

func (s *Servicio) ListarEtiquetas(ctx context.Context) ([]Etiqueta, error) {
	rows, err := s.queries.ListarEtiquetas(ctx)
	if err != nil {
		return nil, err
	}
	res := make([]Etiqueta, 0, len(rows))
	for _, r := range rows {
		res = append(res, Etiqueta{
			ID:     r.ID,
			Nombre: r.Nombre,
			Color:  r.Color,
		})
	}
	return res, nil
}

func (s *Servicio) CrearEtiqueta(ctx context.Context, nombre, color string) (Etiqueta, error) {
	limpio := strings.TrimSpace(nombre)
	if l := utf8.RuneCountInString(limpio); l == 0 || l > 40 {
		return Etiqueta{}, ErrNombreInvalido
	}
	c := strings.TrimSpace(color)
	if c == "" {
		c = defaultColorEtiqueta
	}
	if utf8.RuneCountInString(c) > 20 {
		return Etiqueta{}, ErrNombreInvalido
	}

	row, err := s.queries.CrearEtiqueta(ctx, db.CrearEtiquetaParams{
		Nombre: limpio,
		Color:  c,
	})
	if err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" {
			return Etiqueta{}, ErrYaExiste
		}
		return Etiqueta{}, err
	}

	return Etiqueta{
		ID:     row.ID,
		Nombre: row.Nombre,
		Color:  row.Color,
	}, nil
}

func (s *Servicio) ListarEtiquetasDeTarea(ctx context.Context, tareaID int32) ([]Etiqueta, error) {
	if _, err := s.queries.ObtenerTarea(ctx, tareaID); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrNoEncontrada
		}
		return nil, err
	}

	rows, err := s.queries.ListarEtiquetasPorTarea(ctx, tareaID)
	if err != nil {
		return nil, err
	}
	res := make([]Etiqueta, 0, len(rows))
	for _, r := range rows {
		res = append(res, Etiqueta{
			ID:     r.ID,
			Nombre: r.Nombre,
			Color:  r.Color,
		})
	}
	return res, nil
}

func (s *Servicio) ReemplazarEtiquetasDeTarea(ctx context.Context, tareaID int32, etiquetaIDs []int32) ([]Etiqueta, error) {
	tx, err := s.pool.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return nil, err
	}
	defer func() {
		_ = tx.Rollback(ctx)
	}()

	qtx := s.queries.WithTx(tx)

	if _, err := qtx.ObtenerTarea(ctx, tareaID); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrNoEncontrada
		}
		return nil, err
	}

	if err := qtx.EliminarEtiquetasDeTarea(ctx, tareaID); err != nil {
		return nil, err
	}

	for _, etiquetaID := range etiquetaIDs {
		if err := qtx.AsignarEtiquetaATarea(ctx, db.AsignarEtiquetaATareaParams{
			TareaID:    tareaID,
			EtiquetaID: etiquetaID,
		}); err != nil {
			var pgErr *pgconn.PgError
			if errors.As(err, &pgErr) && pgErr.Code == "23503" {
				return nil, ErrReferenciaInvalida
			}
			return nil, err
		}
	}

	rows, err := qtx.ListarEtiquetasPorTarea(ctx, tareaID)
	if err != nil {
		return nil, err
	}

	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}

	res := make([]Etiqueta, 0, len(rows))
	for _, r := range rows {
		res = append(res, Etiqueta{
			ID:     r.ID,
			Nombre: r.Nombre,
			Color:  r.Color,
		})
	}
	return res, nil
}

// --- Subtareas ---

func (s *Servicio) ListarSubtareas(ctx context.Context, tareaID int32) ([]Subtarea, error) {
	if _, err := s.queries.ObtenerTarea(ctx, tareaID); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrNoEncontrada
		}
		return nil, err
	}

	rows, err := s.queries.ListarSubtareasPorTarea(ctx, tareaID)
	if err != nil {
		return nil, err
	}
	res := make([]Subtarea, 0, len(rows))
	for _, r := range rows {
		res = append(res, mapearSubtarea(r))
	}
	return res, nil
}

func (s *Servicio) CrearSubtarea(ctx context.Context, tareaID int32, titulo string, orden int32) (Subtarea, error) {
	limpio := strings.TrimSpace(titulo)
	if l := utf8.RuneCountInString(limpio); l == 0 || l > 160 {
		return Subtarea{}, ErrTituloSubtareaInvalido
	}

	if _, err := s.queries.ObtenerTarea(ctx, tareaID); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return Subtarea{}, ErrNoEncontrada
		}
		return Subtarea{}, err
	}

	row, err := s.queries.CrearSubtarea(ctx, db.CrearSubtareaParams{
		TareaID: tareaID,
		Titulo:  limpio,
		Orden:   orden,
	})
	if err != nil {
		return Subtarea{}, err
	}
	return mapearSubtarea(row), nil
}

func (s *Servicio) ActualizarSubtarea(ctx context.Context, id int32, titulo *string, completada *bool, orden *int32) (Subtarea, error) {
	actual, err := s.queries.ObtenerSubtarea(ctx, id)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return Subtarea{}, ErrNoEncontrada
		}
		return Subtarea{}, err
	}

	nuevoTitulo := actual.Titulo
	if titulo != nil {
		limpio := strings.TrimSpace(*titulo)
		if l := utf8.RuneCountInString(limpio); l == 0 || l > 160 {
			return Subtarea{}, ErrTituloSubtareaInvalido
		}
		nuevoTitulo = limpio
	}

	nuevaCompletada := actual.Completada
	if completada != nil {
		nuevaCompletada = *completada
	}

	nuevoOrden := actual.Orden
	if orden != nil {
		nuevoOrden = *orden
	}

	row, err := s.queries.ActualizarSubtarea(ctx, db.ActualizarSubtareaParams{
		ID:         id,
		Titulo:     nuevoTitulo,
		Completada: nuevaCompletada,
		Orden:      nuevoOrden,
	})
	if err != nil {
		return Subtarea{}, err
	}
	return mapearSubtarea(row), nil
}

func (s *Servicio) EliminarSubtarea(ctx context.Context, id int32) error {
	affected, err := s.queries.EliminarSubtarea(ctx, id)
	if err != nil {
		return err
	}
	if affected == 0 {
		return ErrNoEncontrada
	}
	return nil
}

func mapearSubtarea(r db.Subtarea) Subtarea {
	return Subtarea{
		ID:         r.ID,
		TareaID:    r.TareaID,
		Titulo:     r.Titulo,
		Completada: r.Completada,
		Orden:      r.Orden,
		CreadoEn:   r.CreadoEn.Time,
	}
}
