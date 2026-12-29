import 'package:speech_to_text/speech_to_text.dart';

/// Suara menjadi teks. Dipisah dari plugin agar halaman bisa dites tanpa mikrofon.
abstract class SpeechInput {
  /// Mulai mendengarkan. [onText] menerima teks sementara; [onDone] dipanggil saat berhenti.
  /// Mengembalikan false bila pengenalan suara tidak tersedia atau izin ditolak.
  Future<bool> start({required void Function(String text) onText, required void Function() onDone});
  Future<void> stop();
}

class DeviceSpeechInput implements SpeechInput {
  final SpeechToText _speech = SpeechToText();
  void Function()? _onDone;
  bool _ready = false;

  void _finish() {
    final done = _onDone;
    _onDone = null;
    done?.call();
  }

  @override
  Future<bool> start({required void Function(String text) onText, required void Function() onDone}) async {
    // initialize() hanya berlaku sekali, jadi callback status diteruskan lewat _onDone.
    if (!_ready) {
      _ready = await _speech.initialize(
        onStatus: (s) {
          // Tunggu 'done' (bukan 'notListening'): hasil akhir bisa datang sesudah mikrofon berhenti.
          if (s == SpeechToText.doneStatus) _finish();
        },
        onError: (_) => _finish(),
      );
    }
    if (!_ready) return false;
    _onDone = onDone;
    await _speech.listen(
      onResult: (r) => onText(r.recognizedWords),
      listenOptions: SpeechListenOptions(
        localeId: 'id_ID',
        listenFor: const Duration(seconds: 60),
        pauseFor: const Duration(seconds: 4),
        listenMode: ListenMode.dictation,
      ),
    );
    return true;
  }

  @override
  Future<void> stop() => _speech.stop();
}
