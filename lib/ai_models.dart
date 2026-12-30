import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'brand.dart';
import 'i18n.dart';

enum AiProvider { gemini, openai }

/// إعدادات مزوّد الذكاء الاصطناعي. المفتاح يبقى على الجهاز فقط.
class AiSettings {
  AiSettings({
    this.provider = AiProvider.gemini,
    this.key = '',
    this.baseUrl = '',
    this.model = '',
  });

  final AiProvider provider;
  final String key;
  final String baseUrl;
  final String model;

  static const geminiBase = 'https://generativelanguage.googleapis.com/v1beta';
  static const openaiBase = 'https://api.openai.com/v1';

  static const _kProvider = 'ai_provider';
  static const _kKey = 'ai_key';
  static const _kBase = 'ai_base';
  static const _kModel = 'ai_model';

  bool get ready => key.trim().isNotEmpty;

  String get resolvedBase {
    final raw = baseUrl.trim();
    if (raw.isEmpty) {
      return provider == AiProvider.gemini ? geminiBase : openaiBase;
    }
    return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  }

  AiSettings copyWith({
    AiProvider? provider,
    String? key,
    String? baseUrl,
    String? model,
  }) =>
      AiSettings(
        provider: provider ?? this.provider,
        key: key ?? this.key,
        baseUrl: baseUrl ?? this.baseUrl,
        model: model ?? this.model,
      );

  static Future<AiSettings> load() async {
    try {
      final values = await Future.wait([
        store.read(key: _kProvider),
        store.read(key: _kKey),
        store.read(key: _kBase),
        store.read(key: _kModel),
      ]);
      return AiSettings(
        provider: values[0] == 'openai' ? AiProvider.openai : AiProvider.gemini,
        key: values[1] ?? '',
        baseUrl: values[2] ?? '',
        model: values[3] ?? '',
      );
    } catch (_) {
      return AiSettings();
    }
  }

  Future<void> save() async {
    try {
      await store.write(
          key: _kProvider,
          value: provider == AiProvider.openai ? 'openai' : 'gemini');
      await store.write(key: _kKey, value: key.trim());
      await store.write(key: _kBase, value: baseUrl.trim());
      await store.write(key: _kModel, value: model.trim());
    } catch (_) {
      // التخزين الآمن غير متاح (مثلًا في الاختبارات)؛ لا نُفشل الحفظ.
    }
  }
}

class AiMessage {
  AiMessage(this.role, this.text);
  final String role; // user أو assistant
  final String text;
  bool get isUser => role == 'user';
}

class AiException implements Exception {
  AiException(this.message, {this.status = 0});
  final String message;
  final int status;
  @override
  String toString() => message;
}

/// ما تحتاجه الواجهة من أي مزوّد. مفصولة لتُختبر الواجهة دون شبكة.
abstract class AiEngine {
  Stream<String> stream({
    required String system,
    required List<AiMessage> messages,
    int maxTokens,
  });

  /// أسماء النماذج المتاحة لهذا المفتاح، من المزوّد نفسه.
  Future<List<String>> models();

  /// يقطع الاتصال الجاري.
  void cancel();
}

class AiClient implements AiEngine {
  AiClient(this.settings);
  final AiSettings settings;

  http.Client? _client;

  @override
  void cancel() {
    _client?.close();
    _client = null;
  }

  Map<String, String> get _authHeaders => settings.provider == AiProvider.gemini
      ? {'x-goog-api-key': settings.key.trim()}
      : {'Authorization': 'Bearer ${settings.key.trim()}'};

  @override
  Future<List<String>> models() async {
    final client = http.Client();
    try {
      final uri = settings.provider == AiProvider.gemini
          ? Uri.parse('${settings.resolvedBase}/models?pageSize=200')
          : Uri.parse('${settings.resolvedBase}/models');
      final res = await client
          .get(uri, headers: {..._authHeaders, 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 30));
      if (res.statusCode >= 300) throw _error(res);
      final data = jsonDecode(utf8.decode(res.bodyBytes));
      final raw = data is Map ? data['models'] ?? data['data'] : null;
      final names = <String>[];
      if (raw is List) {
        for (final m in raw) {
          if (m is! Map) continue;
          final id = '${m['name'] ?? m['id'] ?? ''}';
          if (id.isEmpty) continue;
          names.add(id.replaceFirst('models/', ''));
        }
      }
      return names;
    } finally {
      client.close();
    }
  }

  @override
  Stream<String> stream({
    required String system,
    required List<AiMessage> messages,
    int maxTokens = 8192,
  }) async* {
    final client = http.Client();
    _client = client;
    try {
      final request = settings.provider == AiProvider.gemini
          ? _geminiRequest(system, messages, maxTokens)
          : _openAiRequest(system, messages, maxTokens);
      final response =
          await client.send(request).timeout(const Duration(seconds: 90));
      if (response.statusCode >= 300) {
        final body = await response.stream.bytesToString();
        throw _errorFrom(response.statusCode, body);
      }
      await for (final data in _sse(response.stream)) {
        if (data == '[DONE]') break;
        final text = settings.provider == AiProvider.gemini
            ? _geminiDelta(data)
            : _openAiDelta(data);
        if (text != null && text.isNotEmpty) yield text;
      }
    } finally {
      client.close();
      if (identical(_client, client)) _client = null;
    }
  }

  http.Request _geminiRequest(String system, List<AiMessage> messages, int max) {
    final model = settings.model.trim().isEmpty
        ? 'gemini-2.0-flash'
        : settings.model.trim();
    final uri = Uri.parse(
        '${settings.resolvedBase}/models/$model:streamGenerateContent?alt=sse');
    final body = <String, dynamic>{
      if (system.isNotEmpty)
        'system_instruction': {
          'parts': [
            {'text': system}
          ]
        },
      'contents': [
        for (final m in messages)
          {
            'role': m.isUser ? 'user' : 'model',
            'parts': [
              {'text': m.text}
            ],
          }
      ],
      'generationConfig': {'temperature': 0.3, 'maxOutputTokens': max},
    };
    return http.Request('POST', uri)
      ..headers.addAll({
        ..._authHeaders,
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
      })
      ..body = jsonEncode(body);
  }

  http.Request _openAiRequest(String system, List<AiMessage> messages, int max) {
    final model =
        settings.model.trim().isEmpty ? 'gpt-4o-mini' : settings.model.trim();
    final uri = Uri.parse('${settings.resolvedBase}/chat/completions');
    final body = <String, dynamic>{
      'model': model,
      'stream': true,
      'max_tokens': max,
      'temperature': 0.3,
      'messages': [
        if (system.isNotEmpty) {'role': 'system', 'content': system},
        for (final m in messages)
          {'role': m.isUser ? 'user' : 'assistant', 'content': m.text},
      ],
    };
    return http.Request('POST', uri)
      ..headers.addAll({
        ..._authHeaders,
        'Content-Type': 'application/json',
        'Accept': 'text/event-stream',
      })
      ..body = jsonEncode(body);
  }

  /// أسطر SSE: نأخذ كل سطر يبدأ بـ data: ونمرّره.
  static Stream<String> _sse(Stream<List<int>> bytes) async* {
    final buffer = StringBuffer();
    await for (final chunk in bytes.transform(utf8.decoder)) {
      buffer.write(chunk);
      var text = buffer.toString();
      while (true) {
        final index = text.indexOf('\n');
        if (index < 0) break;
        final line = text.substring(0, index).trimRight();
        text = text.substring(index + 1);
        if (!line.startsWith('data:')) continue;
        final payload = line.substring(5).trim();
        if (payload.isEmpty) continue;
        yield payload;
      }
      buffer
        ..clear()
        ..write(text);
    }
    final rest = buffer.toString().trim();
    if (rest.startsWith('data:')) {
      final payload = rest.substring(5).trim();
      if (payload.isNotEmpty) yield payload;
    }
  }

  String? _geminiDelta(String payload) {
    try {
      final data = jsonDecode(payload);
      if (data is! Map) return null;
      final feedback = data['promptFeedback'];
      if (feedback is Map && feedback['blockReason'] != null) {
        throw AiException(tr(
            'رفض المزوّد الطلب: ${feedback['blockReason']}',
            'The provider blocked the request: ${feedback['blockReason']}'));
      }
      final candidates = data['candidates'];
      if (candidates is! List || candidates.isEmpty) return null;
      final first = candidates.first;
      if (first is! Map) return null;
      final content = first['content'];
      if (content is! Map) return null;
      final parts = content['parts'];
      if (parts is! List) return null;
      final out = StringBuffer();
      for (final part in parts) {
        if (part is Map && part['text'] is String) out.write(part['text']);
      }
      return out.toString();
    } on AiException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  String? _openAiDelta(String payload) {
    try {
      final data = jsonDecode(payload);
      if (data is! Map) return null;
      if (data['error'] is Map) {
        throw AiException('${(data['error'] as Map)['message']}');
      }
      final choices = data['choices'];
      if (choices is! List || choices.isEmpty) return null;
      final first = choices.first;
      if (first is! Map) return null;
      final delta = first['delta'];
      if (delta is Map && delta['content'] is String) return delta['content'];
      final message = first['message'];
      if (message is Map && message['content'] is String) {
        return message['content'];
      }
      return null;
    } on AiException {
      rethrow;
    } catch (_) {
      return null;
    }
  }

  AiException _error(http.Response res) =>
      _errorFrom(res.statusCode, utf8.decode(res.bodyBytes, allowMalformed: true));

  AiException _errorFrom(int status, String body) {
    var message = body.trim();
    try {
      final data = jsonDecode(body);
      if (data is Map) {
        final error = data['error'];
        if (error is Map && error['message'] != null) {
          message = '${error['message']}';
        } else if (data['message'] != null) {
          message = '${data['message']}';
        }
      }
    } catch (_) {
      // نُبقي نص الجسم كما هو.
    }
    if (message.length > 400) message = message.substring(0, 400);
    return AiException(
      switch (status) {
        401 || 403 => tr('المفتاح مرفوض ($status): $message',
            'The key was rejected ($status): $message'),
        404 => tr('النموذج أو العنوان غير موجود (404): $message',
            'Model or endpoint not found (404): $message'),
        429 => tr('تجاوزت حد الاستخدام مؤقتًا (429): $message',
            'Rate limited (429): $message'),
        _ => tr('خطأ من المزوّد ($status): $message',
            'Provider error ($status): $message'),
      },
      status: status,
    );
  }
}
