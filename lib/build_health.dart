import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'errors.dart';
import 'github.dart';
import 'i18n.dart';

/// ما يستطيع التطبيق رؤيته عن مستودع قبل الحكم على سبب توقّف البناء.
class RepoFacts {
  RepoFacts({
    required this.branch,
    required this.archived,
    required this.disabled,
    required this.fork,
    required this.actionsEnabled,
    required this.workflows,
    required this.workflowFiles,
    required this.scopes,
  });

  final String branch;
  final bool archived;
  final bool disabled;
  final bool fork;

  /// null يعني أن التطبيق لم يستطع قراءتها (صلاحية أو اتصال).
  final bool? actionsEnabled;
  final List workflows;
  final List<String> workflowFiles;
  final List<String>? scopes;
}

/// تشخيص واحد جاهز للعرض: سطر واضح + تفاصيل + ما تحقّق منه التطبيق.
class BuildDiagnosis {
  BuildDiagnosis({
    required this.headline,
    this.detail,
    this.fix,
    required this.checks,
    required this.repo,
    this.retryable = true,
    this.code = 'unknown',
  });

  final String headline;
  final String? detail;
  final String? fix;
  final List<String> checks;
  final String repo;
  final bool retryable;
  final String code;

  String get actionsUrl => 'https://github.com/$repo/actions';
}

/// يقرأ من GitHub كل ما يمكن قراءته عن المستودع وحالته.
Future<RepoFacts> inspect(GitHub gh, String full) async {
  Map repo = const {};
  try {
    repo = await gh.repoInfo(full);
  } catch (_) {
    repo = const {};
  }
  final branch = '${repo['default_branch'] ?? 'main'}';
  Map? perms;
  try {
    perms = await gh.actionsPermissions(full);
  } catch (_) {
    perms = null;
  }
  List flows = const [];
  try {
    flows = await gh.workflows(full);
  } catch (_) {
    flows = const [];
  }
  var files = <String>[];
  try {
    final tree = await gh.tree(full, branch);
    files = [
      for (final e in tree)
        if (e['type'] == 'blob' && _isWorkflowPath('${e['path']}')) '${e['path']}',
    ];
  } catch (_) {
    files = <String>[];
  }
  List<String>? scopes;
  try {
    scopes = await gh.scopes();
  } catch (_) {
    scopes = null;
  }
  return RepoFacts(
    branch: branch,
    archived: repo['archived'] == true,
    disabled: repo['disabled'] == true,
    fork: repo['fork'] == true,
    actionsEnabled: perms == null ? null : perms['enabled'] == true,
    workflows: flows,
    workflowFiles: files,
    scopes: scopes,
  );
}

bool _isWorkflowPath(String path) =>
    path.startsWith('.github/workflows/') &&
    (path.endsWith('.yml') || path.endsWith('.yaml'));

/// حالة GitHub نفسه؛ تُقرأ فقط عندما يكون تشغيل عالقًا فعلًا.
Future<String?> githubIncident() async {
  try {
    final res = await http
        .get(Uri.parse('https://www.githubstatus.com/api/v2/status.json'))
        .timeout(const Duration(seconds: 8));
    if (res.statusCode != 200) return null;
    final data = jsonDecode(res.body);
    if (data is! Map) return null;
    final status = data['status'];
    if (status is! Map) return null;
    if ('${status['indicator']}' == 'none') return null;
    return '${status['description']}';
  } catch (_) {
    return null;
  }
}

/// يجمع كل ما يستطيع التطبيق رؤيته ويحوّله إلى سطر واحد صادق.
Future<BuildDiagnosis> diagnoseBuild(
  GitHub gh,
  String full, {
  Map? run,
  List? steps,
  DispatchOutcome? dispatch,
  bool checkGitHub = false,
}) async {
  final facts = await inspect(gh, full);
  final checks = <String>[];

  void check(bool ok, String ar, String en) =>
      checks.add('${ok ? '✔' : '✘'} ${tr(ar, en)}');

  check(!facts.archived, 'المستودع غير مؤرشف', 'repository is not archived');
  check(facts.actionsEnabled != false, 'Actions مفعّلة في المستودع',
      'Actions is enabled in the repository');
  check(facts.workflowFiles.isNotEmpty,
      'يوجد ملف workflow على الفرع ${facts.branch}',
      'a workflow file exists on ${facts.branch}');
  if (facts.scopes != null) {
    check(facts.scopes!.contains('workflow'),
        'التوكن يملك صلاحية workflow', 'token has the workflow scope');
  }
  if (dispatch != null) {
    check(dispatch.accepted,
        'GitHub قبل طلب البناء (${dispatch.status})',
        'GitHub accepted the dispatch (${dispatch.status})');
  }

  BuildDiagnosis make(String code, String headline, String en, String? detail,
          {String? fix, bool retryable = true}) =>
      BuildDiagnosis(
        code: code,
        headline: tr(headline, en),
        detail: detail,
        fix: fix,
        checks: checks,
        repo: full,
        retryable: retryable,
      );

  if (facts.archived) {
    return make(
        'archived',
        'المستودع مؤرشف، وGitHub لا يشغّل أي بناء على مستودع مؤرشف.',
        'The repository is archived, so GitHub runs nothing on it.',
        tr('أزل الأرشفة من إعدادات المستودع في GitHub ثم أعد المحاولة.',
            'Unarchive the repository in GitHub settings, then try again.'),
        retryable: false);
  }
  if (facts.actionsEnabled == false) {
    return make(
        'actions-disabled',
        'خدمة Actions متوقفة لهذا المستودع، لذلك يبقى البناء في الانتظار بلا بدء.',
        'Actions is disabled for this repository, so the build stays queued.',
        tr('شغّلها من Settings ← Actions ← Allow all actions ثم أعد المحاولة.',
            'Enable it in Settings → Actions → Allow all actions, then retry.'),
        retryable: false);
  }
  if (facts.workflowFiles.isEmpty && facts.workflows.isEmpty) {
    return make(
        'no-workflow',
        'لا يوجد ملف workflow على الفرع ${facts.branch}، فلا شيء ليبدأه GitHub.',
        'There is no workflow file on ${facts.branch}, so GitHub has nothing to run.',
        tr('ارفع مشروعًا فيه ‎.github/workflows‎ ثم أعد المحاولة.',
            'Upload a project containing .github/workflows, then retry.'),
        retryable: false);
  }
  if (facts.workflows.isEmpty) {
    return make(
        'workflow-not-registered',
        'الملف موجود لكن GitHub لا يعرض أي workflow مسجّل، غالبًا لأن Actions لا تقرأ هذا الفرع.',
        'The file exists but GitHub lists no registered workflow, usually because Actions does not read this branch.',
        tr('تأكد أن الفرع الافتراضي هو ${facts.branch} وأن الملف داخل ‎.github/workflows‎.',
            'Check that ${facts.branch} is the default branch and the file sits in .github/workflows.'),
        retryable: false);
  }
  if (facts.scopes != null && !facts.scopes!.contains('workflow')) {
    return make(
        'token-scope',
        'التوكن لا يملك صلاحية workflow، فلا يستطيع تشغيل ملفات الـ workflow.',
        'The token lacks the workflow scope, so it cannot run workflow files.',
        tr('أعد الدخول وامنح صلاحية workflow، أو استخدم توكنًا يملكها.',
            'Sign in again with the workflow scope, or use a token that has it.'),
        retryable: false);
  }
  if (dispatch != null && !dispatch.accepted) {
    return make(
        'dispatch-rejected',
        'رفض GitHub طلب البناء (${dispatch.status})${dispatch.message == null ? '' : ': ${dispatch.message}'}.',
        'GitHub rejected the dispatch (${dispatch.status})${dispatch.message == null ? '' : ': ${dispatch.message}'}.',
        null);
  }
  if (facts.fork) {
    return make(
        'fork',
        'المستودع نسخة (fork)، وGitHub لا يشغّل Actions على نسخة لم تُفعّل لها Actions.',
        'The repository is a fork, and GitHub does not run Actions on a fork until they are enabled.',
        tr('افتح صفحة Actions واختر تفعيل الـ workflow لهذه النسخة.',
            'Open the Actions page and enable the workflow for this fork.'),
        retryable: false);
  }

  final status = '${run?['status'] ?? ''}';
  final queued = run != null &&
      status != 'completed' &&
      status != 'in_progress';
  if (queued) {
    var started = false;
    try {
      final jobs = await gh.jobsOf(full, run['id']);
      started = jobs.any((j) => j['started_at'] != null);
    } catch (_) {
      started = false;
    }
    if (!started) {
      if (checkGitHub) {
        final incident = await githubIncident();
        if (incident != null) {
          return make(
              'github-incident',
              'GitHub نفسه يعلن عن عطل الآن: $incident. البناء ينتظر عندهم لا عندك.',
              'GitHub is reporting an incident: $incident. The build is waiting on their side.',
              null);
        }
      }
      return make(
          'no-runner',
          'GitHub لم يخصّص مشغّلًا (runner) لهذا التشغيل بعد، وهو ما يحدث عادة بسبب حد الاستخدام أو طريقة دفع متعثرة أو ضغط على طوابير GitHub.',
          'GitHub has not assigned a runner yet, which usually means a usage limit, a failed payment method, or queue pressure.',
          tr('افتح صفحة Actions وتأكد من Billing ← Actions، أو ألغِ التشغيل وأعد الإرسال.',
              'Open the Actions page and check Billing → Actions, or cancel and dispatch again.'));
    }
  }

  return make(
      'queued',
      'التشغيل موجود عند GitHub ولم يبدأ بعد. التطبيق يتحقق منه كل فترة ويريك أي خطوة تتحرك.',
      'The run exists at GitHub and has not started yet. The app keeps checking and shows any movement.',
      null);
}

/// سبب مقروء لحالة تشغيل لا تُظهرها الحالة العامة.
String runPhase(Map? run, {List? jobs}) {
  final status = '${run?['status'] ?? ''}';
  final conclusion = '${run?['conclusion'] ?? ''}';
  if (run == null) return tr('لا يوجد تشغيل', 'no run');
  switch (status) {
    case 'requested':
      return tr('GitHub يستلم الطلب', 'GitHub is receiving the request');
    case 'waiting':
      return tr('بانتظار موافقة يدوية', 'waiting for a manual approval');
    case 'pending':
      return tr('بانتظار مجموعة تشغيل أخرى', 'waiting behind another run');
    case 'queued':
      return tr('في طابور المشغّلات', 'in the runner queue');
    case 'in_progress':
      return tr('جارٍ التنفيذ', 'running');
    case 'completed':
      return conclusion == 'success'
          ? tr('اكتمل بنجاح', 'completed successfully')
          : tr('انتهى: $conclusion', 'finished: $conclusion');
    default:
      return status.isEmpty ? tr('غير معروف', 'unknown') : status;
  }
}
