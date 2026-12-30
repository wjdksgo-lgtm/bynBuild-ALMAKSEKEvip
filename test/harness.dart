import 'dart:io';

import 'package:apk_forge/ai_models.dart';
import 'package:apk_forge/ai_project.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:apk_forge/theme.dart';

/// خطوط حقيقية للاختبار حتى تُقرأ اللقطات بدل مربعات الخط الافتراضي.
Future<void> loadFonts() async {
  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      loader.addFont(path.startsWith('/')
          ? File(path).readAsBytes().then(ByteData.sublistView)
          : rootBundle.load(path));
    }
    await loader.load();
  }

  // خط لاتيني للاختبار فقط، لأن خط الاختبار الافتراضي يرسم مربعات.
  await load('Roboto', ['/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf']);
  await load('monospace', ['/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf']);
  await load('Arabic', ['assets/fonts/NotoSansArabic-Regular.ttf']);
  await load('MaterialIcons',
      ['/tmp/sdk/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  await load('BrandMath', ['assets/fonts/NotoSansMath-Regular.ttf']);
  await load('BrandArabic', ['assets/fonts/NotoSansArabic-Regular.ttf']);
  await load('BrandThaana', ['assets/fonts/NotoSansThaana-Regular.ttf']);
}

ThemeData testTheme() {
  final base = appTheme();
  const fallback = ['Arabic'];
  TextStyle? family(TextStyle? style) => style?.copyWith(
        fontFamily: 'Roboto',
        fontFamilyFallback: fallback,
      );
  WidgetStateProperty<TextStyle?>? buttonText(ButtonStyle? style) {
    final text = style?.textStyle;
    if (text == null) {
      return WidgetStatePropertyAll(
          const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)
              .copyWith(fontFamily: 'Roboto', fontFamilyFallback: fallback));
    }
    return WidgetStateProperty.resolveWith(
        (states) => family(text.resolve(states)));
  }

  return base.copyWith(
    textTheme: base.textTheme.apply(
      fontFamily: 'Roboto',
      fontFamilyFallback: fallback,
    ),
    primaryTextTheme: base.primaryTextTheme.apply(
      fontFamily: 'Roboto',
      fontFamilyFallback: fallback,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: base.filledButtonTheme.style?.copyWith(
        textStyle: buttonText(base.filledButtonTheme.style),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: base.outlinedButtonTheme.style?.copyWith(
        textStyle: buttonText(base.outlinedButtonTheme.style),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: base.textButtonTheme.style?.copyWith(
        textStyle: buttonText(base.textButtonTheme.style),
      ),
    ),
  );
}

Future<void> pumpScreen(
  WidgetTester tester,
  Size size,
  Widget child, {
  Locale locale = const Locale('ar'),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    locale: locale,
    supportedLocales: const [Locale('ar'), Locale('en')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: testTheme(),
    debugShowCheckedModeBanner: false,
    home: child,
  ));
  await tester.pump();
}

class FakeEngine implements AiEngine {
  FakeEngine(this.reply);
  final String reply;
  final List<AiMessage> seen = [];
  String system = '';

  @override
  void cancel() {}

  @override
  Future<List<String>> models() async => const ['gemini-2.0-flash', 'gemini-1.5-flash'];

  @override
  Stream<String> stream({
    required String system,
    required List<AiMessage> messages,
    int maxTokens = 8192,
  }) async* {
    this.system = system;
    seen.addAll(messages);
    for (final line in reply.split('\n')) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      yield '$line\n';
    }
  }
}

class FakeBinding implements ProjectBinding {
  FakeBinding({this.repo = 'ahmed/demo_app'});
  final String repo;
  final List<Map<String, String>> uploads = [];

  @override
  String get repoName => repo;

  @override
  Future<ProjectSnapshot> snapshot({bool full = false}) async => ProjectSnapshot(
        repo: repo,
        branch: 'main',
        statusLine: 'فشل · قبل 3 دقائق · الخطوة الفاشلة: flutter build apk',
        errorText:
            "lib/main.dart:42:8: Error: Undefined name 'counter'.\nflutter build apk exited with 1",
        files: [
          FileEntry('pubspec.yaml', 320),
          FileEntry('lib/main.dart', 2048),
          FileEntry('.github/workflows/build.yml', 900),
        ],
        contents: {
          'pubspec.yaml': 'name: demo_app\nenvironment:\n  sdk: ^3.5.0\n',
          'lib/main.dart': 'void main() {\n  runApp(const App());\n}\n',
        },
      );

  @override
  Future<void> applyAndBuild(Map<String, String> changes, {String? message}) async {
    uploads.add(changes);
  }
}
