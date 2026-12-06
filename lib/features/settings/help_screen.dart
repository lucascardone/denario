import 'package:flutter/material.dart';

/// Short tips for new users. One line or two each; no manual.
const _tips = <(IconData, String, String)>[
  (
    Icons.share_outlined,
    'Cargá desde Mercado Pago',
    'En el comprobante tocá Compartir y elegí Denario. Revisá y tocá Guardar.',
  ),
  (
    Icons.fact_check_outlined,
    'Lo que se te pasó, con MAGO',
    'Debajo del resumen del mes tocá ¿Se te pasó algo?: copiás un pedido a '
        'MAGO en Mercado Pago, volvés con su respuesta y agregás o corregís '
        'lo que falte.',
  ),
  (
    Icons.add_circle_outline,
    'Cargá a mano',
    'Tocá Agregar. Arriba elegís gasto, ingreso o transferencia entre tus '
        'billeteras.',
  ),
  (
    Icons.account_balance_wallet_outlined,
    'Billeteras',
    'Poné cuánto tenés en cada una. Si el saldo no coincide, editalo: no se '
        'crea ningún gasto.',
  ),
  (
    Icons.calendar_month_outlined,
    'Un mes por pestaña',
    'Deslizá a los costados para ver el resumen de cada mes y en qué se fue '
        'la plata.',
  ),
  (
    Icons.swipe_left_outlined,
    'Editá rápido',
    'Deslizá un movimiento a la izquierda para borrarlo. Mantenelo apretado '
        'para elegir varios y cambiarles la categoría o la billetera.',
  ),
  (
    Icons.auto_awesome_outlined,
    'Aprende tus categorías',
    'Cuando corregís la categoría de un comercio o persona, la próxima vez '
        'la sugiere sola.',
  ),
  (
    Icons.trending_up,
    'Inversiones',
    'Creá una billetera de tipo Inversiones (ej. IOL). Pasale plata con una '
        'transferencia y cada tanto tocá Actualizar valor para ver cuánto '
        'ganaste.',
  ),
  (
    Icons.sync,
    'Portfolio de IOL',
    'En la billetera de inversión tocá Actualizar desde IOL: Claude lee tu '
        'cuenta, copiás su respuesta y la aplicás. Consultar a Claude revisa '
        'tus inversiones y propone operaciones, que siempre confirmás vos. '
        'Activá el conector de IOL solo en esas charlas para no gastar tokens.',
  ),
  (
    Icons.flag_outlined,
    'Objetivos',
    'En Inicio ves a cuántos años estás de tu objetivo final y por qué. Son '
        'proyecciones con supuestos que podés cambiar.',
  ),
  (
    Icons.event_note_outlined,
    'Reflexión de fin de mes',
    'Cerrá cada mes con Claude: una charla de inversiones, cuyos aprendizajes '
        'mejoran tus consultas, y otra de gastos, con notas en el mes.',
  ),
  (
    Icons.insights_outlined,
    'Analizá con Claude',
    'En Ajustes armá un informe y pegalo en Claude: te marca gastos hormiga '
        'y qué inversión rindió más.',
  ),
  (
    Icons.lock_outline,
    'Tus datos son tuyos',
    'Todo queda en este teléfono. Exportá un backup seguido desde Ajustes.',
  ),
];

class HelpScreen extends StatelessWidget {
  const HelpScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Cómo usar Denario')),
      body: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        itemCount: _tips.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (context, i) {
          final (icon, title, text) = _tips[i];
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, color: scheme.onPrimaryContainer),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          text,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
