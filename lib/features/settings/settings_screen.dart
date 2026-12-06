import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/branding/logo.dart';
import '../../core/router/app_router.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/money.dart';
import '../../data/backup/backup_service.dart';
import '../../data/daos/settings_dao.dart';
import '../../data/providers.dart';
import '../../ingest/parsers/ar_parsing.dart';

/// Last successful backup export, kept in memory only (no persistence).
class LastBackupNotifier extends Notifier<DateTime?> {
  @override
  DateTime? build() => null;

  void mark() => state = DateTime.now();
}

final lastBackupProvider = NotifierProvider<LastBackupNotifier, DateTime?>(
  LastBackupNotifier.new,
);

String _stamp(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

String _stampTime(DateTime d) =>
    '${_stamp(d)} ${d.hour.toString().padLeft(2, '0')}:'
    '${d.minute.toString().padLeft(2, '0')}';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  var _busy = false;

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on BackupException catch (e) {
      _toast(e.message);
    } catch (e) {
      debugPrint('Settings action failed: ${e.runtimeType}');
      _toast('Algo salió mal');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export({required bool csv}) => _run(() async {
    final service = ref.read(backupServiceProvider);
    final text = csv ? await service.exportCsv() : await service.exportJson();
    final name = csv
        ? 'gastos-${_stamp(DateTime.now())}.csv'
        : 'gastos-backup-${_stamp(DateTime.now())}.json';
    final saved = await FilePicker.saveFile(
      fileName: name,
      bytes: utf8.encode(text),
      mimeType: csv ? 'text/csv' : 'application/json',
    );
    if (saved == null) return; // cancelled
    if (!csv) ref.read(lastBackupProvider.notifier).mark();
    _toast(csv ? 'CSV exportado' : 'Backup exportado');
  });

  Future<void> _import() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('¿Importar backup?'),
        content: const Text('Esto reemplaza todos tus datos actuales.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Reemplazar'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(() async {
      final List<int> bytes;
      try {
        final files = await FilePicker.pickFiles();
        if (files.isEmpty) return;
        bytes = await files.first.readAsBytes();
      } finally {
        // file_picker copies the backup (all the data) into the cache.
        await FilePicker.clearTemporaryFiles();
      }
      final String text;
      try {
        text = utf8.decode(bytes);
      } on FormatException {
        throw const BackupException('El archivo no es un backup de Gastos.');
      }
      await ref.read(backupServiceProvider).importJson(text);
      _toast('Backup importado');
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final last = ref.watch(lastBackupProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Ajustes')),
      body: ListView(
        children: [
          const _AppHeader(),
          ListTile(
            leading: const Icon(Icons.help_outline),
            title: const Text('Cómo usar Denario'),
            subtitle: const Text('Tips rápidos para empezar'),
            onTap: () => context.push(Routes.help),
          ),
          ListTile(
            leading: const Icon(Icons.flag_outlined),
            title: const Text('Objetivos'),
            subtitle: const Text('Escalones y años hasta tu objetivo final'),
            onTap: () => context.push(Routes.goals),
          ),
          ListTile(
            leading: const Icon(Icons.event_note_outlined),
            title: const Text('Reflexión de fin de mes'),
            subtitle: const Text('Inversiones y gastos, con Claude'),
            onTap: () => context.push(Routes.reflection),
          ),
          ListTile(
            leading: const Icon(Icons.insights_outlined),
            title: const Text('Analizar con Claude'),
            subtitle: const Text('Gastos hormiga y qué inversión rindió más'),
            onTap: () => context.push(Routes.claude),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text('Color de la app', style: _sectionStyle(theme)),
          ),
          const _PalettePicker(),
          const _UsdRateTile(),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 24, 16, 4),
            child: Text('Datos', style: _sectionStyle(theme)),
          ),
          ListTile(
            leading: const Icon(Icons.upload_file_outlined),
            title: const Text('Exportar backup (JSON)'),
            subtitle: Text(
              last == null
                  ? 'Guardá una copia de todos tus datos'
                  : 'Último backup: ${_stampTime(last)}',
            ),
            enabled: !_busy,
            onTap: () => _export(csv: false),
          ),
          ListTile(
            leading: const Icon(Icons.download_outlined),
            title: const Text('Importar backup'),
            subtitle: const Text('Reemplaza todos tus datos actuales'),
            enabled: !_busy,
            onTap: _import,
          ),
          ListTile(
            leading: const Icon(Icons.table_chart_outlined),
            title: const Text('Exportar CSV'),
            subtitle: const Text('Para abrir en una planilla'),
            enabled: !_busy,
            onTap: () => _export(csv: true),
          ),
          if (_busy) const LinearProgressIndicator(),
        ],
      ),
    );
  }
}

TextStyle? _sectionStyle(ThemeData theme) => theme.textTheme.titleMedium
    ?.copyWith(fontWeight: FontWeight.w600, color: theme.colorScheme.primary);

class _AppHeader extends StatelessWidget {
  const _AppHeader();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        children: [
          const DenarioLogo(size: 64),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Denario',
                  style: theme.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  'Tus datos quedan solo en este teléfono',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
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

/// Cashew-style accent picker: one circle per palette.
class _PalettePicker extends ConsumerWidget {
  const _PalettePicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final stored = ref.watch(themeSeedProvider).value;
    final current = stored ?? kDefaultSeed.toARGB32();
    return SizedBox(
      height: 84,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          for (final p in kPalettes)
            _PaletteDot(
              palette: p,
              selected: p.seed.toARGB32() == current,
              onTap: () => ref
                  .read(settingsDaoProvider)
                  .setValue(
                    SettingsDao.themeSeedKey,
                    p.seed.toARGB32().toString(),
                  ),
            ),
        ],
      ),
    );
  }
}

class _PaletteDot extends StatelessWidget {
  const _PaletteDot({
    required this.palette,
    required this.selected,
    required this.onTap,
  });

  final AppPalette palette;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    // The swatch is the palette's own color, the check readable on it.
    final color = palette.seed;
    final onColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : kDenarioInk;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Semantics(
        button: true,
        selected: selected,
        label: palette.name,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Column(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: color,
                  border: Border.all(
                    color: selected
                        ? Theme.of(context).colorScheme.surface
                        : Colors.transparent,
                    width: 3,
                    strokeAlign: BorderSide.strokeAlignInside,
                  ),
                ),
                foregroundDecoration: selected
                    ? BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(color: color, width: 2),
                      )
                    : null,
                child: selected ? Icon(Icons.check, color: onColor) : null,
              ),
              const SizedBox(height: 6),
              Text(palette.name, style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
        ),
      ),
    );
  }
}

/// Dollar rate used to show dollar wallets in peso totals.
class _UsdRateTile extends ConsumerWidget {
  const _UsdRateTile();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final rate = ref.watch(usdRateProvider).value;
    return ListTile(
      leading: const Icon(Icons.currency_exchange),
      title: const Text('Cotización del dólar'),
      subtitle: Text(
        rate == null
            ? 'Sin cargar: los dólares no se suman a los totales en pesos'
            : 'US\$ 1 = ${formatCents(rate)}',
      ),
      onTap: () async {
        final value = await showDialog<int>(
          context: context,
          builder: (_) => _RateDialog(current: rate),
        );
        if (value == null) return;
        await ref
            .read(settingsDaoProvider)
            .setValue(SettingsDao.usdRateKey, '$value');
      },
    );
  }
}

class _RateDialog extends StatefulWidget {
  const _RateDialog({this.current});

  final int? current;

  @override
  State<_RateDialog> createState() => _RateDialogState();
}

class _RateDialogState extends State<_RateDialog> {
  late final _controller = TextEditingController(
    text: widget.current == null
        ? ''
        : formatCents(widget.current!).replaceAll(RegExp(r'[$\s]'), ''),
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  int? get _value {
    final v = parseArsAmountToCents(_controller.text);
    return v == null || v <= 0 ? null : v;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Cotización del dólar'),
      content: TextField(
        controller: _controller,
        autofocus: true,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[\d.,]'))],
        onChanged: (_) => setState(() {}),
        decoration: const InputDecoration(
          prefixText: r'$ ',
          helperText: r'Cuántos pesos vale US$ 1 (por ejemplo, el blue).',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _value == null
              ? null
              : () => Navigator.pop(context, _value),
          child: const Text('Guardar'),
        ),
      ],
    );
  }
}
