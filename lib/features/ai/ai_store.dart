import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/providers.dart';
import 'ai_client.dart';
import 'ai_models.dart';
import 'speech.dart';

/// Tempat menyimpan API key (terenkripsi di perangkat). Dipisah agar bisa dipalsukan saat tes.
abstract class KeyStore {
  Future<String?> read(AiProvider p);
  Future<void> write(AiProvider p, String key);
  Future<void> delete(AiProvider p);
}

class SecureKeyStore implements KeyStore {
  static const _storage = FlutterSecureStorage();
  String _name(AiProvider p) => 'api_key_${p.name}';

  @override
  Future<String?> read(AiProvider p) => _storage.read(key: _name(p));
  @override
  Future<void> write(AiProvider p, String key) => _storage.write(key: _name(p), value: key);
  @override
  Future<void> delete(AiProvider p) => _storage.delete(key: _name(p));
}

final keyStoreProvider = Provider<KeyStore>((ref) => SecureKeyStore());
final aiClientProvider = Provider<AiClient>((ref) => AiClient());
final speechProvider = Provider<SpeechInput>((ref) => DeviceSpeechInput());

/// Penyedia dan model (bukan rahasia; disimpan di SharedPreferences).
class AiSettings {
  final AiProvider provider;
  final Map<AiProvider, String> models;
  const AiSettings(this.provider, this.models);

  String modelFor(AiProvider p) => models[p] ?? p.defaultModel;
  String get model => modelFor(provider);
}

class AiSettingsNotifier extends Notifier<AiSettings> {
  static const _kProvider = 'ai_provider';
  static String _kModel(AiProvider p) => 'ai_model_${p.name}';

  @override
  AiSettings build() {
    final prefs = ref.watch(sharedPrefsProvider);
    return AiSettings(AiProvider.values.asNameMap()[prefs.getString(_kProvider)] ?? AiProvider.off, {
      for (final p in AiProvider.values) p: ?prefs.getString(_kModel(p)),
    });
  }

  Future<void> setProvider(AiProvider p) async {
    state = AiSettings(p, state.models);
    await ref.read(sharedPrefsProvider).setString(_kProvider, p.name);
  }

  /// Model kosong = kembali ke bawaan.
  Future<void> setModel(AiProvider p, String model) async {
    final m = model.trim();
    final models = {...state.models};
    final prefs = ref.read(sharedPrefsProvider);
    if (m.isEmpty) {
      models.remove(p);
      state = AiSettings(state.provider, models);
      await prefs.remove(_kModel(p));
    } else {
      models[p] = m;
      state = AiSettings(state.provider, models);
      await prefs.setString(_kModel(p), m);
    }
  }
}

final aiSettingsProvider = NotifierProvider<AiSettingsNotifier, AiSettings>(AiSettingsNotifier.new);
