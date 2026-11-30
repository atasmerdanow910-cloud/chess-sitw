import 'package:material_ui/material_ui.dart';

import '../app_scope.dart';
import '../core/theme/tokens.dart';
import '../data/chat_remote.dart';
import 'api_errors.dart';

/// Reasons people choose from for products and shops; reviews and chats have their own lists.
const productReasons = [ReportWhy.fraud, ReportWhy.prohibited, ReportWhy.wrongInfo, ReportWhy.other];
const reviewReasons = [ReportWhy.wrongInfo, ReportWhy.rude, ReportWhy.spam, ReportWhy.other];

/// "Пожаловаться" on a product, a shop or a review: the complaint goes to the platform owner's
/// list (Owner panel → Complaints). Signing in is needed; the demo build only confirms.
Future<void> showReportSheet(
  BuildContext context, {
  required ReportTarget target,
  required String targetId,
  List<ReportWhy> reasons = productReasons,
}) async {
  final l = context.l10n;
  final auth = context.app.auth;
  if (auth.serverConnected && !auth.signedIn) {
    context.showMessage(l.signInToReport);
    return;
  }
  final answer = await showModalBottomSheet<(ReportWhy, String)>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _ReportSheet(reasons: reasons),
  );
  if (answer == null || !context.mounted) return;
  if (!auth.serverConnected) {
    context.showMessage(l.reportSent);
    return;
  }
  try {
    await ChatApi(auth.api).report(target, targetId, answer.$1, note: answer.$2);
    if (context.mounted) context.showMessage(l.reportSent);
  } catch (e) {
    if (context.mounted) context.showMessage(errorText(l, e));
  }
}

class _ReportSheet extends StatefulWidget {
  const _ReportSheet({required this.reasons});

  final List<ReportWhy> reasons;

  @override
  State<_ReportSheet> createState() => _ReportSheetState();
}

class _ReportSheetState extends State<_ReportSheet> {
  ReportWhy? _reason;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    String label(ReportWhy r) => switch (r) {
      ReportWhy.fraud => l.reasonFraud,
      ReportWhy.prohibited => l.reasonProhibited,
      ReportWhy.wrongInfo => l.reasonWrongInfo,
      ReportWhy.spam => l.reasonSpam,
      ReportWhy.rude => l.reasonRude,
      ReportWhy.other => l.reasonOther,
    };
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(AppSpace.lg, 0, AppSpace.lg, AppSpace.lg + MediaQuery.viewInsetsOf(context).bottom),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: AppSpace.lg),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                child: Text(l.reportTitle, style: context.text.titleLarge),
              ),
              const SizedBox(height: AppSpace.sm),
              RadioGroup<ReportWhy>(
                groupValue: _reason,
                onChanged: (v) => setState(() => _reason = v),
                child: Column(
                  children: [
                    for (final r in widget.reasons)
                      RadioListTile<ReportWhy>(
                        value: r,
                        title: Text(label(r)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: AppSpace.sm),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppRadii.sm)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              TextField(
                controller: _note,
                maxLength: 500,
                minLines: 1,
                maxLines: 3,
                decoration: InputDecoration(labelText: l.reportNoteField),
              ),
              const SizedBox(height: AppSpace.sm),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _reason == null ? null : () => Navigator.pop(context, (_reason!, _note.text.trim())),
                  child: Text(l.send),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
