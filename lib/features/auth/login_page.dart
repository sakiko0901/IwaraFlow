import 'package:flutter/material.dart';
import 'package:iwara_flow/core/storage/settings_store.dart';
import 'package:iwara_flow/data/services/auth_service.dart';
import 'package:iwara_flow/features/auth/account_profile_sheet.dart';
import 'package:iwara_flow/features/auth/web_login_sync_page.dart';
import 'package:iwara_flow/features/shared/widgets/iwara_avatar.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_page_route.dart';
import 'package:provider/provider.dart';

Future<bool?> openLogin(BuildContext context) => Navigator.of(
  context,
).push(SakuraPageRoute<bool>(builder: (_) => const LoginPage()));

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _email = TextEditingController(), _password = TextEditingController();
  bool _obscure = true;
  String? _error;
  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final auth = context.read<AuthService>();
    if (auth.isBusy) return;
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = '请输入邮箱或用户名和密码');
      return;
    }
    setState(() => _error = null);
    final ok = await auth.loginWithPassword(
      email: _email.text,
      password: _password.text,
    );
    if (!mounted) return;
    if (ok) {
      Navigator.pop(context, true);
    } else {
      setState(() => _error = auth.lastError ?? '请重新登录');
    }
  }

  Future<void> _web() async {
    final ok = await Navigator.of(
      context,
    ).push(SakuraPageRoute<bool>(builder: (_) => const WebLoginSyncPage()));
    if (ok == true && mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final busy = context.watch<AuthService>().isBusy;
    final highlight =
        _error?.contains('Cloudflare') == true ||
        _error?.contains('人机验证') == true;
    final settings = context.read<SettingsStore>();
    final theme = Theme.of(context);
    return Scaffold(
      body: SakuraPage(
        header: [
          (
            height: kToolbarHeight,
            child: AppBar(
              primary: false,
              backgroundColor: Colors.transparent,
              title: const Text('登录 Iwara'),
            ),
          ),
        ],
        body: (insets) => ListView(
          padding: insets + const EdgeInsets.all(20),
          children: [
            SakuraGlassCard(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: _email,
                      autocorrect: false,
                      textInputAction: TextInputAction.next,
                      decoration: const InputDecoration(
                        labelText: '邮箱或用户名',
                        prefixIcon: Icon(Icons.person_outline),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _password,
                      obscureText: _obscure,
                      enableSuggestions: false,
                      autocorrect: false,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        labelText: '密码',
                        prefixIcon: const Icon(Icons.lock_outline),
                        suffixIcon: IconButton(
                          tooltip: _obscure ? '显示密码' : '隐藏密码',
                          onPressed: () => setState(() => _obscure = !_obscure),
                          icon: Icon(
                            _obscure
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_error != null)
                      Container(
                        padding: const EdgeInsets.all(12),
                        color: theme.colorScheme.errorContainer,
                        child: Text(
                          _error!,
                          style: TextStyle(
                            color: theme.colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    FilledButton(
                      onPressed: busy ? null : _submit,
                      child: Text(busy ? '登录中…' : '登录'),
                    ),
                    if (highlight)
                      FilledButton.icon(
                        onPressed: busy ? null : _web,
                        icon: const Icon(Icons.public),
                        label: const Text('通过内置网页登录'),
                      )
                    else
                      OutlinedButton.icon(
                        onPressed: busy ? null : _web,
                        icon: const Icon(Icons.public),
                        label: const Text('通过内置网页登录'),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '应用不会在本地保存密码。登录令牌与账号资料会保存在本机，用于刷新登录状态和同步关注。',
              style: theme.textTheme.bodySmall,
            ),
            if (settings.customApiBaseUrl.isNotEmpty)
              Text(
                '当前使用自定义接口 ${settings.effectiveApiBaseUrl}。账号密码或网页登录令牌将发送至该地址，请确认可信。',
                style: TextStyle(color: theme.colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }
}

class AccountCard extends StatelessWidget {
  const AccountCard({super.key, this.inDrawer = false});
  final bool inDrawer;
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService?>();
    final user = auth?.currentUser;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: SakuraGlassCard(
        child: ListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          minLeadingWidth: 36,
          horizontalTitleGap: 10,
          leading: IwaraAvatar(user: user, radius: 18),
          title: Text(
            user?.displayName ?? '登录 Iwara',
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          subtitle: Text(
            user == null ? '同步云端关注' : '@${user.username}',
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          trailing: user == null
              ? const Icon(Icons.chevron_right)
              : Badge(
                  backgroundColor: Theme.of(
                    context,
                  ).colorScheme.primaryContainer,
                  textColor: Theme.of(context).colorScheme.onPrimaryContainer,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  label: const Text('已登录'),
                ),
          onTap: auth == null
              ? null
              : () {
                  final navigator = Navigator.of(context);
                  if (inDrawer) navigator.pop();
                  if (user == null) {
                    openLogin(navigator.context);
                  } else {
                    showAccountProfileSheet(navigator.context);
                  }
                },
        ),
      ),
    );
  }
}

class AccountActions extends StatelessWidget {
  const AccountActions({super.key, this.sheet = false});
  final bool sheet;
  @override
  Widget build(BuildContext context) {
    final auth = context.watch<AuthService?>();
    if (auth == null || !auth.isLoggedIn) return const SizedBox.shrink();
    final busy = auth.isBusy || auth.isSyncingFollowing;
    Future<void> perform(Future<String> Function() action) async {
      final messenger = ScaffoldMessenger.of(context);
      if (sheet) Navigator.pop(context);
      final message = await action();
      if (messenger.mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text(auth.lastError ?? message)),
        );
      }
    }

    return SafeArea(
      top: false,
      bottom: sheet,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.refresh),
            title: const Text('刷新账号信息'),
            onTap: busy
                ? null
                : () => perform(() async {
                    await auth.refreshProfile();
                    return '账号信息已刷新';
                  }),
          ),
          ListTile(
            leading: const Icon(Icons.sync),
            title: Text(auth.isSyncingFollowing ? '正在同步关注…' : '同步云端关注'),
            onTap: busy
                ? null
                : () => perform(() async {
                    await auth.syncCloudFollowing();
                    return auth.formatFollowingSyncSummary();
                  }),
          ),
          ListTile(
            leading: const Icon(Icons.logout),
            title: const Text('退出登录'),
            onTap: () => perform(() async {
              await auth.logout();
              return '已退出登录，本地片库已保留';
            }),
          ),
        ],
      ),
    );
  }
}
