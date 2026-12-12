import 'package:material_ui/material_ui.dart';

import '../../data/schedule_api.dart';

Future<int?> showCaptchaSheet(
  BuildContext context,
  CaptchaChallenge challenge, {
  String? notice,
}) {
  return showModalBottomSheet<int>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _CaptchaSheet(challenge: challenge, notice: notice),
  );
}

class _CaptchaSheet extends StatefulWidget {
  const _CaptchaSheet({required this.challenge, this.notice});

  final CaptchaChallenge challenge;
  final String? notice;

  @override
  State<_CaptchaSheet> createState() => _CaptchaSheetState();
}

class _CaptchaSheetState extends State<_CaptchaSheet> {
  final _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final value = int.tryParse(_controller.text.trim());
    if (value == null) {
      setState(() => _error = '请输入计算结果');
      return;
    }
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          22,
          0,
          22,
          MediaQuery.viewInsetsOf(context).bottom + 24,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '验证码',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                const CloseButton(),
              ],
            ),
            if (widget.notice != null)
              Text(widget.notice!, style: TextStyle(color: scheme.error)),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 12,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Image.memory(
                      widget.challenge.imageBytes,
                      width: 120,
                      height: 48,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                SizedBox(
                  width: 148,
                  child: TextField(
                    controller: _controller,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(
                      signed: true,
                    ),
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: '计算结果',
                      errorText: _error,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 22),
            FilledButton(onPressed: _submit, child: const Text('同步')),
          ],
        ),
      ),
    );
  }
}
