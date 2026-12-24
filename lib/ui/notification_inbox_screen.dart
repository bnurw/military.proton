/// Notification inbox (Nur): notifications the blocker kept
/// silent are stored encrypted on this phone, grouped by app,
/// so free time can review them. Unstarred entries clear
/// after a day so the inbox never grows into a cache; starred
/// entries stay.
///
/// Security: whitelisted bank/OTP/alarm/emergency notifications
/// are never blocked and never stored, so they never appear
/// here. Nothing leaves the phone.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/contract_store.dart';
import '../domain/contract.dart';
import '../foundation/custom_icons.dart';
import '../foundation/tokens.dart';
import '../foundation/widgets.dart';

/// Inbox list page: one row per app with its kept-silent count.
class NotificationInboxScreen extends StatefulWidget {
  /// Creates the inbox page.
  const NotificationInboxScreen({required this.platform, super.key});

  /// Native bridge for inbox entries and app names/icons.
  final BlockerPlatform platform;

  @override
  State<NotificationInboxScreen> createState() =>
      _NotificationInboxScreenState();
}

class _NotificationInboxScreenState extends State<NotificationInboxScreen> {
  List<NotificationInboxEntry> _entries = const <NotificationInboxEntry>[];
  Map<String, InstalledApp> _installed = const <String, InstalledApp>{};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final List<NotificationInboxEntry> entries = await widget.platform
        .getNotificationInbox();
    final List<InstalledApp> apps = await widget.platform.getInstalledApps();
    if (!mounted) return;
    setState(() {
      _entries = entries;
      _installed = <String, InstalledApp>{
        for (final InstalledApp app in apps) app.packageName: app,
      };
      _loading = false;
    });
  }

  String _appName(String packageName) {
    final String? label = _installed[packageName]?.label;
    if (label != null && label.isNotEmpty) return label;
    final String last = packageName.split('.').last;
    if (last.isEmpty) return packageName;
    return '${last[0].toUpperCase()}${last.substring(1)}';
  }

  Widget _appIcon(String packageName, double size) {
    final String? base64 = _installed[packageName]?.iconBase64;
    if (base64 != null && base64.isNotEmpty) {
      try {
        final Uint8List decoded = base64Decode(base64);
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(
            decoded,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _letterIcon(packageName, size),
          ),
        );
      } on FormatException {
        return _letterIcon(packageName, size);
      }
    }
    return _letterIcon(packageName, size);
  }

  Widget _letterIcon(String packageName, double size) {
    final String name = _appName(packageName);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.surfaceRaised,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.border),
      ),
      child: Text(
        name.isEmpty ? '?' : name[0].toUpperCase(),
        style: AppType.body.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }

  Future<void> _clearUnkept() async {
    await widget.platform.clearNotificationInbox();
    if (!mounted) return;
    setState(() {
      _entries = _entries.where((e) => e.kept).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, List<NotificationInboxEntry>> byApp =
        <String, List<NotificationInboxEntry>>{};
    for (final NotificationInboxEntry entry in _entries) {
      byApp.putIfAbsent(entry.packageName, () => []).add(entry);
    }
    final List<String> packages = byApp.keys.toList()
      ..sort(
        (a, b) =>
            byApp[b]!.first.postTimeMs.compareTo(byApp[a]!.first.postTimeMs),
      );
    final int keptCount = _entries.where((e) => e.kept).length;
    return DetailPage(
      icon: CustomIconName.bell,
      title: 'Notification inbox',
      subtitle:
          'Kept silent by your contract. Check them in free time. '
          'Bank codes, alarms and emergency notifications are '
          'never blocked and never stored here.',
      children: <Widget>[
        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.xl),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_entries.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Text(
              'Nothing kept silent yet. When the contract silences '
              'a notification, it waits here for your free time.',
              style: AppType.bodySecondary,
            ),
          )
        else ...<Widget>[
          Text(
            '${_entries.length} kept silent'
            '${keptCount > 0 ? ', $keptCount starred' : ''}. '
            'Unstarred clear after a day. Starred stay.',
            style: AppType.bodySecondary,
          ),
          const SizedBox(height: AppSpacing.md),
          for (final String packageName in packages)
            _AppGroupRow(
              icon: _appIcon(packageName, 40),
              name: _appName(packageName),
              count: byApp[packageName]!.length,
              keptCount: byApp[packageName]!.where((e) => e.kept).length,
              latest: byApp[packageName]!.first,
              onTap: () async {
                await Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) => _AppInboxPage(
                      platform: widget.platform,
                      appName: _appName(packageName),
                      icon: _appIcon(packageName, 40),
                      entries: byApp[packageName]!,
                    ),
                  ),
                );
                await _load();
              },
            ),
          const SizedBox(height: AppSpacing.lg),
          OutlinedButton(
            onPressed: _clearUnkept,
            child: const Text('Clear all except starred'),
          ),
        ],
      ],
    );
  }
}

class _AppGroupRow extends StatelessWidget {
  const _AppGroupRow({
    required this.icon,
    required this.name,
    required this.count,
    required this.keptCount,
    required this.latest,
    required this.onTap,
  });

  final Widget icon;
  final String name;
  final int count;
  final int keptCount;
  final NotificationInboxEntry latest;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final String preview = latest.title.isNotEmpty ? latest.title : latest.text;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: AppColors.border, width: 0.7),
            ),
          ),
          child: Row(
            children: <Widget>[
              icon,
              const SizedBox(width: AppSpacing.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      name,
                      style: AppType.body.copyWith(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$count kept silent'
                      '${keptCount > 0 ? ', $keptCount starred' : ''}'
                      '${preview.isNotEmpty ? ' — $preview' : ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.bodySecondary.copyWith(fontSize: 13),
                    ),
                  ],
                ),
              ),
              const Text(
                'Open',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 2),
              const CustomIcon(
                CustomIconName.chevronRight,
                size: 18,
                color: AppColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One app's kept-silent notifications: star to keep, delete
/// the rest.
class _AppInboxPage extends StatefulWidget {
  const _AppInboxPage({
    required this.platform,
    required this.appName,
    required this.icon,
    required this.entries,
  });

  final BlockerPlatform platform;
  final String appName;
  final Widget icon;
  final List<NotificationInboxEntry> entries;

  @override
  State<_AppInboxPage> createState() => _AppInboxPageState();
}

class _AppInboxPageState extends State<_AppInboxPage> {
  late List<NotificationInboxEntry> _entries;

  @override
  void initState() {
    super.initState();
    _entries = List<NotificationInboxEntry>.of(widget.entries);
  }

  String _timeLabel(int postTimeMs) {
    if (postTimeMs <= 0) return '';
    final DateTime time = DateTime.fromMillisecondsSinceEpoch(postTimeMs);
    final DateTime now = DateTime.now();
    final String clock = formatMinute12(time.hour * 60 + time.minute);
    final bool sameDay =
        time.year == now.year && time.month == now.month && time.day == now.day;
    if (sameDay) return 'Today $clock';
    return '${time.day}/${time.month} $clock';
  }

  Future<void> _toggleKept(NotificationInboxEntry entry) async {
    final bool kept = !entry.kept;
    await widget.platform.setNotificationKept(entry.id, kept: kept);
    if (!mounted) return;
    setState(() {
      _entries = <NotificationInboxEntry>[
        for (final NotificationInboxEntry e in _entries)
          if (e.id == entry.id) e.copyWith(kept: kept) else e,
      ];
    });
  }

  Future<void> _delete(NotificationInboxEntry entry) async {
    await widget.platform.deleteNotificationInboxEntry(entry.id);
    if (!mounted) return;
    setState(() {
      _entries.removeWhere((e) => e.id == entry.id);
    });
  }

  @override
  Widget build(BuildContext context) {
    return DetailPage(
      icon: CustomIconName.bell,
      title: widget.appName,
      subtitle:
          '${_entries.length} kept silent. Star the ones you '
          'want to keep. Unstarred clear after a day. '
          'Starred stay.',
      children: <Widget>[
        if (_entries.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacing.lg),
            child: Text('Nothing left here.', style: AppType.bodySecondary),
          ),
        for (final NotificationInboxEntry entry in _entries)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 14),
            decoration: const BoxDecoration(
              border: Border(
                bottom: BorderSide(color: AppColors.border, width: 0.7),
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if (entry.title.isNotEmpty)
                        Text(
                          entry.title,
                          style: AppType.body.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      if (entry.text.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(entry.text, style: AppType.bodySecondary),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        _timeLabel(entry.postTimeMs),
                        style: AppType.caption,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: entry.kept ? 'Starred, kept' : 'Star to keep',
                  onPressed: () => _toggleKept(entry),
                  icon: CustomIcon(
                    CustomIconName.star,
                    size: 22,
                    color: entry.kept
                        ? AppColors.acceptedBlue
                        : AppColors.textMuted,
                  ),
                ),
                IconButton(
                  tooltip: 'Delete',
                  onPressed: () => _delete(entry),
                  icon: const CustomIcon(
                    CustomIconName.trash,
                    size: 22,
                    color: AppColors.danger,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
