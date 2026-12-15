part of 'tasks.dart';

Future<void> _edit(
  BuildContext context,
  TaskStore store, {
  TaskItem? original,
  TaskCourse? course,
}) async {
  final owner = store.session;
  if (owner.key.isEmpty) {
    _message(context, '请先配置教务账号');
    return;
  }
  await store.ensureLoaded();
  if (!context.mounted || owner != store.session) return;
  if (store.failed) {
    _message(context, '读取待办失败，请稍后重试');
    return;
  }
  await Navigator.push(
    context,
    MaterialPageRoute<void>(
      fullscreenDialog: true,
      builder: (_) => _TaskEditor(
        store: store,
        owner: owner,
        original: original,
        course: course,
      ),
    ),
  );
}

class _TaskEditor extends StatefulWidget {
  const _TaskEditor({
    required this.store,
    required this.owner,
    this.original,
    this.course,
  });
  final TaskStore store;
  final TaskSession owner;
  final TaskItem? original;
  final TaskCourse? course;

  @override
  State<_TaskEditor> createState() => _TaskEditorState();
}

class _TaskEditorState extends State<_TaskEditor> {
  late final _title = TextEditingController(text: widget.original?.title);
  late final _note = TextEditingController(text: widget.original?.note);
  late final _images = [...?widget.original?.images];
  final _copies = <String>{};
  late TaskCourse? _course = widget.original?.course ?? widget.course;
  late DateTime _due;
  late bool _weekly = widget.original?.weekly ?? false;
  late int? _minutes = widget.original?.minutesBefore;
  bool _busy = false;
  bool _required = false;
  bool get _current => mounted && widget.owner == widget.store.session;
  bool get _archived => widget.original?.done == true;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _due =
        widget.original?.due ?? DateTime(now.year, now.month, now.day, 23, 59);
  }

  @override
  void dispose() {
    _title.dispose();
    _note.dispose();
    unawaited(widget.store.discardDraft(_copies));
    super.dispose();
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) {
      setState(() => _required = true);
      return;
    }
    setState(() => _busy = true);
    try {
      final original = widget.original;
      final task = TaskItem(
        id: original?.id,
        title: _title.text,
        note: _note.text.trim(),
        due: _due,
        course: _course,
        minutesBefore: _minutes,
        weekly: _weekly,
        completedAt: original?.completedAt,
        images: _images,
      );
      await widget.store.save(widget.owner, task, original: original);
      if (mounted && _current) Navigator.pop(context);
    } catch (_) {
      if (mounted && _current) _message(context, '保存失败，请重新打开待办后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickImage() async {
    final store = widget.store;
    setState(() => _busy = true);
    try {
      final name = await store.images.pick();
      if (name == null) return;
      if (!_current) {
        await store.discardDraft([name]);
        return;
      }
      _copies.add(name);
      _images.add(name);
    } catch (_) {
      if (mounted && _current) _message(context, '未能添加图片，请换一张重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _chooseCourse(ScheduleData schedule) async {
    final choices = <String, Course>{};
    for (final c in schedule.courses) {
      choices.putIfAbsent(TaskCourse.link(schedule, c).series, () => c);
    }
    final courses = choices.values.toList();
    final result = await showModalBottomSheet<Course>(
      context: context,
      builder: (context) {
        final settings = context.watch<SettingsStore>();
        if (!_current || settings.schedule != schedule) {
          return const Center(child: Text('课表已更新，请重新打开'));
        }
        return SafeArea(
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: courses.length,
            itemBuilder: (context, index) {
              final course = courses[index];
              final details = [
                course.teacher,
                if (course.day >= 1 && course.day <= 7)
                  '周${'一二三四五六日'[course.day - 1]}',
                course.periodLabel,
                course.room,
                if (course.weeks.isNotEmpty) '第 ${course.weeks.join('、')} 周',
              ].where((value) => value.isNotEmpty);
              return ListTile(
                title: Text(course.name),
                subtitle: Text(details.join(' · ')),
                onTap: () => Navigator.pop(context, course),
              );
            },
          ),
        );
      },
    );
    if (_current && result != null) {
      setState(() => _course = TaskCourse.link(schedule, result));
    }
  }

  Future<void> _chooseDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: _due,
      firstDate: DateTime(1900),
      lastDate: DateTime(9999, 12, 31),
    );
    if (_current && date != null) {
      setState(
        () => _due = DateTime(
          date.year,
          date.month,
          date.day,
          _due.hour,
          _due.minute,
        ),
      );
    }
  }

  Future<void> _chooseTime() async {
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_due),
    );
    if (_current && time != null) {
      setState(
        () => _due = DateTime(
          _due.year,
          _due.month,
          _due.day,
          time.hour,
          time.minute,
        ),
      );
    }
  }

  Future<void> _remind(bool enabled) async {
    if (!enabled) {
      setState(() => _minutes = null);
      return;
    }
    setState(() => _busy = true);
    try {
      final granted = await Reminders.requestPermission();
      if (!mounted || !_current) return;
      if (!granted) {
        _message(context, '未获得通知权限，提醒未开启');
        return;
      }
      setState(() => _minutes = 30);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.watch<SettingsStore>();
    if (!_current || widget.store.settings != settings) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('账号已变化，请重新打开待办')),
      );
    }
    final schedule = settings.schedule;
    final course = _course;
    final linked = course?.resolve(schedule);
    final reminder = _minutes == null
        ? null
        : _due.subtract(Duration(minutes: _minutes!));
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.original != null
              ? '编辑待办'
              : widget.course != null
              ? '添加作业'
              : '新建待办',
        ),
        actions: [
          TextButton(onPressed: _busy ? null : _save, child: const Text('保存')),
        ],
      ),
      body: SafeArea(
        child: AbsorbPointer(
          absorbing: _busy,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            children: [
              TextField(
                controller: _title,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: '标题',
                  errorText: _required ? '请填写标题' : null,
                ),
                onChanged: (_) {
                  if (_required) setState(() => _required = false);
                },
              ),
              TextField(
                controller: _note,
                minLines: 2,
                maxLines: 6,
                maxLength: 2000,
                decoration: const InputDecoration(labelText: '备注（选填）'),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  course == null ? '关联课程' : _courseLabel(course, schedule),
                ),
                subtitle: Text(
                  course != null && linked == null
                      ? '原作业已保留，可重新关联'
                      : schedule == null || schedule.courses.isEmpty
                      ? '暂无课程，可稍后关联'
                      : linked == null
                      ? '选填'
                      : '${course!.semester} · ${linked.periodLabel}',
                ),
                onTap: schedule == null || schedule.courses.isEmpty
                    ? null
                    : () => _chooseCourse(schedule),
                trailing: course == null
                    ? const Icon(Icons.chevron_right_rounded)
                    : IconButton(
                        tooltip: '解除关联',
                        icon: const Icon(Icons.link_off_rounded),
                        onPressed: () => setState(() => _course = null),
                      ),
              ),
              const Divider(),
              const SectionLabel(text: '截止时间'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  OutlinedButton.icon(
                    onPressed: _chooseDate,
                    icon: const Icon(Icons.event_outlined),
                    label: Text(_date(_due)),
                  ),
                  OutlinedButton.icon(
                    onPressed: _chooseTime,
                    icon: const Icon(Icons.schedule_rounded),
                    label: Text(_time(_due)),
                  ),
                ],
              ),
              if (!_archived) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('每周重复'),
                  subtitle: _weekly ? const Text('完成本次后保留下一周，重开仅恢复当次') : null,
                  value: _weekly,
                  onChanged: (value) => setState(() => _weekly = value),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('静音提醒'),
                  value: _minutes != null,
                  onChanged: _remind,
                ),
                if (reminder != null) ...[
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final (minutes, label) in [
                        (0, '截止时'),
                        (10, '提前 10 分钟'),
                        (30, '提前 30 分钟'),
                        (60, '提前 1 小时'),
                        (180, '提前 3 小时'),
                        (1440, '提前 1 天'),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: _minutes == minutes,
                          onSelected: (_) => setState(() => _minutes = minutes),
                        ),
                    ],
                  ),
                  Text(
                    '${_date(reminder)} ${_time(reminder)}${!reminder.isAfter(DateTime.now()) ? ' · 本次提醒时间已过' : ''}\n未允许精确闹钟时，提醒可能延迟。',
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ] else
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('已归档，重新打开后可调整重复和提醒。'),
                ),
              const Divider(),
              SectionLabel(
                text: '图片附件',
                trailing: widget.store.images.supported
                    ? IconButton(
                        tooltip: '添加图片',
                        onPressed: _pickImage,
                        icon: const Icon(Icons.add_photo_alternate_outlined),
                      )
                    : null,
              ),
              if (_images.isNotEmpty)
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final name in _images)
                      _Attachment(
                        key: ValueKey(name),
                        editor: widget,
                        name: name,
                        remove: () => setState(() => _images.remove(name)),
                      ),
                  ],
                ),
              Text(
                widget.store.images.supported
                    ? '图片副本仅保存在本机。删除最后一条引用后，副本会自动清理。'
                    : '请在 Android 端添加图片。',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 16),
              Text(
                '待办标题可能显示在桌面组件和通知中。备注、课程和图片不会显示在这些位置。',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Attachment extends StatefulWidget {
  const _Attachment({
    super.key,
    required this.editor,
    required this.name,
    required this.remove,
  });
  final _TaskEditor editor;
  final String name;
  final VoidCallback remove;

  @override
  State<_Attachment> createState() => _AttachmentState();
}

class _AttachmentState extends State<_Attachment> {
  late final _bytes = widget.editor.store.images.read(widget.name);

  Widget _image(Uint8List data, {bool preview = false}) => Image.memory(
    data,
    cacheWidth: preview ? null : 240,
    fit: preview ? BoxFit.contain : BoxFit.cover,
    errorBuilder: (_, _, _) => const Center(child: Text('图片无法显示')),
  );

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: 112,
    child: Stack(
      fit: StackFit.expand,
      children: [
        FutureBuilder<Uint8List?>(
          future: _bytes,
          builder: (context, snapshot) {
            final bytes = snapshot.data;
            if (bytes == null) {
              return Center(
                child: Text(
                  snapshot.connectionState == ConnectionState.done
                      ? '图片已失效'
                      : '加载中',
                ),
              );
            }
            final editor = widget.editor;
            return InkWell(
              onTap: () => showDialog<void>(
                context: context,
                builder: (context) {
                  final settings = context.watch<SettingsStore>();
                  if (settings != editor.store.settings ||
                      editor.store.session != editor.owner) {
                    return const SizedBox.shrink();
                  }
                  return Dialog.fullscreen(
                    child: SafeArea(
                      child: Column(
                        children: [
                          const Align(
                            alignment: Alignment.topRight,
                            child: CloseButton(),
                          ),
                          Expanded(
                            child: InteractiveViewer(
                              child: _image(bytes, preview: true),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              child: _image(bytes),
            );
          },
        ),
        Positioned(
          right: 0,
          top: 0,
          child: IconButton.filledTonal(
            tooltip: '移除图片',
            onPressed: widget.remove,
            icon: const Icon(Icons.close_rounded),
          ),
        ),
      ],
    ),
  );
}
