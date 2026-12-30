import 'i18n.dart';

/// سبب واضح لعدم قدرة التطبيق على بدء البناء، بالعربية والإنجليزية.
class BuildBlocked implements Exception {
  BuildBlocked(
    this.code, {
    required this.ar,
    required this.en,
    this.detail,
    this.url,
  });

  /// رمز ثابت للاختبار والتمييز: no-workflow، actions-disabled، archived، fork،
  /// dispatch-rejected، ref-missing، token-scope، no-run.
  final String code;
  final String ar;
  final String en;
  final String? detail;
  final String? url;

  String get message => tr(ar, en);

  @override
  String toString() => message;
}

/// نتيجة إرسال طلب بناء إلى GitHub، كما رآها التطبيق فعلًا.
class DispatchOutcome {
  DispatchOutcome({
    required this.status,
    required this.ref,
    required this.workflowId,
    required this.workflowName,
    required this.workflowPath,
    required this.at,
    this.message,
  });

  final int status;
  final String ref;
  final Object? workflowId;
  final String workflowName;
  final String workflowPath;
  final DateTime at;
  final String? message;

  /// GitHub يعيد 204 عند القبول. أي شيء آخر لم يُقبل.
  bool get accepted => status == 204 || status == 201 || status == 200;

  String get workflowLabel =>
      workflowPath.isEmpty ? workflowName : workflowPath;
}
