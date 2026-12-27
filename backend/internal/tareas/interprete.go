package tareas

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"
	"unicode/utf8"
)

var (
	ErrTextoVacio                = errors.New("el texto a interpretar no puede estar vacío")
	ErrTranscriptorNoConfigurado = errors.New("Transcripción de voz no disponible en este servidor; usá captura por texto o manual")
	ErrAudioInvalido             = errors.New("archivo de audio inválido o formato no soportado (usá .wav, .m4a, .ogg, .mp3, .webm o .flac)")
	ErrAudioMuyGrande            = errors.New("el archivo de audio supera el tamaño máximo permitido (15 MB)")
)

type ProyectoRef struct {
	ID     int32
	Nombre string
}

type EtiquetaRef struct {
	ID     int32
	Nombre string
}

type BorradorTarea struct {
	TextoOriginal string     `json:"texto_original"`
	Titulo        string     `json:"titulo"`
	Descripcion   string     `json:"descripcion"`
	Prioridad     int        `json:"prioridad"`
	VenceEn       *time.Time `json:"vence_en"`
	ProyectoID    *int32     `json:"proyecto_id"`
	EtiquetaIDs   []int32    `json:"etiqueta_ids"`
}

type Transcriptor interface {
	Transcribir(ctx context.Context, rutaAudio string) (string, error)
}

type TranscriptorCLI struct {
	Comando string
}

func NuevoTranscriptorCLI(comando string) *TranscriptorCLI {
	return &TranscriptorCLI{Comando: strings.TrimSpace(comando)}
}

func (t *TranscriptorCLI) Transcribir(ctx context.Context, rutaAudio string) (string, error) {
	if t == nil || strings.TrimSpace(t.Comando) == "" {
		return "", ErrTranscriptorNoConfigurado
	}

	partes := strings.Fields(t.Comando)
	if len(partes) == 0 {
		return "", ErrTranscriptorNoConfigurado
	}

	reemplazo := false
	args := make([]string, 0, len(partes))
	for _, p := range partes[1:] {
		if strings.Contains(p, "{file}") {
			args = append(args, strings.ReplaceAll(p, "{file}", rutaAudio))
			reemplazo = true
		} else {
			args = append(args, p)
		}
	}
	if !reemplazo {
		args = append(args, rutaAudio)
	}

	if _, err := exec.LookPath(partes[0]); err != nil {
		return "", ErrTranscriptorNoConfigurado
	}

	cmdCtx, cancel := context.WithTimeout(ctx, 60*time.Second)
	defer cancel()

	cmd := exec.CommandContext(cmdCtx, partes[0], args...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr

	if err := cmd.Run(); err != nil {
		if errors.Is(err, exec.ErrNotFound) || errors.Is(err, os.ErrNotExist) {
			return "", ErrTranscriptorNoConfigurado
		}
		var exitErr *exec.ExitError
		if errors.As(err, &exitErr) && exitErr.ExitCode() == 127 {
			return "", ErrTranscriptorNoConfigurado
		}
		errLower := strings.ToLower(stderr.String())
		if strings.Contains(errLower, "not found") ||
			strings.Contains(errLower, "no encontrado") ||
			strings.Contains(errLower, "no disponible") ||
			strings.Contains(errLower, "no hay motor") ||
			strings.Contains(errLower, "no instalado") ||
			strings.Contains(errLower, "no such file") ||
			strings.Contains(errLower, "missing") ||
			strings.Contains(errLower, "whisper-cli") ||
			strings.Contains(errLower, "whisper") {
			return "", ErrTranscriptorNoConfigurado
		}
		return "", fmt.Errorf("error ejecutando transcriptor (%s): %w: %s", partes[0], err, strings.TrimSpace(stderr.String()))
	}

	texto := strings.TrimSpace(stdout.String())
	if texto == "" {
		// Algunos CLI (como whisper) escriben un .txt junto al archivo de entrada.
		base := strings.TrimSuffix(rutaAudio, filepath.Ext(rutaAudio))
		if data, err := os.ReadFile(base + ".txt"); err == nil {
			defer func() { _ = os.Remove(base + ".txt") }()
			texto = strings.TrimSpace(string(data))
		}
	}

	if texto == "" {
		return "", ErrTextoVacio
	}
	return texto, nil
}

var (
	reHashtag      = regexp.MustCompile(`#([\p{L}\p{N}_-]+)`)
	reFechaISO     = regexp.MustCompile(`\b(\d{4})-(\d{2})-(\d{2})\b`)
	reFechaDMY     = regexp.MustCompile(`\b(\d{1,2})/(\d{1,2})/(\d{4})\b`)
	reEspacios     = regexp.MustCompile(`\s+`)
	rePrioridadReg = []struct {
		prioridad int
		re        *regexp.Regexp
	}{
		{1, regexp.MustCompile(`(?i)\b(?:prioridad\s+)?(?:p1|cr[ií]tica|urgente|bloqueante)\b`)},
		{2, regexp.MustCompile(`(?i)\b(?:prioridad\s+)?(?:p2|alta|importante)\b`)},
		{3, regexp.MustCompile(`(?i)\b(?:prioridad\s+)?(?:p3|media)\b`)},
		{4, regexp.MustCompile(`(?i)\b(?:prioridad\s+)?(?:p4|baja)\b`)},
		{5, regexp.MustCompile(`(?i)\b(?:prioridad\s+)?(?:p5|backlog|alg[uú]n\s+d[ií]a)\b`)},
	}
	rePasadoManana = regexp.MustCompile(`(?i)\b(?:para\s+)?pasado\s+ma[nñ]ana\b`)
	reManana       = regexp.MustCompile(`(?i)\b(?:para\s+)?ma[nñ]ana\b`)
	reHoy          = regexp.MustCompile(`(?i)\b(?:para\s+)?hoy\b`)
)

func InterpretarTexto(
	texto string,
	ahora time.Time,
	proyectos []ProyectoRef,
	etiquetas []EtiquetaRef,
) (BorradorTarea, error) {
	original := strings.TrimSpace(texto)
	if original == "" {
		return BorradorTarea{}, ErrTextoVacio
	}

	lineas := strings.Split(original, "\n")
	trabajo := strings.TrimSpace(lineas[0])
	descripcion := ""
	if len(lineas) > 1 {
		descripcion = strings.TrimSpace(strings.Join(lineas[1:], "\n"))
	}

	// 1. Etiquetas por #etiqueta
	etiquetasPorNombre := make(map[string]int32, len(etiquetas))
	for _, e := range etiquetas {
		etiquetasPorNombre[normalizarClave(e.Nombre)] = e.ID
	}
	vistas := make(map[int32]struct{})
	etiquetaIDs := make([]int32, 0)

	trabajo = reHashtag.ReplaceAllStringFunc(trabajo, func(match string) string {
		nombre := strings.TrimPrefix(match, "#")
		if id, ok := etiquetasPorNombre[normalizarClave(nombre)]; ok {
			if _, ya := vistas[id]; !ya {
				vistas[id] = struct{}{}
				etiquetaIDs = append(etiquetaIDs, id)
			}
			return " "
		}
		return match
	})

	// 2. Prioridad (P1..P5, default P3 Media)
	prioridad := prioridadPorDefecto
	for _, regla := range rePrioridadReg {
		if regla.re.MatchString(trabajo) {
			prioridad = regla.prioridad
			trabajo = regla.re.ReplaceAllString(trabajo, " ")
			break
		}
	}

	// 3. Fecha de vencimiento
	var venceEn *time.Time
	loc := ahora.Location()

	if m := reFechaISO.FindStringSubmatch(trabajo); len(m) == 4 {
		if t, err := time.ParseInLocation("2006-01-02", m[0], loc); err == nil {
			v := time.Date(t.Year(), t.Month(), t.Day(), 18, 0, 0, 0, loc)
			venceEn = &v
			trabajo = strings.Replace(trabajo, m[0], " ", 1)
		}
	} else if m := reFechaDMY.FindStringSubmatch(trabajo); len(m) == 4 {
		if t, err := time.ParseInLocation("2/1/2006", m[0], loc); err == nil {
			v := time.Date(t.Year(), t.Month(), t.Day(), 18, 0, 0, 0, loc)
			venceEn = &v
			trabajo = strings.Replace(trabajo, m[0], " ", 1)
		}
	} else if rePasadoManana.MatchString(trabajo) {
		base := ahora.AddDate(0, 0, 2)
		v := time.Date(base.Year(), base.Month(), base.Day(), 18, 0, 0, 0, loc)
		venceEn = &v
		trabajo = rePasadoManana.ReplaceAllString(trabajo, " ")
	} else if reManana.MatchString(trabajo) {
		base := ahora.AddDate(0, 0, 1)
		v := time.Date(base.Year(), base.Month(), base.Day(), 18, 0, 0, 0, loc)
		venceEn = &v
		trabajo = reManana.ReplaceAllString(trabajo, " ")
	} else if reHoy.MatchString(trabajo) {
		v := time.Date(ahora.Year(), ahora.Month(), ahora.Day(), 18, 0, 0, 0, loc)
		if v.Before(ahora) {
			v = time.Date(ahora.Year(), ahora.Month(), ahora.Day(), 23, 59, 0, 0, loc)
		}
		venceEn = &v
		trabajo = reHoy.ReplaceAllString(trabajo, " ")
	}

	// 4. Proyecto (match por nombre más largo primero)
	var proyectoID *int32
	if len(proyectos) > 0 {
		ordenados := append([]ProyectoRef(nil), proyectos...)
		sort.Slice(ordenados, func(i, j int) bool {
			return len(ordenados[i].Nombre) > len(ordenados[j].Nombre)
		})
		normTrabajo := normalizarClave(trabajo)
		for _, p := range ordenados {
			clave := normalizarClave(p.Nombre)
			if clave == "" {
				continue
			}
			reProy := regexp.MustCompile(`(?i)(?:\b(?:en\s+el\s+proyecto|en\s+proyecto|proyecto)\s+)?\b` + regexp.QuoteMeta(p.Nombre) + `\b`)
			if reProy.MatchString(trabajo) || strings.Contains(" "+normTrabajo+" ", " "+clave+" ") {
				id := p.ID
				proyectoID = &id
				reConPrefijo := regexp.MustCompile(`(?i)\b(?:en\s+el\s+proyecto|en\s+proyecto|proyecto)\s+` + regexp.QuoteMeta(p.Nombre) + `\b`)
				trabajo = reConPrefijo.ReplaceAllString(trabajo, " ")
				break
			}
		}
	}

	titulo := limpiarTitulo(trabajo)
	if titulo == "" {
		titulo = limpiarTitulo(lineas[0])
	}
	titulo = truncarRunas(titulo, MaxLongitudTitulo)

	return BorradorTarea{
		TextoOriginal: original,
		Titulo:        titulo,
		Descripcion:   descripcion,
		Prioridad:     prioridad,
		VenceEn:       venceEn,
		ProyectoID:    proyectoID,
		EtiquetaIDs:   etiquetaIDs,
	}, nil
}

func normalizarClave(s string) string {
	s = strings.ToLower(strings.TrimSpace(s))
	r := strings.NewReplacer(
		"á", "a", "é", "e", "í", "i", "ó", "o", "ú", "u", "ü", "u", "ñ", "n",
	)
	return r.Replace(s)
}

func limpiarTitulo(s string) string {
	s = reEspacios.ReplaceAllString(strings.TrimSpace(s), " ")
	s = strings.Trim(s, " ,.;:-")
	return strings.TrimSpace(s)
}

func truncarRunas(s string, max int) string {
	if utf8.RuneCountInString(s) <= max {
		return s
	}
	runes := []rune(s)
	return strings.TrimSpace(string(runes[:max]))
}
