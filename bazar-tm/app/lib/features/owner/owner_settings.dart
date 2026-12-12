import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../app_scope.dart';
import '../../core/format/money.dart';
import '../../core/theme/tokens.dart';
import '../../data/owner_remote.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/api_errors.dart';
import '../../ui/common.dart';
import 'owner_common.dart';

double? _parseMoney(String text) {
  final v = double.tryParse(text.trim().replaceAll(' ', '').replaceAll(',', '.'));
  if (v == null || v < 0 || (v * 100 - (v * 100).round()).abs() > 1e-6) return null;
  return v;
}

String _money(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

/// Tariffs (spec, section 9): prices, product limits, catalog priority. Kept on the server.
class OwnerPlansScreen extends StatelessWidget {
  const OwnerPlansScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return PageScaffold(
      title: l.ownerPlans,
      body: OwnerLoader<List<PlanInfo>>(
        load: () => context.ownerApi.plans(),
        builder: (context, plans, reload) => ListView(
          padding: ownerListPadding(context),
          children: [
            for (final plan in plans) ...[
              Pressable(
                semanticLabel: plan.name(context.locale),
                onTap: () async {
                  final saved = await showModalBottomSheet<bool>(
                    context: context,
                    isScrollControlled: true,
                    useSafeArea: true,
                    builder: (_) => _PlanSheet(plan: plan),
                  );
                  if (saved == true) await reload();
                },
                child: Opacity(
                  opacity: plan.isActive ? 1 : 0.55,
                  child: SurfaceCard(
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(plan.name(context.locale), style: context.text.titleMedium),
                              const SizedBox(height: 2),
                              Text(l.perMonth(formatTmt(plan.price)), style: context.text.titleLarge),
                              const SizedBox(height: 2),
                              Text(
                                [
                                  plan.productLimit == null ? l.planUnlimited : l.productsCount(plan.productLimit!),
                                  if (plan.priority) l.planPriority,
                                  if (!plan.isActive) l.bannerOff,
                                ].join(' · '),
                                style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.edit_outlined, color: p.textTertiary),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
            ],
            const SizedBox(height: AppSpace.sm),
            InfoNote(l.settingsHint),
          ],
        ),
      ),
    );
  }
}

class _PlanSheet extends StatefulWidget {
  const _PlanSheet({required this.plan});

  final PlanInfo plan;

  @override
  State<_PlanSheet> createState() => _PlanSheetState();
}

class _PlanSheetState extends State<_PlanSheet> {
  late final _ru = TextEditingController(text: widget.plan.nameRu);
  late final _tk = TextEditingController(text: widget.plan.nameTk);
  late final _price = TextEditingController(text: _money(widget.plan.price));
  late final _limit = TextEditingController(text: widget.plan.productLimit?.toString() ?? '');
  late bool _unlimited = widget.plan.productLimit == null;
  late bool _priority = widget.plan.priority;
  late bool _active = widget.plan.isActive;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [_ru, _tk, _price, _limit]) {
      c.dispose();
    }
    super.dispose();
  }

  int? get _limitValue => int.tryParse(_limit.text.trim());

  bool get _valid =>
      _ru.text.trim().isNotEmpty &&
      _tk.text.trim().isNotEmpty &&
      _parseMoney(_price.text) != null &&
      (_unlimited || ((_limitValue ?? 0) >= 1 && _limitValue! <= 100000));

  Future<void> _save() async {
    setState(() => _busy = true);
    final owner = context.ownerApi;
    final ok = await ownerAct(
      context,
      () => owner.updatePlan(widget.plan.id, {
        'nameRu': _ru.text.trim(),
        'nameTk': _tk.text.trim(),
        'price': _parseMoney(_price.text),
        'productLimit': _unlimited ? null : _limitValue,
        'priority': _priority,
        if (widget.plan.id != 'trial') 'isActive': _active,
      }),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.lg, AppSpace.lg, AppSpace.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.plan.name(context.locale), style: context.text.titleLarge),
            const SizedBox(height: AppSpace.lg),
            TextField(
              controller: _ru,
              maxLength: 40,
              decoration: InputDecoration(labelText: l.nameRu),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _tk,
              maxLength: 40,
              decoration: InputDecoration(labelText: l.nameTk),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: InputDecoration(labelText: l.planPrice),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpace.sm),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l.planUnlimited),
              value: _unlimited,
              onChanged: (v) => setState(() => _unlimited = v),
            ),
            if (!_unlimited)
              TextField(
                controller: _limit,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(labelText: l.planLimit),
                onChanged: (_) => setState(() {}),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(l.planPriority),
              value: _priority,
              onChanged: (v) => setState(() => _priority = v),
            ),
            if (widget.plan.id != 'trial')
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l.planActive),
                value: _active,
                onChanged: (v) => setState(() => _active = v),
              ),
            const SizedBox(height: AppSpace.lg),
            FilledButton(onPressed: _busy || !_valid ? null : _save, child: Text(l.save)),
          ],
        ),
      ),
    );
  }
}

/// The platform's numbers: grace and reminder days, the free trial, the founder price.
class OwnerSettingsScreen extends StatelessWidget {
  const OwnerSettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PageScaffold(
      title: l.ownerSettings,
      body: OwnerLoader<PlatformSettings>(
        load: () => context.ownerApi.settings(),
        builder: (context, s, _) => _SettingsForm(settings: s),
      ),
    );
  }
}

class _SettingsForm extends StatefulWidget {
  const _SettingsForm({required this.settings});

  final PlatformSettings settings;

  @override
  State<_SettingsForm> createState() => _SettingsFormState();
}

class _SettingsFormState extends State<_SettingsForm> {
  late final _fields = <String, TextEditingController>{
    'graceDays': TextEditingController(text: '${widget.settings.graceDays}'),
    'reminderDays': TextEditingController(text: '${widget.settings.reminderDays}'),
    'trialDays': TextEditingController(text: '${widget.settings.trialDays}'),
    'founderPrice': TextEditingController(text: _money(widget.settings.founderPrice)),
    'founderMonths': TextEditingController(text: '${widget.settings.founderMonths}'),
    'founderSlots': TextEditingController(text: '${widget.settings.founderSlots}'),
  };
  bool _busy = false;

  /// The limits the server accepts.
  static const _ranges = {
    'graceDays': (0, 30),
    'reminderDays': (1, 30),
    'trialDays': (0, 365),
    'founderMonths': (0, 24),
    'founderSlots': (0, 1000),
  };

  @override
  void dispose() {
    for (final c in _fields.values) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, Object>? get _values {
    final out = <String, Object>{};
    for (final e in _ranges.entries) {
      final v = int.tryParse(_fields[e.key]!.text.trim());
      if (v == null || v < e.value.$1 || v > e.value.$2) return null;
      out[e.key] = v;
    }
    final price = _parseMoney(_fields['founderPrice']!.text);
    if (price == null) return null;
    out['founderPrice'] = price;
    return out;
  }

  Future<void> _save() async {
    final values = _values;
    if (values == null) return;
    setState(() => _busy = true);
    await ownerAct(context, () => context.ownerApi.updateSettings(values), done: context.l10n.saved);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final labels = {
      'graceDays': l.settingGraceDays,
      'reminderDays': l.settingReminderDays,
      'trialDays': l.settingTrialDays,
      'founderPrice': l.settingFounderPrice,
      'founderMonths': l.settingFounderMonths,
      'founderSlots': l.settingFounderSlots,
    };
    return ListView(
      padding: ownerListPadding(context),
      children: [
        for (final e in labels.entries) ...[
          TextField(
            controller: _fields[e.key],
            keyboardType: TextInputType.numberWithOptions(decimal: e.key == 'founderPrice'),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(e.key == 'founderPrice' ? r'[0-9.,]' : r'[0-9]'))],
            decoration: InputDecoration(labelText: e.value),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: AppSpace.md),
        ],
        InfoNote(l.settingsHint),
        const SizedBox(height: AppSpace.lg),
        FilledButton(onPressed: _busy || _values == null ? null : _save, child: Text(l.save)),
      ],
    );
  }
}

/// Everyone who signed up: find by name or phone, block or unblock, give a temporary password.
class OwnerUsersScreen extends StatefulWidget {
  const OwnerUsersScreen({super.key});

  @override
  State<OwnerUsersScreen> createState() => _OwnerUsersScreenState();
}

class _OwnerUsersScreenState extends State<OwnerUsersScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  String? _role;
  List<AdminUser> _items = const [];
  int _total = 0;
  Object? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool more = false}) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await context.ownerApi.users(search: _search.text, role: _role, offset: more ? _items.length : 0);
      if (mounted) {
        setState(() {
          _items = more ? [..._items, ...page.items] : page.items;
          _total = page.total;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _block(AdminUser u) async {
    final l = context.l10n;
    final sure =
        u.isBlocked || await ownerConfirm(context, title: l.blockUserQuestion(u.name), text: l.blockUserText, action: l.blockAction);
    if (!sure) return;
    if (mounted && await ownerAct(context, () => context.ownerApi.blockUser(u.id, !u.isBlocked))) await _load();
  }

  void _ips(AdminUser u) {
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => OwnerUserIpsScreen(user: u)));
  }

  Future<void> _reset(AdminUser u) async {
    final l = context.l10n;
    String? password;
    final ok = await ownerAct(context, () async => password = await context.ownerApi.resetPassword(u.id));
    if (!ok || !mounted || password == null) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(l.tempPasswordTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SelectableText(password!, style: context.text.headlineSmall?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
            const SizedBox(height: AppSpace.md),
            Text(l.tempPasswordText),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: password!));
              if (dialog.mounted) Navigator.pop(dialog);
            },
            child: Text(l.copy),
          ),
          FilledButton(onPressed: () => Navigator.pop(dialog), child: Text(l.done)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    final roles = {null: l.filterAll, 'buyer': l.roleBuyer, 'seller': l.roleSeller, 'owner': l.roleOwner};
    return PageScaffold(
      title: l.statUsers,
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.xs, AppSpace.lg, AppSpace.sm),
            child: TextField(
              controller: _search,
              decoration: InputDecoration(prefixIcon: const Icon(Icons.search_rounded), hintText: l.searchUsers, isDense: true),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 400), _load);
              },
            ),
          ),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg),
              children: [
                for (final e in roles.entries) ...[
                  ChoiceChip(
                    label: Text(e.value),
                    selected: _role == e.key,
                    onSelected: (_) {
                      setState(() => _role = e.key);
                      _load();
                    },
                  ),
                  const SizedBox(width: 6),
                ],
              ],
            ),
          ),
          Expanded(
            child: _error != null && _items.isEmpty
                ? EmptyState(
                    icon: Icons.cloud_off_rounded,
                    title: l.loadFailed,
                    hint: errorText(l, _error!),
                    actionLabel: l.retry,
                    onAction: _load,
                  )
                : ListView(
                    padding: ownerListPadding(context),
                    children: [
                      if (!_loading && _items.isEmpty) EmptyState(icon: Icons.person_search_outlined, title: l.usersEmpty),
                      for (final u in _items)
                        Padding(
                          padding: const EdgeInsets.only(bottom: AppSpace.sm),
                          child: SurfaceCard(
                            padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, 0, AppSpace.sm),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(u.name, style: context.text.titleSmall),
                                      Text(
                                        [
                                          roles[u.role] ?? u.role,
                                          if (u.phone != null) formatPhone(u.phone!),
                                          formatDate(u.createdAt),
                                        ].join(' · '),
                                        style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                                      ),
                                      if (u.isBlocked) Text(l.subStateBlocked, style: context.text.labelSmall?.copyWith(color: p.danger)),
                                    ],
                                  ),
                                ),
                                if (u.role != 'owner')
                                  PopupMenuButton<int>(
                                    onSelected: (v) => v == 0
                                        ? _block(u)
                                        : v == 1
                                        ? _reset(u)
                                        : _ips(u),
                                    itemBuilder: (_) => [
                                      PopupMenuItem(value: 0, child: Text(u.isBlocked ? l.unblockAction : l.blockAction)),
                                      if (u.phone != null) PopupMenuItem(value: 1, child: Text(l.resetPassword)),
                                      PopupMenuItem(value: 2, child: Text(l.ipLogTitle)),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ),
                      if (_items.length < _total)
                        Center(
                          child: TextButton(onPressed: _loading ? null : () => _load(more: true), child: Text(l.showMore)),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

/// The addresses a person used (day 10): for a police request about fraud. Opened from the users list.
/// Every opening is written to the server's audit log — this is not a casual peek.
class OwnerUserIpsScreen extends StatelessWidget {
  const OwnerUserIpsScreen({super.key, required this.user});

  final AdminUser user;

  String _kind(AppLocalizations l, String kind) => switch (kind) {
    'register' => l.ipKindRegister,
    'login' => l.ipKindLogin,
    'google' => l.ipKindGoogle,
    'refresh' => l.ipKindRefresh,
    'order' => l.ipKindOrder,
    _ => kind,
  };

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final p = context.palette;
    return PageScaffold(
      title: l.ipLogTitle,
      body: OwnerLoader<List<IpEvent>>(
        load: () => context.ownerApi.userIps(user.id),
        builder: (context, events, reload) {
          if (events.isEmpty) return EmptyState(icon: Icons.location_searching_rounded, title: l.ipLogEmpty);
          String all() => [
            '${user.name}${user.phone == null ? '' : ' · ${formatPhone(user.phone!)}'}',
            for (final e in events)
              '${formatDate(e.at)} ${formatTime(e.at)}  ${_kind(l, e.kind)}  ${e.address}${e.note.isEmpty ? '' : '  ${e.note}'}',
          ].join('\n');
          return RefreshIndicator(
            onRefresh: reload,
            child: ListView(
              padding: ownerListPadding(context),
              children: [
                InfoNote(l.ipLogHint),
                const SizedBox(height: AppSpace.sm),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: all()));
                    if (context.mounted) context.showMessage(l.copied);
                  },
                  icon: const Icon(Icons.copy_all_rounded),
                  label: Text(l.ipLogCopyAll),
                ),
                const SizedBox(height: AppSpace.md),
                for (final e in events)
                  SurfaceCard(
                    padding: const EdgeInsets.all(AppSpace.md),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(child: Text(_kind(l, e.kind), style: context.text.titleSmall)),
                            Text(
                              '${formatDate(e.at)} ${formatTime(e.at)}',
                              style: context.text.bodySmall?.copyWith(color: p.textSecondary),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        SelectableText(
                          e.address,
                          style: context.text.bodyMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                        ),
                        if (e.device.isNotEmpty) Text(e.device, style: context.text.bodySmall?.copyWith(color: p.textTertiary)),
                        if (e.note.isNotEmpty) Text(e.note, style: context.text.bodySmall?.copyWith(color: p.textSecondary)),
                      ],
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
