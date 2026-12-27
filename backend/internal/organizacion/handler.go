package organizacion

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"strconv"

	"github.com/go-chi/chi/v5"
)

type ServicioOrganizacion interface {
	ListarProyectos(ctx context.Context) ([]Proyecto, error)
	CrearProyecto(ctx context.Context, nombre, color string) (Proyecto, error)
	EliminarProyecto(ctx context.Context, id int32) error

	ListarEtiquetas(ctx context.Context) ([]Etiqueta, error)
	CrearEtiqueta(ctx context.Context, nombre, color string) (Etiqueta, error)
	ListarEtiquetasDeTarea(ctx context.Context, tareaID int32) ([]Etiqueta, error)
	ReemplazarEtiquetasDeTarea(ctx context.Context, tareaID int32, etiquetaIDs []int32) ([]Etiqueta, error)

	ListarSubtareas(ctx context.Context, tareaID int32) ([]Subtarea, error)
	CrearSubtarea(ctx context.Context, tareaID int32, titulo string, orden int32) (Subtarea, error)
	ActualizarSubtarea(ctx context.Context, id int32, titulo *string, completada *bool, orden *int32) (Subtarea, error)
	EliminarSubtarea(ctx context.Context, id int32) error
}

type Handler struct {
	servicio ServicioOrganizacion
}

func NuevoHandler(servicio ServicioOrganizacion) *Handler {
	return &Handler{servicio: servicio}
}

func (h *Handler) RegistrarRutas(r chi.Router) {
	r.Get("/proyectos", h.ListarProyectos)
	r.Post("/proyectos", h.CrearProyecto)
	r.Delete("/proyectos/{id}", h.EliminarProyecto)

	r.Get("/etiquetas", h.ListarEtiquetas)
	r.Post("/etiquetas", h.CrearEtiqueta)
	r.Get("/tareas/{id}/etiquetas", h.ListarEtiquetasDeTarea)
	r.Put("/tareas/{id}/etiquetas", h.ReemplazarEtiquetasDeTarea)

	r.Get("/tareas/{id}/subtareas", h.ListarSubtareas)
	r.Post("/tareas/{id}/subtareas", h.CrearSubtarea)
	r.Patch("/subtareas/{id}", h.ActualizarSubtarea)
	r.Delete("/subtareas/{id}", h.EliminarSubtarea)
}

type crearProyectoRequest struct {
	Nombre string `json:"nombre"`
	Color  string `json:"color"`
}

type crearEtiquetaRequest struct {
	Nombre string `json:"nombre"`
	Color  string `json:"color"`
}

type asignarEtiquetasRequest struct {
	EtiquetaIDs []int32 `json:"etiqueta_ids"`
}

type crearSubtareaRequest struct {
	Titulo string `json:"titulo"`
	Orden  int32  `json:"orden"`
}

type actualizarSubtareaRequest struct {
	Titulo     *string `json:"titulo"`
	Completada *bool   `json:"completada"`
	Orden      *int32  `json:"orden"`
}

type errorResponse struct {
	Error string `json:"error"`
}

func (h *Handler) ListarProyectos(w http.ResponseWriter, r *http.Request) {
	lista, err := h.servicio.ListarProyectos(r.Context())
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	if lista == nil {
		lista = []Proyecto{}
	}
	responderJSON(w, http.StatusOK, lista)
}

func (h *Handler) CrearProyecto(w http.ResponseWriter, r *http.Request) {
	var req crearProyectoRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	creado, err := h.servicio.CrearProyecto(r.Context(), req.Nombre, req.Color)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	responderJSON(w, http.StatusCreated, creado)
}

func (h *Handler) EliminarProyecto(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	if err := h.servicio.EliminarProyecto(r.Context(), id); err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *Handler) ListarEtiquetas(w http.ResponseWriter, r *http.Request) {
	lista, err := h.servicio.ListarEtiquetas(r.Context())
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	if lista == nil {
		lista = []Etiqueta{}
	}
	responderJSON(w, http.StatusOK, lista)
}

func (h *Handler) CrearEtiqueta(w http.ResponseWriter, r *http.Request) {
	var req crearEtiquetaRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	creada, err := h.servicio.CrearEtiqueta(r.Context(), req.Nombre, req.Color)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	responderJSON(w, http.StatusCreated, creada)
}

func (h *Handler) ListarEtiquetasDeTarea(w http.ResponseWriter, r *http.Request) {
	tareaID, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	lista, err := h.servicio.ListarEtiquetasDeTarea(r.Context(), tareaID)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	if lista == nil {
		lista = []Etiqueta{}
	}
	responderJSON(w, http.StatusOK, lista)
}

func (h *Handler) ReemplazarEtiquetasDeTarea(w http.ResponseWriter, r *http.Request) {
	tareaID, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	var req asignarEtiquetasRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	actualizadas, err := h.servicio.ReemplazarEtiquetasDeTarea(r.Context(), tareaID, req.EtiquetaIDs)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	if actualizadas == nil {
		actualizadas = []Etiqueta{}
	}
	responderJSON(w, http.StatusOK, actualizadas)
}

func (h *Handler) ListarSubtareas(w http.ResponseWriter, r *http.Request) {
	tareaID, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	lista, err := h.servicio.ListarSubtareas(r.Context(), tareaID)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	if lista == nil {
		lista = []Subtarea{}
	}
	responderJSON(w, http.StatusOK, lista)
}

func (h *Handler) CrearSubtarea(w http.ResponseWriter, r *http.Request) {
	tareaID, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	var req crearSubtareaRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	creada, err := h.servicio.CrearSubtarea(r.Context(), tareaID, req.Titulo, req.Orden)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	responderJSON(w, http.StatusCreated, creada)
}

func (h *Handler) ActualizarSubtarea(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	var req actualizarSubtareaRequest
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(&req); err != nil {
		responderError(w, http.StatusBadRequest, "cuerpo JSON inválido")
		return
	}

	actualizada, err := h.servicio.ActualizarSubtarea(r.Context(), id, req.Titulo, req.Completada, req.Orden)
	if err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	responderJSON(w, http.StatusOK, actualizada)
}

func (h *Handler) EliminarSubtarea(w http.ResponseWriter, r *http.Request) {
	id, err := parsearID(r)
	if err != nil {
		responderError(w, http.StatusBadRequest, "id inválido")
		return
	}

	if err := h.servicio.EliminarSubtarea(r.Context(), id); err != nil {
		responderErrorDominio(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func parsearID(r *http.Request) (int32, error) {
	raw := chi.URLParam(r, "id")
	v, err := strconv.ParseInt(raw, 10, 32)
	if err != nil || v <= 0 {
		return 0, errors.New("id inválido")
	}
	return int32(v), nil
}

func responderErrorDominio(w http.ResponseWriter, r *http.Request, err error) {
	switch {
	case errors.Is(err, ErrNombreInvalido),
		errors.Is(err, ErrTituloSubtareaInvalido),
		errors.Is(err, ErrReferenciaInvalida):
		responderError(w, http.StatusBadRequest, err.Error())
	case errors.Is(err, ErrNoEncontrada):
		responderError(w, http.StatusNotFound, err.Error())
	case errors.Is(err, ErrYaExiste):
		responderError(w, http.StatusConflict, err.Error())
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
