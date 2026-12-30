import 'package:apk_forge/theme.dart';
import 'package:apk_forge/ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'harness.dart';

void main() {
  setUpAll(loadFonts);

  for (final size in const [Size(390, 844), Size(360, 640)]) {
    final tag = '${size.width.toInt()}x${size.height.toInt()}';
    testWidgets('تبويبات المشروع الثلاثة بلا فيض عند $tag', (tester) async {
      await pumpScreen(
        tester,
        size,
        Scaffold(
          backgroundColor: bgColor,
          body: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                Segmented(
                  labels: const ['البناء', 'الملفات', 'الذكاء'],
                  index: 0,
                  filled: true,
                  onChanged: (_) {},
                ),
                const SizedBox(height: 14),
                Segmented(
                  labels: const ['البناء', 'الملفات', 'الذكاء'],
                  index: 2,
                  onChanged: (_) {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
}
