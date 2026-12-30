import 'package:flutter/material.dart';

import 'build_health.dart';
import 'i18n.dart';
import 'theme.dart';

/// بطاقة تقول سبب توقّف البناء بما رآه التطبيق فعلًا، ومعها خطوة تالية.
class DiagnosisCard extends StatefulWidget {
  const DiagnosisCard({
    super.key,
    required this.diagnosis,
    this.onOpenActions,
    this.onRetry,
    this.retryLabel,
  });

  final BuildDiagnosis diagnosis;
  final VoidCallback? onOpenActions;
  final VoidCallback? onRetry;
  final String? retryLabel;

  @override
  State<DiagnosisCard> createState() => _DiagnosisCardState();
}

class _DiagnosisCardState extends State<DiagnosisCard> {
  bool _showChecks = false;

  @override
  Widget build(BuildContext context) {
    final d = widget.diagnosis;
    final severe = const {
      'archived',
      'actions-disabled',
      'no-workflow',
      'token-scope',
      'workflow-not-registered',
    }.contains(d.code);
    final tint = severe ? const Color(0xFF2A1518) : const Color(0xFF2A2314);
    final edge = severe ? const Color(0xFF7A2C33) : folderColor;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(12, 11, 12, 10),
      decoration: BoxDecoration(
        color: tint,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: edge),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(severe ? Icons.report_gmailerrorred : Icons.info_outline,
                  size: 18, color: edge),
              const SizedBox(width: 8),
              Expanded(
                child: Text(d.headline,
                    style: const TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        fontWeight: FontWeight.w700)),
              ),
            ],
          ),
          if (d.detail != null)
            Padding(
              padding: const EdgeInsets.only(top: 6, right: 26),
              child: Text(d.detail!,
                  style: const TextStyle(color: mutedColor, fontSize: 12)),
            ),
          if (d.checks.isNotEmpty) ...[
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => setState(() => _showChecks = !_showChecks),
                child: Text(
                    _showChecks
                        ? tr('إخفاء ما تحققنا منه', 'Hide what we checked')
                        : tr('ما تحققنا منه', 'What we checked'),
                    style: const TextStyle(fontSize: 12)),
              ),
            ),
            if (_showChecks)
              for (final line in d.checks)
                Padding(
                  padding: const EdgeInsets.only(bottom: 3, right: 4),
                  child: Text(line,
                      textDirection: TextDirection.ltr,
                      style: const TextStyle(
                          color: mutedColor, fontSize: 11.5, height: 1.4)),
                ),
          ],
          const SizedBox(height: 4),
          Row(
            children: [
              if (widget.onOpenActions != null)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: widget.onOpenActions,
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: Text(tr('صفحة Actions', 'Actions page'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF9FB0CC),
                      side: const BorderSide(color: borderColor),
                      minimumSize: const Size.fromHeight(44),
                    ),
                  ),
                ),
              if (widget.onOpenActions != null && widget.onRetry != null)
                const SizedBox(width: 8),
              if (widget.onRetry != null)
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: widget.onRetry,
                    icon: const Icon(Icons.replay, size: 16),
                    label: Text(
                        widget.retryLabel ?? tr('أعد الإرسال', 'Dispatch again'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12.5)),
                    style: OutlinedButton.styleFrom(
                        minimumSize: const Size.fromHeight(44)),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// شريط الانتظار: نصّ يتغيّر مع الوقت بدل دوّارة صامتة.
class AwaitBanner extends StatelessWidget {
  const AwaitBanner({
    super.key,
    required this.text,
    required this.elapsed,
    this.onDismiss,
    this.onRetry,
  });

  final String text;
  final Widget elapsed;
  final VoidCallback? onDismiss;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 6),
        decoration: BoxDecoration(
          color: const Color(0xFF17243C),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: accent),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: const LinearProgressIndicator(
                  minHeight: 4, backgroundColor: bgColor),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                const Icon(Icons.outbox, size: 16, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(text,
                      style: const TextStyle(fontSize: 12.5, height: 1.45)),
                ),
              ],
            ),
            Row(
              children: [
                elapsed,
                const Spacer(),
                if (onDismiss != null)
                  TextButton(
                    onPressed: onDismiss,
                    child: Text(tr('تجاهل الانتظار', 'Stop waiting'),
                        style: const TextStyle(fontSize: 12)),
                  ),
                if (onRetry != null)
                  TextButton(
                    onPressed: onRetry,
                    child: Text(tr('أعد الإرسال', 'Dispatch again'),
                        style: const TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ],
        ),
      );
}
