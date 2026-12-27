import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;

import '../../../theme/app_theme.dart';
import '../data/tareas_api.dart';
import '../models/tarea.dart';

enum _VistaTareas { hoy, lista, kanban }

class TareasPage extends StatefulWidget {
  const TareasPage({super.key, this.api});

  final TareasApi? api;

  @override
  State<TareasPage> createState() => _TareasPageState();
}

class _TareasPageState extends State<TareasPage> {
  static const _coloresDisponibles = [
    '#3FB950',
    '#D29922',
    '#F85149',
    '#8B949E',
    '#A371F7',
    '#E6EDF3',
  ];

  final _scaffoldKey = GlobalKey<ScaffoldState>();
  final _inspectorScrollController = ScrollController();
  late final TareasApi _api;
  late final bool _ownsApi;

  final _busquedaController = TextEditingController();
  final _editTituloController = TextEditingController();
  final _editDescripcionController = TextEditingController();
  final _nuevaSubtareaController = TextEditingController();

  _VistaTareas _vista = _VistaTareas.lista;
  EstadoTarea _estadoSeleccionado = EstadoTarea.pendiente;
  int? _proyectoFiltroId;
  String _terminoBusqueda = '';

  Map<EstadoTarea, List<Tarea>> _tareasPorEstado = {
    for (final e in EstadoTarea.values) e: const [],
  };
  Map<int, List<Subtarea>> _subtareasPorTarea = {};
  VistaHoy _vistaHoy = const VistaHoy();
  List<Proyecto> _proyectos = const [];
  List<Etiqueta> _etiquetas = const [];

  bool _cargando = false;
  String? _error;

  // Estado del inspector lateral derecho
  Tarea? _tareaSeleccionada;
  int _editPrioridad = PrioridadInfo.porDefecto;
  int? _editProyectoId;
  RecurrenciaTarea? _editRecurrencia;
  bool _guardandoDetalle = false;

  bool _cargandoDetalleExtra = false;
  List<EventoTarea> _eventosDetalle = const [];
  List<Etiqueta> _etiquetasDetalle = const [];
  List<Subtarea> _subtareasDetalle = const [];
  List<SesionFoco> _sesionesFocoDetalle = const [];
  String? _errorEventos;

  // Temporizador Pomodoro (25m foco / 5m pausa) + Focus Mode
  // - 25m Foco / 5m Pausa: cambia la duración objetivo y reinicia el reloj sin registrar sesión.
  // - Iniciar / Pausar: inicia o pausa la cuenta regresiva; al llegar a 00:00 en foco guarda 25m en el backend.
  // - Reiniciar: detiene y vuelve al tiempo inicial del modo activo sin registrar sesión.
  // - Registrar: guarda en POST /api/v1/tareas/{id}/sesiones-foco el tiempo transcurrido (o 25m completos si estaba en 25:00) y recarga el acumulado desde el backend.
  static const _duracionFocoSeg = 25 * 60;
  static const _duracionDescansoSeg = 5 * 60;
  Timer? _pomodoroTimer;
  bool _pomodoroEnFoco = true;
  bool _pomodoroCorriendo = false;
  bool _registrandoFoco = false;
  bool _modoEnfoqueAtenuado = true;
  int _pomodoroRestanteSeg = _duracionFocoSeg;
  int? _pomodoroTareaId;

  bool get _enModoEnfoque => _pomodoroCorriendo && _modoEnfoqueAtenuado;

  @override
  void initState() {
    super.initState();
    _ownsApi = widget.api == null;
    _api = widget.api ?? TareasApi();
    _cargarTodo();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _verificarOnboardingInicial();
    });
  }

  File _archivoFlagOnboarding() {
    final home = Platform.environment['HOME'];
    if (home != null && home.isNotEmpty) {
      return File('$home/.config/gestion_tareas_app/onboarding_v1.done');
    }
    return File('${Directory.systemTemp.path}/gestion_tareas_onboarding_v1.done');
  }

  Future<void> _verificarOnboardingInicial() async {
    try {
      final flag = _archivoFlagOnboarding();
      if (!flag.existsSync() && mounted) {
        await _mostrarTutorialBienvenida(marcarCompletado: true);
      }
    } catch (_) {
      // Si el sistema de archivos no está disponible, no bloquea el inicio.
    }
  }

  Future<void> _marcarOnboardingCompletado() async {
    try {
      final flag = _archivoFlagOnboarding();
      await flag.parent.create(recursive: true);
      await flag.writeAsString(DateTime.now().toUtc().toIso8601String());
    } catch (_) {}
  }

  Future<void> _mostrarTutorialBienvenida({
    bool marcarCompletado = false,
  }) async {
    await showDialog<void>(
      context: context,
      barrierColor: AppTokens.scrim,
      builder: (_) => const _OnboardingDialog(),
    );
    if (marcarCompletado) {
      await _marcarOnboardingCompletado();
    }
  }

  @override
  void dispose() {
    _pomodoroTimer?.cancel();
    _inspectorScrollController.dispose();
    _busquedaController.dispose();
    _editTituloController.dispose();
    _editDescripcionController.dispose();
    _nuevaSubtareaController.dispose();
    if (_ownsApi) {
      _api.dispose();
    }
    super.dispose();
  }

  Future<void> _cargarTodo() async {
    setState(() {
      _cargando = true;
      _error = null;
    });

    try {
      final estados = EstadoTarea.values;
      final resultados = await Future.wait<dynamic>([
        for (final estado in estados)
          _api.listarPorEstado(estado, proyectoId: _proyectoFiltroId),
        _api.listarProyectos(),
        _api.listarEtiquetas(),
        _api.obtenerVistaHoy(proyectoId: _proyectoFiltroId),
      ]);
      if (!mounted) return;

      final nuevoMapa = <EstadoTarea, List<Tarea>>{
        for (var i = 0; i < estados.length; i++)
          estados[i]: resultados[i] as List<Tarea>,
      };
      final proyectos = resultados[estados.length] as List<Proyecto>;
      final etiquetas = resultados[estados.length + 1] as List<Etiqueta>;
      final vistaHoy = resultados[estados.length + 2] as VistaHoy;

      final todasLasTareas = <Tarea>[
        for (final lista in nuevoMapa.values) ...lista,
      ];
      final nuevoSubtareasMapa = <int, List<Subtarea>>{};
      if (todasLasTareas.isNotEmpty) {
        final subs = await Future.wait(
          todasLasTareas.map(
            (t) => _api
                .listarSubtareas(t.id)
                .catchError((_) => const <Subtarea>[]),
          ),
        );
        if (!mounted) return;
        for (var i = 0; i < todasLasTareas.length; i++) {
          nuevoSubtareasMapa[todasLasTareas[i].id] = subs[i];
        }
      }

      Tarea? seleccionadaActualizada;
      if (_tareaSeleccionada != null) {
        final idBuscado = _tareaSeleccionada!.id;
        for (final t in todasLasTareas) {
          if (t.id == idBuscado) {
            seleccionadaActualizada = t;
            break;
          }
        }
      }

      final anchoActual = MediaQuery.maybeSizeOf(context)?.width ?? 0;
      Tarea? autoSeleccion;
      if (_tareaSeleccionada == null &&
          anchoActual >= AppTokens.breakpointWide &&
          todasLasTareas.isNotEmpty) {
        final candidatas = _vista == _VistaTareas.hoy
            ? [
                ...vistaHoy.vencidas,
                ...vistaHoy.hoy,
                ...vistaHoy.proximos7Dias,
                ...vistaHoy.sinFecha,
              ]
            : (nuevoMapa[_estadoSeleccionado] ?? const <Tarea>[]);
        autoSeleccion =
            candidatas.isNotEmpty ? candidatas.first : todasLasTareas.first;
      }

      setState(() {
        _tareasPorEstado = nuevoMapa;
        _subtareasPorTarea = nuevoSubtareasMapa;
        _proyectos = proyectos;
        _etiquetas = etiquetas;
        _vistaHoy = vistaHoy;
        if (_tareaSeleccionada != null) {
          _tareaSeleccionada = seleccionadaActualizada;
          if (seleccionadaActualizada != null) {
            _editProyectoId = seleccionadaActualizada.proyectoId;
            _editRecurrencia = seleccionadaActualizada.recurrencia;
            _subtareasDetalle =
                nuevoSubtareasMapa[seleccionadaActualizada.id] ??
                    _subtareasDetalle;
          }
        }
      });

      if (autoSeleccion != null && mounted) {
        await _seleccionarTarea(autoSeleccion);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = _formatearError(e);
      });
    } finally {
      if (mounted) {
        setState(() {
          _cargando = false;
        });
      }
    }
  }

  Future<void> _seleccionarTarea(Tarea tarea) async {
    setState(() {
      _tareaSeleccionada = tarea;
      _editTituloController.text = tarea.titulo;
      _editDescripcionController.text = tarea.descripcion;
      _editPrioridad = tarea.prioridad;
      _editProyectoId = tarea.proyectoId;
      _editRecurrencia = tarea.recurrencia;
      _eventosDetalle = const [];
      _etiquetasDetalle = const [];
      _subtareasDetalle = _subtareasPorTarea[tarea.id] ?? const [];
      _sesionesFocoDetalle = const [];
      _errorEventos = null;
      _nuevaSubtareaController.clear();
    });
    if (_inspectorScrollController.hasClients) {
      _inspectorScrollController.jumpTo(0);
    }
    await _cargarDetalleExtra(tarea.id);
  }

  void _cerrarDetalle() {
    setState(() {
      _tareaSeleccionada = null;
      _eventosDetalle = const [];
      _etiquetasDetalle = const [];
      _subtareasDetalle = const [];
      _sesionesFocoDetalle = const [];
      _errorEventos = null;
    });
  }

  Future<void> _cargarDetalleExtra(int tareaId) async {
    setState(() {
      _cargandoDetalleExtra = true;
      _errorEventos = null;
    });

    try {
      final results = await Future.wait<dynamic>([
        _api.listarEventos(tareaId),
        _api.listarEtiquetasDeTarea(tareaId),
        _api.listarSubtareas(tareaId),
        _api.listarSesionesFoco(tareaId),
      ]);
      if (!mounted || _tareaSeleccionada?.id != tareaId) return;
      final subs = results[2] as List<Subtarea>;
      setState(() {
        _eventosDetalle = results[0] as List<EventoTarea>;
        _etiquetasDetalle = results[1] as List<Etiqueta>;
        _subtareasDetalle = subs;
        _subtareasPorTarea[tareaId] = subs;
        _sesionesFocoDetalle = results[3] as List<SesionFoco>;
      });
    } catch (e) {
      if (!mounted || _tareaSeleccionada?.id != tareaId) return;
      setState(() {
        _errorEventos = _formatearError(e);
      });
    } finally {
      if (mounted && _tareaSeleccionada?.id == tareaId) {
        setState(() {
          _cargandoDetalleExtra = false;
        });
      }
    }
  }

  Future<void> _guardarDetalle() async {
    final tarea = _tareaSeleccionada;
    if (tarea == null) return;

    final titulo = _editTituloController.text.trim();
    if (titulo.isEmpty) {
      _mostrarMensaje('Ingresa un título válido.', esError: true);
      return;
    }

    setState(() => _guardandoDetalle = true);
    try {
      final actualizada = await _api.actualizar(
        id: tarea.id,
        titulo: titulo,
        descripcion: _editDescripcionController.text.trim(),
        prioridad: _editPrioridad,
        venceEn: tarea.venceEn,
        proyectoId: _editProyectoId,
        recurrencia: _editRecurrencia,
      );
      if (!mounted) return;
      setState(() {
        _tareaSeleccionada = actualizada;
        _editTituloController.text = actualizada.titulo;
        _editDescripcionController.text = actualizada.descripcion;
        _editPrioridad = actualizada.prioridad;
        _editProyectoId = actualizada.proyectoId;
        _editRecurrencia = actualizada.recurrencia;
      });
      await _cargarTodo();
      if (!mounted) return;
      _mostrarMensaje('Cambios guardados.');
    } on TareasApiException catch (e) {
      if (!mounted) return;
      _mostrarMensaje(e.message, esError: true);
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    } finally {
      if (mounted) {
        setState(() => _guardandoDetalle = false);
      }
    }
  }

  Future<void> _toggleEtiqueta(Etiqueta etiqueta) async {
    final tarea = _tareaSeleccionada;
    if (tarea == null) return;

    final actuales = _etiquetasDetalle.map((e) => e.id).toSet();
    if (actuales.contains(etiqueta.id)) {
      actuales.remove(etiqueta.id);
    } else {
      actuales.add(etiqueta.id);
    }

    try {
      final nuevas = await _api.actualizarEtiquetasDeTarea(
        tarea.id,
        actuales.toList(),
      );
      if (!mounted || _tareaSeleccionada?.id != tarea.id) return;
      setState(() => _etiquetasDetalle = nuevas);
    } on TareasApiException catch (e) {
      if (!mounted) return;
      _mostrarMensaje(e.message, esError: true);
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    }
  }

  Future<void> _crearSubtarea() async {
    final tarea = _tareaSeleccionada;
    if (tarea == null) return;

    final titulo = _nuevaSubtareaController.text.trim();
    if (titulo.isEmpty) return;

    try {
      final creada = await _api.crearSubtarea(
        tareaId: tarea.id,
        titulo: titulo,
        orden: _subtareasDetalle.length,
      );
      if (!mounted || _tareaSeleccionada?.id != tarea.id) return;
      _nuevaSubtareaController.clear();
      setState(() {
        _subtareasDetalle = [..._subtareasDetalle, creada];
        _subtareasPorTarea[tarea.id] = _subtareasDetalle;
      });
    } on TareasApiException catch (e) {
      if (!mounted) return;
      _mostrarMensaje(e.message, esError: true);
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    }
  }

  Future<void> _toggleSubtarea(Subtarea subtarea) async {
    try {
      final actualizada = await _api.actualizarSubtarea(
        id: subtarea.id,
        completada: !subtarea.completada,
      );
      if (!mounted) return;
      setState(() {
        _subtareasDetalle = _subtareasDetalle
            .map((s) => s.id == actualizada.id ? actualizada : s)
            .toList();
        _subtareasPorTarea[subtarea.tareaId] = _subtareasDetalle;
      });
    } on TareasApiException catch (e) {
      if (!mounted) return;
      _mostrarMensaje(e.message, esError: true);
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    }
  }

  Future<void> _eliminarSubtarea(Subtarea subtarea) async {
    try {
      await _api.eliminarSubtarea(subtarea.id);
      if (!mounted) return;
      setState(() {
        _subtareasDetalle =
            _subtareasDetalle.where((s) => s.id != subtarea.id).toList();
        _subtareasPorTarea[subtarea.tareaId] = _subtareasDetalle;
      });
    } on TareasApiException catch (e) {
      if (!mounted) return;
      _mostrarMensaje(e.message, esError: true);
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    }
  }

  Future<void> _abrirFocoRapido(Tarea tarea) async {
    await _seleccionarTarea(tarea);
    if (!mounted) return;
    if (!(_pomodoroCorriendo && _pomodoroTareaId == tarea.id)) {
      _iniciarOPausarPomodoro(tarea.id);
    }
  }

  // --- Pomodoro & Focus Mode ---

  void _iniciarOPausarPomodoro(int tareaId) {
    if (_pomodoroCorriendo) {
      _pomodoroTimer?.cancel();
      setState(() => _pomodoroCorriendo = false);
      return;
    }

    if (_pomodoroTareaId != tareaId) {
      _pomodoroTareaId = tareaId;
      _pomodoroEnFoco = true;
      _pomodoroRestanteSeg = _duracionFocoSeg;
    }

    setState(() {
      _pomodoroCorriendo = true;
      _modoEnfoqueAtenuado = true;
    });
    _pomodoroTimer?.cancel();
    _pomodoroTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_pomodoroRestanteSeg <= 1) {
        timer.cancel();
        final eraFoco = _pomodoroEnFoco;
        final idObjetivo = _pomodoroTareaId;
        setState(() {
          _pomodoroCorriendo = false;
          _pomodoroRestanteSeg = 0;
        });
        if (eraFoco && idObjetivo != null) {
          _guardarSesionFoco(idObjetivo, _duracionFocoSeg, completada: true);
        } else {
          _mostrarMensaje('Pausa finalizada. Listo para otro bloque de foco.');
        }
        return;
      }
      setState(() => _pomodoroRestanteSeg--);
    });
  }

  void _salirModoEnfoque({bool pausar = false}) {
    if (pausar) {
      _pomodoroTimer?.cancel();
    }
    setState(() {
      _modoEnfoqueAtenuado = false;
      if (pausar) {
        _pomodoroCorriendo = false;
      }
    });
  }

  void _cambiarModoPomodoro(bool enFoco, int tareaId) {
    _pomodoroTimer?.cancel();
    setState(() {
      _pomodoroTareaId = tareaId;
      _pomodoroEnFoco = enFoco;
      _pomodoroCorriendo = false;
      _pomodoroRestanteSeg =
          enFoco ? _duracionFocoSeg : _duracionDescansoSeg;
    });
  }

  void _reiniciarPomodoro(int tareaId) {
    _pomodoroTimer?.cancel();
    setState(() {
      _pomodoroTareaId = tareaId;
      _pomodoroCorriendo = false;
      _pomodoroRestanteSeg =
          _pomodoroEnFoco ? _duracionFocoSeg : _duracionDescansoSeg;
    });
  }

  Future<void> _confirmarYEliminarTarea(Tarea tarea) async {
    final confirmar = await showDialog<bool>(
      context: context,
      barrierColor: AppTokens.scrim,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Eliminar tarea',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        content: Text(
          '¿Deseas eliminar "${tarea.titulo}"?\nSe eliminarán también sus subtareas, sesiones de foco e historial de eventos.',
          style: const TextStyle(
            fontSize: 13.5,
            color: AppTokens.textoSecundario,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: AppTokens.peligro,
              foregroundColor: AppTokens.sobreAcento,
            ),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );

    if (confirmar != true || !mounted) return;

    final etiquetasPrevias = _tareaSeleccionada?.id == tarea.id
        ? _etiquetasDetalle.map((e) => e.id).toList()
        : const <int>[];

    try {
      await _api.eliminar(tarea.id);
      if (!mounted) return;
      if (_tareaSeleccionada?.id == tarea.id) {
        _cerrarDetalle();
      }
      await _cargarTodo();
      if (!mounted) return;

      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text('Tarea "${tarea.titulo}" eliminada.'),
          action: SnackBarAction(
            label: 'Deshacer',
            textColor: AppTokens.acento,
            onPressed: () => _restaurarTareaEliminada(tarea, etiquetasPrevias),
          ),
        ),
      );
    } on TareasApiException catch (e) {
      if (!mounted) return;
      _mostrarMensaje(e.message, esError: true);
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    }
  }

  Future<void> _restaurarTareaEliminada(
    Tarea tarea,
    List<int> etiquetaIds,
  ) async {
    try {
      final recreada = await _api.crear(
        titulo: tarea.titulo,
        descripcion: tarea.descripcion,
        prioridad: tarea.prioridad,
        venceEn: tarea.venceEn,
        proyectoId: tarea.proyectoId,
        recurrencia: tarea.recurrencia,
      );
      if (etiquetaIds.isNotEmpty) {
        await _api.actualizarEtiquetasDeTarea(recreada.id, etiquetaIds);
      }
      if (tarea.estado != EstadoTarea.pendiente) {
        await _api.cambiarEstado(id: recreada.id, estado: tarea.estado);
      }
      if (!mounted) return;
      await _cargarTodo();
      if (!mounted) return;
      _mostrarMensaje('Tarea restaurada.');
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    }
  }

  Future<void> _registrarPomodoroManual(int tareaId) async {
    if (_registrandoFoco) return;
    _pomodoroTimer?.cancel();

    final esEstaTarea = _pomodoroTareaId == tareaId;
    final transcurrido = (esEstaTarea && _pomodoroEnFoco)
        ? (_duracionFocoSeg - _pomodoroRestanteSeg)
        : 0;
    final duracion = transcurrido >= 60 ? transcurrido : _duracionFocoSeg;
    final completada = transcurrido >= _duracionFocoSeg || transcurrido < 60;

    setState(() {
      _pomodoroCorriendo = false;
      _pomodoroEnFoco = true;
      _pomodoroRestanteSeg = _duracionFocoSeg;
      _pomodoroTareaId = tareaId;
    });

    await _guardarSesionFoco(
      tareaId,
      duracion,
      completada: completada,
    );
  }

  Future<void> _guardarSesionFoco(
    int tareaId,
    int duracionSeg, {
    required bool completada,
  }) async {
    if (_registrandoFoco) return;
    setState(() => _registrandoFoco = true);

    try {
      await _api.registrarSesionFoco(
        tareaId: tareaId,
        duracionSeg: duracionSeg,
        completada: completada,
      );
      final actualizadas = await _api.listarSesionesFoco(tareaId);
      if (!mounted) return;
      if (_tareaSeleccionada?.id == tareaId) {
        setState(() {
          _sesionesFocoDetalle = actualizadas;
          _pomodoroRestanteSeg = _duracionFocoSeg;
        });
      }
      final mins = (duracionSeg / 60).round();
      _mostrarMensaje('Sesión de foco registrada ($mins min).');
    } on TareasApiException catch (e) {
      if (!mounted) return;
      _mostrarMensaje(e.message, esError: true);
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    } finally {
      if (mounted) {
        setState(() => _registrandoFoco = false);
      }
    }
  }

  String _formatearReloj(int segundos) {
    final m = (segundos ~/ 60).toString().padLeft(2, '0');
    final s = (segundos % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  Future<void> _abrirModalNuevoProyecto() async {
    final creado = await showDialog<bool>(
      context: context,
      barrierColor: AppTokens.scrim,
      builder: (_) => _NuevoRecursoDialog(
        tituloDialogo: 'Nuevo proyecto',
        labelNombre: 'Nombre del proyecto',
        hintNombre: 'Ej. Backend API',
        colores: _coloresDisponibles,
        colorInicial: '#3FB950',
        onCrear: (nombre, color) async {
          await _api.crearProyecto(nombre: nombre, color: color);
        },
      ),
    );
    if (creado == true && mounted) {
      await _cargarTodo();
      if (!mounted) return;
      _mostrarMensaje('Proyecto creado.');
    }
  }

  Future<void> _eliminarProyecto(Proyecto proyecto) async {
    try {
      await _api.eliminarProyecto(proyecto.id);
      if (!mounted) return;
      if (_proyectoFiltroId == proyecto.id) {
        _proyectoFiltroId = null;
      }
      if (_editProyectoId == proyecto.id) {
        _editProyectoId = null;
      }
      await _cargarTodo();
      if (!mounted) return;
      _mostrarMensaje('Proyecto "${proyecto.nombre}" eliminado.');
    } on TareasApiException catch (e) {
      if (!mounted) return;
      _mostrarMensaje(e.message, esError: true);
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    }
  }

  Future<void> _abrirModalNuevaEtiqueta() async {
    final creada = await showDialog<bool>(
      context: context,
      barrierColor: AppTokens.scrim,
      builder: (_) => _NuevoRecursoDialog(
        tituloDialogo: 'Nueva etiqueta',
        labelNombre: 'Nombre de la etiqueta',
        hintNombre: 'Ej. bug, ux, urgente',
        colores: _coloresDisponibles,
        colorInicial: '#D29922',
        onCrear: (nombre, color) async {
          await _api.crearEtiqueta(nombre: nombre, color: color);
        },
      ),
    );
    if (creada == true && mounted) {
      await _cargarTodo();
      if (!mounted) return;
      _mostrarMensaje('Etiqueta creada.');
    }
  }

  Future<void> _abrirModalNuevaTarea() async {
    final creada = await showDialog<bool>(
      context: context,
      barrierColor: AppTokens.scrim,
      builder: (_) => _NuevaTareaDialog(
        api: _api,
        proyectos: _proyectos,
        etiquetas: _etiquetas,
        proyectoInicialId: _proyectoFiltroId,
        onMostrarLeyendaPrioridades: _mostrarLeyendaPrioridades,
        onCrear: ({
          required String titulo,
          required String descripcion,
          required int prioridad,
          int? proyectoId,
          DateTime? venceEn,
          List<int> etiquetaIds = const [],
        }) async {
          final tarea = await _api.crear(
            titulo: titulo,
            descripcion: descripcion,
            prioridad: prioridad,
            proyectoId: proyectoId,
            venceEn: venceEn,
          );
          if (etiquetaIds.isNotEmpty) {
            await _api.actualizarEtiquetasDeTarea(tarea.id, etiquetaIds);
          }
        },
      ),
    );

    if (creada == true && mounted) {
      setState(() {
        _estadoSeleccionado = EstadoTarea.pendiente;
        if (_vista == _VistaTareas.hoy) {
          _vista = _VistaTareas.lista;
        }
      });
      await _cargarTodo();
      if (!mounted) return;
      _mostrarMensaje('Tarea creada.');
    }
  }

  Future<void> _cambiarEstado(Tarea tarea, EstadoTarea nuevoEstado) async {
    try {
      final actualizada =
          await _api.cambiarEstado(id: tarea.id, estado: nuevoEstado);
      if (!mounted) return;
      final eraSeleccionada = _tareaSeleccionada?.id == tarea.id;
      if (eraSeleccionada) {
        setState(() {
          _tareaSeleccionada = actualizada;
        });
      }
      await _cargarTodo();
      if (eraSeleccionada && mounted) {
        await _cargarDetalleExtra(tarea.id);
      }
      if (!mounted) return;
      _mostrarMensaje('Tarea movida a "${nuevoEstado.etiqueta}".');
    } on TareasApiException catch (e) {
      if (!mounted) return;
      _mostrarMensaje(e.message, esError: true);
    } catch (e) {
      if (!mounted) return;
      _mostrarMensaje(_formatearError(e), esError: true);
    }
  }

  void _mostrarLeyendaPrioridades() {
    showDialog<void>(
      context: context,
      barrierColor: AppTokens.scrim,
      builder: (_) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.help_outline_rounded, color: AppTokens.acento),
            SizedBox(width: 10),
            Expanded(
              child: Text(
                'Escala de prioridades',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final info in PrioridadInfo.escala)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildBadgePrioridad(info.nivel, compacto: true),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                info.tituloCompleto,
                                style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: AppTokens.textoPrincipal,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                info.descripcion,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppTokens.textoSecundario,
                                  height: 1.35,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Entendido'),
          ),
        ],
      ),
    );
  }

  void _mostrarMensaje(String mensaje, {bool esError = false}) {
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(mensaje),
        backgroundColor:
            esError ? const Color(0xFF7F1D1D) : AppTokens.elevacion,
      ),
    );
  }

  String _formatearError(Object error) {
    if (error is TareasApiException) {
      return error.message;
    }
    return 'No se pudo conectar con la API ($error)';
  }

  String _tituloSeccion(EstadoTarea estado) {
    switch (estado) {
      case EstadoTarea.pendiente:
        return 'Pendientes';
      case EstadoTarea.enCurso:
        return 'En curso';
      case EstadoTarea.hecha:
        return 'Hechas';
      case EstadoTarea.archivada:
        return 'Archivadas';
    }
  }

  IconData _iconoEstado(EstadoTarea estado) {
    switch (estado) {
      case EstadoTarea.pendiente:
        return Icons.schedule_rounded;
      case EstadoTarea.enCurso:
        return Icons.play_circle_outline_rounded;
      case EstadoTarea.hecha:
        return Icons.check_circle_outline_rounded;
      case EstadoTarea.archivada:
        return Icons.inventory_2_outlined;
    }
  }

  EstadoTarea _siguienteEstadoRapido(EstadoTarea actual) {
    switch (actual) {
      case EstadoTarea.pendiente:
        return EstadoTarea.enCurso;
      case EstadoTarea.enCurso:
        return EstadoTarea.hecha;
      case EstadoTarea.hecha:
        return EstadoTarea.archivada;
      case EstadoTarea.archivada:
        return EstadoTarea.pendiente;
    }
  }

  String _etiquetaAccionRapida(EstadoTarea destino) {
    switch (destino) {
      case EstadoTarea.enCurso:
        return 'Iniciar';
      case EstadoTarea.hecha:
        return 'Completar';
      case EstadoTarea.archivada:
        return 'Archivar';
      case EstadoTarea.pendiente:
        return 'Restaurar';
    }
  }

  Color _parseColorHex(String hex, {Color fallback = AppTokens.acento}) {
    final limpio = hex.replaceFirst('#', '').trim();
    if (limpio.length == 6) {
      final valor = int.tryParse('FF$limpio', radix: 16);
      if (valor != null) return Color(valor);
    }
    return fallback;
  }

  Proyecto? _proyectoPorId(int? id) {
    if (id == null) return null;
    for (final p in _proyectos) {
      if (p.id == id) return p;
    }
    return null;
  }

  String _formatearFecha(DateTime dt) {
    final local = dt.toLocal();
    final d = local.day.toString().padLeft(2, '0');
    final m = local.month.toString().padLeft(2, '0');
    final y = local.year;
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    return '$d/$m/$y $hh:$mm';
  }

  List<Tarea> _filtrarTareas(EstadoTarea estado) {
    return _filtrarLista(_tareasPorEstado[estado] ?? const []);
  }

  List<Tarea> _filtrarLista(List<Tarea> lista) {
    final q = _terminoBusqueda.trim().toLowerCase();
    if (q.isEmpty) return lista;
    return lista
        .where(
          (t) =>
              t.titulo.toLowerCase().contains(q) ||
              t.descripcion.toLowerCase().contains(q),
        )
        .toList();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final esEscritorio =
            constraints.maxWidth >= AppTokens.breakpointDesktop;
        final esEscritorioAmplio =
            constraints.maxWidth >= AppTokens.breakpointWide;
        final anchoInspector = esEscritorioAmplio ? 360.0 : 340.0;

        if (!esEscritorio && _tareaSeleccionada != null) {
          return Scaffold(
            backgroundColor: AppTokens.inspectorFondo,
            body: _buildPanelDetalle(
              esPantallaCompleta: true,
              anchoPanel: double.infinity,
            ),
          );
        }

        return Scaffold(
          key: _scaffoldKey,
          drawer: esEscritorio
              ? null
              : Drawer(
                  width: 276,
                  child: _buildSidebarContenido(esDrawer: true),
                ),
          body: Row(
            children: [
              if (esEscritorio)
                AnimatedOpacity(
                  duration: AppTokens.animMedia,
                  curve: AppTokens.curva,
                  opacity: _enModoEnfoque ? 0.34 : 1.0,
                  child: Container(
                    width: 244,
                    decoration: const BoxDecoration(
                      color: AppTokens.sidebarFondo,
                      border: Border(right: BorderSide(color: AppTokens.borde)),
                    ),
                    child: _buildSidebarContenido(esDrawer: false),
                  ),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_enModoEnfoque) _buildBarraModoEnfoque(),
                    Expanded(
                      child: AnimatedOpacity(
                        duration: AppTokens.animMedia,
                        curve: AppTokens.curva,
                        opacity: _enModoEnfoque ? 0.34 : 1.0,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _buildHeader(esEscritorio: esEscritorio),
                            _buildTopSummaryStrip(esEscritorio: esEscritorio),
                            Expanded(
                              child: AnimatedSwitcher(
                                duration: AppTokens.animMedia,
                                switchInCurve: AppTokens.curva,
                                switchOutCurve: AppTokens.curva,
                                child: KeyedSubtree(
                                  key: ValueKey(
                                    '${_vista.name}_${_estadoSeleccionado.valor}',
                                  ),
                                  child: _vista == _VistaTareas.kanban
                                      ? Padding(
                                          padding: EdgeInsets.all(
                                            esEscritorio ? 20 : 12,
                                          ),
                                          child: _buildContenidoKanban(
                                            esEscritorio: esEscritorio,
                                          ),
                                        )
                                      : Center(
                                          child: ConstrainedBox(
                                            constraints: const BoxConstraints(
                                              maxWidth: 920,
                                            ),
                                            child: Padding(
                                              padding: EdgeInsets.fromLTRB(
                                                esEscritorio ? 24 : 14,
                                                esEscritorio ? 16 : 12,
                                                esEscritorio ? 24 : 14,
                                                20,
                                              ),
                                              child: _vista == _VistaTareas.hoy
                                                  ? _buildContenidoHoy(
                                                      esEscritorio:
                                                          esEscritorio,
                                                    )
                                                  : _buildContenidoLista(
                                                      esEscritorio:
                                                          esEscritorio,
                                                    ),
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (esEscritorio)
                AnimatedContainer(
                  duration: AppTokens.animMedia,
                  curve: AppTokens.curva,
                  width: _tareaSeleccionada != null ? anchoInspector : 0,
                  clipBehavior: Clip.hardEdge,
                  decoration: const BoxDecoration(
                    color: AppTokens.inspectorFondo,
                  ),
                  child: _tareaSeleccionada != null
                      ? _buildPanelDetalle(
                          esPantallaCompleta: false,
                          anchoPanel: anchoInspector,
                        )
                      : const SizedBox.shrink(),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBarraModoEnfoque() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      decoration: BoxDecoration(
        color: AppTokens.acento.withAlpha(20),
        border: Border(
          bottom: BorderSide(color: AppTokens.acento.withAlpha(90)),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.bolt_rounded, size: 16, color: AppTokens.acento),
          const SizedBox(width: 8),
          Text(
            _pomodoroEnFoco ? 'Modo Enfoque activo' : 'Pausa Pomodoro activa',
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppTokens.textoPrincipal,
            ),
          ),
          const SizedBox(width: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: AppTokens.elevacion,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: AppTokens.acento.withAlpha(80)),
            ),
            child: Text(
              _formatearReloj(_pomodoroRestanteSeg),
              style: AppTokens.monoTabular(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppTokens.acento,
              ),
            ),
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: () => _salirModoEnfoque(pausar: false),
            style: TextButton.styleFrom(
              foregroundColor: AppTokens.textoPrincipal,
              visualDensity: VisualDensity.compact,
            ),
            icon: const Icon(Icons.visibility_rounded, size: 15),
            label: const Text(
              'Salir de enfoque',
              style: TextStyle(fontSize: 12),
            ),
          ),
          const SizedBox(width: 4),
          OutlinedButton.icon(
            onPressed: () => _salirModoEnfoque(pausar: true),
            style: OutlinedButton.styleFrom(
              foregroundColor: AppTokens.acento,
              visualDensity: VisualDensity.compact,
              side: BorderSide(color: AppTokens.acento.withAlpha(90)),
            ),
            icon: const Icon(Icons.pause_rounded, size: 15),
            label: const Text('Pausar', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebarContenido({required bool esDrawer}) {
    void cerrarSiDrawer() {
      if (esDrawer) {
        Navigator.of(context).pop();
      }
    }

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppTokens.acento.withAlpha(24),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: AppTokens.acento.withAlpha(90)),
                  ),
                  child: const Icon(
                    Icons.task_alt_rounded,
                    size: 19,
                    color: AppTokens.acento,
                  ),
                ),
                const SizedBox(width: 10),
                const Expanded(
                  child: Text(
                    'Tareas',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppTokens.textoPrincipal,
                      letterSpacing: -0.3,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: () {
                cerrarSiDrawer();
                _abrirModalNuevaTarea();
              },
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              icon: const Icon(Icons.add_rounded, size: 19),
              label: const Text('Nueva tarea'),
            ),
            const SizedBox(height: 22),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              child: Text(
                'VISTAS',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.textoAtenuado,
                  letterSpacing: 0.9,
                ),
              ),
            ),
            const SizedBox(height: 4),
            _buildSidebarNavItem(
              icono: Icons.today_rounded,
              titulo: 'Hoy',
              cantidad: _vistaHoy.vencidas.length + _vistaHoy.hoy.length,
              seleccionado: _vista == _VistaTareas.hoy,
              alertaCantidad: _vistaHoy.vencidas.isNotEmpty,
              onTap: () {
                setState(() => _vista = _VistaTareas.hoy);
                cerrarSiDrawer();
              },
            ),
            for (final estado in EstadoTarea.values)
              _buildSidebarNavItem(
                icono: _iconoEstado(estado),
                titulo: _tituloSeccion(estado),
                cantidad: _tareasPorEstado[estado]?.length ?? 0,
                seleccionado:
                    _vista == _VistaTareas.lista && estado == _estadoSeleccionado,
                onTap: () {
                  setState(() {
                    _estadoSeleccionado = estado;
                    _vista = _VistaTareas.lista;
                  });
                  cerrarSiDrawer();
                },
              ),
            const SizedBox(height: 16),
            const Divider(height: 1, color: AppTokens.borde),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'PROYECTOS',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.textoAtenuado,
                        letterSpacing: 0.9,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Nuevo proyecto',
                    onPressed: () {
                      cerrarSiDrawer();
                      _abrirModalNuevoProyecto();
                    },
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 26,
                      minHeight: 26,
                    ),
                    icon: const Icon(
                      Icons.add_rounded,
                      size: 18,
                      color: AppTokens.textoSecundario,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Expanded(
              child: ListView(
                children: [
                  _buildProyectoSidebarItem(
                    nombre: 'Todos',
                    color: AppTokens.textoAtenuado,
                    seleccionado: _proyectoFiltroId == null,
                    onTap: () {
                      cerrarSiDrawer();
                      if (_proyectoFiltroId == null) return;
                      setState(() => _proyectoFiltroId = null);
                      _cargarTodo();
                    },
                  ),
                  for (final proyecto in _proyectos)
                    _buildProyectoSidebarItem(
                      nombre: proyecto.nombre,
                      color: _parseColorHex(proyecto.color),
                      seleccionado: _proyectoFiltroId == proyecto.id,
                      onTap: () {
                        cerrarSiDrawer();
                        if (_proyectoFiltroId == proyecto.id) return;
                        setState(() => _proyectoFiltroId = proyecto.id);
                        _cargarTodo();
                      },
                      onEliminar: () => _eliminarProyecto(proyecto),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSidebarNavItem({
    required IconData icono,
    required String titulo,
    required int cantidad,
    required bool seleccionado,
    required VoidCallback onTap,
    bool alertaCantidad = false,
  }) {
    final colorBadge = alertaCantidad
        ? AppTokens.peligro
        : (seleccionado ? AppTokens.acento : AppTokens.textoPrincipal);

    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Material(
        color: seleccionado ? AppTokens.superficie : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(6, 9, 10, 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: seleccionado ? AppTokens.borde : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: AppTokens.animRapida,
                  curve: AppTokens.curva,
                  width: 3,
                  height: 18,
                  decoration: BoxDecoration(
                    color: seleccionado ? AppTokens.acento : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  icono,
                  size: 17,
                  color: seleccionado
                      ? AppTokens.acento
                      : AppTokens.textoSecundario,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    titulo,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight:
                          seleccionado ? FontWeight.w600 : FontWeight.w400,
                      color: seleccionado
                          ? AppTokens.textoPrincipal
                          : const Color(0xFFCBD5E1),
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: alertaCantidad
                        ? AppTokens.peligro.withAlpha(32)
                        : (seleccionado
                            ? AppTokens.acento.withAlpha(28)
                            : AppTokens.elevacion),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: alertaCantidad
                          ? AppTokens.peligro.withAlpha(80)
                          : (seleccionado
                              ? AppTokens.acento.withAlpha(70)
                              : AppTokens.borde),
                    ),
                  ),
                  child: Text(
                    '$cantidad',
                    style: AppTokens.monoTabular(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colorBadge,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProyectoSidebarItem({
    required String nombre,
    required Color color,
    required bool seleccionado,
    required VoidCallback onTap,
    VoidCallback? onEliminar,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Material(
        color: seleccionado ? AppTokens.superficie : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(6, 8, 8, 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: seleccionado ? AppTokens.borde : Colors.transparent,
              ),
            ),
            child: Row(
              children: [
                AnimatedContainer(
                  duration: AppTokens.animRapida,
                  curve: AppTokens.curva,
                  width: 3,
                  height: 16,
                  decoration: BoxDecoration(
                    color: seleccionado ? AppTokens.acento : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    nombre,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight:
                          seleccionado ? FontWeight.w600 : FontWeight.w400,
                      color: seleccionado
                          ? AppTokens.textoPrincipal
                          : const Color(0xFFCBD5E1),
                    ),
                  ),
                ),
                if (onEliminar != null)
                  IconButton(
                    tooltip: 'Eliminar proyecto',
                    onPressed: onEliminar,
                    visualDensity: VisualDensity.compact,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 24,
                      minHeight: 24,
                    ),
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 15,
                      color: AppTokens.textoAtenuado,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader({required bool esEscritorio}) {
    final hayFiltro = _terminoBusqueda.trim().isNotEmpty;
    final proyectoActivo = _proyectoPorId(_proyectoFiltroId);
    final String tituloHeader;
    final String subtituloHeader;

    if (_vista == _VistaTareas.hoy) {
      tituloHeader = proyectoActivo != null
          ? 'Hoy · ${proyectoActivo.nombre}'
          : 'Hoy y vencimientos';
      subtituloHeader =
          '${_vistaHoy.vencidas.length} vencidas · ${_vistaHoy.hoy.length} hoy · ${_vistaHoy.proximos7Dias.length} próximos 7 días';
    } else if (_vista == _VistaTareas.kanban) {
      const columnas = [
        EstadoTarea.pendiente,
        EstadoTarea.enCurso,
        EstadoTarea.hecha,
      ];
      final total = columnas.fold<int>(
        0,
        (acc, e) => acc + (_tareasPorEstado[e]?.length ?? 0),
      );
      final visibles = columnas.fold<int>(
        0,
        (acc, e) => acc + _filtrarTareas(e).length,
      );
      tituloHeader = proyectoActivo != null
          ? 'Kanban · ${proyectoActivo.nombre}'
          : 'Tablero Kanban';
      subtituloHeader = hayFiltro
          ? '$visibles de $total tareas activas'
          : '$total ${total == 1 ? 'tarea activa' : 'tareas activas'}';
    } else {
      final totalSeccion = _tareasPorEstado[_estadoSeleccionado]?.length ?? 0;
      final visibles = _filtrarTareas(_estadoSeleccionado).length;
      final base = _tituloSeccion(_estadoSeleccionado);
      tituloHeader =
          proyectoActivo != null ? '$base · ${proyectoActivo.nombre}' : base;
      subtituloHeader = hayFiltro
          ? '$visibles de $totalSeccion tareas'
          : '$totalSeccion ${totalSeccion == 1 ? 'tarea' : 'tareas'}';
    }

    final toggleVista = SegmentedButton<_VistaTareas>(
      showSelectedIcon: false,
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        side: WidgetStateProperty.all(const BorderSide(color: AppTokens.borde)),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return AppTokens.acento.withAlpha(32);
          }
          return AppTokens.superficie;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return AppTokens.acento;
          }
          return AppTokens.textoSecundario;
        }),
      ),
      segments: const [
        ButtonSegment<_VistaTareas>(
          value: _VistaTareas.lista,
          icon: Icon(Icons.view_list_rounded, size: 17),
          label: Text('Lista', style: TextStyle(fontSize: 12)),
        ),
        ButtonSegment<_VistaTareas>(
          value: _VistaTareas.kanban,
          icon: Icon(Icons.view_kanban_rounded, size: 17),
          label: Text('Kanban', style: TextStyle(fontSize: 12)),
        ),
      ],
      selected: {
        _vista == _VistaTareas.kanban
            ? _VistaTareas.kanban
            : _VistaTareas.lista,
      },
      onSelectionChanged: (selection) {
        setState(() => _vista = selection.first);
      },
    );

    final campoBusqueda = TextField(
      controller: _busquedaController,
      onChanged: (value) {
        setState(() => _terminoBusqueda = value);
      },
      decoration: InputDecoration(
        hintText: 'Buscar...',
        hintStyle: const TextStyle(
          fontSize: 13,
          color: AppTokens.textoAtenuado,
        ),
        prefixIcon: const Icon(
          Icons.search_rounded,
          size: 18,
          color: AppTokens.textoSecundario,
        ),
        suffixIcon: hayFiltro
            ? IconButton(
                tooltip: 'Limpiar búsqueda',
                icon: const Icon(Icons.close_rounded, size: 17),
                onPressed: () {
                  _busquedaController.clear();
                  setState(() => _terminoBusqueda = '');
                },
              )
            : null,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
    );

    return Container(
      padding: EdgeInsets.fromLTRB(
        esEscritorio ? 24 : 12,
        esEscritorio ? 16 : 12,
        esEscritorio ? 24 : 12,
        esEscritorio ? 14 : 12,
      ),
      decoration: const BoxDecoration(
        color: AppTokens.canvasFondo,
        border: Border(bottom: BorderSide(color: AppTokens.borde)),
      ),
      child: SafeArea(
        bottom: false,
        child: esEscritorio
            ? Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          tituloHeader,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.textoPrincipal,
                            letterSpacing: -0.4,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtituloHeader,
                          style: AppTokens.monoTabular(
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            color: AppTokens.textoSecundario,
                          ),
                        ),
                      ],
                    ),
                  ),
                  toggleVista,
                  const SizedBox(width: 10),
                  SizedBox(width: 220, child: campoBusqueda),
                  const SizedBox(width: 8),
                  PopupMenuButton<String>(
                    tooltip: 'Ayuda y tutorial',
                    color: AppTokens.elevacion,
                    onSelected: (opcion) {
                      if (opcion == 'prioridades') {
                        _mostrarLeyendaPrioridades();
                      } else if (opcion == 'tutorial') {
                        _mostrarTutorialBienvenida();
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(
                        value: 'prioridades',
                        child: Row(
                          children: [
                            Icon(Icons.flag_outlined, size: 17, color: AppTokens.acento),
                            SizedBox(width: 10),
                            Text('Escala de prioridades (P1–P5)'),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: 'tutorial',
                        child: Row(
                          children: [
                            Icon(Icons.school_outlined, size: 17, color: AppTokens.acentoSecundario),
                            SizedBox(width: 10),
                            Text('Ver tutorial de bienvenida'),
                          ],
                        ),
                      ),
                    ],
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppTokens.borde),
                      ),
                      child: const Icon(Icons.help_outline_rounded, size: 19),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.outlined(
                    tooltip: 'Recargar',
                    onPressed: _cargando ? null : _cargarTodo,
                    style: IconButton.styleFrom(
                      side: const BorderSide(color: AppTokens.borde),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.refresh_rounded, size: 19),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Menú',
                        onPressed: () =>
                            _scaffoldKey.currentState?.openDrawer(),
                        icon: const Icon(Icons.menu_rounded),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              tituloHeader,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: AppTokens.textoPrincipal,
                                letterSpacing: -0.3,
                              ),
                            ),
                            Text(
                              subtituloHeader,
                              overflow: TextOverflow.ellipsis,
                              style: AppTokens.monoTabular(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w400,
                                color: AppTokens.textoSecundario,
                              ),
                            ),
                          ],
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: 'Ayuda y tutorial',
                        color: AppTokens.elevacion,
                        onSelected: (opcion) {
                          if (opcion == 'prioridades') {
                            _mostrarLeyendaPrioridades();
                          } else if (opcion == 'tutorial') {
                            _mostrarTutorialBienvenida();
                          }
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'prioridades',
                            child: Text('Escala de prioridades (P1–P5)'),
                          ),
                          PopupMenuItem(
                            value: 'tutorial',
                            child: Text('Ver tutorial de bienvenida'),
                          ),
                        ],
                        icon: const Icon(
                          Icons.help_outline_rounded,
                          size: 20,
                          color: AppTokens.textoSecundario,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Recargar',
                        onPressed: _cargando ? null : _cargarTodo,
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(
                          Icons.refresh_rounded,
                          size: 20,
                          color: AppTokens.textoSecundario,
                        ),
                      ),
                      IconButton.filled(
                        tooltip: 'Nueva tarea',
                        onPressed: _abrirModalNuevaTarea,
                        visualDensity: VisualDensity.compact,
                        style: IconButton.styleFrom(
                          backgroundColor: AppTokens.acento,
                          foregroundColor: AppTokens.sobreAcento,
                        ),
                        icon: const Icon(Icons.add_rounded, size: 20),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: campoBusqueda),
                      const SizedBox(width: 8),
                      toggleVista,
                    ],
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildTopSummaryStrip({required bool esEscritorio}) {
    final pendientes = _tareasPorEstado[EstadoTarea.pendiente]?.length ?? 0;
    final enCurso = _tareasPorEstado[EstadoTarea.enCurso]?.length ?? 0;
    final hechas = _tareasPorEstado[EstadoTarea.hecha]?.length ?? 0;
    final vencidas = _vistaHoy.vencidas.length;
    final hoy = _vistaHoy.hoy.length;
    final total = math.max(1, pendientes + enCurso + hechas);

    final items = [
      _buildSummaryTile(
        icono: Icons.schedule_rounded,
        label: 'Pendientes',
        valor: '$pendientes',
        proporcion: pendientes / total,
        color: AppTokens.acento,
        activo: _vista == _VistaTareas.lista &&
            _estadoSeleccionado == EstadoTarea.pendiente,
        onTap: () => setState(() {
          _vista = _VistaTareas.lista;
          _estadoSeleccionado = EstadoTarea.pendiente;
        }),
      ),
      _buildSummaryTile(
        icono: Icons.play_circle_outline_rounded,
        label: 'En curso',
        valor: '$enCurso',
        proporcion: enCurso / total,
        color: AppTokens.acentoSecundario,
        activo: _vista == _VistaTareas.lista &&
            _estadoSeleccionado == EstadoTarea.enCurso,
        onTap: () => setState(() {
          _vista = _VistaTareas.lista;
          _estadoSeleccionado = EstadoTarea.enCurso;
        }),
      ),
      _buildSummaryTile(
        icono: vencidas > 0 ? Icons.warning_amber_rounded : Icons.today_rounded,
        label: vencidas > 0 ? 'Vencidas / Hoy' : 'Para hoy',
        valor: vencidas > 0 ? '$vencidas / $hoy' : '$hoy',
        proporcion: ((vencidas + hoy) / total).clamp(0.0, 1.0),
        color: vencidas > 0 ? AppTokens.peligro : AppTokens.advertencia,
        activo: _vista == _VistaTareas.hoy,
        onTap: () => setState(() => _vista = _VistaTareas.hoy),
      ),
      _buildSummaryTile(
        icono: Icons.check_circle_outline_rounded,
        label: 'Completadas',
        valor: '$hechas',
        proporcion: hechas / total,
        color: AppTokens.exito,
        activo: _vista == _VistaTareas.lista &&
            _estadoSeleccionado == EstadoTarea.hecha,
        onTap: () => setState(() {
          _vista = _VistaTareas.lista;
          _estadoSeleccionado = EstadoTarea.hecha;
        }),
      ),
    ];

    return Container(
      padding: EdgeInsets.fromLTRB(
        esEscritorio ? 24 : 14,
        12,
        esEscritorio ? 24 : 14,
        12,
      ),
      decoration: const BoxDecoration(
        color: AppTokens.canvasFondo,
        border: Border(bottom: BorderSide(color: AppTokens.borde)),
      ),
      child: esEscritorio
          ? Row(
              children: [
                for (var i = 0; i < items.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(child: items[i]),
                ],
              ],
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    SizedBox(width: 156, child: items[i]),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _buildSummaryTile({
    required IconData icono,
    required String label,
    required String valor,
    required double proporcion,
    required Color color,
    required bool activo,
    required VoidCallback onTap,
  }) {
    return Material(
      color: activo ? color.withAlpha(20) : AppTokens.superficie,
      borderRadius: BorderRadius.circular(11),
      child: InkWell(
        borderRadius: BorderRadius.circular(11),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 9),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: activo ? color.withAlpha(110) : AppTokens.borde,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: color.withAlpha(24),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icono, size: 16, color: color),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: AppTokens.textoSecundario,
                          ),
                        ),
                        const SizedBox(height: 1),
                        Text(
                          valor,
                          style: AppTokens.monoTabular(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.textoPrincipal,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(999),
                child: SizedBox(
                  height: 3,
                  child: LinearProgressIndicator(
                    value: proporcion.clamp(0.0, 1.0),
                    backgroundColor: AppTokens.elevacion,
                    color: color.withAlpha(200),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEstadoCargaOError() {
    if (_cargando && _tareasPorEstado.values.every((l) => l.isEmpty)) {
      return const Center(
        child: CircularProgressIndicator(color: AppTokens.acento),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 36,
                  color: AppTokens.peligro,
                ),
                const SizedBox(height: 12),
                Text(
                  _error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppTokens.peligro),
                ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: _cargarTodo,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Reintentar'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEstadoVacio({
    required IconData icono,
    required String titulo,
    required String descripcion,
    bool mostrarVolverPendientes = false,
    bool mostrarLimpiarBusqueda = false,
  }) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 30),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: AppTokens.elevacion,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTokens.borde),
                  ),
                  child: Icon(icono, size: 24, color: AppTokens.acento),
                ),
                const SizedBox(height: 16),
                Text(
                  titulo,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppTokens.textoPrincipal,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  descripcion,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppTokens.textoSecundario,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    if (mostrarLimpiarBusqueda)
                      OutlinedButton.icon(
                        onPressed: () {
                          _busquedaController.clear();
                          setState(() => _terminoBusqueda = '');
                        },
                        icon: const Icon(Icons.close_rounded, size: 17),
                        label: const Text('Limpiar búsqueda'),
                      ),
                    if (mostrarVolverPendientes)
                      OutlinedButton.icon(
                        onPressed: () {
                          setState(() {
                            _vista = _VistaTareas.lista;
                            _estadoSeleccionado = EstadoTarea.pendiente;
                          });
                        },
                        icon: const Icon(Icons.arrow_back_rounded, size: 17),
                        label: const Text('Ir a Pendientes'),
                      ),
                    FilledButton.icon(
                      onPressed: _abrirModalNuevaTarea,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Nueva tarea'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPieResumenCentral() {
    final pendientes = _tareasPorEstado[EstadoTarea.pendiente]?.length ?? 0;
    final enCurso = _tareasPorEstado[EstadoTarea.enCurso]?.length ?? 0;
    final hechas = _tareasPorEstado[EstadoTarea.hecha]?.length ?? 0;

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppTokens.superficie.withAlpha(150),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTokens.borde),
      ),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.insights_rounded,
                size: 16,
                color: AppTokens.textoSecundario,
              ),
              const SizedBox(width: 8),
              Text(
                '$pendientes pendientes · $enCurso en curso · $hechas completadas',
                style: AppTokens.monoTabular(
                  fontSize: 12,
                  fontWeight: FontWeight.w400,
                  color: AppTokens.textoSecundario,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => setState(() => _vista = _VistaTareas.kanban),
                style: OutlinedButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: AppTokens.textoSecundario,
                ),
                icon: const Icon(Icons.view_kanban_rounded, size: 15),
                label: const Text('Abrir Kanban', style: TextStyle(fontSize: 12)),
              ),
              FilledButton.tonalIcon(
                onPressed: _abrirModalNuevaTarea,
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: AppTokens.acento.withAlpha(28),
                  foregroundColor: AppTokens.acento,
                ),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Añadir tarea', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildContenidoHoy({required bool esEscritorio}) {
    if ((_cargando && _tareasPorEstado.values.every((l) => l.isEmpty)) ||
        _error != null) {
      return _buildEstadoCargaOError();
    }

    final vencidas = _filtrarLista(_vistaHoy.vencidas);
    final hoy = _filtrarLista(_vistaHoy.hoy);
    final proximos = _filtrarLista(_vistaHoy.proximos7Dias);
    final sinFecha = _filtrarLista(_vistaHoy.sinFecha);

    if (vencidas.isEmpty &&
        hoy.isEmpty &&
        proximos.isEmpty &&
        sinFecha.isEmpty) {
      final hayFiltro = _terminoBusqueda.trim().isNotEmpty;
      return _buildEstadoVacio(
        icono: hayFiltro ? Icons.search_off_rounded : Icons.today_rounded,
        titulo: hayFiltro ? 'Sin coincidencias' : 'Todo al día',
        descripcion: hayFiltro
            ? 'No se encontraron tareas para "${_terminoBusqueda.trim()}".'
            : 'No tienes tareas pendientes para hoy ni los próximos 7 días.',
        mostrarLimpiarBusqueda: hayFiltro,
      );
    }

    return ListView(
      children: [
        _buildSeccionHoy(
          titulo: 'Vencidas',
          icono: Icons.warning_amber_rounded,
          color: AppTokens.peligro,
          tareas: vencidas,
          esEscritorio: esEscritorio,
        ),
        const SizedBox(height: 12),
        _buildSeccionHoy(
          titulo: 'Hoy',
          icono: Icons.today_rounded,
          color: AppTokens.acento,
          tareas: hoy,
          esEscritorio: esEscritorio,
        ),
        const SizedBox(height: 12),
        _buildSeccionHoy(
          titulo: 'Próximos 7 días',
          icono: Icons.date_range_rounded,
          color: AppTokens.acentoSecundario,
          tareas: proximos,
          esEscritorio: esEscritorio,
        ),
        if (sinFecha.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildSeccionHoy(
            titulo: 'Sin fecha',
            icono: Icons.event_busy_rounded,
            color: AppTokens.textoSecundario,
            tareas: sinFecha,
            esEscritorio: esEscritorio,
          ),
        ],
        _buildPieResumenCentral(),
      ],
    );
  }

  Widget _buildSeccionHoy({
    required String titulo,
    required IconData icono,
    required Color color,
    required List<Tarea> tareas,
    required bool esEscritorio,
  }) {
    if (tareas.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: AppTokens.superficie.withAlpha(140),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(color: AppTokens.borde),
        ),
        child: Row(
          children: [
            Icon(icono, size: 16, color: color.withAlpha(180)),
            const SizedBox(width: 8),
            Text(
              titulo,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: color.withAlpha(200),
              ),
            ),
            const Spacer(),
            Text(
              'Sin tareas',
              style: AppTokens.monoTabular(
                fontSize: 11.5,
                fontWeight: FontWeight.w400,
                color: AppTokens.textoAtenuado,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: AppTokens.sidebarFondo,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTokens.borde),
      ),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          initiallyExpanded: true,
          tilePadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
          childrenPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          leading: Icon(icono, size: 17, color: color),
          title: Row(
            children: [
              Text(
                titulo,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withAlpha(26),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: color.withAlpha(70)),
                ),
                child: Text(
                  '${tareas.length}',
                  style: AppTokens.monoTabular(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: color,
                  ),
                ),
              ),
            ],
          ),
          children: [
            for (var i = 0; i < tareas.length; i++) ...[
              if (i > 0) const SizedBox(height: 8),
              _buildTarjetaTarea(tareas[i], esEscritorio: esEscritorio),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildContenidoLista({required bool esEscritorio}) {
    if ((_cargando && _tareasPorEstado.values.every((l) => l.isEmpty)) ||
        _error != null) {
      return _buildEstadoCargaOError();
    }

    final tareas = _filtrarTareas(_estadoSeleccionado);
    if (tareas.isEmpty) {
      final hayFiltro = _terminoBusqueda.trim().isNotEmpty;
      final nombreSeccion = _tituloSeccion(_estadoSeleccionado);
      return _buildEstadoVacio(
        icono: hayFiltro
            ? Icons.search_off_rounded
            : _iconoEstado(_estadoSeleccionado),
        titulo: hayFiltro
            ? 'Sin resultados'
            : 'No hay tareas en $nombreSeccion',
        descripcion: hayFiltro
            ? 'Prueba con otro término o limpia la búsqueda activa.'
            : 'Crea una nueva tarea o vuelve a Pendientes para organizar tu día.',
        mostrarLimpiarBusqueda: hayFiltro,
        mostrarVolverPendientes:
            !hayFiltro && _estadoSeleccionado != EstadoTarea.pendiente,
      );
    }

    return ListView.builder(
      itemCount: tareas.length + 1,
      itemBuilder: (context, index) {
        if (index == tareas.length) {
          return _buildPieResumenCentral();
        }
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: _buildTarjetaTarea(tareas[index], esEscritorio: esEscritorio),
        );
      },
    );
  }

  Widget _buildContenidoKanban({required bool esEscritorio}) {
    if ((_cargando && _tareasPorEstado.values.every((l) => l.isEmpty)) ||
        _error != null) {
      return _buildEstadoCargaOError();
    }

    const columnas = [
      EstadoTarea.pendiente,
      EstadoTarea.enCurso,
      EstadoTarea.hecha,
    ];

    if (!esEscritorio) {
      return ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: columnas.length,
        separatorBuilder: (_, __) => const SizedBox(width: 12),
        itemBuilder: (_, index) => SizedBox(
          width: 300,
          child: _buildColumnaKanban(columnas[index]),
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < columnas.length; i++) ...[
          if (i > 0) const SizedBox(width: 14),
          Expanded(child: _buildColumnaKanban(columnas[i])),
        ],
      ],
    );
  }

  Widget _buildColumnaKanban(EstadoTarea estado) {
    final tareas = _filtrarTareas(estado);

    return Container(
      decoration: BoxDecoration(
        color: AppTokens.sidebarFondo,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTokens.borde),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 13, 14, 10),
            child: Row(
              children: [
                Icon(_iconoEstado(estado), size: 17, color: AppTokens.acento),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _tituloSeccion(estado),
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppTokens.textoPrincipal,
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppTokens.elevacion,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: AppTokens.borde),
                  ),
                  child: Text(
                    '${tareas.length}',
                    style: AppTokens.monoTabular(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppTokens.textoPrincipal,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1, color: AppTokens.borde),
          Expanded(
            child: tareas.isEmpty
                ? const Center(
                    child: Text(
                      'Sin tareas',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppTokens.textoAtenuado,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(10),
                    itemCount: tareas.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, index) =>
                        _buildTarjetaKanban(tareas[index]),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildTarjetaKanban(Tarea tarea) {
    final seleccionada = _tareaSeleccionada?.id == tarea.id;
    final siguiente = _siguienteEstadoRapido(tarea.estado);
    final proyecto = _proyectoPorId(tarea.proyectoId);
    final subs = _subtareasPorTarea[tarea.id] ?? const <Subtarea>[];
    final subsTotal = subs.length;
    final subsHechas = subs.where((s) => s.completada).length;
    final colorPrio = Color(PrioridadInfo.deNivel(tarea.prioridad).colorHex);

    return ClipRRect(
      borderRadius: BorderRadius.circular(11),
      child: Material(
        color: seleccionada ? AppTokens.elevacion : AppTokens.superficie,
        child: InkWell(
          onTap: () => _seleccionarTarea(tarea),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: AppTokens.borde),
            ),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    width: 3,
                    color: seleccionada ? colorPrio : colorPrio.withAlpha(110),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              _buildBadgePrioridad(tarea.prioridad),
                              if (proyecto != null) ...[
                                const SizedBox(width: 6),
                                Flexible(child: _buildProyectoChip(proyecto)),
                              ],
                              const Spacer(),
                              PopupMenuButton<EstadoTarea>(
                                tooltip: 'Mover a otro estado',
                                color: AppTokens.elevacion,
                                padding: EdgeInsets.zero,
                                icon: const Icon(
                                  Icons.more_horiz_rounded,
                                  size: 18,
                                  color: AppTokens.textoSecundario,
                                ),
                                onSelected: (nuevo) =>
                                    _cambiarEstado(tarea, nuevo),
                                itemBuilder: (_) =>
                                    tarea.estado.transicionesPermitidas
                                        .map(
                                          (destino) =>
                                              PopupMenuItem<EstadoTarea>(
                                            value: destino,
                                            child: Row(
                                              children: [
                                                Icon(
                                                  _iconoEstado(destino),
                                                  size: 16,
                                                  color: AppTokens.acento,
                                                ),
                                                const SizedBox(width: 10),
                                                Text(
                                                  'Mover a ${destino.etiqueta}',
                                                ),
                                              ],
                                            ),
                                          ),
                                        )
                                        .toList(),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Text(
                            tarea.titulo,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: AppTokens.textoPrincipal,
                            ),
                          ),
                          if (tarea.descripcion.isNotEmpty) ...[
                            const SizedBox(height: 5),
                            Text(
                              tarea.descripcion,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppTokens.textoSecundario,
                                height: 1.35,
                              ),
                            ),
                          ],
                          if (subsTotal > 0 || tarea.recurrencia != null) ...[
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 10,
                              runSpacing: 4,
                              children: [
                                if (subsTotal > 0)
                                  _buildFechaChip(
                                    Icons.checklist_rounded,
                                    '$subsHechas/$subsTotal',
                                    color: subsHechas == subsTotal
                                        ? AppTokens.exito
                                        : AppTokens.acento,
                                  ),
                                if (tarea.recurrencia != null)
                                  _buildFechaChip(
                                    Icons.repeat_rounded,
                                    tarea.recurrencia!.etiqueta,
                                    color: AppTokens.acentoSecundario,
                                  ),
                              ],
                            ),
                          ],
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              if (tarea.venceEn != null)
                                Expanded(
                                  child: _buildFechaChip(
                                    Icons.event_rounded,
                                    _formatearFecha(tarea.venceEn!),
                                  ),
                                )
                              else
                                const Spacer(),
                              IconButton(
                                tooltip: 'Iniciar foco (Pomodoro)',
                                onPressed: () => _abrirFocoRapido(tarea),
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 28,
                                  minHeight: 28,
                                ),
                                icon: Icon(
                                  Icons.timer_outlined,
                                  size: 16,
                                  color: (_pomodoroCorriendo &&
                                          _pomodoroTareaId == tarea.id)
                                      ? AppTokens.acento
                                      : AppTokens.textoSecundario,
                                ),
                              ),
                              TextButton.icon(
                                onPressed: () =>
                                    _cambiarEstado(tarea, siguiente),
                                style: TextButton.styleFrom(
                                  foregroundColor: AppTokens.acento,
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                ),
                                icon: Icon(_iconoEstado(siguiente), size: 15),
                                label: Text(
                                  _etiquetaAccionRapida(siguiente),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTarjetaTarea(Tarea tarea, {required bool esEscritorio}) {
    final seleccionada = _tareaSeleccionada?.id == tarea.id;
    final siguiente = _siguienteEstadoRapido(tarea.estado);
    final proyecto = _proyectoPorId(tarea.proyectoId);
    final colorPrio = Color(PrioridadInfo.deNivel(tarea.prioridad).colorHex);

    final acciones = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Iniciar foco (Pomodoro)',
          onPressed: () => _abrirFocoRapido(tarea),
          visualDensity: VisualDensity.compact,
          icon: Icon(
            Icons.timer_outlined,
            size: 18,
            color: (_pomodoroCorriendo && _pomodoroTareaId == tarea.id)
                ? AppTokens.acento
                : AppTokens.textoSecundario,
          ),
        ),
        OutlinedButton.icon(
          onPressed: () => _cambiarEstado(tarea, siguiente),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppTokens.acento,
            side: const BorderSide(color: AppTokens.borde),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            visualDensity: VisualDensity.compact,
          ),
          icon: Icon(_iconoEstado(siguiente), size: 15),
          label: Text(
            _etiquetaAccionRapida(siguiente),
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 2),
        PopupMenuButton<String>(
          tooltip: 'Más acciones',
          color: AppTokens.elevacion,
          icon: const Icon(
            Icons.more_vert_rounded,
            size: 18,
            color: AppTokens.textoSecundario,
          ),
          onSelected: (accion) {
            if (accion == 'eliminar') {
              _confirmarYEliminarTarea(tarea);
              return;
            }
            if (accion == 'editar') {
              _seleccionarTarea(tarea);
              return;
            }
            _cambiarEstado(tarea, EstadoTarea.fromString(accion));
          },
          itemBuilder: (_) => [
            const PopupMenuItem<String>(
              value: 'editar',
              child: Row(
                children: [
                  Icon(Icons.edit_outlined, size: 16, color: AppTokens.acento),
                  SizedBox(width: 10),
                  Text('Editar en inspector'),
                ],
              ),
            ),
            for (final destino in tarea.estado.transicionesPermitidas)
              PopupMenuItem<String>(
                value: destino.valor,
                child: Row(
                  children: [
                    Icon(
                      _iconoEstado(destino),
                      size: 16,
                      color: AppTokens.acento,
                    ),
                    const SizedBox(width: 10),
                    Text('Mover a ${destino.etiqueta}'),
                  ],
                ),
              ),
            const PopupMenuDivider(),
            const PopupMenuItem<String>(
              value: 'eliminar',
              child: Row(
                children: [
                  Icon(
                    Icons.delete_outline_rounded,
                    size: 16,
                    color: AppTokens.peligro,
                  ),
                  SizedBox(width: 10),
                  Text(
                    'Eliminar tarea',
                    style: TextStyle(color: AppTokens.peligro),
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Material(
        color: seleccionada ? AppTokens.elevacion : AppTokens.superficie,
        child: InkWell(
          onTap: () => _seleccionarTarea(tarea),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: seleccionada ? AppTokens.bordeFuerte : AppTokens.borde,
              ),
            ),
            child: IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AnimatedContainer(
                    duration: AppTokens.animRapida,
                    curve: AppTokens.curva,
                    width: 3,
                    color: seleccionada ? colorPrio : colorPrio.withAlpha(115),
                  ),
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.all(esEscritorio ? 15 : 13),
                      child: esEscritorio
                          ? Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(top: 1),
                                  child: _buildBadgePrioridad(tarea.prioridad),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: _buildCuerpoTarjeta(tarea, proyecto),
                                ),
                                const SizedBox(width: 12),
                                acciones,
                              ],
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    _buildBadgePrioridad(tarea.prioridad),
                                    if (proyecto != null) ...[
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: _buildProyectoChip(proyecto),
                                      ),
                                    ],
                                    const Spacer(),
                                    acciones,
                                  ],
                                ),
                                const SizedBox(height: 8),
                                _buildCuerpoTarjeta(
                                  tarea,
                                  null,
                                  mostrarProyectoInline: false,
                                ),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCuerpoTarjeta(
    Tarea tarea,
    Proyecto? proyecto, {
    bool mostrarProyectoInline = true,
  }) {
    final subs = _subtareasPorTarea[tarea.id] ?? const <Subtarea>[];
    final subsTotal = subs.length;
    final subsHechas = subs.where((s) => s.completada).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                tarea.titulo,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.textoPrincipal,
                ),
              ),
            ),
            if (mostrarProyectoInline && proyecto != null) ...[
              const SizedBox(width: 8),
              _buildProyectoChip(proyecto),
            ],
          ],
        ),
        if (tarea.descripcion.isNotEmpty) ...[
          const SizedBox(height: 5),
          Text(
            tarea.descripcion,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              color: AppTokens.textoSecundario,
              height: 1.4,
            ),
          ),
        ],
        if (tarea.venceEn != null ||
            tarea.completadaEn != null ||
            tarea.recurrencia != null ||
            subsTotal > 0) ...[
          const SizedBox(height: 9),
          Wrap(
            spacing: 12,
            runSpacing: 6,
            children: [
              if (subsTotal > 0)
                _buildFechaChip(
                  Icons.checklist_rounded,
                  '$subsHechas/$subsTotal subtareas',
                  color: subsHechas == subsTotal
                      ? AppTokens.exito
                      : AppTokens.acento,
                ),
              if (tarea.recurrencia != null)
                _buildFechaChip(
                  Icons.repeat_rounded,
                  tarea.recurrencia!.etiqueta,
                  color: AppTokens.acentoSecundario,
                ),
              if (tarea.venceEn != null)
                _buildFechaChip(
                  Icons.event_rounded,
                  'Vence: ${_formatearFecha(tarea.venceEn!)}',
                ),
              if (tarea.completadaEn != null)
                _buildFechaChip(
                  Icons.check_circle_outline_rounded,
                  'Completada: ${_formatearFecha(tarea.completadaEn!)}',
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildProyectoChip(Proyecto proyecto) {
    final color = _parseColorHex(proyecto.color);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withAlpha(24),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withAlpha(90)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              proyecto.nombre,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPanelDetalle({
    required bool esPantallaCompleta,
    required double anchoPanel,
  }) {
    final tarea = _tareaSeleccionada!;
    final subtareasTotal = _subtareasDetalle.length;
    final subtareasHechas =
        _subtareasDetalle.where((s) => s.completada).length;
    final progresoSubtareas =
        subtareasTotal == 0 ? 0.0 : subtareasHechas / subtareasTotal;
    final etiquetasAsignadasIds = _etiquetasDetalle.map((e) => e.id).toSet();

    return Container(
      width: anchoPanel,
      decoration: BoxDecoration(
        color: AppTokens.inspectorFondo,
        border: esPantallaCompleta
            ? null
            : const Border(left: BorderSide(color: AppTokens.borde)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(16, 16, 10, 14),
              decoration: const BoxDecoration(
                color: AppTokens.inspectorFondo,
                border: Border(bottom: BorderSide(color: AppTokens.borde)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  if (esPantallaCompleta)
                    IconButton(
                      tooltip: 'Volver',
                      onPressed: _cerrarDetalle,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 32,
                        minHeight: 32,
                      ),
                      icon: const Icon(Icons.arrow_back_rounded, size: 20),
                    )
                  else
                    Icon(
                      _iconoEstado(tarea.estado),
                      size: 18,
                      color: AppTokens.acento,
                    ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Inspector · #${tarea.id}',
                          style: AppTokens.monoTabular(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.textoSecundario,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          tarea.titulo,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.textoPrincipal,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Eliminar tarea',
                    onPressed: () => _confirmarYEliminarTarea(tarea),
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 19,
                      color: AppTokens.peligro,
                    ),
                  ),
                  if (!esPantallaCompleta)
                    IconButton(
                      tooltip: 'Cerrar inspector',
                      onPressed: _cerrarDetalle,
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 19,
                        color: AppTokens.textoSecundario,
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: _inspectorScrollController,
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppTokens.superficie,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: AppTokens.borde),
                          ),
                          child: Text(
                            tarea.estado.etiqueta,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTokens.acento,
                            ),
                          ),
                        ),
                        const Spacer(),
                        PopupMenuButton<EstadoTarea>(
                          tooltip: 'Cambiar estado',
                          color: AppTokens.elevacion,
                          onSelected: (nuevo) => _cambiarEstado(tarea, nuevo),
                          itemBuilder: (_) => tarea
                              .estado.transicionesPermitidas
                              .map(
                                (destino) => PopupMenuItem<EstadoTarea>(
                                  value: destino,
                                  child: Row(
                                    children: [
                                      Icon(
                                        _iconoEstado(destino),
                                        size: 16,
                                        color: AppTokens.acento,
                                      ),
                                      const SizedBox(width: 8),
                                      Text('Mover a ${destino.etiqueta}'),
                                    ],
                                  ),
                                ),
                              )
                              .toList(),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppTokens.superficie,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: AppTokens.borde),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Mover estado',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppTokens.textoPrincipal,
                                  ),
                                ),
                                SizedBox(width: 4),
                                Icon(
                                  Icons.expand_more_rounded,
                                  size: 16,
                                  color: AppTokens.textoSecundario,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const Text(
                      'TÍTULO DE LA TAREA',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: AppTokens.textoAtenuado,
                        letterSpacing: 0.9,
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextField(
                      controller: _editTituloController,
                      enabled: !_guardandoDetalle,
                      maxLength: 160,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: AppTokens.textoPrincipal,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Escribe el título de la tarea...',
                        counterText: '',
                        contentPadding: EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 12,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _editDescripcionController,
                      enabled: !_guardandoDetalle,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: 'Descripción',
                        alignLabelWithHint: true,
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<int?>(
                      key: ValueKey('proy_${tarea.id}_$_editProyectoId'),
                      initialValue:
                          _proyectos.any((p) => p.id == _editProyectoId)
                              ? _editProyectoId
                              : null,
                      dropdownColor: AppTokens.elevacion,
                      decoration: const InputDecoration(
                        labelText: 'Proyecto',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<int?>(
                          value: null,
                          child: Text(
                            'Sin proyecto',
                            style: TextStyle(color: AppTokens.textoSecundario),
                          ),
                        ),
                        for (final p in _proyectos)
                          DropdownMenuItem<int?>(
                            value: p.id,
                            child: Row(
                              children: [
                                Container(
                                  width: 8,
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: _parseColorHex(p.color),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(p.nombre),
                              ],
                            ),
                          ),
                      ],
                      onChanged: _guardandoDetalle
                          ? null
                          : (value) => setState(() => _editProyectoId = value),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<RecurrenciaTarea?>(
                      key: ValueKey('rec_${tarea.id}_$_editRecurrencia'),
                      initialValue: _editRecurrencia,
                      dropdownColor: AppTokens.elevacion,
                      decoration: const InputDecoration(
                        labelText: 'Recurrencia',
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem<RecurrenciaTarea?>(
                          value: null,
                          child: Text(
                            'Ninguna',
                            style: TextStyle(color: AppTokens.textoSecundario),
                          ),
                        ),
                        for (final r in RecurrenciaTarea.values)
                          DropdownMenuItem<RecurrenciaTarea?>(
                            value: r,
                            child: Text(r.etiqueta),
                          ),
                      ],
                      onChanged: _guardandoDetalle
                          ? null
                          : (value) => setState(() => _editRecurrencia = value),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Text(
                          'Prioridad',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.textoSecundario,
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          tooltip: 'Ver escala P1–P5',
                          onPressed: _mostrarLeyendaPrioridades,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 22,
                            minHeight: 22,
                          ),
                          icon: const Icon(
                            Icons.help_outline_rounded,
                            size: 15,
                            color: AppTokens.textoSecundario,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final info in PrioridadInfo.escala)
                          Tooltip(
                            message: info.tooltip,
                            child: ChoiceChip(
                              label: Text(
                                info.etiquetaCorta,
                                style: TextStyle(
                                  color: Color(info.colorHex),
                                  fontWeight: FontWeight.w600,
                                  fontSize: 11,
                                ),
                              ),
                              selected: info.nivel == _editPrioridad,
                              showCheckmark: false,
                              visualDensity: VisualDensity.compact,
                              selectedColor:
                                  Color(info.colorHex).withAlpha(38),
                              side: BorderSide(
                                color: info.nivel == _editPrioridad
                                    ? Color(info.colorHex)
                                    : AppTokens.borde,
                              ),
                              onSelected: _guardandoDetalle
                                  ? null
                                  : (_) => setState(
                                        () => _editPrioridad = info.nivel,
                                      ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _guardandoDetalle ? null : _guardarDetalle,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      icon: const Icon(Icons.save_rounded, size: 17),
                      label: Text(
                        _guardandoDetalle ? 'Guardando...' : 'Guardar cambios',
                      ),
                    ),
                    const SizedBox(height: 20),
                    const Divider(height: 1, color: AppTokens.borde),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(
                          Icons.checklist_rounded,
                          size: 16,
                          color: AppTokens.textoSecundario,
                        ),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'SUBTAREAS',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppTokens.textoAtenuado,
                              letterSpacing: 0.9,
                            ),
                          ),
                        ),
                        Text(
                          '$subtareasHechas/$subtareasTotal',
                          style: AppTokens.monoTabular(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.acento,
                          ),
                        ),
                      ],
                    ),
                    if (subtareasTotal > 0) ...[
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: LinearProgressIndicator(
                          value: progresoSubtareas,
                          minHeight: 5,
                          backgroundColor: AppTokens.elevacion,
                          color: AppTokens.acento,
                        ),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _nuevaSubtareaController,
                            maxLength: 160,
                            decoration: const InputDecoration(
                              hintText: 'Agregar subtarea...',
                              hintStyle: TextStyle(
                                fontSize: 12,
                                color: AppTokens.textoAtenuado,
                              ),
                              isDense: true,
                              counterText: '',
                              contentPadding: EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 9,
                              ),
                            ),
                            onSubmitted: (_) => _crearSubtarea(),
                          ),
                        ),
                        const SizedBox(width: 6),
                        IconButton.filled(
                          tooltip: 'Agregar subtarea',
                          onPressed: _crearSubtarea,
                          visualDensity: VisualDensity.compact,
                          style: IconButton.styleFrom(
                            backgroundColor: AppTokens.acento,
                            foregroundColor: AppTokens.sobreAcento,
                          ),
                          icon: const Icon(Icons.add_rounded, size: 18),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (final sub in _subtareasDetalle)
                      Row(
                        children: [
                          Checkbox(
                            value: sub.completada,
                            visualDensity: VisualDensity.compact,
                            activeColor: AppTokens.acento,
                            checkColor: AppTokens.sobreAcento,
                            onChanged: (_) => _toggleSubtarea(sub),
                          ),
                          Expanded(
                            child: Text(
                              sub.titulo,
                              style: TextStyle(
                                fontSize: 13,
                                decoration: sub.completada
                                    ? TextDecoration.lineThrough
                                    : null,
                                color: sub.completada
                                    ? AppTokens.textoAtenuado
                                    : AppTokens.textoPrincipal,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: 'Eliminar subtarea',
                            onPressed: () => _eliminarSubtarea(sub),
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: AppTokens.textoAtenuado,
                            ),
                          ),
                        ],
                      ),
                    const SizedBox(height: 20),
                    const Divider(height: 1, color: AppTokens.borde),
                    const SizedBox(height: 14),
                    _buildSeccionPomodoro(tarea),
                    const SizedBox(height: 20),
                    const Divider(height: 1, color: AppTokens.borde),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(
                          Icons.label_outline_rounded,
                          size: 16,
                          color: AppTokens.textoSecundario,
                        ),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'ETIQUETAS',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppTokens.textoAtenuado,
                              letterSpacing: 0.9,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'Nueva etiqueta',
                          onPressed: _abrirModalNuevaEtiqueta,
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 24,
                            minHeight: 24,
                          ),
                          icon: const Icon(
                            Icons.add_rounded,
                            size: 17,
                            color: AppTokens.textoSecundario,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_etiquetas.isEmpty)
                      const Text(
                        'Sin etiquetas. Crea una con +.',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTokens.textoAtenuado,
                        ),
                      )
                    else
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final etiqueta in _etiquetas)
                            FilterChip(
                              label: Text(
                                etiqueta.nombre,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: etiquetasAsignadasIds
                                          .contains(etiqueta.id)
                                      ? _parseColorHex(etiqueta.color)
                                      : const Color(0xFFCBD5E1),
                                ),
                              ),
                              selected:
                                  etiquetasAsignadasIds.contains(etiqueta.id),
                              visualDensity: VisualDensity.compact,
                              selectedColor:
                                  _parseColorHex(etiqueta.color).withAlpha(34),
                              checkmarkColor: _parseColorHex(etiqueta.color),
                              side: BorderSide(
                                color:
                                    etiquetasAsignadasIds.contains(etiqueta.id)
                                        ? _parseColorHex(etiqueta.color)
                                        : AppTokens.borde,
                              ),
                              onSelected: (_) => _toggleEtiqueta(etiqueta),
                            ),
                        ],
                      ),
                    const SizedBox(height: 20),
                    const Divider(height: 1, color: AppTokens.borde),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        const Icon(
                          Icons.history_rounded,
                          size: 16,
                          color: AppTokens.textoSecundario,
                        ),
                        const SizedBox(width: 6),
                        const Text(
                          'HISTORIAL DE ESTADOS',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.textoAtenuado,
                            letterSpacing: 0.9,
                          ),
                        ),
                        const Spacer(),
                        if (_cargandoDetalleExtra)
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppTokens.acento,
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _buildTimelineEventos(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSeccionPomodoro(Tarea tarea) {
    final activaEnEsta = _pomodoroTareaId == tarea.id;
    final corriendoAqui = activaEnEsta && _pomodoroCorriendo;
    final baseSeg = _pomodoroEnFoco ? _duracionFocoSeg : _duracionDescansoSeg;
    final restante = activaEnEsta ? _pomodoroRestanteSeg : baseSeg;
    final progreso = (1.0 - (restante / baseSeg)).clamp(0.0, 1.0);
    final colorAnillo = _pomodoroEnFoco ? AppTokens.acento : AppTokens.exito;

    final totalSeg = _sesionesFocoDetalle.fold<int>(
      0,
      (acc, s) => acc + s.duracionSeg,
    );
    final totalMin = (totalSeg / 60).round();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Icon(
              Icons.timer_outlined,
              size: 16,
              color: AppTokens.textoSecundario,
            ),
            const SizedBox(width: 6),
            const Expanded(
              child: Text(
                'POMODORO',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTokens.textoAtenuado,
                  letterSpacing: 0.9,
                ),
              ),
            ),
            Text(
              '${_sesionesFocoDetalle.length} ses. · $totalMin min',
              style: AppTokens.monoTabular(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppTokens.acento,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppTokens.superficie,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: corriendoAqui
                  ? colorAnillo.withAlpha(110)
                  : AppTokens.borde,
            ),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ChoiceChip(
                    label:
                        const Text('25m Foco', style: TextStyle(fontSize: 11)),
                    selected: _pomodoroEnFoco,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _cambiarModoPomodoro(true, tarea.id),
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text(
                      '5m Pausa',
                      style: TextStyle(fontSize: 11),
                    ),
                    selected: !_pomodoroEnFoco,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => _cambiarModoPomodoro(false, tarea.id),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: 128,
                height: 128,
                child: CustomPaint(
                  painter: _PomodoroRingPainter(
                    progreso: progreso,
                    colorActivo: colorAnillo,
                    colorFondo: AppTokens.elevacion,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _formatearReloj(restante),
                          style: AppTokens.monoTabular(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            color: corriendoAqui
                                ? colorAnillo
                                : AppTokens.textoPrincipal,
                            letterSpacing: -0.5,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _pomodoroEnFoco ? 'ENFOQUE' : 'PAUSA',
                          style: const TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.textoAtenuado,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: () => _iniciarOPausarPomodoro(tarea.id),
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    icon: Icon(
                      corriendoAqui
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 18,
                    ),
                    label: Text(corriendoAqui ? 'Pausar' : 'Iniciar'),
                  ),
                  IconButton.outlined(
                    tooltip: 'Reiniciar',
                    onPressed: () => _reiniciarPomodoro(tarea.id),
                    visualDensity: VisualDensity.compact,
                    style: IconButton.styleFrom(
                      side: const BorderSide(color: AppTokens.borde),
                    ),
                    icon: const Icon(Icons.replay_rounded, size: 17),
                  ),
                  OutlinedButton.icon(
                    onPressed: _registrandoFoco
                        ? null
                        : () => _registrarPomodoroManual(tarea.id),
                    style: OutlinedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      side: const BorderSide(color: AppTokens.borde),
                    ),
                    icon: const Icon(Icons.check_rounded, size: 16),
                    label: Text(
                      _registrandoFoco ? 'Guardando...' : 'Registrar',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              if (_sesionesFocoDetalle.isNotEmpty) ...[
                const SizedBox(height: 12),
                const Divider(height: 1, color: AppTokens.borde),
                const SizedBox(height: 8),
                for (final s in _sesionesFocoDetalle.take(3))
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(
                      children: [
                        Icon(
                          s.completada
                              ? Icons.check_circle_rounded
                              : Icons.timelapse_rounded,
                          size: 13,
                          color: s.completada
                              ? AppTokens.exito
                              : AppTokens.advertencia,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${(s.duracionSeg / 60).round()} min',
                          style: AppTokens.monoTabular(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTokens.textoPrincipal,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _formatearFecha(s.creadoEn),
                          style: AppTokens.monoTabular(
                            fontSize: 11,
                            fontWeight: FontWeight.w400,
                            color: AppTokens.textoAtenuado,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTimelineEventos() {
    if (_errorEventos != null) {
      return Text(
        _errorEventos!,
        style: const TextStyle(fontSize: 12, color: AppTokens.peligro),
      );
    }

    if (!_cargandoDetalleExtra && _eventosDetalle.isEmpty) {
      return const Text(
        'Todavía no hay cambios de estado registrados.',
        style: TextStyle(fontSize: 12.5, color: AppTokens.textoAtenuado),
      );
    }

    return Column(
      children: [
        for (var i = 0; i < _eventosDetalle.length; i++)
          _buildEventoItem(
            _eventosDetalle[i],
            esUltimo: i == _eventosDetalle.length - 1,
          ),
      ],
    );
  }

  Widget _buildEventoItem(EventoTarea evento, {required bool esUltimo}) {
    final transicion = evento.estadoAnterior != null
        ? '${evento.estadoAnterior!.etiqueta} → ${evento.estadoNuevo.etiqueta}'
        : evento.estadoNuevo.etiqueta;

    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Column(
            children: [
              Container(
                width: 8,
                height: 8,
                margin: const EdgeInsets.only(top: 5),
                decoration: const BoxDecoration(
                  color: AppTokens.acentoSecundario,
                  shape: BoxShape.circle,
                ),
              ),
              if (!esUltimo)
                Expanded(
                  child: Container(
                    width: 1.5,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    color: AppTokens.bordeFuerte,
                  ),
                ),
            ],
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Padding(
              padding: EdgeInsets.only(bottom: esUltimo ? 0 : 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    transicion,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTokens.textoPrincipal,
                    ),
                  ),
                  if (evento.motivo.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      evento.motivo,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppTokens.textoSecundario,
                      ),
                    ),
                  ],
                  const SizedBox(height: 2),
                  Text(
                    _formatearFecha(evento.creadoEn),
                    style: AppTokens.monoTabular(
                      fontSize: 11,
                      fontWeight: FontWeight.w400,
                      color: AppTokens.textoAtenuado,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBadgePrioridad(int prioridad, {bool compacto = false}) {
    final info = PrioridadInfo.deNivel(prioridad);
    final color = Color(info.colorHex);
    return Tooltip(
      message: info.tooltip,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: compacto ? 8 : 9,
          vertical: 4,
        ),
        decoration: BoxDecoration(
          color: color.withAlpha(26),
          borderRadius: BorderRadius.circular(7),
          border: Border.all(color: color.withAlpha(110)),
        ),
        child: Text(
          compacto ? 'P${info.nivel}' : info.etiquetaCorta,
          style: TextStyle(
            color: color,
            fontWeight: FontWeight.w700,
            fontSize: 11,
          ),
        ),
      ),
    );
  }

  Widget _buildFechaChip(
    IconData icono,
    String texto, {
    Color color = AppTokens.textoSecundario,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icono, size: 13.5, color: color),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            texto,
            overflow: TextOverflow.ellipsis,
            style: AppTokens.monoTabular(
              fontSize: 11.5,
              fontWeight: FontWeight.w400,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

class _PomodoroRingPainter extends CustomPainter {
  const _PomodoroRingPainter({
    required this.progreso,
    required this.colorActivo,
    required this.colorFondo,
  });

  final double progreso;
  final Color colorActivo;
  final Color colorFondo;

  @override
  void paint(Canvas canvas, Size size) {
    final centro = Offset(size.width / 2, size.height / 2);
    final radio = (math.min(size.width, size.height) - 8) / 2;

    final trackPaint = Paint()
      ..color = colorFondo
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5;

    final activePaint = Paint()
      ..color = colorActivo
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.5
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(centro, radio, trackPaint);

    final sweep = 2 * math.pi * (progreso > 0 ? progreso : 0.001);
    canvas.drawArc(
      Rect.fromCircle(center: centro, radius: radio),
      -math.pi / 2,
      sweep,
      false,
      activePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _PomodoroRingPainter oldDelegate) {
    return oldDelegate.progreso != progreso ||
        oldDelegate.colorActivo != colorActivo ||
        oldDelegate.colorFondo != colorFondo;
  }
}

enum _ModoNuevaTarea { manual, capturaRapida }

class _NuevaTareaDialog extends StatefulWidget {
  const _NuevaTareaDialog({
    required this.api,
    required this.proyectos,
    required this.etiquetas,
    required this.onCrear,
    required this.onMostrarLeyendaPrioridades,
    this.proyectoInicialId,
  });

  final TareasApi api;
  final List<Proyecto> proyectos;
  final List<Etiqueta> etiquetas;
  final int? proyectoInicialId;
  final VoidCallback onMostrarLeyendaPrioridades;
  final Future<void> Function({
    required String titulo,
    required String descripcion,
    required int prioridad,
    int? proyectoId,
    DateTime? venceEn,
    List<int> etiquetaIds,
  }) onCrear;

  @override
  State<_NuevaTareaDialog> createState() => _NuevaTareaDialogState();
}

class _NuevaTareaDialogState extends State<_NuevaTareaDialog> {
  final _tituloController = TextEditingController();
  final _descripcionController = TextEditingController();
  final _capturaController = TextEditingController();
  final _rutaAudioController = TextEditingController();

  _ModoNuevaTarea _modo = _ModoNuevaTarea.manual;
  int _prioridad = PrioridadInfo.porDefecto;
  int? _proyectoId;
  DateTime? _venceEn;
  final Set<int> _etiquetaIds = {};

  bool _enviando = false;
  bool _interpretando = false;
  bool _grabando = false;
  bool _vistaPreviaLista = false;
  bool _mostrarInputRuta = false;
  String? _herramientaAudio;
  String? _estadoAudio;
  String? _avisoVoz;
  String? _error;

  Process? _procesoGrabacion;
  String? _archivoGrabacionActual;
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _speechInicializado = false;

  bool get _esMovilNativo => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    _proyectoId = widget.proyectoInicialId;
    _detectarHerramientaAudio();
  }

  @override
  void dispose() {
    _detenerProcesoSilencioso();
    if (_esMovilNativo && _grabando) {
      _speech.stop();
    }
    _tituloController.dispose();
    _descripcionController.dispose();
    _capturaController.dispose();
    _rutaAudioController.dispose();
    super.dispose();
  }

  Future<void> _detectarHerramientaAudio() async {
    if (_esMovilNativo) {
      if (mounted) {
        setState(() {
          _estadoAudio = 'Dictado por voz listo (toca Grabar voz para hablar).';
        });
      }
      return;
    }

    if (!Platform.isLinux) {
      if (mounted) {
        setState(() {
          _estadoAudio =
              'Grabación directa disponible en Android y Linux Desktop. Puedes usar texto o cargar un archivo de audio.';
        });
      }
      return;
    }

    for (final bin in const ['arecord', 'ffmpeg']) {
      try {
        final res = await Process.run('which', [bin]);
        if (res.exitCode == 0) {
          if (mounted) {
            setState(() {
              _herramientaAudio = bin;
              _estadoAudio = 'Micrófono disponible ($bin).';
            });
          }
          return;
        }
      } catch (_) {}
    }

    if (mounted) {
      setState(() {
        _estadoAudio =
            'Sin grabador de micrófono detectado; usa texto o carga un archivo .wav/.m4a/.ogg.';
      });
    }
  }

  void _detenerProcesoSilencioso() {
    final proc = _procesoGrabacion;
    _procesoGrabacion = null;
    if (proc != null) {
      proc.kill(ProcessSignal.sigint);
    }
    final ruta = _archivoGrabacionActual;
    _archivoGrabacionActual = null;
    if (ruta != null) {
      try {
        final f = File(ruta);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
  }

  Future<void> _toggleGrabacion() async {
    if (_esMovilNativo) {
      await _toggleDictadoMovil();
      return;
    }

    if (_grabando) {
      await _detenerYTranscribir();
      return;
    }

    final tool = _herramientaAudio;
    if (tool == null) {
      setState(() {
        _avisoVoz =
            'No hay grabador de micrófono disponible; puedes escribir la tarea arriba o cargar un archivo de audio.';
      });
      return;
    }

    final ruta =
        '${Directory.systemTemp.path}/tarea_voz_${DateTime.now().millisecondsSinceEpoch}.wav';

    try {
      final args = tool == 'arecord'
          ? ['-f', 'cd', '-t', 'wav', '-d', '20', ruta]
          : ['-f', 'pulse', '-i', 'default', '-t', '20', '-y', ruta];

      final proc = await Process.start(tool, args);
      setState(() {
        _procesoGrabacion = proc;
        _archivoGrabacionActual = ruta;
        _grabando = true;
        _error = null;
        _avisoVoz = null;
        _estadoAudio = 'Grabando con $tool... Presiona detener para transcribir.';
      });
    } catch (e) {
      setState(() {
        _avisoVoz =
            'No se pudo iniciar la grabación ($e). Puedes usar captura por texto.';
      });
    }
  }

  Future<void> _toggleDictadoMovil() async {
    if (_grabando) {
      await _speech.stop();
      if (!mounted) return;
      setState(() {
        _grabando = false;
        _estadoAudio = 'Dictado detenido.';
      });
      if (_capturaController.text.trim().isNotEmpty) {
        await _interpretarTexto();
      }
      return;
    }

    setState(() {
      _error = null;
      _avisoVoz = null;
      _estadoAudio = 'Solicitando permiso de micrófono...';
    });

    try {
      if (!_speechInicializado) {
        _speechInicializado = await _speech.initialize(
          onStatus: (status) {
            if (!mounted) return;
            if ((status == 'done' || status == 'notListening') && _grabando) {
              setState(() {
                _grabando = false;
                _estadoAudio = 'Dictado finalizado.';
              });
            }
          },
          onError: (err) {
            if (!mounted) return;
            setState(() {
              _grabando = false;
              _avisoVoz =
                  'No se pudo reconocer la voz (${err.errorMsg}). Puedes editar el texto e interpretar manualmente.';
              _estadoAudio = null;
            });
          },
        );
      }

      if (!mounted) return;
      if (!_speechInicializado) {
        setState(() {
          _avisoVoz =
              'Permiso de micrófono denegado o reconocimiento de voz no disponible en este dispositivo. Puedes usar captura por texto.';
          _estadoAudio = null;
        });
        return;
      }

      setState(() {
        _grabando = true;
        _estadoAudio = 'Escuchando... habla ahora y toca Detener al terminar.';
      });

      await _speech.listen(
        listenOptions: stt.SpeechListenOptions(
          localeId: 'es_ES',
          listenFor: const Duration(seconds: 30),
          pauseFor: const Duration(seconds: 4),
        ),
        onResult: (result) {
          if (!mounted) return;
          setState(() {
            _capturaController.text = result.recognizedWords;
          });
          if (result.finalResult && result.recognizedWords.trim().isNotEmpty) {
            setState(() {
              _grabando = false;
              _estadoAudio = 'Dictado capturado. Interpretando...';
            });
            _interpretarTexto();
          }
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _grabando = false;
        _avisoVoz =
            'No se pudo iniciar el micrófono ($e). Puedes usar captura por texto.';
        _estadoAudio = null;
      });
    }
  }

  Future<void> _detenerYTranscribir() async {
    final proc = _procesoGrabacion;
    final ruta = _archivoGrabacionActual;
    _procesoGrabacion = null;
    _archivoGrabacionActual = null;

    setState(() {
      _grabando = false;
      _interpretando = true;
      _error = null;
      _estadoAudio = 'Transcribiendo e interpretando audio...';
    });

    try {
      if (proc != null) {
        proc.kill(ProcessSignal.sigint);
        await proc.exitCode.timeout(
          const Duration(seconds: 3),
          onTimeout: () {
            proc.kill(ProcessSignal.sigkill);
            return -1;
          },
        );
      }

      if (ruta == null ||
          !File(ruta).existsSync() ||
          File(ruta).lengthSync() == 0) {
        throw const TareasApiException(
          statusCode: 400,
          message: 'No se capturó audio desde el micrófono.',
        );
      }

      final borrador = await widget.api.interpretarVoz(ruta);
      if (!mounted) return;
      _aplicarBorrador(borrador);
      setState(() {
        _estadoAudio =
            'Audio interpretado. Revisa la vista previa antes de guardar.';
      });
    } on TareasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _avisoVoz = e.message;
        _error = null;
        _estadoAudio = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _avisoVoz =
            'Error procesando audio ($e). Puedes usar captura por texto.';
        _estadoAudio = null;
      });
    } finally {
      if (ruta != null) {
        try {
          final f = File(ruta);
          if (f.existsSync()) f.deleteSync();
        } catch (_) {}
      }
      if (mounted) {
        setState(() => _interpretando = false);
      }
    }
  }

  Future<void> _seleccionarArchivoAudio() async {
    if (Platform.isLinux) {
      try {
        final res = await Process.run('zenity', [
          '--file-selection',
          '--title=Seleccionar audio (.wav, .m4a, .ogg)',
          '--file-filter=Audio | *.wav *.m4a *.ogg *.mp3 *.webm *.flac',
        ]);
        if (res.exitCode == 0) {
          final ruta = (res.stdout as String).trim();
          if (ruta.isNotEmpty) {
            await _interpretarArchivoAudio(ruta);
            return;
          }
        }
        if (res.exitCode == 1) return;
      } catch (_) {}
    }

    if (mounted) {
      setState(() => _mostrarInputRuta = true);
    }
  }

  Future<void> _interpretarArchivoAudio(String ruta) async {
    final limpia = ruta.trim();
    if (limpia.isEmpty || !File(limpia).existsSync()) {
      setState(() => _avisoVoz = 'El archivo de audio indicado no existe.');
      return;
    }

    setState(() {
      _interpretando = true;
      _error = null;
      _avisoVoz = null;
      _estadoAudio = 'Transcribiendo archivo seleccionado...';
    });

    try {
      final borrador = await widget.api.interpretarVoz(limpia);
      if (!mounted) return;
      _aplicarBorrador(borrador);
      setState(() {
        _estadoAudio =
            'Audio interpretado. Revisa la vista previa antes de guardar.';
      });
    } on TareasApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _avisoVoz = e.message;
        _error = null;
        _estadoAudio = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _avisoVoz = 'No se pudo procesar el archivo ($e).';
        _estadoAudio = null;
      });
    } finally {
      if (mounted) {
        setState(() => _interpretando = false);
      }
    }
  }

  Future<void> _interpretarTexto() async {
    final texto = _capturaController.text.trim();
    if (texto.isEmpty) {
      setState(() => _error = 'Escribe una frase para interpretar.');
      return;
    }

    setState(() {
      _interpretando = true;
      _error = null;
    });

    try {
      final borrador = await widget.api.interpretarTexto(texto);
      if (!mounted) return;
      _aplicarBorrador(borrador);
    } on TareasApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo conectar con la API ($e)');
    } finally {
      if (mounted) {
        setState(() => _interpretando = false);
      }
    }
  }

  void _aplicarBorrador(BorradorTarea borrador) {
    setState(() {
      if (borrador.textoOriginal.isNotEmpty) {
        _capturaController.text = borrador.textoOriginal;
      }
      _tituloController.text = borrador.titulo;
      _descripcionController.text = borrador.descripcion;
      _prioridad = borrador.prioridad;
      _venceEn = borrador.venceEn;
      if (borrador.proyectoId != null) {
        _proyectoId = borrador.proyectoId;
      }
      _etiquetaIds
        ..clear()
        ..addAll(borrador.etiquetaIds);
      _vistaPreviaLista = true;
      _error = null;
    });
  }

  Future<void> _elegirFechaVencimiento() async {
    final inicial = _venceEn ?? DateTime.now().add(const Duration(days: 1));
    final fecha = await showDatePicker(
      context: context,
      initialDate: inicial,
      firstDate: DateTime(2024),
      lastDate: DateTime(2035),
    );
    if (fecha != null && mounted) {
      setState(() {
        _venceEn = DateTime(fecha.year, fecha.month, fecha.day, 18, 0);
      });
    }
  }

  String _formatearFecha(DateTime dt) {
    final local = dt.toLocal();
    final d = local.day.toString().padLeft(2, '0');
    final m = local.month.toString().padLeft(2, '0');
    return '$d/$m/${local.year}';
  }

  Color _parseColor(String hex) {
    final limpio = hex.replaceFirst('#', '').trim();
    if (limpio.length == 6) {
      final v = int.tryParse('FF$limpio', radix: 16);
      if (v != null) return Color(v);
    }
    return AppTokens.acento;
  }

  Future<void> _submit() async {
    final titulo = _tituloController.text.trim();
    if (titulo.isEmpty) {
      setState(() => _error = 'Ingresa un título para la tarea.');
      return;
    }

    setState(() {
      _enviando = true;
      _error = null;
    });

    try {
      await widget.onCrear(
        titulo: titulo,
        descripcion: _descripcionController.text.trim(),
        prioridad: _prioridad,
        proyectoId: _proyectoId,
        venceEn: _venceEn,
        etiquetaIds: _etiquetaIds.toList(),
      );
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TareasApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo conectar con la API ($e)');
    } finally {
      if (mounted) {
        setState(() => _enviando = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final puedeGuardar = _modo == _ModoNuevaTarea.manual || _vistaPreviaLista;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
      contentPadding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Nueva tarea',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: AppTokens.textoPrincipal,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AppTokens.canvasFondo,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: AppTokens.borde),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _buildModoPill(
                    modo: _ModoNuevaTarea.manual,
                    icono: Icons.edit_note_rounded,
                    label: 'Manual',
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: _buildModoPill(
                    modo: _ModoNuevaTarea.capturaRapida,
                    icono: Icons.auto_awesome_rounded,
                    label: 'Texto / Voz',
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_modo == _ModoNuevaTarea.capturaRapida) ...[
                _buildSeccionCapturaRapida(),
                if (_vistaPreviaLista) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppTokens.canvasFondo,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTokens.acento.withAlpha(90),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Row(
                          children: [
                            Icon(
                              Icons.preview_rounded,
                              size: 16,
                              color: AppTokens.acento,
                            ),
                            SizedBox(width: 6),
                            Text(
                              'Vista previa editable',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppTokens.acento,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        _buildCamposTarea(),
                      ],
                    ),
                  ),
                ],
              ] else
                _buildCamposTarea(),
              if (_error != null) ...[
                const SizedBox(height: 12),
                Text(
                  _error!,
                  style: const TextStyle(
                    color: AppTokens.peligro,
                    fontSize: 13,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: (_enviando || _grabando)
              ? null
              : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: (_enviando || _interpretando || _grabando || !puedeGuardar)
              ? null
              : _submit,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: Text(_enviando ? 'Creando...' : 'Crear tarea'),
        ),
      ],
    );
  }

  Widget _buildModoPill({
    required _ModoNuevaTarea modo,
    required IconData icono,
    required String label,
  }) {
    final activo = _modo == modo;
    return Material(
      color: activo ? AppTokens.acento : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: (_enviando || _grabando)
            ? null
            : () => setState(() {
                  _modo = modo;
                  _error = null;
                }),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icono,
                size: 16,
                color:
                    activo ? AppTokens.sobreAcento : AppTokens.textoSecundario,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: activo
                      ? AppTokens.sobreAcento
                      : AppTokens.textoSecundario,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSeccionCapturaRapida() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _capturaController,
          enabled: !_interpretando && !_grabando && !_enviando,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Describe la tarea en lenguaje natural',
            hintText:
                'Ej. Revisar migraciones mañana urgente en proyecto Backend #bug',
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: (_interpretando || _grabando || _enviando)
                  ? null
                  : _interpretarTexto,
              icon: const Icon(Icons.auto_awesome_rounded, size: 17),
              label: Text(_interpretando ? 'Interpretando...' : 'Interpretar'),
            ),
            OutlinedButton.icon(
              onPressed: (_interpretando || _enviando) ? null : _toggleGrabacion,
              style: OutlinedButton.styleFrom(
                foregroundColor: _grabando
                    ? AppTokens.peligro
                    : AppTokens.textoSecundario,
                side: BorderSide(
                  color: _grabando ? AppTokens.peligro : AppTokens.borde,
                ),
              ),
              icon: Icon(
                _grabando ? Icons.stop_circle_outlined : Icons.mic_rounded,
                size: 17,
              ),
              label: Text(_grabando ? 'Detener' : 'Grabar voz'),
            ),
            OutlinedButton.icon(
              onPressed: (_interpretando || _grabando || _enviando)
                  ? null
                  : _seleccionarArchivoAudio,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppTokens.textoSecundario,
                side: const BorderSide(color: AppTokens.borde),
              ),
              icon: const Icon(Icons.audio_file_outlined, size: 17),
              label: const Text('Archivo audio'),
            ),
          ],
        ),
        if (_avisoVoz != null) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppTokens.elevacion,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: AppTokens.advertencia.withAlpha(120),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.info_outline_rounded,
                  size: 17,
                  color: AppTokens.advertencia,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _avisoVoz!,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTokens.textoPrincipal,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_estadoAudio != null) ...[
          const SizedBox(height: 8),
          Text(
            _estadoAudio!,
            style: TextStyle(
              fontSize: 12,
              color: _grabando ? AppTokens.peligro : AppTokens.textoAtenuado,
            ),
          ),
        ],
        if (_mostrarInputRuta) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _rutaAudioController,
                  enabled: !_interpretando,
                  decoration: const InputDecoration(
                    labelText: 'Ruta al archivo .wav / .m4a / .ogg',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: _interpretando
                    ? null
                    : () =>
                        _interpretarArchivoAudio(_rutaAudioController.text),
                child: const Text('Enviar'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildCamposTarea() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _tituloController,
          autofocus: _modo == _ModoNuevaTarea.manual,
          enabled: !_enviando,
          maxLength: 160,
          decoration: const InputDecoration(
            labelText: 'Título',
            hintText: 'Ej. Revisar migraciones SQL',
            counterText: '',
            isDense: true,
          ),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _descripcionController,
          enabled: !_enviando,
          maxLines: 2,
          decoration: const InputDecoration(
            labelText: 'Descripción (opcional)',
            alignLabelWithHint: true,
            isDense: true,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (widget.proyectos.isNotEmpty)
              SizedBox(
                width: 240,
                child: DropdownButtonFormField<int?>(
                  key: ValueKey('new_proy_$_proyectoId'),
                  initialValue:
                      widget.proyectos.any((p) => p.id == _proyectoId)
                          ? _proyectoId
                          : null,
                  dropdownColor: AppTokens.elevacion,
                  decoration: const InputDecoration(
                    labelText: 'Proyecto (opcional)',
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem<int?>(
                      value: null,
                      child: Text('Sin proyecto'),
                    ),
                    for (final p in widget.proyectos)
                      DropdownMenuItem<int?>(
                        value: p.id,
                        child: Text(p.nombre),
                      ),
                  ],
                  onChanged: _enviando
                      ? null
                      : (v) => setState(() => _proyectoId = v),
                ),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                OutlinedButton.icon(
                  onPressed: _enviando ? null : _elegirFechaVencimiento,
                  icon: const Icon(Icons.event_rounded, size: 16),
                  label: Text(
                    _venceEn != null
                        ? _formatearFecha(_venceEn!)
                        : 'Vencimiento',
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
                if (_venceEn != null)
                  IconButton(
                    tooltip: 'Quitar fecha',
                    onPressed: _enviando
                        ? null
                        : () => setState(() => _venceEn = null),
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 16),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            const Text(
              'Prioridad',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppTokens.textoSecundario,
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Ver escala P1–P5',
              onPressed: widget.onMostrarLeyendaPrioridades,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 22, minHeight: 22),
              icon: const Icon(
                Icons.help_outline_rounded,
                size: 16,
                color: AppTokens.textoSecundario,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final info in PrioridadInfo.escala)
              Tooltip(
                message: info.tooltip,
                child: ChoiceChip(
                  label: Text(
                    info.etiquetaCorta,
                    style: TextStyle(
                      color: Color(info.colorHex),
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                  ),
                  selected: info.nivel == _prioridad,
                  showCheckmark: false,
                  selectedColor: Color(info.colorHex).withAlpha(38),
                  side: BorderSide(
                    color: info.nivel == _prioridad
                        ? Color(info.colorHex)
                        : AppTokens.borde,
                  ),
                  onSelected: _enviando
                      ? null
                      : (_) => setState(() => _prioridad = info.nivel),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          PrioridadInfo.deNivel(_prioridad).tooltip,
          style: const TextStyle(
            fontSize: 12,
            color: AppTokens.textoSecundario,
          ),
        ),
        if (widget.etiquetas.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Text(
            'Etiquetas',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AppTokens.textoSecundario,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final et in widget.etiquetas)
                FilterChip(
                  label: Text(
                    et.nombre,
                    style: TextStyle(
                      fontSize: 12,
                      color: _etiquetaIds.contains(et.id)
                          ? _parseColor(et.color)
                          : const Color(0xFFCBD5E1),
                    ),
                  ),
                  selected: _etiquetaIds.contains(et.id),
                  visualDensity: VisualDensity.compact,
                  selectedColor: _parseColor(et.color).withAlpha(34),
                  checkmarkColor: _parseColor(et.color),
                  side: BorderSide(
                    color: _etiquetaIds.contains(et.id)
                        ? _parseColor(et.color)
                        : AppTokens.borde,
                  ),
                  onSelected: _enviando
                      ? null
                      : (sel) => setState(() {
                            if (sel) {
                              _etiquetaIds.add(et.id);
                            } else {
                              _etiquetaIds.remove(et.id);
                            }
                          }),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _NuevoRecursoDialog extends StatefulWidget {
  const _NuevoRecursoDialog({
    required this.tituloDialogo,
    required this.labelNombre,
    required this.hintNombre,
    required this.colores,
    required this.colorInicial,
    required this.onCrear,
  });

  final String tituloDialogo;
  final String labelNombre;
  final String hintNombre;
  final List<String> colores;
  final String colorInicial;
  final Future<void> Function(String nombre, String color) onCrear;

  @override
  State<_NuevoRecursoDialog> createState() => _NuevoRecursoDialogState();
}

class _NuevoRecursoDialogState extends State<_NuevoRecursoDialog> {
  final _nombreController = TextEditingController();
  late String _colorSeleccionado;
  bool _enviando = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _colorSeleccionado = widget.colorInicial;
  }

  @override
  void dispose() {
    _nombreController.dispose();
    super.dispose();
  }

  Color _parseColor(String hex) {
    final limpio = hex.replaceFirst('#', '').trim();
    return Color(int.parse('FF$limpio', radix: 16));
  }

  Future<void> _submit() async {
    final nombre = _nombreController.text.trim();
    if (nombre.isEmpty) {
      setState(() => _error = 'Ingresa un nombre.');
      return;
    }

    setState(() {
      _enviando = true;
      _error = null;
    });

    try {
      await widget.onCrear(nombre, _colorSeleccionado);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } on TareasApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'No se pudo conectar con la API ($e)');
    } finally {
      if (mounted) {
        setState(() => _enviando = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.tituloDialogo,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nombreController,
              autofocus: true,
              enabled: !_enviando,
              decoration: InputDecoration(
                labelText: widget.labelNombre,
                hintText: widget.hintNombre,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 16),
            const Text(
              'Color',
              style: TextStyle(
                fontSize: 13,
                color: AppTokens.textoSecundario,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final hex in widget.colores)
                  GestureDetector(
                    onTap: _enviando
                        ? null
                        : () => setState(() => _colorSeleccionado = hex),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: _parseColor(hex),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _colorSeleccionado == hex
                              ? Colors.white
                              : Colors.transparent,
                          width: 2.5,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(
                _error!,
                style: const TextStyle(
                  color: AppTokens.peligro,
                  fontSize: 13,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _enviando ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _enviando ? null : _submit,
          child: Text(_enviando ? 'Creando...' : 'Crear'),
        ),
      ],
    );
  }
}

class _OnboardingDialog extends StatefulWidget {
  const _OnboardingDialog();

  @override
  State<_OnboardingDialog> createState() => _OnboardingDialogState();
}

class _OnboardingDialogState extends State<_OnboardingDialog> {
  static const _pasos = [
    (
      icono: Icons.view_kanban_rounded,
      titulo: 'Vistas y Proyectos',
      descripcion:
          'Organiza tu trabajo entre Hoy, Lista y tablero Kanban. Usa el menú lateral para filtrar por proyecto y controlar tus pendientes.',
    ),
    (
      icono: Icons.checklist_rounded,
      titulo: 'Inspector, Subtareas y Recurrencia',
      descripcion:
          'Selecciona cualquier tarea para editar su título, prioridad P1–P5, recurrencia automática, checklist de subtareas e historial de estados.',
    ),
    (
      icono: Icons.timer_outlined,
      titulo: 'Pomodoro y Modo Enfoque',
      descripcion:
          'Alterna bloques de 25m Foco y 5m Pausa desde cualquier tarjeta o el inspector. Al terminar los 25m se guarda automáticamente, o pulsa Registrar para sumar al instante los minutos transcurridos (o un bloque de 25m) al historial y contador acumulado (ses. · min).',
    ),
    (
      icono: Icons.auto_awesome_rounded,
      titulo: 'Captura rápida por Texto o Voz',
      descripcion:
          'En Nueva tarea, escribe frases naturales como "Revisar entrega mañana urgente #backend" o dicta por voz con vista previa editable.',
    ),
  ];

  int _pasoActual = 0;

  @override
  Widget build(BuildContext context) {
    final paso = _pasos[_pasoActual];
    final esUltimo = _pasoActual == _pasos.length - 1;

    return AlertDialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      title: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppTokens.acento.withAlpha(28),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppTokens.acento.withAlpha(90)),
            ),
            child: Icon(paso.icono, size: 18, color: AppTokens.acento),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              paso.titulo,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppTokens.textoPrincipal,
              ),
            ),
          ),
          Text(
            '${_pasoActual + 1}/${_pasos.length}',
            style: AppTokens.monoTabular(
              fontSize: 12,
              color: AppTokens.textoSecundario,
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              paso.descripcion,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppTokens.textoSecundario,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                for (var i = 0; i < _pasos.length; i++)
                  AnimatedContainer(
                    duration: AppTokens.animRapida,
                    curve: AppTokens.curva,
                    width: i == _pasoActual ? 22 : 7,
                    height: 7,
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: i == _pasoActual
                          ? AppTokens.acento
                          : AppTokens.elevacion,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Omitir'),
        ),
        if (_pasoActual > 0)
          OutlinedButton(
            onPressed: () => setState(() => _pasoActual--),
            child: const Text('Anterior'),
          ),
        FilledButton(
          onPressed: () {
            if (esUltimo) {
              Navigator.of(context).pop();
            } else {
              setState(() => _pasoActual++);
            }
          },
          child: Text(esUltimo ? 'Empezar' : 'Siguiente'),
        ),
      ],
    );
  }
}
