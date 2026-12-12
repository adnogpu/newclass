import 'dart:convert';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/ui/app_ui.dart';
import '../../core/update/apk_installer.dart';
import '../../data/update_service.dart';

Future<void> showUpdateDialog(BuildContext context, UpdateInfo info) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UpdateDialog(info: info),
  );
}

class _UpdateDialog extends StatefulWidget {
  const _UpdateDialog({required this.info});

  final UpdateInfo info;

  @override
  State<_UpdateDialog> createState() => _UpdateDialogState();
}

class _UpdateDialogState extends State<_UpdateDialog> {
  bool _downloading = false;
  double? _progress;
  String? _error;

  Future<void> _install() async {
    setState(() {
      _downloading = true;
      _error = null;
      _progress = null;
    });
    try {
      final started = await downloadAndInstallApk(
        widget.info,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      if (!mounted) return;
      if (started) {
        Navigator.of(context).pop();
      } else {
        setState(() => _error = '当前设备不支持自动安装');
      }
    } on UpdateException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } catch (_) {
      if (mounted) setState(() => _error = '下载失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Dialog(
      constraints: const BoxConstraints(maxWidth: 460),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: LayoutBuilder(
          builder: (context, bounds) {
            final height = bounds.maxHeight;
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Flexible(
                  child: SingleChildScrollView(
                    primary: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _ReleaseHeader(info: widget.info),
                        const SizedBox(height: 18),
                        const SectionLabel(text: '更新内容'),
                        const SizedBox(height: 8),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: (height * 0.5).clamp(112.0, 380.0),
                          ),
                          child: _ReleaseNotes(notes: widget.info.notes),
                        ),
                      ],
                    ),
                  ),
                ),
                // Keep the log reachable even when an error wraps above stacked buttons.
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: height * 0.6),
                  child: SingleChildScrollView(
                    primary: false,
                    child: _actions(context),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _actions(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_downloading) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(
            value: _progress,
            borderRadius: BorderRadius.circular(4),
            backgroundColor: scheme.surfaceContainerHighest,
          ),
          const SizedBox(height: 6),
          Text(
            _progress == null
                ? '正在下载…'
                : '下载中 ${(_progress! * 100).toStringAsFixed(0)}%',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ] else if (_error != null) ...[
          const SizedBox(height: 14),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error),
            ),
          ),
        ],
        const SizedBox(height: 16),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 12,
          overflowSpacing: 6,
          children: [
            TextButton(
              onPressed: _downloading
                  ? null
                  : () => Navigator.of(context).pop(),
              child: const Text('稍后'),
            ),
            PrimaryButton(
              onPressed: _downloading ? null : _install,
              label: _downloading ? '下载中' : '下载并安装',
            ),
          ],
        ),
      ],
    );
  }
}

class _ReleaseHeader extends StatelessWidget {
  const _ReleaseHeader({required this.info});

  final UpdateInfo info;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final published = info.publishedAt?.toLocal();
    final detail = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconBadge(
              icon: Icons.system_update_alt_rounded,
              color: scheme.primary,
              background: scheme.primary.withValues(alpha: 0.11),
              size: 46,
              iconSize: 24,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '发现新版本',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                  Text(info.versionName, style: theme.textTheme.headlineSmall),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            Text('构建 ${info.versionCode}', style: detail),
            if (info.size > 0)
              Text('${info.sizeMb.toStringAsFixed(1)} MB', style: detail),
          ],
        ),
        if (published != null) ...[
          const SizedBox(height: 3),
          Text(
            '发布时间 ${DateFormat('yyyy-MM-dd HH:mm').format(published)}',
            style: detail,
          ),
        ],
      ],
    );
  }
}

class _ReleaseNotes extends StatefulWidget {
  const _ReleaseNotes({required this.notes});

  final String notes;

  @override
  State<_ReleaseNotes> createState() => _ReleaseNotesState();
}

class _ReleaseNotesState extends State<_ReleaseNotes> {
  final _scroll = ScrollController();
  late final _lines = const LineSplitter()
      .convert(widget.notes)
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLowest,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
        child: Scrollbar(
          controller: _scroll,
          thumbVisibility: true,
          child: ListView.builder(
            shrinkWrap: true,
            controller: _scroll,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            itemCount: _lines.isEmpty ? 1 : _lines.length,
            itemBuilder: (context, index) {
              if (_lines.isEmpty) return const Text('本次更新包含界面优化和问题修复。');
              return _noteLine(context, index);
            },
          ),
        ),
      ),
    );
  }

  Widget _noteLine(BuildContext context, int index) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final line = _lines[index];
    if (line.startsWith('## ')) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (index > 0) const Divider(height: 24),
          StatusBadge(
            label: line.substring(3).trim(),
            foreground: scheme.primary,
            background: scheme.primary.withValues(alpha: 0.1),
          ),
          const SizedBox(height: 4),
        ],
      );
    }
    if (line.startsWith('###')) {
      return Padding(
        padding: EdgeInsets.only(top: index == 0 ? 0 : 8, bottom: 3),
        child: Text(
          line.replaceFirst(RegExp(r'^#+\s*'), ''),
          style: theme.textTheme.titleSmall,
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(
              top: MediaQuery.textScalerOf(context).scale(8),
            ),
            child: Icon(Icons.circle, size: 5, color: scheme.tertiary),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              line.replaceFirst(RegExp(r'^[-*]\s*'), ''),
              style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
