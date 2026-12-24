import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class HistorialPedidosCadeteScreen extends StatefulWidget {
  final String? cadeteUid;
  final bool verDetalleAntiguo;

  const HistorialPedidosCadeteScreen({
    super.key,
    this.cadeteUid,
    this.verDetalleAntiguo = false,
  });

  @override
  State<HistorialPedidosCadeteScreen> createState() =>
      _HistorialPedidosCadeteScreenState();
}

class _HistorialPedidosCadeteScreenState
    extends State<HistorialPedidosCadeteScreen> {
  Stream<QuerySnapshot<Map<String, dynamic>>>? _stream;

  Timer? _reloj;

  static const Color azulYendo = Color(0xFF00AEEF);

  DateTime _horaUruguay(DateTime fecha) =>
      fecha.toUtc().subtract(const Duration(hours: 3));

  DateTime _lunes(DateTime fecha) {
    final dia = DateTime.utc(fecha.year, fecha.month, fecha.day);

    return dia.subtract(
      Duration(days: dia.weekday - DateTime.monday),
    );
  }

  num? _numero(dynamic valor) {
    final numero = valor is num ? valor : num.tryParse(valor?.toString() ?? '');

    if (numero == null || !numero.isFinite || numero < 0) {
      return null;
    }

    return numero;
  }

  String _dinero(num importe) =>
      '\$${importe.toStringAsFixed(importe % 1 == 0 ? 0 : 2)}';

  String _periodo(DateTime lunes) {
    final domingo = lunes.add(const Duration(days: 6));
    final formato = DateFormat('dd/MM/yyyy');
    return '${formato.format(lunes)} - ${formato.format(domingo)}';
  }

  @override
  void initState() {
    super.initState();

    final uid = widget.cadeteUid ?? FirebaseAuth.instance.currentUser?.uid;

    if (uid != null) {
      _stream = FirebaseFirestore.instance
          .collection('usuarios')
          .doc(uid)
          .collection('historial')
          .orderBy('fecha', descending: true)
          .snapshots();
    }

    _reloj = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _reloj?.cancel();
    super.dispose();
  }

  num _total(List<Map<String, dynamic>> pedidos) {
    return pedidos.fold<num>(
      0,
      (suma, e) => suma + (_numero(e['montoCadete']) ?? 0),
    );
  }

  num _totalLluvia(List<Map<String, dynamic>> pedidos) {
    return pedidos.fold<num>(
      0,
      (suma, e) => suma + (_numero(e['plusLluvia']) ?? 0),
    );
  }

  Widget _resumenPrincipal(
    DateTime lunes,
    List<Map<String, dynamic>> pedidos,
  ) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [
            Color(0xFF0095D9),
            Color(0xFF00AEEF),
          ],
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.account_balance_wallet_rounded,
            color: Colors.white,
            size: 34,
          ),
          const SizedBox(height: 12),
          const Text(
            'Ganancias de esta semana',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            _dinero(_total(pedidos)),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 42,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            _periodo(lunes),
            style: const TextStyle(color: Colors.white70),
          ),
          const Divider(color: Colors.white38, height: 28),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Entregas',
                      style: TextStyle(color: Colors.white70),
                    ),
                    Text(
                      '${pedidos.length}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Plus de lluvia incluido',
                      style: TextStyle(color: Colors.white70),
                    ),
                    Text(
                      _dinero(_totalLluvia(pedidos)),
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 24,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _entrega(Map<String, dynamic> datos) {
    final fecha = _horaUruguay(
      (datos['fecha'] as Timestamp).toDate(),
    );

    final monto = _numero(datos['montoCadete'])!;
    final plus = _numero(datos['plusLluvia']) ?? 0;

    final distancia = _numero(datos['distanciaKmMostrable']) ??
        _numero(datos['distancia']) ??
        _numero(datos['distancia_km']);

    return ListTile(
      leading: const Icon(Icons.delivery_dining, color: azulYendo),
      title: Text(
        (datos['localNombre'] ?? datos['nombreLocal'] ?? 'Local').toString(),
        style: const TextStyle(fontWeight: FontWeight.bold),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Cliente: ${datos['cliente'] ?? 'Cliente'}'),
          Text(DateFormat('dd/MM - HH:mm').format(fecha)),
          if (distancia != null)
            Text('Distancia: ${distancia.toStringAsFixed(1)} km'),
          if (plus > 0)
            Text(
              'Plus de lluvia: +${_dinero(plus)}',
              style: const TextStyle(
                color: azulYendo,
                fontWeight: FontWeight.bold,
              ),
            ),
        ],
      ),
      trailing: Text(
        '+${_dinero(monto)}',
        style: const TextStyle(
          color: Colors.green,
          fontSize: 17,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  List<Widget> _detallePorDia(
    List<Map<String, dynamic>> pedidos,
  ) {
    final dias = <DateTime, List<Map<String, dynamic>>>{};

    const nombresDias = [
      'Lunes',
      'Martes',
      'Miércoles',
      'Jueves',
      'Viernes',
      'Sábado',
      'Domingo',
    ];

    for (final pedido in pedidos) {
      final fecha = _horaUruguay(
        (pedido['fecha'] as Timestamp).toDate(),
      );

      final dia = DateTime.utc(
        fecha.year,
        fecha.month,
        fecha.day,
      );

      dias.putIfAbsent(dia, () => []).add(pedido);
    }

    final fechas = dias.keys.toList()..sort((a, b) => b.compareTo(a));

    return [
      for (final fecha in fechas)
        ExpansionTile(
          key: PageStorageKey(
            'dia_${fecha.toIso8601String()}',
          ),
          leading: const Icon(
            Icons.calendar_today_outlined,
            color: azulYendo,
            size: 21,
          ),
          title: Text(
            '${nombresDias[fecha.weekday - 1]} '
            '${DateFormat('dd/MM').format(fecha)}',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
            ),
          ),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${dias[fecha]!.length} entregas'),
              if (_totalLluvia(dias[fecha]!) > 0)
                Text(
                  'Lluvia incluida: ${_dinero(_totalLluvia(dias[fecha]!))}',
                  style: const TextStyle(color: azulYendo),
                ),
            ],
          ),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _dinero(_total(dias[fecha]!)),
                style: const TextStyle(
                  color: Colors.green,
                  fontSize: 18,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.expand_more),
            ],
          ),
          children: [
            for (final pedido in dias[fecha]!) ...[
              const Divider(height: 1),
              _entrega(pedido),
            ],
          ],
        ),
    ];
  }

  Widget _semana(
    String titulo,
    DateTime lunes,
    List<Map<String, dynamic>> pedidos, {
    bool mostrarDetalle = false,
    bool expandido = false,
  }) {
    final periodo = _periodo(lunes);
    final monto = _dinero(_total(pedidos));

    if (!mostrarDetalle) {
      return Card(
        child: ListTile(
          leading: const Icon(
            Icons.calendar_month_outlined,
            color: azulYendo,
          ),
          title: Text(periodo),
          trailing: Text(
            monto,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      );
    }

    return Card(
      child: ExpansionTile(
        key: PageStorageKey(lunes.toIso8601String()),
        initiallyExpanded: expandido,
        title: Text(
          titulo,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          '$periodo\n${pedidos.length} entregas',
        ),
        trailing: Text(
          monto,
          style: const TextStyle(
            fontSize: 18,
            color: Colors.green,
            fontWeight: FontWeight.bold,
          ),
        ),
        children: [
          if (pedidos.isEmpty)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('No se registran entregas.'),
            ),
          ..._detallePorDia(pedidos),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_stream == null) {
      return const Scaffold(
        body: Center(child: Text('Usuario no autenticado.')),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mis ganancias'),
      ),
      body: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
        stream: _stream,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Text('No se pudo consultar el historial.'),
            );
          }

          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          final hoy = _horaUruguay(DateTime.now());
          final actual = _lunes(hoy);
          final anterior = actual.subtract(const Duration(days: 7));

          final semanas = <DateTime, List<Map<String, dynamic>>>{};

          var registrosInvalidos = 0;

          for (final doc in snapshot.data!.docs) {
            final datos = doc.data();
            final fecha = datos['fecha'];
            final monto = _numero(datos['montoCadete']);

            if (fecha is! Timestamp || monto == null) {
              registrosInvalidos++;
              continue;
            }

            final semana = _lunes(
              _horaUruguay(fecha.toDate()),
            );

            if (semana.isAfter(actual)) {
              registrosInvalidos++;
              continue;
            }

            semanas.putIfAbsent(semana, () => []).add(datos);
          }

          final pedidosActuales = semanas[actual] ?? [];
          final pedidosAnteriores = semanas[anterior] ?? [];

          final antiguas = semanas.keys
              .where((s) => s.isBefore(anterior))
              .toList()
            ..sort((a, b) => b.compareTo(a));

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (snapshot.data!.metadata.isFromCache)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: Text(
                    'Mostrando los ultimos datos disponibles.',
                    style: TextStyle(color: Colors.orange),
                  ),
                ),
              if (registrosInvalidos > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    '$registrosInvalidos registros requieren revision.',
                    style: const TextStyle(color: Colors.red),
                  ),
                ),
              _resumenPrincipal(actual, pedidosActuales),
              const SizedBox(height: 20),
              _semana(
                'Semana actual',
                actual,
                pedidosActuales,
                mostrarDetalle: true,
                expandido: true,
              ),
              const SizedBox(height: 8),
              _semana(
                'Semana anterior',
                anterior,
                pedidosAnteriores,
                mostrarDetalle: true,
              ),
              if (antiguas.isNotEmpty) ...[
                const SizedBox(height: 22),
                const Text(
                  'Semanas anteriores',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 10),
                for (final semana in antiguas)
                  _semana(
                    'Historial semanal',
                    semana,
                    semanas[semana]!,
                    mostrarDetalle: widget.verDetalleAntiguo,
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}
