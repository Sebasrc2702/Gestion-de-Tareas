import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/tarea.dart';

class TareasApiException implements Exception {
  const TareasApiException({
    required this.statusCode,
    required this.message,
  });

  final int statusCode;
  final String message;

  @override
  String toString() => 'TareasApiException($statusCode): $message';
}

class TareasApi {
  TareasApi({
    String? baseUrl,
    http.Client? client,
  })  : _baseUrl = _normalizarBaseUrl(baseUrl ?? defaultBaseUrl),
        _client = client ?? http.Client(),
        _ownsClient = client == null;

  static const String defaultBaseUrl = String.fromEnvironment(
    'BASE_URL',
    defaultValue: 'http://localhost:8080',
  );

  final String _baseUrl;
  final http.Client _client;
  final bool _ownsClient;

  // --- Tareas ---

  Future<List<Tarea>> listarPorEstado(
    EstadoTarea estado, {
    int? proyectoId,
  }) async {
    final query = <String, String>{
      'estado': estado.valor,
      if (proyectoId != null) 'proyecto_id': '$proyectoId',
    };
    final uri = Uri.parse('$_baseUrl/api/v1/tareas').replace(
      queryParameters: query,
    );

    final response = await _client.get(
      uri,
      headers: const {'Accept': 'application/json'},
    );

    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! List) {
      throw const TareasApiException(
        statusCode: 500,
        message: 'Respuesta inesperada del servidor',
      );
    }

    return decoded
        .map((item) => Tarea.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<Tarea> crear({
    required String titulo,
    String descripcion = '',
    int prioridad = PrioridadInfo.porDefecto,
    DateTime? venceEn,
    int? proyectoId,
    RecurrenciaTarea? recurrencia,
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas');
    final payload = <String, dynamic>{
      'titulo': titulo,
      'descripcion': descripcion,
      'prioridad': prioridad,
      if (venceEn != null) 'vence_en': venceEn.toUtc().toIso8601String(),
      if (proyectoId != null) 'proyecto_id': proyectoId,
      if (recurrencia != null) 'recurrencia': recurrencia.valor,
    };

    final response = await _client.post(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode(payload),
    );

    if (response.statusCode != 201) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return Tarea.fromJson(decoded);
  }

  Future<Tarea> actualizar({
    required int id,
    required String titulo,
    String descripcion = '',
    int prioridad = PrioridadInfo.porDefecto,
    DateTime? venceEn,
    int? proyectoId,
    RecurrenciaTarea? recurrencia,
    EstadoTarea? estado,
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$id');
    final payload = <String, dynamic>{
      'titulo': titulo,
      'descripcion': descripcion,
      'prioridad': prioridad,
      'vence_en': venceEn?.toUtc().toIso8601String(),
      'proyecto_id': proyectoId,
      'recurrencia': recurrencia?.valor,
      if (estado != null) 'estado': estado.valor,
    };

    final response = await _client.patch(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode(payload),
    );

    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return Tarea.fromJson(decoded);
  }

  Future<void> eliminar(int id) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$id');
    final response = await _client.delete(uri);
    if (response.statusCode != 204) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
  }

  Future<Tarea> cambiarEstado({
    required int id,
    required EstadoTarea estado,
    String motivo = '',
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$id/estado');
    final payload = <String, dynamic>{
      'estado': estado.valor,
      'motivo': motivo,
    };

    final response = await _client.patch(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode(payload),
    );

    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return Tarea.fromJson(decoded);
  }

  Future<List<EventoTarea>> listarEventos(int tareaId) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$tareaId/eventos');

    final response = await _client.get(
      uri,
      headers: const {'Accept': 'application/json'},
    );

    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! List) {
      throw const TareasApiException(
        statusCode: 500,
        message: 'Respuesta inesperada del servidor',
      );
    }

    return decoded
        .map((item) => EventoTarea.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<BorradorTarea> interpretarTexto(String texto) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/interpretar');
    final response = await _client.post(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({'texto': texto}),
    );

    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return BorradorTarea.fromJson(decoded);
  }

  Future<BorradorTarea> interpretarVoz(String rutaArchivo) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/voz');
    final request = http.MultipartRequest('POST', uri)
      ..headers['Accept'] = 'application/json'
      ..files.add(await http.MultipartFile.fromPath('audio', rutaArchivo));

    final streamed = await _client.send(request);
    final response = await http.Response.fromStream(streamed);

    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    return BorradorTarea.fromJson(decoded);
  }

  Future<VistaHoy> obtenerVistaHoy({int? proyectoId}) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/hoy').replace(
      queryParameters: proyectoId != null ? {'proyecto_id': '$proyectoId'} : null,
    );
    final response = await _client.get(
      uri,
      headers: const {'Accept': 'application/json'},
    );
    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    return VistaHoy.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  Future<List<SesionFoco>> listarSesionesFoco(int tareaId) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$tareaId/sesiones-foco');
    final response = await _client.get(
      uri,
      headers: const {'Accept': 'application/json'},
    );
    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    final decoded = jsonDecode(response.body) as List;
    return decoded
        .map((e) => SesionFoco.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<SesionFoco> registrarSesionFoco({
    required int tareaId,
    required int duracionSeg,
    bool completada = true,
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$tareaId/sesiones-foco');
    final response = await _client.post(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({
        'duracion_seg': duracionSeg,
        'completada': completada,
      }),
    );
    if (response.statusCode != 201) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    return SesionFoco.fromJson(
      jsonDecode(response.body) as Map<String, dynamic>,
    );
  }

  // --- Proyectos ---

  Future<List<Proyecto>> listarProyectos() async {
    final uri = Uri.parse('$_baseUrl/api/v1/proyectos');
    final response = await _client.get(
      uri,
      headers: const {'Accept': 'application/json'},
    );
    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    final decoded = jsonDecode(response.body) as List;
    return decoded
        .map((item) => Proyecto.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<Proyecto> crearProyecto({
    required String nombre,
    String color = '#6366F1',
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1/proyectos');
    final response = await _client.post(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({'nombre': nombre, 'color': color}),
    );
    if (response.statusCode != 201) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    return Proyecto.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  Future<void> eliminarProyecto(int id) async {
    final uri = Uri.parse('$_baseUrl/api/v1/proyectos/$id');
    final response = await _client.delete(uri);
    if (response.statusCode != 204) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
  }

  // --- Etiquetas ---

  Future<List<Etiqueta>> listarEtiquetas() async {
    final uri = Uri.parse('$_baseUrl/api/v1/etiquetas');
    final response = await _client.get(
      uri,
      headers: const {'Accept': 'application/json'},
    );
    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    final decoded = jsonDecode(response.body) as List;
    return decoded
        .map((item) => Etiqueta.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<Etiqueta> crearEtiqueta({
    required String nombre,
    String color = '#22D3EE',
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1/etiquetas');
    final response = await _client.post(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({'nombre': nombre, 'color': color}),
    );
    if (response.statusCode != 201) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    return Etiqueta.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  Future<List<Etiqueta>> listarEtiquetasDeTarea(int tareaId) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$tareaId/etiquetas');
    final response = await _client.get(
      uri,
      headers: const {'Accept': 'application/json'},
    );
    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    final decoded = jsonDecode(response.body) as List;
    return decoded
        .map((item) => Etiqueta.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<List<Etiqueta>> actualizarEtiquetasDeTarea(
    int tareaId,
    List<int> etiquetaIds,
  ) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$tareaId/etiquetas');
    final response = await _client.put(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({'etiqueta_ids': etiquetaIds}),
    );
    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    final decoded = jsonDecode(response.body) as List;
    return decoded
        .map((item) => Etiqueta.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  // --- Subtareas ---

  Future<List<Subtarea>> listarSubtareas(int tareaId) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$tareaId/subtareas');
    final response = await _client.get(
      uri,
      headers: const {'Accept': 'application/json'},
    );
    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    final decoded = jsonDecode(response.body) as List;
    return decoded
        .map((item) => Subtarea.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<Subtarea> crearSubtarea({
    required int tareaId,
    required String titulo,
    int orden = 0,
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1/tareas/$tareaId/subtareas');
    final response = await _client.post(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({'titulo': titulo, 'orden': orden}),
    );
    if (response.statusCode != 201) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    return Subtarea.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  Future<Subtarea> actualizarSubtarea({
    required int id,
    String? titulo,
    bool? completada,
    int? orden,
  }) async {
    final uri = Uri.parse('$_baseUrl/api/v1/subtareas/$id');
    final payload = <String, dynamic>{
      if (titulo != null) 'titulo': titulo,
      if (completada != null) 'completada': completada,
      if (orden != null) 'orden': orden,
    };
    final response = await _client.patch(
      uri,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode(payload),
    );
    if (response.statusCode != 200) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
    return Subtarea.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
  }

  Future<void> eliminarSubtarea(int id) async {
    final uri = Uri.parse('$_baseUrl/api/v1/subtareas/$id');
    final response = await _client.delete(uri);
    if (response.statusCode != 204) {
      throw TareasApiException(
        statusCode: response.statusCode,
        message: _extraerMensajeError(response),
      );
    }
  }

  void dispose() {
    if (_ownsClient) {
      _client.close();
    }
  }

  static String _normalizarBaseUrl(String url) {
    return url.endsWith('/') ? url.substring(0, url.length - 1) : url;
  }

  static String _extraerMensajeError(http.Response response) {
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic> && decoded['error'] is String) {
        return decoded['error'] as String;
      }
    } catch (_) {
      // Ignora errores de parseo y cae al mensaje genérico.
    }
    return 'Error HTTP ${response.statusCode}';
  }
}
