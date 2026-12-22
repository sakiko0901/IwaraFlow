import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/iwara_api_client.dart';
import 'package:iwara_flow/core/storage/settings_store.dart';
import 'package:iwara_flow/core/utils/format_utils.dart';
import 'package:iwara_flow/data/models/block_rule.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/models/video_source.dart';
import 'package:iwara_flow/data/services/auth_service.dart';
import 'package:iwara_flow/data/services/blocklist_service.dart';
import 'package:iwara_flow/data/services/download_manager.dart';
import 'package:iwara_flow/data/services/tag_dictionary_service.dart';
import 'package:iwara_flow/data/services/user_library_service.dart';
import 'package:iwara_flow/features/auth/login_page.dart';
import 'package:iwara_flow/features/library/library_pages.dart';
import 'package:iwara_flow/features/player/video_comments_controller.dart';
import 'package:iwara_flow/features/player/video_detail_controller.dart';
import 'package:iwara_flow/features/player/widgets/gesture_video_player.dart';
import 'package:iwara_flow/features/player/widgets/video_comments_view.dart';
import 'package:iwara_flow/features/settings/browser_verify_page.dart';
import 'package:iwara_flow/features/shared/widgets/cloudflare_recovery_card.dart';
import 'package:iwara_flow/features/shared/widgets/iwara_avatar.dart';
import 'package:iwara_flow/features/shared/widgets/linkified_text.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_page_route.dart';
import 'package:iwara_flow/features/shared/widgets/video_list_tile_card.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

class VideoDetailPage extends StatefulWidget {
  const VideoDetailPage({
    super.key,
    required this.video,
    required this.site,
    this.onTagSelected,
    this.initialTabIndex = 0,
  });

  final VideoItem video;
  final IwaraSite site;
  final void Function(String tagId)? onTagSelected;
  final int initialTabIndex;

  @override
  State<VideoDetailPage> createState() => _VideoDetailPageState();
}

class _VideoDetailPageState extends State<VideoDetailPage>
    with SingleTickerProviderStateMixin {
  late final VideoDetailController _controller;
  late final VideoCommentsController _commentsController;
  late final TabController _tabController;
  bool _detailsExpanded = false;
  bool _recordedWatch = false;
  bool? _likedOverride;
  int _likeDelta = 0;
  bool _likeBusy = false;

  AuthService? _tryReadAuth(BuildContext context) {
    try {
      return context.read<AuthService?>();
    } catch (_) {
      return null;
    }
  }

  Future<void> _toggleLike(BuildContext context, VideoItem video) async {
    final api = context.read<IwaraApiClient>();
    final messenger = ScaffoldMessenger.of(context);
    final auth = _tryReadAuth(context);
    if (auth == null || !auth.isLoggedIn) {
      final loggedIn = await openLogin(context);
      if (loggedIn != true || !mounted) return;
    }
    if (_likeBusy) return;
    final currentLiked = _likedOverride ?? video.liked;
    final nextLiked = !currentLiked;
    setState(() {
      _likeBusy = true;
      _likedOverride = nextLiked;
      _likeDelta += nextLiked ? 1 : -1;
    });
    try {
      if (nextLiked) {
        await api.likeVideo(video.id, site: widget.site);
      } else {
        await api.unlikeVideo(video.id, site: widget.site);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _likedOverride = currentLiked;
        _likeDelta -= nextLiked ? 1 : -1;
      });
      messenger.showSnackBar(
        const SnackBar(content: Text('点赞操作失败，请稍后重试')),
      );
    } finally {
      if (mounted) setState(() => _likeBusy = false);
    }
  }

  UserLibraryService? _tryReadLibrary(BuildContext context) {
    try {
      return context.read<UserLibraryService?>();
    } catch (_) {
      return null;
    }
  }

  UserLibraryService? _tryWatchLibrary(BuildContext context) {
    try {
      return context.watch<UserLibraryService?>();
    } catch (_) {
      return null;
    }
  }

  @override
  void initState() {
    super.initState();
    final apiClient = context.read<IwaraApiClient>();
    _tabController = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTabIndex.clamp(0, 1),
    );
    _commentsController = VideoCommentsController(
      videoId: widget.video.id,
      site: widget.site,
      apiClient: apiClient,
      initialCount: widget.video.numComments,
    )..loadInitial();

    _controller = VideoDetailController(
      initialVideo: widget.video,
      site: widget.site,
      apiClient: apiClient,
    );
    _controller.addListener(_onDetailUpdated);
    _controller.load();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _recordedWatch) return;
      _recordedWatch = true;
      _tryReadLibrary(context)?.recordWatch(widget.video, widget.site);
    });
  }

  void _onDetailUpdated() {
    _commentsController.syncInitialCount(_controller.video.numComments);
    if (mounted && !_controller.isLoading && _controller.errorMessage == null) {
      _tryReadLibrary(context)?.recordWatch(_controller.video, widget.site);
    }
  }

  @override
  void dispose() {
    _controller.removeListener(_onDetailUpdated);
    _controller.dispose();
    _commentsController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _openExternalUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openBrowserVerify() async {
    final verified = await Navigator.of(context).push<bool>(
      SakuraPageRoute<bool>(builder: (_) => const BrowserVerifyPage()),
    );
    if (verified == true && mounted) {
      await Future.wait(<Future<void>>[
        _controller.load(),
        _commentsController.loadInitial(),
      ]);
    }
  }

  void _showDownloadPicker(BuildContext context) {
    final sources = _controller.sources;
    if (sources.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前没有可下载的直链清晰度')),
      );
      return;
    }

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
              const ListTile(
                title: Text(
                  '选择下载清晰度',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text('支持后台暂停与断点续传'),
              ),
              ...sources.map(
                (VideoSource src) => ListTile(
                  leading: const Icon(Icons.download_rounded),
                  title: Text(src.name),
                  subtitle: Text(src.type ?? 'video/mp4'),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await context.read<DownloadManager>().enqueueVideo(
                          _controller.video,
                          src,
                          site: widget.site,
                        );
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('已加入下载队列（${src.name}）')),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _blockAuthor(BuildContext context, IwaraUser author) async {
    final value = author.username.trim().isNotEmpty
        ? author.username.trim()
        : author.displayName;
    if (value.isEmpty) return;
    await context.read<BlocklistService>().addRule(BlockRuleType.author, value);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已屏蔽作者：$value')),
    );
  }

  Future<void> _blockTag(BuildContext context, String tagId) async {
    await context.read<BlocklistService>().addRule(BlockRuleType.tag, tagId);
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已屏蔽标签：$tagId')),
    );
  }

  String _formatDetailDate(DateTime? dt) {
    if (dt == null) return '';
    return DateFormat('yyyy年M月d日 HH:mm').format(dt.toLocal());
  }

  @override
  Widget build(BuildContext context) {
    final settings = context.read<SettingsStore>();
    final dict = context.watch<TagDictionaryService>();
    final blocklist = context.watch<BlocklistService>();
    final library = _tryWatchLibrary(context);
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final playerHeight = size.width > size.height
        ? math.min(size.width * 9 / 16, size.height * 0.42)
        : size.width * 9 / 16;

    return MultiProvider(
      providers: [
        ChangeNotifierProvider<VideoDetailController>.value(value: _controller),
        ChangeNotifierProvider<VideoCommentsController>.value(
          value: _commentsController,
        ),
      ],
      child: Consumer2<VideoDetailController, VideoCommentsController>(
        builder: (context, controller, commentsController, _) {
          final video = controller.video;
          final visibleRelated =
              blocklist.filterVideos(controller.relatedVideos).visible;
          final commentCount = commentsController.totalCount > 0
              ? commentsController.totalCount
              : video.numComments;
          final commentTabLabel = commentCount > 0
              ? '评论 ${FormatUtils.formatCount(commentCount)}'
              : '评论';
          final videoWebUrl = '${widget.site.baseUrl}/video/${video.id}';

          return AnnotatedRegion<SystemUiOverlayStyle>(
            value: const SystemUiOverlayStyle(
              statusBarColor: Colors.black,
              statusBarIconBrightness: Brightness.light,
              statusBarBrightness: Brightness.dark,
            ),
            child: SakuraAmbientBackground(
              child: Scaffold(
                backgroundColor: Colors.transparent,
                body: Column(
                  children: <Widget>[
                    Container(
                      key: const ValueKey<String>('video_player_top_backdrop'),
                      width: double.infinity,
                      color: Colors.black,
                      child: SafeArea(
                        bottom: false,
                        child: SizedBox(
                          width: double.infinity,
                          height: playerHeight,
                          child: Stack(
                            children: <Widget>[
                              Positioned.fill(
                                child: _buildPlayerArea(
                                  context,
                                  controller,
                                  settings,
                                ),
                              ),
                              if (video.isExternalVideo ||
                                  controller.sources.isEmpty)
                                Positioned(
                                  top: 4,
                                  left: 4,
                                  child: IconButton(
                                    color: Colors.white,
                                    icon: const Icon(Icons.arrow_back_rounded),
                                    onPressed: () =>
                                        Navigator.of(context).pop(),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surface.withValues(alpha: 0.85),
                        border: Border(
                          bottom: BorderSide(
                            color: theme.colorScheme.outline
                                .withValues(alpha: 0.45),
                            width: 0.6,
                          ),
                        ),
                      ),
                      child: TabBar(
                        controller: _tabController,
                        isScrollable: true,
                        tabAlignment: TabAlignment.start,
                        dividerColor: Colors.transparent,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        labelPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                        ),
                        labelColor: theme.colorScheme.primary,
                        unselectedLabelColor:
                            theme.colorScheme.onSurfaceVariant,
                        indicatorColor: theme.colorScheme.primary,
                        indicatorSize: TabBarIndicatorSize.label,
                        labelStyle: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14.5,
                        ),
                        unselectedLabelStyle: const TextStyle(
                          fontWeight: FontWeight.w500,
                          fontSize: 14.5,
                        ),
                        tabs: <Tab>[
                          const Tab(height: 40, text: '简介'),
                          Tab(height: 40, text: commentTabLabel),
                        ],
                      ),
                    ),
                    Expanded(
                      child: SafeArea(
                        top: false,
                        child: TabBarView(
                          controller: _tabController,
                          children: <Widget>[
                            _buildIntroTab(
                              context,
                              controller: controller,
                              video: video,
                              visibleRelated: visibleRelated,
                              commentCount: commentCount,
                              videoWebUrl: videoWebUrl,
                              dict: dict,
                              library: library,
                              theme: theme,
                            ),
                            VideoCommentsView(
                              videoAuthorId: video.user?.id ?? '',
                              videoWebUrl: videoWebUrl,
                              mediaHeaders: controller.mediaHeaders,
                              onOpenBrowserVerify: _openBrowserVerify,
                              onOpenSettings: () => Navigator.of(context).pop(),
                              onUserTap: (user) => pushAuthorVideosPage(
                                context,
                                author: user,
                                site: widget.site,
                                onTagSelected: widget.onTagSelected,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildIntroTab(
    BuildContext context, {
    required VideoDetailController controller,
    required VideoItem video,
    required List<VideoItem> visibleRelated,
    required int commentCount,
    required String videoWebUrl,
    required TagDictionaryService dict,
    required UserLibraryService? library,
    required ThemeData theme,
  }) {
    if (controller.isLoading && controller.sources.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }
    if (controller.errorMessage != null &&
        controller.sources.isEmpty &&
        !video.isExternalVideo) {
      return CloudflareRecoveryCard(
        isCloudflare: controller.isCloudflareError,
        message: controller.errorMessage!,
        onRetry: controller.load,
        onOpenBrowserVerify: _openBrowserVerify,
        onOpenSettings: () => Navigator.of(context).pop(),
      );
    }

    final author = video.user;
    final authorKey = author == null
        ? ''
        : (author.id.trim().isNotEmpty
              ? author.id.trim()
              : author.username.trim());
    final isFollowing =
        authorKey.isNotEmpty && (library?.isFollowing(authorKey) ?? false);
    final isFavorite = library?.isFavorite(video.id) ?? false;
    final dateText = _formatDetailDate(video.createdAt);

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 24),
      children: <Widget>[
        if (author != null) ...<Widget>[
          _BiliAuthorRow(
            author: author,
            headers: controller.mediaHeaders,
            isFollowing: isFollowing,
            onAuthorTap: () {
              pushAuthorVideosPage(
                context,
                author: author,
                site: widget.site,
                onTagSelected: widget.onTagSelected,
              );
            },
            onFollowTap: () async {
              if (library == null) return;
              final messenger = ScaffoldMessenger.of(context);
              await library.toggleFollow(author, widget.site);
              final err = library.lastFollowSyncError;
              if (err != null && messenger.mounted) {
                messenger.showSnackBar(SnackBar(content: Text(err)));
              }
            },
            onFollowLongPress: () => showToggleBlockAuthorDialog(
              context,
              author: author,
              site: widget.site,
              blocklist: context.read<BlocklistService>(),
              library: library,
            ),
          ),
          const SizedBox(height: 12),
        ],
        InkWell(
          key: const ValueKey<String>('video_title_expand_toggle'),
          borderRadius: BorderRadius.circular(8),
          onTap: () => setState(() => _detailsExpanded = !_detailsExpanded),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        height: 1.32,
                      ),
                      children: [
                        if (video.isEcchi)
                          WidgetSpan(
                            alignment: PlaceholderAlignment.middle,
                            child: Container(
                              margin: const EdgeInsets.only(right: 6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: theme.colorScheme.primary.withValues(
                                  alpha: 0.14,
                                ),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                'R18',
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w700,
                                  color: theme.colorScheme.primary,
                                  height: 1.15,
                                ),
                              ),
                            ),
                          ),
                        TextSpan(text: video.displayTitle),
                      ],
                    ),
                    maxLines: _detailsExpanded ? 6 : 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedRotation(
                  turns: _detailsExpanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: Icon(
                    Icons.keyboard_arrow_down_rounded,
                    size: 24,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: <Widget>[
            _MetaIconText(
              icon: Icons.play_circle_outline_rounded,
              text: FormatUtils.formatCount(video.numViews),
            ),
            _MetaIconText(
              icon: Icons.chat_bubble_outline_rounded,
              text: FormatUtils.formatCount(commentCount),
            ),
            if (dateText.isNotEmpty)
              Text(
                dateText,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !_detailsExpanded
              ? const SizedBox(width: double.infinity)
              : Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.6),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      if ((video.body ?? '').trim().isNotEmpty)
                        LinkifiedSelectableText(
                          text: video.body!.trim(),
                          style: theme.textTheme.bodySmall?.copyWith(
                            height: 1.5,
                            color: theme.colorScheme.onSurface,
                          ),
                        )
                      else
                        Text(
                          '暂无视频简介',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      if (video.tags.isNotEmpty) ...<Widget>[
                        const SizedBox(height: 12),
                        Text(
                          '标签（点击搜同款，长按屏蔽）',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: video.tags.map((tag) {
                            final zh = dict.translate(tag.id);
                            final label =
                                zh != tag.id ? '$zh (${tag.id})' : tag.id;
                            return GestureDetector(
                              onLongPress: () => _blockTag(context, tag.id),
                              child: Material(
                                color: theme.colorScheme.onSurface.withValues(
                                  alpha: 0.06,
                                ),
                                shape: const StadiumBorder(),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () =>
                                      widget.onTagSelected?.call(tag.id),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    child: Text(
                                      '# $label',
                                      style: theme.textTheme.labelSmall
                                          ?.copyWith(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: theme.colorScheme.onSurface,
                                          ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Row(
                        children: <Widget>[
                          Text(
                            'ID: ${video.id}',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const Spacer(),
                          if (author != null)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 8),
                              ),
                              onPressed: () => _blockAuthor(context, author),
                              icon: const Icon(Icons.block_rounded, size: 15),
                              label: const Text('屏蔽作者'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 14),
        Row(
          children: <Widget>[
            Expanded(
              child: _BiliActionButton(
                icon: (_likedOverride ?? video.liked)
                    ? Icons.thumb_up_rounded
                    : Icons.thumb_up_outlined,
                active: _likedOverride ?? video.liked,
                label: (video.numLikes + _likeDelta) > 0
                    ? FormatUtils.formatCount(
                        math.max(0, video.numLikes + _likeDelta),
                      )
                    : '点赞',
                onTap: () => _toggleLike(context, video),
              ),
            ),
            Expanded(
              child: _BiliActionButton(
                icon: isFavorite
                    ? Icons.star_rounded
                    : Icons.star_outline_rounded,
                label: isFavorite ? '已收藏' : '收藏',
                active: isFavorite,
                onTap: () async {
                  if (library == null) return;
                  final saved = await library.toggleFavorite(video, widget.site);
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(saved ? '已添加到收藏夹' : '已取消收藏')),
                  );
                },
              ),
            ),
            Expanded(
              child: _BiliActionButton(
                icon: video.isExternalVideo
                    ? Icons.link_rounded
                    : Icons.download_rounded,
                label: video.isExternalVideo ? '外链' : '下载',
                onTap: () {
                  if (video.isExternalVideo) {
                    _openExternalUrl(video.embedUrl!);
                  } else {
                    _showDownloadPicker(context);
                  }
                },
              ),
            ),
            Expanded(
              child: _BiliActionButton(
                icon: Icons.chat_bubble_outline_rounded,
                label: commentCount > 0
                    ? FormatUtils.formatCount(commentCount)
                    : '评论',
                onTap: () => _tabController.animateTo(1),
              ),
            ),
            Expanded(
              child: _BiliActionButton(
                icon: Icons.open_in_new_rounded,
                label: '原站',
                onTap: () => _openExternalUrl(videoWebUrl),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Divider(
          height: 1,
          thickness: 0.6,
          color: theme.colorScheme.outline.withValues(alpha: 0.45),
        ),
        if (visibleRelated.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          Text(
            '相关推荐',
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 6),
          ...visibleRelated.map(
            (item) => VideoListTileCard(
              video: item,
              onAuthorTap: (item.user != null && item.user!.id.trim().isNotEmpty)
                  ? () => pushAuthorVideosPage(
                      context,
                      author: item.user!,
                      site: widget.site,
                      onTagSelected: widget.onTagSelected,
                    )
                  : null,
              onTap: () {
                Navigator.of(context).pushReplacement(
                  SakuraPageRoute<void>(
                    builder: (_) => VideoDetailPage(
                      video: item,
                      site: widget.site,
                      onTagSelected: widget.onTagSelected,
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPlayerArea(
    BuildContext context,
    VideoDetailController controller,
    SettingsStore settings,
  ) {
    final video = controller.video;
    if (video.isExternalVideo) {
      return Container(
        color: Colors.black,
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: <Widget>[
            const Icon(Icons.link_rounded, color: Colors.white70, size: 36),
            const SizedBox(height: 8),
            Text(
              '该视频为外链嵌入播放',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(color: Colors.white),
            ),
            const SizedBox(height: 10),
            FilledButton.icon(
              onPressed: () => _openExternalUrl(video.embedUrl!),
              icon: const Icon(Icons.open_in_new_rounded),
              label: const Text('在外部应用打开'),
            ),
          ],
        ),
      );
    }

    if (controller.sources.isEmpty) {
      return Container(
        color: Colors.black,
        child: Center(
          child: controller.isLoading
              ? const CircularProgressIndicator(color: Colors.white)
              : const Icon(
                  Icons.play_disabled_rounded,
                  color: Colors.white38,
                  size: 40,
                ),
        ),
      );
    }

    return GestureVideoPlayer(
      title: video.displayTitle,
      sources: controller.sources,
      mediaHeaders: controller.mediaHeaders,
      initialQuality: settings.defaultQuality,
      initialSpeed: settings.defaultPlaybackSpeed,
      onRequestFreshSources: controller.refreshSources,
      onBack: () => Navigator.of(context).pop(),
    );
  }
}

class _BiliAuthorRow extends StatelessWidget {
  const _BiliAuthorRow({
    required this.author,
    required this.headers,
    required this.isFollowing,
    required this.onAuthorTap,
    required this.onFollowTap,
    this.onFollowLongPress,
  });

  final IwaraUser author;
  final Map<String, String> headers;
  final bool isFollowing;
  final VoidCallback onAuthorTap;
  final VoidCallback onFollowTap;
  final VoidCallback? onFollowLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: <Widget>[
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onAuthorTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: <Widget>[
                  IwaraAvatar(
                    user: author,
                    radius: 19,
                    headers: headers,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          author.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        if (author.username.isNotEmpty)
                          Text(
                            '@${author.username}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        Tooltip(
          message: '点击关注，长按可屏蔽该 UP 主',
          child: Material(
            color: isFollowing
                ? theme.colorScheme.onSurface.withValues(alpha: 0.08)
                : theme.colorScheme.primary,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onFollowTap,
              onLongPress: onFollowLongPress,
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                child: Text(
                  isFollowing ? '已关注' : '+ 关注',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: isFollowing
                        ? theme.colorScheme.onSurfaceVariant
                        : theme.colorScheme.onPrimary,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MetaIconText extends StatelessWidget {
  const _MetaIconText({
    required this.icon,
    required this.text,
  });

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(icon, size: 14.5, color: color),
        const SizedBox(width: 3),
        Text(
          text,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(color: color),
        ),
      ],
    );
  }
}

class _BiliActionButton extends StatelessWidget {
  const _BiliActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = active
        ? theme.colorScheme.primary
        : theme.colorScheme.onSurfaceVariant;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(icon, size: 22, color: color),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: color,
                fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
