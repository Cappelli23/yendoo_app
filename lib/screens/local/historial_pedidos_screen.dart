import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class HistorialPedidosScreen extends StatefulWidget {
  final String localId;
  const HistorialPedidosScreen({super.key, required this.localId});

  @override
  State<HistorialPedidosScreen> createState() => _HistorialPedidosScreenState();
}

class _HistorialPedidosScreenState extends State<HistorialPedidosScreen> {
  late final Stream<DocumentSnapshot<Map<String, dynamic>>> _saldo;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _movimientos;
  late final Stream<QuerySnapshot<Map<String, dynamic>>> _historial;

  @override
  void initState() {
    super.initState();
    final local =
        FirebaseFirestore.instance.collection('usuarios').doc(widget.localId);
    _saldo = local.snapshots();
    _movimientos = local
        .collection('movimientosSaldo')
        .orderBy('fecha', descending: true)
        .limit(200)
        .snapshots();
    _historial = local
        .collection('historial')
        .orderBy('fecha', descending: true)
        .limit(200)
        .snapshots();
  }

  num? _numero(dynamic value) {
    final n = value is num ? value : num.tryParse(value?.toString() ?? '');
    return n != null && n.isFinite ? n : null;
  }

  String _pesos(num value) =>
      '\$${NumberFormat('#,##0.##', 'es_UY').format(value)}';
  String _texto(dynamic value) => value is String ? value.trim() : '';
  DateTime? _fecha(dynamic value) => value is Timestamp ? value.toDate() : null;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Historial de pedidos')),
      body: Column(
        children: [
          StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: _saldo,
            builder: (context, snapshot) {
              final saldo = _numero(snapshot.data?.data()?['saldo']);
              return ListTile(
                leading: const Icon(Icons.account_balance_wallet_outlined),
                title: const Text('Saldo disponible'),
                subtitle: Text(
                    snapshot.hasError
                        ? 'No se pudo consultar el saldo'
                        : saldo == null
                            ? 'Saldo no disponible'
                            : _pesos(saldo),
                    style: const TextStyle(
                        fontSize: 24, fontWeight: FontWeight.bold)),
              );
            },
          ),
          const Divider(height: 1),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: _movimientos,
              builder: (context, movimientos) {
                if (movimientos.hasError) {
                  return const Center(
                      child: Text(
                          'No se pudieron consultar los movimientos de saldo.'));
                }
                if (!movimientos.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final docs = movimientos.data!.docs;
                if (docs.isEmpty) {
                  return const Center(
                      child: Text('No hay movimientos de saldo registrados.'));
                }
                return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: _historial,
                  builder: (context, historial) {
                    final porPedido = <String, Map<String, dynamic>>{};
                    for (final doc in historial.data?.docs ??
                        <QueryDocumentSnapshot<Map<String, dynamic>>>[]) {
                      final data = doc.data();
                      porPedido[doc.id] = data;
                      final id = _texto(data['pedidoId']);
                      if (id.isNotEmpty) porPedido[id] = data;
                    }
                    final grupos = <String,
                        List<QueryDocumentSnapshot<Map<String, dynamic>>>>{};
                    for (final doc in docs) {
                      final fecha = _fecha(doc.data()['fecha']);
                      final dia = fecha == null
                          ? 'Sin fecha'
                          : DateFormat('yyyy-MM-dd').format(fecha);
                      grupos.putIfAbsent(dia, () => []).add(doc);
                    }
                    return ListView(
                      children: [
                        if (historial.hasError)
                          const Padding(
                              padding: EdgeInsets.all(12),
                              child: Text(
                                  'No se pudieron consultar los datos de las entregas. Los importes de saldo se muestran igualmente.')),
                        if (docs.length == 200)
                          const Padding(
                              padding: EdgeInsets.all(12),
                              child: Text(
                                  'Últimos 200 movimientos. El día más antiguo puede estar incompleto.')),
                        for (final entry in grupos.entries)
                          _grupo(entry.key, entry.value, porPedido),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _grupo(
      String dia,
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      Map<String, Map<String, dynamic>> porPedido) {
    num gastos = 0, recargas = 0, devoluciones = 0;
    int pedidos = 0;
    for (final doc in docs) {
      final data = doc.data();
      final monto = _numero(data['monto']);
      if (monto == null) continue;
      if (data['tipo'] == 'descuento_pedido' && monto < 0) {
        gastos += monto.abs();
        pedidos++;
      } else if (data['tipo'] == 'recarga' && monto > 0) {
        recargas += monto;
      } else if (data['tipo'] == 'devolucion_pedido' && monto > 0) {
        devoluciones += monto;
      }
    }
    final fechaBonita = dia == 'Sin fecha'
        ? dia
        : DateFormat('dd/MM/yyyy').format(DateTime.parse(dia));
    return ExpansionTile(
      title: Text(fechaBonita,
          style: const TextStyle(fontWeight: FontWeight.bold)),
      subtitle: Text('Pedidos cobrados: $pedidos · Gastos: ${_pesos(gastos)}'),
      children: [
        for (final doc in docs) _movimiento(doc, porPedido),
        Padding(
          padding: const EdgeInsets.all(16),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Recargas: +${_pesos(recargas)}',
                style: const TextStyle(color: Colors.green)),
            Text('Gastos: -${_pesos(gastos)}',
                style: const TextStyle(color: Colors.red)),
            Text('Devoluciones: +${_pesos(devoluciones)}',
                style: const TextStyle(color: Colors.green)),
          ]),
        ),
      ],
    );
  }

  Widget _movimiento(QueryDocumentSnapshot<Map<String, dynamic>> doc,
      Map<String, Map<String, dynamic>> porPedido) {
    final data = doc.data();
    final tipo = _texto(data['tipo']);
    final monto = _numero(data['monto']);
    final fecha = _fecha(data['fecha']);
    final hora = fecha == null
        ? 'Hora no disponible'
        : '${DateFormat('HH:mm').format(fecha)} hs';
    final id = _texto(data['pedidoId']);
    final pedido = porPedido[id];
    final cliente = _texto(pedido?['cliente'] ??
        pedido?['clienteNombre'] ??
        data['cliente'] ??
        data['clienteNombre']);
    final cadete = _texto(pedido?['cadeteNombre'] ?? data['cadeteNombre']);
    final descuento = tipo == 'descuento_pedido';
    final color = monto == null || monto == 0
        ? Colors.grey
        : monto < 0
            ? Colors.red
            : Colors.green;
    final titulo = descuento
        ? 'Cliente: ${cliente.isEmpty ? 'No disponible' : cliente}'
        : tipo == 'recarga'
            ? 'Recarga de saldo'
            : tipo == 'devolucion_pedido'
                ? 'Devolución de saldo'
                : 'Movimiento de saldo';
    return ListTile(
      leading: Icon(
          descuento
              ? Icons.receipt_long
              : Icons.account_balance_wallet_outlined,
          color: color),
      title: Text(titulo),
      subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (descuento)
          Text('Cadete: ${cadete.isEmpty ? 'No disponible' : cadete}'),
        Text(hora),
        if (descuento) const Text('Descuento de saldo'),
      ]),
      trailing: Text(
          monto == null
              ? 'Sin importe'
              : '${monto < 0 ? '-' : monto > 0 ? '+' : ''}${_pesos(monto.abs())}',
          style: TextStyle(color: color, fontWeight: FontWeight.bold)),
    );
  }
}
