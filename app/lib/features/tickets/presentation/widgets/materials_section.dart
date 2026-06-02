import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../application/ticket_media_controllers.dart';
import '../../domain/ticket_material.dart';

/// Materials/insumos used on a visit. Add via a small form; offline-first with
/// a "sin enviar" badge on not-yet-synced rows.
class MaterialsSection extends ConsumerWidget {
  const MaterialsSection({super.key, required this.ticketId});

  final String ticketId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(ticketMaterialsControllerProvider(ticketId));
    final materials = async.valueOrNull ?? const <TicketMaterial>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('Materiales (${materials.length})',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Color(0xFF020617))),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _addMaterial(context, ref),
          icon: const Icon(Icons.add),
          label: const Text('Agregar material'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 52)),
        ),
        const SizedBox(height: 10),
        if (materials.isEmpty)
          const Text('Sin materiales cargados.', style: TextStyle(color: Color(0xFF334155), fontSize: 16))
        else
          ...materials.map((m) => _MaterialTile(key: ValueKey(m.localId ?? m.serverId), material: m)),
      ],
    );
  }

  Future<void> _addMaterial(BuildContext context, WidgetRef ref) async {
    final nameCtrl = TextEditingController();
    final skuCtrl = TextEditingController();
    final qtyCtrl = TextEditingController(text: '1');
    final unitCtrl = TextEditingController(text: 'u');
    final formKey = GlobalKey<FormState>();

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          left: 16, right: 16, top: 16,
          bottom: 16 + MediaQuery.of(ctx).viewInsets.bottom,
        ),
        child: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('Nuevo material',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              TextFormField(
                controller: nameCtrl,
                decoration: const InputDecoration(labelText: 'Nombre *'),
                textCapitalization: TextCapitalization.sentences,
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Requerido' : null,
              ),
              const SizedBox(height: 10),
              Row(
                children: <Widget>[
                  Expanded(
                    child: TextFormField(
                      controller: qtyCtrl,
                      decoration: const InputDecoration(labelText: 'Cantidad'),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      validator: (v) {
                        final n = double.tryParse((v ?? '').replaceAll(',', '.'));
                        if (n == null || n <= 0) return '> 0';
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: unitCtrl,
                      decoration: const InputDecoration(labelText: 'Unidad'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: skuCtrl,
                decoration: const InputDecoration(labelText: 'SKU (opcional)'),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () {
                    if (formKey.currentState?.validate() ?? false) {
                      Navigator.of(ctx).pop(true);
                    }
                  },
                  icon: const Icon(Icons.check),
                  label: const Text('Agregar'),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    try {
      if (ok != true) return;
      final qty = double.tryParse(qtyCtrl.text.replaceAll(',', '.')) ?? 1;
      await ref.read(ticketMaterialsControllerProvider(ticketId).notifier).addMaterial(
            name: nameCtrl.text.trim(),
            quantity: qty,
            sku: skuCtrl.text.trim().isEmpty ? null : skuCtrl.text.trim(),
            unit: unitCtrl.text.trim().isEmpty ? null : unitCtrl.text.trim(),
          );
    } finally {
      nameCtrl.dispose();
      skuCtrl.dispose();
      qtyCtrl.dispose();
      unitCtrl.dispose();
    }
  }
}

class _MaterialTile extends StatelessWidget {
  const _MaterialTile({super.key, required this.material});

  final TicketMaterial material;

  @override
  Widget build(BuildContext context) {
    final qtyLabel = material.quantity == material.quantity.roundToDouble()
        ? material.quantity.toInt().toString()
        : material.quantity.toString();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: <Widget>[
          const Icon(Icons.inventory_2_outlined, color: Color(0xFF334155)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(material.name,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Color(0xFF020617))),
                if (material.sku != null && material.sku!.isNotEmpty)
                  Text('SKU ${material.sku}', style: const TextStyle(fontSize: 13, color: Color(0xFF64748B))),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text('$qtyLabel ${material.unit ?? ''}'.trim(),
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Color(0xFF0369A1))),
          if (material.pending) ...<Widget>[
            const SizedBox(width: 8),
            const Icon(Icons.schedule, size: 16, color: Color(0xFFF59E0B)),
          ],
        ],
      ),
    );
  }
}
