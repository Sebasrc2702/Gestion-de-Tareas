package tareas

import (
	"errors"
	"strings"
	"testing"
	"time"
)

func TestValidarNuevaTarea(t *testing.T) {
	casos := []struct {
		nombre    string
		titulo    string
		prioridad int
		esperado  error
	}{
		{
			nombre:    "valida con prioridad minima",
			titulo:    "Configurar CI",
			prioridad: 1,
			esperado:  nil,
		},
		{
			nombre:    "valida con prioridad media y espacios alrededor",
			titulo:    "  Revisar migraciones  ",
			prioridad: 3,
			esperado:  nil,
		},
		{
			nombre:    "valida con prioridad maxima y exactamente 160 caracteres unicode",
			titulo:    strings.Repeat("á", 160),
			prioridad: 5,
			esperado:  nil,
		},
		{
			nombre:    "titulo vacio",
			titulo:    "",
			prioridad: 2,
			esperado:  ErrTituloInvalido,
		},
		{
			nombre:    "titulo solo espacios",
			titulo:    "   \t\n  ",
			prioridad: 2,
			esperado:  ErrTituloInvalido,
		},
		{
			nombre:    "titulo mayor a 160 caracteres",
			titulo:    strings.Repeat("a", 161),
			prioridad: 2,
			esperado:  ErrTituloInvalido,
		},
		{
			nombre:    "prioridad menor a 1",
			titulo:    "Tarea valida",
			prioridad: 0,
			esperado:  ErrPrioridadInvalida,
		},
		{
			nombre:    "prioridad negativa",
			titulo:    "Tarea valida",
			prioridad: -2,
			esperado:  ErrPrioridadInvalida,
		},
		{
			nombre:    "prioridad mayor a 5",
			titulo:    "Tarea valida",
			prioridad: 6,
			esperado:  ErrPrioridadInvalida,
		},
	}

	for _, tc := range casos {
		t.Run(tc.nombre, func(t *testing.T) {
			err := ValidarNuevaTarea(tc.titulo, tc.prioridad)
			if !errors.Is(err, tc.esperado) {
				t.Fatalf("ValidarNuevaTarea(%q, %d) = %v; esperaba %v", tc.titulo, tc.prioridad, err, tc.esperado)
			}
		})
	}
}

func TestPuedeTransicionar(t *testing.T) {
	casos := []struct {
		nombre   string
		actual   Estado
		nuevo    Estado
		esperado bool
	}{
		// Transiciones permitidas
		{nombre: "pendiente a en_curso", actual: EstadoPendiente, nuevo: EstadoEnCurso, esperado: true},
		{nombre: "pendiente a hecha", actual: EstadoPendiente, nuevo: EstadoHecha, esperado: true},
		{nombre: "pendiente a archivada", actual: EstadoPendiente, nuevo: EstadoArchivada, esperado: true},
		{nombre: "en_curso a pendiente", actual: EstadoEnCurso, nuevo: EstadoPendiente, esperado: true},
		{nombre: "en_curso a hecha", actual: EstadoEnCurso, nuevo: EstadoHecha, esperado: true},
		{nombre: "en_curso a archivada", actual: EstadoEnCurso, nuevo: EstadoArchivada, esperado: true},
		{nombre: "hecha a en_curso", actual: EstadoHecha, nuevo: EstadoEnCurso, esperado: true},
		{nombre: "hecha a archivada", actual: EstadoHecha, nuevo: EstadoArchivada, esperado: true},
		{nombre: "archivada a pendiente", actual: EstadoArchivada, nuevo: EstadoPendiente, esperado: true},

		// Transiciones no permitidas
		{nombre: "pendiente a pendiente", actual: EstadoPendiente, nuevo: EstadoPendiente, esperado: false},
		{nombre: "en_curso a en_curso", actual: EstadoEnCurso, nuevo: EstadoEnCurso, esperado: false},
		{nombre: "hecha a hecha", actual: EstadoHecha, nuevo: EstadoHecha, esperado: false},
		{nombre: "archivada a archivada", actual: EstadoArchivada, nuevo: EstadoArchivada, esperado: false},
		{nombre: "hecha a pendiente", actual: EstadoHecha, nuevo: EstadoPendiente, esperado: false},
		{nombre: "archivada a en_curso", actual: EstadoArchivada, nuevo: EstadoEnCurso, esperado: false},
		{nombre: "archivada a hecha", actual: EstadoArchivada, nuevo: EstadoHecha, esperado: false},
		{nombre: "estado actual invalido", actual: Estado("desconocido"), nuevo: EstadoPendiente, esperado: false},
		{nombre: "estado nuevo invalido", actual: EstadoPendiente, nuevo: Estado("desconocido"), esperado: false},
	}

	for _, tc := range casos {
		t.Run(tc.nombre, func(t *testing.T) {
			got := PuedeTransicionar(tc.actual, tc.nuevo)
			if got != tc.esperado {
				t.Fatalf("PuedeTransicionar(%q, %q) = %v; esperaba %v", tc.actual, tc.nuevo, got, tc.esperado)
			}
		})
	}
}

func TestAplicarCambioEstado(t *testing.T) {
	t0 := time.Date(2026, 12, 27, 10, 0, 0, 0, time.UTC)
	t1 := time.Date(2026, 12, 27, 11, 30, 0, 0, time.UTC)

	casos := []struct {
		nombre               string
		estadoInicial        Estado
		completadaInicial    *time.Time
		estadoNuevo          Estado
		errEsperado          error
		estadoEsperado       Estado
		esperaCompletadaEn   *time.Time
		actualizadoEsperado  time.Time
	}{
		{
			nombre:              "pendiente a en_curso mantiene CompletadaEn nil",
			estadoInicial:       EstadoPendiente,
			completadaInicial:   nil,
			estadoNuevo:         EstadoEnCurso,
			errEsperado:         nil,
			estadoEsperado:      EstadoEnCurso,
			esperaCompletadaEn:  nil,
			actualizadoEsperado: t1,
		},
		{
			nombre:              "pendiente a hecha asigna CompletadaEn",
			estadoInicial:       EstadoPendiente,
			completadaInicial:   nil,
			estadoNuevo:         EstadoHecha,
			errEsperado:         nil,
			estadoEsperado:      EstadoHecha,
			esperaCompletadaEn:  &t1,
			actualizadoEsperado: t1,
		},
		{
			nombre:              "en_curso a hecha asigna CompletadaEn",
			estadoInicial:       EstadoEnCurso,
			completadaInicial:   nil,
			estadoNuevo:         EstadoHecha,
			errEsperado:         nil,
			estadoEsperado:      EstadoHecha,
			esperaCompletadaEn:  &t1,
			actualizadoEsperado: t1,
		},
		{
			nombre:              "hecha a en_curso limpia CompletadaEn",
			estadoInicial:       EstadoHecha,
			completadaInicial:   &t0,
			estadoNuevo:         EstadoEnCurso,
			errEsperado:         nil,
			estadoEsperado:      EstadoEnCurso,
			esperaCompletadaEn:  nil,
			actualizadoEsperado: t1,
		},
		{
			nombre:              "hecha a archivada limpia CompletadaEn",
			estadoInicial:       EstadoHecha,
			completadaInicial:   &t0,
			estadoNuevo:         EstadoArchivada,
			errEsperado:         nil,
			estadoEsperado:      EstadoArchivada,
			esperaCompletadaEn:  nil,
			actualizadoEsperado: t1,
		},
		{
			nombre:              "archivada a pendiente mantiene CompletadaEn nil",
			estadoInicial:       EstadoArchivada,
			completadaInicial:   nil,
			estadoNuevo:         EstadoPendiente,
			errEsperado:         nil,
			estadoEsperado:      EstadoPendiente,
			esperaCompletadaEn:  nil,
			actualizadoEsperado: t1,
		},
		{
			nombre:              "transicion prohibida hecha a pendiente no muta la tarea",
			estadoInicial:       EstadoHecha,
			completadaInicial:   &t0,
			estadoNuevo:         EstadoPendiente,
			errEsperado:         ErrTransicionInvalida,
			estadoEsperado:      EstadoHecha,
			esperaCompletadaEn:  &t0,
			actualizadoEsperado: t0,
		},
		{
			nombre:              "transicion prohibida archivada a hecha no muta la tarea",
			estadoInicial:       EstadoArchivada,
			completadaInicial:   nil,
			estadoNuevo:         EstadoHecha,
			errEsperado:         ErrTransicionInvalida,
			estadoEsperado:      EstadoArchivada,
			esperaCompletadaEn:  nil,
			actualizadoEsperado: t0,
		},
		{
			nombre:              "estado nuevo invalido retorna ErrEstadoInvalido",
			estadoInicial:       EstadoPendiente,
			completadaInicial:   nil,
			estadoNuevo:         Estado("invalido"),
			errEsperado:         ErrEstadoInvalido,
			estadoEsperado:      EstadoPendiente,
			esperaCompletadaEn:  nil,
			actualizadoEsperado: t0,
		},
		{
			nombre:              "estado actual invalido retorna ErrEstadoInvalido",
			estadoInicial:       Estado("invalido"),
			completadaInicial:   nil,
			estadoNuevo:         EstadoEnCurso,
			errEsperado:         ErrEstadoInvalido,
			estadoEsperado:      Estado("invalido"),
			esperaCompletadaEn:  nil,
			actualizadoEsperado: t0,
		},
	}

	for _, tc := range casos {
		t.Run(tc.nombre, func(t *testing.T) {
			var completadaCopia *time.Time
			if tc.completadaInicial != nil {
				c := *tc.completadaInicial
				completadaCopia = &c
			}

			tarea := &Tarea{
				ID:            1,
				Titulo:        "Tarea de prueba",
				Estado:        tc.estadoInicial,
				Prioridad:     2,
				CompletadaEn:  completadaCopia,
				CreadoEn:      t0,
				ActualizadoEn: t0,
			}

			err := AplicarCambioEstado(tarea, tc.estadoNuevo, t1)
			if !errors.Is(err, tc.errEsperado) {
				t.Fatalf("AplicarCambioEstado() error = %v; esperaba %v", err, tc.errEsperado)
			}
			if tarea.Estado != tc.estadoEsperado {
				t.Fatalf("Estado = %q; esperaba %q", tarea.Estado, tc.estadoEsperado)
			}
			if tc.esperaCompletadaEn == nil {
				if tarea.CompletadaEn != nil {
					t.Fatalf("CompletadaEn = %v; esperaba nil", *tarea.CompletadaEn)
				}
			} else {
				if tarea.CompletadaEn == nil || !tarea.CompletadaEn.Equal(*tc.esperaCompletadaEn) {
					t.Fatalf("CompletadaEn = %v; esperaba %v", tarea.CompletadaEn, *tc.esperaCompletadaEn)
				}
			}
			if !tarea.ActualizadoEn.Equal(tc.actualizadoEsperado) {
				t.Fatalf("ActualizadoEn = %v; esperaba %v", tarea.ActualizadoEn, tc.actualizadoEsperado)
			}
		})
	}

	t.Run("tarea nil retorna ErrEstadoInvalido", func(t *testing.T) {
		if err := AplicarCambioEstado(nil, EstadoEnCurso, t1); !errors.Is(err, ErrEstadoInvalido) {
			t.Fatalf("AplicarCambioEstado(nil, ...) = %v; esperaba %v", err, ErrEstadoInvalido)
		}
	})
}

func TestCalcularSiguienteVencimiento(t *testing.T) {
	base := time.Date(2026, 12, 27, 18, 0, 0, 0, time.UTC)

	casos := []struct {
		nombre      string
		venceEn     *time.Time
		recurrencia Recurrencia
		esperado    time.Time
	}{
		{
			nombre:      "diaria suma 1 dia",
			venceEn:     &base,
			recurrencia: RecurrenciaDiaria,
			esperado:    time.Date(2026, 12, 28, 18, 0, 0, 0, time.UTC),
		},
		{
			nombre:      "semanal suma 7 dias",
			venceEn:     &base,
			recurrencia: RecurrenciaSemanal,
			esperado:    time.Date(2027, 1, 3, 18, 0, 0, 0, time.UTC),
		},
		{
			nombre:      "mensual suma 1 mes",
			venceEn:     &base,
			recurrencia: RecurrenciaMensual,
			esperado:    time.Date(2027, 1, 27, 18, 0, 0, 0, time.UTC),
		},
		{
			nombre:      "sin vence_en usa ahora como base",
			venceEn:     nil,
			recurrencia: RecurrenciaDiaria,
			esperado:    time.Date(2026, 12, 28, 18, 0, 0, 0, time.UTC),
		},
	}

	for _, tc := range casos {
		t.Run(tc.nombre, func(t *testing.T) {
			got := CalcularSiguienteVencimiento(tc.venceEn, tc.recurrencia, base)
			if got == nil || !got.Equal(tc.esperado) {
				t.Fatalf("CalcularSiguienteVencimiento() = %v; esperaba %v", got, tc.esperado)
			}
		})
	}
}

func TestClasificarVistaHoy(t *testing.T) {
	ahora := time.Date(2026, 12, 27, 12, 0, 0, 0, time.UTC)
	ayer := time.Date(2026, 12, 26, 18, 0, 0, 0, time.UTC)
	hoy := time.Date(2026, 12, 27, 18, 0, 0, 0, time.UTC)
	en3Dias := time.Date(2026, 12, 30, 18, 0, 0, 0, time.UTC)
	en20Dias := time.Date(2027, 1, 16, 18, 0, 0, 0, time.UTC)

	vista := ClasificarVistaHoy([]Tarea{
		{ID: 1, Titulo: "Vencida", VenceEn: &ayer},
		{ID: 2, Titulo: "Hoy", VenceEn: &hoy},
		{ID: 3, Titulo: "Proxima", VenceEn: &en3Dias},
		{ID: 4, Titulo: "Lejana", VenceEn: &en20Dias},
		{ID: 5, Titulo: "Sin fecha", VenceEn: nil},
	}, ahora)

	if len(vista.Vencidas) != 1 || vista.Vencidas[0].ID != 1 {
		t.Fatalf("vencidas = %+v; esperaba [1]", vista.Vencidas)
	}
	if len(vista.Hoy) != 1 || vista.Hoy[0].ID != 2 {
		t.Fatalf("hoy = %+v; esperaba [2]", vista.Hoy)
	}
	if len(vista.Proximos7Dias) != 1 || vista.Proximos7Dias[0].ID != 3 {
		t.Fatalf("proximos_7_dias = %+v; esperaba [3]", vista.Proximos7Dias)
	}
	if len(vista.SinFecha) != 1 || vista.SinFecha[0].ID != 5 {
		t.Fatalf("sin_fecha = %+v; esperaba [5]", vista.SinFecha)
	}
}
