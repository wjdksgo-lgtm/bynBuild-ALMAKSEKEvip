import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path_provider/path_provider.dart';

import 'ai_models.dart';
import 'ai_project.dart';
import 'github.dart';
import 'i18n.dart';
import 'theme.dart';
import 'ui.dart';

class _Bubble {
  _Bubble(this.role, this.text);
  final String role; // user أو assistant
  String text;
  bool streaming = false;
  String? error;
  AiPlan? plan;
  bool get isUser => role == 'user';
}

class AiPage extends StatefulWidget {
  const AiPage({
    super.key,
    this.gh,
    this.binding,
    this.engine,
    this.settings,
    this.initialPrompt,
    this.startInNewApp = false,
    this.onOpenProject,
  });

  /// مطلوبة لوضع "تطبيق جديد" لأن الرفع يتم من هنا.
  final GitHub? gh;

  /// المشروع الحالي. null يعني وضع تطبيق جديد فقط.
  final ProjectBinding? binding;
  final AiEngine? engine;
  final AiSettings? settings;
  final String? initialPrompt;
  final bool startInNewApp;

  /// يفتح شاشة البناء لمستودع جديد أنشأه الذكاء.
  final void Function(String repo)? onOpenProject;

  @override
  State<AiPage> createState() => _AiPageState();
}

class _AiPageState extends State<AiPage> {
  final _input = TextEditingController();
  final _scroll = ScrollController();
  final _messages = <_Bubble>[];
  final _copy = WorkCopy();

  AiSettings _settings = AiSettings();
  AiEngine? _engine;
  StreamSubscription<String>? _sub;

  bool _settingsLoaded = false;
  bool _busy = false;
  bool _newApp = false;
  bool _sendFull = false;
  String? _error;
  String? _note;
  ProjectSnapshot? _cached;
  DateTime _cachedAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool get _hasProject => widget.binding != null;

  @override
  void initState() {
    super.initState();
    _newApp = widget.startInNewApp || !_hasProject;
    if (widget.settings != null) {
      _settings = widget.settings!;
      _settingsLoaded = true;
      _engine = widget.engine ?? AiClient(_settings);
    } else {
      AiSettings.load().then((value) {
        if (!mounted) return;
        setState(() {
          _settings = value;
          _settingsLoaded = true;
          _engine = widget.engine ?? AiClient(value);
        });
      });
    }
    final prompt = widget.initialPrompt;
    if (prompt != null && prompt.trim().isNotEmpty) {
      _input.text = prompt.trim();
    }
  }

  @override
  void didUpdateWidget(covariant AiPage old) {
    super.didUpdateWidget(old);
    final prompt = widget.initialPrompt;
    if (prompt != null &&
        prompt != old.initialPrompt &&
        prompt.trim().isNotEmpty) {
      _input.text = prompt.trim();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    _engine?.cancel();
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // ---------- السياق ----------

  Future<ProjectSnapshot?> _snapshot({bool force = false}) async {
    final binding = widget.binding;
    if (binding == null) return null;
    final fresh = DateTime.now().difference(_cachedAt) < const Duration(seconds: 25);
    if (!force && fresh && _cached != null && _sendFull == _cached!.fullProject) {
      return _cached;
    }
    try {
      final snapshot = await binding.snapshot(full: _sendFull);
      _cached = snapshot;
      _cachedAt = DateTime.now();
      return snapshot;
    } catch (e) {
      _toast(friendly(e), error: true);
      return _cached;
    }
  }

  String _systemPrompt() {
    if (_newApp) {
      return tr(
        'أنت مهندس Flutter تبني تطبيقات كاملة داخل تطبيق يرفع المشروع إلى GitHub ويبني APK بـ Flutter 3.24.5.\n'
            'المستخدم يصف تطبيقًا، وأنت تعيد مشروعًا كاملًا جاهزًا للبناء.\n\n'
            'قواعد إلزامية:\n'
            '1) اشرح باختصار بالعربية، ثم أخرج المشروع كاملًا في كتلة ```json واحدة فقط بهذا الشكل:\n'
            '{"name":"app_name","summary":"...","files":[{"path":"pubspec.yaml","content":"..."},{"path":"lib/main.dart","content":"..."}]}\n'
            '2) pubspec.yaml أولًا: اسم بصيغة snake_case، environment: sdk: ^3.5.0، dependencies: flutter فقط (وcupertino_icons إن احتجت). لا حزم ثقيلة ولا إضافات تحتاج إعدادًا أصليًا.\n'
            '3) أضف دائمًا .github/workflows/build.yml بمحتوى القالب أدناه حرفيًا.\n'
            '4) واجهة عربية RTL، MaterialApp مع locale ar وDirectionality، تصميم داكن أنيق، وبلا أي شبكة أو مفاتيح.\n'
            '5) الكود يجب أن يُبنى بـ flutter build apk دون أخطاء: لا ملفات ناقصة، لا استيرادات لحزم غير مذكورة في pubspec، ولا API تجريبية.\n'
            '6) اكتب كل ملف كاملًا، ولا تختصر بـ "..." أبدًا.\n\n'
            'قالب الـ workflow:\n```yaml\n$generatedWorkflow```',
        'You are a Flutter engineer generating complete apps inside a builder that pushes to GitHub and builds an APK with Flutter 3.24.5.\n'
            'The user describes an app; you return a complete buildable project.\n\n'
            'Rules:\n'
            '1) Explain briefly, then output the whole project in one ```json block:\n'
            '{"name":"app_name","summary":"...","files":[{"path":"pubspec.yaml","content":"..."}]}\n'
            '2) pubspec.yaml first: snake_case name, sdk: ^3.5.0, only flutter (and cupertino_icons) dependencies.\n'
            '3) Always include .github/workflows/build.yml exactly as the template below.\n'
            '4) Arabic RTL UI, dark theme, no network, no keys.\n'
            '5) It must build with flutter build apk without errors. Write every file in full, never "...".\n\n'
            'Workflow template:\n```yaml\n$generatedWorkflow```',
      );
    }
    return tr(
      'أنت مهندس Flutter تعمل داخل تطبيق يبني APK على GitHub. التطبيق يمرر لك ملفات المشروع الحالي وحالة بنائه وآخر خطأ من سجله، فلا تطلب من المستخدم لصق الملفات.\n\n'
          'قواعد إلزامية:\n'
          '1) اشرح السبب أو الخطة بجملتين بالعربية، ثم أخرج التعديلات في كتلة ```json واحدة:\n'
          '{"summary":"...","files":[{"path":"lib/x.dart","content":"الملف كاملًا بعد التعديل"}],"delete":["lib/y.dart"]}\n'
          '2) content هو الملف كاملًا، لا مقتطفًا، وبنفس المسار الوارد في قائمة ملفات المشروع.\n'
          '3) أصلح سبب الخطأ الجذري الذي تراه في السجل، لا مظهره، ولا تكسر بقية الشاشات.\n'
          '4) Flutter 3.24.5 وDart ^3.5.0، وأقل عدد من الحزم، وبلا أي مفاتيح أو أسرار داخل الملفات.\n'
          '5) إن لم تحتج تعديل أي ملف فقل ذلك صراحة ولا تُخرج كتلة JSON.',
      'You are a Flutter engineer inside an APK builder app. The app hands you the current project files, its build status and last error log, so never ask the user to paste files.\n\n'
          'Rules:\n'
          '1) Explain briefly, then output changes in one ```json block:\n'
          '{"summary":"...","files":[{"path":"lib/x.dart","content":"whole file after the change"}],"delete":[]}\n'
          '2) content is the complete file, not a snippet, using the exact paths from the project listing.\n'
          '3) Fix the root cause you see in the log without breaking other screens.\n'
          '4) Flutter 3.24.5, Dart ^3.5.0, minimal packages, no keys or secrets in files.\n'
          '5) If no file needs changing, say so and emit no JSON.',
    );
  }

  Future<void> _send() async {
    final text = _input.text.trim();
    if (text.isEmpty || _busy) return;
    if (!_settings.ready) {
      await _openSettings();
      if (!_settings.ready) return;
    }
    final engine = _engine;
    if (engine == null) return;

    _input.clear();
    setState(() {
      _error = null;
      _note = null;
      _busy = true;
      _messages.add(_Bubble('user', text));
      _messages.add(_Bubble('assistant', '')..streaming = true);
    });
    _scrollToEnd();

    var context = '';
    if (!_newApp) {
      final snapshot = await _snapshot();
      if (snapshot != null) {
        context = snapshot.toPrompt();
        if (snapshot.contents.isEmpty && snapshot.files.isNotEmpty) {
          context += '\n(لم نستطع قراءة محتوى الملفات، اعتمد على الأسماء.)';
        }
      }
    }

    final history = <AiMessage>[];
    for (final bubble in _messages) {
      if (bubble.streaming) continue;
      final body = bubble.isUser
          ? (bubble == _messages[_messages.length - 2] && context.isNotEmpty
              ? '$context\n\n---\n\nطلب المستخدم: ${bubble.text}'
              : bubble.text)
          : bubble.text;
      if (body.trim().isEmpty) continue;
      history.add(AiMessage(bubble.isUser ? 'user' : 'assistant', body));
    }
    if (history.isEmpty) {
      history.add(AiMessage('user', text));
    }

    final assistant = _messages.last;
    var lastPaint = DateTime.now();
    final buffer = StringBuffer();
    try {
      await for (final delta in engine.stream(
        system: _systemPrompt(),
        messages: history,
      )) {
        buffer.write(delta);
        final now = DateTime.now();
        if (now.difference(lastPaint) > const Duration(milliseconds: 55)) {
          lastPaint = now;
          if (!mounted) return;
          setState(() {
            assistant.text = buffer.toString();
          });
          _scrollToEnd();
        }
      }
      if (!mounted) return;
      setState(() {
        assistant.text = buffer.toString();
        assistant.streaming = false;
        _busy = false;
      });
      await _afterReply(assistant);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        assistant.text = buffer.toString();
        assistant.streaming = false;
        assistant.error = '$e';
        _busy = false;
        _error = null;
      });
      _toast('$e', error: true);
    }
    _scrollToEnd();
  }

  Future<void> _afterReply(_Bubble bubble) async {
    final plan = parsePlan(bubble.text);
    if (plan.isEmpty) {
      if (_newApp) {
        setState(() => _note = tr(
            'لم أجد مشروعًا كاملًا في الرد. جرّب وصفًا أوضح أو أعد الإرسال.',
            'No complete project in the reply. Try a clearer description or resend.'));
      }
      return;
    }
    setState(() {
      bubble.plan = plan;
      _note = null;
    });
    if (_newApp) {
      await _reviewNewApp(plan);
    } else {
      await _reviewChanges(plan);
    }
  }

  // ---------- التعديل على المشروع ----------

  Future<void> _reviewChanges(AiPlan plan) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cardColor,
      builder: (_) => _ChangeSheet(
        plan: plan,
        known: _cached?.contents ?? const {},
        autoBuild: true,
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'cancel') {
      setState(() => _note = tr('لم نغيّر شيئًا.', 'Nothing was changed.'));
      return;
    }
    _copy.apply(plan.changes, known: _cached?.contents ?? const {});
    final changes = _copy.changes;
    if (changes.isEmpty) {
      setState(() => _note = tr('التعديل حذف كل شيء، لم أرفع شيئًا.',
          'The change deleted everything, nothing was uploaded.'));
      return;
    }
    await _upload(changes, plan.summary, plan: plan);
  }

  Future<void> _upload(Map<String, String> changes, String summary,
      {AiPlan? plan}) async {
    final binding = widget.binding;
    if (binding == null) return;
    setState(() {
      _busy = true;
      _note = tr(
          'جارٍ رفع ${changes.length == 1 ? 'ملف واحد' : '${changes.length} ملفات'} وبدء البناء…',
          'Uploading ${changes.length} file(s) and starting the build…');
    });
    try {
      await binding.applyAndBuild(changes,
          message: summary.isEmpty ? null : summary);
      if (!mounted) return;
      setState(() {
        _note = tr('تم الرفع وبدأ البناء. تابع التشغيل في تبويب البناء.',
            'Uploaded and the build started. Follow it in the Build tab.');
        _cached = null;
      });
      _toast(tr('تم الرفع وبدأ البناء', 'Uploaded and build started'));
    } catch (e) {
      if (!mounted) return;
      setState(() => _note = null);
      _toast(friendly(e), error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _undo() async {
    if (!_copy.canUndo) return;
    final restored = _copy.undo();
    if (restored.isEmpty) return;
    final files = <String, String>{};
    final deletes = <String>[];
    for (final change in restored) {
      if (change.isDelete) {
        deletes.add(change.path);
      } else {
        files[change.path] = change.content!;
      }
    }
    setState(() => _note = tr(
        'أعدنا ${restored.length == 1 ? 'ملفًا واحدًا' : '${restored.length} ملفات'} إلى ما كانت عليه.',
        'Restored ${restored.length} file(s).'));
    if (files.isNotEmpty) {
      await _upload(files, tr('تراجع عن تعديل الذكاء', 'Undo AI change'));
    }
    if (deletes.isNotEmpty) {
      _toast(tr('ملفات حُذفت سابقًا تحتاج حذفًا يدويًا من تبويب الملفات.',
          'Files deleted earlier must be removed from the Files tab.'), error: true);
    }
  }

  // ---------- تطبيق جديد ----------

  Future<void> _reviewNewApp(AiPlan plan) async {
    final files = plan.asMap;
    if (files.isEmpty) return;
    final problems = validateProject(files);
    final choice = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cardColor,
      builder: (_) => _NewAppSheet(plan: plan, files: files, problems: problems),
    );
    if (!mounted || choice == null) return;
    if (choice == 'zip') {
      await _exportZip(files, plan.appName ?? 'generated_app');
    } else if (choice == 'build') {
      await _createAndBuild(files, plan);
    }
  }

  Future<void> _exportZip(Map<String, String> files, String name) async {
    try {
      final bytes = zipFiles(files);
      final dir = await getApplicationDocumentsDirectory();
      final safe = _repoName(name);
      final file = '${dir.path}/$safe.zip';
      await File(file).writeAsBytes(bytes, flush: true);
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(tr('تم تجهيز الملف', 'File ready')),
          content: Text(
            tr('حُفظ في:\n$file\n\nارفع هذا الـ ZIP من قسم البناء، أو استخدم زر الفتح أدناه.',
                'Saved at:\n$file\n\nUpload this ZIP from the build section, or open it below.'),
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontSize: 12.5),
          ),
          actions: [
            TextButton(
                onPressed: () async {
                  Navigator.pop(c);
                  await OpenFilex.open(file);
                },
                child: Text(tr('فتح', 'Open'))),
            TextButton(
                onPressed: () => Navigator.pop(c),
                child: Text(tr('تم', 'Done'))),
          ],
        ),
      );
    } catch (e) {
      _toast('$e', error: true);
    }
  }

  Future<void> _createAndBuild(Map<String, String> files, AiPlan plan) async {
    final gh = widget.gh;
    if (gh == null) {
      _toast(tr('سجّل الدخول إلى GitHub أولًا', 'Sign in to GitHub first'),
          error: true);
      return;
    }
    final name = _repoName(plan.appName ?? 'generated_app');
    setState(() {
      _busy = true;
      _note = tr('جارٍ إنشاء المستودع $name ورفع المشروع…',
          'Creating repository $name and uploading…');
    });
    try {
      final result = await gh.push(
        name,
        true,
        {for (final e in files.entries) e.key: utf8.encode(e.value)},
        (_, __) {},
      );
      if (!mounted) return;
      setState(() {
        _note = tr('تم إنشاء ${result.$1} ورفع المشروع. البناء يبدأ من الـ push.',
            'Created ${result.$1} and uploaded. The push starts the build.');
        _busy = false;
      });
      widget.onOpenProject?.call(result.$1);
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(friendly(e), error: true);
    }
  }

  static String _repoName(String raw) {
    final cleaned = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9._-]'), '-')
        .replaceAll(RegExp(r'-+'), '-');
    final trimmed = cleaned.replaceAll(RegExp(r'^[-.]+|[-.]+$'), '');
    return trimmed.isEmpty ? 'generated-app' : trimmed;
  }

  // ---------- الإعدادات ----------

  Future<void> _openSettings() async {
    final result = await showModalBottomSheet<AiSettings>(
      context: context,
      isScrollControlled: true,
      backgroundColor: cardColor,
      builder: (_) => AiSettingsSheet(settings: _settings),
    );
    if (!mounted || result == null) return;
    setState(() {
      _settings = result;
      _engine = AiClient(result);
    });
  }

  // ---------- الواجهة ----------

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.animateTo(
        _scroll.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
      );
    });
  }

  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: error ? const Color(0xFF3A1B20) : cardColor,
    ));
  }

  Future<void> _pickAttachments() async {
    final picked = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      withData: true,
      type: FileType.custom,
      allowedExtensions: const ['dart', 'yaml', 'yml', 'json', 'xml', 'txt', 'md', 'gradle'],
    );
    if (picked == null) return;
    final buffer = StringBuffer();
    for (final file in picked.files) {
      final bytes = file.bytes;
      if (bytes == null) continue;
      final text = utf8.decode(bytes, allowMalformed: true);
      buffer.writeln('--- ${file.name} ---');
      buffer.writeln(text.length > 40000 ? text.substring(0, 40000) : text);
    }
    if (buffer.isEmpty) return;
    final text = buffer.toString();
    setState(() {
      _input.text = '${_input.text}\n\nملفات أرفقتها:\n$text'.trim();
    });
  }

  Widget _header() {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      decoration: const BoxDecoration(
        color: bgColor,
        border: Border(bottom: BorderSide(color: hairline)),
      ),
      child: Row(
        children: [
          Expanded(
            child: _hasProject
                ? Segmented(
                    labels: [
                      tr('مشروعي', 'My project'),
                      tr('تطبيق جديد', 'New app'),
                    ],
                    index: _newApp ? 1 : 0,
                    height: 46,
                    filled: true,
                    onChanged: _busy
                        ? (_) {}
                        : (i) => setState(() => _newApp = i == 1),
                  )
                : Text(
                    tr('تطبيق جديد من وصف واحد', 'A new app from one description'),
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w800),
                  ),
          ),
          const SizedBox(width: 6),
          IconButton(
            tooltip: tr('الإعدادات', 'Settings'),
            onPressed: _busy ? null : _openSettings,
            icon: Icon(
              _settings.ready ? Icons.settings : Icons.settings_suggest,
              color: _settings.ready ? mutedColor : accent,
            ),
          ),
        ],
      ),
    );
  }

  Widget _welcome() {
    final lines = _newApp
        ? [
            tr('اوصف التطبيق الذي تريده وسأبني لك مشروعه كاملًا.',
                'Describe the app you want and I will build its whole project.'),
            tr('مثال: تطبيق آلة حاسبة بسيطة بواجهة داكنة عربية.',
                'Example: a simple calculator with a dark Arabic UI.'),
          ]
        : [
            tr('اسألني عن مشروعك: أصلح الخطأ، أضف شاشة، عدّل السلوك.',
                'Ask about your project: fix the error, add a screen, change behaviour.'),
            if (_cached != null || widget.binding != null)
              tr('أقرأ ملفات المشروع وحالة البناء وآخر خطأ تلقائيًا.',
                  'I read the project files, build status and last error automatically.'),
          ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 26, 18, 8),
      child: Column(
        children: [
          const Icon(Icons.auto_awesome, color: accent, size: 34),
          const SizedBox(height: 12),
          for (final line in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                line,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: mutedColor, fontSize: 13.5, height: 1.5),
              ),
            ),
        ],
      ),
    );
  }

  Widget _messageView(_Bubble bubble) {
    final mine = bubble.isUser;
    return Align(
      alignment: mine ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
        constraints: const BoxConstraints(maxWidth: 560),
        decoration: BoxDecoration(
          color: mine ? const Color(0xFF17243C) : cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: mine ? accent : borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (bubble.text.isEmpty && bubble.streaming)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 6),
                child: SizedBox(
                  height: 16,
                  width: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else
              _RichText(text: bubble.text, hideJson: bubble.plan != null),
            if (bubble.plan != null && !bubble.plan!.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  children: [
                    const Icon(Icons.difference_outlined,
                        size: 16, color: accent),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        tr(
                            bubble.plan!.changes.length == 1
                                ? 'ملف واحد مقترح للتعديل'
                                : '${bubble.plan!.changes.length} ملفات مقترحة للتعديل',
                            '${bubble.plan!.changes.length} proposed file change(s)'),
                        style:
                            const TextStyle(color: accent, fontSize: 12.5),
                      ),
                    ),
                  ],
                ),
              ),
            if (bubble.error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(bubble.error!,
                    style: const TextStyle(color: dangerColor, fontSize: 12.5)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _inputBar() {
    return Container(
      padding: EdgeInsets.fromLTRB(
          10, 8, 10, 8 + MediaQuery.of(context).viewInsets.bottom * 0),
      decoration: const BoxDecoration(
        color: bgColor,
        border: Border(top: BorderSide(color: hairline)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          IconButton(
            tooltip: tr('إرفاق ملف', 'Attach a file'),
            onPressed: _busy ? null : _pickAttachments,
            icon: const Icon(Icons.attach_file, size: 21, color: mutedColor),
          ),
          Expanded(
            child: TextField(
              controller: _input,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.newline,
              style: const TextStyle(fontSize: 14.5),
              decoration: InputDecoration(
                hintText: _newApp
                    ? tr('اوصف التطبيق…', 'Describe the app…')
                    : tr('عدّل لي الخطأ…', 'Fix the error for me…'),
                isDense: true,
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              ),
            ),
          ),
          const SizedBox(width: 6),
          SizedBox(
            width: 46,
            height: 46,
            child: _busy
                ? IconButton(
                    tooltip: tr('إيقاف', 'Stop'),
                    onPressed: () {
                      _sub?.cancel();
                      _engine?.cancel();
                      setState(() {
                        _busy = false;
                        if (_messages.isNotEmpty) {
                          _messages.last.streaming = false;
                        }
                      });
                    },
                    icon: const Icon(Icons.stop_circle_outlined,
                        color: dangerColor),
                  )
                : FilledButton(
                    onPressed: _send,
                    style: FilledButton.styleFrom(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(46, 46),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14)),
                    ),
                    child: const Icon(Icons.send, size: 19),
                  ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Scaffold(
      backgroundColor: bgColor,
      resizeToAvoidBottomInset: true,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _header(),
            if (!_settingsLoaded)
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: LinearProgressIndicator(minHeight: 2),
              ),
            if (!_settings.ready && _settingsLoaded)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: InkWell(
                  onTap: _openSettings,
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF17243C),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: accent),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.key, color: accent, size: 18),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            tr('أضف مفتاح API الخاص بك لتشغيل الذكاء (يبقى على جهازك).',
                                'Add your own API key to enable AI (it stays on your phone).'),
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                        const Icon(Icons.chevron_left, color: accent, size: 18),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: ListView(
                controller: _scroll,
                padding: EdgeInsets.fromLTRB(12, 12, 12, 12 + bottom * 0),
                children: [
                  if (_messages.isEmpty) _welcome(),
                  for (final bubble in _messages) _messageView(bubble),
                  if (_note != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2, bottom: 10),
                      child: Row(
                        children: [
                          const Icon(Icons.info_outline,
                              size: 15, color: mutedColor),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(_note!,
                                style: const TextStyle(
                                    color: mutedColor, fontSize: 12.5)),
                          ),
                        ],
                      ),
                    ),
                  if (_copy.canUndo)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: OutlinedButton.icon(
                        onPressed: _busy ? null : _undo,
                        icon: const Icon(Icons.undo, size: 18),
                        label: Text(tr('تراجع عن آخر تعديل', 'Undo last change')),
                        style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(44)),
                      ),
                    ),
                ],
              ),
            ),
            if (_error != null) ErrorBanner(message: _error!),
            _inputBar(),
          ],
        ),
      ),
    );
  }
}

/// نص الرد: مقاطع عادية وكتل أكواد بخط ثابت.
class _RichText extends StatelessWidget {
  const _RichText({required this.text, this.hideJson = false});
  final String text;

  /// كتلة JSON الخاصة بالتعديلات لا تُعرض خامًا؛ بطاقة التعديلات تكفي.
  final bool hideJson;

  @override
  Widget build(BuildContext context) {
    final segments = <Widget>[];
    final pattern = RegExp(r'```([^\n`]*)\n([\s\S]*?)```');
    var index = 0;
    for (final match in pattern.allMatches(text)) {
      final before = text.substring(index, match.start).trim();
      if (before.isNotEmpty) {
        segments.add(Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Text(before,
              style: const TextStyle(fontSize: 14, height: 1.55)),
        ));
      }
      final info = (match.group(1) ?? '').trim();
      if (hideJson && info.toLowerCase().startsWith('json')) {
        index = match.end;
        continue;
      }
      segments.add(Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: CodeBlock(
          code: match.group(2) ?? '',
          label: info.isEmpty ? null : info,
        ),
      ));
      index = match.end;
    }
    final rest = text.substring(index).trim();
    if (rest.isNotEmpty) {
      segments.add(Text(rest,
          style: const TextStyle(fontSize: 14, height: 1.55)));
    }
    if (segments.isEmpty) {
      segments.add(Text(text,
          style: const TextStyle(fontSize: 14, height: 1.55)));
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: segments,
    );
  }
}

/// كتلة كود قابلة للنسخ وبخط ثابت.
class CodeBlock extends StatelessWidget {
  const CodeBlock({super.key, required this.code, this.label, this.maxHeight = 260});

  final String code;
  final String? label;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final lines = code.split('\n');
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF05080D),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label ?? tr('كود', 'code'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                      color: mutedColor,
                      fontSize: 11.5,
                      fontFamily: 'monospace'),
                ),
              ),
              IconButton(
                tooltip: tr('نسخ', 'Copy'),
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: code));
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(tr('تم نسخ الكود', 'Code copied'))));
                },
                icon: const Icon(Icons.copy, size: 15, color: mutedColor),
              ),
            ],
          ),
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
                  child: Directionality(
                    textDirection: TextDirection.ltr,
                    child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < lines.length; i++)
                        Text(
                          '${(i + 1).toString().padLeft(2)}  ${lines[i]}',
                          textDirection: TextDirection.ltr,
                          softWrap: false,
                          style: const TextStyle(
                            color: Color(0xFFD7E1F2),
                            fontFamily: 'monospace',
                            fontSize: 11.5,
                            height: 1.45,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// مراجعة التعديلات على المشروع قبل الرفع.
class _ChangeSheet extends StatefulWidget {
  const _ChangeSheet({
    required this.plan,
    required this.known,
    this.autoBuild = true,
  });

  final AiPlan plan;
  final Map<String, String> known;
  final bool autoBuild;

  @override
  State<_ChangeSheet> createState() => _ChangeSheetState();
}

class _ChangeSheetState extends State<_ChangeSheet> {
  int? _open;

  @override
  Widget build(BuildContext context) {
    final changes = widget.plan.changes;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (_, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                const Icon(Icons.difference_outlined, color: accent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr(
                      changes.length == 1
                          ? 'ملف واحد سيتغيّر'
                          : '${changes.length} ملفات ستتغيّر',
                      '${changes.length} file(s) will change',
                    ),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                    onPressed: () => Navigator.pop(context, 'cancel'),
                    icon: const Icon(Icons.close, size: 20)),
              ],
            ),
          ),
          if (widget.plan.summary.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              child: Text(widget.plan.summary,
                  style: const TextStyle(
                      color: mutedColor, fontSize: 13, height: 1.5)),
            ),
          const Divider(height: 1, color: hairline),
          Expanded(
            child: ListView.builder(
              controller: scroll,
              padding: const EdgeInsets.all(12),
              itemCount: changes.length,
              itemBuilder: (_, i) {
                final change = changes[i];
                final before = widget.known[change.path];
                final open = _open == i;
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: deepColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => setState(() => _open = open ? null : i),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Icon(
                                change.isDelete
                                    ? Icons.delete_outline
                                    : before == null
                                        ? Icons.note_add_outlined
                                        : Icons.edit_outlined,
                                size: 17,
                                color: change.isDelete
                                    ? dangerColor
                                    : (before == null ? successColor : accent),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  change.path,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  textDirection: TextDirection.ltr,
                                  style: const TextStyle(
                                      fontSize: 12.5,
                                      fontFamily: 'monospace'),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                change.isDelete
                                    ? tr('حذف', 'delete')
                                    : tr('${change.added} سطرًا',
                                        '${change.added} lines'),
                                style: const TextStyle(
                                    color: mutedColor, fontSize: 11.5),
                              ),
                              Icon(
                                open ? Icons.expand_less : Icons.expand_more,
                                size: 18,
                                color: mutedColor,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (open && !change.isDelete)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                          child: CodeBlock(
                              code: change.content ?? '',
                              label: change.path,
                              maxHeight: 220),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                children: [
                  FilledButton.icon(
                    onPressed: () => Navigator.pop(context, 'apply'),
                    icon: const Icon(Icons.rocket_launch, size: 18),
                    label: Text(widget.autoBuild
                        ? tr('طبّق وارفع وابنِ', 'Apply, upload and build')
                        : tr('طبّق', 'Apply')),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: () => Navigator.pop(context, 'cancel'),
                          child: Text(tr('إلغاء', 'Cancel')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// مراجعة مشروع كامل مولّد قبل رفعه.
class _NewAppSheet extends StatelessWidget {
  const _NewAppSheet({
    required this.plan,
    required this.files,
    required this.problems,
  });

  final AiPlan plan;
  final Map<String, String> files;
  final List<String> problems;

  @override
  Widget build(BuildContext context) {
    final paths = files.keys.toList()..sort();
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (_, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
            child: Row(
              children: [
                const Icon(Icons.apps, color: accent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    tr('مشروع جاهز (${files.length} ملفًا)',
                        'Ready project (${files.length} files)'),
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
                IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 20)),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 10),
              children: [
                if (plan.summary.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Text(plan.summary,
                        style: const TextStyle(
                            color: mutedColor, fontSize: 13, height: 1.5)),
                  ),
                for (final problem in problems)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(Icons.error_outline,
                            size: 15, color: dangerColor),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(problem,
                              style: const TextStyle(
                                  color: Color(0xFFFFB4B4), fontSize: 12.5)),
                        ),
                      ],
                    ),
                  ),
                if (problems.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      children: [
                        const Icon(Icons.check_circle,
                            size: 15, color: successColor),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            tr('الفحص الأولي سليم: pubspec وmain والـ workflow موجودة.',
                                'Quick check passed: pubspec, main and the workflow are there.'),
                            style: const TextStyle(
                                color: successColor, fontSize: 12.5),
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(height: 20, color: hairline),
                for (final path in paths)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Row(
                      children: [
                        const Icon(Icons.insert_drive_file_outlined,
                            size: 14, color: mutedColor),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(path,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textDirection: TextDirection.ltr,
                              style: const TextStyle(
                                  fontSize: 12,
                                  fontFamily: 'monospace',
                                  color: Color(0xFFD7E1F2))),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(
                children: [
                  FilledButton.icon(
                    onPressed: problems.isEmpty
                        ? () => Navigator.pop(context, 'build')
                        : null,
                    icon: const Icon(Icons.rocket_launch, size: 18),
                    label: Text(tr('أنشئ المستودع وابدأ البناء', 'Create repo and build')),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => Navigator.pop(context, 'zip'),
                    icon: const Icon(Icons.archive_outlined, size: 18),
                    label: Text(tr('نزّل ZIP بدلًا من ذلك', 'Download a ZIP instead')),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(46)),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// إعدادات المزوّد: مفتاحه ونموذجه، محفوظة على الجهاز فقط.
class AiSettingsSheet extends StatefulWidget {
  const AiSettingsSheet({super.key, required this.settings, this.engine});

  final AiSettings settings;
  final AiEngine? engine;

  @override
  State<AiSettingsSheet> createState() => _AiSettingsSheetState();
}

class _AiSettingsSheetState extends State<AiSettingsSheet> {
  late AiSettings _settings = widget.settings;
  late final _key = TextEditingController(text: widget.settings.key);
  late final _base = TextEditingController(text: widget.settings.baseUrl);
  late final _model = TextEditingController(text: widget.settings.model);
  List<String> _models = const [];
  bool _loading = false;
  String? _message;
  bool _bad = false;

  @override
  void dispose() {
    _key.dispose();
    _base.dispose();
    _model.dispose();
    super.dispose();
  }

  AiSettings get _current => _settings.copyWith(
        key: _key.text,
        baseUrl: _base.text,
        model: _model.text,
      );

  Future<void> _fetchModels() async {
    setState(() {
      _loading = true;
      _message = null;
    });
    final engine = widget.engine ?? AiClient(_current);
    try {
      final list = await engine.models();
      if (!mounted) return;
      setState(() {
        _models = list;
        _loading = false;
        _bad = list.isEmpty;
        _message = list.isEmpty
            ? tr('لم يرجع المزوّد أي نموذج. تحقق من المفتاح.',
                'The provider returned no models. Check the key.')
            : tr('اختر النموذج من القائمة (${list.length} متاح).',
                'Pick a model from the list (${list.length} available).');
        if (list.isNotEmpty && _model.text.trim().isEmpty) {
          final preferred = list.firstWhere(
            (m) => m.contains('flash') && !m.contains('lite'),
            orElse: () => list.first,
          );
          _model.text = preferred;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _bad = true;
        _message = '$e';
      });
    }
  }

  Future<void> _save() async {
    final settings = _current;
    await settings.save();
    if (!mounted) return;
    Navigator.pop(context, settings);
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.9,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        builder: (_, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
          children: [
            Row(
              children: [
                const Icon(Icons.settings, color: accent, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(tr('إعدادات الذكاء الاصطناعي', 'AI settings'),
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.w800)),
                ),
                IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close, size: 20)),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              tr('المفتاح يُخزَّن مشفّرًا على جهازك فقط، ولا يُكتب في المشروع ولا يُرفع إلى أي مستودع.',
                  'The key is stored encrypted on your phone only, never written into the project or pushed to a repository.'),
              style: const TextStyle(color: mutedColor, fontSize: 12.5, height: 1.5),
            ),
            const SizedBox(height: 16),
            Segmented(
              labels: const ['Google Gemini', 'OpenAI'],
              index: _settings.provider == AiProvider.gemini ? 0 : 1,
              height: 50,
              onChanged: (i) => setState(() {
                _settings = _settings.copyWith(
                    provider: i == 0 ? AiProvider.gemini : AiProvider.openai);
                _models = const [];
                _message = null;
              }),
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _key,
              obscureText: true,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: tr('مفتاح API', 'API key'),
                hintText: _settings.provider == AiProvider.gemini
                    ? 'AIza…'
                    : 'sk-…',
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _base,
              textDirection: TextDirection.ltr,
              decoration: InputDecoration(
                labelText: tr('عنوان الخدمة (اختياري)', 'Base URL (optional)'),
                hintText: _settings.provider == AiProvider.gemini
                    ? AiSettings.geminiBase
                    : AiSettings.openaiBase,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _model,
                    textDirection: TextDirection.ltr,
                    decoration: InputDecoration(
                      labelText: tr('النموذج', 'Model'),
                      hintText: _settings.provider == AiProvider.gemini
                          ? 'gemini-2.0-flash'
                          : 'gpt-4o-mini',
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 52,
                  width: 92,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(92, 52),
                      padding: EdgeInsets.zero,
                    ),
                    onPressed: _loading ? null : _fetchModels,
                    child: _loading
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : Text(tr('جلب', 'Fetch')),
                  ),
                ),
              ],
            ),
            if (_models.isNotEmpty) ...[
              const SizedBox(height: 10),
              Container(
                constraints: const BoxConstraints(maxHeight: 180),
                decoration: BoxDecoration(
                  color: deepColor,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final model in _models)
                      ListTile(
                        dense: true,
                        title: Text(model,
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(fontSize: 12.5)),
                        trailing: _model.text == model
                            ? const Icon(Icons.check_circle,
                                color: accent, size: 18)
                            : null,
                        onTap: () => setState(() => _model.text = model),
                      ),
                  ],
                ),
              ),
            ],
            if (_message != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_message!,
                    style: TextStyle(
                        color: _bad ? dangerColor : mutedColor,
                        fontSize: 12.5,
                        height: 1.5)),
              ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.check, size: 18),
              label: Text(tr('حفظ', 'Save')),
            ),
            const SizedBox(height: 10),
            Text(
              tr('Gemini له طبقة مجانية تكفي للبداية. أي مزوّد متوافق مع OpenAI يعمل عبر عنوانه ومفتاحه.',
                  'Gemini has a free tier that is enough to start. Any OpenAI-compatible provider works via its base URL and key.'),
              style: const TextStyle(color: mutedColor, fontSize: 12, height: 1.5),
            ),
          ],
        ),
      ),
    );
  }
}
