import 'dart:io' as io;

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/iwara_api_client.dart';
import 'package:iwara_flow/core/storage/settings_store.dart';
import 'package:iwara_flow/data/services/auth_service.dart';
import 'package:iwara_flow/features/library/library_pages.dart';
import 'package:iwara_flow/features/shared/widgets/iwara_avatar.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_page_route.dart';
import 'package:provider/provider.dart';

/// 展示当前登录账号的资料编辑、官网头像同步与快捷操作面板。
Future<void> showAccountProfileSheet(
  BuildContext context, {
  void Function(String tagId)? onTagSelected,
}) {
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _AccountProfileSheet(onTagSelected: onTagSelected),
  );
}

class _AccountProfileSheet extends StatelessWidget {
  const _AccountProfileSheet({this.onTagSelected});

  final void Function(String tagId)? onTagSelected;

  Future<void> _openEditDialog(
    BuildContext context,
    AuthService auth,
  ) async {
    final result = await showDialog<({String name, String body})>(
      context: context,
      builder: (_) => _EditProfileDialog(
        initialName: auth.currentUser?.displayName ?? '',
        initialBody: auth.currentProfile?.body ?? '',
      ),
    );
    if (result == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    final ok = await auth.updateAccountProfile(
      name: result.name,
      body: result.body,
    );
    if (messenger.mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            ok ? '账号资料已同步更新' : (auth.lastError ?? '更新资料失败'),
          ),
        ),
      );
    }
  }

  Future<void> _openWebProfileSettings(
    BuildContext context,
    AuthService auth,
  ) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    navigator.pop();
    final updated = await navigator.push<bool>(
      SakuraPageRoute<bool>(builder: (_) => const WebProfileSettingsPage()),
    );
    if (updated == true && messenger.mounted) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(auth.lastError ?? '已同步最新头像与账号资料'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService?>();
    final user = auth?.currentUser;
    if (auth == null || user == null) {
      return const SizedBox.shrink();
    }
    final profile = auth.currentProfile;
    final theme = Theme.of(context);
    final busy = auth.isBusy || auth.isSyncingFollowing;
    final site = context.read<SettingsStore>().site;

    Future<void> perform(Future<String> Function() action) async {
      final messenger = ScaffoldMessenger.of(context);
      Navigator.of(context).pop();
      final msg = await action();
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(auth.lastError ?? msg)),
        );
      }
    }

    return SakuraGlassSurface(
      blur: 22,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const SakuraSheetHandle(),
              Row(
                children: <Widget>[
                  IwaraAvatar(
                    user: user,
                    radius: 28,
                    site: site,
                    borderColor: theme.colorScheme.primary.withValues(
                      alpha: 0.25,
                    ),
                    borderWidth: 1.5,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          user.displayName.isNotEmpty
                              ? user.displayName
                              : user.username,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        if (user.username.isNotEmpty)
                          Text(
                            '@${user.username}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        if (profile?.followingCount != null ||
                            profile?.followersCount != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              <String>[
                                if (profile?.followingCount != null)
                                  '${profile!.followingCount} 关注',
                                if (profile?.followersCount != null)
                                  '${profile!.followersCount} 粉丝',
                              ].join(' · '),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '编辑昵称与简介',
                    onPressed: busy ? null : () => _openEditDialog(context, auth),
                    icon: const Icon(Icons.edit_outlined),
                  ),
                ],
              ),
              if (profile != null && profile.body.trim().isNotEmpty) ...<Widget>[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    profile.body.trim(),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              Divider(
                height: 1,
                color: theme.colorScheme.outline.withValues(alpha: 0.35),
              ),
              ListTile(
                leading: const Icon(Icons.edit_note_rounded),
                title: const Text('编辑昵称与个人简介'),
                onTap: busy ? null : () => _openEditDialog(context, auth),
              ),
              ListTile(
                leading: const Icon(Icons.photo_camera_outlined),
                title: const Text('前往官网设置头像与用户名'),
                subtitle: const Text('保存返回后自动同步到侧边栏'),
                onTap: busy ? null : () => _openWebProfileSettings(context, auth),
              ),
              ListTile(
                leading: const Icon(Icons.person_outline_rounded),
                title: const Text('查看我的个人主页'),
                onTap: () {
                  final navigator = Navigator.of(context);
                  navigator.pop();
                  pushAuthorVideosPage(
                    navigator.context,
                    author: user,
                    site: site,
                    onTagSelected: onTagSelected,
                  );
                },
              ),
              ListTile(
                leading: const Icon(Icons.refresh_rounded),
                title: const Text('刷新账号资料'),
                onTap: busy
                    ? null
                    : () => perform(() async {
                        await auth.refreshProfile();
                        return '账号资料已刷新';
                      }),
              ),
              ListTile(
                leading: const Icon(Icons.sync_rounded),
                title: Text(auth.isSyncingFollowing ? '正在同步关注…' : '同步云端关注'),
                onTap: busy
                    ? null
                    : () => perform(() async {
                        await auth.syncCloudFollowing();
                        return auth.formatFollowingSyncSummary();
                      }),
              ),
              ListTile(
                leading: Icon(
                  Icons.logout_rounded,
                  color: theme.colorScheme.error,
                ),
                title: Text(
                  '退出登录',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                onTap: () => perform(() async {
                  await auth.logout();
                  return '已退出登录，本地片库已保留';
                }),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 交互式网页账号设置页：供用户上传/更换头像、背景或调整用户名，退出时自动同步最新资料。
class WebProfileSettingsPage extends StatefulWidget {
  const WebProfileSettingsPage({super.key});

  @override
  State<WebProfileSettingsPage> createState() => _WebProfileSettingsPageState();
}

class _WebProfileSettingsPageState extends State<WebProfileSettingsPage> {
  InAppWebViewController? _web;
  bool _syncing = false;
  late final SettingsStore _settings = context.read<SettingsStore>();
  late final String _targetUrl = '${_settings.site.baseUrl}/account';

  Future<void> _syncAndClose() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    final api = context.read<IwaraApiClient>();
    final auth = context.read<AuthService>();
    try {
      String? userAgent;
      final uaResult = await _web?.evaluateJavascript(
        source: 'navigator.userAgent',
      );
      if (uaResult is String && uaResult.trim().isNotEmpty) {
        userAgent = uaResult.trim();
      }
      final cookies = <String, io.Cookie>{};
      for (final origin in <String>{
        _settings.site.baseUrl,
        _settings.effectiveApiBaseUrl,
        IwaraConstants.imageBaseUrl,
        IwaraConstants.fileBaseUrl,
      }) {
        for (final cookie in await CookieManager.instance().getCookies(
          url: WebUri(origin),
        )) {
          final name = cookie.name.trim();
          if (name.isEmpty) continue;
          cookies[name] = io.Cookie(name, cookie.value?.toString() ?? '')
            ..path = '/'
            ..domain = cookie.domain
            ..httpOnly = cookie.isHttpOnly ?? false
            ..secure = cookie.isSecure ?? false;
        }
      }
      await api.saveExternalCookies(
        Uri.parse(_settings.site.baseUrl),
        cookies.values.toList(),
        userAgent: userAgent,
      );
      await auth.refreshProfile();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (_) {
      if (mounted) {
        setState(() => _syncing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('同步资料失败，请刷新后重试')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('账号设置与头像'),
        actions: <Widget>[
          IconButton(
            tooltip: '刷新网页',
            onPressed: () => _web?.reload(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: FilledButton(
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
              ),
              onPressed: _syncing ? null : _syncAndClose,
              child: Text(_syncing ? '同步中…' : '同步并返回'),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: InAppWebView(
          initialUrlRequest: URLRequest(url: WebUri(_targetUrl)),
          initialSettings: InAppWebViewSettings(
            javaScriptEnabled: true,
            domStorageEnabled: true,
          ),
          onWebViewCreated: (controller) => _web = controller,
        ),
      ),
    );
  }
}

class _EditProfileDialog extends StatefulWidget {
  const _EditProfileDialog({
    required this.initialName,
    required this.initialBody,
  });

  final String initialName;
  final String initialBody;

  @override
  State<_EditProfileDialog> createState() => _EditProfileDialogState();
}

class _EditProfileDialogState extends State<_EditProfileDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _bioCtrl;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.initialName);
    _bioCtrl = TextEditingController(text: widget.initialBody);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _bioCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('编辑资料'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: _nameCtrl,
              maxLength: 40,
              decoration: const InputDecoration(
                labelText: '昵称',
                hintText: '输入展示昵称',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _bioCtrl,
              minLines: 2,
              maxLines: 5,
              maxLength: 500,
              decoration: const InputDecoration(
                labelText: '个人简介',
                hintText: '介绍一下自己吧',
              ),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            name: _nameCtrl.text,
            body: _bioCtrl.text,
          )),
          child: const Text('保存并同步'),
        ),
      ],
    );
  }
}
