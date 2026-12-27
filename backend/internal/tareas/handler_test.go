package tareas

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

type servicioFake struct {
	tareas   map[int32]Tarea
	eventos  map[int32][]EventoTarea
	sesiones map[int32][]SesionFoco
	err      error
}

func (f *servicioFake) Crear(_ context.Context, in CrearInput) (Tarea, error) {
	if f.err != nil {
		return Tarea{}, f.err
	}
	if err := ValidarNuevaTarea(in.Titulo, in.Prioridad); err != nil {
		return Tarea{}, err
	}
	now := time.Now().UTC()
	t := Tarea{
		ID:            1,
		Titulo:        in.Titulo,
		Descripcion:   in.Descripcion,
		Estado:        EstadoPendiente,
		Prioridad:     in.Prioridad,
		VenceEn:       in.VenceEn,
		CreadoEn:      now,
		ActualizadoEn: now,
	}
	f.tareas[t.ID] = t
	return t, nil
}

func (f *servicioFake) Obtener(_ context.Context, id int32) (Tarea, error) {
	if f.err != nil {
		return Tarea{}, f.err
	}
	t, ok := f.tareas[id]
	if !ok {
		return Tarea{}, ErrNoEncontrada
	}
	return t, nil
}

func (f *servicioFake) ListarPorEstado(_ context.Context, estado Estado, proyectoID *int32) ([]Tarea, error) {
	if f.err != nil {
		return nil, f.err
	}
	if !estado.EsValido() {
		return nil, ErrEstadoInvalido
	}
	var out []Tarea
	for _, t := range f.tareas {
		if t.Estado != estado {
			continue
		}
		if proyectoID != nil && (t.ProyectoID == nil || *t.ProyectoID != *proyectoID) {
			continue
		}
		out = append(out, t)
	}
	return out, nil
}

func (f *servicioFake) Actualizar(_ context.Context, in ActualizarInput) (Tarea, error) {
	if f.err != nil {
		return Tarea{}, f.err
	}
	titulo := strings.TrimSpace(in.Titulo)
	if err := ValidarNuevaTarea(titulo, in.Prioridad); err != nil {
		return Tarea{}, err
	}
	t, ok := f.tareas[in.ID]
	if !ok {
		return Tarea{}, ErrNoEncontrada
	}
	t.Titulo = titulo
	t.Descripcion = in.Descripcion
	t.Prioridad = in.Prioridad
	t.VenceEn = in.VenceEn
	t.ProyectoID = in.ProyectoID
	t.Recurrencia = in.Recurrencia
	if in.Estado != nil && *in.Estado != t.Estado {
		if err := AplicarCambioEstado(&t, *in.Estado, time.Now().UTC()); err != nil {
			return Tarea{}, err
		}
	}
	t.ActualizadoEn = time.Now().UTC()
	f.tareas[in.ID] = t
	return t, nil
}

func (f *servicioFake) Eliminar(_ context.Context, id int32) error {
	if f.err != nil {
		return f.err
	}
	if _, ok := f.tareas[id]; !ok {
		return ErrNoEncontrada
	}
	delete(f.tareas, id)
	return nil
}

func (f *servicioFake) ListarEventos(_ context.Context, tareaID int32) ([]EventoTarea, error) {
	if f.err != nil {
		return nil, f.err
	}
	if _, ok := f.tareas[tareaID]; !ok {
		return nil, ErrNoEncontrada
	}
	return f.eventos[tareaID], nil
}

func (f *servicioFake) ObtenerVistaHoy(_ context.Context, proyectoID *int32) (VistaHoy, error) {
	if f.err != nil {
		return VistaHoy{}, f.err
	}
	var activas []Tarea
	for _, t := range f.tareas {
		if t.Estado != EstadoPendiente && t.Estado != EstadoEnCurso {
			continue
		}
		if proyectoID != nil && (t.ProyectoID == nil || *t.ProyectoID != *proyectoID) {
			continue
		}
		activas = append(activas, t)
	}
	return ClasificarVistaHoy(activas, time.Date(2026, 12, 27, 12, 0, 0, 0, time.UTC)), nil
}

func (f *servicioFake) RegistrarSesionFoco(_ context.Context, tareaID int32, duracionSeg int32, completada bool) (SesionFoco, error) {
	if f.err != nil {
		return SesionFoco{}, f.err
	}
	if duracionSeg <= 0 {
		return SesionFoco{}, ErrDuracionFocoInvalida
	}
	if _, ok := f.tareas[tareaID]; !ok {
		return SesionFoco{}, ErrNoEncontrada
	}
	s := SesionFoco{
		ID:          int32(len(f.sesiones[tareaID]) + 1),
		TareaID:     tareaID,
		DuracionSeg: duracionSeg,
		Completada:  completada,
		CreadoEn:    time.Date(2026, 12, 27, 12, 30, 0, 0, time.UTC),
	}
	if f.sesiones == nil {
		f.sesiones = map[int32][]SesionFoco{}
	}
	f.sesiones[tareaID] = append(f.sesiones[tareaID], s)
	return s, nil
}

func (f *servicioFake) ListarSesionesFoco(_ context.Context, tareaID int32) ([]SesionFoco, error) {
	if f.err != nil {
		return nil, f.err
	}
	if _, ok := f.tareas[tareaID]; !ok {
		return nil, ErrNoEncontrada
	}
	return f.sesiones[tareaID], nil
}

func (f *servicioFake) CambiarEstado(_ context.Context, in CambiarEstadoInput) (Tarea, error) {
	if f.err != nil {
		return Tarea{}, f.err
	}
	if !in.Estado.EsValido() {
		return Tarea{}, ErrEstadoInvalido
	}
	t, ok := f.tareas[in.ID]
	if !ok {
		return Tarea{}, ErrNoEncontrada
	}
	if err := AplicarCambioEstado(&t, in.Estado, time.Now().UTC()); err != nil {
		return Tarea{}, err
	}
	f.tareas[in.ID] = t
	return t, nil
}

func (f *servicioFake) InterpretarTexto(_ context.Context, texto string) (BorradorTarea, error) {
	if f.err != nil {
		return BorradorTarea{}, f.err
	}
	return InterpretarTexto(texto, time.Date(2026, 12, 27, 10, 0, 0, 0, time.UTC), nil, nil)
}

func (f *servicioFake) InterpretarVoz(_ context.Context, _ string) (BorradorTarea, error) {
	if f.err != nil {
		return BorradorTarea{}, f.err
	}
	return InterpretarTexto("Preparar demo mañana p2", time.Date(2026, 12, 27, 10, 0, 0, 0, time.UTC), nil, nil)
}

func TestHandlerCambiarEstado(t *testing.T) {
	t0 := time.Date(2026, 12, 27, 10, 0, 0, 0, time.UTC)

	casos := []struct {
		nombre            string
		path              string
		body              string
		estadoInicial     Estado
		completadaInicial *time.Time
		errServicio       error
		statusEsperado    int
		estadoEsperado    Estado
		esperaCompletada  bool
		errorEsperado     string
	}{
		{
			nombre:           "pendiente a hecha retorna 200 y asigna completada_en",
			path:             "/1/estado",
			body:             `{"estado":"hecha","motivo":"finalizada"}`,
			estadoInicial:    EstadoPendiente,
			statusEsperado:   http.StatusOK,
			estadoEsperado:   EstadoHecha,
			esperaCompletada: true,
		},
		{
			nombre:            "hecha a en_curso retorna 200 y limpia completada_en",
			path:              "/1/estado",
			body:              `{"estado":"en_curso","motivo":"reabierta"}`,
			estadoInicial:     EstadoHecha,
			completadaInicial: &t0,
			statusEsperado:    http.StatusOK,
			estadoEsperado:    EstadoEnCurso,
			esperaCompletada:  false,
		},
		{
			nombre:         "id invalido retorna 400",
			path:           "/abc/estado",
			body:           `{"estado":"en_curso"}`,
			estadoInicial:  EstadoPendiente,
			statusEsperado: http.StatusBadRequest,
			errorEsperado:  "id inválido",
		},
		{
			nombre:         "json invalido retorna 400",
			path:           "/1/estado",
			body:           `{malformado}`,
			estadoInicial:  EstadoPendiente,
			statusEsperado: http.StatusBadRequest,
			errorEsperado:  "cuerpo JSON inválido",
		},
		{
			nombre:         "estado invalido retorna 400",
			path:           "/1/estado",
			body:           `{"estado":"cualquiera"}`,
			estadoInicial:  EstadoPendiente,
			statusEsperado: http.StatusBadRequest,
			errorEsperado:  ErrEstadoInvalido.Error(),
		},
		{
			nombre:         "tarea inexistente retorna 404",
			path:           "/999/estado",
			body:           `{"estado":"en_curso"}`,
			estadoInicial:  EstadoPendiente,
			statusEsperado: http.StatusNotFound,
			errorEsperado:  ErrNoEncontrada.Error(),
		},
		{
			nombre:            "transicion prohibida retorna 409",
			path:              "/1/estado",
			body:              `{"estado":"pendiente"}`,
			estadoInicial:     EstadoHecha,
			completadaInicial: &t0,
			statusEsperado:    http.StatusConflict,
			errorEsperado:     ErrTransicionInvalida.Error(),
		},
		{
			nombre:         "error inesperado de db retorna 500",
			path:           "/1/estado",
			body:           `{"estado":"en_curso"}`,
			estadoInicial:  EstadoPendiente,
			errServicio:    errors.New("fallo de conexión con postgresql"),
			statusEsperado: http.StatusInternalServerError,
			errorEsperado:  "error interno del servidor",
		},
	}

	for _, tc := range casos {
		t.Run(tc.nombre, func(t *testing.T) {
			fake := &servicioFake{
				tareas: map[int32]Tarea{
					1: {
						ID:            1,
						Titulo:        "Tarea de prueba",
						Estado:        tc.estadoInicial,
						Prioridad:     2,
						CompletadaEn:  tc.completadaInicial,
						CreadoEn:      t0,
						ActualizadoEn: t0,
					},
				},
				err: tc.errServicio,
			}

			router := NuevoHandler(fake).Routes()
			req := httptest.NewRequest(http.MethodPatch, tc.path, bytes.NewBufferString(tc.body))
			req.Header.Set("Content-Type", "application/json")
			rec := httptest.NewRecorder()

			router.ServeHTTP(rec, req)

			if rec.Code != tc.statusEsperado {
				t.Fatalf("status = %d; esperaba %d (body: %s)", rec.Code, tc.statusEsperado, rec.Body.String())
			}

			if tc.statusEsperado == http.StatusOK {
				var resp tareaResponse
				if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
					t.Fatalf("error decodificando respuesta: %v", err)
				}
				if resp.Estado != tc.estadoEsperado {
					t.Fatalf("estado = %q; esperaba %q", resp.Estado, tc.estadoEsperado)
				}
				if tc.esperaCompletada && resp.CompletadaEn == nil {
					t.Fatalf("esperaba completada_en no nulo")
				}
				if !tc.esperaCompletada && resp.CompletadaEn != nil {
					t.Fatalf("esperaba completada_en nulo, obtuvo %v", *resp.CompletadaEn)
				}
				return
			}

			var errResp errorResponse
			if err := json.Unmarshal(rec.Body.Bytes(), &errResp); err != nil {
				t.Fatalf("error decodificando error JSON: %v", err)
			}
			if errResp.Error != tc.errorEsperado {
				t.Fatalf("error = %q; esperaba %q", errResp.Error, tc.errorEsperado)
			}
		})
	}
}

func TestHandlerActualizar(t *testing.T) {
	t0 := time.Date(2026, 12, 27, 10, 0, 0, 0, time.UTC)

	casos := []struct {
		nombre         string
		path           string
		body           string
		errServicio    error
		statusEsperado int
		tituloEsperado string
		prioEsperada   int
		errorEsperado  string
	}{
		{
			nombre:         "actualizacion valida retorna 200",
			path:           "/1",
			body:           `{"titulo":"Nuevo título","descripcion":"Detalle","prioridad":1}`,
			statusEsperado: http.StatusOK,
			tituloEsperado: "Nuevo título",
			prioEsperada:   1,
		},
		{
			nombre:         "id invalido retorna 400",
			path:           "/xyz",
			body:           `{"titulo":"Nuevo título","prioridad":2}`,
			statusEsperado: http.StatusBadRequest,
			errorEsperado:  "id inválido",
		},
		{
			nombre:         "json invalido retorna 400",
			path:           "/1",
			body:           `{invalido}`,
			statusEsperado: http.StatusBadRequest,
			errorEsperado:  "cuerpo JSON inválido",
		},
		{
			nombre:         "titulo vacio retorna 400",
			path:           "/1",
			body:           `{"titulo":"   ","prioridad":2}`,
			statusEsperado: http.StatusBadRequest,
			errorEsperado:  ErrTituloInvalido.Error(),
		},
		{
			nombre:         "prioridad fuera de rango retorna 400",
			path:           "/1",
			body:           `{"titulo":"Valido","prioridad":9}`,
			statusEsperado: http.StatusBadRequest,
			errorEsperado:  ErrPrioridadInvalida.Error(),
		},
		{
			nombre:         "tarea inexistente retorna 404",
			path:           "/404",
			body:           `{"titulo":"Valido","prioridad":2}`,
			statusEsperado: http.StatusNotFound,
			errorEsperado:  ErrNoEncontrada.Error(),
		},
		{
			nombre:         "error inesperado retorna 500",
			path:           "/1",
			body:           `{"titulo":"Valido","prioridad":2}`,
			errServicio:    errors.New("error de db"),
			statusEsperado: http.StatusInternalServerError,
			errorEsperado:  "error interno del servidor",
		},
	}

	for _, tc := range casos {
		t.Run(tc.nombre, func(t *testing.T) {
			fake := &servicioFake{
				tareas: map[int32]Tarea{
					1: {
						ID:            1,
						Titulo:        "Original",
						Estado:        EstadoPendiente,
						Prioridad:     2,
						CreadoEn:      t0,
						ActualizadoEn: t0,
					},
				},
				err: tc.errServicio,
			}

			router := NuevoHandler(fake).Routes()
			req := httptest.NewRequest(http.MethodPatch, tc.path, bytes.NewBufferString(tc.body))
			req.Header.Set("Content-Type", "application/json")
			rec := httptest.NewRecorder()

			router.ServeHTTP(rec, req)

			if rec.Code != tc.statusEsperado {
				t.Fatalf("status = %d; esperaba %d (body: %s)", rec.Code, tc.statusEsperado, rec.Body.String())
			}

			if tc.statusEsperado == http.StatusOK {
				var resp tareaResponse
				if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
					t.Fatalf("error decodificando respuesta: %v", err)
				}
				if resp.Titulo != tc.tituloEsperado || resp.Prioridad != tc.prioEsperada {
					t.Fatalf("obtuvo (%q, %d); esperaba (%q, %d)", resp.Titulo, resp.Prioridad, tc.tituloEsperado, tc.prioEsperada)
				}
				return
			}

			var errResp errorResponse
			if err := json.Unmarshal(rec.Body.Bytes(), &errResp); err != nil {
				t.Fatalf("error decodificando error JSON: %v", err)
			}
			if errResp.Error != tc.errorEsperado {
				t.Fatalf("error = %q; esperaba %q", errResp.Error, tc.errorEsperado)
			}
		})
	}
}

func TestHandlerListarEventos(t *testing.T) {
	t0 := time.Date(2026, 12, 27, 10, 0, 0, 0, time.UTC)
	ant := EstadoPendiente

	t.Run("retorna lista de eventos", func(t *testing.T) {
		fake := &servicioFake{
			tareas: map[int32]Tarea{
				1: {ID: 1, Titulo: "Con eventos", Estado: EstadoEnCurso, Prioridad: 2, CreadoEn: t0, ActualizadoEn: t0},
			},
			eventos: map[int32][]EventoTarea{
				1: {
					{
						ID:             10,
						TareaID:        1,
						EstadoAnterior: &ant,
						EstadoNuevo:    EstadoEnCurso,
						Motivo:         "iniciada",
						CreadoEn:       t0,
					},
				},
			},
		}

		router := NuevoHandler(fake).Routes()
		req := httptest.NewRequest(http.MethodGet, "/1/eventos", nil)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d; esperaba 200", rec.Code)
		}
		var resp []eventoTareaResponse
		if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
			t.Fatalf("error decodificando eventos: %v", err)
		}
		if len(resp) != 1 || resp[0].EstadoNuevo != EstadoEnCurso || resp[0].EstadoAnterior == nil || *resp[0].EstadoAnterior != EstadoPendiente {
			t.Fatalf("eventos inesperados: %+v", resp)
		}
	})

	t.Run("sin eventos retorna arreglo vacio y nunca null", func(t *testing.T) {
		fake := &servicioFake{
			tareas: map[int32]Tarea{
				1: {ID: 1, Titulo: "Sin eventos", Estado: EstadoPendiente, Prioridad: 2, CreadoEn: t0, ActualizadoEn: t0},
			},
			eventos: map[int32][]EventoTarea{},
		}

		router := NuevoHandler(fake).Routes()
		req := httptest.NewRequest(http.MethodGet, "/1/eventos", nil)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d; esperaba 200", rec.Code)
		}
		if strings.TrimSpace(rec.Body.String()) != "[]" {
			t.Fatalf("body = %q; esperaba \"[]\"", strings.TrimSpace(rec.Body.String()))
		}
	})

	t.Run("id invalido retorna 400", func(t *testing.T) {
		router := NuevoHandler(&servicioFake{}).Routes()
		req := httptest.NewRequest(http.MethodGet, "/0/eventos", nil)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("status = %d; esperaba 400", rec.Code)
		}
	})

	t.Run("tarea inexistente retorna 404", func(t *testing.T) {
		router := NuevoHandler(&servicioFake{tareas: map[int32]Tarea{}}).Routes()
		req := httptest.NewRequest(http.MethodGet, "/99/eventos", nil)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		if rec.Code != http.StatusNotFound {
			t.Fatalf("status = %d; esperaba 404", rec.Code)
		}
	})
}

func TestHandlerInterpretarTextoYVoz(t *testing.T) {
	t.Run("POST /interpretar valido retorna 200", func(t *testing.T) {
		router := NuevoHandler(&servicioFake{}).Routes()
		req := httptest.NewRequest(http.MethodPost, "/interpretar", bytes.NewBufferString(`{"texto":"Revisar backup urgente hoy"}`))
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d; esperaba 200 (%s)", rec.Code, rec.Body.String())
		}
		var b BorradorTarea
		if err := json.Unmarshal(rec.Body.Bytes(), &b); err != nil {
			t.Fatalf("error decodificando borrador: %v", err)
		}
		if b.Prioridad != 1 || b.Titulo != "Revisar backup" {
			t.Fatalf("borrador inesperado: %+v", b)
		}
	})

	t.Run("POST /interpretar texto vacio retorna 400", func(t *testing.T) {
		router := NuevoHandler(&servicioFake{}).Routes()
		req := httptest.NewRequest(http.MethodPost, "/interpretar", bytes.NewBufferString(`{"texto":"   "}`))
		req.Header.Set("Content-Type", "application/json")
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("status = %d; esperaba 400", rec.Code)
		}
	})

	t.Run("POST /voz valido retorna 200", func(t *testing.T) {
		var body bytes.Buffer
		w := multipart.NewWriter(&body)
		part, err := w.CreateFormFile("audio", "nota.wav")
		if err != nil {
			t.Fatalf("error creando form file: %v", err)
		}
		_, _ = part.Write([]byte("RIFF....WAVEfmt "))
		_ = w.Close()

		router := NuevoHandler(&servicioFake{}).Routes()
		req := httptest.NewRequest(http.MethodPost, "/voz", &body)
		req.Header.Set("Content-Type", w.FormDataContentType())
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d; esperaba 200 (%s)", rec.Code, rec.Body.String())
		}
		var b BorradorTarea
		if err := json.Unmarshal(rec.Body.Bytes(), &b); err != nil {
			t.Fatalf("error decodificando borrador: %v", err)
		}
		if b.Prioridad != 2 || b.Titulo != "Preparar demo" {
			t.Fatalf("borrador inesperado: %+v", b)
		}
	})

	t.Run("POST /voz formato no soportado retorna 400", func(t *testing.T) {
		var body bytes.Buffer
		w := multipart.NewWriter(&body)
		part, _ := w.CreateFormFile("audio", "documento.pdf")
		_, _ = part.Write([]byte("%PDF-1.4"))
		_ = w.Close()

		router := NuevoHandler(&servicioFake{}).Routes()
		req := httptest.NewRequest(http.MethodPost, "/voz", &body)
		req.Header.Set("Content-Type", w.FormDataContentType())
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)

		if rec.Code != http.StatusBadRequest {
			t.Fatalf("status = %d; esperaba 400", rec.Code)
		}
	})

	t.Run("POST /voz sin WHISPER_CMD retorna 503", func(t *testing.T) {
		var body bytes.Buffer
		w := multipart.NewWriter(&body)
		part, _ := w.CreateFormFile("audio", "nota.wav")
		_, _ = part.Write([]byte("RIFF....WAVE"))
		_ = w.Close()

		router := NuevoHandler(&servicioFake{err: ErrTranscriptorNoConfigurado}).Routes()
		req := httptest.NewRequest(http.MethodPost, "/voz", &body)
		req.Header.Set("Content-Type", w.FormDataContentType())
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)

		if rec.Code != http.StatusServiceUnavailable {
			t.Fatalf("status = %d; esperaba 503", rec.Code)
		}
	})
}

func TestHandlerVistaHoyYSesionesFoco(t *testing.T) {
	hoy := time.Date(2026, 12, 27, 18, 0, 0, 0, time.UTC)
	ayer := time.Date(2026, 12, 26, 18, 0, 0, 0, time.UTC)

	fake := &servicioFake{
		tareas: map[int32]Tarea{
			1: {ID: 1, Titulo: "Atrasada", Estado: EstadoPendiente, Prioridad: 1, VenceEn: &ayer},
			2: {ID: 2, Titulo: "Para hoy", Estado: EstadoEnCurso, Prioridad: 2, VenceEn: &hoy},
		},
		sesiones: map[int32][]SesionFoco{},
	}
	router := NuevoHandler(fake).Routes()

	t.Run("GET /hoy clasifica vencidas y hoy", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodGet, "/hoy", nil)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)

		if rec.Code != http.StatusOK {
			t.Fatalf("status = %d; esperaba 200", rec.Code)
		}
		var resp vistaHoyResponse
		if err := json.Unmarshal(rec.Body.Bytes(), &resp); err != nil {
			t.Fatalf("error decodificando /hoy: %v", err)
		}
		if len(resp.Vencidas) != 1 || len(resp.Hoy) != 1 {
			t.Fatalf("respuesta /hoy inesperada: %+v", resp)
		}
	})

	t.Run("POST y GET sesiones-foco", func(t *testing.T) {
		reqPost := httptest.NewRequest(http.MethodPost, "/1/sesiones-foco", bytes.NewBufferString(`{"duracion_seg":1500,"completada":true}`))
		reqPost.Header.Set("Content-Type", "application/json")
		recPost := httptest.NewRecorder()
		router.ServeHTTP(recPost, reqPost)

		if recPost.Code != http.StatusCreated {
			t.Fatalf("POST sesiones-foco status = %d; esperaba 201 (%s)", recPost.Code, recPost.Body.String())
		}

		reqBad := httptest.NewRequest(http.MethodPost, "/1/sesiones-foco", bytes.NewBufferString(`{"duracion_seg":0}`))
		reqBad.Header.Set("Content-Type", "application/json")
		recBad := httptest.NewRecorder()
		router.ServeHTTP(recBad, reqBad)
		if recBad.Code != http.StatusBadRequest {
			t.Fatalf("POST duracion 0 status = %d; esperaba 400", recBad.Code)
		}

		reqGet := httptest.NewRequest(http.MethodGet, "/1/sesiones-foco", nil)
		recGet := httptest.NewRecorder()
		router.ServeHTTP(recGet, reqGet)
		if recGet.Code != http.StatusOK {
			t.Fatalf("GET sesiones-foco status = %d; esperaba 200", recGet.Code)
		}
		var sesiones []SesionFoco
		if err := json.Unmarshal(recGet.Body.Bytes(), &sesiones); err != nil {
			t.Fatalf("error decodificando sesiones: %v", err)
		}
		if len(sesiones) != 1 || sesiones[0].DuracionSeg != 1500 {
			t.Fatalf("sesiones inesperadas: %+v", sesiones)
		}
	})
}

func TestHandlerEliminar(t *testing.T) {
	fake := &servicioFake{
		tareas: map[int32]Tarea{
			1: {ID: 1, Titulo: "Temporal", Estado: EstadoPendiente, Prioridad: 3},
		},
	}
	router := NuevoHandler(fake).Routes()

	t.Run("DELETE existente retorna 204", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodDelete, "/1", nil)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		if rec.Code != http.StatusNoContent {
			t.Fatalf("status = %d; esperaba 204", rec.Code)
		}
	})

	t.Run("DELETE inexistente retorna 404", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodDelete, "/1", nil)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		if rec.Code != http.StatusNotFound {
			t.Fatalf("status = %d; esperaba 404", rec.Code)
		}
	})

	t.Run("DELETE id invalido retorna 400", func(t *testing.T) {
		req := httptest.NewRequest(http.MethodDelete, "/abc", nil)
		rec := httptest.NewRecorder()
		router.ServeHTTP(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Fatalf("status = %d; esperaba 400", rec.Code)
		}
	})
}
