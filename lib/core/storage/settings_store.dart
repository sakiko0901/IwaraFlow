import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:iwara_flow/core/constants/iwara_constants.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SettingsStore extends ChangeNotifier {
  SettingsStore(this._prefs) {
    _loadFromPrefs();
  }

  static Future<SettingsStore> create() async {
    final prefs = await SharedPreferences.getInstance();
    return SettingsStore(prefs);
  }

  static const String _kSite = 'settings_site';
  static const String _kCustomApiBaseUrl = 'settings_custom_api_base_url';
  static const String _kProxyAddress = 'settings_proxy_address';
  static const String _kDefaultRating = 'settings_default_rating';
  static const String _kDefaultQuality = 'settings_default_quality';
  static const String _kDefaultPlaybackSpeed =
      'settings_default_playback_speed';
  static const String _kMaxConcurrentDownloads =
      'settings_max_concurrent_downloads';
  static const String _kThemeMode = 'settings_theme_mode';
  static const String _kXVersionSalt = 'settings_x_version_salt';
  static const String _kUserAgent = 'settings_user_agent';
  static const String _kTagDictSyncedAt = 'settings_tag_dict_synced_at';

  final SharedPreferences _prefs;

  IwaraSite _site = IwaraSite.main;
  String _customApiBaseUrl = '';
  String _proxyAddress = '';
  ContentRating _defaultRating = ContentRating.all;
  String _defaultQuality = 'Source';
  double _defaultPlaybackSpeed = 1.0;
  int _maxConcurrentDownloads = 2;
  ThemeMode _themeMode = ThemeMode.light;
  String _xVersionSalt = IwaraConstants.defaultXVersionSalt;
  String _userAgent = IwaraConstants.defaultUserAgent;
  DateTime? _tagDictSyncedAt;

  IwaraSite get site => _site;
  String get customApiBaseUrl => _customApiBaseUrl;
  String get ignoredUpdateVersion =>
      _prefs.getString('settings_ignored_update_version') ?? '';
  Future<void> setIgnoredUpdateVersion(String tag) async {
    await _prefs.setString('settings_ignored_update_version', tag);
    notifyListeners();
  }

  String get proxyAddress => _proxyAddress;
  ContentRating get defaultRating => _defaultRating;
  String get defaultQuality => _defaultQuality;
  double get defaultPlaybackSpeed => _defaultPlaybackSpeed;
  int get maxConcurrentDownloads => _maxConcurrentDownloads;
  ThemeMode get themeMode => _themeMode;
  String get xVersionSalt => _xVersionSalt;
  String get userAgent => _userAgent;
  DateTime? get tagDictSyncedAt => _tagDictSyncedAt;

  String get authRefreshToken => _prefs.getString('auth_refresh_token') ?? '';
  String get authAccessToken => _prefs.getString('auth_access_token') ?? '';
  String get authUserJson => _prefs.getString('auth_user_json') ?? '';
  String get authProfileJson => _prefs.getString('auth_profile_json') ?? '';
  String get _seenKey => 'following_seen_${site.name}';
  int get lastSeenFollowingAt => _prefs.getInt(_seenKey) ?? 0;
  Future<void> setAuthRefreshToken(String value) async {
    await _prefs.setString('auth_refresh_token', value);
  }

  Future<void> setAuthAccessToken(String value) async {
    await _prefs.setString('auth_access_token', value);
  }

  Future<void> setAuthUserJson(String value) async {
    await _prefs.setString('auth_user_json', value);
  }

  Future<void> setAuthProfileJson(String value) async {
    await _prefs.setString('auth_profile_json', value);
  }

  Future<void> setLastSeenFollowingAt(int value) async {
    await _prefs.setInt(_seenKey, value);
  }

  String _syncedFollowingKey(IwaraSite site) =>
      'auth_synced_following_${site.name}';

  Set<String> syncedFollowingIds(IwaraSite site, String userId) {
    final normalizedUserId = userId.trim();
    if (normalizedUserId.isEmpty) return <String>{};
    final raw = _prefs.getString(_syncedFollowingKey(site));
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return <String>{};
      if (decoded['userId']?.toString() != normalizedUserId) {
        return <String>{};
      }
      final ids = decoded['ids'];
      if (ids is! List) return <String>{};
      return ids
          .map((e) => e.toString().trim())
          .where((id) => id.isNotEmpty)
          .toSet();
    } catch (_) {
      return <String>{};
    }
  }

  Future<void> setSyncedFollowingIds(
    IwaraSite site,
    String userId,
    Iterable<String> ids,
  ) async {
    final normalizedUserId = userId.trim();
    if (normalizedUserId.isEmpty) return;
    final sorted = ids
        .map((id) => id.trim())
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList()
      ..sort();
    await _prefs.setString(
      _syncedFollowingKey(site),
      jsonEncode(<String, dynamic>{'userId': normalizedUserId, 'ids': sorted}),
    );
  }

  Future<void> clearAuthData() async {
    await Future.wait([
      for (final key in [
        'auth_refresh_token',
        'auth_access_token',
        'auth_user_json',
        'auth_profile_json',
        for (final site in IwaraSite.values) 'following_seen_${site.name}',
        for (final site in IwaraSite.values) _syncedFollowingKey(site),
      ])
        _prefs.remove(key),
    ]);
  }

  String get effectiveApiBaseUrl {
    final custom = _customApiBaseUrl.trim();
    if (custom.isEmpty) {
      return IwaraConstants.defaultApiBaseUrl;
    }
    var normalized = custom;
    if (!normalized.contains('://')) {
      normalized = 'https://$normalized';
    }
    while (normalized.endsWith('/')) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  void _loadFromPrefs() {
    final siteRaw = _prefs.getString(_kSite);
    _site = IwaraSite.values.firstWhere(
      (s) => s.storageKey == siteRaw,
      orElse: () => IwaraSite.main,
    );

    _customApiBaseUrl = _prefs.getString(_kCustomApiBaseUrl) ?? '';
    _proxyAddress = _prefs.getString(_kProxyAddress) ?? '';

    final ratingRaw = _prefs.getString(_kDefaultRating);
    _defaultRating = ContentRating.values.firstWhere(
      (r) => r.name == ratingRaw,
      orElse: () => ContentRating.all,
    );

    _defaultQuality = _prefs.getString(_kDefaultQuality) ?? 'Source';
    _defaultPlaybackSpeed = _prefs.getDouble(_kDefaultPlaybackSpeed) ?? 1.0;
    _maxConcurrentDownloads = (_prefs.getInt(_kMaxConcurrentDownloads) ?? 2)
        .clamp(1, 4);

    final themeRaw = _prefs.getString(_kThemeMode);
    _themeMode = ThemeMode.values.firstWhere(
      (t) => t.name == themeRaw,
      orElse: () => ThemeMode.light,
    );

    final salt = _prefs.getString(_kXVersionSalt);
    if (salt != null && salt.trim().isNotEmpty) {
      _xVersionSalt = salt.trim();
    }

    final ua = _prefs.getString(_kUserAgent);
    if (ua != null && ua.trim().isNotEmpty) {
      _userAgent = ua.trim();
    }

    final syncedMillis = _prefs.getInt(_kTagDictSyncedAt);
    if (syncedMillis != null && syncedMillis > 0) {
      _tagDictSyncedAt = DateTime.fromMillisecondsSinceEpoch(syncedMillis);
    }
  }

  Future<void> setSite(IwaraSite value) async {
    if (_site == value) return;
    _site = value;
    await _prefs.setString(_kSite, value.storageKey);
    notifyListeners();
  }

  Future<void> setCustomApiBaseUrl(String value) async {
    final trimmed = value.trim();
    if (_customApiBaseUrl == trimmed) return;
    _customApiBaseUrl = trimmed;
    await _prefs.setString(_kCustomApiBaseUrl, trimmed);
    notifyListeners();
  }

  Future<void> setProxyAddress(String value) async {
    final cleaned = _normalizeProxy(value);
    if (_proxyAddress == cleaned) return;
    _proxyAddress = cleaned;
    await _prefs.setString(_kProxyAddress, cleaned);
    notifyListeners();
  }

  Future<void> setDefaultRating(ContentRating value) async {
    if (_defaultRating == value) return;
    _defaultRating = value;
    await _prefs.setString(_kDefaultRating, value.name);
    notifyListeners();
  }

  Future<void> setDefaultQuality(String value) async {
    if (_defaultQuality == value) return;
    _defaultQuality = value;
    await _prefs.setString(_kDefaultQuality, value);
    notifyListeners();
  }

  Future<void> setDefaultPlaybackSpeed(double value) async {
    final clamped = value.clamp(0.5, 3.0);
    if (_defaultPlaybackSpeed == clamped) return;
    _defaultPlaybackSpeed = clamped;
    await _prefs.setDouble(_kDefaultPlaybackSpeed, clamped);
    notifyListeners();
  }

  Future<void> setMaxConcurrentDownloads(int value) async {
    final clamped = value.clamp(1, 4);
    if (_maxConcurrentDownloads == clamped) return;
    _maxConcurrentDownloads = clamped;
    await _prefs.setInt(_kMaxConcurrentDownloads, clamped);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode value) async {
    if (_themeMode == value) return;
    _themeMode = value;
    await _prefs.setString(_kThemeMode, value.name);
    notifyListeners();
  }

  Future<void> setXVersionSalt(String value) async {
    final trimmed = value.trim();
    final next = trimmed.isEmpty ? IwaraConstants.defaultXVersionSalt : trimmed;
    if (_xVersionSalt == next) return;
    _xVersionSalt = next;
    await _prefs.setString(_kXVersionSalt, next);
    notifyListeners();
  }

  Future<void> setUserAgent(String value) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty || _userAgent == trimmed) return;
    _userAgent = trimmed;
    await _prefs.setString(_kUserAgent, trimmed);
    notifyListeners();
  }

  Future<void> setTagDictSyncedAt(DateTime value) async {
    _tagDictSyncedAt = value;
    await _prefs.setInt(_kTagDictSyncedAt, value.millisecondsSinceEpoch);
    notifyListeners();
  }

  static String _normalizeProxy(String raw) {
    var s = raw.trim();
    s = s.replaceFirst(RegExp(r'^https?://', caseSensitive: false), '');
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }
}
