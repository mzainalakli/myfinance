import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'ai_models.dart';

/// Panggilan ke penyedia AI. Claude dan Gemini tidak punya SDK resmi untuk Dart, jadi HTTP langsung.
class AiClient {
  final http.Client _http;
  final Duration timeout;
  AiClient([http.Client? client, this.timeout = const Duration(seconds: 60)]) : _http = client ?? http.Client();

  static const _anthropicVersion = '2026-10-21';
  static const _claudeBase = 'https://api.anthropic.com/v1';
  static const _geminiBase = 'https://generativelanguage.googleapis.com/v1beta';

  Map<String, String> _claudeHeaders(String key) => {
    'x-api-key': key,
    'anthropic-version': _anthropicVersion,
    'content-type': 'application/json',
  };

  Map<String, String> _geminiHeaders(String key) => {'x-goog-api-key': key, 'content-type': 'application/json'};

  /// Model yang mendukung pengalihan otomatis bila permintaan ditolak filter keamanan.
  static bool _supportsFallback(String model) => RegExp(r'^claude-(fable-5|opus-5|sonnet-5-[56])').hasMatch(model);

  /// Ubah ucapan menjadi usulan catatan.
  Future<List<AiDraft>> extract({
    required AiProvider provider,
    required String apiKey,
    required String model,
    required String text,
    required AiContext context,
  }) async {
    final answer = switch (provider) {
      AiProvider.claude => await _claude(apiKey, model, text, context),
      AiProvider.gemini => await _gemini(apiKey, model, text, context),
      AiProvider.off => throw const AiException('Asisten AI belum diaktifkan.'),
    };
    return parseAiDrafts(answer, context);
  }

  /// Cek API key dan nama model tanpa membuat jawaban (tidak ditagih per token).
  Future<void> testConnection({required AiProvider provider, required String apiKey, required String model}) async {
    final id = Uri.encodeComponent(model);
    await _send(
      () => switch (provider) {
        AiProvider.claude => _http.get(Uri.parse('$_claudeBase/models/$id'), headers: _claudeHeaders(apiKey)),
        AiProvider.gemini => _http.get(Uri.parse('$_geminiBase/models/$id'), headers: _geminiHeaders(apiKey)),
        AiProvider.off => throw const AiException('Pilih penyedia AI dulu.'),
      },
    );
  }

  Future<String> _claude(String key, String model, String text, AiContext c) async {
    final fallback = _supportsFallback(model);
    final body = <String, dynamic>{
      'model': model,
      'max_tokens': 16000,
      'system': aiSystemPrompt(c),
      'messages': [
        {'role': 'user', 'content': text},
      ],
      'output_config': {
        // Ekstraksi sederhana: effort rendah agar cepat dan hemat. Haiku 4.5 tidak mengenal effort.
        if (!model.startsWith('claude-haiku-4')) 'effort': 'low',
        'format': {'type': 'json_schema', 'schema': aiSchema()},
      },
      if (fallback) 'fallbacks': 'default',
    };
    final json = await _send(
      () => _http.post(
        Uri.parse('$_claudeBase/messages'),
        headers: {..._claudeHeaders(key), if (fallback) 'anthropic-beta': 'server-side-fallback-2026-07-01'},
        body: jsonEncode(body),
      ),
    );
    final stop = json['stop_reason'];
    if (stop == 'refusal') throw const AiException('AI menolak permintaan ini. Coba kalimat lain.');
    if (stop != 'end_turn') throw const AiException('Jawaban AI tidak lengkap. Coba lagi.');
    final blocks = [
      for (final b in (json['content'] as List? ?? const []))
        if (b is Map && b['type'] == 'text') b['text'] as String,
    ];
    if (blocks.isEmpty) throw const AiException('AI tidak memberi jawaban. Coba lagi.');
    return blocks.last;
  }

  Future<String> _gemini(String key, String model, String text, AiContext c) async {
    final body = {
      'systemInstruction': {
        'parts': [
          {'text': aiSystemPrompt(c)},
        ],
      },
      'contents': [
        {
          'role': 'user',
          'parts': [
            {'text': text},
          ],
        },
      ],
      'generationConfig': {
        'responseMimeType': 'application/json',
        'responseJsonSchema': aiSchema(),
        'maxOutputTokens': 16000,
      },
    };
    final json = await _send(
      () => _http.post(
        Uri.parse('$_geminiBase/models/${Uri.encodeComponent(model)}:generateContent'),
        headers: _geminiHeaders(key),
        body: jsonEncode(body),
      ),
    );
    final candidates = json['candidates'];
    if (candidates is! List || candidates.isEmpty) {
      throw const AiException('AI tidak memberi jawaban. Coba kalimat lain.');
    }
    final first = candidates.first as Map;
    if (first['finishReason'] != 'STOP') throw const AiException('Jawaban AI tidak lengkap. Coba lagi.');
    final parts = (first['content'] as Map?)?['parts'] as List? ?? const [];
    final out = [
      for (final p in parts)
        if (p is Map && p['thought'] != true && p['text'] is String) p['text'] as String,
    ].join();
    if (out.isEmpty) throw const AiException('AI tidak memberi jawaban. Coba lagi.');
    return out;
  }

  Future<Map<String, dynamic>> _send(Future<http.Response> Function() request) async {
    final http.Response r;
    try {
      r = await request().timeout(timeout);
    } on AiException {
      rethrow;
    } on TimeoutException {
      throw const AiException('AI terlalu lama menjawab. Coba lagi.');
    } catch (_) {
      // Pesan asli bisa memuat URL/header: jangan ditampilkan.
      throw const AiException('Tidak bisa terhubung. Periksa internet.');
    }
    Object? json;
    try {
      json = jsonDecode(utf8.decode(r.bodyBytes));
    } on FormatException {
      json = null;
    }
    if (r.statusCode == 200 && json is Map<String, dynamic>) return json;
    final error = json is Map ? json['error'] : null;
    final detail = error is Map && error['message'] is String ? '\n${error['message']}' : '';
    throw AiException(switch (r.statusCode) {
      401 || 403 => 'API key ditolak.$detail',
      404 => 'Model tidak ditemukan.$detail',
      429 => 'Batas pemakaian API tercapai. Coba lagi nanti.$detail',
      >= 500 => 'Layanan AI sedang bermasalah (${r.statusCode}). Coba lagi.',
      _ => 'Permintaan gagal (${r.statusCode}).$detail',
    });
  }
}
