import 'package:flutter/material.dart';

class GananciaCadeteWidget extends StatelessWidget {
  final int monto;
  final Map datos;

  const GananciaCadeteWidget({
    super.key,
    required this.monto,
    required this.datos,
  });

  int _numero(dynamic valor, {int defecto = 0}) {
    if (valor is num && valor.isFinite && valor >= 0 && valor % 1 == 0) {
      return valor.toInt();
    }

    return defecto;
  }

  @override
  Widget build(BuildContext context) {
    final porcentaje = _numero(
      datos['porcentajeFeriado'],
      defecto: 100,
    );

    final lluvia = _numero(datos['plusLluvia']);
    final tarifaBase = _numero(datos['tarifaBase']);

    final feriado = porcentaje > 100;

    final adicionalCadete =
        tarifaBase >= 15 ? monto - (tarifaBase - 15) - lluvia : 0;

    if (!feriado && lluvia == 0) {
      return Text(
        'Pago al cadete: \$$monto',
        style: const TextStyle(
          fontWeight: FontWeight.w700,
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.green.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (feriado) ...[
            Text(
              'TARIFA DE FERIADO x${porcentaje / 100}',
              style: const TextStyle(
                color: Colors.deepOrange,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (adicionalCadete > 0)
              Text('Plus de feriado: +\$$adicionalCadete'),
          ],
          if (lluvia > 0)
            Text(
              'Plus de lluvia: +\$$lluvia',
              style: const TextStyle(
                color: Color(0xFF00AEEF),
                fontWeight: FontWeight.bold,
              ),
            ),
          const SizedBox(height: 6),
          Text(
            'Tu ganancia: \$$monto',
            style: const TextStyle(
              color: Colors.green,
              fontSize: 21,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}
