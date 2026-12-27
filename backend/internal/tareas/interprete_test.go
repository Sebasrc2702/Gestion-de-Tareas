package tareas

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestInterpretarTexto(t *testing.T) {
	ahora := time.Date(2026, 12, 27, 10, 0, 0, 0, time.UTC)
	proyectos := []ProyectoRef{
		{ID: 1, Nombre: "Backend API"},
		{ID: 2, Nombre: "App Flutter"},
	}
	etiquetas := []EtiquetaRef{
		{ID: 10, Nombre: "bug"},
		{ID: 11, Nombre: "ux"},
		{ID: 12, Nombre: "deploy"},
	}

	t.Run("detecta prioridad critica, manana, proyecto y hashtags", func(t *testing.T) {
		borrador, err := InterpretarTexto(
			"Corregir login para mañana urgente en proyecto Backend API #bug #deploy",
			ahora,
			proyectos,
			etiquetas,
		)
		if err != nil {
			t.Fatalf("error inesperado: %v", err)
		}
		if borrador.Titulo != "Corregir login" {
			t.Fatalf("titulo = %q; esperaba %q", borrador.Titulo, "Corregir login")
		}
		if borrador.Prioridad != 1 {
			t.Fatalf("prioridad = %d; esperaba 1", borrador.Prioridad)
		}
		if borrador.VenceEn == nil || borrador.VenceEn.Day() != 28 {
			t.Fatalf("vence_en = %v; esperaba día 28", borrador.VenceEn)
		}
		if borrador.ProyectoID == nil || *borrador.ProyectoID != 1 {
			t.Fatalf("proyecto_id = %v; esperaba 1", borrador.ProyectoID)
		}
		if len(borrador.EtiquetaIDs) != 2 || borrador.EtiquetaIDs[0] != 10 || borrador.EtiquetaIDs[1] != 12 {
			t.Fatalf("etiqueta_ids = %v; esperaba [10 12]", borrador.EtiquetaIDs)
		}
	})

	t.Run("detecta fecha ISO, prioridad backlog y descripcion multilinea", func(t *testing.T) {
		borrador, err := InterpretarTexto(
			"Investigar animaciones 2027-01-15 backlog #ux\nRevisar rendimiento en Linux",
			ahora,
			proyectos,
			etiquetas,
		)
		if err != nil {
			t.Fatalf("error inesperado: %v", err)
		}
		if borrador.Prioridad != 5 {
			t.Fatalf("prioridad = %d; esperaba 5", borrador.Prioridad)
		}
		if borrador.VenceEn == nil || borrador.VenceEn.Format("2006-01-02") != "2027-01-15" {
			t.Fatalf("vence_en = %v; esperaba 2027-01-15", borrador.VenceEn)
		}
		if borrador.Descripcion != "Revisar rendimiento en Linux" {
			t.Fatalf("descripcion = %q", borrador.Descripcion)
		}
		if len(borrador.EtiquetaIDs) != 1 || borrador.EtiquetaIDs[0] != 11 {
			t.Fatalf("etiqueta_ids = %v; esperaba [11]", borrador.EtiquetaIDs)
		}
	})

	t.Run("prioridad por defecto es P3 y hoy asigna fecha de hoy", func(t *testing.T) {
		borrador, err := InterpretarTexto("Enviar reporte hoy", ahora, proyectos, etiquetas)
		if err != nil {
			t.Fatalf("error inesperado: %v", err)
		}
		if borrador.Prioridad != 3 {
			t.Fatalf("prioridad = %d; esperaba 3", borrador.Prioridad)
		}
		if borrador.VenceEn == nil || borrador.VenceEn.Day() != 27 {
			t.Fatalf("vence_en = %v; esperaba día 27", borrador.VenceEn)
		}
	})

	t.Run("texto vacio retorna ErrTextoVacio", func(t *testing.T) {
		_, err := InterpretarTexto("   \n  ", ahora, proyectos, etiquetas)
		if !errors.Is(err, ErrTextoVacio) {
			t.Fatalf("err = %v; esperaba ErrTextoVacio", err)
		}
	})
}

func TestTranscriptorCLISinMotor(t *testing.T) {
	t.Run("comando vacio retorna ErrTranscriptorNoConfigurado", func(t *testing.T) {
		tr := NuevoTranscriptorCLI("")
		_, err := tr.Transcribir(context.Background(), "/tmp/audio.wav")
		if !errors.Is(err, ErrTranscriptorNoConfigurado) {
			t.Fatalf("err = %v; esperaba ErrTranscriptorNoConfigurado", err)
		}
	})

	t.Run("binario inexistente retorna ErrTranscriptorNoConfigurado", func(t *testing.T) {
		tr := NuevoTranscriptorCLI("whisper_inexistente_xyz_123 {file}")
		_, err := tr.Transcribir(context.Background(), "/tmp/audio.wav")
		if !errors.Is(err, ErrTranscriptorNoConfigurado) {
			t.Fatalf("err = %v; esperaba ErrTranscriptorNoConfigurado", err)
		}
	})

	t.Run("script que reporta falta de motor whisper retorna ErrTranscriptorNoConfigurado", func(t *testing.T) {
		dir := t.TempDir()
		script := filepath.Join(dir, "transcribir.sh")
		contenido := "#!/usr/bin/env bash\necho 'no hay motor de transcripcion instalado (whisper-cli o whisper)' >&2\nexit 1\n"
		if err := os.WriteFile(script, []byte(contenido), 0o755); err != nil {
			t.Fatalf("error creando script temporal: %v", err)
		}

		tr := NuevoTranscriptorCLI(script)
		_, err := tr.Transcribir(context.Background(), filepath.Join(dir, "audio.wav"))
		if !errors.Is(err, ErrTranscriptorNoConfigurado) {
			t.Fatalf("err = %v; esperaba ErrTranscriptorNoConfigurado", err)
		}
	})
}
