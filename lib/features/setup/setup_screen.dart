import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../core/storage/settings_store.dart';
import '../../core/ui/app_ui.dart';
import '../../core/ui/campus_drawing.dart';
import '../../core/widgets/widget_data.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});

  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _accountController = TextEditingController();
  final _passwordController = TextEditingController();
  final _roomController = TextEditingController();
  bool _obscurePassword = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _accountController.addListener(_refresh);
    _passwordController.addListener(_refresh);
    _roomController.addListener(_refresh);
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  bool get _valid =>
      _accountController.text.trim().isNotEmpty &&
      _passwordController.text.isNotEmpty &&
      SettingsStore.isValidRoomNo(_roomController.text);

  Future<void> _submit() async {
    if (!_valid || _saving) return;
    setState(() => _saving = true);
    final store = context.read<SettingsStore>();
    final widgets = context.read<WidgetPublisher>();
    try {
      await store.saveSetup(
        account: _accountController.text,
        password: _passwordController.text,
        roomNo: _roomController.text,
      );
      await widgets.publishSchedule(
        schedule: store.schedule,
        semesterStart: store.semesterStart,
      );
      await widgets.publishElectricity(store.balance);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('保存失败，请重试')));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _accountController.dispose();
    _passwordController.dispose();
    _roomController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compact = MediaQuery.sizeOf(context).height < 690;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: AutofillGroup(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.auto_stories_rounded,
                          size: 32,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          'newclass',
                          style: theme.textTheme.headlineSmall?.copyWith(
                            letterSpacing: -1.3,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '南京理工大学泰州科技学院',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (!compact) ...[
                      const SizedBox(height: 16),
                      const CampusDrawing(),
                    ],
                    const SizedBox(height: 26),
                    const SectionLabel(text: '教务登录'),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _accountController,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.username],
                      decoration: const InputDecoration(
                        labelText: '教务账号',
                        prefixIcon: Icon(Icons.person_outline_rounded),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passwordController,
                      obscureText: _obscurePassword,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.password],
                      decoration: InputDecoration(
                        labelText: '密码',
                        prefixIcon: const Icon(Icons.lock_outline_rounded),
                        suffixIcon: IconButton(
                          tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                          icon: Icon(
                            _obscurePassword
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),
                    const SectionLabel(text: '寝室电费'),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _roomController,
                      keyboardType: TextInputType.number,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => _submit(),
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                        LengthLimitingTextInputFormatter(6),
                      ],
                      decoration: InputDecoration(
                        labelText: '宿舍房间号',
                        hintText: '3–6 位数字',
                        errorText:
                            _roomController.text.isNotEmpty &&
                                !SettingsStore.isValidRoomNo(
                                  _roomController.text,
                                )
                            ? '请输入 3–6 位数字'
                            : null,
                        prefixIcon: const Icon(Icons.meeting_room_outlined),
                      ),
                    ),

                    const SizedBox(height: 26),
                    PrimaryButton(
                      label: '开始使用',
                      icon: Icons.arrow_forward_rounded,
                      loading: _saving,
                      onPressed: _valid ? _submit : null,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
