import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iwara_flow/app.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/iwara_api_client.dart';
import 'package:iwara_flow/core/storage/app_database.dart';
import 'package:iwara_flow/core/storage/settings_store.dart';
import 'package:iwara_flow/core/theme/app_theme.dart';
import 'package:iwara_flow/data/models/app_release.dart';
import 'package:iwara_flow/data/models/video_source.dart';
import 'package:iwara_flow/data/services/app_update_service.dart';
import 'package:iwara_flow/features/update/update_dialog.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:iwara_flow/data/models/block_rule.dart';
import 'package:iwara_flow/data/models/comment.dart';
import 'package:iwara_flow/data/models/download_task.dart';
import 'package:iwara_flow/data/models/timeline_filter.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/services/blocklist_service.dart';
import 'package:iwara_flow/data/services/download_manager.dart';
import 'package:iwara_flow/data/services/tag_dictionary_service.dart';
import 'package:iwara_flow/data/services/user_library_service.dart';
import 'package:iwara_flow/features/library/library_pages.dart';
import 'package:iwara_flow/features/player/video_detail_page.dart';
import 'package:iwara_flow/features/player/widgets/gesture_video_player.dart';
import 'package:iwara_flow/features/rankings/rankings_controller.dart';
import 'package:iwara_flow/features/rankings/rankings_page.dart';
import 'package:iwara_flow/features/search/search_controller.dart';
import 'package:iwara_flow/features/search/search_page.dart';
import 'package:iwara_flow/features/search/widgets/tag_browser_sheet.dart';
import 'package:iwara_flow/features/settings/settings_page.dart';
import 'package:iwara_flow/features/shared/widgets/bilibili_filter_panel.dart';
import 'package:iwara_flow/features/shared/widgets/video_card.dart';
import 'package:iwara_flow/features/shared/widgets/video_list_tile_card.dart';
import 'package:iwara_flow/features/shell/widgets/sakura_navigation_drawer.dart';
import 'package:iwara_flow/data/models/image_post.dart';
import 'package:iwara_flow/features/images/image_gallery_page.dart';
import 'package:iwara_flow/features/images/image_detail_page.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:video_player_platform_interface/video_player_platform_interface.dart'
    as platform;

class _TestVideoPlatform extends platform.VideoPlayerPlatform {
  final seeks = <Duration>[];

  @override
  Future<void> init() async {}
  @override
  Future<int> createWithOptions(platform.VideoCreationOptions options) async =>
      1;
  @override
  Stream<platform.VideoEvent> videoEventsFor(int playerId) => Stream.value(
    platform.VideoEvent(
      eventType: platform.VideoEventType.initialized,
      duration: const Duration(seconds: 120),
      size: const Size(320, 180),
    ),
  );
  @override
  Widget buildViewWithOptions(platform.VideoViewOptions options) =>
      const ColoredBox(color: Colors.white);
  @override
  Future<void> play(int playerId) async {}
  @override
  Future<void> pause(int playerId) async {}
  @override
  Future<void> dispose(int playerId) async {}
  @override
  Future<void> setVolume(int playerId, double volume) async {}
  @override
  Future<void> setLooping(int playerId, bool looping) async {}
  @override
  Future<void> setPlaybackSpeed(int playerId, double speed) async {}
  @override
  Future<Duration> getPosition(int playerId) async =>
      seeks.lastOrNull ?? Duration.zero;
  @override
  Future<void> seekTo(int playerId, Duration position) async =>
      seeks.add(position);
}

class _MemDownloadStore implements DownloadTaskStore {
  @override
  Future<void> delete(String id) async {}

  @override
  Future<List<DownloadTask>> loadAll() async => const <DownloadTask>[];

  @override
  Future<void> upsert(DownloadTask task) async {}
}

class _MemBlockStore implements BlockRuleStore {
  @override
  Future<void> delete(String id) async {}

  @override
  Future<List<BlockRule>> loadAll() async => const <BlockRule>[];

  @override
  Future<void> upsert(BlockRule rule) async {}
}

class _MemSearchHistoryStore implements SearchHistoryStore {
  @override
  Future<void> clear() async {}

  @override
  Future<List<String>> loadAll({int limit = 20}) async => const <String>[];

  @override
  Future<void> record(String query) async {}
}

class _FakeBilibiliApiClient extends IwaraApiClient {
  _FakeBilibiliApiClient(SettingsStore settings)
    : super(settings: settings, dio: Dio());

  List<String> videoTags = [], imageTags = [];
  @override
  Future<PageResult<ImagePostItem>> fetchImages({
    int page = 0,
    int limit = 24,
    VideoSort sort = VideoSort.trending,
    ContentRating rating = ContentRating.all,
    List<String> tags = const [],
    String? date,
    String? userId,
    bool subscribed = false,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    imageTags = tags;
    return const PageResult(
      page: 0,
      limit: 24,
      count: 1,
      results: [
        ImagePostItem(id: 'photo', title: '花见', numImages: 2, rating: 'ecchi'),
      ],
    );
  }

  @override
  Future<ImagePostItem> fetchImageDetail(
    String imageId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async => ImagePostItem(
    id: imageId,
    title: '花见',
    body: '图集说明',
    user: const IwaraUser(id: 'painter', name: '绘师'),
  );

  final List<String?> fetchVideoDates = <String?>[];
  final List<ContentRating> fetchVideoRatings = <ContentRating>[];
  final List<VideoSort> fetchVideoSorts = <VideoSort>[];
  final List<String?> fetchVideoUserIds = <String?>[];
  final List<SearchSort> searchVideoSorts = <SearchSort>[];
  final List<TimelineFilter?> searchVideoTimelines = <TimelineFilter?>[];

  @override
  Future<PageResult<VideoItem>> fetchVideos({
    bool subscribed = false,
    int page = 0,
    int limit = 24,
    VideoSort sort = VideoSort.trending,
    ContentRating rating = ContentRating.all,
    List<String> tags = const <String>[],
    String? date,
    String? userId,
    String? excludeVideoId,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    videoTags = tags;
    fetchVideoDates.add(date);
    fetchVideoRatings.add(rating);
    fetchVideoSorts.add(sort);
    fetchVideoUserIds.add(userId);
    return PageResult<VideoItem>(
      page: 0,
      limit: 24,
      count: 1,
      results: <VideoItem>[
        VideoItem(
          id: 'vid_${date ?? 'all'}',
          title: 'Archive ${date ?? 'all'} MMD',
          numViews: 12000,
          numComments: 8,
          createdAt: DateTime.utc(2024, 5, 20),
          user: const IwaraUser(id: 'u_up', name: 'CreatorUP', username: 'cup'),
          tags: const <TagItem>[TagItem(id: '60fps', type: 'general')],
        ),
      ],
    );
  }

  @override
  Future<PageResult<VideoItem>> searchVideos({
    required String query,
    int page = 0,
    int limit = 24,
    SearchSort sort = SearchSort.relevance,
    List<String> tags = const <String>[],
    ContentRating rating = ContentRating.all,
    TimelineFilter? timeline,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    searchVideoSorts.add(sort);
    searchVideoTimelines.add(timeline);
    if (query.trim().isEmpty) {
      final results = sort == SearchSort.likes
          ? <VideoItem>[
              VideoItem(
                id: 'r_hot_likes',
                title: 'High Likes Heat Top',
                numViews: 10000,
                numLikes: 2000,
                numComments: 100,
                createdAt: DateTime.utc(2026, 12, 16),
                user: const IwaraUser(
                  id: 'u_up',
                  name: 'CreatorUP',
                  username: 'cup',
                ),
              ),
            ]
          : <VideoItem>[
              VideoItem(
                id: 'r_views',
                title: 'Top Views Video',
                numViews: 30000,
                numLikes: 100,
                numComments: 10,
                createdAt: DateTime.utc(2026, 12, 16),
                user: const IwaraUser(
                  id: 'u_views',
                  name: 'ViewsAuthor',
                  username: 'vauth',
                ),
              ),
            ];
      return PageResult<VideoItem>(
        page: page,
        limit: limit,
        count: results.length,
        results: results,
      );
    }
    return PageResult<VideoItem>(
      page: 0,
      limit: 24,
      count: 1,
      results: <VideoItem>[
        VideoItem(
          id: 's_1',
          title: 'Firefly Special Dance',
          numViews: 25000,
          numComments: 3,
          createdAt: DateTime.utc(2023, 8, 12),
          user: const IwaraUser(id: 'u_up', name: 'CreatorUP', username: 'cup'),
        ),
      ],
    );
  }

  @override
  Future<PageResult<TagItem>> fetchTags({
    String filter = '',
    int page = 0,
    int limit = 20,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    return const PageResult<TagItem>(
      page: 0,
      limit: 20,
      count: 0,
      results: <TagItem>[],
    );
  }

  @override
  Future<VideoItem> fetchVideoDetail(
    String videoId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    return VideoItem(
      id: videoId,
      title: 'External Showcase Video',
      embedUrl: 'https://youtu.be/dQw4w9WgXcQ',
      body: 'Video description here.',
      numViews: 8800,
      numLikes: 450,
      numComments: 2,
      createdAt: DateTime.utc(2025, 4, 25),
      user: const IwaraUser(id: 'u_up', name: 'CreatorUP', username: 'cup'),
      tags: const <TagItem>[TagItem(id: 'mmd', type: 'general')],
    );
  }

  @override
  Future<PageResult<VideoItem>> fetchRelatedVideos(
    String videoId, {
    int page = 0,
    int limit = 12,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    return const PageResult<VideoItem>(
      page: 0,
      limit: 12,
      count: 1,
      results: <VideoItem>[
        VideoItem(
          id: 'rel_1',
          title: 'Related Video Title',
          numViews: 3200,
          user: IwaraUser(id: 'u_rel', name: 'RelatedAuthor'),
        ),
      ],
    );
  }

  @override
  Future<PageResult<CommentItem>> fetchVideoComments(
    String videoId, {
    String? parentId,
    int page = 0,
    int limit = 20,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    if (parentId == 'c_top_1') {
      return PageResult<CommentItem>(
        page: 0,
        limit: 20,
        count: 3,
        results: <CommentItem>[
          CommentItem(
            id: 'c_reply_1',
            body: 'Thanks for watching!',
            parentId: 'c_top_1',
            createdAt: DateTime.now().subtract(const Duration(minutes: 10)),
            user: const IwaraUser(
              id: 'u_up',
              name: 'CreatorUP',
              username: 'cup',
            ),
          ),
          CommentItem(
            id: 'c_reply_2',
            body: 'Second reply preview!',
            parentId: 'c_top_1',
            createdAt: DateTime.now().subtract(const Duration(minutes: 6)),
            user: const IwaraUser(
              id: 'u_viewer_2',
              name: 'ViewerB',
              username: 'vb',
            ),
          ),
          CommentItem(
            id: 'c_reply_3',
            body: 'Third reply hidden until expand!',
            parentId: 'c_top_1',
            createdAt: DateTime.now().subtract(const Duration(minutes: 2)),
            user: const IwaraUser(
              id: 'u_viewer_3',
              name: 'ViewerC',
              username: 'vc',
            ),
          ),
        ],
      );
    }

    return PageResult<CommentItem>(
      page: 0,
      limit: 20,
      count: 2,
      results: <CommentItem>[
        CommentItem(
          id: 'c_top_1',
          body: 'Awesome camera work!',
          numReplies: 3,
          createdAt: DateTime.now().subtract(const Duration(hours: 2)),
          user: const IwaraUser(
            id: 'u_viewer',
            name: 'ViewerA',
            username: 'va',
          ),
        ),
        CommentItem(
          id: 'c_top_2',
          body: 'Uploader comment pinned feeling',
          numReplies: 0,
          createdAt: DateTime.now().subtract(const Duration(hours: 1)),
          user: const IwaraUser(id: 'u_up', name: 'CreatorUP', username: 'cup'),
        ),
      ],
    );
  }
}

void main() {
  test('a fresh install uses light theme and saved modes persist', () async {
    SharedPreferences.setMockInitialValues({});
    final settings = await SettingsStore.create();
    expect(settings.themeMode, ThemeMode.light);
    for (final mode in [ThemeMode.dark, ThemeMode.system, ThemeMode.light]) {
      await settings.setThemeMode(mode);
      expect((await SettingsStore.create()).themeMode, mode);
    }
  });

  testWidgets(
    'SearchPage supports year timeline browsing and Bilibili dropdown filter panel',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      late SettingsStore settings;
      late _FakeBilibiliApiClient apiClient;
      late TagDictionaryService dict;
      late BlocklistService blocklist;
      late _MemSearchHistoryStore historyStore;

      await tester.runAsync(() async {
        final tempDir = await Directory.systemTemp.createTemp(
          'iwara_bili_search_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        settings = await SettingsStore.create();
        apiClient = _FakeBilibiliApiClient(settings);
        dict = TagDictionaryService(
          settings: settings,
          assetLoader: () async =>
              File('assets/data/tags_zh_en.json').readAsStringSync(),
          cacheDirectoryProvider: () async => tempDir,
        );
        blocklist = BlocklistService(_MemBlockStore());
        historyStore = _MemSearchHistoryStore();
        await dict.init();
        await blocklist.init();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsStore>.value(value: settings),
            Provider<IwaraApiClient>.value(value: apiClient),
            ChangeNotifierProvider<TagDictionaryService>.value(value: dict),
            ChangeNotifierProvider<BlocklistService>.value(value: blocklist),
            ChangeNotifierProvider<IwaraSearchController>(
              create: (_) => IwaraSearchController(
                apiClient: apiClient,
                settings: settings,
                tagDictionary: dict,
                blocklist: blocklist,
                historyStore: historyStore,
              ),
            ),
          ],
          child: MaterialApp(home: SearchPage(onJumpToSettings: () {})),
        ),
      );
      await tester.pumpAndSettle();

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      expect(find.text('热门标签'), findsOneWidget);
      expect(find.text('搜索发现'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.refresh_rounded), findsNothing);
      await tester.tap(find.byIcon(Icons.visibility_off_outlined));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完整标签库 >'));
      await tester.pumpAndSettle();
      expect(find.byType(TagBrowserSheet), findsOneWidget);
      expect(find.text('genshin_impact'), findsOneWidget);
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.descendant(
          of: find.byType(TagBrowserSheet),
          matching: find.byType(TextField),
        ),
        'hatsune miku',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      await tester.tap(find.text('hatsune_miku'));
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(find.byType(TagBrowserSheet), findsNothing);
      expect(find.text('# 初音未来 (hatsune_miku)'), findsOneWidget);
      await tester.tap(find.byTooltip('清空'));
      await tester.pumpAndSettle();

      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      await tester.pumpAndSettle();
      // 1. 搜索首页展示时间线按年份浏览
      expect(find.text('时间线 · 按年份浏览'), findsOneWidget);
      await tester.tap(find.text('2024'));
      await tester.pumpAndSettle();

      expect(apiClient.fetchVideoDates.last, '2024');
      expect(find.text('Archive 2024 MMD'), findsOneWidget);
      // 搜索结果页不再外部展示年份栏
      expect(find.text('2025'), findsNothing);

      // 2. 打开仿 B 站漏斗下拉筛选面板并切换年份与内容分级
      await tester.tap(
        find.byKey(const ValueKey<String>('bilibili_filter_funnel_button')),
      );
      await tester.pumpAndSettle();

      expect(find.text('排序方式'), findsOneWidget);
      expect(find.text('发布时间'), findsOneWidget);
      expect(find.text('内容分级'), findsOneWidget);

      await tester.tap(find.text('2023年'));
      await tester.pumpAndSettle();
      expect(apiClient.fetchVideoDates.last, '2023');

      await tester.ensureVisible(find.text('R18'));
      await tester.tap(find.text('R18'));
      await tester.pumpAndSettle();
      expect(apiClient.fetchVideoRatings.last, ContentRating.ecchi);

      // 3. 点击半透明遮罩关闭筛选面板（在遮罩底部空白区域点击，避免点到面板主体）
      final scrimRect = tester.getRect(
        find.byKey(const ValueKey<String>('bilibili_filter_scrim')),
      );
      await tester.tapAt(Offset(scrimRect.center.dx, scrimRect.bottom - 12));
      await tester.pumpAndSettle();
      expect(find.text('排序方式'), findsNothing);
      // 关闭面板后不再在结果页外部渲染「分级: R18」
      expect(find.text('分级: R18'), findsNothing);

      // 4. 关键词搜索并在横排卡片中渲染关键词高亮 RichText
      await tester.enterText(find.byType(TextField).first, 'Firefly');
      await tester.tap(find.text('搜索'));
      await tester.pumpAndSettle();

      expect(
        find.text('Firefly Special Dance', findRichText: true),
        findsOneWidget,
      );
      await tester.tap(find.text('标签'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('firefly'));
      await tester.pumpAndSettle();
      expect(find.text('# 流萤 (firefly)'), findsOneWidget);
      expect(apiClient.fetchVideoDates.last, isNull);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).controller!.text,
        isEmpty,
      );
    },
  );

  testWidgets(
    'two-column feed cards fit narrow and wide layouts with both themes',
    (tester) async {
      var tapped = false;
      for (final width in [140.0, 183.0, 380.0]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: width == 183 ? AppTheme.dark() : AppTheme.light(),
            home: Scaffold(
              body: Center(
                child: SizedBox(
                  width: width,
                  height: width * 10 / 16 + 64,
                  child: VideoCard(
                    video: VideoItem(
                      id: 'narrow',
                      title:
                          'Long video title for testing a two line ellipsis on small screens',
                      numViews: 99999999,
                      numLikes: 650,
                      numComments: 12345,
                      rating: 'ecchi',
                      embedUrl: 'https://example.org',
                      createdAt: DateTime.utc(2024, 8, 9),
                      user: const IwaraUser(
                        id: 'long',
                        name: 'Long Author Name',
                      ),
                    ),
                    onTap: () {},
                    onMorePressed: () => tapped = true,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('650赞'), findsOneWidget);
        expect(find.text('1.2万'), findsOneWidget);
        expect(find.byType(BackdropFilter), findsNothing);
      }
      await tester.tap(find.byIcon(Icons.more_vert_rounded));
      expect(tapped, isTrue);
    },
  );

  testWidgets(
    'VideoDetailPage uses Bilibili layout: collapsible chevron details, follow/favorite, and inline comment reply previews',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      late SettingsStore settings;
      late _FakeBilibiliApiClient apiClient;
      late TagDictionaryService dict;
      late BlocklistService blocklist;
      late DownloadManager downloadManager;
      late UserLibraryService library;

      await tester.runAsync(() async {
        final tempDir = await Directory.systemTemp.createTemp(
          'iwara_bili_detail_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        settings = await SettingsStore.create();
        apiClient = _FakeBilibiliApiClient(settings);
        dict = TagDictionaryService(
          settings: settings,
          assetLoader: () async =>
              File('assets/data/tags_zh_en.json').readAsStringSync(),
          cacheDirectoryProvider: () async => tempDir,
        );
        blocklist = BlocklistService(_MemBlockStore());
        downloadManager = DownloadManager(
          store: _MemDownloadStore(),
          settings: settings,
          apiClient: apiClient,
          downloadsDirectoryProvider: () async => tempDir,
        );
        library = UserLibraryService(InMemoryUserLibraryStore());
        await dict.init();
        await blocklist.init();
        await downloadManager.init();
        await library.init();
      });

      const initialVideo = VideoItem(
        id: 'ext_1',
        title: 'External Showcase Video',
        embedUrl: 'https://youtu.be/dQw4w9WgXcQ',
        numComments: 2,
        user: IwaraUser(id: 'u_up', name: 'CreatorUP', username: 'cup'),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsStore>.value(value: settings),
            Provider<IwaraApiClient>.value(value: apiClient),
            ChangeNotifierProvider<TagDictionaryService>.value(value: dict),
            ChangeNotifierProvider<BlocklistService>.value(value: blocklist),
            ChangeNotifierProvider<DownloadManager>.value(
              value: downloadManager,
            ),
            ChangeNotifierProvider<UserLibraryService>.value(value: library),
          ],
          child: const MaterialApp(
            home: VideoDetailPage(video: initialVideo, site: IwaraSite.main),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 播放器顶部状态栏与安全区背景为纯黑 + 浅色状态栏图标
      final statusBarRegion = tester
          .widget<AnnotatedRegion<SystemUiOverlayStyle>>(
            find
                .ancestor(
                  of: find.byKey(
                    const ValueKey<String>('video_player_top_backdrop'),
                  ),
                  matching: find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
                )
                .first,
          );
      expect(statusBarRegion.value.statusBarColor, Colors.black);
      expect(statusBarRegion.value.statusBarIconBrightness, Brightness.light);
      final topBackdrop = tester.widget<Container>(
        find.byKey(const ValueKey<String>('video_player_top_backdrop')),
      );
      expect(topBackdrop.color, Colors.black);

      // 初始状态：标题、+ 关注、收藏、相关推荐可见；简介和详细标签默认收起
      expect(find.text('简介'), findsOneWidget);
      expect(find.text('评论 2'), findsOneWidget);
      expect(find.text('+ 关注'), findsOneWidget);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('Video description here.'), findsNothing);
      expect(find.text('Related Video Title'), findsOneWidget);

      // 点击标题右侧倒三角展开简介与详细标签
      await tester.tap(
        find.byKey(const ValueKey<String>('video_title_expand_toggle')),
      );
      await tester.pumpAndSettle();
      expect(find.text('Video description here.'), findsOneWidget);

      // 关注与收藏交互
      await tester.tap(find.text('+ 关注'));
      await tester.pumpAndSettle();
      expect(find.text('已关注'), findsOneWidget);

      await tester.ensureVisible(find.text('收藏'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏'));
      await tester.pumpAndSettle();
      expect(find.text('已收藏'), findsOneWidget);

      // 切换到评论 Tab：初始展示前 2 条楼中楼预览及「共 3 条回复」入口
      await tester.tap(find.text('评论 2'));
      await tester.pumpAndSettle();

      expect(find.text('全部评论 (2)'), findsOneWidget);
      expect(find.text('Awesome camera work!'), findsOneWidget);
      expect(find.text('Uploader comment pinned feeling'), findsOneWidget);
      expect(find.textContaining('Thanks for watching!'), findsOneWidget);
      expect(find.textContaining('Second reply preview!'), findsOneWidget);
      expect(
        find.textContaining('Third reply hidden until expand!'),
        findsNothing,
      );
      expect(find.text('共 3 条回复'), findsOneWidget);

      // 点击展开剩余回复
      await tester.tap(find.text('共 3 条回复'));
      await tester.pumpAndSettle();

      expect(find.text('Third reply hidden until expand!'), findsOneWidget);
      expect(find.text('收起回复'), findsOneWidget);
    },
  );

  testWidgets(
    'DiscoverPage menu opens collapsible sections, filters videos and opens gallery at 320px',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      late SettingsStore settings;
      late _FakeBilibiliApiClient apiClient;
      late TagDictionaryService dict;
      late BlocklistService blocklist;
      late DownloadManager downloadManager;
      late _MemSearchHistoryStore historyStore;
      late UserLibraryService library;

      await tester.runAsync(() async {
        final tempDir = await Directory.systemTemp.createTemp(
          'iwara_drawer_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        settings = await SettingsStore.create();
        apiClient = _FakeBilibiliApiClient(settings);
        dict = TagDictionaryService(
          settings: settings,
          assetLoader: () async =>
              File('assets/data/tags_zh_en.json').readAsStringSync(),
          cacheDirectoryProvider: () async => tempDir,
        );
        blocklist = BlocklistService(_MemBlockStore());
        downloadManager = DownloadManager(
          store: _MemDownloadStore(),
          settings: settings,
          apiClient: apiClient,
          downloadsDirectoryProvider: () async => tempDir,
        );
        historyStore = _MemSearchHistoryStore();
        library = UserLibraryService(InMemoryUserLibraryStore());
        await dict.init();
        await blocklist.init();
        await downloadManager.init();
        await library.init();
      });

      await tester.pumpWidget(
        IwaraFlowApp(
          settingsStore: settings,
          apiClient: apiClient,
          tagDictionary: dict,
          blocklist: blocklist,
          downloadManager: downloadManager,
          searchHistoryStore: historyStore,
          userLibrary: library,
        ),
      );
      await tester.pumpAndSettle();

      await tester.binding.setSurfaceSize(const Size(320, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpAndSettle();
      final trigger = find.byKey(const ValueKey('discover_drawer_trigger'));
      expect(
        find.descendant(of: trigger, matching: find.byIcon(Icons.menu_rounded)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.local_florist_rounded), findsNothing);
      await tester.tap(
        find.byKey(const ValueKey<String>('discover_drawer_trigger')),
      );
      await tester.pumpAndSettle();

      expect(find.byType(SakuraNavigationDrawer), findsOneWidget);
      expect(find.text('历史记录'), findsOneWidget);
      expect(find.text('收藏夹'), findsOneWidget);
      expect(find.text('关注的 UP'), findsOneWidget);
      expect(find.text('设置与隐私'), findsOneWidget);

      expect(find.text('登录 Iwara'), findsOneWidget);
      await tester.tap(find.text('登录 Iwara'));
      await tester.pumpAndSettle();
      expect(find.text('通过内置网页登录'), findsOneWidget);
      expect(find.byType(TextField), findsNWidgets(2));
      await tester.tap(find.text('登录'));
      await tester.pumpAndSettle();
      expect(find.text('请输入邮箱或用户名和密码'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      final drawer = find.byType(SakuraNavigationDrawer);
      final drawerVideo = find.descendant(
        of: drawer,
        matching: find.text('视频'),
      );
      final drawerImage = find.descendant(
        of: drawer,
        matching: find.text('图片'),
      );
      expect(drawerVideo, findsOneWidget);
      expect(drawerImage, findsOneWidget);
      const labels = [
        'AI 生成',
        'Blender',
        'HMV',
        'Honey Select',
        '恋活',
        'MikuMikuDance',
        'Source Filmmaker',
        '未分类',
        '虚拟伴侣',
      ];
      // 默认均为折叠状态
      for (final name in labels) {
        expect(find.text(name), findsNothing);
      }
      await tester.tap(drawerVideo);
      await tester.pumpAndSettle();
      for (final name in labels) {
        expect(
          find.descendant(of: drawer, matching: find.text(name)),
          findsOneWidget,
        );
      }
      await tester.tap(drawerVideo);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('video_blender')), findsNothing);
      await tester.tap(drawerImage);
      await tester.pumpAndSettle();
      for (final name in labels) {
        expect(
          find.descendant(of: drawer, matching: find.text(name)),
          findsOneWidget,
        );
      }
      await tester.tap(drawerImage);
      await tester.pumpAndSettle();
      expect(find.text('Blender'), findsNothing);
      await tester.tap(drawerVideo);
      await tester.pumpAndSettle();
      final video = find.byKey(const ValueKey('video_blender'));
      await tester.ensureVisible(video);
      await tester.pumpAndSettle();
      await tester.tap(video);
      await tester.pumpAndSettle();
      expect(find.text('分区: Blender'), findsOneWidget);
      expect(apiClient.videoTags, ['blender']);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.tap(drawerImage);
      await tester.pumpAndSettle();
      final image = find.byKey(const ValueKey('image_hmv'));
      await tester.scrollUntilVisible(
        image,
        180,
        scrollable: find
            .descendant(
              of: find.byType(SakuraNavigationDrawer),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(image);
      await tester.pumpAndSettle();
      expect(find.byType(ImageGalleryPage), findsOneWidget);
      expect(find.text('图片 · HMV'), findsOneWidget);
      expect(apiClient.imageTags, ['hmv']);
      expect(find.text('2 图'), findsOneWidget);
      expect(find.text('R18'), findsOneWidget);
      await tester.tap(find.text('花见'));
      await tester.pumpAndSettle();
      expect(find.byType(ImageDetailPage), findsOneWidget);
      expect(find.text('图集说明', findRichText: true), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      await tester.tap(find.text('收藏夹'));
      await tester.pumpAndSettle();
      expect(find.text('暂无收藏视频'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();

      // 从侧边栏进入「设置与隐私」页面再返回
      await tester.tap(
        find.byKey(const ValueKey<String>('discover_drawer_trigger')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('设置与隐私'));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsOneWidget);
      expect(find.text('网络与数据源'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.arrow_back_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(SettingsPage), findsNothing);

      // 底栏 Tab 过渡动画切换后无残影与错误
      await tester.tap(find.text('搜索'));
      await tester.pumpAndSettle();
      expect(find.text('热门标签'), findsOneWidget);

      await tester.tap(find.text('榜单'));
      await tester.pumpAndSettle();
      expect(find.text('排行榜'), findsOneWidget);
      expect(find.text('日榜'), findsOneWidget);
      expect(find.text('周榜'), findsOneWidget);
      expect(find.text('月榜'), findsOneWidget);
      expect(find.text('综合热度'), findsOneWidget);
      expect(find.text('播放量'), findsOneWidget);
      expect(find.text('高赞榜'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Discover VideoCard author tap and action menu open AuthorVideosPage with sort and year filters',
    (WidgetTester tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 915);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);

      SharedPreferences.setMockInitialValues(<String, Object>{});
      late SettingsStore settings;
      late _FakeBilibiliApiClient apiClient;
      late TagDictionaryService dict;
      late BlocklistService blocklist;
      late DownloadManager downloadManager;
      late _MemSearchHistoryStore historyStore;
      late UserLibraryService library;

      await tester.runAsync(() async {
        final tempDir = await Directory.systemTemp.createTemp(
          'iwara_author_discover_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        settings = await SettingsStore.create();
        apiClient = _FakeBilibiliApiClient(settings);
        dict = TagDictionaryService(
          settings: settings,
          assetLoader: () async =>
              File('assets/data/tags_zh_en.json').readAsStringSync(),
          cacheDirectoryProvider: () async => tempDir,
        );
        blocklist = BlocklistService(_MemBlockStore());
        downloadManager = DownloadManager(
          store: _MemDownloadStore(),
          settings: settings,
          apiClient: apiClient,
          downloadsDirectoryProvider: () async => tempDir,
        );
        historyStore = _MemSearchHistoryStore();
        library = UserLibraryService(InMemoryUserLibraryStore());
        await dict.init();
        await blocklist.init();
        await downloadManager.init();
        await library.init();
      });

      await tester.pumpWidget(
        IwaraFlowApp(
          settingsStore: settings,
          apiClient: apiClient,
          tagDictionary: dict,
          blocklist: blocklist,
          downloadManager: downloadManager,
          searchHistoryStore: historyStore,
          userLibrary: library,
        ),
      );
      await tester.pumpAndSettle();

      // 默认发现页不渲染冗余的「全年龄 / 年份时间线 / 换一批推荐」常驻行
      expect(find.text('全年龄'), findsNothing);
      expect(find.text('年份时间线'), findsNothing);
      expect(find.text('换一批推荐'), findsNothing);

      // 通过筛选面板选择「全年龄」后请求生效，但不占用外部显示空间
      await tester.tap(
        find.byKey(const ValueKey<String>('bilibili_filter_funnel_button')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('全年龄'));
      await tester.pumpAndSettle();
      expect(apiClient.fetchVideoRatings.last, ContentRating.general);
      expect(find.text('分级: 全年龄'), findsNothing);

      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // 点击发现页卡片作者名称进入 AuthorVideosPage
      final authorTextOnCard = find.descendant(
        of: find.byType(VideoCard),
        matching: find.text('CreatorUP'),
      );
      await tester.tap(authorTextOnCard);
      await tester.pumpAndSettle();

      expect(find.byType(AuthorVideosPage), findsOneWidget);
      expect(apiClient.fetchVideoUserIds.last, 'u_up');
      expect(apiClient.fetchVideoSorts.last, VideoSort.date);
      expect(find.text('@cup · 共 1 作品'), findsOneWidget);

      // 切换排序为「高赞」
      await tester.tap(
        find.descendant(
          of: find.byType(AuthorVideosPage),
          matching: find.text('高赞'),
        ),
      );
      await tester.pumpAndSettle();
      expect(apiClient.fetchVideoUserIds.last, 'u_up');
      expect(apiClient.fetchVideoSorts.last, VideoSort.likes);

      // 打开综合筛选面板：有排序方式与发布时间，但不展示内容分级
      await tester.tap(
        find.descendant(
          of: find.byType(AuthorVideosPage),
          matching: find.byKey(
            const ValueKey<String>('bilibili_filter_funnel_button'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BilibiliFilterPanel<VideoSort>), findsOneWidget);
      expect(find.text('排序方式'), findsOneWidget);
      expect(find.text('发布时间'), findsOneWidget);
      expect(find.text('内容分级'), findsNothing);

      // 通过漏斗面板选择 2024 年
      await tester.tap(find.text('2024年'));
      await tester.pumpAndSettle();
      expect(apiClient.fetchVideoUserIds.last, 'u_up');
      expect(apiClient.fetchVideoSorts.last, VideoSort.likes);
      expect(apiClient.fetchVideoDates.last, '2024');

      // 关闭筛选面板并测试长按关注按钮屏蔽/取消屏蔽 UP 主
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();
      await tester.longPress(
        find.byKey(const ValueKey<String>('author_follow_block_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('屏蔽该 UP 主'), findsOneWidget);
      await tester.tap(find.text('确认屏蔽'));
      await tester.pumpAndSettle();
      expect(blocklist.rules, hasLength(1));
      expect(find.text('已屏蔽'), findsOneWidget);

      await tester.longPress(
        find.byKey(const ValueKey<String>('author_follow_block_button')),
      );
      await tester.pumpAndSettle();
      expect(find.text('取消屏蔽该 UP 主'), findsOneWidget);
      await tester.tap(find.text('取消屏蔽'));
      await tester.pumpAndSettle();
      expect(blocklist.rules, isEmpty);

      await tester.tap(
        find.descendant(
          of: find.byType(AuthorVideosPage),
          matching: find.byIcon(Icons.arrow_back_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(AuthorVideosPage), findsNothing);

      // 点击更多菜单 ->「查看作者全部作品：CreatorUP」
      await tester.tap(
        find.descendant(
          of: find.byType(VideoCard),
          matching: find.byIcon(Icons.more_vert_rounded),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('查看作者全部作品：CreatorUP'), findsOneWidget);
      await tester.tap(find.text('查看作者全部作品：CreatorUP'));
      await tester.pumpAndSettle();

      expect(find.byType(AuthorVideosPage), findsOneWidget);
      expect(apiClient.fetchVideoUserIds.last, 'u_up');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Search result VideoListTileCard author tap and action menu open AuthorVideosPage',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      late SettingsStore settings;
      late _FakeBilibiliApiClient apiClient;
      late TagDictionaryService dict;
      late BlocklistService blocklist;
      late UserLibraryService library;
      late _MemSearchHistoryStore historyStore;

      await tester.runAsync(() async {
        final tempDir = await Directory.systemTemp.createTemp(
          'iwara_author_search_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        settings = await SettingsStore.create();
        apiClient = _FakeBilibiliApiClient(settings);
        dict = TagDictionaryService(
          settings: settings,
          assetLoader: () async =>
              File('assets/data/tags_zh_en.json').readAsStringSync(),
          cacheDirectoryProvider: () async => tempDir,
        );
        blocklist = BlocklistService(_MemBlockStore());
        library = UserLibraryService(InMemoryUserLibraryStore());
        historyStore = _MemSearchHistoryStore();
        await dict.init();
        await blocklist.init();
        await library.init();
      });

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsStore>.value(value: settings),
            Provider<IwaraApiClient>.value(value: apiClient),
            ChangeNotifierProvider<TagDictionaryService>.value(value: dict),
            ChangeNotifierProvider<BlocklistService>.value(value: blocklist),
            ChangeNotifierProvider<UserLibraryService>.value(value: library),
            ChangeNotifierProvider<IwaraSearchController>(
              create: (_) => IwaraSearchController(
                apiClient: apiClient,
                settings: settings,
                tagDictionary: dict,
                blocklist: blocklist,
                historyStore: historyStore,
              ),
            ),
          ],
          child: MaterialApp(home: SearchPage(onJumpToSettings: () {})),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, 'Firefly');
      await tester.tap(find.text('搜索'));
      await tester.pumpAndSettle();

      final tileAuthorFinder = find.descendant(
        of: find.byType(VideoListTileCard),
        matching: find.text('CreatorUP'),
      );
      expect(tileAuthorFinder, findsOneWidget);
      await tester.tap(tileAuthorFinder);
      await tester.pumpAndSettle();

      expect(find.byType(AuthorVideosPage), findsOneWidget);
      expect(apiClient.fetchVideoUserIds.last, 'u_up');

      await tester.tap(
        find.descendant(
          of: find.byType(AuthorVideosPage),
          matching: find.byIcon(Icons.arrow_back_rounded),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.descendant(
          of: find.byType(VideoListTileCard),
          matching: find.byIcon(Icons.more_vert_rounded),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看作者全部作品：CreatorUP'));
      await tester.pumpAndSettle();

      expect(find.byType(AuthorVideosPage), findsOneWidget);
      expect(apiClient.fetchVideoUserIds.last, 'u_up');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'VideoCommentsView commenter and expanded reply author taps open AuthorVideosPage',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      late SettingsStore settings;
      late _FakeBilibiliApiClient apiClient;
      late TagDictionaryService dict;
      late BlocklistService blocklist;
      late DownloadManager downloadManager;
      late UserLibraryService library;

      await tester.runAsync(() async {
        final tempDir = await Directory.systemTemp.createTemp(
          'iwara_author_comment_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        settings = await SettingsStore.create();
        apiClient = _FakeBilibiliApiClient(settings);
        dict = TagDictionaryService(
          settings: settings,
          assetLoader: () async =>
              File('assets/data/tags_zh_en.json').readAsStringSync(),
          cacheDirectoryProvider: () async => tempDir,
        );
        blocklist = BlocklistService(_MemBlockStore());
        downloadManager = DownloadManager(
          store: _MemDownloadStore(),
          settings: settings,
          apiClient: apiClient,
          downloadsDirectoryProvider: () async => tempDir,
        );
        library = UserLibraryService(InMemoryUserLibraryStore());
        await dict.init();
        await blocklist.init();
        await downloadManager.init();
        await library.init();
      });

      const initialVideo = VideoItem(
        id: 'ext_1',
        title: 'External Showcase Video',
        embedUrl: 'https://youtu.be/dQw4w9WgXcQ',
        numComments: 2,
        user: IwaraUser(id: 'u_up', name: 'CreatorUP', username: 'cup'),
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsStore>.value(value: settings),
            Provider<IwaraApiClient>.value(value: apiClient),
            ChangeNotifierProvider<TagDictionaryService>.value(value: dict),
            ChangeNotifierProvider<BlocklistService>.value(value: blocklist),
            ChangeNotifierProvider<DownloadManager>.value(
              value: downloadManager,
            ),
            ChangeNotifierProvider<UserLibraryService>.value(value: library),
          ],
          child: const MaterialApp(
            home: VideoDetailPage(video: initialVideo, site: IwaraSite.main),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('评论 2'));
      await tester.pumpAndSettle();

      // 点击一级评论作者名打开其作品页
      await tester.tap(find.text('ViewerA'));
      await tester.pumpAndSettle();
      expect(find.byType(AuthorVideosPage), findsOneWidget);
      expect(apiClient.fetchVideoUserIds.last, 'u_viewer');

      // 返回评论区，展开回复并点击二级评论回复者
      await tester.tap(
        find.descendant(
          of: find.byType(AuthorVideosPage),
          matching: find.byIcon(Icons.arrow_back_rounded),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('共 3 条回复'));
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('ViewerB'),
        80,
        scrollable: find
            .descendant(
              of: find.byType(ListView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('ViewerB'));
      await tester.pumpAndSettle();

      expect(find.byType(AuthorVideosPage), findsOneWidget);
      expect(apiClient.fetchVideoUserIds.last, 'u_viewer_2');
      expect(tester.takeException(), isNull);
    },
  );

  group('BilibiliPlayerGestureLogic & TimelineFilter.exactRange', () {
    test(
      'drag classification, edge guards, seek cancel, boost speeds and pan clamp match Bilibili rules',
      () {
        expect(
          BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
            delta: const Offset(4, 3),
            startX: 100,
            startY: 100,
            width: 400,
            height: 240,
            isFullscreen: false,
          ),
          PlayerDragMode.undecided,
        );
        expect(
          BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
            delta: const Offset(16, 4),
            startX: 100,
            startY: 100,
            width: 400,
            height: 240,
            isFullscreen: false,
          ),
          PlayerDragMode.seek,
        );
        // 左右边缘 20px 内保护系统侧滑返回手势
        expect(
          BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
            delta: const Offset(16, 0),
            startX: 10,
            startY: 100,
            width: 400,
            height: 240,
            isFullscreen: false,
          ),
          PlayerDragMode.none,
        );
        expect(
          BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
            delta: const Offset(-16, 0),
            startX: 390,
            startY: 100,
            width: 400,
            height: 240,
            isFullscreen: true,
          ),
          PlayerDragMode.none,
        );
        PlayerDragMode portraitDrag(double x, double y) =>
            BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
              delta: const Offset(2, 18),
              startX: x,
              startY: y,
              width: 400,
              height: 240,
              isFullscreen: false,
            );
        expect(portraitDrag(90, 14), PlayerDragMode.brightness);
        expect(portraitDrag(300, 226), PlayerDragMode.volume);
        expect(portraitDrag(90, 13), PlayerDragMode.none);
        expect(portraitDrag(300, 227), PlayerDragMode.none);
        // 全屏状态下左侧亮度、右侧音量
        expect(
          BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
            delta: const Offset(2, 18),
            startX: 90,
            startY: 100,
            width: 400,
            height: 240,
            isFullscreen: true,
          ),
          PlayerDragMode.brightness,
        );
        expect(
          BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
            delta: const Offset(2, -18),
            startX: 300,
            startY: 100,
            width: 400,
            height: 240,
            isFullscreen: true,
          ),
          PlayerDragMode.volume,
        );
        // 全屏上下 24px 边缘保护系统状态栏与底部指示条
        expect(
          BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
            delta: const Offset(0, 20),
            startX: 120,
            startY: 10,
            width: 400,
            height: 240,
            isFullscreen: true,
          ),
          PlayerDragMode.none,
        );
        expect(
          BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
            delta: const Offset(0, -20),
            startX: 300,
            startY: 230,
            width: 400,
            height: 240,
            isFullscreen: true,
          ),
          PlayerDragMode.none,
        );

        final shortTarget = BilibiliPlayerGestureLogic.computeSeekTarget(
          startPosition: const Duration(seconds: 20),
          totalDuration: const Duration(seconds: 60),
          dx: 200,
          width: 400,
        );
        expect(shortTarget, const Duration(seconds: 50));

        // 长视频横向拖动全屏跨度上限 90s（响应更跟手）
        final longTarget = BilibiliPlayerGestureLogic.computeSeekTarget(
          startPosition: const Duration(seconds: 30),
          totalDuration: const Duration(seconds: 600),
          dx: 200,
          width: 400,
        );
        expect(longTarget, const Duration(seconds: 75));

        final clampedTarget = BilibiliPlayerGestureLogic.computeSeekTarget(
          startPosition: const Duration(seconds: 10),
          totalDuration: const Duration(seconds: 400),
          dx: -400,
          width: 400,
        );
        expect(clampedTarget, Duration.zero);

        expect(
          BilibiliPlayerGestureLogic.shouldCancelSeek(
            startY: 150,
            currentY: 94,
          ),
          isTrue,
        );
        expect(
          BilibiliPlayerGestureLogic.shouldCancelSeek(
            startY: 150,
            currentY: 120,
          ),
          isFalse,
        );
        expect(
          BilibiliPlayerGestureLogic.shouldCancelSeek(startY: 50, currentY: 15),
          isTrue,
        );

        expect(
          BilibiliPlayerGestureLogic.computeLongPressInitialSpeed(1.0),
          2.0,
        );
        expect(
          BilibiliPlayerGestureLogic.computeLongPressInitialSpeed(2.0),
          3.0,
        );
        expect(BilibiliPlayerGestureLogic.resolveLongPressBoostSpeed(-60), 1.5);
        expect(BilibiliPlayerGestureLogic.resolveLongPressBoostSpeed(0), 2.0);
        expect(BilibiliPlayerGestureLogic.resolveLongPressBoostSpeed(60), 3.0);
        expect(
          BilibiliPlayerGestureLogic.resolveLongPressBoostSpeed(
            -60,
            baseBoost: 3.0,
          ),
          2.0,
        );
        expect(
          BilibiliPlayerGestureLogic.resolveLongPressBoostSpeed(
            0,
            baseBoost: 3.0,
          ),
          3.0,
        );

        expect(
          BilibiliPlayerGestureLogic.computePinchScale(
            baseScale: 1.0,
            gestureScale: 3.5,
          ),
          2.5,
        );
        expect(
          BilibiliPlayerGestureLogic.computePinchScale(
            baseScale: 1.0,
            gestureScale: 0.5,
          ),
          1.0,
        );
        expect(
          BilibiliPlayerGestureLogic.clampPanOffset(
            offset: const Offset(999, -999),
            scale: 1.0,
            viewport: const Size(400, 200),
          ),
          Offset.zero,
        );
        expect(
          BilibiliPlayerGestureLogic.clampPanOffset(
            offset: const Offset(999, -999),
            scale: 2.0,
            viewport: const Size(400, 200),
          ),
          const Offset(200, -100),
        );
      },
    );

    testWidgets(
      'BilibiliPlayerGestureSurface handles tap, double tap, lock, seek, portrait/fullscreen vertical drag, long press and pinch',
      (WidgetTester tester) async {
        final events = <String>[];
        double? lastSeekDx;
        double? lastSeekStartY;
        double? lastSeekCurrentY;
        double? lastBoostDx;
        double? lastPinchRatio;

        Future<void> pumpSurface({
          required bool isFullscreen,
          required bool isLocked,
          Size size = const Size(400, 240),
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: size.width,
                    height: size.height,
                    child: BilibiliPlayerGestureSurface(
                      isFullscreen: isFullscreen,
                      isLocked: isLocked,
                      viewportSize: size,
                      onSingleTap: () => events.add('singleTap'),
                      onDoubleTap: () => events.add('doubleTap'),
                      onLongPressStart: () {
                        events.add('longPressStart');
                        return true;
                      },
                      onLongPressMove: (dx) {
                        lastBoostDx = dx;
                        events.add('longPressMove');
                      },
                      onLongPressEnd: () => events.add('longPressEnd'),
                      onSeekStart: () {
                        events.add('seekStart');
                        return true;
                      },
                      onSeekUpdate: (dx, startY, currentY) {
                        lastSeekDx = dx;
                        lastSeekStartY = startY;
                        lastSeekCurrentY = currentY;
                        events.add('seekUpdate');
                      },
                      onSeekEnd: () => events.add('seekEnd'),
                      onSeekCancel: () => events.add('seekCancel'),
                      onBrightnessStart: () => events.add('brightnessStart'),
                      onBrightnessUpdate: (_) => events.add('brightnessUpdate'),
                      onVolumeStart: () => events.add('volumeStart'),
                      onVolumeUpdate: (_) => events.add('volumeUpdate'),
                      onVerticalDragEnd: () => events.add('verticalEnd'),
                      onPinchStart: () => events.add('pinchStart'),
                      onPinchUpdate: (ratio, _) {
                        lastPinchRatio = ratio;
                        events.add('pinchUpdate');
                      },
                      onPinchEnd: () => events.add('pinchEnd'),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        // 1. 单击延迟 240ms，双击不触发单击，锁屏单击 0ms 响应且屏蔽其它手势
        await pumpSurface(isFullscreen: false, isLocked: false);
        await tester.tapAt(const Offset(200, 120));
        await tester.pump(const Duration(milliseconds: 100));
        expect(events, isEmpty);
        await tester.pump(const Duration(milliseconds: 160));
        expect(events, <String>['singleTap']);

        events.clear();
        await tester.tapAt(const Offset(200, 120));
        await tester.pump(const Duration(milliseconds: 120));
        await tester.tapAt(const Offset(208, 122));
        await tester.pump(const Duration(milliseconds: 300));
        expect(events, <String>['doubleTap']);

        events.clear();
        await pumpSurface(isFullscreen: true, isLocked: true);
        await tester.tapAt(const Offset(200, 120));
        await tester.pump();
        expect(events, <String>['singleTap']);
        events.clear();
        final lockedDrag = await tester.startGesture(const Offset(200, 120));
        await lockedDrag.moveBy(const Offset(60, 0));
        await tester.pump(const Duration(milliseconds: 400));
        await lockedDrag.up();
        await tester.pump(const Duration(milliseconds: 300));
        expect(events, isEmpty);

        // 2. 横向拖动超过 10px 立即进入 seek（无 46px 死区），左边缘被拦截，支持上滑取消坐标透传
        events.clear();
        await pumpSurface(isFullscreen: false, isLocked: false);
        final shortSeek = await tester.startGesture(const Offset(100, 120));
        await shortSeek.moveBy(const Offset(14, 0));
        expect(events.first, 'seekStart');
        expect(events, contains('seekUpdate'));
        expect(lastSeekDx, 14);
        await shortSeek.moveBy(const Offset(40, -64));
        expect(lastSeekStartY, 120);
        expect(lastSeekCurrentY, 56);
        await shortSeek.up();
        expect(events.last, 'seekEnd');

        events.clear();
        final edgeSeek = await tester.startGesture(const Offset(8, 120));
        await edgeSeek.moveBy(const Offset(40, 0));
        await edgeSeek.up();
        expect(events, isEmpty);

        // 3. 两种模式都支持左亮度、右音量，半屏上下避让 14px。
        events.clear();
        final portraitVert = await tester.startGesture(const Offset(80, 120));
        await portraitVert.moveBy(const Offset(0, -40));
        await portraitVert.up();
        expect(events, ['brightnessStart', 'brightnessUpdate', 'verticalEnd']);
        events.clear();
        final portraitVolume = await tester.startGesture(
          const Offset(320, 120),
        );
        await portraitVolume.moveBy(const Offset(0, 40));
        await portraitVolume.up();
        expect(events, ['volumeStart', 'volumeUpdate', 'verticalEnd']);
        events.clear();
        for (final y in [13.0, 227.0]) {
          final edge = await tester.startGesture(Offset(80, y));
          await edge.moveBy(Offset(0, y < 14 ? 40 : -40));
          await edge.up();
          expect(events, isEmpty);
        }

        await pumpSurface(isFullscreen: true, isLocked: false);
        final fsBrightness = await tester.startGesture(const Offset(80, 120));
        await fsBrightness.moveBy(const Offset(0, -40));
        await fsBrightness.up();
        expect(events, contains('brightnessStart'));
        expect(events, contains('brightnessUpdate'));
        expect(events.last, 'verticalEnd');

        events.clear();
        final fsVolume = await tester.startGesture(const Offset(320, 120));
        await fsVolume.moveBy(const Offset(0, -40));
        await fsVolume.up();
        expect(events, contains('volumeStart'));
        expect(events, contains('volumeUpdate'));
        expect(events.last, 'verticalEnd');

        events.clear();
        final fsTopEdge = await tester.startGesture(const Offset(80, 10));
        await fsTopEdge.moveBy(const Offset(0, 40));
        await fsTopEdge.up();
        expect(events, isEmpty);

        // 4. 长按 350ms 触发倍速并支持左右滑调速
        events.clear();
        final lp = await tester.startGesture(const Offset(200, 120));
        await tester.pump(const Duration(milliseconds: 300));
        expect(events, isEmpty);
        await tester.pump(const Duration(milliseconds: 80));
        expect(events, <String>['longPressStart']);
        await lp.moveBy(const Offset(70, 0));
        expect(lastBoostDx, 70);
        expect(events, contains('longPressMove'));
        await lp.up();
        expect(events.last, 'longPressEnd');

        // 5. 全屏双指捏合触发 pinch 且中断待定单指手势
        events.clear();
        final p1 = await tester.startGesture(
          const Offset(150, 120),
          pointer: 10,
        );
        await tester.pump(const Duration(milliseconds: 120));
        final p2 = await tester.startGesture(
          const Offset(250, 120),
          pointer: 11,
        );
        expect(events, contains('pinchStart'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(events, isNot(contains('longPressStart')));
        await p2.moveBy(const Offset(50, 0));
        expect(events, contains('pinchUpdate'));
        expect(lastPinchRatio, closeTo(1.5, 0.01));
        await p1.up();
        expect(events, isNot(contains('pinchEnd')));
        await p2.up();
        expect(events.last, 'pinchEnd');
      },
    );

    testWidgets(
      'open BilibiliPlayerHud and floating hint do not block single tap, double tap, or seek drag',
      (WidgetTester tester) async {
        final playerValue = ValueNotifier<VideoPlayerValue>(
          VideoPlayerValue(
            duration: const Duration(minutes: 4),
            position: const Duration(seconds: 59),
            isInitialized: true,
            isPlaying: false,
          ),
        );
        addTearDown(playerValue.dispose);

        var showControls = true;
        var singleTapCount = 0;
        var doubleTapCount = 0;
        var togglePlayButtonCount = 0;
        var seekStartCount = 0;
        var seekUpdateCount = 0;
        var seekEndCount = 0;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 400,
                  height: 225,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      return Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          Positioned.fill(
                            child: BilibiliPlayerGestureSurface(
                              isFullscreen: false,
                              isLocked: false,
                              viewportSize: const Size(400, 225),
                              onSingleTap: () {
                                singleTapCount++;
                                setState(() => showControls = !showControls);
                              },
                              onDoubleTap: () {
                                doubleTapCount++;
                                final nextPlaying =
                                    !playerValue.value.isPlaying;
                                playerValue.value = playerValue.value.copyWith(
                                  isPlaying: nextPlaying,
                                );
                                setState(() => showControls = !nextPlaying);
                              },
                              onLongPressStart: () => false,
                              onLongPressMove: (_) {},
                              onLongPressEnd: () {},
                              onSeekStart: () {
                                seekStartCount++;
                                return true;
                              },
                              onSeekUpdate: (_, _, _) {
                                seekUpdateCount++;
                              },
                              onSeekEnd: () {
                                seekEndCount++;
                              },
                              onSeekCancel: () {},
                              onBrightnessStart: () {},
                              onBrightnessUpdate: (_) {},
                              onVolumeStart: () {},
                              onVolumeUpdate: (_) {},
                              onVerticalDragEnd: () {},
                              onPinchStart: () {},
                              onPinchUpdate: (_, _) {},
                              onPinchEnd: () {},
                            ),
                          ),
                          // 模拟中心瞬时提示浮层（已包裹 IgnorePointer）
                          const IgnorePointer(
                            child: Center(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: Colors.black87,
                                ),
                                child: Padding(
                                  padding: EdgeInsets.all(12),
                                  child: Text('已暂停'),
                                ),
                              ),
                            ),
                          ),
                          IgnorePointer(
                            ignoring: !showControls,
                            child: BilibiliPlayerHud(
                              valueListenable: playerValue,
                              title: 'Demo',
                              speed: 1.0,
                              qualityLabel: 'Source',
                              showQualityButton: true,
                              isFullscreen: false,
                              onBack: () {},
                              onTogglePlay: () {
                                togglePlayButtonCount++;
                                playerValue.value = playerValue.value.copyWith(
                                  isPlaying: !playerValue.value.isPlaying,
                                );
                              },
                              onToggleFullscreen: () {},
                              onOpenQuality: () {},
                              onOpenSpeed: () {},
                              onSliderDragStart: (_) {},
                              onSliderDragChanged: (_) {},
                              onSliderDragEnd: (_) {},
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        // 1. HUD 显示且暂停时，单击视频中心应隐藏 HUD
        expect(showControls, isTrue);
        await tester.tapAt(const Offset(200, 112));
        await tester.pump(const Duration(milliseconds: 260));
        expect(singleTapCount, 1);
        expect(showControls, isFalse);

        // 2. HUD 隐藏时，单击视频中心应重新呼出 HUD
        await tester.tapAt(const Offset(200, 112));
        await tester.pump(const Duration(milliseconds: 260));
        expect(singleTapCount, 2);
        expect(showControls, isTrue);

        // 3. HUD 显示时，双击视频中心应切换为播放且不额外计入单击
        await tester.tapAt(const Offset(200, 112));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tapAt(const Offset(202, 112));
        await tester.pump(const Duration(milliseconds: 260));
        expect(doubleTapCount, 1);
        expect(singleTapCount, 2);
        expect(playerValue.value.isPlaying, isTrue);
        expect(showControls, isFalse);

        // 4. HUD 隐藏时，双击视频中心应切回暂停并呼出 HUD
        await tester.tapAt(const Offset(200, 112));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.tapAt(const Offset(202, 112));
        await tester.pump(const Duration(milliseconds: 260));
        expect(doubleTapCount, 2);
        expect(singleTapCount, 2);
        expect(playerValue.value.isPlaying, isFalse);
        expect(showControls, isTrue);

        // 5. HUD 显示时点击底栏播放按钮应触发按钮回调而不触发画面单击
        await tester.tap(find.byIcon(Icons.play_arrow_rounded));
        await tester.pump(const Duration(milliseconds: 260));
        expect(togglePlayButtonCount, 1);
        expect(singleTapCount, 2);

        // 6. HUD 显示时横向拖动中心区域仍可透传触发 seek
        final seekDrag = await tester.startGesture(const Offset(140, 112));
        await seekDrag.moveTo(const Offset(220, 112));
        await seekDrag.up();
        expect(seekStartCount, 1);
        expect(seekUpdateCount, greaterThan(0));
        expect(seekEndCount, 1);
      },
    );

    for (final dark in [false, true]) {
      final theme = dark ? AppTheme.dark() : AppTheme.light();
      testWidgets(
        'player preserves seek state and only dims on native failure (dark=$dark)',
        (tester) async {
          final previous = platform.VideoPlayerPlatform.instance;
          final video = _TestVideoPlatform();
          platform.VideoPlayerPlatform.instance = video;
          addTearDown(() => platform.VideoPlayerPlatform.instance = previous);
          final messenger =
              TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
          messenger.setMockMessageHandler(
            'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
            (_) async => const StandardMessageCodec().encodeMessage([null]),
          );
          const device = MethodChannel(
            'com.iwaraflow.iwara_flow/player_device',
          );
          int reads = 0, resets = 0;
          double? brightness;
          var fail = false;
          Completer<double>? pendingBrightness;
          Completer<double>? pendingVolume;
          messenger.setMockMethodCallHandler(device, (call) async {
            switch (call.method) {
              case 'getBrightness':
                reads++;
                return pendingBrightness?.future ?? 0.10;
              case 'getVolume':
                return pendingVolume?.future ?? 0.40;
              case 'setBrightness':
                brightness = call.arguments['value'] as double;
                if (fail) throw PlatformException(code: 'unavailable');
                return true;
              case 'setVolume':
                return true;
              case 'resetBrightness':
                resets++;
                return true;
            }
            throw MissingPluginException();
          });

          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: const Scaffold(
                body: SizedBox(
                  width: 320,
                  height: 180,
                  child: GestureVideoPlayer(
                    title: 'Test',
                    sources: [
                      VideoSource(
                        id: '1',
                        name: 'HD',
                        viewUrl: 'https://example.org/test.mp4',
                        downloadUrl: '',
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
          await tester.pump();
          final fallback = find.byKey(
            const ValueKey('player_brightness_fallback'),
          );
          final center = find.byKey(const ValueKey('player_center_overlay'));
          final bar = find.byType(BilibiliVideoProgressBar);
          expect(reads, 1);
          expect(fallback, findsNothing);
          expect(tester.getSize(bar).height, 24);
          final state = tester.state(bar);
          final tap = await tester.startGesture(tester.getCenter(bar));
          await tester.pump(const Duration(milliseconds: 50));
          expect(center, findsOneWidget);
          expect(
            find.descendant(of: center, matching: find.byType(BackdropFilter)),
            findsOneWidget,
          );
          expect(tester.state(bar), same(state));
          expect(video.seeks, isEmpty);
          await tap.up();
          await tester.pump();
          expect(video.seeks, [const Duration(seconds: 60)]);
          expect(center, findsNothing);

          // 设备读取在拖动后才返回，不能把最新的亮度和音量覆盖掉。
          pendingBrightness = Completer<double>();
          final left = await tester.startGesture(const Offset(60, 90));
          await left.moveBy(const Offset(0, -30));
          await tester.pump();
          expect(reads, 2);
          expect(brightness, closeTo(0.10 + 30 / 122.4, 0.001));
          expect(fallback, findsNothing);
          pendingBrightness.complete(0.02);
          await tester.pump();
          expect(find.text('35%'), findsOneWidget);
          pendingBrightness = null;
          fail = true;
          await left.moveBy(const Offset(0, -10));
          await tester.pump();
          expect(fallback, findsOneWidget);
          fail = false;
          await left.moveBy(const Offset(0, -10));
          await tester.pump();
          expect(fallback, findsNothing);
          await left.up();
          pendingVolume = Completer<double>();
          final right = await tester.startGesture(const Offset(260, 90));
          await tester.pump();
          await right.moveBy(const Offset(0, -30));
          await tester.pump();
          pendingVolume.complete(0.01);
          await tester.pump();
          expect(find.text('65%'), findsOneWidget);
          await right.up();
          await tester.pump();
          expect(center, findsNothing);
          final hold = await tester.startGesture(const Offset(160, 80));
          await tester.pump(const Duration(milliseconds: 400));
          expect(
            find.byKey(const ValueKey('player_boost_pill')),
            findsOneWidget,
          );
          await hold.up();
          await tester.pump();
          await tester.tapAt(const Offset(160, 80));
          await tester.pump(const Duration(milliseconds: 300));
          await tester.pump(const Duration(milliseconds: 200));
          await tester.binding.setSurfaceSize(const Size(568, 320));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          await tester.pump();
          for (final label in ['1.0x', 'HD']) {
            await tester.tap(find.text(label));
            await tester.pumpAndSettle();
            expect(find.byType(SakuraSheetHandle), findsOneWidget);
            if (label == '1.0x') {
              await tester.ensureVisible(find.text('3.0x'));
              await tester.pumpAndSettle();
              expect(find.text('3.0x').hitTestable(), findsOneWidget);
            }
            await tester.tapAt(const Offset(20, 20));
            await tester.pumpAndSettle();
          }
          await tester.pumpWidget(const SizedBox.shrink());
          expect(resets, 1);
          expect(tester.takeException(), isNull);
        },
      );

      testWidgets(
        'sakura dialog, download progress and floating snackbar at 320px (dark=$dark)',
        (tester) async {
          await tester.binding.setSurfaceSize(const Size(320, 568));
          addTearDown(() => tester.binding.setSurfaceSize(null));
          SharedPreferences.setMockInitialValues({});
          final updater = AppUpdateService(
            settings: await SettingsStore.create(),
            apkInstaller: (_) async => 'started',
          );
          addTearDown(updater.dispose);
          final release = AppReleaseInfo(
            tagName: 'v2.0.0',
            version: '2.0.0',
            title: '更新',
            body: '更新说明与链接 https://example.org/notes\n' * 20,
            publishedAt: DateTime(2026, 12, 23),
            assetSizeBytes: 10485760,
            htmlUrl: 'https://example.org',
            downloadUrl: 'https://example.org/test.apk',
          );
          await tester.pumpWidget(
            MaterialApp(
              theme: theme,
              home: const Scaffold(body: Text('home')),
            ),
          );
          final ctx = tester.element(find.text('home'));
          expect(
            theme.dialogTheme.backgroundColor,
            dark ? const Color(0xFF231A2D) : const Color(0xFFFFFBFD),
          );
          expect(theme.dialogTheme.barrierColor, const Color(0x52180E1E));
          expect(theme.bottomSheetTheme.backgroundColor, Colors.transparent);
          expect(
            theme.snackBarTheme.backgroundColor,
            dark ? const Color(0xFF2A2035) : const Color(0xFFFFF4F8),
          );
          expect(
            theme.snackBarTheme.contentTextStyle?.color,
            theme.colorScheme.onSurface,
          );
          expect(theme.snackBarTheme.behavior, SnackBarBehavior.floating);
          ScaffoldMessenger.of(
            ctx,
          ).showSnackBar(const SnackBar(content: Text('操作完成')));
          await tester.pumpAndSettle();
          expect(find.text('操作完成'), findsOneWidget);
          ScaffoldMessenger.of(ctx).removeCurrentSnackBar();
          unawaited(showAppUpdateDialog(ctx, release, service: updater));
          await tester.pumpAndSettle();
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(find.text('发现新版本'), findsOneWidget);
          expect(find.text('下载并更新'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.text('暂不更新'));
          await tester.pumpAndSettle();
          updater.isDownloading = true;
          updater.totalBytes = 10485760;
          updater.downloadedBytes = 5242880;
          unawaited(showAppUpdateDialog(ctx, release, service: updater));
          await tester.pumpAndSettle();
          expect(find.text('50%'), findsOneWidget);
          expect(find.text('取消下载'), findsOneWidget);
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets(
      'BilibiliVideoProgressBar commits taps, vertical drift, drags, and recovers cleanly from cancel',
      (WidgetTester tester) async {
        const totalDuration = Duration(seconds: 166);
        final playerValue = ValueNotifier<VideoPlayerValue>(
          VideoPlayerValue(
            duration: totalDuration,
            position: const Duration(seconds: 55),
            isInitialized: true,
            isPlaying: true,
          ),
        );
        addTearDown(playerValue.dispose);

        Duration? sliderDragPos;
        var singleTapCount = 0;
        var startCount = 0;
        var updateCount = 0;
        var endCount = 0;
        var cancelCount = 0;
        Duration? lastEndPos;
        late StateSetter outerSetState;
        var showHud = true;

        void resetCounters() {
          startCount = 0;
          updateCount = 0;
          endCount = 0;
          cancelCount = 0;
          lastEndPos = null;
        }

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 400,
                  height: 225,
                  child: StatefulBuilder(
                    builder: (context, setState) {
                      outerSetState = setState;
                      return Stack(
                        fit: StackFit.expand,
                        children: <Widget>[
                          Positioned.fill(
                            child: BilibiliPlayerGestureSurface(
                              isFullscreen: false,
                              isLocked: false,
                              viewportSize: const Size(400, 225),
                              onSingleTap: () => singleTapCount++,
                              onDoubleTap: () {},
                              onLongPressStart: () => false,
                              onLongPressMove: (_) {},
                              onLongPressEnd: () {},
                              onSeekStart: () => false,
                              onSeekUpdate: (_, _, _) {},
                              onSeekEnd: () {},
                              onSeekCancel: () {},
                              onBrightnessStart: () {},
                              onBrightnessUpdate: (_) {},
                              onVolumeStart: () {},
                              onVolumeUpdate: (_) {},
                              onVerticalDragEnd: () {},
                              onPinchStart: () {},
                              onPinchUpdate: (_, _) {},
                              onPinchEnd: () {},
                            ),
                          ),
                          if (sliderDragPos != null)
                            const IgnorePointer(
                              key: ValueKey<String>('player_center_overlay'),
                              child: Center(
                                child: Text(
                                  'SEEK_PREVIEW_ACTIVE',
                                  key: ValueKey<String>('seek_preview_marker'),
                                ),
                              ),
                            ),
                          if (showHud)
                            IgnorePointer(
                              key: const ValueKey<String>('player_hud_layer'),
                              ignoring: false,
                              child: AnimatedOpacity(
                                opacity: 1,
                                duration: const Duration(milliseconds: 180),
                                child: BilibiliPlayerHud(
                                  valueListenable: playerValue,
                                  title: 'Demo',
                                  speed: 1.0,
                                  qualityLabel: 'Source',
                                  showQualityButton: true,
                                  isFullscreen: false,
                                  sliderDragPos: sliderDragPos,
                                  onBack: () {},
                                  onTogglePlay: () {},
                                  onToggleFullscreen: () {},
                                  onOpenQuality: () {},
                                  onOpenSpeed: () {},
                                  onSliderDragStart: (_) {
                                    startCount++;
                                  },
                                  onSliderDragChanged: (pos) {
                                    updateCount++;
                                    setState(() => sliderDragPos = pos);
                                  },
                                  onSliderDragEnd: (pos) {
                                    endCount++;
                                    lastEndPos = pos;
                                    playerValue.value = playerValue.value
                                        .copyWith(position: pos);
                                    setState(() => sliderDragPos = null);
                                  },
                                  onSliderDragCancel: () {
                                    cancelCount++;
                                    setState(() => sliderDragPos = null);
                                  },
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        );

        final barFinder = find.byKey(
          const ValueKey<String>('player_progress_bar'),
        );
        final barRect = tester.getRect(barFinder);
        final trackLeft = barRect.left + 10.0;
        final trackWidth = barRect.width - 20.0;

        // 1. 直接单击进度条约 25% 位置：立即跳转、不卡预览弹窗、不透传触发画面单击
        final original = tester.state(barFinder);
        final tap = await tester.startGesture(
          Offset(trackLeft + trackWidth * 0.25, barRect.center.dy),
        );
        expect(startCount, 1, reason: 'pointer down at $barRect');
        expect(sliderDragPos, isNotNull);
        await tester.pump(const Duration(milliseconds: 50));
        expect(
          find.byKey(const ValueKey<String>('seek_preview_marker')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey<String>('player_center_overlay')),
          findsOneWidget,
        );
        expect(tester.state(barFinder), same(original));
        expect(endCount, 0);
        await tap.up();
        await tester.pump(const Duration(milliseconds: 260));
        expect(startCount, 1);
        expect(updateCount, 1);
        expect(endCount, 1);
        expect(cancelCount, 0);
        expect(lastEndPos!.inSeconds, inInclusiveRange(41, 43));
        expect(sliderDragPos, isNull);
        expect(
          find.byKey(const ValueKey<String>('seek_preview_marker')),
          findsNothing,
        );
        expect(singleTapCount, 0);

        // 2. 零间隔快速点击（down 与 up 之间无 pump）：同步提交 seek 并清除预览
        resetCounters();
        final fastTap = await tester.startGesture(
          Offset(trackLeft + trackWidth * 0.6, barRect.center.dy),
        );
        await fastTap.up();
        expect(startCount, 1);
        expect(updateCount, 1);
        expect(endCount, 1);
        expect(lastEndPos!.inSeconds, inInclusiveRange(98, 101));
        expect(sliderDragPos, isNull);

        // 3. 点击后手指轻微竖向偏移再抬起：依然提交 seek、不卡预览弹窗
        resetCounters();
        final driftTap = await tester.startGesture(
          Offset(trackLeft + trackWidth * 0.5, barRect.center.dy),
        );
        await driftTap.moveBy(const Offset(2, 42));
        await driftTap.up();
        await tester.pump();
        expect(startCount, 1);
        expect(endCount, 1);
        expect(cancelCount, 0);
        expect(lastEndPos!.inSeconds, inInclusiveRange(82, 85));
        expect(sliderDragPos, isNull);
        expect(
          find.byKey(const ValueKey<String>('seek_preview_marker')),
          findsNothing,
        );

        // 4. 横向拖动进度条：拖动期间显示预览且不提前 seek，松手仅提交一次
        resetCounters();
        final drag = await tester.startGesture(
          Offset(trackLeft + trackWidth * 0.25, barRect.center.dy),
        );
        await tester.pump();
        expect(sliderDragPos, isNotNull);
        expect(
          find.byKey(const ValueKey<String>('seek_preview_marker')),
          findsOneWidget,
        );
        expect(endCount, 0);
        await drag.moveBy(const Offset(80, 0));
        await tester.pump();
        expect(endCount, 0);
        expect(updateCount, greaterThan(1));
        await drag.up();
        await tester.pump();
        expect(endCount, 1);
        expect(lastEndPos!.inSeconds, greaterThan(60));
        expect(sliderDragPos, isNull);
        expect(
          find.byKey(const ValueKey<String>('seek_preview_marker')),
          findsNothing,
        );

        // 5. PointerCancelEvent：触发 cancel 并清理预览，且后续点击立即可用
        resetCounters();
        final canceled = await tester.startGesture(
          Offset(trackLeft + trackWidth * 0.75, barRect.center.dy),
        );
        await tester.pump();
        expect(sliderDragPos, isNotNull);
        await canceled.cancel();
        await tester.pump();
        expect(cancelCount, 1);
        expect(endCount, 0);
        expect(sliderDragPos, isNull);
        expect(
          find.byKey(const ValueKey<String>('seek_preview_marker')),
          findsNothing,
        );

        resetCounters();
        await tester.tapAt(
          Offset(trackLeft + trackWidth * 0.3, barRect.center.dy),
        );
        await tester.pump();
        expect(startCount, 1);
        expect(endCount, 1);
        expect(lastEndPos!.inSeconds, inInclusiveRange(49, 51));
        expect(sliderDragPos, isNull);

        // 6. 拖动时第二指按下会被忽略，第一指抬起仍正常提交 seek
        resetCounters();
        final p1 = await tester.startGesture(
          Offset(trackLeft + trackWidth * 0.4, barRect.center.dy),
          pointer: 21,
        );
        await tester.pump();
        final p2 = await tester.startGesture(
          Offset(trackLeft + trackWidth * 0.9, barRect.center.dy),
          pointer: 22,
        );
        await p2.moveBy(const Offset(-40, 0));
        await p2.up();
        await tester.pump();
        expect(endCount, 0);
        expect(sliderDragPos!.inSeconds, inInclusiveRange(65, 68));
        await p1.up();
        await tester.pump();
        expect(endCount, 1);
        expect(lastEndPos!.inSeconds, inInclusiveRange(65, 68));
        expect(sliderDragPos, isNull);
        // 7. 拖动中 HUD 被移除时，下一帧取消一次，松手不再提交。
        resetCounters();
        final interrupted = await tester.startGesture(barRect.center);
        await tester.pump();
        outerSetState(() => showHud = false);
        await tester.pump();
        await interrupted.up();
        await tester.pump();
        expect(cancelCount, 1);
        expect(endCount, 0);
        expect(sliderDragPos, isNull);
        expect(
          find.byKey(const ValueKey('player_center_overlay')),
          findsNothing,
        );
      },
    );

    test('TimelineFilter.exactRange emits second-precision query block', () {
      final end = DateTime.utc(2026, 12, 17, 9, 0, 0);
      final start = end.subtract(const Duration(hours: 24));
      final filter = TimelineFilter.exactRange(start: start, end: end);
      final range = filter.epochRangeSeconds;
      expect(range, isNotNull);
      expect(range!.end - range.start, 86400);
      expect(
        filter.searchQueryBlock,
        '{date: [${start.millisecondsSinceEpoch ~/ 1000}..${end.millisecondsSinceEpoch ~/ 1000}]}',
      );
    });
  });

  testWidgets(
    'RankingsPage supports day/week/month/year/allTime charts, composite heat sorting, and author tap',
    (WidgetTester tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      late SettingsStore settings;
      late _FakeBilibiliApiClient apiClient;
      late TagDictionaryService dict;
      late BlocklistService blocklist;
      late DownloadManager downloadManager;
      late UserLibraryService library;
      final fixedNow = DateTime.utc(2026, 12, 17, 10, 0, 0);

      await tester.runAsync(() async {
        final tempDir = await Directory.systemTemp.createTemp(
          'iwara_rankings_test_',
        );
        addTearDown(() async {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        });

        settings = await SettingsStore.create();
        apiClient = _FakeBilibiliApiClient(settings);
        dict = TagDictionaryService(
          settings: settings,
          assetLoader: () async =>
              File('assets/data/tags_zh_en.json').readAsStringSync(),
          cacheDirectoryProvider: () async => tempDir,
        );
        blocklist = BlocklistService(_MemBlockStore());
        downloadManager = DownloadManager(
          store: _MemDownloadStore(),
          settings: settings,
          apiClient: apiClient,
          downloadsDirectoryProvider: () async => tempDir,
        );
        library = UserLibraryService(InMemoryUserLibraryStore());
        await dict.init();
        await blocklist.init();
        await downloadManager.init();
        await library.init();
      });

      final rankingsController = RankingsController(
        apiClient: apiClient,
        settings: settings,
        blocklist: blocklist,
        tagDictionary: dict,
        clock: () => fixedNow,
      );
      addTearDown(rankingsController.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<SettingsStore>.value(value: settings),
            Provider<IwaraApiClient>.value(value: apiClient),
            ChangeNotifierProvider<TagDictionaryService>.value(value: dict),
            ChangeNotifierProvider<BlocklistService>.value(value: blocklist),
            ChangeNotifierProvider<DownloadManager>.value(
              value: downloadManager,
            ),
            ChangeNotifierProvider<UserLibraryService>.value(value: library),
            ChangeNotifierProvider<RankingsController>.value(
              value: rankingsController,
            ),
          ],
          child: MaterialApp(
            home: RankingsPage(
              isActive: true,
              onJumpToSearchTag: (_) {},
              onJumpToSettings: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 默认日榜 + 综合热度：应同时请求 views/likes 并按综合热度把高赞高评论排到第 1 名
      expect(find.text('近 24 小时'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      expect(find.text('High Likes Heat Top'), findsOneWidget);
      expect(find.text('Top Views Video'), findsOneWidget);
      expect(
        apiClient.searchVideoTimelines.last!.epochRangeSeconds!.end -
            apiClient.searchVideoTimelines.last!.epochRangeSeconds!.start,
        const Duration(hours: 24).inSeconds,
      );

      // 切换周榜与月榜
      await tester.tap(find.text('周榜'));
      await tester.pumpAndSettle();
      expect(find.text('近 7 天'), findsOneWidget);
      expect(
        apiClient.searchVideoTimelines.last!.epochRangeSeconds!.end -
            apiClient.searchVideoTimelines.last!.epochRangeSeconds!.start,
        const Duration(days: 7).inSeconds,
      );

      await tester.tap(find.text('月榜'));
      await tester.pumpAndSettle();
      expect(find.text('近 30 天'), findsOneWidget);
      expect(
        apiClient.searchVideoTimelines.last!.epochRangeSeconds!.end -
            apiClient.searchVideoTimelines.last!.epochRangeSeconds!.start,
        const Duration(days: 30).inSeconds,
      );

      // 切换播放量 / 高赞榜
      await tester.tap(find.text('播放量'));
      await tester.pumpAndSettle();
      expect(apiClient.searchVideoSorts.last, SearchSort.views);

      await tester.tap(find.text('高赞榜'));
      await tester.pumpAndSettle();
      expect(apiClient.searchVideoSorts.last, SearchSort.likes);

      // 切换年榜与总榜（调用 /videos 原生排序）
      await tester.tap(find.text('年榜'));
      await tester.pumpAndSettle();
      expect(apiClient.fetchVideoDates.last, '2026');
      expect(apiClient.fetchVideoSorts.last, VideoSort.likes);

      await tester.tap(find.text('综合热度'));
      await tester.pumpAndSettle();
      expect(apiClient.fetchVideoSorts.last, VideoSort.popularity);

      await tester.tap(find.text('总榜'));
      await tester.pumpAndSettle();
      expect(apiClient.fetchVideoDates.last, isNull);
      expect(apiClient.fetchVideoSorts.last, VideoSort.popularity);

      // 从排行榜点击作者进入作者作品页
      await tester.tap(find.text('CreatorUP'));
      await tester.pumpAndSettle();
      expect(find.byType(AuthorVideosPage), findsOneWidget);
      expect(apiClient.fetchVideoUserIds.last, 'u_up');
      expect(tester.takeException(), isNull);
    },
  );
}
