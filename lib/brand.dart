import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'i18n.dart';
import 'theme.dart';

const store = FlutterSecureStorage();

/// نص الاسم العربي كما أرسله أحمد حرفيًا: حروف عربية مع علامات تشكيل وتطويل
/// وعلامة من نطاق آخر (U+07AC) تُرسم بالخط المرفق لا بخط النظام.
const brandArabic = 'اެݪــمِــكِــسُــيُــكِــيُ';

/// الاسم الإنجليزي كما أرسله: حروف Mathematical Alphanumeric (U+1D434…).
const brandLatin = '𝐴𝐿𝑀𝐴𝐾𝑆𝐸𝐾𝐸';

/// نص عادي للعنوان والأماكن التي يرسمها النظام بخطه هو (مثل واجهة المشغّل).
const namePlainAr = 'المكسيكي';
const namePlainEn = 'ALMAKSEKE';

const appName = namePlainAr;
const aboutLine = '$namePlainAr · $namePlainEn';

/// عائلات الخطوط المرفقة داخل التطبيق لاسم العلامة فقط.
const brandLatinFamily = 'BrandMath';
const brandFallback = ['BrandArabic', 'BrandThaana'];

const _glow = Color(0xFF4F8CFF);
const _glowWarm = Color(0xFFFFB020);

/// الاسم المزخرف: تدرّج لوني وتوهّج خفيف، بالخطوط المرفقة كي لا يظهر مربع فارغ.
class NameMark extends StatelessWidget {
  const NameMark({
    super.key,
    this.size = 22,
    this.glow = 0.5,
    this.both = false,
    this.forceLatin,
  });

  final double size;
  final double glow;

  /// يعرض السطرين: العربي والإنجليزي.
  final bool both;

  /// true يعرض الإنجليزي، false يعرض العربي، null يتبع لغة الواجهة.
  final bool? forceLatin;

  bool get _latin => forceLatin ?? (lang.value == 'en');

  @override
  Widget build(BuildContext context) {
    final line = _latin ? brandLatin : brandArabic;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _GlowName(text: line, size: size, glow: glow, latin: _latin),
        if (both)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              _latin ? namePlainAr : namePlainEn,
              textDirection: _latin ? TextDirection.rtl : TextDirection.ltr,
              style: TextStyle(
                fontSize: size * 0.42,
                letterSpacing: 2.4,
                fontWeight: FontWeight.w600,
                color: mutedColor,
              ),
            ),
          ),
      ],
    );
  }
}

class _GlowName extends StatelessWidget {
  const _GlowName({
    required this.text,
    required this.size,
    required this.glow,
    required this.latin,
  });

  final String text;
  final double size;
  final double glow;
  final bool latin;

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (rect) => LinearGradient(
          begin: Alignment(-1, -0.5 + 0.4 * glow),
          end: Alignment(1, 0.5 - 0.4 * glow),
          colors: const [Colors.white, Color(0xFFC9DDFF), _glowWarm],
          stops: const [0.0, 0.55, 1.0],
        ).createShader(rect),
        child: Text(
          text,
          maxLines: 1,
          textDirection: latin ? TextDirection.ltr : TextDirection.rtl,
          style: TextStyle(
            fontFamily: brandLatinFamily,
            fontFamilyFallback: brandFallback,
            fontSize: size,
            height: 1.5,
            fontWeight: FontWeight.w700,
            color: Colors.white,
            shadows: [
              Shadow(
                  color: _glow.withOpacity(0.30 + 0.40 * glow),
                  blurRadius: 6 + 14 * glow),
              Shadow(color: _glow.withOpacity(0.22 * glow), blurRadius: 20),
            ],
          ),
        ),
      ),
    );
  }
}

/// علامة متحركة: توهّج يتنفّس ببطء حول الاسم.
class Brand extends StatefulWidget {
  const Brand({super.key});
  @override
  State<Brand> createState() => _BrandState();
}

class _BrandState extends State<Brand> with SingleTickerProviderStateMixin {
  late final glow =
      AnimationController(vsync: this, duration: const Duration(seconds: 3))
        ..repeat(reverse: true);

  @override
  void dispose() {
    glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: glow,
        builder: (_, __) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(children: [
            SizedBox(
                width: 220,
                height: 150,
                child: CustomPaint(painter: _Building(glow.value))),
            const SizedBox(height: 10),
            NameMark(size: 34, glow: glow.value, both: true),
          ]),
        ),
      );
}

class _Building extends CustomPainter {
  _Building(this.t);
  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 220, size.height / 160);
    final line = Paint()
      ..color = _glow
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    final halo = Paint()
      ..color = _glow.withOpacity(0.3 + 0.5 * t)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 8
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
    final shape = Path()
      ..addRect(const Rect.fromLTRB(20, 60, 85, 150))
      ..addRect(const Rect.fromLTRB(85, 95, 135, 150))
      ..moveTo(170, 150)
      ..lineTo(170, 15)
      ..lineTo(60, 15)
      ..moveTo(170, 15)
      ..lineTo(205, 15)
      ..moveTo(170, 40)
      ..lineTo(125, 15)
      ..moveTo(110, 15)
      ..lineTo(110, 55)
      ..addRect(const Rect.fromLTRB(96, 55, 124, 75))
      ..moveTo(5, 150)
      ..lineTo(215, 150);
    canvas.drawPath(shape, halo);
    canvas.drawPath(shape, line);
    final window = Paint()..color = Colors.white.withOpacity(0.4 + 0.6 * t);
    for (var x = 30.0; x < 80; x += 18) {
      for (var y = 72.0; y < 135; y += 20) {
        canvas.drawRect(Rect.fromLTWH(x, y, 9, 11), window);
      }
    }
    for (var x = 95.0; x < 130; x += 18) {
      canvas.drawRect(Rect.fromLTWH(x, 110, 9, 11), window);
    }
  }

  @override
  bool shouldRepaint(_Building old) => old.t != t;
}
