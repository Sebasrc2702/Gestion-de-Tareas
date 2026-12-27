package tareas

import (
	"context"
	"errors"
	"strings"
	"time"

	"github.com/Sebasrc2702/Gestion-de-Tareas/backend/internal/platform/db"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgtype"
	"github.com/jackc/pgx/v5/pgxpool"
)

var (
	ErrNoEncontrada     = errors.New("tarea no encontrada")
	ErrProyectoInvalido = errors.New("proyecto no encontrado")
)

type EventoTarea struct {
	ID             int32
	TareaID        int32
	EstadoAnterior *Estado
	EstadoNuevo    Estado
	Motivo         string
	CreadoEn       time.Time
}

type Servicio struct {
	pool         *pgxpool.Pool
	queries      *db.Queries
	transcriptor Transcriptor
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

func (s *Servicio) ConTranscriptor(t Transcriptor) *Servicio {
	s.transcriptor = t
	return s
}

func (s *Servicio) InterpretarTexto(ctx context.Context, texto string) (BorradorTarea, error) {
	proyectosDB, err := s.queries.ListarProyectos(ctx)
	if err != nil {
		return BorradorTarea{}, err
	}
	etiquetasDB, err := s.queries.ListarEtiquetas(ctx)
	if err != nil {
		return BorradorTarea{}, err
	}

	proyectos := make([]ProyectoRef, 0, len(proyectosDB))
	for _, p := range proyectosDB {
		proyectos = append(proyectos, ProyectoRef{ID: p.ID, Nombre: p.Nombre})
	}
	etiquetas := make([]EtiquetaRef, 0, len(etiquetasDB))
	for _, e := range etiquetasDB {
		etiquetas = append(etiquetas, EtiquetaRef{ID: e.ID, Nombre: e.Nombre})
	}

	return InterpretarTexto(texto, time.Now(), proyectos, etiquetas)
}

func (s *Servicio) InterpretarVoz(ctx context.Context, rutaAudio string) (BorradorTarea, error) {
	if s.transcriptor == nil {
		return BorradorTarea{}, ErrTranscriptorNoConfigurado
	}
	texto, err := s.transcriptor.Transcribir(ctx, rutaAudio)
	if err != nil {
		return BorradorTarea{}, err
	}
	return s.InterpretarTexto(ctx, texto)
}

type CrearInput struct {
	Titulo      string
	Descripcion string
	Prioridad   int
	VenceEn     *time.Time
	ProyectoID  *int32
	Recurrencia *Recurrencia
}

type ActualizarInput struct {
	ID          int32
	Titulo      string
	Descripcion string
	Prioridad   int
	VenceEn     *time.Time
	ProyectoID  *int32
	Recurrencia *Recurrencia
	Estado      *Estado
}

type CambiarEstadoInput struct {
	ID     int32
	Estado Estado
	Motivo string
}

func (s *Servicio) Crear(ctx context.Context, in CrearInput) (Tarea, error) {
	titulo := strings.TrimSpace(in.Titulo)
	if err := ValidarNuevaTarea(titulo, in.Prioridad); err != nil {
		return Tarea{}, err
	}
	if in.Recurrencia != nil && !in.Recurrencia.EsValida() {
		return Tarea{}, ErrRecurrenciaInvalida
	}

	creada, err := s.queries.CrearTarea(ctx, db.CrearTareaParams{
		Titulo:      titulo,
		Descripcion: in.Descripcion,
		Prioridad:   int16(in.Prioridad),
		VenceEn:     aTimestamptz(in.VenceEn),
		ProyectoID:  aInt4(in.ProyectoID),
		Recurrencia: aTextRecurrencia(in.Recurrencia),
	})
	if err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23503" {
			return Tarea{}, ErrProyectoInvalido
		}
		return Tarea{}, err
	}

	return mapearTarea(creada), nil
}

func (s *Servicio) Obtener(ctx context.Context, id int32) (Tarea, error) {
	row, err := s.queries.ObtenerTarea(ctx, id)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return Tarea{}, ErrNoEncontrada
		}
		return Tarea{}, err
	}

	return mapearTarea(row), nil
}

func (s *Servicio) ListarPorEstado(ctx context.Context, estado Estado, proyectoID *int32) ([]Tarea, error) {
	if !estado.EsValido() {
		return nil, ErrEstadoInvalido
	}

	rows, err := s.queries.ListarTareasPorEstado(ctx, db.ListarTareasPorEstadoParams{
		Estado:     string(estado),
		ProyectoID: aInt4(proyectoID),
	})
	if err != nil {
		return nil, err
	}

	resultado := make([]Tarea, 0, len(rows))
	for _, r := range rows {
		resultado = append(resultado, mapearTarea(r))
	}
	return resultado, nil
}

func (s *Servicio) ObtenerVistaHoy(ctx context.Context, proyectoID *int32) (VistaHoy, error) {
	rows, err := s.queries.ListarTareasActivasParaHoy(ctx, aInt4(proyectoID))
	if err != nil {
		return VistaHoy{}, err
	}

	lista := make([]Tarea, 0, len(rows))
	for _, r := range rows {
		lista = append(lista, mapearTarea(r))
	}
	return ClasificarVistaHoy(lista, time.Now()), nil
}

func (s *Servicio) Actualizar(ctx context.Context, in ActualizarInput) (Tarea, error) {
	titulo := strings.TrimSpace(in.Titulo)
	if err := ValidarNuevaTarea(titulo, in.Prioridad); err != nil {
		return Tarea{}, err
	}
	if in.Recurrencia != nil && !in.Recurrencia.EsValida() {
		return Tarea{}, ErrRecurrenciaInvalida
	}
	if in.Estado != nil && !in.Estado.EsValido() {
		return Tarea{}, ErrEstadoInvalido
	}

	if in.Estado == nil {
		actualizada, err := s.queries.ActualizarTarea(ctx, db.ActualizarTareaParams{
			ID:          in.ID,
			Titulo:      titulo,
			Descripcion: in.Descripcion,
			Prioridad:   int16(in.Prioridad),
			VenceEn:     aTimestamptz(in.VenceEn),
			ProyectoID:  aInt4(in.ProyectoID),
			Recurrencia: aTextRecurrencia(in.Recurrencia),
		})
		if err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				return Tarea{}, ErrNoEncontrada
			}
			var pgErr *pgconn.PgError
			if errors.As(err, &pgErr) && pgErr.Code == "23503" {
				return Tarea{}, ErrProyectoInvalido
			}
			return Tarea{}, err
		}
		return mapearTarea(actualizada), nil
	}

	tx, err := s.pool.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return Tarea{}, err
	}
	defer func() {
		_ = tx.Rollback(ctx)
	}()

	qtx := s.queries.WithTx(tx)
	actualizadaDB, err := qtx.ActualizarTarea(ctx, db.ActualizarTareaParams{
		ID:          in.ID,
		Titulo:      titulo,
		Descripcion: in.Descripcion,
		Prioridad:   int16(in.Prioridad),
		VenceEn:     aTimestamptz(in.VenceEn),
		ProyectoID:  aInt4(in.ProyectoID),
		Recurrencia: aTextRecurrencia(in.Recurrencia),
	})
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return Tarea{}, ErrNoEncontrada
		}
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23503" {
			return Tarea{}, ErrProyectoInvalido
		}
		return Tarea{}, err
	}

	actual := mapearTarea(actualizadaDB)
	if *in.Estado != actual.Estado {
		estadoAnterior := actual.Estado
		ahora := time.Now().UTC()
		if err := AplicarCambioEstado(&actual, *in.Estado, ahora); err != nil {
			return Tarea{}, err
		}
		actualizadaDB, err = qtx.ActualizarEstadoTarea(ctx, db.ActualizarEstadoTareaParams{
			ID:     in.ID,
			Estado: string(actual.Estado),
		})
		if err != nil {
			return Tarea{}, err
		}
		if _, err := qtx.RegistrarEventoTarea(ctx, db.RegistrarEventoTareaParams{
			TareaID: in.ID,
			EstadoAnterior: pgtype.Text{
				String: string(estadoAnterior),
				Valid:  true,
			},
			EstadoNuevo: string(actual.Estado),
			Motivo:      "",
		}); err != nil {
			return Tarea{}, err
		}
		if actual.Estado == EstadoHecha && actual.Recurrencia != nil {
			if err := crearSiguienteRecurrenteTx(ctx, qtx, actual, ahora); err != nil {
				return Tarea{}, err
			}
		}
	}

	if err := tx.Commit(ctx); err != nil {
		return Tarea{}, err
	}

	return mapearTarea(actualizadaDB), nil
}

func (s *Servicio) Eliminar(ctx context.Context, id int32) error {
	affected, err := s.queries.EliminarTarea(ctx, id)
	if err != nil {
		return err
	}
	if affected == 0 {
		return ErrNoEncontrada
	}
	return nil
}

func crearSiguienteRecurrenteTx(ctx context.Context, qtx *db.Queries, actual Tarea, ahora time.Time) error {
	siguienteVence := CalcularSiguienteVencimiento(actual.VenceEn, *actual.Recurrencia, ahora)
	siguienteDB, err := qtx.CrearTarea(ctx, db.CrearTareaParams{
		Titulo:      actual.Titulo,
		Descripcion: actual.Descripcion,
		Prioridad:   int16(actual.Prioridad),
		VenceEn:     aTimestamptz(siguienteVence),
		ProyectoID:  aInt4(actual.ProyectoID),
		Recurrencia: aTextRecurrencia(actual.Recurrencia),
	})
	if err != nil {
		return err
	}

	etiquetas, err := qtx.ListarEtiquetasPorTarea(ctx, actual.ID)
	if err != nil {
		return err
	}
	for _, et := range etiquetas {
		if err := qtx.AsignarEtiquetaATarea(ctx, db.AsignarEtiquetaATareaParams{
			TareaID:    siguienteDB.ID,
			EtiquetaID: et.ID,
		}); err != nil {
			return err
		}
	}
	return nil
}

func (s *Servicio) ListarEventos(ctx context.Context, tareaID int32) ([]EventoTarea, error) {
	if _, err := s.queries.ObtenerTarea(ctx, tareaID); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrNoEncontrada
		}
		return nil, err
	}

	rows, err := s.queries.ListarEventosTarea(ctx, tareaID)
	if err != nil {
		return nil, err
	}

	eventos := make([]EventoTarea, 0, len(rows))
	for _, r := range rows {
		eventos = append(eventos, mapearEvento(r))
	}
	return eventos, nil
}

func (s *Servicio) RegistrarSesionFoco(ctx context.Context, tareaID int32, duracionSeg int32, completada bool) (SesionFoco, error) {
	if duracionSeg <= 0 {
		return SesionFoco{}, ErrDuracionFocoInvalida
	}
	if _, err := s.queries.ObtenerTarea(ctx, tareaID); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return SesionFoco{}, ErrNoEncontrada
		}
		return SesionFoco{}, err
	}

	row, err := s.queries.RegistrarSesionFoco(ctx, db.RegistrarSesionFocoParams{
		TareaID:     tareaID,
		DuracionSeg: duracionSeg,
		Completada:  completada,
	})
	if err != nil {
		return SesionFoco{}, err
	}
	return mapearSesionFoco(row), nil
}

func (s *Servicio) ListarSesionesFoco(ctx context.Context, tareaID int32) ([]SesionFoco, error) {
	if _, err := s.queries.ObtenerTarea(ctx, tareaID); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return nil, ErrNoEncontrada
		}
		return nil, err
	}

	rows, err := s.queries.ListarSesionesFocoPorTarea(ctx, tareaID)
	if err != nil {
		return nil, err
	}
	res := make([]SesionFoco, 0, len(rows))
	for _, r := range rows {
		res = append(res, mapearSesionFoco(r))
	}
	return res, nil
}

func (s *Servicio) CambiarEstado(ctx context.Context, in CambiarEstadoInput) (Tarea, error) {
	if !in.Estado.EsValido() {
		return Tarea{}, ErrEstadoInvalido
	}

	tx, err := s.pool.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return Tarea{}, err
	}
	defer func() {
		_ = tx.Rollback(ctx)
	}()

	qtx := s.queries.WithTx(tx)

	actualDB, err := qtx.ObtenerTarea(ctx, in.ID)
	if err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return Tarea{}, ErrNoEncontrada
		}
		return Tarea{}, err
	}

	actual := mapearTarea(actualDB)
	estadoAnterior := actual.Estado
	ahora := time.Now().UTC()

	if err := AplicarCambioEstado(&actual, in.Estado, ahora); err != nil {
		return Tarea{}, err
	}

	actualizadaDB, err := qtx.ActualizarEstadoTarea(ctx, db.ActualizarEstadoTareaParams{
		ID:     in.ID,
		Estado: string(actual.Estado),
	})
	if err != nil {
		return Tarea{}, err
	}

	_, err = qtx.RegistrarEventoTarea(ctx, db.RegistrarEventoTareaParams{
		TareaID: in.ID,
		EstadoAnterior: pgtype.Text{
			String: string(estadoAnterior),
			Valid:  true,
		},
		EstadoNuevo: string(actual.Estado),
		Motivo:      strings.TrimSpace(in.Motivo),
	})
	if err != nil {
		return Tarea{}, err
	}

	// Si se completa una tarea recurrente, generar automáticamente la siguiente instancia pendiente.
	if actual.Estado == EstadoHecha && actual.Recurrencia != nil {
		if err := crearSiguienteRecurrenteTx(ctx, qtx, actual, ahora); err != nil {
			return Tarea{}, err
		}
	}

	if err := tx.Commit(ctx); err != nil {
		return Tarea{}, err
	}

	return mapearTarea(actualizadaDB), nil
}

func aInt4(v *int32) pgtype.Int4 {
	if v == nil {
		return pgtype.Int4{}
	}
	return pgtype.Int4{Int32: *v, Valid: true}
}

func aTimestamptz(v *time.Time) pgtype.Timestamptz {
	if v == nil {
		return pgtype.Timestamptz{}
	}
	return pgtype.Timestamptz{Time: *v, Valid: true}
}

func aTextRecurrencia(v *Recurrencia) pgtype.Text {
	if v == nil || *v == "" {
		return pgtype.Text{}
	}
	return pgtype.Text{String: string(*v), Valid: true}
}

func mapearTarea(t db.Tarea) Tarea {
	res := Tarea{
		ID:            t.ID,
		Titulo:        t.Titulo,
		Descripcion:   t.Descripcion,
		Estado:        Estado(t.Estado),
		Prioridad:     int(t.Prioridad),
		CreadoEn:      t.CreadoEn.Time,
		ActualizadoEn: t.ActualizadoEn.Time,
	}
	if t.VenceEn.Valid {
		v := t.VenceEn.Time
		res.VenceEn = &v
	}
	if t.CompletadaEn.Valid {
		c := t.CompletadaEn.Time
		res.CompletadaEn = &c
	}
	if t.ProyectoID.Valid {
		p := t.ProyectoID.Int32
		res.ProyectoID = &p
	}
	if t.Recurrencia.Valid && t.Recurrencia.String != "" {
		r := Recurrencia(t.Recurrencia.String)
		res.Recurrencia = &r
	}
	return res
}

func mapearEvento(e db.TareaEvento) EventoTarea {
	res := EventoTarea{
		ID:          e.ID,
		TareaID:     e.TareaID,
		EstadoNuevo: Estado(e.EstadoNuevo),
		Motivo:      e.Motivo,
		CreadoEn:    e.CreadoEn.Time,
	}
	if e.EstadoAnterior.Valid {
		ant := Estado(e.EstadoAnterior.String)
		res.EstadoAnterior = &ant
	}
	return res
}

func mapearSesionFoco(s db.SesionesFoco) SesionFoco {
	return SesionFoco{
		ID:          s.ID,
		TareaID:     s.TareaID,
		DuracionSeg: s.DuracionSeg,
		Completada:  s.Completada,
		CreadoEn:    s.CreadoEn.Time,
	}
}
