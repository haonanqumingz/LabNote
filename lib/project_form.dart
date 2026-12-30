import 'package:flutter/material.dart';

void revealFieldError(GlobalKey key) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    final field = key.currentContext;
    if (field != null) Scrollable.ensureVisible(field, alignment: .25);
  });
}

String projectError(Object e) => switch (e) {
  FormatException() => e.message,
  StateError() => e.message,
  _ => '保存失败，请检查本机存储后重试。',
};

// Keep form values on validation and storage errors. No draft is written
// to the laboratory notebook until the user confirms the entire operation.
Future<bool> showProjectForm(
  BuildContext context, {
  required String title,
  required String submit,
  required List<Widget> Function(StateSetter change) fields,
  required Future<void> Function() save,
}) async {
  String? error;
  bool busy = false;
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => StatefulBuilder(
          builder: (context, change) {
            Future<void> commit() async {
              if (busy) return;
              change(() {
                busy = true;
                error = null;
              });
              try {
                await save();
                if (ctx.mounted) Navigator.of(ctx).pop(true);
              } catch (e) {
                if (context.mounted)
                  change(() {
                    busy = false;
                    error = projectError(e);
                  });
              }
            }

            return PopScope(
              canPop: !busy,
              child: AlertDialog(
                insetPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 20,
                ),
                scrollable: true,
                title: Text(title),
                content: SizedBox(
                  width: 460,
                  child: AbsorbPointer(
                    absorbing: busy,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      spacing: 14,
                      children: [
                        ...fields(change),
                        if (error != null)
                          Text(
                            error!,
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: busy ? null : () => Navigator.pop(ctx),
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: busy ? null : commit,
                    child: Text(submit),
                  ),
                ],
              ),
            );
          },
        ),
      ) ??
      false;
}
