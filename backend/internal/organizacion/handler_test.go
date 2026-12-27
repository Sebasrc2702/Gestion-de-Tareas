package organizacion

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"
)

type servicioFake struct {
	proyectos      map[int32]Proyecto
	etiquetas      map[int32]Etiqueta
	tareaEtiquetas map[int32][]int32
	subtareas      map[int32]Subtarea
	nextID         int32
}

func nuevoFake() *servicioFake {
	return &servicioFake{
		proyectos:      map[int32]Proyecto{},
		etiquetas:      map[int32]Etiqueta{},
		tareaEtiquetas: map[int32][]int32{},
		subtareas:      map[int32]Subtarea{},
		nextID:         1,
	}
}

func (f *servicioFake) ListarProyectos(_ context.Context) ([]Proyecto, error) {
	res := make([]Proyecto, 0, len(f.proyectos))
	for _, p := range f.proyectos {
		res = append(res, p)
	}
	return res, nil
}

func (f *servicioFake) CrearProyecto(_ context.Context, nombre, color string) (Proyecto, error) {
	limpio := strings.TrimSpace(nombre)
	if limpio == "" || len(limpio) > 80 {
		return Proyecto{}, ErrNombreInvalido
	}
	for _, p := range f.proyectos {
		if p.Nombre == limpio {
			return Proyecto{}, ErrYaExiste
		}
	}
	if color == "" {
		color = defaultColorProyecto
	}
	p := Proyecto{ID: f.nextID, Nombre: limpio, Color: color, CreadoEn: time.Now().UTC()}
	f.nextID++
	f.proyectos[p.ID] = p
	return p, nil
}

func (f *servicioFake) EliminarProyecto(_ context.Context, id int32) error {
	if _, ok := f.proyectos[id]; !ok {
		return ErrNoEncontrada
	}
	delete(f.proyectos, id)
	return nil
}

func (f *servicioFake) ListarEtiquetas(_ context.Context) ([]Etiqueta, error) {
	res := make([]Etiqueta, 0, len(f.etiquetas))
	for _, e := range f.etiquetas {
		res = append(res, e)
	}
	return res, nil
}

func (f *servicioFake) CrearEtiqueta(_ context.Context, nombre, color string) (Etiqueta, error) {
	limpio := strings.TrimSpace(nombre)
	if limpio == "" || len(limpio) > 40 {
		return Etiqueta{}, ErrNombreInvalido
	}
	for _, e := range f.etiquetas {
		if e.Nombre == limpio {
			return Etiqueta{}, ErrYaExiste
		}
	}
	if color == "" {
		color = defaultColorEtiqueta
	}
	e := Etiqueta{ID: f.nextID, Nombre: limpio, Color: color}
	f.nextID++
	f.etiquetas[e.ID] = e
	return e, nil
}

func (f *servicioFake) ListarEtiquetasDeTarea(_ context.Context, tareaID int32) ([]Etiqueta, error) {
	if tareaID == 999 {
		return nil, ErrNoEncontrada
	}
	ids := f.tareaEtiquetas[tareaID]
	res := make([]Etiqueta, 0, len(ids))
	for _, id := range ids {
		if e, ok := f.etiquetas[id]; ok {
			res = append(res, e)
		}
	}
	return res, nil
}

func (f *servicioFake) ReemplazarEtiquetasDeTarea(_ context.Context, tareaID int32, etiquetaIDs []int32) ([]Etiqueta, error) {
	if tareaID == 999 {
		return nil, ErrNoEncontrada
	}
	for _, id := range etiquetaIDs {
		if _, ok := f.etiquetas[id]; !ok {
			return nil, ErrReferenciaInvalida
		}
	}
	f.tareaEtiquetas[tareaID] = append([]int32(nil), etiquetaIDs...)
	return f.ListarEtiquetasDeTarea(context.Background(), tareaID)
}

func (f *servicioFake) ListarSubtareas(_ context.Context, tareaID int32) ([]Subtarea, error) {
	if tareaID == 999 {
		return nil, ErrNoEncontrada
	}
	var res []Subtarea
	for _, s := range f.subtareas {
		if s.TareaID == tareaID {
			res = append(res, s)
		}
	}
	return res, nil
}

func (f *servicioFake) CrearSubtarea(_ context.Context, tareaID int32, titulo string, orden int32) (Subtarea, error) {
	if tareaID == 999 {
		return Subtarea{}, ErrNoEncontrada
	}
	limpio := strings.TrimSpace(titulo)
	if limpio == "" {
		return Subtarea{}, ErrTituloSubtareaInvalido
	}
	s := Subtarea{
		ID:         f.nextID,
		TareaID:    tareaID,
		Titulo:     limpio,
		Completada: false,
		Orden:      orden,
		CreadoEn:   time.Now().UTC(),
	}
	f.nextID++
	f.subtareas[s.ID] = s
	return s, nil
}

func (f *servicioFake) ActualizarSubtarea(_ context.Context, id int32, titulo *string, completada *bool, orden *int32) (Subtarea, error) {
	s, ok := f.subtareas[id]
	if !ok {
		return Subtarea{}, ErrNoEncontrada
	}
	if titulo != nil {
		limpio := strings.TrimSpace(*titulo)
		if limpio == "" {
			return Subtarea{}, ErrTituloSubtareaInvalido
		}
		s.Titulo = limpio
	}
	if completada != nil {
		s.Completada = *completada
	}
	if orden != nil {
		s.Orden = *orden
	}
	f.subtareas[id] = s
	return s, nil
}

func (f *servicioFake) EliminarSubtarea(_ context.Context, id int32) error {
	if _, ok := f.subtareas[id]; !ok {
		return ErrNoEncontrada
	}
	delete(f.subtareas, id)
	return nil
}

func nuevoRouterTest(f *servicioFake) chi.Router {
	r := chi.NewRouter()
	NuevoHandler(f).RegistrarRutas(r)
	return r
}

func TestHandlerProyectos(t *testing.T) {
	fake := nuevoFake()
	r := nuevoRouterTest(fake)

	// POST crear
	req := httptest.NewRequest(http.MethodPost, "/proyectos", bytes.NewBufferString(`{"nombre":"Backend","color":"#6366F1"}`))
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("POST /proyectos status = %d; esperaba 201 (%s)", rec.Code, rec.Body.String())
	}
	var creado Proyecto
	if err := json.Unmarshal(rec.Body.Bytes(), &creado); err != nil {
		t.Fatalf("error decodificando proyecto: %v", err)
	}

	// POST duplicado -> 409
	reqDup := httptest.NewRequest(http.MethodPost, "/proyectos", bytes.NewBufferString(`{"nombre":"Backend"}`))
	recDup := httptest.NewRecorder()
	r.ServeHTTP(recDup, reqDup)
	if recDup.Code != http.StatusConflict {
		t.Fatalf("POST duplicado status = %d; esperaba 409", recDup.Code)
	}

	// GET listar
	reqGet := httptest.NewRequest(http.MethodGet, "/proyectos", nil)
	recGet := httptest.NewRecorder()
	r.ServeHTTP(recGet, reqGet)
	if recGet.Code != http.StatusOK {
		t.Fatalf("GET /proyectos status = %d; esperaba 200", recGet.Code)
	}

	// DELETE eliminar -> 204
	reqDel := httptest.NewRequest(http.MethodDelete, "/proyectos/1", nil)
	recDel := httptest.NewRecorder()
	r.ServeHTTP(recDel, reqDel)
	if recDel.Code != http.StatusNoContent {
		t.Fatalf("DELETE /proyectos/1 status = %d; esperaba 204", recDel.Code)
	}

	// DELETE inexistente -> 404
	reqDel2 := httptest.NewRequest(http.MethodDelete, "/proyectos/1", nil)
	recDel2 := httptest.NewRecorder()
	r.ServeHTTP(recDel2, reqDel2)
	if recDel2.Code != http.StatusNotFound {
		t.Fatalf("DELETE inexistente status = %d; esperaba 404", recDel2.Code)
	}
}

func TestHandlerEtiquetas(t *testing.T) {
	fake := nuevoFake()
	r := nuevoRouterTest(fake)

	// POST crear etiqueta
	req := httptest.NewRequest(http.MethodPost, "/etiquetas", bytes.NewBufferString(`{"nombre":"urgente","color":"#F87171"}`))
	rec := httptest.NewRecorder()
	r.ServeHTTP(rec, req)
	if rec.Code != http.StatusCreated {
		t.Fatalf("POST /etiquetas status = %d; esperaba 201", rec.Code)
	}

	// PUT asignar etiquetas a tarea 1
	reqPut := httptest.NewRequest(http.MethodPut, "/tareas/1/etiquetas", bytes.NewBufferString(`{"etiqueta_ids":[1]}`))
	recPut := httptest.NewRecorder()
	r.ServeHTTP(recPut, reqPut)
	if recPut.Code != http.StatusOK {
		t.Fatalf("PUT /tareas/1/etiquetas status = %d; esperaba 200 (%s)", recPut.Code, recPut.Body.String())
	}
	var asignadas []Etiqueta
	if err := json.Unmarshal(recPut.Body.Bytes(), &asignadas); err != nil {
		t.Fatalf("error decodificando etiquetas: %v", err)
	}
	if len(asignadas) != 1 || asignadas[0].Nombre != "urgente" {
		t.Fatalf("etiquetas asignadas inesperadas: %+v", asignadas)
	}

	// PUT con etiqueta inexistente -> 400
	reqBad := httptest.NewRequest(http.MethodPut, "/tareas/1/etiquetas", bytes.NewBufferString(`{"etiqueta_ids":[777]}`))
	recBad := httptest.NewRecorder()
	r.ServeHTTP(recBad, reqBad)
	if recBad.Code != http.StatusBadRequest {
		t.Fatalf("PUT etiqueta inexistente status = %d; esperaba 400", recBad.Code)
	}
}

func TestHandlerSubtareas(t *testing.T) {
	fake := nuevoFake()
	r := nuevoRouterTest(fake)

	// GET vacio retorna []
	reqEmpty := httptest.NewRequest(http.MethodGet, "/tareas/1/subtareas", nil)
	recEmpty := httptest.NewRecorder()
	r.ServeHTTP(recEmpty, reqEmpty)
	if recEmpty.Code != http.StatusOK || strings.TrimSpace(recEmpty.Body.String()) != "[]" {
		t.Fatalf("GET vacio = (%d, %q); esperaba (200, \"[]\")", recEmpty.Code, recEmpty.Body.String())
	}

	// POST crear subtarea
	reqPost := httptest.NewRequest(http.MethodPost, "/tareas/1/subtareas", bytes.NewBufferString(`{"titulo":"Escribir tests","orden":1}`))
	recPost := httptest.NewRecorder()
	r.ServeHTTP(recPost, reqPost)
	if recPost.Code != http.StatusCreated {
		t.Fatalf("POST subtarea status = %d; esperaba 201", recPost.Code)
	}

	// PATCH toggle completada y editar orden
	reqPatch := httptest.NewRequest(http.MethodPatch, "/subtareas/1", bytes.NewBufferString(`{"completada":true,"orden":5}`))
	recPatch := httptest.NewRecorder()
	r.ServeHTTP(recPatch, reqPatch)
	if recPatch.Code != http.StatusOK {
		t.Fatalf("PATCH subtarea status = %d; esperaba 200", recPatch.Code)
	}
	var actualizada Subtarea
	if err := json.Unmarshal(recPatch.Body.Bytes(), &actualizada); err != nil {
		t.Fatalf("error decodificando subtarea: %v", err)
	}
	if !actualizada.Completada || actualizada.Titulo != "Escribir tests" || actualizada.Orden != 5 {
		t.Fatalf("subtarea inesperada tras patch: %+v", actualizada)
	}

	// POST titulo vacio -> 400
	reqBad := httptest.NewRequest(http.MethodPost, "/tareas/1/subtareas", bytes.NewBufferString(`{"titulo":"   "}`))
	recBad := httptest.NewRecorder()
	r.ServeHTTP(recBad, reqBad)
	if recBad.Code != http.StatusBadRequest {
		t.Fatalf("POST titulo vacio status = %d; esperaba 400", recBad.Code)
	}

	// POST tarea inexistente -> 404
	reqNoTask := httptest.NewRequest(http.MethodPost, "/tareas/999/subtareas", bytes.NewBufferString(`{"titulo":"Subtarea"}`))
	recNoTask := httptest.NewRecorder()
	r.ServeHTTP(recNoTask, reqNoTask)
	if recNoTask.Code != http.StatusNotFound {
		t.Fatalf("POST tarea inexistente status = %d; esperaba 404", recNoTask.Code)
	}

	// PATCH titulo vacio -> 400
	reqPatchBad := httptest.NewRequest(http.MethodPatch, "/subtareas/1", bytes.NewBufferString(`{"titulo":"  "}`))
	recPatchBad := httptest.NewRecorder()
	r.ServeHTTP(recPatchBad, reqPatchBad)
	if recPatchBad.Code != http.StatusBadRequest {
		t.Fatalf("PATCH titulo vacio status = %d; esperaba 400", recPatchBad.Code)
	}

	// DELETE subtarea -> 204
	reqDel := httptest.NewRequest(http.MethodDelete, "/subtareas/1", nil)
	recDel := httptest.NewRecorder()
	r.ServeHTTP(recDel, reqDel)
	if recDel.Code != http.StatusNoContent {
		t.Fatalf("DELETE subtarea status = %d; esperaba 204", recDel.Code)
	}

	// DELETE subtarea inexistente -> 404
	reqDel404 := httptest.NewRequest(http.MethodDelete, "/subtareas/1", nil)
	recDel404 := httptest.NewRecorder()
	r.ServeHTTP(recDel404, reqDel404)
	if recDel404.Code != http.StatusNotFound {
		t.Fatalf("DELETE subtarea inexistente status = %d; esperaba 404", recDel404.Code)
	}
}
