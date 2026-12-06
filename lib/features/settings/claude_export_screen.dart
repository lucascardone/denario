import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/database_provider.dart';
import '../../data/export/claude_report.dart';

final claudeReportProvider = Provider<ClaudeReportService>(
  (ref) => ClaudeReportService(ref.watch(appDatabaseProvider)),
);

/// Builds a report of income, expenses and investments to hand to Claude.
class ClaudeExportScreen extends ConsumerStatefulWidget {
  const ClaudeExportScreen({super.key});

  @override
  ConsumerState<ClaudeExportScreen> createState() => _ClaudeExportScreenState();
}

class _ClaudeExportScreenState extends ConsumerState<ClaudeExportScreen> {
  int? _months = 6;
  var _hidePeople = true;
  var _busy = false;

  void _toast(String text) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));

  Future<String> _build() => ref
      .read(claudeReportProvider)
      .build(months: _months, hidePeople: _hidePeople);

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (e) {
      debugPrint('Claude export failed: ${e.runtimeType}');
      _toast('No se pudo armar el informe');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy() => _run(() async {
    await Clipboard.setData(ClipboardData(text: await _build()));
    _toast('Copiado. Abrí Claude y pegalo en un chat nuevo');
  });

  Future<void> _save() => _run(() async {
    final text = await _build();
    final now = DateTime.now();
    final stamp =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final saved = await FilePicker.saveFile(
      fileName: 'gastos-para-claude-$stamp.md',
      bytes: utf8.encode(text),
      mimeType: 'text/markdown',
    );
    if (saved != null) _toast('Archivo guardado. Adjuntalo en Claude');
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Analizar con Claude')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Arma un informe con tus ingresos, gastos e inversiones, y le pide '
            'a Claude que te diga qué inversiones rindieron más, cuáles son '
            'tus gastos hormiga y qué conviene ajustar.',
            style: theme.textTheme.bodyLarge,
          ),
          const SizedBox(height: 20),
          Text('Período', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<int?>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: 3, label: Text('3 meses')),
              ButtonSegment(value: 6, label: Text('6 meses')),
              ButtonSegment(value: 12, label: Text('1 año')),
              ButtonSegment(value: null, label: Text('Todo')),
            ],
            selected: {_months},
            onSelectionChanged: (s) => setState(() => _months = s.first),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Ocultar nombres de personas'),
            subtitle: const Text(
              'Las transferencias a personas salen como "Persona 1", '
              '"Persona 2"… Los comercios se mantienen.',
            ),
            value: _hidePeople,
            onChanged: (v) => setState(() => _hidePeople = v),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : _copy,
            icon: const Icon(Icons.copy_all),
            label: const Text('Copiar para pegar en Claude'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            onPressed: _busy ? null : _save,
            icon: const Icon(Icons.save_alt),
            label: const Text('Guardar archivo (.md)'),
          ),
          if (_busy) ...[
            const SizedBox(height: 16),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 24),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: scheme.secondaryContainer.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.lock_outline,
                  size: 20,
                  color: scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'La app no manda nada sola: el informe sale solo cuando '
                    'vos lo pegás o lo adjuntás. Incluye tus movimientos, así '
                    'que compartilo solo donde quieras.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSecondaryContainer,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
