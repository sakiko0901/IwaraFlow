import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../data/models/app_release.dart';
import '../../data/services/app_update_service.dart';
import '../shared/widgets/linkified_text.dart';

Future<void> checkStartupUpdate(BuildContext context) async {
  final service = context.read<AppUpdateService?>();
  if (service == null) return;
  final result = await service.checkForUpdate(silent: true);
  if (context.mounted &&
      result.outcome == UpdateCheckOutcome.updateAvailable &&
      result.release != null) {
    await showAppUpdateDialog(context, result.release!, service: service);
  }
}

String _size(int bytes) => '${(bytes / 1048576).toStringAsFixed(1)} MB';
Future<void> showAppUpdateDialog(
  BuildContext context,
  AppReleaseInfo release, {
  AppUpdateService? service,
}) async {
  final updater = service ?? context.read<AppUpdateService>();
  String? path, tip;
  bool failed = false;
  void open() => launchUrl(
    Uri.parse(release.htmlUrl),
    mode: LaunchMode.externalApplication,
  );
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) {
        Future<void> install() async {
          path ??= await updater.downloadApk(release);
          if (path == null || !ctx.mounted) return;
          final status = await updater.installDownloadedApk(path!);
          if (!ctx.mounted) return;
          if (status == ApkInstallStatus.started) {
            Navigator.pop(ctx);
            return;
          }
          refresh(() {
            failed = status != ApkInstallStatus.needsPermission;
            tip = failed ? '无法启动安装程序' : '请允许此应用安装未知来源的应用，返回后点击「重新安装」。';
          });
        }

        return ListenableBuilder(
          listenable: updater,
          builder: (ctx, _) {
            final busy = updater.isDownloading;
            final colors = Theme.of(ctx).colorScheme;
            final message = tip ?? updater.lastError;
            final metadata = [
              if (release.publishedAt != null)
                release.publishedAt.toString().split(' ').first,
              if (release.assetSizeBytes != null)
                _size(release.assetSizeBytes!),
            ].join(' · ');
            return PopScope(
              canPop: !busy,
              child: AlertDialog(
                insetPadding: const EdgeInsets.all(16),
                scrollable: true,
                titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                contentPadding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                actionsPadding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                title: Row(
                  children: [
                    CircleAvatar(
                      radius: 19,
                      backgroundColor: colors.secondaryContainer,
                      foregroundColor: colors.onSecondaryContainer,
                      child: const Icon(Icons.system_update_rounded, size: 21),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(child: Text('发现新版本')),
                  ],
                ),
                content: SizedBox(
                  width: 380,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _UpdateBadge(
                        'v${updater.currentVersion} → v${release.version}',
                      ),
                      if (metadata.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          metadata,
                          style: Theme.of(ctx).textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      _UpdateCard(
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight: MediaQuery.sizeOf(ctx).height * 0.25,
                          ),
                          child: SingleChildScrollView(
                            primary: false,
                            child: LinkifiedSelectableText(
                              text: release.body.isEmpty
                                  ? release.title
                                  : release.body,
                            ),
                          ),
                        ),
                      ),
                      if (busy) ...[
                        const SizedBox(height: 10),
                        _DownloadProgress(updater),
                      ],
                      if (message != null) ...[
                        const SizedBox(height: 10),
                        _UpdateCard(
                          warning: true,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                color: colors.error,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(child: Text(message)),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: busy
                    ? [
                        TextButton(
                          onPressed: updater.cancelDownload,
                          child: const Text('取消下载'),
                        ),
                      ]
                    : [
                        TextButton(
                          onPressed: () async {
                            await updater.ignoreRelease(release);
                            if (ctx.mounted) Navigator.pop(ctx);
                          },
                          child: const Text('忽略此版本'),
                        ),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('暂不更新'),
                        ),
                        if (updater.canInstall &&
                            release.downloadUrl != null) ...[
                          TextButton(
                            onPressed: open,
                            child: Text(
                              failed ? '在浏览器中打开 Release 页面' : '前往 GitHub',
                            ),
                          ),
                          FilledButton(
                            onPressed: install,
                            child: Text(path == null ? '下载并更新' : '重新安装'),
                          ),
                        ] else
                          FilledButton(
                            onPressed: open,
                            child: const Text('前往下载'),
                          ),
                      ],
              ),
            );
          },
        );
      },
    ),
  );
}

class _UpdateBadge extends StatelessWidget {
  const _UpdateBadge(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: ShapeDecoration(
        color: colors.secondaryContainer,
        shape: const StadiumBorder(),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: colors.onSecondaryContainer,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _UpdateCard extends StatelessWidget {
  const _UpdateCard({required this.child, this.warning = false});
  final Widget child;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: warning
            ? colors.error.withValues(alpha: 0.08)
            : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: warning
              ? colors.error.withValues(alpha: 0.22)
              : colors.outlineVariant,
        ),
      ),
      child: child,
    );
  }
}

class _DownloadProgress extends StatelessWidget {
  const _DownloadProgress(this.updater);
  final AppUpdateService updater;

  @override
  Widget build(BuildContext context) {
    final progress = updater.downloadProgress;
    final total = progress == null ? '未知' : _size(updater.totalBytes);
    return _UpdateCard(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${_size(updater.downloadedBytes)} / $total',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              if (progress != null)
                _UpdateBadge('${(progress * 100).round()}%'),
            ],
          ),
          const SizedBox(height: 8),
          LinearProgressIndicator(
            value: progress,
            minHeight: 6,
            borderRadius: BorderRadius.circular(3),
            backgroundColor: Theme.of(context).colorScheme.outlineVariant,
          ),
        ],
      ),
    );
  }
}
