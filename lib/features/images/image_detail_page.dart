import 'dart:math' as math;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/exceptions.dart';
import 'package:iwara_flow/core/network/iwara_api_client.dart';
import 'package:iwara_flow/core/utils/format_utils.dart';
import 'package:iwara_flow/data/models/image_post.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/services/auth_service.dart';
import 'package:iwara_flow/data/services/blocklist_service.dart';
import 'package:iwara_flow/data/services/tag_dictionary_service.dart';
import 'package:iwara_flow/data/services/user_library_service.dart';
import 'package:iwara_flow/features/auth/login_page.dart';
import 'package:iwara_flow/features/library/library_pages.dart';
import 'package:iwara_flow/features/player/video_comments_controller.dart';
import 'package:iwara_flow/features/player/widgets/video_comments_view.dart';
import 'package:iwara_flow/features/settings/browser_verify_page.dart';
import 'package:iwara_flow/features/shared/widgets/cloudflare_recovery_card.dart';
import 'package:iwara_flow/features/shared/widgets/image_post_card.dart';
import 'package:iwara_flow/features/shared/widgets/iwara_avatar.dart';
import 'package:iwara_flow/features/shared/widgets/linkified_text.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_page_route.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

class ImageDetailPage extends StatefulWidget {
  const ImageDetailPage({
    super.key,
    required this.post,
    required this.site,
    required this.onTagSelected,
    this.onJumpToSettings,
  });
  final ImagePostItem post;
  final IwaraSite site;
  final ValueChanged<String> onTagSelected;
  final VoidCallback? onJumpToSettings;
  @override
  State<ImageDetailPage> createState() => _ImageDetailPageState();
}

class _ImageDetailPageState extends State<ImageDetailPage>
    with SingleTickerProviderStateMixin {
  late ImagePostItem _post = widget.post;
  late final VideoCommentsController _commentsController;
  late final TabController _tabController;
  final _token = CancelToken();
  List<ImagePostItem> _related = const <ImagePostItem>[];
  String? _error;
  bool _challenge = false, _loading = true;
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

  Future<void> _toggleLike(BuildContext context) async {
    final api = context.read<IwaraApiClient>();
    final messenger = ScaffoldMessenger.of(context);
    final auth = _tryReadAuth(context);
    if (auth == null || !auth.isLoggedIn) {
      final loggedIn = await openLogin(context);
      if (loggedIn != true || !mounted) return;
    }
    if (_likeBusy) return;
    final currentLiked = _likedOverride ?? _post.liked;
    final nextLiked = !currentLiked;
    setState(() {
      _likeBusy = true;
      _likedOverride = nextLiked;
      _likeDelta += nextLiked ? 1 : -1;
    });
    try {
      if (nextLiked) {
        await api.likeImage(_post.id, site: widget.site);
      } else {
        await api.unlikeImage(_post.id, site: widget.site);
      }
    } on CloudflareChallengeException catch (e) {
      if (!mounted) return;
      setState(() {
        _likedOverride = currentLiked;
        _likeDelta -= nextLiked ? 1 : -1;
      });
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on IwaraApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _likedOverride = currentLiked;
        _likeDelta -= nextLiked ? 1 : -1;
      });
      messenger.showSnackBar(SnackBar(content: Text('点赞操作失败：${e.message}')));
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

  @override
  void initState() {
    super.initState();
    final api = context.read<IwaraApiClient>();
    _tabController = TabController(length: 2, vsync: this);
    _commentsController = VideoCommentsController.forImage(
      imageId: widget.post.id,
      site: widget.site,
      apiClient: api,
      initialCount: widget.post.numComments,
    )..loadInitial();
    _load();
  }

  @override
  void dispose() {
    _token.cancel();
    _commentsController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _challenge = false;
      _error = null;
    });
    final api = context.read<IwaraApiClient>();
    try {
      final detail = await api.fetchImageDetail(
        widget.post.id,
        site: widget.site,
        cancelToken: _token,
      );
      if (!mounted) return;
      _post = detail;
      _likedOverride = null;
      _likeDelta = 0;
      _commentsController.syncInitialCount(detail.numComments);
      context.read<TagDictionaryService?>()?.registerObservedTags(detail.tags);
      try {
        final related = await api.fetchRelatedImages(
          widget.post.id,
          limit: 8,
          site: widget.site,
          cancelToken: _token,
        );
        if (mounted && !_token.isCancelled) {
          _related = related.results
              .where((item) => item.id != widget.post.id)
              .toList();
        }
      } catch (_) {
        /* Related recommendations are best-effort. */
      }
    } on CloudflareChallengeException catch (e) {
      _challenge = true;
      _error = e.message;
    } on IwaraApiException catch (e) {
      _error = e.message;
    } catch (_) {
      _error = '图片详情加载失败';
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _verify() async {
    final ok = await Navigator.push(
      context,
      SakuraPageRoute<bool>(builder: (_) => const BrowserVerifyPage()),
    );
    if (ok == true && mounted) {
      await Future.wait([_load(), _commentsController.loadInitial()]);
    }
  }

  Future<void> _original() async {
    try {
      if (await launchUrl(
        Uri.parse('${widget.site.baseUrl}/image/${widget.post.id}'),
        mode: LaunchMode.externalApplication,
      )) {
        return;
      }
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('无法打开原站')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final library = context.watch<UserLibraryService?>();
    final blocklist = context.watch<BlocklistService?>();
    final api = context.read<IwaraApiClient>();
    final author = _post.user;
    final dict = context.read<TagDictionaryService?>();
    final files = _post.files;
    final visibleRelated =
        blocklist?.filterImages(_related).visible ?? _related;
    final theme = Theme.of(context);
    final imageWebUrl = '${widget.site.baseUrl}/image/${widget.post.id}';

    return ChangeNotifierProvider<VideoCommentsController>.value(
      value: _commentsController,
      child: ListenableBuilder(
        listenable: _commentsController,
        builder: (context, _) {
          final commentCount = _commentsController.totalCount > 0
              ? _commentsController.totalCount
              : _post.numComments;
          final commentLabel = commentCount > 0
              ? '评论 ${FormatUtils.formatCount(commentCount)}'
              : '评论';
          return SakuraPage(
            header: [
              (
                height: kToolbarHeight,
                child: AppBar(
                  primary: false,
                  backgroundColor: Colors.transparent,
                  title: const Text('图片详情'),
                  actions: [
                    TextButton(onPressed: _original, child: const Text('原站打开')),
                  ],
                ),
              ),
              (
                height: 40,
                child: TabBar(
                  controller: _tabController,
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  dividerColor: Colors.transparent,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  labelPadding: const EdgeInsets.symmetric(horizontal: 14),
                  labelColor: theme.colorScheme.primary,
                  unselectedLabelColor: theme.colorScheme.onSurfaceVariant,
                  indicatorColor: theme.colorScheme.primary,
                  indicatorSize: TabBarIndicatorSize.label,
                  tabs: [
                    const Tab(height: 40, text: '详情'),
                    Tab(height: 40, text: commentLabel),
                  ],
                ),
              ),
            ],
            body: (insets) => TabBarView(
              controller: _tabController,
              children: [
                ListView(
                  padding: insets + const EdgeInsets.all(10),
                  children: [
                    if (author != null && author.id.isNotEmpty)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: IwaraAvatar(
                          user: author,
                          radius: 20,
                          site: widget.site,
                        ),
                        title: Text(
                          author.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          '@${author.username}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => pushAuthorVideosPage(
                          context,
                          author: author,
                          site: widget.site,
                          onTagSelected: widget.onTagSelected,
                        ),
                        trailing: library == null
                            ? null
                            : Tooltip(
                                message: '点击关注，长按可屏蔽该 UP 主',
                                child: FilledButton.tonal(
                                  onPressed: () async {
                                    final messenger = ScaffoldMessenger.of(
                                      context,
                                    );
                                    await library.toggleFollow(
                                      author,
                                      widget.site,
                                    );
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
                                          author: author,
                                          site: widget.site,
                                          blocklist: blocklist,
                                          library: library,
                                        ),
                                  child: Text(
                                    library.isFollowing(author.id)
                                        ? '已关注'
                                        : '+ 关注',
                                  ),
                                ),
                              ),
                      ),
                    Text(_post.displayTitle, style: theme.textTheme.titleLarge),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.remove_red_eye_outlined,
                              size: 14,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              FormatUtils.formatCount(_post.numViews),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.collections_outlined,
                              size: 14,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${_post.effectiveImageCount} 张',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: InkWell(
                            key: const ValueKey<String>('image_like_button'),
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _toggleLike(context),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    (_likedOverride ?? _post.liked)
                                        ? Icons.thumb_up_rounded
                                        : Icons.thumb_up_outlined,
                                    size: 22,
                                    color: (_likedOverride ?? _post.liked)
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    (_post.numLikes + _likeDelta) > 0
                                        ? FormatUtils.formatCount(
                                            math.max(
                                              0,
                                              _post.numLikes + _likeDelta,
                                            ),
                                          )
                                        : '点赞',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: (_likedOverride ?? _post.liked)
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme.onSurfaceVariant,
                                      fontWeight:
                                          (_likedOverride ?? _post.liked)
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => _tabController.animateTo(1),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.chat_bubble_outline_rounded,
                                    size: 22,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    commentCount > 0
                                        ? FormatUtils.formatCount(commentCount)
                                        : '评论',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(10),
                            onTap: _original,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.open_in_new_rounded,
                                    size: 22,
                                    color: theme.colorScheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '原站',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if ((_post.body ?? '').trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: LinkifiedSelectableText(text: _post.body!.trim()),
                      ),
                    if (_post.tags.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final tag in _post.tags)
                            ActionChip(
                              visualDensity: VisualDensity.compact,
                              label: Text(dict?.translate(tag.id) ?? tag.id),
                              onPressed: () {
                                Navigator.popUntil(
                                  context,
                                  (route) => route.isFirst,
                                );
                                widget.onTagSelected(tag.id);
                              },
                            ),
                        ],
                      ),
                    const SizedBox(height: 10),
                    if (_loading)
                      const LinearProgressIndicator()
                    else if (_error != null)
                      CloudflareRecoveryCard(
                        isCloudflare: _challenge,
                        message: _error!,
                        onRetry: _load,
                        onOpenBrowserVerify: _verify,
                        onOpenSettings: widget.onJumpToSettings ?? _original,
                      )
                    else if (files.isEmpty)
                      const Text('暂无可显示的图片'),
                    for (var i = 0; i < files.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: InkWell(
                          onTap: () => Navigator.push(
                            context,
                            SakuraPageRoute<void>(
                              builder: (_) => _Viewer(
                                files: files,
                                index: i,
                                site: widget.site,
                              ),
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: _Photo(file: files[i], site: widget.site),
                          ),
                        ),
                      ),
                    if (visibleRelated.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        '相关图片推荐',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 8),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 2,
                              mainAxisSpacing: 8,
                              crossAxisSpacing: 8,
                              childAspectRatio: 0.78,
                            ),
                        itemCount: visibleRelated.length,
                        itemBuilder: (context, index) {
                          final item = visibleRelated[index];
                          return ImagePostCard(
                            post: item,
                            onTap: () => Navigator.pushReplacement(
                              context,
                              SakuraPageRoute<void>(
                                builder: (_) => ImageDetailPage(
                                  post: item,
                                  site: widget.site,
                                  onTagSelected: widget.onTagSelected,
                                  onJumpToSettings: widget.onJumpToSettings,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ],
                ),
                Padding(
                  padding: EdgeInsets.only(top: insets.top),
                  child: VideoCommentsView(
                    videoAuthorId: author?.id ?? '',
                    videoWebUrl: imageWebUrl,
                    mediaHeaders: api.cachedMediaHeaders(site: widget.site),
                    onOpenBrowserVerify: _verify,
                    onOpenSettings: widget.onJumpToSettings ?? _original,
                    onUserTap: (user) => pushAuthorVideosPage(
                      context,
                      author: user,
                      site: widget.site,
                      onTagSelected: widget.onTagSelected,
                    ),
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

class _Photo extends StatelessWidget {
  const _Photo({required this.file, required this.site, this.original = false});
  final MediaFile file;
  final IwaraSite site;
  final bool original;
  @override
  Widget build(BuildContext context) => CachedNetworkImage(
    imageUrl: ImagePostItem.buildMediaImageUrl(
      file,
      variant: original ? 'original' : 'large',
    ),
    httpHeaders: context.read<IwaraApiClient>().cachedMediaHeaders(site: site),
    fit: BoxFit.contain,
    placeholder: (_, _) => const SizedBox(
      height: 180,
      child: Center(child: CircularProgressIndicator()),
    ),
    errorWidget: (_, _, _) => original
        ? const SizedBox(height: 120, child: Icon(Icons.broken_image_outlined))
        : _Photo(file: file, site: site, original: true),
  );
}

class _Viewer extends StatefulWidget {
  const _Viewer({required this.files, required this.index, required this.site});
  final List<MediaFile> files;
  final int index;
  final IwaraSite site;
  @override
  State<_Viewer> createState() => _ViewerState();
}

class _ViewerState extends State<_Viewer> {
  late int _index = widget.index;
  late final _pages = PageController(initialPage: _index);
  bool _original = false;
  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: Text('${_index + 1} / ${widget.files.length}'),
      actions: [
        Theme(
          data: ThemeData.dark(),
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('高清')),
              ButtonSegment(value: true, label: Text('原图')),
            ],
            selected: {_original},
            onSelectionChanged: (s) => setState(() => _original = s.first),
          ),
        ),
        const SizedBox(width: 8),
      ],
    ),
    body: PageView.builder(
      controller: _pages,
      itemCount: widget.files.length,
      onPageChanged: (i) => setState(() => _index = i),
      itemBuilder: (_, i) => InteractiveViewer(
        maxScale: 6,
        child: _Photo(
          file: widget.files[i],
          site: widget.site,
          original: _original,
        ),
      ),
    ),
  );
}
