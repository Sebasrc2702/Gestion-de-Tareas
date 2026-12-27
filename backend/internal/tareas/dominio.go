package tareas

import (
	"errors"
	"strings"
	"time"
	"unicode/utf8"
)

const (
	MaxLongitudTitulo = 160
	MinPrioridad      = 1
	MaxPrioridad      = 5
)

type Estado string

const (
	EstadoPendiente Estado = "pendiente"
	EstadoEnCurso   Estado = "en_curso"
	EstadoHecha     Estado = "hecha"
	EstadoArchivada Estado = "archivada"
)

func (e Estado) EsValido() bool {
	switch e {
	case EstadoPendiente, EstadoEnCurso, EstadoHecha, EstadoArchivada:
		return true
	default:
		return false
	}
}

type Recurrencia string

const (
	RecurrenciaDiaria  Recurrencia = "diaria"
	RecurrenciaSemanal Recurrencia = "semanal"
	RecurrenciaMensual Recurrencia = "mensual"
)

func (r Recurrencia) EsValida() bool {
	switch r {
	case RecurrenciaDiaria, RecurrenciaSemanal, RecurrenciaMensual:
		return true
	default:
		return false
	}
}

type Tarea struct {
	ID            int32
	Titulo        string
	Descripcion   string
	Estado        Estado
	Prioridad     int
	VenceEn       *time.Time
	CompletadaEn  *time.Time
	CreadoEn      time.Time
	ActualizadoEn time.Time
	ProyectoID    *int32
	Recurrencia   *Recurrencia
}

type SesionFoco struct {
	ID          int32     `json:"id"`
	TareaID     int32     `json:"tarea_id"`
	DuracionSeg int32     `json:"duracion_seg"`
	Completada  bool      `json:"completada"`
	CreadoEn    time.Time `json:"creado_en"`
}

type VistaHoy struct {
	Vencidas      []Tarea
	Hoy           []Tarea
	Proximos7Dias []Tarea
	SinFecha      []Tarea
}

var (
	ErrTituloInvalido       = errors.New("el título es obligatorio y debe tener como máximo 160 caracteres")
	ErrPrioridadInvalida    = errors.New("la prioridad debe estar entre 1 y 5")
	ErrEstadoInvalido       = errors.New("estado de tarea inválido")
	ErrTransicionInvalida   = errors.New("transición de estado no permitida")
	ErrRecurrenciaInvalida  = errors.New("recurrencia inválida (valores permitidos: diaria, semanal, mensual)")
	ErrDuracionFocoInvalida = errors.New("la duración de la sesión de foco debe ser mayor a 0 segundos")
)

func ValidarNuevaTarea(titulo string, prioridad int) error {
	limpio := strings.TrimSpace(titulo)
	longitud := utf8.RuneCountInString(limpio)
	if longitud == 0 || longitud > MaxLongitudTitulo {
		return ErrTituloInvalido
	}
	if prioridad < MinPrioridad || prioridad > MaxPrioridad {
		return ErrPrioridadInvalida
	}
	return nil
}

func PuedeTransicionar(actual, nuevo Estado) bool {
	switch actual {
	case EstadoPendiente:
		return nuevo == EstadoEnCurso || nuevo == EstadoHecha || nuevo == EstadoArchivada
	case EstadoEnCurso:
		return nuevo == EstadoPendiente || nuevo == EstadoHecha || nuevo == EstadoArchivada
	case EstadoHecha:
		return nuevo == EstadoEnCurso || nuevo == EstadoArchivada
	case EstadoArchivada:
		return nuevo == EstadoPendiente
	default:
		return false
	}
}

func AplicarCambioEstado(t *Tarea, nuevo Estado, ahora time.Time) error {
	if t == nil || !t.Estado.EsValido() || !nuevo.EsValido() {
		return ErrEstadoInvalido
	}
	if !PuedeTransicionar(t.Estado, nuevo) {
		return ErrTransicionInvalida
	}

	t.Estado = nuevo
	if nuevo == EstadoHecha {
		completada := ahora
		t.CompletadaEn = &completada
	} else {
		t.CompletadaEn = nil
	}
	t.ActualizadoEn = ahora

	return nil
}

func CalcularSiguienteVencimiento(venceEn *time.Time, r Recurrencia, ahora time.Time) *time.Time {
	base := ahora
	if venceEn != nil {
		base = *venceEn
	}

	var siguiente time.Time
	switch r {
	case RecurrenciaDiaria:
		siguiente = base.AddDate(0, 0, 1)
	case RecurrenciaSemanal:
		siguiente = base.AddDate(0, 0, 7)
	case RecurrenciaMensual:
		siguiente = base.AddDate(0, 1, 0)
	default:
		return nil
	}
	return &siguiente
}

func ClasificarVistaHoy(tareas []Tarea, ahora time.Time) VistaHoy {
	res := VistaHoy{
		Vencidas:      make([]Tarea, 0),
		Hoy:           make([]Tarea, 0),
		Proximos7Dias: make([]Tarea, 0),
		SinFecha:      make([]Tarea, 0),
	}

	loc := ahora.Location()
	inicioHoy := time.Date(ahora.Year(), ahora.Month(), ahora.Day(), 0, 0, 0, 0, loc)
	finHoy := inicioHoy.AddDate(0, 0, 1)
	fin7Dias := inicioHoy.AddDate(0, 0, 8)

	for _, t := range tareas {
		if t.VenceEn == nil {
			res.SinFecha = append(res.SinFecha, t)
			continue
		}
		v := t.VenceEn.In(loc)
		switch {
		case v.Before(inicioHoy):
			res.Vencidas = append(res.Vencidas, t)
		case v.Before(finHoy):
			res.Hoy = append(res.Hoy, t)
		case v.Before(fin7Dias):
			res.Proximos7Dias = append(res.Proximos7Dias, t)
		}
	}

	return res
}
