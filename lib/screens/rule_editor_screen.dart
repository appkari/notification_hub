import 'package:installed_apps/app_info.dart' show AppInfo;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart' show Provider;

import '../models/rule_model.dart' show Rule, RuleAction;
import '../providers/notification_provider.dart' show NotificationProvider;
import '../services/rule_draft.dart';
import '../services/rule_engine.dart' show StoredRule;
import '../theme/app_theme.dart';
import '../widgets/app_icon.dart' show AppIcon;
import 'app_management_screen.dart' show InstalledAppsLoader, loadInstalledApps;

/// A plain form to make or change a rule by hand. It needs no network and no
/// subscription. Pass [existing] to edit a rule; it keeps its id and place.
class RuleEditorScreen extends StatefulWidget {
  const RuleEditorScreen({
    super.key,
    this.existing,
    this.appsLoader = loadInstalledApps,
  });

  final StoredRule? existing;

  /// Replaceable so tests do not need the platform plugin.
  final InstalledAppsLoader appsLoader;

  @override
  State<RuleEditorScreen> createState() => _RuleEditorScreenState();
}

class _RuleEditorScreenState extends State<RuleEditorScreen> {
  late final RuleDraft _draft =
      widget.existing == null
          ? RuleDraft()
          : RuleDraft.fromRule(widget.existing!.rule);
  late final TextEditingController _name = TextEditingController(
    text: _draft.name,
  );
  late final TextEditingController _minutes = TextEditingController(
    text: _draft.snoozeMinutes?.toString() ?? '',
  );
  final _appText = TextEditingController();
  final _channelText = TextEditingController();
  final _anyText = TextEditingController();
  final _allText = TextEditingController();
  final _notText = TextEditingController();
  String? _error;
  bool _saving = false;
  bool _saved = false;
  late final String _initial = _snapshot();

  @override
  void initState() {
    super.initState();
    // Typed words that are not yet chips count as unsaved changes.
    for (final c in [_appText, _channelText, _anyText, _allText, _notText]) {
      c.addListener(() => setState(() {}));
    }
    _draft.snoozeMinutes ??= 30;
    if (_minutes.text.isEmpty) _minutes.text = '30';
    _initial;
  }

  @override
  void dispose() {
    for (final c in [
      _name,
      _minutes,
      _appText,
      _channelText,
      _anyText,
      _allText,
      _notText,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Moves text typed but not yet added into the lists.
  void _commitPending() {
    List<String> merged(TextEditingController c, List<String> list) {
      final next = [...list];
      for (final t in splitTerms(c.text)) {
        if (!next.contains(t)) next.add(t);
      }
      c.clear();
      return next;
    }

    _draft.appNames = merged(_appText, _draft.appNames);
    _draft.channels = merged(_channelText, _draft.channels);
    _draft.anyWords = merged(_anyText, _draft.anyWords);
    _draft.allWords = merged(_allText, _draft.allWords);
    _draft.notWords = merged(_notText, _draft.notWords);
  }

  String _snapshot() {
    final d = _draft;
    return '${d.toRule().toJson()}|${d.useWindow}|${d.fromHour}|${d.toHour}';
  }

  bool get _dirty =>
      !_saved &&
      (_snapshot() != _initial ||
          [
            _appText,
            _channelText,
            _anyText,
            _allText,
            _notText,
          ].any((c) => c.text.trim().isNotEmpty));

  Future<void> _confirmDiscard() async {
    final navigator = Navigator.of(context);
    final discard = await showDialog<bool>(
      context: context,
      builder:
          (context) => AlertDialog(
            title: const Text('Discard changes?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Keep editing'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Discard'),
              ),
            ],
          ),
    );
    if (discard == true) navigator.pop();
  }

  void _syncFields() {
    _draft.name = _name.text;
    _draft.snoozeMinutes = int.tryParse(_minutes.text.trim());
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _commitPending();
      _syncFields();
    });
    final rule = _draft.build();
    if (rule == null) {
      setState(() => _error = _draft.validate());
      return;
    }
    final provider = Provider.of<NotificationProvider>(context, listen: false);
    final navigator = Navigator.of(context);
    setState(() {
      _saving = true;
      _error = null;
    });
    final existing = widget.existing;
    try {
      final ok =
          existing == null
              ? await provider.addRule(rule)
              : await provider.updateRule(existing.id, rule);
      if (ok) {
        _saved = true;
        navigator.pop();
        return;
      }
      if (!mounted) return;
      setState(
        () =>
            _error =
                existing == null
                    ? 'Rule limit reached. Delete a rule first.'
                    : 'This rule no longer exists.',
      );
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save. Try again.');
    } finally {
      if (mounted && !_saved) setState(() => _saving = false);
    }
  }

  Future<void> _pickApps() async {
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder:
          (context) => _AppPickerSheet(
            loader: widget.appsLoader,
            selected: _draft.appNames,
          ),
    );
    if (picked == null || !mounted) return;
    setState(() => _draft.appNames = picked);
  }

  Widget _section(String title) => Padding(
    padding: const EdgeInsets.only(top: AppSpace.l, bottom: AppSpace.s),
    child: Text(title, style: Theme.of(context).textTheme.titleSmall),
  );

  @override
  Widget build(BuildContext context) {
    _syncFields();
    final theme = Theme.of(context);
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _confirmDiscard();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.existing == null ? 'New rule' : 'Edit rule'),
        ),
        body: ListView(
          padding: const EdgeInsets.all(AppSpace.m),
          children: [
            TextField(
              controller: _name,
              maxLength: RuleDraft.maxNameLength,
              textInputAction: TextInputAction.next,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            _section('Action'),
            Wrap(
              spacing: AppSpace.s,
              children: [
                for (final (action, label) in const [
                  (RuleAction.ignore, 'Hide'),
                  (RuleAction.snooze, 'Snooze'),
                  (RuleAction.important, 'Important'),
                ])
                  ChoiceChip(
                    label: Text(label),
                    selected: _draft.action == action,
                    onSelected: (_) => setState(() => _draft.action = action),
                  ),
              ],
            ),
            if (_draft.action == RuleAction.ignore) ...[
              const SizedBox(height: AppSpace.s),
              Text(
                'Hidden notifications are not saved here. They stay in the '
                'notification shade and are listed in the blocked log for 7 days.',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (_draft.action == RuleAction.snooze) ...[
              const SizedBox(height: AppSpace.s),
              TextField(
                controller: _minutes,
                keyboardType: TextInputType.number,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  labelText: 'Snooze minutes',
                  helperText: '1 to ${Rule.maxSnoozeMinutes}',
                ),
              ),
            ],
            _section('When a notification matches'),
            Text(
              'All the conditions you fill in must match. Leave the others '
              'empty.',
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: AppSpace.s),
            _ChipField(
              label: 'Apps',
              hint: 'App name, then comma',
              controller: _appText,
              values: _draft.appNames,
              onChanged: (v) => setState(() => _draft.appNames = v),
              trailing: IconButton(
                tooltip: 'Pick installed apps',
                icon: const Icon(Icons.apps),
                onPressed: _pickApps,
              ),
            ),
            if (_draft.packages.isNotEmpty)
              _ChipField(
                label: 'Package names',
                hint: '',
                controller: null,
                values: _draft.packages,
                onChanged: (v) => setState(() => _draft.packages = v),
              ),
            _ChipField(
              label: 'Channels',
              hint: 'Channel name, then comma',
              controller: _channelText,
              values: _draft.channels,
              onChanged: (v) => setState(() => _draft.channels = v),
            ),
            _ChipField(
              label: 'Any of these words',
              hint: 'Word, then comma',
              controller: _anyText,
              values: _draft.anyWords,
              onChanged: (v) => setState(() => _draft.anyWords = v),
            ),
            _ChipField(
              label: 'All of these words',
              hint: 'Word, then comma',
              controller: _allText,
              values: _draft.allWords,
              onChanged: (v) => setState(() => _draft.allWords = v),
            ),
            _ChipField(
              label: 'None of these words',
              hint: 'Word, then comma',
              controller: _notText,
              values: _draft.notWords,
              onChanged: (v) => setState(() => _draft.notWords = v),
            ),
            _section('Time window'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Only during certain hours'),
              subtitle: const Text(
                'Every day, by the phone clock. If From is later than Until the '
                'window runs past midnight, for example 22:00 to 07:00.',
              ),
              value: _draft.useWindow,
              onChanged: (v) => setState(() => _draft.useWindow = v),
            ),
            if (_draft.useWindow)
              Row(
                children: [
                  Expanded(
                    child: _HourField(
                      label: 'From',
                      value: _draft.fromHour,
                      onChanged: (h) => setState(() => _draft.fromHour = h),
                    ),
                  ),
                  const SizedBox(width: AppSpace.m),
                  Expanded(
                    child: _HourField(
                      label: 'Until',
                      value: _draft.toHour,
                      onChanged: (h) => setState(() => _draft.toHour = h),
                    ),
                  ),
                ],
              ),
            _section('Summary'),
            if (_draft.action == RuleAction.snooze)
              Text(
                'Changing or deleting a snooze rule does not release '
                'notifications that are already snoozed.',
                style: theme.textTheme.bodySmall,
              ),
            Text(_draft.preview, key: const Key('rule-preview')),
            if (_error != null) ...[
              const SizedBox(height: AppSpace.m),
              Text(
                _error!,
                key: const Key('rule-error'),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: AppSpace.l),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: const Text('Save rule'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A text box that turns comma separated entries into removable chips.
class _ChipField extends StatelessWidget {
  const _ChipField({
    required this.label,
    required this.hint,
    required this.controller,
    required this.values,
    required this.onChanged,
    this.trailing,
  });

  final String label;
  final String hint;

  /// Null makes the field read only: chips can be removed, nothing is typed.
  final TextEditingController? controller;
  final List<String> values;
  final ValueChanged<List<String>> onChanged;
  final Widget? trailing;

  void _commit() {
    final c = controller;
    if (c == null) return;
    final next = [...values];
    for (final t in splitTerms(c.text)) {
      if (!next.contains(t)) next.add(t);
    }
    c.clear();
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.s),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (controller != null)
            TextField(
              controller: controller,
              textInputAction: TextInputAction.done,
              onChanged: (t) {
                if (t.contains(',')) _commit();
              },
              onSubmitted: (_) => _commit(),
              decoration: InputDecoration(
                labelText: label,
                hintText: hint,
                suffixIcon: trailing,
              ),
            )
          else
            Text(label, style: Theme.of(context).textTheme.labelMedium),
          if (values.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.xs),
              child: Wrap(
                spacing: AppSpace.s,
                children: [
                  for (final v in values)
                    InputChip(
                      label: Text(v),
                      onDeleted:
                          () => onChanged([
                            for (final x in values)
                              if (x != v) x,
                          ]),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _HourField extends StatelessWidget {
  const _HourField({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return DropdownButtonFormField<int>(
      key: Key('hour-$label'),
      initialValue: value,
      decoration: InputDecoration(labelText: label),
      items: [
        for (var h = 0; h < 24; h++)
          DropdownMenuItem(
            value: h,
            child: Text('${h.toString().padLeft(2, '0')}:00'),
          ),
      ],
      onChanged: (h) {
        if (h != null) onChanged(h);
      },
    );
  }
}

/// Multi-select list of installed apps. Pops with the chosen app names.
class _AppPickerSheet extends StatefulWidget {
  const _AppPickerSheet({required this.loader, required this.selected});

  final InstalledAppsLoader loader;
  final List<String> selected;

  @override
  State<_AppPickerSheet> createState() => _AppPickerSheetState();
}

class _AppPickerSheetState extends State<_AppPickerSheet> {
  late final Set<String> _chosen = {...widget.selected};
  List<AppInfo> _apps = [];
  bool _loading = true;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final apps = await widget.loader(excludeNonLaunchableApps: true);
      apps.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
      if (!mounted) return;
      setState(() {
        _apps = apps;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.toLowerCase();
    final shown = [
      for (final a in _apps)
        if (q.isEmpty ||
            a.name.toLowerCase().contains(q) ||
            a.packageName.toLowerCase().contains(q))
          a,
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpace.m),
          child: TextField(
            onChanged: (v) => setState(() => _query = v),
            decoration: const InputDecoration(
              hintText: 'Search apps...',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        Expanded(
          child:
              _loading
                  ? const Center(child: CircularProgressIndicator())
                  : shown.isEmpty
                  ? Center(
                    child: Text(
                      'No apps found. You can type an app name instead.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  )
                  : ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final app = shown[i];
                      final key = app.name.trim().toLowerCase();
                      return CheckboxListTile(
                        key: ValueKey(app.packageName),
                        secondary: AppIcon(
                          packageName: app.packageName,
                          label: app.name,
                        ),
                        title: Text(app.name),
                        subtitle: Text(app.packageName),
                        value: _chosen.contains(key),
                        onChanged:
                            (on) => setState(() {
                              if (on == true) {
                                _chosen.add(key);
                              } else {
                                _chosen.remove(key);
                              }
                            }),
                      );
                    },
                  ),
        ),
        Padding(
          padding: const EdgeInsets.all(AppSpace.m),
          child: SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.pop(context, _chosen.toList()),
              child: Text('Done (${_chosen.length})'),
            ),
          ),
        ),
      ],
    );
  }
}
