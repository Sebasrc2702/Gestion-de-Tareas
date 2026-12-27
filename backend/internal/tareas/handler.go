package tareas

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
)

const (
	prioridadPorDefecto = 3
	maxAudioBytes       = 15 << 20 // 15 MB
)

var extensionesAudioPermitidas = map[string]bool{
	".wav":  true,
	".m4a":  true,
	".ogg":  true,
	".mp3":  true,
	".webm": true,
	".flac": true,
	".opus": true,
}

type ServicioTareas interface {
	Crear(ctx context.Context, in CrearInput) (Tarea, error)
	Obtener(ctx context.Context, id int32) (Tarea, error)
	ListarPorEstado(ctx context.Context, estado Estado, proyectoID *int32) ([]Tarea, error)
	ObtenerVistaHoy(ctx context.Context, proyectoID *int32) (VistaHoy, error)
	Actualizar(ctx context.Context, in ActualizarInput) (Tarea, error)
	Eliminar(ctx context.Context, id int32) error
	ListarEventos(ctx context.Context, tareaID int32) ([]EventoTarea, error)
	RegistrarSesionFoco(ctx context.Context, tareaID int32, duracionSeg int32, completada bool) (SesionFoco, error)
	ListarSesionesFoco(ctx context.Context, tareaID int32) ([]SesionFoco, error)
	CambiarEstado(ctx context.Context, in CambiarEstadoInput) (Tarea, error)
	InterpretarTexto(ctx context.Context, texto string) (BorradorTarea, error)
	InterpretarVoz(ctx context.Context, rutaAudio string) (BorradorTarea, error)
}

type Handler struct {
	servicio ServicioTareas
}

func NuevoHandler(servicio ServicioTareas) *Handler {
	return &Handler{servicio: servicio}
}

func (h *Handler) Routes() chi.Router {
	r := chi.NewRouter()
	r.Post("/", h.Crear)
	r.Get("/", h.ListarPorEstado)
	r.Get("/hoy", h.VistaHoy)
	r.Post("/interpretar", h.Interpretar)
	r.Post("/voz", h.InterpretarVoz)
	r.Get("/{id}", h.Obtener)
	r.Patch("/{id}", h.Actualizar)
	r.Delete("/{id}", h.Eliminar)
	r.Get("/{id}/eventos", h.ListarEventos)
	r.Get("/{id}/sesiones-foco", h.ListarSesionesFoco)
	r.Post("/{id}/sesiones-foco", h.RegistrarSesionFoco)
	r.Patch("/{id}/estado", h.CambiarEstado)
	return r
}

func (h *Handler) RegistrarRutas(r chi.Router) {
	r.Post("/tareas", h.Crear)
	r.Get("/tareas", h.ListarPorEstado)
	r.Get("/tareas/hoy", h.VistaHoy)
	r.Post("/tareas/interpretar", h.Interpretar)
	r.Post("/tareas/voz", h.InterpretarVoz)
	r.Get("/tareas/{id}", h.Obtener)
	r.Patch("/tareas/{id}", h.Actualizar)
	r.Delete("/tareas/{id}", h.Eliminar)
	r.Get("/tareas/{id}/eventos", h.ListarEventos)
	r.Get("/tareas/{id}/sesiones-foco", h.ListarSesionesFoco)
	r.Post("/tareas/{id}/sesiones-foco", h.RegistrarSesionFoco)
	r.Patch("/tareas/{id}/estado", h.CambiarEstado)
}

type crearTareaRequest struct {
	Titulo      string       `json:"titulo"`
	Descripcion string       `json:"descripcion"`
	Prioridad   *int         `json:"prioridad"`
	VenceEn     *time.Time   `json:"vence_en"`
	ProyectoID  *int32       `json:"proyecto_id"`
	Recurrencia *Recurrencia `json:"recurrencia"`
}

type actualizarTareaRequest struct {
	Titulo      string       `json:"titulo"`
	Descripcion string       `json:"descripcion"`
	Prioridad   *int         `json:"prioridad"`
	VenceEn     *time.Time   `json:"vence_en"`
	ProyectoID  *int32       `json:"proyecto_id"`
	Recurrencia *Recurrencia `json:"recurrencia"`
	Estado      *Estado      `json:"estado"`
}

type cambiarEstadoRequest struct {
	Estado Estado `json:"estado"`
	Motivo string `json:"motivo"`
}

type interpretarRequest struct {
	Texto string `json:"texto"`
}

type registrarSesionFocoRequest struct {
	DuracionSeg int32 `json:"duracion_seg"`
	Completada  *bool `json:"completada"`
}

type tareaResponse struct {
	ID            int32        `json:"id"`
	Titulo        string       `json:"titulo"`
	Descripcion   string       `json:"descripcion"`
	Estado        Estado       `json:"estado"`
	Prioridad     int          `json:"prioridad"`
	VenceEn       *time.Time   `json:"vence_en"`
	CompletadaEn  *time.Time   `json:"completada_en"`
	CreadoEn      time.Time    `json:"creado_en"`
	ActualizadoEn time.Time    `json:"actualizado_en"`
	ProyectoID    *int32       `json:"proyecto_id"`
	Recurrencia   *Recurrencia `json:"recurrencia"`
}

type vistaHoyResponse struct {
	Vencidas      []tareaResponse `json:"vencidas"`
	Hoy           []tareaResponse `json:"hoy"`
	Proximos7Dias []tareaResponse `json:"proximos_7_dias"`
	SinFecha      []tareaResponse `json:"sin_fecha"`
}

type eventoTareaResponse struct {
	ID             int32     `json:"id"`
	TareaID        int32     `json:"tarea_id"`
	EstadoAnterior *Estado   `json:"estado_anterior"`
	EstadoNuevo    Estado    `json:"estado_nuevo"`
	Motivo         string    `json:"motivo"`
	CreadoEn       time.Time `json:"creado_en"`
}

type errorResponse struct {
	Error string `json:"error"`
}

func (h *Handler) Crear(w http.ResponseWriter, r *http.Request) {
	var req crearTareaRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	prioridad := prioridadPorDefecto
	if req.Prioridad != nil {
		prioridad = *req.Prioridad
	}

	creada, err := h.servicio.Crear(r.Context(), CrearInput{
		Titulo:      req.Titulo,
		Descripcion: req.Descripcion,
		Prioridad:   prioridad,
		VenceEn:     req.VenceEn,
		ProyectoID:  req.ProyectoID,
		Recurrencia: normalizarRecurrenciaPtr(req.Recurrencia),
	})
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}

	responderJSON(w, http.StatusCreated, aRespuesta(creada))
}

func (h *Handler) ListarPorEstado(w http.ResponseWriter, r *http.Request) {
	estadoParam := r.URL.Query().Get("estado")
	estado := EstadoPendiente
	if estadoParam != "" {
		estado = Estado(estadoParam)
	}

	proyectoID, err := parsearProyectoQuery(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "proyecto_id inválido")
		return
	}

	lista, err := h.servicio.ListarPorEstado(r.Context(), estado, proyectoID)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}

	responderJSON(w, http.StatusOK, aListaRespuesta(lista))
}

func (h *Handler) VistaHoy(w http.ResponseWriter, r *http.Request) {
	proyectoID, err := parsearProyectoQuery(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "proyecto_id inválido")
		return
	}

	vista, err := h.servicio.ObtenerVistaHoy(r.Context(), proyectoID)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}

	responderJSON(w, http.StatusOK, vistaHoyResponse{
		Vencidas:      aListaRespuesta(vista.Vencidas),
		Hoy:           aListaRespuesta(vista.Hoy),
		Proximos7Dias: aListaRespuesta(vista.Proximos7Dias),
		SinFecha:      aListaRespuesta(vista.SinFecha),
	})
}

func (h *Handler) Obtener(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	tarea, err := h.servicio.Obtener(r.Context(), id)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}

	responderJSON(w, http.StatusOK, aRespuesta(tarea))
}

func (h *Handler) Actualizar(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	var req actualizarTareaRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	prioridad := prioridadPorDefecto
	if req.Prioridad != nil {
		prioridad = *req.Prioridad
	}

	actualizada, err := h.servicio.Actualizar(r.Context(), ActualizarInput{
		ID:          id,
		Titulo:      req.Titulo,
		Descripcion: req.Descripcion,
		Prioridad:   prioridad,
		VenceEn:     req.VenceEn,
		ProyectoID:  req.ProyectoID,
		Recurrencia: normalizarRecurrenciaPtr(req.Recurrencia),
		Estado:      normalizarEstadoPtr(req.Estado),
	})
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}

	responderJSON(w, http.StatusOK, aRespuesta(actualizada))
}

func (h *Handler) Eliminar(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	if err := h.servicio.Eliminar(r.Context(), id); err != nil {
		responderErrorDominio(w, r, err)
		return
	}

	w.WriteHeader(http.StatusNoContent)
}

func (h *Handler) ListarEventos(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	eventos, err := h.servicio.ListarEventos(r.Context(), id)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}

	resp := make([]eventoTareaResponse, 0, len(eventos))
	for _, e := range eventos {
		resp = append(resp, eventoTareaResponse{
			ID:             e.ID,
			TareaID:        e.TareaID,
			EstadoAnterior: e.EstadoAnterior,
			EstadoNuevo:    e.EstadoNuevo,
			Motivo:         e.Motivo,
			CreadoEn:       e.CreadoEn,
		})
	}

	responderJSON(w, http.StatusOK, resp)
}

func (h *Handler) ListarSesionesFoco(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	sesiones, err := h.servicio.ListarSesionesFoco(r.Context(), id)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	if sesiones == nil {
		sesiones = []SesionFoco{}
	}

	responderJSON(w, http.StatusOK, sesiones)
}

func (h *Handler) RegistrarSesionFoco(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	var req registrarSesionFocoRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	completada := true
	if req.Completada != nil {
		completada = *req.Completada
	}

	sesion, err := h.servicio.RegistrarSesionFoco(r.Context(), id, req.DuracionSeg, completada)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}

	responderJSON(w, http.StatusCreated, sesion)
}

func (h *Handler) CambiarEstado(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	var req cambiarEstadoRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	actualizada, err := h.servicio.CambiarEstado(r.Context(), CambiarEstadoInput{
		ID:     id,
		Estado: req.Estado,
		Motivo: req.Motivo,
	})
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}

	responderJSON(w, http.StatusOK, aRespuesta(actualizada))
}

func (h *Handler) Interpretar(w http.ResponseWriter, r *http.Request) {
	var req interpretarRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	borrador, err := h.servicio.InterpretarTexto(r.Context(), req.Texto)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	if borrador.EtiquetaIDs == nil {
		borrador.EtiquetaIDs = []int32{}
	}

	responderJSON(w, http.StatusOK, borrador)
}

func (h *Handler) InterpretarVoz(w http.ResponseWriter, r *http.Request) {
	r.Body = http.MaxBytesReader(w, r.Body, maxAudioBytes+(1<<20))
	if err := r.ParseMultipartForm(maxAudioBytes); err != nil {
		var maxErr *http.MaxBytesError
		if errors.As(err, &maxErr) {
			responderErrorDominio(w, r, ErrAudioMuyGrande)
			return
		}
		responderError(w, http.StatusBadRequest, "solicitud multipart inválida")
		return
	}

	archivo, header, err := r.FormFile("audio")
	if err != nil {
		responderError(w, http.StatusBadRequest, "campo 'audio' requerido")
		return
	}
	defer func() { _ = archivo.Close() }()

	if header.Size > maxAudioBytes {
		responderErrorDominio(w, r, ErrAudioMuyGrande)
		return
	}

	ext := strings.ToLower(filepath.Ext(header.Filename))
	contentType := strings.ToLower(header.Header.Get("Content-Type"))
	if !extensionesAudioPermitidas[ext] && !strings.HasPrefix(contentType, "audio/") {
		responderErrorDominio(w, r, ErrAudioInvalido)
		return
	}
	if ext == "" {
		ext = ".wav"
	}

	tmp, err := os.CreateTemp("", "tarea-voz-*"+ext)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	rutaTemp := tmp.Name()
	defer func() { _ = os.Remove(rutaTemp) }()

	escritos, err := io.Copy(tmp, io.LimitReader(archivo, maxAudioBytes+1))
	if closeErr := tmp.Close(); closeErr != nil && err == nil {
		err = closeErr
	}
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	if escritos == 0 {
		responderErrorDominio(w, r, ErrAudioInvalido)
		return
	}
	if escritos > maxAudioBytes {
		responderErrorDominio(w, r, ErrAudioMuyGrande)
		return
	}

	borrador, err := h.servicio.InterpretarVoz(r.Context(), rutaTemp)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	if borrador.EtiquetaIDs == nil {
		borrador.EtiquetaIDs = []int32{}
	}

	responderJSON(w, http.StatusOK, borrador)
}

func normalizarRecurrenciaPtr(r *Recurrencia) *Recurrencia {
	if r == nil || strings.TrimSpace(string(*r)) == "" {
		return nil
	}
	limpia := Recurrencia(strings.TrimSpace(string(*r)))
	return &limpia
}

func normalizarEstadoPtr(e *Estado) *Estado {
	if e == nil || strings.TrimSpace(string(*e)) == "" {
		return nil
	}
	limpio := Estado(strings.TrimSpace(string(*e)))
	return &limpio
}

func parsearProyectoQuery(r *http.Request) (*int32, error) {
	rawProyecto := r.URL.Query().Get("proyecto_id")
	if rawProyecto == "" {
		return nil, nil
	}
	v, err := strconv.ParseInt(rawProyecto, 10, 32)
	if err != nil || v <= 0 {
		return nil, errors.New("proyecto_id inválido")
	}
	id := int32(v)
	return &id, nil
}

func parsearID(r *http.Request) (int32, error) {
	raw := chi.URLParam(r, "id")
	v, err := strconv.ParseInt(raw, 10, 32)
	if err != nil || v <= 0 {
		return 0, errors.New("id inválido")
	}
	return int32(v), nil
}

func aListaRespuesta(lista []Tarea) []tareaResponse {
	resp := make([]tareaResponse, 0, len(lista))
	for _, t := range lista {
		resp = append(resp, aRespuesta(t))
	}
	return resp
}

func aRespuesta(t Tarea) tareaResponse {
	return tareaResponse{
		ID:            t.ID,
		Titulo:        t.Titulo,
		Descripcion:   t.Descripcion,
		Estado:        t.Estado,
		Prioridad:     t.Prioridad,
		VenceEn:       t.VenceEn,
		CompletadaEn:  t.CompletadaEn,
		CreadoEn:      t.CreadoEn,
		ActualizadoEn: t.ActualizadoEn,
		ProyectoID:    t.ProyectoID,
		Recurrencia:   t.Recurrencia,
	}
}

func responderErrorDominio(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, ErrTituloInvalido),
		errors.Is(err, ErrPrioridadInvalida),
		errors.Is(err, ErrEstadoInvalido),
		errors.Is(err, ErrProyectoInvalido),
		errors.Is(err, ErrRecurrenciaInvalida),
		errors.Is(err, ErrDuracionFocoInvalida),
		errors.Is(err, ErrTextoVacio),
		errors.Is(err, ErrAudioInvalido):
		responderError(w, http.StatusBadRequest, err.Error())
	case errors.Is(err, ErrAudioMuyGrande):
		responderError(w, http.StatusRequestEntityTooLarge, err.Error())
	case errors.Is(err, ErrNoEncontrada):
		responderError(w, http.StatusNotFound, err.Error())
	case errors.Is(err, ErrTransicionInvalida):
		responderError(w, http.StatusConflict, err.Error())
	case errors.Is(err, ErrTranscriptorNoConfigurado):
		responderError(w, http.StatusServiceUnavailable, err.Error())
	default:
		log.Printf("error interno en %s %s: %v", r.Method, r.URL.Path, err)
		responderError(w, http.StatusInternalServerError, "error interno del servidor")
	}
}

func responderError(w http.ResponseWriter, status int, msg string) {
	responderJSON(w, status, errorResponse{Error: msg})
}

func responderJSON(w http.ResponseWriter, status int, data any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(data)
}
