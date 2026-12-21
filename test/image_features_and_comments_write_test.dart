import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/iwara_api_client.dart';
import 'package:iwara_flow/core/storage/app_database.dart';
import 'package:iwara_flow/core/storage/settings_store.dart';
import 'package:iwara_flow/data/models/block_rule.dart';
import 'package:iwara_flow/data/models/comment.dart';
import 'package:iwara_flow/data/models/image_post.dart';
import 'package:iwara_flow/data/models/timeline_filter.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/services/auth_service.dart';
import 'package:iwara_flow/data/services/blocklist_service.dart';
import 'package:iwara_flow/data/services/tag_dictionary_service.dart';
import 'package:iwara_flow/data/services/user_library_service.dart';
import 'package:iwara_flow/features/discover/discover_controller.dart';
import 'package:iwara_flow/features/images/image_detail_page.dart';
import 'package:iwara_flow/features/player/video_comments_controller.dart';
import 'package:iwara_flow/features/player/widgets/video_comments_view.dart';
import 'package:iwara_flow/features/rankings/rankings_controller.dart';
import 'package:iwara_flow/features/search/search_controller.dart';
import 'package:iwara_flow/features/search/search_page.dart';
import 'package:iwara_flow/features/shared/widgets/linkified_text.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemBlockStore implements BlockRuleStore {
  final List<BlockRule> _rules = <BlockRule>[];
  @override
  Future<void> delete(String id) async =>
      _rules.removeWhere((r) => r.id == id);
  @override
  Future<List<BlockRule>> loadAll() async => List.of(_rules);
  @override
  Future<void> upsert(BlockRule rule) async => _rules.add(rule);
}

class _MemHistoryStore implements SearchHistoryStore {
  @override
  Future<void> clear() async {}
  @override
  Future<List<String>> loadAll({int limit = 20}) async => const [];
  @override
  Future<void> record(String query) async {}
}

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this.handler);
  final Future<ResponseBody> Function(RequestOptions options) handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return handler(options);
  }
}

ResponseBody _jsonBody(Object data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: const {
      Headers.contentTypeHeader: ['application/json'],
    },
  );
}

String _validJwt() {
  final exp =
      DateTime.now().add(const Duration(hours: 2)).millisecondsSinceEpoch ~/
      1000;
  final payload = base64Url
      .encode(utf8.encode(jsonEncode({'exp': exp})))
      .replaceAll('=', '');
  return 'h.$payload.s';
}

class _FakeCommentWriteApiClient extends IwaraApiClient {
  _FakeCommentWriteApiClient({required super.settings}) : super(dio: Dio());

  final List<String> postedBodies = <String>[];
  final List<String> deletedIds = <String>[];

  @override
  Future<PageResult<CommentItem>> fetchImageComments(
    String imageId, {
    String? parentId,
    int page = 0,
    int limit = 20,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    return const PageResult<CommentItem>(
      page: 0,
      limit: 20,
      count: 1,
      results: <CommentItem>[
        CommentItem(
          id: 'c_mine',
          body: 'My original comment',
          user: IwaraUser(id: 'me', name: 'Me', username: 'me'),
        ),
      ],
    );
  }

  @override
  Future<CommentItem> postImageComment(
    String imageId, {
    required String body,
    String? parentId,
    bool rulesAgreement = true,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    postedBodies.add(body);
    return CommentItem(
      id: 'c_created',
      body: body,
      parentId: parentId,
      user: const IwaraUser(id: 'me', name: 'Me', username: 'me'),
    );
  }

  @override
  Future<CommentItem> editComment(
    String commentId, {
    required String body,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    return CommentItem(
      id: commentId,
      body: body,
      user: const IwaraUser(id: 'me', name: 'Me', username: 'me'),
    );
  }

  @override
  Future<void> deleteComment(
    String commentId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    deletedIds.add(commentId);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('LinkifiedSelectableText & parseLinkifiedParts', () {
    test('detects https/www links and trims trailing punctuation', () {
      final parts = parseLinkifiedParts(
        'Follow https://x.com/OctoberNSFW/status/123，and www.patreon.com/user (here).',
      );
      final links = parts.where((p) => p.isLink).toList();
      expect(links.length, 2);
      expect(links[0].text, 'https://x.com/OctoberNSFW/status/123');
      expect(
        links[0].uri.toString(),
        'https://x.com/OctoberNSFW/status/123',
      );
      expect(links[1].text, 'www.patreon.com/user');
      expect(links[1].uri.toString(), 'https://www.patreon.com/user');
    });

    test('preserves balanced parentheses inside URLs', () {
      final parts = parseLinkifiedParts(
        'See https://en.wikipedia.org/wiki/Miku_(Vocaloid))!',
      );
      final links = parts.where((p) => p.isLink).toList();
      expect(links.single.text, 'https://en.wikipedia.org/wiki/Miku_(Vocaloid)');
    });
  });

  group('SearchHeaderScrollState hysteresis', () {
    test('hides on upward swipe and shows only on clear downward swipe', () {
      final state = SearchHeaderScrollState();
      expect(state.visible, isTrue);

      // Overscroll ignored
      expect(
        state.onScroll(-10, maxScrollExtent: 500, lockedVisible: false),
        isFalse,
      );
      expect(state.visible, isTrue);

      // Scroll down 12px (below hide threshold 16px)
      expect(
        state.onScroll(12, maxScrollExtent: 500, lockedVisible: false),
        isFalse,
      );
      expect(state.visible, isTrue);

      // Scroll down another 10px (total 22px >= 16px) -> hides
      expect(
        state.onScroll(22, maxScrollExtent: 500, lockedVisible: false),
        isTrue,
      );
      expect(state.visible, isFalse);

      // Wait: go deeper first so we don't hit topPinExtent (8px)
      state.onScroll(100, maxScrollExtent: 500, lockedVisible: false);
      expect(state.visible, isFalse);

      // Slight downward drag (20px < 36px) -> remains hidden
      expect(
        state.onScroll(80, maxScrollExtent: 500, lockedVisible: false),
        isFalse,
      );
      expect(state.visible, isFalse);

      // Clear downward drag (total 40px >= 36px) -> shows again
      expect(
        state.onScroll(60, maxScrollExtent: 500, lockedVisible: false),
        isTrue,
      );
      expect(state.visible, isTrue);

      // Locked visible when filter panel is open
      state.onScroll(200, maxScrollExtent: 500, lockedVisible: true);
      expect(state.visible, isTrue);
    });
  });

  group('New profile, image, like & comment write APIs', () {
    late SettingsStore settings;
    late Dio dio;
    late _RecordingAdapter adapter;
    late IwaraApiClient api;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      settings = await SettingsStore.create();
      dio = Dio();
      adapter = _RecordingAdapter((options) async {
        final path = options.uri.path;
        if (options.method == 'GET' && path == '/user') {
          return _jsonBody({
            'user': {
              'id': 'u1',
              'name': 'Old',
              'username': 'tester',
            },
          });
        }
        if (options.method == 'GET' && path == '/profile/tester') {
          return _jsonBody({
            'user': {
              'id': 'u1',
              'name': 'Tester Name',
              'username': 'tester',
              'avatar': {'id': 'av1', 'name': 'avatar.png'},
            },
            'body': 'Hello bio',
            'followers': 120,
            'followingCount': 15,
            'numVideos': 8,
            'numImages': 3,
          });
        }
        if (options.method == 'PUT' && path == '/user/u1') {
          return _jsonBody({
            'id': 'u1',
            'name': 'New Name',
            'username': 'tester',
          });
        }
        if (options.method == 'GET' && path == '/search') {
          return _jsonBody({
            'page': 0,
            'limit': 24,
            'count': 2,
            'results': [
              {
                'id': 'img_heat',
                'title': 'High Heat',
                'numViews': 1000,
                'numLikes': 100,
                'numComments': 20,
              },
              {
                'id': 'img_views',
                'title': 'More Views',
                'numViews': 2000,
                'numLikes': 2,
                'numComments': 0,
              },
            ],
          });
        }
        if (options.method == 'GET' && path == '/image/img1/related') {
          return _jsonBody({
            'page': 0,
            'limit': 12,
            'count': 1,
            'results': [
              {'id': 'img_rel', 'title': 'Related Pic'},
            ],
          });
        }
        if (options.method == 'GET' && path == '/image/img1/comments') {
          return _jsonBody({
            'page': 0,
            'limit': 20,
            'count': 1,
            'results': [
              {
                'id': 'ic1',
                'body': 'Nice art',
                'user': {'id': 'u2', 'name': 'Fan'},
              },
            ],
          });
        }
        if (options.method == 'POST' && path == '/video/v1/comments') {
          return _jsonBody({
            'id': 'c_new',
            'body': (options.data as Map)['body'],
            'parent': (options.data as Map)['parent'],
          });
        }
        if (options.method == 'POST' && path == '/image/img1/comments') {
          return _jsonBody({
            'id': 'ic_new',
            'body': (options.data as Map)['body'],
          });
        }
        if (options.method == 'PUT' && path == '/comment/c_new') {
          return _jsonBody({
            'id': 'c_new',
            'body': (options.data as Map)['body'],
          });
        }
        if (options.method == 'DELETE' && path == '/comment/c_new') {
          return _jsonBody({});
        }
        if (options.method == 'POST' && path == '/video/v1/like') {
          return _jsonBody({});
        }
        if (options.method == 'DELETE' && path == '/video/v1/like') {
          return _jsonBody({});
        }
        if (options.method == 'GET' && path == '/images') {
          return _jsonBody({
            'page': 0,
            'limit': 24,
            'count': 2,
            'results': [
              {'id': 'im_a', 'title': 'Pic A'},
              {'id': 'im_b', 'title': 'Pic B'},
            ],
          });
        }
        return _jsonBody({});
      });
      dio.httpClientAdapter = adapter;
      api = IwaraApiClient(settings: settings, dio: dio);
    });

    test('fetches and updates user profile and enriches AuthService', () async {
      await settings.setAuthAccessToken(_validJwt());
      await settings.setAuthUserJson(
        jsonEncode({'id': 'u1', 'name': 'Old', 'username': 'tester'}),
      );
      final auth = AuthService(apiClient: api, settings: settings);
      await auth.init();
      expect(auth.currentProfile?.followersCount, 120);
      expect(auth.currentProfile?.body, 'Hello bio');
      expect(
        auth.currentUser?.avatarFallbackUrl,
        contains('/image/original/av1/'),
      );

      final ok = await auth.updateAccountProfile(
        name: 'New Name',
        body: 'Updated bio',
      );
      expect(ok, isTrue);
      final putReq = adapter.requests.firstWhere((r) => r.method == 'PUT');
      expect(putReq.uri.path, '/user/u1');
      expect(putReq.data, {'name': 'New Name', 'body': 'Updated bio'});
      auth.dispose();
    });

    test('searchImages enforces plural images and SearchSort', () async {
      final result = await api.searchImages(
        query: 'miku',
        sort: SearchSort.likes,
        tags: const ['blender'],
        rating: ContentRating.ecchi,
        timeline: TimelineFilter.year(2025),
      );
      expect(result.results.length, 2);
      final req = adapter.requests.last;
      expect(req.uri.queryParameters['type'], 'images');
      expect(req.uri.queryParameters['sort'], 'likes');
      expect(req.uri.queryParameters['query'], startsWith('miku '));
    });

    test('video/image comments write, edit, delete, and video like APIs', () async {
      final posted = await api.postVideoComment(
        'v1',
        body: 'Hi',
        parentId: 'p1',
      );
      expect(posted.id, 'c_new');
      final postBody = adapter.requests.last.data as Map<String, dynamic>;
      expect(postBody['rulesAgreement'], isTrue);
      expect(postBody['parent'], 'p1');

      final imgPosted = await api.postImageComment('img1', body: 'Great pic');
      expect(imgPosted.id, 'ic_new');

      final edited = await api.editComment('c_new', body: 'Edited hi');
      expect(edited.body, 'Edited hi');

      await api.deleteComment('c_new');
      await api.likeVideo('v1');
      await api.unlikeVideo('v1');
    });

    test('Discover, Search, and Rankings support MediaContentType.images', () async {
      final blocks = BlocklistService(_MemBlockStore());
      final dict = TagDictionaryService(
        settings: settings,
        assetLoader: () async => '{"version":2,"tags":{}}',
      );
      await dict.init();

      final discover = DiscoverController(
        apiClient: api,
        settings: settings,
        blocklist: blocks,
        tagDictionary: dict,
      );
      await discover.setMediaType(MediaContentType.images);
      expect(discover.imageItems.map((i) => i.id), ['im_a', 'im_b']);
      discover.dispose();

      final search = IwaraSearchController(
        apiClient: api,
        settings: settings,
        tagDictionary: dict,
        blocklist: blocks,
        historyStore: _MemHistoryStore(),
      );
      await search.setMediaType(MediaContentType.images);
      await search.executeSearch(overrideQuery: 'miku');
      expect(search.imageItems, hasLength(2));
      search.dispose();

      final rankings = RankingsController(
        apiClient: api,
        settings: settings,
        blocklist: blocks,
      );
      await rankings.setMediaType(MediaContentType.images);
      expect(rankings.imageItems.first.id, 'img_heat');
      rankings.dispose();
    });
  });

  testWidgets('VideoCommentsView supports logged-out prompt and logged-in post/edit/delete', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late SettingsStore settings;
    late _FakeCommentWriteApiClient api;
    late AuthService auth;
    late VideoCommentsController controller;

    await tester.runAsync(() async {
      settings = await SettingsStore.create();
      api = _FakeCommentWriteApiClient(settings: settings);
      auth = AuthService(apiClient: api, settings: settings);
      await auth.init();

      controller = VideoCommentsController.forImage(
        imageId: 'img1',
        site: IwaraSite.main,
        apiClient: api,
      );
      await controller.loadInitial();
    });

    Widget buildHost() => MultiProvider(
      providers: [
        ChangeNotifierProvider<SettingsStore>.value(value: settings),
        Provider<IwaraApiClient>.value(value: api),
        ChangeNotifierProvider<AuthService>.value(value: auth),
        ChangeNotifierProvider<VideoCommentsController>.value(
          value: controller,
        ),
      ],
      child: MaterialApp(
        home: Scaffold(
          body: VideoCommentsView(
            videoAuthorId: 'up',
            videoWebUrl: 'https://www.iwara.tv/image/img1',
            mediaHeaders: const {},
            onOpenBrowserVerify: () {},
            onOpenSettings: () {},
          ),
        ),
      ),
    );

    // Logged out shows login prompt
    await tester.pumpWidget(buildHost());
    await tester.pumpAndSettle();
    expect(find.text('登录后即可发表评论与回复'), findsOneWidget);
    expect(find.text('去登录'), findsOneWidget);

    // Simulate login with valid unexpired JWT & cached profile so init() stays offline
    await tester.runAsync(() async {
      await settings.setAuthAccessToken(_validJwt());
      await settings.setAuthUserJson(
        jsonEncode({'id': 'me', 'name': 'Me', 'username': 'me'}),
      );
      await settings.setAuthProfileJson(
        jsonEncode({
          'user': {'id': 'me', 'name': 'Me', 'username': 'me'},
        }),
      );
      await auth.init();
    });
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('comment_composer_field')),
      findsOneWidget,
    );
    expect(find.text('编辑'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);

    // Post new comment
    await tester.enterText(
      find.byKey(const ValueKey<String>('comment_composer_field')),
      'Hello world!',
    );
    await tester.tap(find.byKey(const ValueKey<String>('comment_send_button')));
    await tester.pumpAndSettle();
    expect(api.postedBodies, contains('Hello world!'));
    expect(find.text('Hello world!', findRichText: true), findsOneWidget);
    expect(controller.comments.first.id, 'c_created');

    // Edit existing comment
    await tester.tap(find.text('编辑').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Updated comment');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(find.text('Updated comment', findRichText: true), findsOneWidget);

    // Delete comment
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('删除').last);
    await tester.pumpAndSettle();
    expect(find.text('Updated comment', findRichText: true), findsNothing);
    expect(api.deletedIds, contains('c_mine'));

    await tester.pump(const Duration(seconds: 5));
    controller.dispose();
    auth.dispose();
  });

  testWidgets('ImageDetailPage supports like, unlike, and rollback on failure', (tester) async {
    SharedPreferences.setMockInitialValues({});
    late SettingsStore settings;
    late _FakeImageDetailApiClient api;
    late AuthService auth;
    late UserLibraryService library;
    late BlocklistService blocklist;

    await tester.runAsync(() async {
      settings = await SettingsStore.create();
      await settings.setAuthAccessToken(_validJwt());
      await settings.setAuthUserJson(
        jsonEncode({'id': 'me', 'name': 'Me', 'username': 'me'}),
      );
      await settings.setAuthProfileJson(
        jsonEncode({
          'user': {'id': 'me', 'name': 'Me', 'username': 'me'},
        }),
      );
      api = _FakeImageDetailApiClient(settings: settings);
      library = UserLibraryService(InMemoryUserLibraryStore());
      await library.init();
      blocklist = BlocklistService(_MemBlockStore());
      await blocklist.init();
      auth = AuthService(apiClient: api, settings: settings, userLibrary: library);
      library.bindRemoteSync(apiClient: api, authService: auth);
      await auth.init();
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsStore>.value(value: settings),
          Provider<IwaraApiClient>.value(value: api),
          ChangeNotifierProvider<AuthService>.value(value: auth),
          ChangeNotifierProvider<UserLibraryService>.value(value: library),
          ChangeNotifierProvider<BlocklistService>.value(value: blocklist),
        ],
        child: MaterialApp(
          home: ImageDetailPage(
            post: const ImagePostItem(
              id: 'img_like_1',
              title: 'Sample Gallery',
              numLikes: 10,
              numViews: 120,
              numImages: 3,
              liked: false,
            ),
            site: IwaraSite.main,
            onTagSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final likeBtn = find.byKey(const ValueKey<String>('image_like_button'));
    expect(likeBtn, findsOneWidget);
    expect(find.text('10'), findsOneWidget);

    // 1. 点赞成功 -> POST + 计数 +1
    await tester.tap(likeBtn);
    await tester.pumpAndSettle();
    expect(api.likeCalls, ['img_like_1']);
    expect(find.text('11'), findsOneWidget);

    // 2. 取消点赞成功 -> DELETE + 计数 -1
    await tester.tap(likeBtn);
    await tester.pumpAndSettle();
    expect(api.unlikeCalls, ['img_like_1']);
    expect(find.text('10'), findsOneWidget);

    // 3. 接口失败 -> 回滚状态并提示错误
    api.shouldFailLike = true;
    await tester.tap(likeBtn);
    await tester.pumpAndSettle();
    expect(find.text('10'), findsOneWidget);
    expect(find.textContaining('点赞操作失败'), findsOneWidget);

    await tester.pump(const Duration(seconds: 5));
    auth.dispose();
  });
}

class _FakeImageDetailApiClient extends IwaraApiClient {
  _FakeImageDetailApiClient({required super.settings}) : super(dio: Dio());

  final List<String> likeCalls = <String>[];
  final List<String> unlikeCalls = <String>[];
  bool shouldFailLike = false;

  @override
  Future<ImagePostItem> fetchImageDetail(
    String imageId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    return ImagePostItem(
      id: imageId,
      title: 'Sample Gallery',
      numLikes: 10,
      numViews: 120,
      numImages: 3,
      liked: false,
    );
  }

  @override
  Future<PageResult<ImagePostItem>> fetchRelatedImages(
    String imageId, {
    int page = 0,
    int limit = 12,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    return const PageResult<ImagePostItem>(
      page: 0,
      limit: 12,
      count: 0,
      results: <ImagePostItem>[],
    );
  }

  @override
  Future<PageResult<CommentItem>> fetchImageComments(
    String imageId, {
    String? parentId,
    int page = 0,
    int limit = 20,
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    return const PageResult<CommentItem>(
      page: 0,
      limit: 20,
      count: 0,
      results: <CommentItem>[],
    );
  }

  @override
  Future<void> likeImage(
    String imageId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    if (shouldFailLike) throw Exception('boom');
    likeCalls.add(imageId);
  }

  @override
  Future<void> unlikeImage(
    String imageId, {
    IwaraSite? site,
    CancelToken? cancelToken,
  }) async {
    if (shouldFailLike) throw Exception('boom');
    unlikeCalls.add(imageId);
  }
}
