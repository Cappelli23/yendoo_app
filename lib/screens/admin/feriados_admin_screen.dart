import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

class FeriadosAdminScreen extends StatefulWidget {
  const FeriadosAdminScreen({super.key});

  @override
  State<FeriadosAdminScreen> createState() => _FeriadosAdminScreenState();
}

class _FeriadosAdminScreenState extends State<FeriadosAdminScreen> {
  final _doc = FirebaseFirestore.instance
      .collection('configuracionYendo')
      .doc('feriados');

  bool _guardando = false;

  Future<void> _configurar(
    bool activo,
    int porcentaje,
  ) async {
    final formulario = GlobalKey<FormState>();
    var nuevoActivo = activo;
    var nuevoPorcentaje = porcentaje.toString();

    final resultado = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, actualizar) => AlertDialog(
          title: const Text('Configurar modo feriado'),
          content: Form(
            key: formulario,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Activar modo feriado'),
                    value: nuevoActivo,
                    onChanged: (valor) {
                      actualizar(() => nuevoActivo = valor);
                    },
                  ),
                  const SizedBox(height: 15),
                  TextFormField(
                    initialValue: nuevoPorcentaje,
                    keyboardType: TextInputType.number,
                    onChanged: (valor) {
                      nuevoPorcentaje = valor;
                    },
                    decoration: const InputDecoration(
                      labelText: 'Porcentaje de tarifa',
                      suffixText: '%',
                      border: OutlineInputBorder(),
                      helperText: '200% equivale al doble.',
                    ),
                    validator: (valor) {
                      final numero = int.tryParse(valor ?? '');

                      if (numero == null || numero < 100 || numero > 300) {
                        return 'Ingresa entre 100 y 300.';
                      }

                      return null;
                    },
                  ),
                  const SizedBox(height: 15),
                  const Text(
                    'Se aplicara a todos los locales de Yendo.',
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (formulario.currentState?.validate() != true) {
                  return;
                }

                Navigator.pop(ctx, <String, dynamic>{
                  'activo': nuevoActivo,
                  'porcentaje': int.parse(nuevoPorcentaje),
                });
              },
              child: const Text('Guardar'),
            ),
          ],
        ),
      ),
    );

    if (!mounted || resultado == null) return;

    setState(() => _guardando = true);

    try {
      await _doc.set({
        ...resultado,
        'actualizadoEn': FieldValue.serverTimestamp(),
      });

      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Configuracion guardada.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _guardando = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    const azul = Color(0xFF00AEEF);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Modo feriado'),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: _doc.snapshots(),
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return const Center(
              child: Text('No se pudo leer la configuracion.'),
            );
          }

          if (!snapshot.hasData) {
            return const Center(
              child: CircularProgressIndicator(),
            );
          }

          final datos = snapshot.data?.data() ?? {};
          final activo = datos['activo'] == true;
          final valor = datos['porcentaje'];

          final porcentaje =
              valor is int && valor >= 100 && valor <= 300 ? valor : 200;

          final factor = activo ? porcentaje / 100 : 1.0;

          final total = (80 * factor).round();
          final yendo = (15 * factor).floor();
          final cadete = total - yendo;

          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  color: activo ? azul : Colors.grey.shade700,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: Column(
                  children: [
                    const Icon(
                      Icons.calendar_month_rounded,
                      color: Colors.white,
                      size: 46,
                    ),
                    const SizedBox(height: 14),
                    Text(
                      activo ? 'FERIADO ACTIVADO' : 'DESACTIVADO',
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 20,
                      ),
                    ),
                    Text(
                      'Multiplicador x${porcentaje / 100}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Card(
                child: Column(
                  children: [
                    const ListTile(
                      title: Text('Ejemplo de envio de 1 km'),
                    ),
                    ListTile(
                      title: const Text('Costo para el local'),
                      trailing: Text('\$$total'),
                    ),
                    ListTile(
                      title: const Text('Ganancia del cadete'),
                      trailing: Text('\$$cadete'),
                    ),
                    ListTile(
                      title: const Text('Ganancia de Yendo'),
                      trailing: Text('\$$yendo'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed:
                    _guardando ? null : () => _configurar(activo, porcentaje),
                icon: const Icon(Icons.settings),
                label: const Text('Configurar modo feriado'),
              ),
            ],
          );
        },
      ),
    );
  }
}
