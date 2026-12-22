import 'history_timeline.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/exceptions.dart';
import 'package:iwara_flow/core/network/iwara_api_client.dart';
import 'package:iwara_flow/core/storage/settings_store.dart';
import 'package:iwara_flow/core/utils/format_utils.dart';
import 'package:iwara_flow/data/models/block_rule.dart';
import 'package:iwara_flow/data/models/image_post.dart';
import 'package:iwara_flow/data/models/timeline_filter.dart';
import 'package:iwara_flow/data/models/user_library_models.dart';
import 'package:iwara_flow/data/models/user_profile.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/services/auth_service.dart';
import 'package:iwara_flow/data/services/blocklist_service.dart';
import 'package:iwara_flow/data/services/user_library_service.dart';
import 'package:iwara_flow/features/images/image_detail_page.dart';
import 'package:iwara_flow/features/player/video_detail_page.dart';
import 'package:iwara_flow/features/settings/browser_verify_page.dart';
import 'package:iwara_flow/features/shared/widgets/bilibili_filter_panel.dart';
import 'package:iwara_flow/features/shared/widgets/cloudflare_recovery_card.dart';
import 'package:iwara_flow/features/shared/widgets/image_post_card.dart';
import 'package:iwara_flow/features/shared/widgets/iwara_avatar.dart';
import 'package:iwara_flow/features/shared/widgets/linkified_text.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_page_route.dart';
import 'package:iwara_flow/features/shared/widgets/video_actions_sheet.dart';
import 'package:iwara_flow/features/shared/widgets/video_list_tile_card.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

/// 供 UP 主页及视频详情页共用的长按关注按钮屏蔽/解除屏蔽确认弹窗。
Future<void> showToggleBlockAuthorDialog(
  BuildContext context, {
  required IwaraUser author,
  required IwaraSite site,
  required BlocklistService blocklist,
  UserLibraryService? library,
}) async {
  final targets = <String>{
    if (author.username.trim().isNotEmpty) author.username.trim().toLowerCase(),
    if (author.displayName.trim().isNotEmpty)
      author.displayName.trim().toLowerCase(),
  };
  final matchingRules = blocklist.rules
      .where(
        (r) =>
            r.type == BlockRuleType.author &&
            targets.contains(r.value.trim().toLowerCase()),
      )
      .toList(growable: false);
  final blocked = matchingRules.isNotEmpty;
  final displayName = author.displayName.isNotEmpty
      ? author.displayName
      : author.username;
  final ruleValue = author.username.trim().isNotEmpty
      ? author.username.trim()
      : author.displayName.trim();
  if (ruleValue.isEmpty) return;

  final messenger = ScaffoldMessenger.of(context);
  if (blocked) {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('取消屏蔽该 UP 主'),
        content: Text('确定取消屏蔽「$displayName」吗？解除后其作品将重新出现在发现与搜索中。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('取消屏蔽'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    for (final rule in matchingRules) {
      await blocklist.removeRule(rule.id);
    }
    if (messenger.mounted) {
      messenger.showSnackBar(SnackBar(content: Text('已取消屏蔽：$displayName')));
    }
    return;
  }

  final isFollowing = library?.isFollowing(author.id) ?? false;
  final action = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('屏蔽该 UP 主'),
      content: Text('确定屏蔽「$displayName」吗？屏蔽后将自动隐藏其视频与图片作品。'),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: const Text('取消'),
        ),
        if (isFollowing)
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('block_and_unfollow'),
            child: const Text('屏蔽并取消关注'),
          ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop('block'),
          child: const Text('确认屏蔽'),
        ),
      ],
    ),
  );
  if (action == null) return;
  await blocklist.addRule(BlockRuleType.author, ruleValue);
  String? syncError;
  if (action == 'block_and_unfollow' && library != null) {
    await library.toggleFollow(author, site);
    syncError = library.lastFollowSyncError;
  }
  if (messenger.mounted) {
    final baseMessage = action == 'block_and_unfollow'
        ? '已屏蔽并取消关注：$displayName'
        : '已屏蔽作者：$displayName';
    messenger.showSnackBar(
      SnackBar(
        content: Text(syncError == null ? baseMessage : '$baseMessage（$syncError）'),
      ),
    );
  }
}

void _pushVideoDetail(
  BuildContext context,
  VideoItem video,
  IwaraSite site, {
  int initialTabIndex = 0,
  void Function(String tagId)? onTagSelected,
}) {
  Navigator.of(context).push(
    SakuraPageRoute<void>(
      builder: (_) => VideoDetailPage(
        video: video,
        site: site,
        initialTabIndex: initialTabIndex,
        onTagSelected: onTagSelected == null
            ? null
            : (tagId) {
                Navigator.of(context).popUntil((route) => route.isFirst);
                onTagSelected(tagId);
              },
      ),
    ),
  );
}

class _LibraryHeaderRow extends StatelessWidget {
  const _LibraryHeaderRow({required this.title, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSubtitle = subtitle != null && subtitle!.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: <Widget>[
          IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: hasSubtitle ? 1.15 : null,
                  ),
                ),
                if (hasSubtitle)
                  Text(
                    subtitle!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 11,
                      height: 1.15,
                    ),
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

/// 观看历史记录页面。
class WatchHistoryPage extends StatefulWidget {
  const WatchHistoryPage({super.key, this.onTagSelected});

  final void Function(String tagId)? onTagSelected;

  @override
  State<WatchHistoryPage> createState() => _WatchHistoryPageState();
}

class _WatchHistoryPageState extends State<WatchHistoryPage> {
  final controller = TextEditingController();
  String _query = '';
  var bucket = HistoryTimelineBucket.all;
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void clear() {
    controller.clear();
    setState(() => _query = '');
  }

  void _showHistoryItemMenu(
    BuildContext context,
    WatchHistoryEntry entry,
    UserLibraryService library,
  ) {
    final video = entry.toVideoItem();
    final canViewAuthor =
        video.user != null && video.user!.id.trim().isNotEmpty;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SakuraGlassSurface(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: <Widget>[
              const SakuraSheetHandle(),
              ListTile(
                leading: const Icon(Icons.comment_outlined),
                title: const Text('查看评论'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pushVideoDetail(
                    context,
                    video,
                    entry.site,
                    initialTabIndex: 1,
                    onTagSelected: widget.onTagSelected,
                  );
                },
              ),
              if (canViewAuthor)
                ListTile(
                  leading: const Icon(Icons.person_search_rounded),
                  title: Text(
                    '查看作者全部作品：${video.user!.displayName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    pushAuthorVideosPage(
                      context,
                      author: video.user!,
                      site: entry.site,
                      onTagSelected: widget.onTagSelected,
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded),
                title: const Text('移除此条历史记录'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  library.removeHistory(entry.videoId);
                },
              ),
              ListTile(
                leading: const Icon(Icons.open_in_new_rounded),
                title: const Text('原站打开'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final uri = Uri.tryParse(
                    '${entry.site.baseUrl}/video/${entry.videoId}',
                  );
                  if (uri != null) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<UserLibraryService>();
    final items = library.history;
    final theme = Theme.of(context);

    final now = DateTime.now();
    final matches = filterWatchHistory(items, query: _query, now: now);
    final filtered = filterWatchHistory(matches, bucket: bucket, now: now);
    final rows = <Object>[
      for (final section in groupHistoryByTimeline(filtered, now: now)) ...[
        section,
        ...section.entries,
      ],
    ];
    final color = theme.colorScheme.primary;
    return SakuraPage(
      header: <({double height, Widget child})>[
        (
          height: 52,
          child: _LibraryHeaderRow(
            title: '历史记录',
            subtitle: _query.isEmpty && bucket == HistoryTimelineBucket.all
                ? '共 ${items.length} 条'
                : '匹配 ${filtered.length} / ${items.length} 条',
            trailing: items.isEmpty
                ? null
                : TextButton(
                    onPressed: () async {
                      final confirmed = await showDialog<bool>(
                        context: context,
                        builder: (ctx) => AlertDialog(
                          title: const Text('清空观看历史'),
                          content: const Text('确定清空本地所有观看历史记录吗？'),
                          actions: <Widget>[
                            TextButton(
                              onPressed: () => Navigator.of(ctx).pop(false),
                              child: const Text('取消'),
                            ),
                            FilledButton(
                              onPressed: () => Navigator.of(ctx).pop(true),
                              child: const Text('清空'),
                            ),
                          ],
                        ),
                      );
                      if (confirmed == true) {
                        await library.clearHistory();
                      }
                    },
                    child: const Text('清空'),
                  ),
          ),
        ),
        (
          height: 46,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
            child: TextField(
              key: const ValueKey<String>('history_search_field'),
              controller: controller,
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 8),
                border: const OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(24)),
                  borderSide: BorderSide.none,
                ),
                prefixIcon: const Icon(Icons.search),
                hintText: '搜索标题、UP主或视频 ID…',
                hintStyle: theme.textTheme.bodySmall,
                suffixIcon: _query.isEmpty
                    ? null
                    : IconButton(
                        key: const ValueKey<String>('history_search_clear'),
                        onPressed: clear,
                        icon: const Icon(Icons.close, size: 18),
                      ),
              ),
            ),
          ),
        ),
        if (items.isNotEmpty)
          (
            height: 36,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              children: HistoryTimelineBucket.values.map((b) {
                final n = filterWatchHistory(
                  matches,
                  bucket: b,
                  now: now,
                ).length;
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    showCheckmark: false,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                    label: Text(n == 0 ? b.label : '${b.label} $n'),
                    selected: b == bucket,
                    onSelected: (_) => setState(() => bucket = b),
                  ),
                );
              }).toList(),
            ),
          ),
      ],
      body: (insets) {
        if (items.isEmpty) {
          return Padding(
            padding: insets,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.history_rounded,
                    size: 46,
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.45,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '暂无观看历史',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        if (rows.isEmpty) {
          return Padding(
            padding: insets,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _query.isEmpty ? '该时间段暂无观看历史' : '未找到与「$_query」相关的观看历史',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  TextButton(
                    onPressed: () {
                      bucket = HistoryTimelineBucket.all;
                      clear();
                    },
                    child: const Text('重置筛选'),
                  ),
                ],
              ),
            ),
          );
        }
        return ListView.builder(
          key: ValueKey((_query, bucket)),
          padding: insets + const EdgeInsets.only(top: 6, bottom: 16),
          itemCount: rows.length,
          itemBuilder: (context, index) {
            final row = rows[index];
            if (row is HistoryTimelineSection) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(10, 12, 16, 6),
                child: Row(
                  children: [
                    CircleAvatar(radius: 4, backgroundColor: color),
                    const SizedBox(width: 10),
                    Text(
                      row.label,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 8),
                    Badge(
                      backgroundColor: theme.colorScheme.primaryContainer,
                      textColor: theme.colorScheme.onPrimaryContainer,
                      label: Text('${row.entries.length} 条'),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(child: Divider()),
                  ],
                ),
              );
            }
            final entry = row as WatchHistoryEntry;
            final video = entry.toVideoItem();
            final canOpenAuthor =
                video.user != null && video.user!.id.trim().isNotEmpty;
            return Stack(
              children: [
                Positioned(
                  left: 13,
                  top: 0,
                  bottom: 0,
                  child: Container(
                    width: 1,
                    color: color.withValues(alpha: .24),
                  ),
                ),
                Positioned(
                  left: 11,
                  top: 7,
                  child: CircleAvatar(radius: 2.5, backgroundColor: color),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 18),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(left: 10),
                        child: Text(
                          formatHistoryWatchTime(entry.watchedAt, now: now),
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                      VideoListTileCard(
                        highlightQuery: _query,
                        video: video,
                        showDivider: index < rows.length - 1,
                        onTap: () => _pushVideoDetail(
                          context,
                          video,
                          entry.site,
                          onTagSelected: widget.onTagSelected,
                        ),
                        onAuthorTap: canOpenAuthor
                            ? () => pushAuthorVideosPage(
                                context,
                                author: video.user!,
                                site: entry.site,
                                onTagSelected: widget.onTagSelected,
                              )
                            : null,
                        onMorePressed: () =>
                            _showHistoryItemMenu(context, entry, library),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// 本地收藏夹页面。
class FavoritesPage extends StatelessWidget {
  const FavoritesPage({super.key, this.onTagSelected});

  final void Function(String tagId)? onTagSelected;

  void _showFavoriteItemMenu(
    BuildContext context,
    FavoriteVideoEntry entry,
    UserLibraryService library,
  ) {
    final video = entry.toVideoItem();
    final canViewAuthor =
        video.user != null && video.user!.id.trim().isNotEmpty;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SakuraGlassSurface(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: EdgeInsets.zero,
            children: <Widget>[
              const SakuraSheetHandle(),
              ListTile(
                leading: const Icon(Icons.comment_outlined),
                title: const Text('查看评论'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _pushVideoDetail(
                    context,
                    video,
                    entry.site,
                    initialTabIndex: 1,
                    onTagSelected: onTagSelected,
                  );
                },
              ),
              if (canViewAuthor)
                ListTile(
                  leading: const Icon(Icons.person_search_rounded),
                  title: Text(
                    '查看作者全部作品：${video.user!.displayName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    pushAuthorVideosPage(
                      context,
                      author: video.user!,
                      site: entry.site,
                      onTagSelected: onTagSelected,
                    );
                  },
                ),
              ListTile(
                leading: const Icon(Icons.star_border_rounded),
                title: const Text('取消收藏'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  library.toggleFavorite(video, entry.site);
                },
              ),
              ListTile(
                leading: const Icon(Icons.open_in_new_rounded),
                title: const Text('原站打开'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final uri = Uri.tryParse(
                    '${entry.site.baseUrl}/video/${entry.videoId}',
                  );
                  if (uri != null) {
                    await launchUrl(uri, mode: LaunchMode.externalApplication);
                  }
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<UserLibraryService>();
    final items = library.favorites;
    final theme = Theme.of(context);

    return SakuraPage(
      header: const <({double height, Widget child})>[
        (height: 52, child: _LibraryHeaderRow(title: '收藏夹')),
      ],
      body: (insets) {
        if (items.isEmpty) {
          return Padding(
            padding: insets,
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    Icons.star_outline_rounded,
                    size: 46,
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.45,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '暂无收藏视频',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return ListView.builder(
          padding: insets + const EdgeInsets.only(top: 6, bottom: 16),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final entry = items[index];
            final video = entry.toVideoItem();
            final canOpenAuthor =
                video.user != null && video.user!.id.trim().isNotEmpty;
            return VideoListTileCard(
              video: video,
              showDivider: index < items.length - 1,
              onTap: () => _pushVideoDetail(
                context,
                video,
                entry.site,
                onTagSelected: onTagSelected,
              ),
              onAuthorTap: canOpenAuthor
                  ? () => pushAuthorVideosPage(
                      context,
                      author: video.user!,
                      site: entry.site,
                      onTagSelected: onTagSelected,
                    )
                  : null,
              onMorePressed: () =>
                  _showFavoriteItemMenu(context, entry, library),
            );
          },
        );
      },
    );
  }
}

/// 关注的 UP 主列表页。
class FollowedAuthorsPage extends StatelessWidget {
  const FollowedAuthorsPage({super.key, this.onTagSelected});

  final void Function(String tagId)? onTagSelected;

  IwaraApiClient? _tryReadApiClient(BuildContext context) {
    try {
      return context.read<IwaraApiClient?>();
    } catch (_) {
      return null;
    }
  }

  AuthService? _tryWatchAuth(BuildContext context) {
    try {
      return context.watch<AuthService?>();
    } catch (_) {
      return null;
    }
  }

  Future<void> _syncNow(BuildContext context, AuthService auth) async {
    final messenger = ScaffoldMessenger.of(context);
    await auth.syncCloudFollowing();
    if (!messenger.mounted) return;
    messenger.showSnackBar(
      SnackBar(content: Text(auth.lastError ?? auth.formatFollowingSyncSummary())),
    );
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<UserLibraryService>();
    final auth = _tryWatchAuth(context);
    final apiClient = _tryReadApiClient(context);
    final headers = apiClient?.cachedMediaHeaders() ?? const <String, String>{};
    final items = library.followedAuthors;
    final theme = Theme.of(context);
    final loggedIn = auth?.isLoggedIn == true;

    return SakuraPage(
      header: <({double height, Widget child})>[
        (
          height: 52,
          child: _LibraryHeaderRow(
            title: '关注的 UP',
            trailing: !loggedIn
                ? null
                : IconButton(
                    key: const ValueKey<String>('followed_authors_sync_button'),
                    tooltip: '双向同步云端关注',
                    onPressed: auth!.isSyncingFollowing
                        ? null
                        : () => _syncNow(context, auth),
                    icon: auth.isSyncingFollowing
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.sync_rounded),
                  ),
          ),
        ),
      ],
      body: (insets) {
        final Widget content = items.isEmpty
            ? ListView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: insets,
                children: <Widget>[
                  SizedBox(
                    height: 360,
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.people_outline_rounded,
                            size: 46,
                            color: theme.colorScheme.onSurfaceVariant
                                .withValues(alpha: 0.45),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '暂无关注的 UP 主',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : ListView.separated(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: insets + const EdgeInsets.fromLTRB(12, 10, 12, 20),
                itemCount: items.length,
                separatorBuilder: (_, _) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final entry = items[index];
                  final user = entry.toIwaraUser();
                  final avatarUrl = user.avatarUrl;
                  return SakuraGlassCard(
                    borderRadius: 14,
                    child: ListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      leading: avatarUrl.isNotEmpty
                          ? ClipOval(
                              child: CachedNetworkImage(
                                imageUrl: avatarUrl,
                                httpHeaders: headers,
                                width: 42,
                                height: 42,
                                fit: BoxFit.cover,
                                errorWidget: (_, _, _) => const CircleAvatar(
                                  radius: 21,
                                  child: Icon(Icons.person),
                                ),
                              ),
                            )
                          : const CircleAvatar(
                              radius: 21,
                              child: Icon(Icons.person),
                            ),
                      title: Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              entry.displayName.isNotEmpty
                                  ? entry.displayName
                                  : entry.authorId,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primary.withValues(
                                alpha: 0.12,
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              entry.site == IwaraSite.ai ? 'AI' : '主站',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      subtitle: Text(
                        entry.username.isNotEmpty
                            ? '@${entry.username}'
                            : '关注于 ${FormatUtils.formatRelativeDate(entry.followedAt)}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      trailing: TextButton(
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          await library.toggleFollow(user, entry.site);
                          final err = library.lastFollowSyncError;
                          if (err != null && messenger.mounted) {
                            messenger.showSnackBar(
                              SnackBar(content: Text(err)),
                            );
                          }
                        },
                        child: const Text('已关注'),
                      ),
                      onTap: () {
                        Navigator.of(context).push(
                          SakuraPageRoute<void>(
                            builder: (_) => AuthorVideosPage(
                              author: user,
                              site: entry.site,
                              onTagSelected: onTagSelected,
                            ),
                          ),
                        );
                      },
                    ),
                  );
                },
              );

        if (!loggedIn) return content;
        return RefreshIndicator(
          edgeOffset: insets.top,
          onRefresh: () => _syncNow(context, auth!),
          child: content,
        );
      },
    );
  }
}

/// 单个 UP 主的个人主页（资料横幅 + 视频 / 图片作品切换 + 筛选 + 长按关注屏蔽）。
class AuthorVideosPage extends StatefulWidget {
  const AuthorVideosPage({
    super.key,
    required this.author,
    required this.site,
    this.onTagSelected,
  });

  final IwaraUser author;
  final IwaraSite site;
  final void Function(String tagId)? onTagSelected;

  @override
  State<AuthorVideosPage> createState() => _AuthorVideosPageState();
}

class _AuthorVideosPageState extends State<AuthorVideosPage> {
  static final List<SortOptionItem<VideoSort>> _sortOptions =
      <VideoSort>[
            VideoSort.date,
            VideoSort.trending,
            VideoSort.likes,
            VideoSort.views,
            VideoSort.popularity,
          ]
          .map((s) => SortOptionItem<VideoSort>(value: s, label: s.label))
          .toList(growable: false);

  final ScrollController _scrollController = ScrollController();
  final List<VideoItem> _items = <VideoItem>[];
  final List<ImagePostItem> _images = <ImagePostItem>[];

  MediaContentType _mediaType = MediaContentType.videos;
  VideoSort _sort = VideoSort.date;
  TimelineFilter _timeline = const TimelineFilter.all();
  bool _filterPanelOpen = false;
  bool _bioExpanded = false;
  int? _totalVideosCount;
  int? _totalImagesCount;
  UserProfile? _profile;

  int _page = 0;
  bool _hasMore = true;
  bool _isLoading = true;
  bool _isLoadingMore = false;
  String? _errorMessage;
  bool _isCloudflareError = false;
  CancelToken? _cancelToken;
  CancelToken? _profileCancelToken;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadProfile();
    _loadInitial();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final maxScroll = _scrollController.position.maxScrollExtent;
    final current = _scrollController.position.pixels;
    if (maxScroll - current < 420) {
      _loadMore();
    }
  }

  @override
  void dispose() {
    _cancelToken?.cancel('disposed');
    _profileCancelToken?.cancel('disposed');
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadProfile() async {
    final handle = widget.author.username.trim();
    if (handle.isEmpty) return;
    _profileCancelToken?.cancel('refresh');
    final token = _profileCancelToken = CancelToken();
    try {
      final profile = await context.read<IwaraApiClient>().fetchUserProfile(
        handle,
        site: widget.site,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() => _profile = profile);
    } catch (_) {
      /* Fallback gracefully to passed author summary fields. */
    }
  }

  Future<void> _setMediaType(MediaContentType next) async {
    if (_mediaType == next) return;
    setState(() => _mediaType = next);
    await _loadInitial();
  }

  Future<void> _setSort(VideoSort next) async {
    if (_sort == next) return;
    _sort = next;
    await _loadInitial();
  }

  Future<void> _setTimeline(TimelineFilter next) async {
    if (_timeline == next) return;
    _timeline = next;
    await _loadInitial();
  }

  Future<void> _resetFilters() async {
    _sort = VideoSort.date;
    _timeline = const TimelineFilter.all();
    await _loadInitial();
  }

  String? _buildHeaderSubtitle() {
    final parts = <String>[];
    final username = widget.author.username.trim();
    if (username.isNotEmpty) {
      parts.add('@$username');
    }
    final count = _mediaType == MediaContentType.videos
        ? (_totalVideosCount ?? _profile?.videosCount)
        : (_totalImagesCount ?? _profile?.imagesCount);
    if (count != null) {
      parts.add('共 $count 作品');
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Future<void> _loadInitial() async {
    _cancelToken?.cancel('refresh');
    final token = CancelToken();
    _cancelToken = token;

    setState(() {
      _isLoading = true;
      _isLoadingMore = false;
      _errorMessage = null;
      _isCloudflareError = false;
      _page = 0;
      _hasMore = true;
    });

    try {
      final api = context.read<IwaraApiClient>();
      if (_mediaType == MediaContentType.images) {
        final result = await api.fetchImages(
          page: 0,
          limit: 24,
          sort: _sort,
          date: _timeline.videosApiDateParam,
          userId: widget.author.id,
          site: widget.site,
          cancelToken: token,
        );
        if (!mounted || token.isCancelled) return;
        setState(() {
          _images
            ..clear()
            ..addAll(result.results);
          _totalImagesCount = result.count;
          _hasMore = result.hasMore;
          _isLoading = false;
        });
        return;
      }

      final result = await api.fetchVideos(
        page: 0,
        limit: 24,
        sort: _sort,
        date: _timeline.videosApiDateParam,
        userId: widget.author.id,
        site: widget.site,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _items
          ..clear()
          ..addAll(result.results);
        _totalVideosCount = result.count;
        _hasMore = result.hasMore;
        _isLoading = false;
      });
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || !mounted) return;
      setState(() {
        _errorMessage = e.message ?? '加载作者作品失败';
        _isLoading = false;
      });
    } on CloudflareChallengeException catch (e) {
      if (!mounted) return;
      setState(() {
        _isCloudflareError = true;
        _errorMessage = e.message;
        _isLoading = false;
      });
    } on IwaraApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _loadMore() async {
    if (_isLoading || _isLoadingMore || !_hasMore) return;
    final token = CancelToken();
    _cancelToken = token;

    setState(() => _isLoadingMore = true);
    final nextPage = _page + 1;
    try {
      final api = context.read<IwaraApiClient>();
      if (_mediaType == MediaContentType.images) {
        final result = await api.fetchImages(
          page: nextPage,
          limit: 24,
          sort: _sort,
          date: _timeline.videosApiDateParam,
          userId: widget.author.id,
          site: widget.site,
          cancelToken: token,
        );
        if (!mounted || token.isCancelled) return;
        setState(() {
          _page = nextPage;
          _images.addAll(result.results);
          _hasMore = result.hasMore;
          _isLoadingMore = false;
        });
        return;
      }

      final result = await api.fetchVideos(
        page: nextPage,
        limit: 24,
        sort: _sort,
        date: _timeline.videosApiDateParam,
        userId: widget.author.id,
        site: widget.site,
        cancelToken: token,
      );
      if (!mounted || token.isCancelled) return;
      setState(() {
        _page = nextPage;
        _items.addAll(result.results);
        _hasMore = result.hasMore;
        _isLoadingMore = false;
      });
    } on DioException catch (e) {
      if (e.type == DioExceptionType.cancel || !mounted) return;
      setState(() {
        _errorMessage = e.message ?? '加载更多失败';
        _isLoadingMore = false;
      });
    } on CloudflareChallengeException catch (e) {
      if (!mounted) return;
      setState(() {
        _isCloudflareError = true;
        _errorMessage = e.message;
        _isLoadingMore = false;
      });
    } on IwaraApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.message;
        _isLoadingMore = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString();
        _isLoadingMore = false;
      });
    }
  }

  Future<void> _openBrowserVerify() async {
    final verified = await Navigator.of(context).push<bool>(
      SakuraPageRoute<bool>(builder: (_) => const BrowserVerifyPage()),
    );
    if (verified == true && mounted) {
      await Future.wait(<Future<void>>[_loadProfile(), _loadInitial()]);
    }
  }

  UserLibraryService? _tryWatchLibrary(BuildContext context) {
    try {
      return context.watch<UserLibraryService?>();
    } catch (_) {
      return null;
    }
  }

  BlocklistService? _tryWatchBlocklist(BuildContext context) {
    try {
      return context.watch<BlocklistService?>();
    } catch (_) {
      return null;
    }
  }

  bool _isAuthorBlocked(BlocklistService? blocklist) {
    if (blocklist == null) return false;
    final targets = <String>{
      if (widget.author.username.trim().isNotEmpty)
        widget.author.username.trim().toLowerCase(),
      if (widget.author.displayName.trim().isNotEmpty)
        widget.author.displayName.trim().toLowerCase(),
    };
    return blocklist.rules.any(
      (r) =>
          r.type == BlockRuleType.author &&
          targets.contains(r.value.trim().toLowerCase()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final library = _tryWatchLibrary(context);
    final blocklist = _tryWatchBlocklist(context);
    final theme = Theme.of(context);
    final authorBlocked = _isAuthorBlocked(blocklist);
    final following = library?.isFollowing(widget.author.id) ?? false;
    final displayUser = _profile?.user ?? widget.author;
    final isImages = _mediaType == MediaContentType.images;
    final itemCount = isImages ? _images.length : _items.length;

    return SakuraPage(
      header: <({double height, Widget child})>[
        (
          height: 52,
          child: _LibraryHeaderRow(
            title: displayUser.displayName.isNotEmpty
                ? displayUser.displayName
                : '作者主页',
            subtitle: _buildHeaderSubtitle(),
            trailing: library == null
                ? null
                : Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Tooltip(
                      message: '点击关注，长按可屏蔽该 UP 主',
                      child: FilledButton.tonal(
                        key: const ValueKey<String>(
                          'author_follow_block_button',
                        ),
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          backgroundColor: following
                              ? theme.colorScheme.onSurface.withValues(
                                  alpha: 0.08,
                                )
                              : theme.colorScheme.primary,
                          foregroundColor: following
                              ? theme.colorScheme.onSurfaceVariant
                              : theme.colorScheme.onPrimary,
                        ),
                        onPressed: () async {
                          final messenger = ScaffoldMessenger.of(context);
                          await library.toggleFollow(displayUser, widget.site);
                          final err = library.lastFollowSyncError;
                          if (err != null && messenger.mounted) {
                            messenger.showSnackBar(
                              SnackBar(content: Text(err)),
                            );
                          }
                        },
                        onLongPress: blocklist == null
                            ? null
                            : () => showToggleBlockAuthorDialog(
                                context,
                                author: displayUser,
                                site: widget.site,
                                blocklist: blocklist,
                                library: library,
                              ),
                        child: Text(following ? '已关注' : '+ 关注'),
                      ),
                    ),
                  ),
          ),
        ),
        (
          height: 42,
          child: BilibiliSortTabBar<VideoSort>(
            options: _sortOptions,
            selectedValue: _sort,
            onSelected: _setSort,
            isFilterOpen: _filterPanelOpen,
            hasActiveFilters: _timeline.isActive,
            onToggleFilter: () =>
                setState(() => _filterPanelOpen = !_filterPanelOpen),
          ),
        ),
      ],
      panel: !_filterPanelOpen
          ? null
          : BilibiliFilterPanel<VideoSort>(
              allowCustomRange: false,
              showRating: false,
              sortOptions: _sortOptions,
              selectedSort: _sort,
              onSortSelected: _setSort,
              timeline: _timeline,
              onTimelineChanged: _setTimeline,
              onReset: _resetFilters,
              onClose: () => setState(() => _filterPanelOpen = false),
            ),
      body: (insets) {
        return RefreshIndicator(
          edgeOffset: insets.top,
          onRefresh: () =>
              Future.wait(<Future<void>>[_loadProfile(), _loadInitial()]),
          child: CustomScrollView(
            controller: _scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: <Widget>[
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.only(top: insets.top),
                  child: _AuthorProfileHeader(
                    author: displayUser,
                    profile: _profile,
                    site: widget.site,
                    videosCount: _totalVideosCount ?? _profile?.videosCount,
                    imagesCount: _totalImagesCount ?? _profile?.imagesCount,
                    mediaType: _mediaType,
                    blocked: authorBlocked,
                    bioExpanded: _bioExpanded,
                    onToggleBio: () =>
                        setState(() => _bioExpanded = !_bioExpanded),
                    onSelectMediaType: _setMediaType,
                  ),
                ),
              ),
              if (_isLoading && itemCount == 0)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 48),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                )
              else if (_errorMessage != null && itemCount == 0)
                SliverToBoxAdapter(
                  child: CloudflareRecoveryCard(
                    isCloudflare: _isCloudflareError,
                    message: _errorMessage!,
                    onRetry: _loadInitial,
                    onOpenBrowserVerify: _openBrowserVerify,
                    onOpenSettings: () => Navigator.of(context).pop(),
                  ),
                )
              else if (itemCount == 0)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 56),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            _timeline.isActive
                                ? '该作者在 ${_timeline.shortLabel} 暂无可显示的${isImages ? '图片' : '视频'}'
                                : '该作者暂无可显示的${isImages ? '图片' : '视频'}',
                          ),
                          if (_timeline.isActive) ...<Widget>[
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed: _resetFilters,
                              icon: const Icon(
                                Icons.filter_alt_off_outlined,
                                size: 18,
                              ),
                              label: const Text('清除时间筛选'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverList(
                  delegate: SliverChildBuilderDelegate((context, index) {
                    if (isImages) {
                      final post = _images[index];
                      return ImageListTileCard(
                        post: post,
                        showDivider: index < itemCount - 1,
                        onTap: () => Navigator.of(context).push(
                          SakuraPageRoute<void>(
                            builder: (_) => ImageDetailPage(
                              post: post,
                              site: widget.site,
                              onTagSelected: widget.onTagSelected ?? (_) {},
                            ),
                          ),
                        ),
                      );
                    }
                    final video = _items[index];
                    return VideoListTileCard(
                      video: video,
                      showDivider: index < itemCount - 1,
                      onTap: () => _pushVideoDetail(
                        context,
                        video,
                        widget.site,
                        onTagSelected: widget.onTagSelected,
                      ),
                      onMorePressed: () => showVideoActionsSheet(
                        context,
                        video,
                        widget.site,
                        onComments: () => _pushVideoDetail(
                          context,
                          video,
                          widget.site,
                          initialTabIndex: 1,
                          onTagSelected: widget.onTagSelected,
                        ),
                      ),
                    );
                  }, childCount: itemCount),
                ),
              if (_isLoadingMore)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                ),
              SliverToBoxAdapter(child: SizedBox(height: insets.bottom + 18)),
            ],
          ),
        );
      },
    );
  }
}

class _AuthorProfileHeader extends StatelessWidget {
  const _AuthorProfileHeader({
    required this.author,
    required this.profile,
    required this.site,
    required this.videosCount,
    required this.imagesCount,
    required this.mediaType,
    required this.blocked,
    required this.bioExpanded,
    required this.onToggleBio,
    required this.onSelectMediaType,
  });

  final IwaraUser author;
  final UserProfile? profile;
  final IwaraSite site;
  final int? videosCount;
  final int? imagesCount;
  final MediaContentType mediaType;
  final bool blocked;
  final bool bioExpanded;
  final VoidCallback onToggleBio;
  final ValueChanged<MediaContentType> onSelectMediaType;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final apiClient = context.read<IwaraApiClient?>();
    final headers = apiClient?.cachedMediaHeaders(site: site) ?? const {};
    final headerUrl = profile?.headerUrl ?? '';
    final headerFallback = profile?.headerFallbackUrl ?? '';
    final bio = profile?.body.trim() ?? '';
    final joinDate = FormatUtils.formatTimelineDate(
      profile?.createdAt ?? author.createdAt,
    );
    final profileWebUrl = author.username.trim().isNotEmpty
        ? '${site.baseUrl}/profile/${author.username.trim()}'
        : site.baseUrl;

    Widget fallbackBanner = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            theme.colorScheme.primary.withValues(alpha: 0.28),
            theme.colorScheme.secondary.withValues(alpha: 0.16),
          ],
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            SizedBox(
              height: 92,
              width: double.infinity,
              child: headerUrl.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: headerUrl,
                      httpHeaders: headers,
                      fit: BoxFit.cover,
                      placeholder: (_, _) => fallbackBanner,
                      errorWidget: (_, _, _) => headerFallback.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: headerFallback,
                              httpHeaders: headers,
                              fit: BoxFit.cover,
                              errorWidget: (_, _, _) => fallbackBanner,
                            )
                          : fallbackBanner,
                    )
                  : fallbackBanner,
            ),
            Positioned(
              left: 14,
              bottom: -24,
              child: IwaraAvatar(
                user: author,
                radius: 28,
                headers: headers,
                site: site,
                borderColor: theme.colorScheme.surface,
                borderWidth: 2.5,
              ),
            ),
            Positioned(
              right: 10,
              bottom: 8,
              child: Material(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(14),
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () async {
                    final uri = Uri.tryParse(profileWebUrl);
                    if (uri != null) {
                      await launchUrl(
                        uri,
                        mode: LaunchMode.externalApplication,
                      );
                    }
                  },
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.open_in_new_rounded,
                          size: 13,
                          color: Colors.white,
                        ),
                        SizedBox(width: 4),
                        Text(
                          '原站主页',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 30),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    author.displayName.isNotEmpty
                        ? author.displayName
                        : author.username,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  if (author.premium)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primary.withValues(
                          alpha: 0.16,
                        ),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'VIP',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  if (blocked)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1.5,
                      ),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '已屏蔽',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          color: theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 3),
              Wrap(
                spacing: 12,
                runSpacing: 4,
                children: [
                  if (author.username.isNotEmpty)
                    Text(
                      '@${author.username}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (profile?.followersCount != null)
                    Text(
                      '${FormatUtils.formatCount(profile!.followersCount!)} 粉丝',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (profile?.followingCount != null)
                    Text(
                      '${FormatUtils.formatCount(profile!.followingCount!)} 关注',
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  if (videosCount != null)
                    Text(
                      '$videosCount 视频',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (imagesCount != null)
                    Text(
                      '$imagesCount 图片',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  if (joinDate.isNotEmpty)
                    Text(
                      '加入于 $joinDate',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
              if (blocked)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.errorContainer.withValues(
                      alpha: 0.55,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '已屏蔽该 UP 主，长按右上角关注按钮可解除屏蔽',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: theme.colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              if (bio.isNotEmpty) ...[
                const SizedBox(height: 8),
                InkWell(
                  borderRadius: BorderRadius.circular(8),
                  onTap: onToggleBio,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LinkifiedSelectableText(
                          text: bio,
                          maxLines: bioExpanded ? null : 2,
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.45,
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            bioExpanded ? '收起简介' : '展开简介',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              for (final type in MediaContentType.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      type == MediaContentType.videos
                          ? '视频${videosCount != null ? ' $videosCount' : ''}'
                          : '图片${imagesCount != null ? ' $imagesCount' : ''}',
                    ),
                    selected: mediaType == type,
                    onSelected: (_) => onSelectMediaType(type),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Divider(
          height: 1,
          thickness: 0.6,
          color: theme.colorScheme.outline.withValues(alpha: 0.4),
        ),
      ],
    );
  }
}

/// 供设置页等页面打开个人本地收藏/历史的便捷方法。
Future<void> pushWatchHistoryPage(
  BuildContext context, {
  void Function(String tagId)? onTagSelected,
}) {
  return Navigator.of(context).push(
    SakuraPageRoute<void>(
      builder: (_) => WatchHistoryPage(onTagSelected: onTagSelected),
    ),
  );
}

Future<void> pushFavoritesPage(
  BuildContext context, {
  void Function(String tagId)? onTagSelected,
}) {
  return Navigator.of(context).push(
    SakuraPageRoute<void>(
      builder: (_) => FavoritesPage(onTagSelected: onTagSelected),
    ),
  );
}

Future<void> pushFollowedAuthorsPage(
  BuildContext context, {
  void Function(String tagId)? onTagSelected,
}) {
  return Navigator.of(context).push(
    SakuraPageRoute<void>(
      builder: (_) => FollowedAuthorsPage(onTagSelected: onTagSelected),
    ),
  );
}

Future<void> pushAuthorVideosPage(
  BuildContext context, {
  required IwaraUser author,
  required IwaraSite site,
  void Function(String tagId)? onTagSelected,
}) {
  return Navigator.of(context).push(
    SakuraPageRoute<void>(
      builder: (_) => AuthorVideosPage(
        author: author,
        site: site,
        onTagSelected: onTagSelected,
      ),
    ),
  );
}

/// 确保未引用 `SettingsStore` 警告的辅助读取（供详情页或其它入口共用）。
IwaraSite currentSiteOf(BuildContext context) {
  return context.read<SettingsStore>().site;
}
