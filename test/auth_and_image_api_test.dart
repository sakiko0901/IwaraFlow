import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:iwara_flow/core/network/exceptions.dart';
import 'package:iwara_flow/core/network/iwara_api_client.dart';
import 'package:iwara_flow/core/network/x_version_signer.dart';
import 'package:iwara_flow/core/storage/app_database.dart';
import 'package:iwara_flow/core/storage/settings_store.dart';
import 'package:iwara_flow/data/models/auth_session.dart';
import 'package:iwara_flow/data/models/image_post.dart';
import 'package:iwara_flow/data/models/video.dart';
import 'package:iwara_flow/data/services/auth_service.dart';
import 'package:iwara_flow/data/services/user_library_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingAdapter implements HttpClientAdapter {
  _RecordingAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;
  final List<RequestOptions> requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return _handler(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody reply(Object data, [int status = 200]) => ResponseBody.fromString(
  jsonEncode(data),
  status,
  headers: {
    Headers.contentTypeHeader: ['application/json'],
  },
);
String jwt(int seconds) =>
    'h.${base64Url.encode(utf8.encode(jsonEncode({'exp': seconds}))).replaceAll('=', '')}.s';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SettingsStore settings;
  late IwaraApiClient api;
  late _RecordingAdapter adapter;
  late AuthService auth;
  late UserLibraryService library;
  late ResponseBody Function(RequestOptions) handler;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = await SettingsStore.create();
    handler = (r) => switch (r.uri.path) {
      '/user/login' => reply({'token': 'refresh'}),
      '/user/token' => reply({'accessToken': 'access'}),
      '/user' => reply({
        'user': {'id': 'me', 'username': 'alice'},
      }),
      '/user/me/following' => reply({
        'count': 2,
        'results': [
          {
            'user': {'id': 'u1'},
          },
          {'id': 'u2'},
        ],
      }),
      '/videos' => reply({'results': []}),
      '/images' => reply({
        'count': 50,
        'results': [
          {'id': 'album', 'files': null},
        ],
      }),
      '/image/album' => reply({'id': 'album', 'title': 'Art'}),
      '/clip' => reply([]),
      _ => reply({}),
    };
    adapter = _RecordingAdapter((r) async => handler(r));
    api = IwaraApiClient(
      settings: settings,
      dio: Dio()..httpClientAdapter = adapter,
    );
    library = UserLibraryService(InMemoryUserLibraryStore());
    await library.init();
    auth = AuthService(
      apiClient: api,
      settings: settings,
      userLibrary: library,
    );
    library.bindRemoteSync(apiClient: api, authService: auth);
    await auth.init();
  });
  tearDown(() {
    auth.dispose();
    api.dispose();
  });
  test(
    'credential errors stay localized and do not invoke a refresh',
    () async {
      for (final entry in {
        'errors.invalidLogin': '邮箱/用户名或密码错误',
        'errors.invalidCaptcha': '需要人机验证，请尝试使用网页登录',
      }.entries) {
        handler = (_) => reply({'message': entry.key}, 401);
        expect(
          await auth.loginWithPassword(email: 'user', password: 'password'),
          isFalse,
        );
        expect(auth.lastError, entry.value);
        expect(settings.authAccessToken, isEmpty);
      }
      expect(adapter.requests.map((r) => r.uri.path), [
        '/user/login',
        '/user/login',
      ]);
    },
  );
  test(
    'JWT handles malformed input, unpadded payloads and the expiry buffer',
    () {
      for (final token in ['', 'opaque', 'a.%%.b', 'a.e30.b']) {
        expect(parseJwtExpiry(token), isNull);
      }
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      expect(parseJwtExpiry(jwt(now))!.millisecondsSinceEpoch, now * 1000);
      expect(isJwtExpired(jwt(now + 50)), isTrue);
      expect(isJwtExpired(jwt(now + 500)), isFalse);
      expect(isJwtExpired(jwt(now - 50)), isTrue);
    },
  );
  test(
    'login persists only the session, merges following, and syncs follow changes',
    () async {
      expect(
        await auth.loginWithPassword(email: 'alice', password: 'private-input'),
        isTrue,
      );
      expect(auth.currentUser!.username, 'alice');
      expect(settings.authRefreshToken, 'refresh');
      expect(settings.authAccessToken, 'access');
      expect(jsonDecode(settings.authUserJson)['id'], 'me');
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getKeys().any(
          (k) => prefs.get(k).toString().contains('private-input'),
        ),
        isFalse,
      );
      final calls = adapter.requests;
      expect(calls.map((r) => r.uri.path), [
        '/user/login',
        '/user/token',
        '/user',
        '/profile/alice',
        '/user/me/following',
      ]);
      expect(calls.first.method, 'POST');
      expect(calls.first.data, {'email': 'alice', 'password': 'private-input'});
      expect(calls.first.headers['Authorization'], isNull);
      expect(calls[1].method, 'POST');
      expect(calls[1].headers['Authorization'], 'Bearer refresh');
      expect(calls[2].headers['Authorization'], 'Bearer access');
      expect(calls[3].headers['Authorization'], 'Bearer access');
      expect(await auth.syncCloudFollowing(), 2);
      expect(library.followedAuthors.map((a) => a.authorId), ['u1', 'u2']);
      const author = IwaraUser(id: 'new');
      await library.toggleFollow(author, IwaraSite.main);
      expect(calls.last.uri.path, '/user/new/followers');
      expect(calls.last.method, 'POST');
      await library.toggleFollow(author, IwaraSite.main);
      expect(calls.last.method, 'DELETE');
      await auth.logout();
      expect(auth.isLoggedIn, isFalse);
      expect(settings.authRefreshToken, isEmpty);
      expect(settings.authAccessToken, isEmpty);
      expect(settings.authUserJson, isEmpty);
      expect(library.followedAuthors, hasLength(2));
    },
  );
  test('API auth stays off signed media requests and cached headers', () async {
    api.configureAuth(accessTokenProvider: () => 'secret');
    await api.fetchVideos(subscribed: true);
    expect(adapter.requests.last.headers['Authorization'], 'Bearer secret');
    expect(adapter.requests.last.uri.queryParameters['subscribed'], 'true');
    await settings.setXVersionSalt('runtime');
    for (final host in ['files.iwara.tv', 'i.iwara.tv', 'other.example']) {
      final url = 'https://$host/clip?expires=12345';
      await api.fetchVideoSources(url);
      expect(adapter.requests.last.headers['Authorization'], isNull);
      expect(
        adapter.requests.last.headers['X-Version'],
        XVersionSigner.calculate(url, salt: 'runtime'),
      );
    }
    expect(api.cachedMediaHeaders().containsKey('Authorization'), isFalse);
  });
  test(
    '401 retries once with a replacement token, never on a challenge',
    () async {
      var refreshes = 0;
      api.configureAuth(
        accessTokenProvider: () => 'old',
        tokenRefresher: () async {
          refreshes++;
          return 'new';
        },
      );
      handler = (r) => r.headers['Authorization'] == 'Bearer new'
          ? reply({'id': 'me'})
          : reply({}, 401);
      expect((await api.fetchCurrentUser()).id, 'me');
      expect(refreshes, 1);
      expect(adapter.requests, hasLength(2));
      handler = (_) => reply({'message': 'errors.invalidToken'}, 401);
      await expectLater(
        api.fetchCurrentUser(),
        throwsA(
          isA<IwaraApiException>().having(
            (e) => e.message,
            'localized',
            '登录态已过期，请重新登录',
          ),
        ),
      );
      expect(refreshes, 2);
      expect(adapter.requests, hasLength(4));
      handler = (_) => ResponseBody.fromString('Just a moment...', 401);
      await expectLater(
        api.fetchCurrentUser(),
        throwsA(isA<CloudflareChallengeException>()),
      );
      expect(refreshes, 2);
    },
  );
  test(
    'startup refresh coalesces concurrent requests and clears an invalid session',
    () async {
      await settings.setAuthRefreshToken('refresh');
      await settings.setAuthAccessToken(jwt(1));
      await settings.setAuthUserJson('{"id":"me"}');
      await settings.setAuthProfileJson('{"user":{"id":"me"}}');
      await auth.init();
      expect(auth.isLoggedIn, isTrue);
      expect(settings.authAccessToken, 'access');
      await Future.wait(
        List.generate(
          4,
          (_) => auth.ensureValidAccessToken(forceRefresh: true),
        ),
      );
      expect(adapter.requests.map((r) => r.uri.path), [
        '/user/token',
        '/user/token',
      ]);
      handler = (_) => reply({}, 401);
      expect(await auth.ensureValidAccessToken(forceRefresh: true), isNull);
      expect(auth.isLoggedIn, isFalse);
      expect(settings.authUserJson, isEmpty);
    },
  );
  test(
    'web access token fallback validates the token and never persists a rejected refresh token',
    () async {
      final previous = handler;
      handler = (r) =>
          r.uri.path == '/user/token' ? reply({}, 401) : previous(r);
      expect(await auth.loginWithToken(token: 'web'), isTrue);
      expect(settings.authRefreshToken, isEmpty);
      expect(settings.authAccessToken, 'web');
      expect(adapter.requests[1].headers['Authorization'], 'Bearer web');
    },
  );
  test('image endpoints preserve filters, pagination and detail', () async {
    final page = await api.fetchImages(
      tags: ['hmv'],
      sort: VideoSort.likes,
      rating: ContentRating.general,
      date: '2025',
      site: IwaraSite.ai,
      subscribed: true,
      userId: 'u',
      page: 1,
    );
    final request = adapter.requests.single;
    expect(request.uri.path, '/images');
    expect(request.uri.queryParameters, {
      'page': '1',
      'limit': '24',
      'sort': 'likes',
      'tags': 'hmv',
      'rating': 'general',
      'date': '2025',
      'subscribed': 'true',
      'user': 'u',
    });
    expect(request.headers['x-site'], IwaraSite.ai.host);
    expect(page.hasMore, isTrue);
    expect(
      (await api.fetchImageDetail(page.results.single.id)).displayTitle,
      'Art',
    );
  });
  test('image parsing handles missing fields, counts and CDN variants', () {
    final empty = ImagePostItem.fromJson({
      'id': 'x',
      'files': null,
      'thumbnail': null,
      'tags': null,
      'user': null,
    });
    expect(empty.thumbnailUrl, isEmpty);
    final post = ImagePostItem.fromJson({
      'id': 'p',
      'rating': 'ecchi',
      'numImages': '1',
      'files': [
        null,
        {'id': 'f', 'name': 'a', 'mime': 'image/png'},
        {'id': 'b', 'name': 'b.webp'},
      ],
      'tags': [
        {'id': 'hmv'},
      ],
    });
    expect(post.thumbnailUrl, 'https://i.iwara.tv/image/thumbnail/f/a.png');
    expect(post.largeImageUrls.first, endsWith('/large/f/a.png'));
    expect(post.originalImageUrls.last, endsWith('/original/b/b.webp'));
    expect(post.effectiveImageCount, 2);
    expect(post.isEcchi, isTrue);
    expect(post.tags.single.id, 'hmv');
    expect(
      ImagePostItem.fromJson({
        'thumbnail': {'id': 'f', 'name': 'cover'},
      }).thumbnailUrl,
      endsWith('/thumbnail/f/cover.jpg'),
    );
  });

  test('image like and unlike send authenticated POST and DELETE requests', () async {
    api.configureAuth(accessTokenProvider: () => 'token-img');
    await api.likeImage('album id');
    expect(adapter.requests.last.method, 'POST');
    expect(adapter.requests.last.uri.path, '/image/album%20id/like');
    expect(adapter.requests.last.headers['Authorization'], 'Bearer token-img');

    await api.unlikeImage('album id');
    expect(adapter.requests.last.method, 'DELETE');
    expect(adapter.requests.last.uri.path, '/image/album%20id/like');
    expect(adapter.requests.last.headers['Authorization'], 'Bearer token-img');
  });

  test('bidirectional following sync paginates beyond 180, pushes/pulls/removes, and retries failures', () async {
    // 1. Pre-seed a local-only author before first login (should push to cloud)
    await library.toggleFollow(
      const IwaraUser(id: 'local_only', name: 'Local'),
      IwaraSite.main,
    );

    final cloudFollowing = <String, Map<String, dynamic>>{
      for (var i = 0; i < 200; i++)
        'c$i': {
          'user': {'id': 'c$i', 'name': 'Creator $i', 'username': 'creator_$i'},
        },
    };
    var failFollowWrite = false;
    var failUnfollowWrite = false;

    handler = (r) {
      final path = r.uri.path;
      if (path == '/user/me/following') {
        final page = int.parse(r.uri.queryParameters['page'] ?? '0');
        final limit = int.parse(r.uri.queryParameters['limit'] ?? '36');
        final all = cloudFollowing.values.toList();
        final start = page * limit;
        final slice = start < all.length
            ? all.sublist(start, (start + limit).clamp(0, all.length))
            : const <Map<String, dynamic>>[];
        return reply({
          'page': page,
          'limit': limit,
          'count': all.length,
          'results': slice,
        });
      }
      if (path.startsWith('/user/') && path.endsWith('/followers')) {
        final id = path.split('/')[2];
        if (r.method == 'POST') {
          if (failFollowWrite) return reply({'message': 'errors.serverError'}, 500);
          cloudFollowing[id] = {
            'user': {'id': id, 'name': 'Pushed $id', 'username': id},
          };
          return reply({}, 200);
        }
        if (r.method == 'DELETE') {
          if (failUnfollowWrite) return reply({'message': 'errors.serverError'}, 500);
          cloudFollowing.remove(id);
          return reply({}, 200);
        }
      }
      return switch (path) {
        '/user/login' => reply({'token': 'refresh'}),
        '/user/token' => reply({'accessToken': 'access'}),
        '/user' => reply({
          'user': {'id': 'me', 'username': 'alice'},
        }),
        _ => reply({}),
      };
    };

    expect(
      await auth.loginWithPassword(email: 'alice', password: 'pw'),
      isTrue,
    );
    // 200 cloud + 1 local_only pushed up => 201 total (not capped at 180!)
    expect(library.followedAuthorsForSite(IwaraSite.main), hasLength(201));
    expect(cloudFollowing.containsKey('local_only'), isTrue);
    expect(auth.lastFollowingSyncResult?.pushedFollowCount, 1);
    expect(auth.lastFollowingSyncResult?.pulledCount, 200);

    // 2. Simulate website unfollowing c0, adding c_web, and renaming c1
    cloudFollowing.remove('c0');
    cloudFollowing['c_web'] = {
      'user': {'id': 'c_web', 'name': 'Web New', 'username': 'web_new'},
    };
    cloudFollowing['c1'] = {
      'user': {'id': 'c1', 'name': 'Renamed C1', 'username': 'creator_1_new'},
    };
    final secondTotal = await auth.syncCloudFollowing();
    expect(secondTotal, 201);
    expect(library.isFollowing('c0'), isFalse);
    expect(library.isFollowing('c_web'), isTrue);
    expect(
      library.followedAuthors.firstWhere((e) => e.authorId == 'c1').name,
      'Renamed C1',
    );
    expect(auth.lastFollowingSyncResult?.removedLocalCount, 1);
    expect(auth.lastFollowingSyncResult?.pulledCount, 1);

    // 3. Failed real-time follow/unfollow sets error and retries on next sync
    failFollowWrite = true;
    await library.toggleFollow(
      const IwaraUser(id: 'retry_follow', name: 'Retry Follow'),
      IwaraSite.main,
    );
    expect(library.lastFollowSyncError, isNotNull);
    expect(cloudFollowing.containsKey('retry_follow'), isFalse);

    failUnfollowWrite = true;
    await library.toggleFollow(
      const IwaraUser(id: 'c2', name: 'Creator 2'),
      IwaraSite.main,
    );
    expect(library.lastFollowSyncError, isNotNull);
    expect(cloudFollowing.containsKey('c2'), isTrue);

    failFollowWrite = false;
    failUnfollowWrite = false;
    await auth.syncCloudFollowing();
    expect(cloudFollowing.containsKey('retry_follow'), isTrue);
    expect(cloudFollowing.containsKey('c2'), isFalse);
    expect(library.isFollowing('retry_follow'), isTrue);
    expect(library.isFollowing('c2'), isFalse);
    expect(auth.lastFollowingSyncResult?.pushedFollowCount, 1);
    expect(auth.lastFollowingSyncResult?.pushedUnfollowCount, 1);
    expect(auth.lastError, isNull);
  });
}
