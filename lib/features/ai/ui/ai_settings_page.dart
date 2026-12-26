import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/tokens.dart';
import '../../transactions/ui/common.dart';
import '../ai_models.dart';
import '../ai_store.dart';

class AiSettingsPage extends ConsumerWidget {
  const AiSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(aiSettingsProvider);
    final tt = Theme.of(context).textTheme;
    final outline = tt.bodySmall?.copyWith(color: Theme.of(context).colorScheme.outline);

    return Scaffold(
      appBar: AppBar(title: const Text('Asisten AI')),
      body: SafeArea(
        child: ContentWidth(
          child: ListView(
            padding: const EdgeInsets.all(Tk.s16),
            children: [
              Text('Penyedia', style: tt.labelLarge),
              const SizedBox(height: Tk.s8),
              SegmentedButton<AiProvider>(
                showSelectedIcon: false,
                segments: [for (final p in AiProvider.values) ButtonSegment(value: p, label: Text(p.label))],
                selected: {settings.provider},
                onSelectionChanged: (v) => ref.read(aiSettingsProvider.notifier).setProvider(v.first),
              ),
              const SizedBox(height: Tk.s16),
              if (settings.provider != AiProvider.off)
                // Kunci per penyedia: isian Claude dan Gemini tidak saling terbawa.
                _ProviderForm(key: ValueKey(settings.provider), provider: settings.provider),
              const SizedBox(height: Tk.s24),
              Text(
                'Saat dipakai, teks ucapan, nama kategori, dan nama orang dikirim ke penyedia yang dipilih. '
                'Pemakaian API bisa dikenai biaya oleh penyedia. API key disimpan terenkripsi di HP ini saja.\n\n'
                'Claude: buat key di platform.claude.com. Gemini: buat key di aistudio.google.com. '
                'Langganan aplikasi chat tidak otomatis mencakup API.',
                style: outline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProviderForm extends ConsumerStatefulWidget {
  final AiProvider provider;
  const _ProviderForm({super.key, required this.provider});
  @override
  ConsumerState<_ProviderForm> createState() => _ProviderFormState();
}

class _ProviderFormState extends ConsumerState<_ProviderForm> {
  final _key = TextEditingController();
  late final _model = TextEditingController(text: ref.read(aiSettingsProvider).modelFor(widget.provider));
  bool _saved = false;
  bool _busy = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final k = await ref.read(keyStoreProvider).read(widget.provider);
    if (mounted) setState(() => _saved = k != null && k.isNotEmpty);
  }

  @override
  void dispose() {
    _key.dispose();
    _model.dispose();
    super.dispose();
  }

  Future<void> _saveAndTest() async {
    final store = ref.read(keyStoreProvider);
    final p = widget.provider;
    setState(() {
      _busy = true;
      _status = null;
    });
    String status;
    try {
      await ref.read(aiSettingsProvider.notifier).setModel(p, _model.text);
      final typed = _key.text.trim();
      if (typed.isNotEmpty) await store.write(p, typed);
      final key = await store.read(p);
      if (key == null || key.isEmpty) throw const AiException('Isi API key dulu.');
      _key.clear();
      _saved = true;
      await ref
          .read(aiClientProvider)
          .testConnection(provider: p, apiKey: key, model: ref.read(aiSettingsProvider).modelFor(p));
      status = 'Tersimpan. Koneksi berhasil.';
    } on AiException catch (e) {
      status = e.message;
    } catch (_) {
      status = 'Gagal menyimpan API key di perangkat ini.';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _status = status;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _key,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            border: const OutlineInputBorder(),
            labelText: 'API key ${widget.provider.label}',
            helperText: _saved ? 'Sudah tersimpan. Isi hanya untuk mengganti.' : 'Belum diisi.',
          ),
        ),
        const SizedBox(height: Tk.s16),
        TextField(
          controller: _model,
          autocorrect: false,
          decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Model'),
        ),
        const SizedBox(height: Tk.s8),
        Wrap(
          spacing: Tk.s8,
          children: [
            for (final m in widget.provider.suggestedModels)
              ActionChip(label: Text(m), onPressed: () => _model.text = m),
          ],
        ),
        const SizedBox(height: Tk.s16),
        Wrap(
          spacing: Tk.s8,
          children: [
            FilledButton(onPressed: _busy ? null : _saveAndTest, child: const Text('Simpan & tes koneksi')),
            if (_saved)
              TextButton(
                onPressed: _busy
                    ? null
                    : () async {
                        await ref.read(keyStoreProvider).delete(widget.provider);
                        if (mounted) {
                          setState(() {
                            _saved = false;
                            _status = 'API key dihapus.';
                          });
                        }
                      },
                child: const Text('Hapus key'),
              ),
          ],
        ),
        if (_busy) const LinearProgressIndicator(),
        if (_status != null)
          Padding(
            padding: const EdgeInsets.only(top: Tk.s8),
            child: Text(_status!),
          ),
      ],
    );
  }
}
