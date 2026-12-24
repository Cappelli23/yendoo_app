import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import '../cadete/historial_pedidos_cadete_screen.dart';

class AdminCadetesScreen extends StatefulWidget {
  const AdminCadetesScreen({super.key});

  @override
  State<AdminCadetesScreen> createState() => _AdminCadetesScreenState();
}

class _AdminCadetesScreenState extends State<AdminCadetesScreen> {
  late Future<List<QueryDocumentSnapshot<Map<String, dynamic>>>> _cadetesF;

  @override
  void initState() {
    super.initState();
    _cadetesF = FirebaseFirestore.instance
        .collection('usuarios')
        .where('rol', isEqualTo: 'cadete')
        .get()
        .then((s) => s.docs);
  }

  Future<void> _mostrarHistorial(
    String cadeteId,
    String nombre,
  ) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => HistorialPedidosCadeteScreen(
          cadeteUid: cadeteId,
          verDetalleAntiguo: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Cadetes registrados'),
        backgroundColor: Colors.lightBlue,
        centerTitle: true,
      ),
      body: FutureBuilder<List<QueryDocumentSnapshot<Map<String, dynamic>>>>(
        future: _cadetesF,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }

          final cadetes = snap.data ?? [];
          if (cadetes.isEmpty) {
            return const Center(child: Text('No hay cadetes cargados.'));
          }

          return ListView.separated(
            itemCount: cadetes.length,
            separatorBuilder: (_, __) => const Divider(height: 0),
            itemBuilder: (_, i) {
              final data = cadetes[i].data();
              final nombre = data['nombre'] ?? 'Sin nombre';
              final tel = data['telefono'] ?? '';

              return ListTile(
                leading: const Icon(Icons.delivery_dining, color: Colors.teal),
                title: Text(nombre),
                subtitle: Text('Tel: $tel'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => _mostrarHistorial(cadetes[i].id, nombre),
              );
            },
          );
        },
      ),
    );
  }
}
