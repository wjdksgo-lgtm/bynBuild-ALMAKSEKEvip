import 'package:apk_forge/ai_page.dart';
import 'package:apk_forge/build_health.dart';
import 'package:apk_forge/diagnosis_card.dart';
import 'package:apk_forge/ai_models.dart';
import 'package:apk_forge/brand.dart';
import 'package:apk_forge/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

const _reply = '''
سبب الخطأ أن `counter` غير معرّف قبل أول بناء. أضفت المتغيّر وأصلحت الاستدعاء.

```dart
int counter = 0;

void main() {
  runApp(const App());
}
```

```json
{"summary":"تعريف counter قبل الاستخدام","files":[{"path":"lib/main.dart","content":"int counter = 0;\\n\\nvoid main() {\\n  runApp(const App());\\n}\\n"}]}
```
''';

void main() {
  setUpAll(loadFonts);

  Future<FakeBinding> pumpAi(WidgetTester tester, Size size) async {
    final binding = FakeBinding();
    final engine = FakeEngine(_reply);
    await pumpScreen(
      tester,
      size,
      AiPage(
        binding: binding,
        engine: engine,
        settings: AiSettings(provider: AiProvider.gemini, key: 'test-key', model: 'gemini-2.0-flash'),
      ),
    );
    await tester.enterText(find.byType(TextField), 'عدل لي الخطأ');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
    return binding;
  }

  for (final size in const [Size(390, 844), Size(360, 640)]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('شاشة الذكاء بلا فيض عند $tag', (tester) async {
      final binding = await pumpAi(tester, size);
      expect(tester.takeException(), isNull);
      // ورقة التعديلات تظهر أولًا؛ نلغيها لالتقاط المحادثة نفسها.
      await tester.tap(find.text('إلغاء'));
      await tester.pumpAndSettle();
      expect(binding.uploads, isEmpty);
      expect(find.textContaining('سبب الخطأ'), findsWidgets);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/ai_chat_$tag.png'),
      );
    });
  }

  testWidgets('ورقة التعديلات بلا فيض', (tester) async {
    await pumpAi(tester, const Size(390, 844));
    expect(tester.takeException(), isNull);
    expect(find.textContaining('سيتغيّر'), findsWidgets);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/ai_changes_390x844.png'),
    );
  });

  testWidgets('شاشة الإعدادات بلا فيض', (tester) async {
    await pumpScreen(
      tester,
      const Size(390, 844),
      Scaffold(
        backgroundColor: bgColor,
        body: AiSettingsSheet(
          settings: AiSettings(provider: AiProvider.gemini, key: '', model: ''),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/ai_settings_390x844.png'),
    );
  });

  testWidgets('بطاقة سبب التوقف بلا فيض عند 360x640', (tester) async {
    await pumpScreen(
      tester,
      const Size(360, 640),
      Scaffold(
        backgroundColor: bgColor,
        body: ListView(
          padding: const EdgeInsets.all(14),
          children: [
            AwaitBanner(
              text: 'أرسلنا الطلب إلى GitHub، ننتظر أن يظهر التشغيل…',
              elapsed: const Text('منتظر منذ 12 ثانية',
                  style: TextStyle(color: mutedColor, fontSize: 11.5)),
              onDismiss: () {},
              onRetry: () {},
            ),
            DiagnosisCard(
              diagnosis: BuildDiagnosis(
                code: 'no-runner',
                headline:
                    'GitHub لم يخصّص مشغّلًا (runner) لهذا التشغيل بعد، وهو ما يحدث عادة بسبب حد الاستخدام أو طريقة دفع متعثرة أو ضغط على طوابير GitHub.',
                detail: null,
                checks: const [
                  '✔ repository is not archived',
                  '✔ Actions is enabled in the repository',
                  '✔ a workflow file exists on main',
                  '✔ token has the workflow scope',
                  '✔ GitHub accepted the dispatch (204)',
                ],
                repo: 'ahmed/demo_app',
              ),
              onOpenActions: () {},
              onRetry: () {},
            ),
            DiagnosisCard(
              diagnosis: BuildDiagnosis(
                code: 'no-workflow',
                headline:
                    'لا يوجد ملف workflow على الفرع main، فلا شيء ليبدأه GitHub.',
                checks: const [],
                repo: 'ahmed/demo_app',
                retryable: false,
              ),
              onOpenActions: () {},
            ),
          ],
        ),
      ),
    );
    // شريط الانتظار يتحرك دائمًا، فنلتقط لقطة بعد إطار واحد.
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/build_diagnosis_360x640.png'),
    );
  });

  testWidgets('اسم العلامة يُرسم كاملًا بلا مربعات', (tester) async {
    await pumpScreen(
      tester,
      const Size(390, 420),
      Scaffold(
        backgroundColor: bgColor,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: const [
                NameMark(size: 40, glow: 0.7, both: true),
                SizedBox(height: 24),
                NameMark(size: 26, glow: 0.4, forceLatin: true),
                SizedBox(height: 24),
                NameMark(size: 26, glow: 0.4, forceLatin: false),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/brand_390x420.png'),
    );
  });
}
