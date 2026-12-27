enum EstadoTarea {
  pendiente('pendiente', 'Pendiente'),
  enCurso('en_curso', 'En curso'),
  hecha('hecha', 'Hecha'),
  archivada('archivada', 'Archivada');

  const EstadoTarea(this.valor, this.etiqueta);

  final String valor;
  final String etiqueta;

  static EstadoTarea fromString(String value) {
    for (final estado in EstadoTarea.values) {
      if (estado.valor == value) {
        return estado;
      }
    }
    throw ArgumentError('Estado de tarea desconocido: $value');
  }

  List<EstadoTarea> get transicionesPermitidas {
    switch (this) {
      case EstadoTarea.pendiente:
        return const [
          EstadoTarea.enCurso,
          EstadoTarea.hecha,
          EstadoTarea.archivada,
        ];
      case EstadoTarea.enCurso:
        return const [
          EstadoTarea.pendiente,
          EstadoTarea.hecha,
          EstadoTarea.archivada,
        ];
      case EstadoTarea.hecha:
        return const [
          EstadoTarea.enCurso,
          EstadoTarea.archivada,
        ];
      case EstadoTarea.archivada:
        return const [
          EstadoTarea.pendiente,
        ];
    }
  }
}

class PrioridadInfo {
  const PrioridadInfo({
    required this.nivel,
    required this.nombreCorto,
    required this.etiquetaCorta,
    required this.tituloCompleto,
    required this.descripcion,
    required this.colorHex,
  });

  final int nivel;
  final String nombreCorto;
  final String etiquetaCorta;
  final String tituloCompleto;
  final String descripcion;
  final int colorHex;

  String get tooltip => '$tituloCompleto: $descripcion';

  static const int porDefecto = 3;

  static const List<PrioridadInfo> escala = [
    PrioridadInfo(
      nivel: 1,
      nombreCorto: 'Crítica',
      etiquetaCorta: 'P1 · Crítica',
      tituloCompleto: 'P1 — Crítica',
      descripcion: 'bloqueante o urgente del día; atender primero.',
      colorHex: 0xFFF85149,
    ),
    PrioridadInfo(
      nivel: 2,
      nombreCorto: 'Alta',
      etiquetaCorta: 'P2 · Alta',
      tituloCompleto: 'P2 — Alta',
      descripcion: 'importante con impacto directo o vencimiento cercano.',
      colorHex: 0xFFD29922,
    ),
    PrioridadInfo(
      nivel: 3,
      nombreCorto: 'Media',
      etiquetaCorta: 'P3 · Media',
      tituloCompleto: 'P3 — Media',
      descripcion: 'prioridad por defecto; trabajo regular planificado.',
      colorHex: 0xFFE6EDF3,
    ),
    PrioridadInfo(
      nivel: 4,
      nombreCorto: 'Baja',
      etiquetaCorta: 'P4 · Baja',
      tituloCompleto: 'P4 — Baja',
      descripcion: 'deseable o diferible sin urgencia inmediata.',
      colorHex: 0xFF8B949E,
    ),
    PrioridadInfo(
      nivel: 5,
      nombreCorto: 'Backlog',
      etiquetaCorta: 'P5 · Backlog',
      tituloCompleto: 'P5 — Backlog / Algún día',
      descripcion: 'idea o pendiente sin fecha ni presión.',
      colorHex: 0xFF6E7681,
    ),
  ];

  static PrioridadInfo deNivel(int nivel) {
    for (final info in escala) {
      if (info.nivel == nivel) {
        return info;
      }
    }
    return escala[2]; // P3 por defecto
  }
}

enum RecurrenciaTarea {
  diaria('diaria', 'Diaria'),
  semanal('semanal', 'Semanal'),
  mensual('mensual', 'Mensual');

  const RecurrenciaTarea(this.valor, this.etiqueta);

  final String valor;
  final String etiqueta;

  static RecurrenciaTarea? fromStringNullable(dynamic raw) {
    if (raw is! String || raw.isEmpty) return null;
    for (final r in RecurrenciaTarea.values) {
      if (r.valor == raw) return r;
    }
    return null;
  }
}

class Tarea {
  const Tarea({
    required this.id,
    required this.titulo,
    required this.descripcion,
    required this.estado,
    required this.prioridad,
    this.venceEn,
    this.completadaEn,
    this.proyectoId,
    this.recurrencia,
  });

  final int id;
  final String titulo;
  final String descripcion;
  final EstadoTarea estado;
  final int prioridad;
  final DateTime? venceEn;
  final DateTime? completadaEn;
  final int? proyectoId;
  final RecurrenciaTarea? recurrencia;

  factory Tarea.fromJson(Map<String, dynamic> json) {
    return Tarea(
      id: (json['id'] as num).toInt(),
      titulo: json['titulo'] as String? ?? '',
      descripcion: json['descripcion'] as String? ?? '',
      estado: EstadoTarea.fromString(json['estado'] as String),
      prioridad: (json['prioridad'] as num?)?.toInt() ?? PrioridadInfo.porDefecto,
      venceEn: _parseDateTime(json['vence_en']),
      completadaEn: _parseDateTime(json['completada_en']),
      proyectoId: (json['proyecto_id'] as num?)?.toInt(),
      recurrencia: RecurrenciaTarea.fromStringNullable(json['recurrencia']),
    );
  }

  static DateTime? _parseDateTime(dynamic raw) {
    if (raw is! String || raw.isEmpty) {
      return null;
    }
    return DateTime.tryParse(raw);
  }
}

class EventoTarea {
  const EventoTarea({
    required this.id,
    required this.tareaId,
    required this.estadoNuevo,
    required this.motivo,
    required this.creadoEn,
    this.estadoAnterior,
  });

  final int id;
  final int tareaId;
  final EstadoTarea? estadoAnterior;
  final EstadoTarea estadoNuevo;
  final String motivo;
  final DateTime creadoEn;

  factory EventoTarea.fromJson(Map<String, dynamic> json) {
    final anteriorRaw = json['estado_anterior'];
    return EventoTarea(
      id: (json['id'] as num).toInt(),
      tareaId: (json['tarea_id'] as num).toInt(),
      estadoAnterior: anteriorRaw is String && anteriorRaw.isNotEmpty
          ? EstadoTarea.fromString(anteriorRaw)
          : null,
      estadoNuevo: EstadoTarea.fromString(json['estado_nuevo'] as String),
      motivo: json['motivo'] as String? ?? '',
      creadoEn: DateTime.parse(json['creado_en'] as String),
    );
  }
}

class Proyecto {
  const Proyecto({
    required this.id,
    required this.nombre,
    required this.color,
  });

  final int id;
  final String nombre;
  final String color;

  factory Proyecto.fromJson(Map<String, dynamic> json) {
    return Proyecto(
      id: (json['id'] as num).toInt(),
      nombre: json['nombre'] as String? ?? '',
      color: json['color'] as String? ?? '#6366F1',
    );
  }
}

class Etiqueta {
  const Etiqueta({
    required this.id,
    required this.nombre,
    required this.color,
  });

  final int id;
  final String nombre;
  final String color;

  factory Etiqueta.fromJson(Map<String, dynamic> json) {
    return Etiqueta(
      id: (json['id'] as num).toInt(),
      nombre: json['nombre'] as String? ?? '',
      color: json['color'] as String? ?? '#22D3EE',
    );
  }
}

class Subtarea {
  const Subtarea({
    required this.id,
    required this.tareaId,
    required this.titulo,
    required this.completada,
    required this.orden,
  });

  final int id;
  final int tareaId;
  final String titulo;
  final bool completada;
  final int orden;

  factory Subtarea.fromJson(Map<String, dynamic> json) {
    return Subtarea(
      id: (json['id'] as num).toInt(),
      tareaId: (json['tarea_id'] as num).toInt(),
      titulo: json['titulo'] as String? ?? '',
      completada: json['completada'] as bool? ?? false,
      orden: (json['orden'] as num?)?.toInt() ?? 0,
    );
  }
}

class BorradorTarea {
  const BorradorTarea({
    required this.textoOriginal,
    required this.titulo,
    required this.descripcion,
    required this.prioridad,
    required this.etiquetaIds,
    this.venceEn,
    this.proyectoId,
  });

  final String textoOriginal;
  final String titulo;
  final String descripcion;
  final int prioridad;
  final DateTime? venceEn;
  final int? proyectoId;
  final List<int> etiquetaIds;

  factory BorradorTarea.fromJson(Map<String, dynamic> json) {
    final rawEtiquetas = json['etiqueta_ids'];
    final ids = rawEtiquetas is List
        ? rawEtiquetas.map((e) => (e as num).toInt()).toList()
        : const <int>[];
    final rawVence = json['vence_en'];

    return BorradorTarea(
      textoOriginal: json['texto_original'] as String? ?? '',
      titulo: json['titulo'] as String? ?? '',
      descripcion: json['descripcion'] as String? ?? '',
      prioridad:
          (json['prioridad'] as num?)?.toInt() ?? PrioridadInfo.porDefecto,
      venceEn: rawVence is String && rawVence.isNotEmpty
          ? DateTime.tryParse(rawVence)
          : null,
      proyectoId: (json['proyecto_id'] as num?)?.toInt(),
      etiquetaIds: ids,
    );
  }
}

class VistaHoy {
  const VistaHoy({
    this.vencidas = const [],
    this.hoy = const [],
    this.proximos7Dias = const [],
    this.sinFecha = const [],
  });

  final List<Tarea> vencidas;
  final List<Tarea> hoy;
  final List<Tarea> proximos7Dias;
  final List<Tarea> sinFecha;

  factory VistaHoy.fromJson(Map<String, dynamic> json) {
    List<Tarea> parseLista(dynamic raw) {
      if (raw is! List) return const [];
      return raw
          .map((e) => Tarea.fromJson(e as Map<String, dynamic>))
          .toList();
    }

    return VistaHoy(
      vencidas: parseLista(json['vencidas']),
      hoy: parseLista(json['hoy']),
      proximos7Dias: parseLista(json['proximos_7_dias']),
      sinFecha: parseLista(json['sin_fecha']),
    );
  }
}

class SesionFoco {
  const SesionFoco({
    required this.id,
    required this.tareaId,
    required this.duracionSeg,
    required this.completada,
    required this.creadoEn,
  });

  final int id;
  final int tareaId;
  final int duracionSeg;
  final bool completada;
  final DateTime creadoEn;

  factory SesionFoco.fromJson(Map<String, dynamic> json) {
    return SesionFoco(
      id: (json['id'] as num).toInt(),
      tareaId: (json['tarea_id'] as num).toInt(),
      duracionSeg: (json['duracion_seg'] as num).toInt(),
      completada: json['completada'] as bool? ?? true,
      creadoEn: DateTime.parse(json['creado_en'] as String),
    );
  }
}
