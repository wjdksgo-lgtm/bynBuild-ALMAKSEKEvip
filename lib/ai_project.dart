import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'i18n.dart';

class FileEntry {
  FileEntry(this.path, this.size);
  final String path;
  final int size;
}

/// كل ما يعرفه التطبيق عن المشروع الحالي، جاهزًا ليقرأه النموذج.
class ProjectSnapshot {
  ProjectSnapshot({
    required this.repo,
    required this.branch,
    required this.statusLine,
    required this.errorText,
    required this.files,
    required this.contents,
    this.fullProject = false,
    this.omitted = 0,
  });

  final String repo;
  final String branch;
  final String statusLine;
  final String? errorText;
  final List<FileEntry> files;
  final Map<String, String> contents;
  final bool fullProject;
  final int omitted;

  bool get isEmpty => files.isEmpty;

  String toPrompt() {
    final out = StringBuffer();
    out.writeln('المستودع: $repo');
    out.writeln('الفرع: $branch');
    out.writeln('حالة البناء الآن: $statusLine');
    if (errorText != null && errorText!.trim().isNotEmpty) {
      out.writeln();
      out.writeln('آخر خطأ من سجل البناء (مقتطف):');
      out.writeln('```');
      out.writeln(errorText!.trim());
      out.writeln('```');
    }
    out.writeln();
    out.writeln('ملفات المشروع (${files.length}):');
    for (final f in files) {
      out.writeln('- ${f.path} (${f.size} بايت)');
    }
    if (omitted > 0) {
      out.writeln('($omitted ملفًا لم نُرسل محتواه لتوفير المساحة)');
    }
    out.writeln();
    out.writeln('محتوى الملفات المرسلة:');
    for (final entry in contents.entries) {
      out.writeln();
      out.writeln('--- ${entry.key} ---');
      out.writeln(entry.value);
    }
    return out.toString();
  }
}

/// يربط شاشة الذكاء بالمشروع الذي يبنيه: يقرأ حالته ويرفع تعديلاته.
abstract class ProjectBinding {
  String get repoName;

  Future<ProjectSnapshot> snapshot({bool full = false});

  /// يرفع التعديلات ويبدأ البناء. تُستدعى بعد موافقته على التعديل.
  Future<void> applyAndBuild(Map<String, String> changes, {String? message});
}

class FileChange {
  FileChange(this.path, this.content);
  final String path;
  final String? content; // null = حذف الملف
  bool get isDelete => content == null;

  int get added {
    if (isDelete) return 0;
    return content!.split('\n').length;
  }
}

/// ما فهمه التطبيق من رد النموذج: ملخص + ملفات ستتغير.
class AiPlan {
  AiPlan({required this.summary, required this.changes, this.appName});
  final String summary;
  final List<FileChange> changes;
  final String? appName;

  bool get isEmpty => changes.isEmpty;

  Map<String, String> get asMap => {
        for (final c in changes)
          if (!c.isDelete) c.path: c.content!,
      };

  List<FileChange> get deletes =>
      [for (final c in changes) if (c.isDelete) c];
}

final _fence = RegExp(r'```([^\n`]*)\n([\s\S]*?)```', multiLine: true);

/// يقرأ رد النموذج بمرونة: كتلة JSON، أو JSON خام، أو أكواد موسومة بمسار الملف.
AiPlan parsePlan(String raw) {
  final text = raw.trim();
  final candidates = <String>[];

  for (final match in _fence.allMatches(text)) {
    final info = match.group(1)?.trim().toLowerCase() ?? '';
    final body = match.group(2) ?? '';
    if (info.startsWith('json') || body.trimLeft().startsWith('{')) {
      candidates.add(body);
    }
  }
  if (text.startsWith('{') && text.endsWith('}')) candidates.add(text);

  for (final candidate in candidates.reversed) {
    final parsed = _fromJson(candidate);
    if (parsed != null && !parsed.isEmpty) return parsed;
  }

  // خطة ثانية: أكواد مسبوقة بمسار الملف في سطر المعلومات.
  final changes = <FileChange>[];
  for (final match in _fence.allMatches(text)) {
    final info = (match.group(1) ?? '').trim();
    final path = _pathFromInfo(info);
    if (path == null) continue;
    changes.add(FileChange(path, match.group(2) ?? ''));
  }
  if (changes.isNotEmpty) {
    return AiPlan(summary: _plain(text), changes: changes);
  }
  return AiPlan(summary: _plain(text), changes: const []);
}

String? _pathFromInfo(String info) {
  if (info.isEmpty) return null;
  final lower = info.toLowerCase();
  if (lower == 'json' || lower == 'dart' && !info.contains('/')) {
    if (!info.contains('/') && !info.contains('.')) return null;
  }
  final patterns = [
    RegExp(r'path\s*[=:]\s*([^\s,;]+)'),
    RegExp(r'file\s*[=:]\s*([^\s,;]+)'),
    RegExp(r'^([\w./-]+\.(?:dart|yaml|yml|json|xml|gradle|kts|md|txt|properties))$'),
  ];
  for (final p in patterns) {
    final m = p.firstMatch(info);
    if (m != null) {
      final value = m.group(1)!.replaceAll('"', '').replaceAll("'", '');
      if (value.contains('/') || value.contains('.')) return _cleanPath(value);
    }
  }
  return null;
}

AiPlan? _fromJson(String body) {
  dynamic data;
  try {
    data = jsonDecode(body);
  } catch (_) {
    return null;
  }
  if (data is! Map) return null;
  final list = data['files'] ?? data['changes'];
  final changes = <FileChange>[];
  if (list is List) {
    for (final item in list) {
      if (item is! Map) continue;
      final path = _cleanPath('${item['path'] ?? item['file'] ?? ''}');
      if (path.isEmpty) continue;
      if (item['delete'] == true || item['deleted'] == true) {
        changes.add(FileChange(path, null));
        continue;
      }
      final content = item['content'] ?? item['text'] ?? item['code'];
      if (content is String) changes.add(FileChange(path, content));
    }
  }
  final deletes = data['delete'] ?? data['deleted'];
  if (deletes is List) {
    for (final d in deletes) {
      final path = _cleanPath('$d');
      if (path.isNotEmpty) changes.add(FileChange(path, null));
    }
  }
  final summary = '${data['summary'] ?? data['message'] ?? data['notes'] ?? ''}';
  final appName = data['name'] ?? data['app_name'] ?? data['repo'];
  return AiPlan(
    summary: summary.trim(),
    changes: changes,
    appName: appName == null ? null : '$appName',
  );
}

String _cleanPath(String raw) {
  var path = raw.trim().replaceAll('\\', '/');
  while (path.startsWith('./')) {
    path = path.substring(2);
  }
  while (path.startsWith('/')) {
    path = path.substring(1);
  }
  if (path.contains('..')) return '';
  return path;
}

String _plain(String text) {
  final stripped = text.replaceAll(_fence, '').trim();
  return stripped.isEmpty ? text.trim() : stripped;
}

/// نسخة عمل داخل التطبيق مع تراجع.
class WorkCopy {
  WorkCopy();

  final Map<String, String?> _original = {};
  final Map<String, String?> _current = {};
  final List<List<String>> _steps = [];

  Map<String, String> get changes => {
        for (final e in _current.entries)
          if (e.value != null) e.key: e.value!,
      };

  List<String> get deleted => [
        for (final e in _current.entries)
          if (e.value == null) e.key,
      ];

  bool get isEmpty => _current.isEmpty;
  bool get canUndo => _steps.isNotEmpty;
  int get undoDepth => _steps.length;

  /// يطبّق تغييرات ويحفظ الأصل للتراجع. [known] محتوى الملفات كما نعرفه الآن.
  void apply(List<FileChange> list, {Map<String, String> known = const {}}) {
    if (list.isEmpty) return;
    final touched = <String>[];
    for (final change in list) {
      final path = _cleanPath(change.path);
      if (path.isEmpty) continue;
      if (!_original.containsKey(path)) {
        _original[path] = _current.containsKey(path)
            ? _current[path]
            : known[path];
      }
      _current[path] = change.isDelete ? null : change.content;
      touched.add(path);
    }
    if (touched.isNotEmpty) _steps.add(touched);
  }

  /// يعيد الملفات التي غيّرها آخر تطبيق إلى ما كانت عليه.
  List<FileChange> undo() {
    if (_steps.isEmpty) return const [];
    final touched = _steps.removeLast();
    final restored = <FileChange>[];
    for (final path in touched) {
      final before = _original.remove(path);
      if (before == null) {
        _current.remove(path);
        restored.add(FileChange(path, null));
      } else {
        _current[path] = before;
        restored.add(FileChange(path, before));
      }
    }
    return restored;
  }

  void clear() {
    _original.clear();
    _current.clear();
    _steps.clear();
  }
}

/// فحص أولي سريع قبل الرفع: يرصد الأخطاء الشائعة التي تُفشل البناء.
List<String> validateProject(Map<String, String> files) {
  final problems = <String>[];
  if (files.isEmpty) {
    problems.add(tr('لا يوجد أي ملف في المشروع', 'The project has no files'));
    return problems;
  }
  final pubspec = files['pubspec.yaml'];
  if (pubspec == null) {
    problems.add(tr('ينقص pubspec.yaml', 'pubspec.yaml is missing'));
  } else {
    final nameMatch = RegExp(r'^name:\s*([A-Za-z0-9_]+)', multiLine: true)
        .firstMatch(pubspec);
    if (nameMatch == null) {
      problems.add(tr('pubspec.yaml بلا اسم صالح (حروف إنجليزية صغيرة وأرقام و _)',
          'pubspec.yaml has no valid name (lowercase letters, digits, _)'));
    }
    if (!pubspec.contains('flutter:')) {
      problems.add(tr('pubspec.yaml بلا قسم flutter', 'pubspec.yaml has no flutter section'));
    }
    if (pubspec.contains('\t')) {
      problems.add(tr('pubspec.yaml فيه Tab، والـ YAML لا يقبله',
          'pubspec.yaml contains a tab, which YAML rejects'));
    }
  }
  if (!files.keys.any((p) => p.startsWith('lib/') && p.endsWith('.dart'))) {
    problems.add(tr('لا يوجد أي ملف داخل lib', 'Nothing inside lib'));
  }
  final main = files['lib/main.dart'];
  if (main != null && !main.contains('void main(')) {
    problems.add(tr('lib/main.dart بلا دالة main', 'lib/main.dart has no main()'));
  }
  if (!files.keys.any((p) =>
      p.startsWith('.github/workflows/') &&
      (p.endsWith('.yml') || p.endsWith('.yaml')))) {
    problems.add(tr('لا يوجد ملف workflow، فلن يبدأ البناء',
        'No workflow file, so no build will start'));
  }
  for (final path in files.keys) {
    if (path.startsWith('/') || path.contains('..')) {
      problems.add(tr('مسار غير صالح: $path', 'Invalid path: $path'));
    }
  }
  return problems;
}

/// ملف workflow جاهز لأي تطبيق يولّده الذكاء، بنفس نسخة Flutter المستخدمة هنا.
const generatedWorkflow = '''name: Build APK
on: [push, workflow_dispatch]
jobs:
  apk:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-java@v4
        with: {distribution: temurin, java-version: '17'}
      - uses: subosito/flutter-action@v2
        with: {flutter-version: '3.24.5', channel: stable, cache: true}
      - name: Ensure Android project
        run: |
          NAME=\$(grep -m1 '^name:' pubspec.yaml | sed 's/name: *//; s/[^A-Za-z0-9_]//g')
          flutter create --platforms=android --org com.forge --project-name "\$NAME" .
          rm -rf test
      - run: flutter pub get
      - run: flutter build apk --release
      - uses: actions/upload-artifact@v4
        with:
          name: apk
          path: build/app/outputs/flutter-apk/app-release.apk
          if-no-files-found: error
''';

/// يبني ZIP من نصوص الملفات.
Uint8List zipFiles(Map<String, String> files) {
  final archive = Archive();
  for (final entry in files.entries) {
    final bytes = utf8.encode(entry.value);
    archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
  }
  return Uint8List.fromList(ZipEncoder().encode(archive) ?? const <int>[]);
}

/// يختار الملفات التي يُرسل محتواها للنموذج: ما يخص الخطأ أولًا ثم الأساسيات.
List<String> pickPaths(List<FileEntry> files, String? error,
    {int maxFiles = 45, int maxChars = 90000}) {
  final selected = <String>[];
  var budget = maxChars;
  final byPath = {for (final f in files) f.path: f};

  bool add(String path) {
    if (!byPath.containsKey(path) || selected.contains(path)) return false;
    final size = byPath[path]!.size;
    if (size > budget && selected.isNotEmpty) return false;
    budget -= size;
    selected.add(path);
    return true;
  }

  if (error != null && error.isNotEmpty) {
    final paths = RegExp(r'[\w./-]+\.(?:dart|yaml|yml|xml|kt|java|json|gradle)')
        .allMatches(error)
        .map((m) => m.group(0)!)
        .toSet();
    for (final raw in paths) {
      for (final candidate in byPath.keys) {
        if (candidate == raw || candidate.endsWith('/$raw') || candidate.endsWith(raw)) {
          if (add(candidate)) break;
        }
      }
    }
  }
  add('pubspec.yaml');
  add('lib/main.dart');
  for (final path in byPath.keys) {
    if (selected.length >= maxFiles || budget <= 0) break;
    if (path.startsWith('.github/workflows/')) add(path);
  }
  for (final path in byPath.keys) {
    if (selected.length >= maxFiles || budget <= 0) break;
    if (path.startsWith('lib/') && path.endsWith('.dart')) add(path);
  }
  for (final path in byPath.keys) {
    if (selected.length >= maxFiles || budget <= 0) break;
    if (!path.startsWith('android/') &&
        !path.contains('/build/') &&
        (path.endsWith('.yaml') || path.endsWith('.json') || path.endsWith('.md'))) {
      add(path);
    }
  }
  return selected;
}
