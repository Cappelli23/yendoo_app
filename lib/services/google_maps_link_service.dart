import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';

/// Servicio centralizado para obtener coordenadas de enlaces de Google Maps.
///
/// Compatible con:
/// - Enlaces cortos maps.app.goo.gl
/// - Enlaces largos de Google Maps
/// - Ubicaciones compartidas por clientes
/// - Fichas de comercios
/// - Redirecciones HTTP
/// - Coordenadas presentes en páginas HTML
///
/// Prioriza el pin del lugar sobre el centro de la cámara.
class GoogleMapsLinkService {
  static const int _maxRedirecciones = 10;
  static const int _maxBytesHtml = 1024 * 1024;

  static const Duration _timeoutConexion = Duration(seconds: 10);
  static const Duration _timeoutSolicitud = Duration(seconds: 15);

  static Future<LatLng?> obtenerCoordenadas(String texto) async {
    final entrada = texto.trim();

    if (entrada.isEmpty) {
      debugPrint('MAPS: Texto vacío');
      return null;
    }

    // Primero intentamos extraer coordenadas directamente.
    final directa = _extraer(entrada, permitirCamara: true);

    if (directa != null && !_contieneEnlaceCorto(entrada)) {
      debugPrint('MAPS: Coordenadas directas: $directa');
      return directa;
    }

    final enlace = _obtenerEnlace(entrada);

    if (enlace == null) {
      debugPrint('MAPS: No se encontró un enlace válido');
      return directa;
    }

    final inicial = Uri.tryParse(enlace);

    if (inicial == null || !_esGoogle(inicial)) {
      debugPrint('MAPS: El enlace no pertenece a Google Maps');
      return null;
    }

    final cliente = HttpClient()
      ..connectionTimeout = _timeoutConexion
      ..maxConnectionsPerHost = 2;

    try {
      Uri actual = inicial;
      final visitadas = <String>{};

      for (var intento = 0; intento < _maxRedirecciones; intento++) {
        if (!_esGoogle(actual)) {
          debugPrint('MAPS: Redirección a dominio no permitido');
          return null;
        }

        if (!visitadas.add(actual.toString())) {
          debugPrint('MAPS: Redirección repetida');
          break;
        }

        debugPrint('MAPS URL $intento: $actual');

        // Intentamos obtener el pin del comercio desde la URL.
        final coordenadasUrl = _extraer(
          actual.toString(),
          permitirCamara: false,
        );

        if (coordenadasUrl != null) {
          debugPrint('MAPS: Pin encontrado: $coordenadasUrl');
          return coordenadasUrl;
        }

        final solicitud =
            await cliente.getUrl(actual).timeout(_timeoutSolicitud);

        solicitud.followRedirects = false;

        solicitud.headers.set(
          HttpHeaders.userAgentHeader,
          'Mozilla/5.0 (Linux; Android 14; Mobile) '
          'AppleWebKit/537.36 '
          'Chrome/120 Mobile Safari/537.36',
        );

        solicitud.headers.set(
          HttpHeaders.acceptHeader,
          'text/html,application/xhtml+xml,*/*',
        );

        final respuesta = await solicitud.close().timeout(_timeoutSolicitud);

        final estado = respuesta.statusCode;
        final destino = respuesta.headers.value(
          HttpHeaders.locationHeader,
        );

        debugPrint('MAPS STATUS: $estado');
        debugPrint('MAPS LOCATION: $destino');

        if (estado >= 300 &&
            estado < 400 &&
            destino != null &&
            destino.isNotEmpty) {
          await respuesta.drain<void>();

          final siguiente = actual.resolve(destino);

          if (!_esGoogle(siguiente)) {
            debugPrint('MAPS: Destino no permitido: $siguiente');
            return null;
          }

          // Revisar el destino antes de hacer otra solicitud.
          final pinDestino = _extraer(
            siguiente.toString(),
            permitirCamara: false,
          );

          if (pinDestino != null) {
            debugPrint('MAPS: Pin en redirección: $pinDestino');
            return pinDestino;
          }

          actual = siguiente;
          continue;
        }

        if (estado != HttpStatus.ok) {
          await respuesta.drain<void>();
          debugPrint('MAPS: Respuesta HTTP no válida: $estado');
          break;
        }

        final tipo = respuesta.headers.contentType?.mimeType ?? '';

        if (tipo != 'text/html' && tipo != 'application/xhtml+xml') {
          await respuesta.drain<void>();
          debugPrint('MAPS: Respuesta no es HTML: $tipo');
          break;
        }

        final bytes = <int>[];

        await for (final bloque in respuesta.timeout(
          _timeoutSolicitud,
        )) {
          if (bytes.length + bloque.length > _maxBytesHtml) {
            debugPrint('MAPS: HTML demasiado grande');
            break;
          }

          bytes.addAll(bloque);
        }

        final html = utf8.decode(bytes, allowMalformed: true);

        debugPrint('MAPS: HTML recibido (${html.length} caracteres)');

        // Buscar enlaces de Google Maps dentro del HTML.
        final enlacesHtml = _extraerEnlacesHtml(html);

        for (final urlHtml in enlacesHtml) {
          final uriHtml = Uri.tryParse(urlHtml);

          if (uriHtml == null || !_esGoogle(uriHtml)) {
            continue;
          }

          final pin = _extraer(
            urlHtml,
            permitirCamara: false,
          );

          if (pin != null) {
            debugPrint('MAPS: Pin encontrado en HTML: $pin');
            return pin;
          }
        }

        // Buscar coordenadas del comercio en el HTML.
        final pinHtml = _extraer(
          html,
          permitirCamara: false,
        );

        if (pinHtml != null) {
          debugPrint('MAPS: Coordenadas en HTML: $pinHtml');
          return pinHtml;
        }

        // Si encontramos otro enlace de Google Maps, seguirlo.
        Uri? siguiente;

        for (final urlHtml in enlacesHtml) {
          final candidato = Uri.tryParse(urlHtml);

          if (candidato != null &&
              _esGoogle(candidato) &&
              !visitadas.contains(candidato.toString())) {
            siguiente = candidato;
            break;
          }
        }

        if (siguiente != null) {
          actual = siguiente;
          continue;
        }

        // Último recurso: coordenadas de la cámara.
        final camaraHtml = _extraer(
          html,
          permitirCamara: true,
        );

        if (camaraHtml != null) {
          debugPrint('MAPS: Coordenadas de cámara: $camaraHtml');
          return camaraHtml;
        }

        break;
      }

      // Último recurso: cámara de la URL final.
      final camaraFinal = _extraer(
        actual.toString(),
        permitirCamara: true,
      );

      if (camaraFinal != null) {
        debugPrint('MAPS: Cámara final: $camaraFinal');
        return camaraFinal;
      }
    } catch (e) {
      debugPrint('MAPS ERROR: $e');
    } finally {
      cliente.close(force: true);
    }

    debugPrint('MAPS: No se pudieron obtener coordenadas');
    return directa;
  }

  static String? _obtenerEnlace(String texto) {
    final coincidencia = RegExp(
      r'https?://[^\s<>]+',
      caseSensitive: false,
    ).firstMatch(texto);

    if (coincidencia == null) return null;

    return coincidencia.group(0)?.replaceAll(RegExp(r'''[.,;)\]\}]+$'''), '');
  }

  static bool _contieneEnlaceCorto(String texto) {
    return texto.contains('maps.app.goo.gl/') || texto.contains('goo.gl/maps/');
  }

  static bool _esGoogle(Uri uri) {
    if (uri.scheme != 'https' && uri.scheme != 'http') {
      return false;
    }

    final host = uri.host.toLowerCase();

    return host == 'maps.app.goo.gl' ||
        host == 'goo.gl' ||
        host == 'google.com' ||
        host.endsWith('.google.com') ||
        host == 'google.com.uy' ||
        host.endsWith('.google.com.uy');
  }

  static List<String> _extraerEnlacesHtml(String html) {
    final encontrados = <String>{};

    final normalizado = html
        .replaceAll('&amp;', '&')
        .replaceAll(r'\u003d', '=')
        .replaceAll(r'\u0026', '&')
        .replaceAll(r'\u002f', '/')
        .replaceAll(r'\/', '/');

    final expresion = RegExp(
      r'''https?://[^\s"'<>\\]+''',
      caseSensitive: false,
    );

    for (final coincidencia in expresion.allMatches(normalizado)) {
      final enlace = coincidencia.group(0);

      if (enlace == null) continue;

      final limpio = enlace.replaceAll(
        RegExp(r'''[.,;)\]\}]+$'''),
        '',
      );

      encontrados.add(limpio);
    }

    return encontrados.toList();
  }

  static LatLng? _extraer(
    String texto, {
    required bool permitirCamara,
  }) {
    String contenido;

    try {
      contenido = Uri.decodeFull(texto.trim());
    } catch (_) {
      contenido = texto.trim();
    }

    // Normalizar escapes habituales de Google.
    contenido = contenido
        .replaceAll('&amp;', '&')
        .replaceAll(r'\u003d', '=')
        .replaceAll(r'\u0026', '&')
        .replaceAll(r'\u002f', '/')
        .replaceAll(r'\/', '/');

    LatLng? crear(String? latTexto, String? lngTexto) {
      final lat = double.tryParse(latTexto ?? '');
      final lng = double.tryParse(lngTexto ?? '');

      if (lat == null || lng == null) return null;

      if (!lat.isFinite || !lng.isFinite) return null;

      if (lat < -90 || lat > 90) return null;
      if (lng < -180 || lng > 180) return null;

      return LatLng(lat, lng);
    }

    // 1. Pin de un comercio en Google Maps.
    final pin = RegExp(
      r'!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)',
    ).firstMatch(contenido);

    if (pin != null) {
      final resultado = crear(pin.group(1), pin.group(2));
      if (resultado != null) return resultado;
    }

    // 2. Coordenadas del lugar en formato alternativo.
    final pinAlternativo = RegExp(
      r'!2d(-?\d+(?:\.\d+)?)!3d(-?\d+(?:\.\d+)?)',
    ).firstMatch(contenido);

    if (pinAlternativo != null) {
      final resultado = crear(
        pinAlternativo.group(2),
        pinAlternativo.group(1),
      );

      if (resultado != null) return resultado;
    }

    // 3. Parámetros de búsqueda y destino.
    final parametros = RegExp(
      r'(?:[?&])(?:q|query|destination|ll|center)='
      r'(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)',
      caseSensitive: false,
    ).firstMatch(contenido);

    if (parametros != null) {
      final resultado = crear(
        parametros.group(1),
        parametros.group(2),
      );

      if (resultado != null) return resultado;
    }

    // 4. Formato /search/lat,lng y /place/lat,lng.
    final ruta = RegExp(
      r'/(?:search|place)/(-?\d+(?:\.\d+)?),'
      r'\s*(-?\d+(?:\.\d+)?)',
      caseSensitive: false,
    ).firstMatch(contenido);

    if (ruta != null) {
      final resultado = crear(ruta.group(1), ruta.group(2));
      if (resultado != null) return resultado;
    }

    // 5. Coordenadas de la cámara.
    // Se usan solo cuando no se encontró un pin más específico.
    if (permitirCamara) {
      final camara = RegExp(
        r'@(-?\d+(?:\.\d+)?),\s*(-?\d+(?:\.\d+)?)',
      ).firstMatch(contenido);

      if (camara != null) {
        return crear(camara.group(1), camara.group(2));
      }
    }

    return null;
  }
}
