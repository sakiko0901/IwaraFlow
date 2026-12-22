import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:iwara_flow/core/utils/format_utils.dart';
import 'package:iwara_flow/data/models/video_source.dart';
import 'package:iwara_flow/features/shared/widgets/sakura_glass.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

class _PlayerCore extends ChangeNotifier {
  _PlayerCore({
    required this.title,
    required this.sources,
    required this.mediaHeaders,
    required this.initialQuality,
    required this.initialSpeed,
    this.localFilePath,
    this.onRequestFreshSources,
  }) : _speed = initialSpeed;

  static const MethodChannel _deviceChannel = MethodChannel(
    'com.iwaraflow.iwara_flow/player_device',
  );

  final String title;
  List<VideoSource> sources;
  final Map<String, String> mediaHeaders;
  final String initialQuality;
  final double initialSpeed;
  final String? localFilePath;
  final Future<List<VideoSource>> Function()? onRequestFreshSources;

  VideoPlayerController? _controller;
  int _selectedSourceIndex = 0;
  double _speed;
  double _volume = 1.0;
  double _brightness = 1.0;
  bool _useFallbackBrightnessOverlay = false;
  bool _hasCustomNativeBrightness = false;
  int _brightnessEpoch = 0;
  int _volumeEpoch = 0;
  bool _usingNativeVolume = false;
  bool _isLocked = false;
  bool _isInitializing = true;
  String? _error;
  bool _disposed = false;

  VideoPlayerController? get controller => _controller;
  int get selectedSourceIndex => _selectedSourceIndex;
  double get speed => _speed;
  double get volume => _volume;
  double get brightness => _brightness;
  bool get useFallbackBrightnessOverlay => _useFallbackBrightnessOverlay;
  bool get _isAndroid => defaultTargetPlatform == TargetPlatform.android;
  bool get isLocked => _isLocked;
  bool get isInitializing => _isInitializing;
  String? get error => _error;
  bool get isLocal => localFilePath != null && localFilePath!.isNotEmpty;

  VideoSource? get currentSource {
    if (sources.isEmpty) return null;
    if (_selectedSourceIndex < 0 || _selectedSourceIndex >= sources.length) {
      return sources.first;
    }
    return sources[_selectedSourceIndex];
  }

  Future<void> syncDeviceLevels() async {
    if (!_isAndroid || _disposed) return;
    final bEpoch = _brightnessEpoch;
    final vEpoch = _volumeEpoch;
    var changed = false;
    try {
      final bright = await _deviceChannel.invokeMethod<double>('getBrightness');
      if (bright != null &&
          !_disposed &&
          bEpoch == _brightnessEpoch &&
          !_hasCustomNativeBrightness &&
          !_useFallbackBrightnessOverlay) {
        final next = bright.clamp(0.01, 1.0);
        if ((next - _brightness).abs() > 0.001) {
          _brightness = next;
          changed = true;
        }
      }
    } catch (_) {
      // 保留应用内亮度回退状态。
    }
    try {
      final vol = await _deviceChannel.invokeMethod<double>('getVolume');
      if (vol != null && !_disposed && vEpoch == _volumeEpoch) {
        _volume = vol.clamp(0.0, 1.0);
        _usingNativeVolume = true;
        final ctrl = _controller;
        if (ctrl != null) {
          unawaited(ctrl.setVolume(1.0));
        }
        changed = true;
      }
    } catch (_) {
      // 保留播放器实例音量回退状态。
    }
    if (changed && !_disposed) {
      notifyListeners();
    }
  }

  Future<void> init() async {
    unawaited(syncDeviceLevels());
    if (isLocal) {
      await _initializeFile(localFilePath!);
      return;
    }
    if (sources.isEmpty) {
      _isInitializing = false;
      _error = '未找到可播放的视频源';
      notifyListeners();
      return;
    }

    final idx = sources.indexWhere(
      (s) => s.name.toLowerCase() == initialQuality.toLowerCase(),
    );
    _selectedSourceIndex = idx >= 0 ? idx : 0;
    await _initializeNetwork(sources[_selectedSourceIndex].preferredPlayUrl);
  }

  Future<void> _initializeFile(String path) async {
    _isInitializing = true;
    _error = null;
    notifyListeners();

    final file = File(path);
    if (!await file.exists()) {
      _isInitializing = false;
      _error = '本地视频文件不存在：$path';
      notifyListeners();
      return;
    }

    final ctrl = VideoPlayerController.file(file);
    await _attachController(ctrl, autoPlay: true);
  }

  Future<void> _initializeNetwork(
    String url, {
    Duration? seekTo,
    bool autoPlay = true,
  }) async {
    _isInitializing = true;
    _error = null;
    notifyListeners();

    final uri = Uri.tryParse(url);
    if (uri == null || url.isEmpty) {
      _isInitializing = false;
      _error = '视频播放地址无效';
      notifyListeners();
      return;
    }

    final ctrl = VideoPlayerController.networkUrl(
      uri,
      httpHeaders: mediaHeaders,
    );
    await _attachController(ctrl, seekTo: seekTo, autoPlay: autoPlay);
  }

  Future<void> _attachController(
    VideoPlayerController ctrl, {
    Duration? seekTo,
    bool autoPlay = true,
  }) async {
    final previous = _controller;
    try {
      await ctrl.initialize();
      if (_disposed) {
        await ctrl.dispose();
        return;
      }
      await ctrl.setVolume(_usingNativeVolume ? 1.0 : _volume);
      await ctrl.setPlaybackSpeed(_speed);
      if (seekTo != null && seekTo > Duration.zero) {
        await ctrl.seekTo(seekTo);
      }
      if (autoPlay) {
        await ctrl.play();
        unawaited(WakelockPlus.enable());
      }

      _controller = ctrl;
      _isInitializing = false;
      _error = null;
      notifyListeners();

      if (previous != null) {
        Future<void>.delayed(const Duration(milliseconds: 120), () {
          previous.dispose();
        });
      }
    } catch (e) {
      await ctrl.dispose();
      if (_disposed) return;
      _isInitializing = false;
      _error = '视频加载失败：$e';
      notifyListeners();
    }
  }

  Future<void> retry() async {
    if (isLocal) {
      await _initializeFile(localFilePath!);
      return;
    }
    if (onRequestFreshSources != null) {
      try {
        _isInitializing = true;
        _error = null;
        notifyListeners();
        final fresh = await onRequestFreshSources!();
        if (_disposed) return;
        if (fresh.isNotEmpty) {
          sources = fresh;
          if (_selectedSourceIndex >= sources.length) {
            _selectedSourceIndex = 0;
          }
        }
      } catch (e) {
        _isInitializing = false;
        _error = '刷新视频直链失败：$e';
        notifyListeners();
        return;
      }
    }
    final src = currentSource;
    if (src == null) {
      _isInitializing = false;
      _error = '无可用清晰度';
      notifyListeners();
      return;
    }
    await _initializeNetwork(
      src.preferredPlayUrl,
      seekTo: _controller?.value.position,
      autoPlay: true,
    );
  }

  Future<void> switchQuality(int index) async {
    if (index < 0 || index >= sources.length || index == _selectedSourceIndex) {
      return;
    }
    final currentPos = _controller?.value.position;
    final wasPlaying = _controller?.value.isPlaying ?? true;
    _selectedSourceIndex = index;
    await _initializeNetwork(
      sources[index].preferredPlayUrl,
      seekTo: currentPos,
      autoPlay: wasPlaying,
    );
  }

  Future<void> togglePlayPause() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (ctrl.value.isPlaying) {
      await ctrl.pause();
      unawaited(WakelockPlus.disable());
    } else {
      if (ctrl.value.duration > Duration.zero &&
          ctrl.value.position >=
              ctrl.value.duration - const Duration(milliseconds: 300)) {
        await ctrl.seekTo(Duration.zero);
      }
      await ctrl.play();
      unawaited(WakelockPlus.enable());
    }
    notifyListeners();
  }

  Future<void> seekTo(Duration position) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final duration = ctrl.value.duration;
    var clamped = position;
    if (clamped < Duration.zero) clamped = Duration.zero;
    if (clamped > duration) clamped = duration;
    await ctrl.seekTo(clamped);
  }

  Future<void> setSpeed(double value) async {
    _speed = value.clamp(0.5, 3.0);
    await _controller?.setPlaybackSpeed(_speed);
    notifyListeners();
  }

  Future<void> setVolume(double value) async {
    final epoch = ++_volumeEpoch;
    _volume = value.clamp(0.0, 1.0);
    notifyListeners();
    if (_isAndroid) {
      try {
        await _deviceChannel.invokeMethod<bool>('setVolume', <String, dynamic>{
          'value': _volume,
        });
        if (_disposed || epoch != _volumeEpoch) return;
        _usingNativeVolume = true;
        final ctrl = _controller;
        if (ctrl != null) {
          unawaited(ctrl.setVolume(1.0));
        }
        return;
      } catch (_) {
        if (_disposed || epoch != _volumeEpoch) return;
        _usingNativeVolume = false;
      }
    }
    await _controller?.setVolume(_volume);
  }

  Future<void> setBrightness(double value) async {
    final epoch = ++_brightnessEpoch;
    _brightness = value.clamp(0.01, 1.0);
    if (!_isAndroid) _useFallbackBrightnessOverlay = true;
    notifyListeners();
    if (!_isAndroid) return;

    bool applied;
    try {
      applied =
          await _deviceChannel.invokeMethod<bool>(
            'setBrightness',
            <String, dynamic>{'value': _brightness},
          ) ==
          true;
    } catch (_) {
      applied = false;
    }
    // 即使手势已经结束，成功写入的窗口亮度也要在退出时恢复。
    if (applied) _hasCustomNativeBrightness = true;
    if (_disposed) {
      resetDeviceBrightness();
      return;
    }
    if (epoch != _brightnessEpoch) return;
    final fallback = !applied;
    if (_useFallbackBrightnessOverlay != fallback) {
      _useFallbackBrightnessOverlay = fallback;
      notifyListeners();
    }
  }

  void resetDeviceBrightness() {
    if (!_isAndroid || !_hasCustomNativeBrightness) return;
    _hasCustomNativeBrightness = false;
    unawaited(
      _deviceChannel.invokeMethod<void>('resetBrightness').catchError((_) {}),
    );
  }

  void setLocked(bool value) {
    if (_isLocked == value) return;
    _isLocked = value;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    resetDeviceBrightness();
    unawaited(WakelockPlus.disable());
    _controller?.dispose();
    super.dispose();
  }
}

/// 手势增强播放器：对齐 Bilibili 移动端手势逻辑：
/// - 半屏（非全屏）：单击显隐控制栏、双击播放/暂停、长按临时倍速（左右滑调速）、
///   任意区域左右滑调整进度（上滑取消，避让系统侧滑返回边缘）；左侧纵滑调亮度，右侧纵滑调音量。
/// - 横屏全屏：在半屏手势基础上支持双指捏合缩放与平移、防误触锁屏（含返回键拦截）。
enum PlayerDragMode { none, undecided, seek, brightness, volume, pinchZoom }

/// 仿 Bilibili 移动端播放器的纯手势判定与数值映射逻辑。
class BilibiliPlayerGestureLogic {
  const BilibiliPlayerGestureLogic._();

  static const double dragActivationSlop = 10.0;
  static const double horizontalEdgeGuard = 20.0;
  static const double portraitVerticalEdgeGuard = 14.0;
  static const double fullscreenVerticalEdgeGuard = 24.0;
  static const double seekCancelUpwardDelta = 56.0;
  static const double seekCancelTopEdgeY = 18.0;
  static const Duration longPressTriggerDelay = Duration(milliseconds: 350);
  static const Duration doubleTapTimeout = Duration(milliseconds: 240);
  static const double doubleTapSlop = 48.0;
  static const double longPressSlideStep = 56.0;

  /// 半屏和全屏均支持左亮度、右音量，上下边缘分别留出 14 和 24 像素。
  static PlayerDragMode resolveSingleFingerDragMode({
    required Offset delta,
    required double startX,
    required double startY,
    required double width,
    required double height,
    required bool isFullscreen,
  }) {
    if (delta.dx.abs() < dragActivationSlop &&
        delta.dy.abs() < dragActivationSlop) {
      return PlayerDragMode.undecided;
    }
    if (delta.dx.abs() >= delta.dy.abs()) {
      if (width > horizontalEdgeGuard * 2 &&
          (startX < horizontalEdgeGuard ||
              startX > width - horizontalEdgeGuard)) {
        return PlayerDragMode.none;
      }
      return PlayerDragMode.seek;
    }
    final verticalGuard = isFullscreen
        ? fullscreenVerticalEdgeGuard
        : portraitVerticalEdgeGuard;
    if (height > verticalGuard * 2 &&
        (startY < verticalGuard || startY > height - verticalGuard)) {
      return PlayerDragMode.none;
    }
    return startX < width / 2
        ? PlayerDragMode.brightness
        : PlayerDragMode.volume;
  }

  static Duration computeSeekTarget({
    required Duration startPosition,
    required Duration totalDuration,
    required double dx,
    required double width,
  }) {
    if (width <= 0 || totalDuration <= Duration.zero) {
      return Duration.zero;
    }
    final totalSec = totalDuration.inSeconds;
    final spanSeconds = totalSec < 90
        ? math.max(15.0, totalSec.toDouble())
        : math.min(totalSec * 0.4, 90.0);
    final deltaMs = ((dx / width) * spanSeconds * 1000).round();
    var target = startPosition + Duration(milliseconds: deltaMs);
    if (target < Duration.zero) target = Duration.zero;
    if (target > totalDuration) target = totalDuration;
    return target;
  }

  static bool shouldCancelSeek({
    required double startY,
    required double currentY,
  }) {
    return (startY - currentY) >= seekCancelUpwardDelta ||
        currentY <= seekCancelTopEdgeY;
  }

  static double computeLongPressInitialSpeed(double currentNormalSpeed) {
    return currentNormalSpeed >= 2.0 ? 3.0 : 2.0;
  }

  static double resolveLongPressBoostSpeed(
    double dxFromOrigin, {
    double baseBoost = 2.0,
  }) {
    if (baseBoost >= 3.0) {
      return dxFromOrigin <= -longPressSlideStep ? 2.0 : 3.0;
    }
    if (dxFromOrigin >= longPressSlideStep) return 3.0;
    if (dxFromOrigin <= -longPressSlideStep) return 1.5;
    return 2.0;
  }

  static double computePinchScale({
    required double baseScale,
    required double gestureScale,
  }) {
    return (baseScale * gestureScale).clamp(1.0, 2.5);
  }

  static Offset clampPanOffset({
    required Offset offset,
    required double scale,
    required Size viewport,
  }) {
    if (scale <= 1.01) return Offset.zero;
    final maxDx = viewport.width * (scale - 1.0) / 2;
    final maxDy = viewport.height * (scale - 1.0) / 2;
    return Offset(
      offset.dx.clamp(-maxDx, maxDx),
      offset.dy.clamp(-maxDy, maxDy),
    );
  }
}

/// 基于原始指针事件的手势状态机，彻底消除 GestureDetector 的竞技场延迟与坐标漂移。
class BilibiliPlayerGestureSurface extends StatefulWidget {
  const BilibiliPlayerGestureSurface({
    super.key,
    required this.isFullscreen,
    required this.isLocked,
    required this.viewportSize,
    this.onPointerDownInFullscreen,
    required this.onSingleTap,
    required this.onDoubleTap,
    required this.onLongPressStart,
    required this.onLongPressMove,
    required this.onLongPressEnd,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    required this.onSeekCancel,
    required this.onBrightnessStart,
    required this.onBrightnessUpdate,
    required this.onVolumeStart,
    required this.onVolumeUpdate,
    required this.onVerticalDragEnd,
    required this.onPinchStart,
    required this.onPinchUpdate,
    required this.onPinchEnd,
  });

  final bool isFullscreen;
  final bool isLocked;
  final Size viewportSize;

  /// 保留原回调名；半屏与全屏下未锁定时均同步设备状态。
  final VoidCallback? onPointerDownInFullscreen;
  final VoidCallback onSingleTap;
  final VoidCallback onDoubleTap;
  final bool Function() onLongPressStart;
  final void Function(double dxFromOrigin) onLongPressMove;
  final VoidCallback onLongPressEnd;
  final bool Function() onSeekStart;
  final void Function(double dxFromDown, double startY, double currentY)
  onSeekUpdate;
  final VoidCallback onSeekEnd;
  final VoidCallback onSeekCancel;
  final VoidCallback onBrightnessStart;
  final void Function(double cumulativeDeltaY) onBrightnessUpdate;
  final VoidCallback onVolumeStart;
  final void Function(double cumulativeDeltaY) onVolumeUpdate;
  final VoidCallback onVerticalDragEnd;
  final VoidCallback onPinchStart;
  final void Function(double scaleRatio, Offset focalDelta) onPinchUpdate;
  final VoidCallback onPinchEnd;

  @override
  State<BilibiliPlayerGestureSurface> createState() =>
      _BilibiliPlayerGestureSurfaceState();
}

class _BilibiliPlayerGestureSurfaceState
    extends State<BilibiliPlayerGestureSurface> {
  final Map<int, Offset> _activePointers = <int, Offset>{};
  int? _primaryPointerId;
  Offset _downPosition = Offset.zero;
  PlayerDragMode _dragMode = PlayerDragMode.none;
  bool _isLongPressBoosting = false;
  Timer? _longPressTimer;
  Timer? _singleTapTimer;
  Offset? _pendingTapPosition;
  double _pinchInitialDistance = 1.0;
  Offset _pinchInitialFocal = Offset.zero;

  void _cancelTimers() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _singleTapTimer?.cancel();
    _singleTapTimer = null;
    _pendingTapPosition = null;
  }

  void _handlePointerDown(PointerDownEvent event) {
    _activePointers[event.pointer] = event.localPosition;

    if (_activePointers.length == 1) {
      _primaryPointerId = event.pointer;
      _downPosition = event.localPosition;
      _dragMode = PlayerDragMode.undecided;
      _isLongPressBoosting = false;

      if (!widget.isLocked) {
        widget.onPointerDownInFullscreen?.call();
        _longPressTimer?.cancel();
        _longPressTimer = Timer(
          BilibiliPlayerGestureLogic.longPressTriggerDelay,
          () {
            if (!mounted ||
                widget.isLocked ||
                _dragMode != PlayerDragMode.undecided ||
                _activePointers.length != 1) {
              return;
            }
            _singleTapTimer?.cancel();
            _singleTapTimer = null;
            _pendingTapPosition = null;
            if (widget.onLongPressStart()) {
              _isLongPressBoosting = true;
            }
          },
        );
      }
      return;
    }

    if (_activePointers.length == 2) {
      _longPressTimer?.cancel();
      _longPressTimer = null;
      _singleTapTimer?.cancel();
      _singleTapTimer = null;
      _pendingTapPosition = null;

      if (_isLongPressBoosting) {
        _isLongPressBoosting = false;
        widget.onLongPressEnd();
      }
      if (_dragMode == PlayerDragMode.seek) {
        widget.onSeekCancel();
      } else if (_dragMode == PlayerDragMode.brightness ||
          _dragMode == PlayerDragMode.volume) {
        widget.onVerticalDragEnd();
      }

      if (widget.isFullscreen && !widget.isLocked) {
        final points = _activePointers.values.toList(growable: false);
        _pinchInitialDistance = math.max(1.0, (points[0] - points[1]).distance);
        _pinchInitialFocal = (points[0] + points[1]) / 2;
        _dragMode = PlayerDragMode.pinchZoom;
        widget.onPinchStart();
      } else {
        _dragMode = PlayerDragMode.none;
      }
    }
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_activePointers.containsKey(event.pointer)) return;
    _activePointers[event.pointer] = event.localPosition;

    if (_dragMode == PlayerDragMode.pinchZoom) {
      if (_activePointers.length >= 2) {
        final points = _activePointers.values.toList(growable: false);
        final dist = math.max(1.0, (points[0] - points[1]).distance);
        final focal = (points[0] + points[1]) / 2;
        widget.onPinchUpdate(
          dist / _pinchInitialDistance,
          focal - _pinchInitialFocal,
        );
      }
      return;
    }

    if (event.pointer != _primaryPointerId) return;

    if (_isLongPressBoosting) {
      widget.onLongPressMove(event.localPosition.dx - _downPosition.dx);
      return;
    }

    if (widget.isLocked) {
      if ((event.localPosition - _downPosition).distance >=
          BilibiliPlayerGestureLogic.dragActivationSlop) {
        _dragMode = PlayerDragMode.none;
      }
      return;
    }

    if (_dragMode == PlayerDragMode.undecided) {
      final nextMode = BilibiliPlayerGestureLogic.resolveSingleFingerDragMode(
        delta: event.localPosition - _downPosition,
        startX: _downPosition.dx,
        startY: _downPosition.dy,
        width: widget.viewportSize.width,
        height: widget.viewportSize.height,
        isFullscreen: widget.isFullscreen,
      );
      if (nextMode == PlayerDragMode.undecided) return;

      _longPressTimer?.cancel();
      _longPressTimer = null;
      _singleTapTimer?.cancel();
      _singleTapTimer = null;
      _pendingTapPosition = null;

      if (nextMode == PlayerDragMode.none) {
        _dragMode = PlayerDragMode.none;
        return;
      }
      if (nextMode == PlayerDragMode.seek) {
        if (!widget.onSeekStart()) {
          _dragMode = PlayerDragMode.none;
          return;
        }
        _dragMode = PlayerDragMode.seek;
      } else if (nextMode == PlayerDragMode.brightness) {
        _dragMode = PlayerDragMode.brightness;
        widget.onBrightnessStart();
      } else if (nextMode == PlayerDragMode.volume) {
        _dragMode = PlayerDragMode.volume;
        widget.onVolumeStart();
      }
    }

    if (_dragMode == PlayerDragMode.seek) {
      widget.onSeekUpdate(
        event.localPosition.dx - _downPosition.dx,
        _downPosition.dy,
        event.localPosition.dy,
      );
    } else if (_dragMode == PlayerDragMode.brightness) {
      widget.onBrightnessUpdate(_downPosition.dy - event.localPosition.dy);
    } else if (_dragMode == PlayerDragMode.volume) {
      widget.onVolumeUpdate(_downPosition.dy - event.localPosition.dy);
    }
  }

  void _handlePointerUp(PointerUpEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer == _primaryPointerId) {
      _longPressTimer?.cancel();
      _longPressTimer = null;
    }

    if (_isLongPressBoosting && event.pointer == _primaryPointerId) {
      _isLongPressBoosting = false;
      _dragMode = PlayerDragMode.none;
      _primaryPointerId = null;
      widget.onLongPressEnd();
      return;
    }

    if (_dragMode == PlayerDragMode.pinchZoom) {
      if (_activePointers.isEmpty) {
        _dragMode = PlayerDragMode.none;
        _primaryPointerId = null;
        widget.onPinchEnd();
      }
      return;
    }

    if (event.pointer != _primaryPointerId) return;
    _primaryPointerId = null;

    if (_dragMode == PlayerDragMode.seek) {
      _dragMode = PlayerDragMode.none;
      widget.onSeekEnd();
      return;
    }
    if (_dragMode == PlayerDragMode.brightness ||
        _dragMode == PlayerDragMode.volume) {
      _dragMode = PlayerDragMode.none;
      widget.onVerticalDragEnd();
      return;
    }
    if (_dragMode == PlayerDragMode.undecided) {
      _dragMode = PlayerDragMode.none;
      if (widget.isLocked) {
        _singleTapTimer?.cancel();
        _singleTapTimer = null;
        _pendingTapPosition = null;
        widget.onSingleTap();
        return;
      }

      if (_singleTapTimer?.isActive == true &&
          _pendingTapPosition != null &&
          (event.localPosition - _pendingTapPosition!).distance <=
              BilibiliPlayerGestureLogic.doubleTapSlop) {
        _singleTapTimer?.cancel();
        _singleTapTimer = null;
        _pendingTapPosition = null;
        widget.onDoubleTap();
      } else {
        _singleTapTimer?.cancel();
        _pendingTapPosition = event.localPosition;
        _singleTapTimer = Timer(
          BilibiliPlayerGestureLogic.doubleTapTimeout,
          () {
            _singleTapTimer = null;
            _pendingTapPosition = null;
            if (mounted) widget.onSingleTap();
          },
        );
      }
    }
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _activePointers.remove(event.pointer);
    if (event.pointer == _primaryPointerId) {
      _longPressTimer?.cancel();
      _longPressTimer = null;
    }

    if (_isLongPressBoosting && event.pointer == _primaryPointerId) {
      _isLongPressBoosting = false;
      _dragMode = PlayerDragMode.none;
      _primaryPointerId = null;
      widget.onLongPressEnd();
      return;
    }

    if (_dragMode == PlayerDragMode.pinchZoom) {
      if (_activePointers.isEmpty) {
        _dragMode = PlayerDragMode.none;
        _primaryPointerId = null;
        widget.onPinchEnd();
      }
      return;
    }

    if (event.pointer != _primaryPointerId) return;
    _primaryPointerId = null;

    if (_dragMode == PlayerDragMode.seek) {
      _dragMode = PlayerDragMode.none;
      widget.onSeekCancel();
    } else if (_dragMode == PlayerDragMode.brightness ||
        _dragMode == PlayerDragMode.volume) {
      _dragMode = PlayerDragMode.none;
      widget.onVerticalDragEnd();
    } else {
      _dragMode = PlayerDragMode.none;
    }
  }

  @override
  void dispose() {
    _cancelTimers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _handlePointerDown,
      onPointerMove: _handlePointerMove,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerCancel,
    );
  }
}

class GestureVideoPlayer extends StatefulWidget {
  const GestureVideoPlayer({
    super.key,
    required this.title,
    this.sources = const <VideoSource>[],
    this.mediaHeaders = const <String, String>{},
    this.initialQuality = 'Source',
    this.initialSpeed = 1.0,
    this.localFilePath,
    this.onRequestFreshSources,
    this.onBack,
  }) : _externalCore = null,
       isFullscreen = false;

  const GestureVideoPlayer._fullscreen({required _PlayerCore core})
    : _externalCore = core,
      title = '',
      sources = const <VideoSource>[],
      mediaHeaders = const <String, String>{},
      initialQuality = 'Source',
      initialSpeed = 1.0,
      localFilePath = null,
      onRequestFreshSources = null,
      onBack = null,
      isFullscreen = true;

  final String title;
  final List<VideoSource> sources;
  final Map<String, String> mediaHeaders;
  final String initialQuality;
  final double initialSpeed;
  final String? localFilePath;
  final Future<List<VideoSource>> Function()? onRequestFreshSources;
  final VoidCallback? onBack;
  final _PlayerCore? _externalCore;
  final bool isFullscreen;

  @override
  State<GestureVideoPlayer> createState() => _GestureVideoPlayerState();
}

class _GestureVideoPlayerState extends State<GestureVideoPlayer> {
  late final _PlayerCore _core;
  bool _ownsCore = false;

  bool _showControls = true;
  Timer? _hideTimer;

  // 手势状态反馈
  String? _transientHint;
  IconData? _transientIcon;
  Timer? _hintTimer;
  bool _isLongPressBoosting = false;
  double _speedBeforeBoost = 1.0;
  double _baseBoostSpeed = 2.0;
  double _boostSpeed = 2.0;

  PlayerDragMode _activeOverlayDragMode = PlayerDragMode.none;
  double _dragStartLevel = 1.0;
  Duration _seekDragStartPos = Duration.zero;
  Duration? _seekDragTargetPos;
  bool _seekCancelled = false;

  // 底部 Slider 拖动时延迟 seek，仅松手提交一次。
  Duration? _sliderDragStartPos;
  Duration? _sliderDragPos;

  // 全屏双指缩放与平移
  bool _isPinching = false;
  double _videoScale = 1.0;
  Offset _videoOffset = Offset.zero;
  double _pinchBaseScale = 1.0;
  Offset _pinchBaseOffset = Offset.zero;

  @override
  void initState() {
    super.initState();
    if (widget._externalCore != null) {
      _core = widget._externalCore!;
      _ownsCore = false;
    } else {
      _core = _PlayerCore(
        title: widget.title,
        sources: widget.sources,
        mediaHeaders: widget.mediaHeaders,
        initialQuality: widget.initialQuality,
        initialSpeed: widget.initialSpeed,
        localFilePath: widget.localFilePath,
        onRequestFreshSources: widget.onRequestFreshSources,
      );
      _ownsCore = true;
      _core.init();
    }
    _core.addListener(_onCoreChanged);
    _restartHideTimer();
  }

  @override
  void didUpdateWidget(covariant GestureVideoPlayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_ownsCore &&
        widget.sources.isNotEmpty &&
        oldWidget.sources != widget.sources) {
      _core.sources = widget.sources;
      if (_core.controller == null) {
        _core.init();
      }
    }
  }

  void _onCoreChanged() {
    if (!mounted) return;
    setState(() {
      if (_core.controller == null || _core.isLocked || _core.error != null) {
        _sliderDragStartPos = null;
        _sliderDragPos = null;
      }
    });
  }

  void _clearSliderDrag({bool restartTimer = true}) {
    if (!mounted) return;
    if (_sliderDragPos == null && _sliderDragStartPos == null) return;
    setState(() {
      _sliderDragStartPos = null;
      _sliderDragPos = null;
    });
    if (restartTimer) _restartHideTimer();
  }

  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 3500), () {
      if (!mounted || _sliderDragPos != null) return;
      final playing = _core.controller?.value.isPlaying ?? false;
      if ((playing || _core.isLocked) && _showControls) {
        setState(() => _showControls = false);
      }
    });
  }

  void _showTransientHint(String text, {IconData? icon}) {
    _hintTimer?.cancel();
    setState(() {
      _transientHint = text;
      _transientIcon = icon;
    });
    _hintTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) {
        setState(() {
          _transientHint = null;
          _transientIcon = null;
        });
      }
    });
  }

  void _endLongPressBoost() {
    if (!_isLongPressBoosting) return;
    _isLongPressBoosting = false;
    _core.setSpeed(_speedBeforeBoost);
    setState(() {});
  }

  Future<void> _enterFullscreen() async {
    unawaited(_core.syncDeviceLevels());
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (!mounted) return;

    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          body: GestureVideoPlayer._fullscreen(core: _core),
        ),
      ),
    );
    _core.setLocked(false);
    await _restorePortraitSystemUi();
  }

  Future<void> _exitFullscreen() async {
    _core.setLocked(false);
    await _restorePortraitSystemUi();
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _restorePortraitSystemUi() async {
    await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.portraitUp,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  void _openQualityPicker() {
    if (_core.sources.isEmpty) return;
    _openPicker(
      title: '选择播放清晰度',
      icon: Icons.hd_outlined,
      options: [for (final source in _core.sources) source.name],
      selectedIndex: _core.selectedSourceIndex,
      onSelected: _core.switchQuality,
    );
  }

  void _openSpeedPicker() {
    const speeds = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];
    _openPicker(
      title: '选择播放倍速',
      icon: Icons.speed_rounded,
      options: [for (final speed in speeds) '${speed}x'],
      selectedIndex: speeds.indexWhere((s) => (_core.speed - s).abs() < 0.01),
      onSelected: (index) => _core.setSpeed(speeds[index]),
    );
  }

  void _openPicker({
    required String title,
    required IconData icon,
    required List<String> options,
    required int selectedIndex,
    required ValueChanged<int> onSelected,
  }) {
    final colors = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SakuraGlassSurface(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SakuraSheetHandle(),
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    title,
                    style: Theme.of(ctx).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                for (final (index, label) in options.indexed)
                  ListTile(
                    shape: const StadiumBorder(),
                    selected: index == selectedIndex,
                    selectedTileColor: colors.secondaryContainer,
                    selectedColor: colors.onSecondaryContainer,
                    leading: Icon(icon),
                    title: Text(label),
                    trailing: index == selectedIndex
                        ? const Icon(Icons.check_rounded)
                        : null,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      onSelected(index);
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _hintTimer?.cancel();
    _core.removeListener(_onCoreChanged);
    if (_ownsCore) {
      _core.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = _core.controller;
    final theme = Theme.of(context);
    final playerContent = LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final hudVisible = !_core.isLocked && _showControls && ctrl != null;
        final showSeekOverlay =
            _activeOverlayDragMode == PlayerDragMode.seek &&
            _seekDragTargetPos != null &&
            ctrl != null;
        final showSliderPreview = _sliderDragPos != null && ctrl != null;
        final showBarOverlay =
            _activeOverlayDragMode == PlayerDragMode.brightness ||
            _activeOverlayDragMode == PlayerDragMode.volume;
        final showMiniBar =
            ((!_showControls && !_core.isLocked) || showSeekOverlay) &&
            ctrl != null &&
            ctrl.value.isInitialized;
        final showLockButton =
            widget.isFullscreen &&
            _showControls &&
            !_isLongPressBoosting &&
            !showSeekOverlay &&
            !showBarOverlay;

        return Container(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              if (ctrl != null && ctrl.value.isInitialized)
                ClipRect(
                  key: const ValueKey<String>('player_video_layer'),
                  child: Transform.translate(
                    offset: widget.isFullscreen ? _videoOffset : Offset.zero,
                    child: Transform.scale(
                      scale: widget.isFullscreen ? _videoScale : 1.0,
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: ctrl.value.aspectRatio > 0
                              ? ctrl.value.aspectRatio
                              : 16 / 9,
                          child: VideoPlayer(ctrl),
                        ),
                      ),
                    ),
                  ),
                ),

              // 仅在用户调节亮度且原生控制不可用时叠加遮罩。
              if (_core.useFallbackBrightnessOverlay && _core.brightness < 0.99)
                IgnorePointer(
                  key: const ValueKey<String>('player_brightness_fallback'),
                  child: Container(
                    color: Colors.black.withValues(
                      alpha: (1.0 - _core.brightness) * 0.85,
                    ),
                  ),
                ),

              // Bilibili 手势状态机（原始指针事件驱动，无手势竞技场延迟）
              Positioned.fill(
                key: const ValueKey<String>('player_gesture_surface'),
                child: BilibiliPlayerGestureSurface(
                  isFullscreen: widget.isFullscreen,
                  isLocked: _core.isLocked,
                  viewportSize: viewport,
                  onPointerDownInFullscreen: () {
                    unawaited(_core.syncDeviceLevels());
                  },
                  onSingleTap: () {
                    if (_sliderDragPos != null) return;
                    setState(() => _showControls = !_showControls);
                    if (_showControls) _restartHideTimer();
                  },
                  onDoubleTap: () {
                    final v = _core.controller?.value;
                    if (v == null || !v.isInitialized) return;
                    final willPlay = !v.isPlaying;
                    _core.togglePlayPause();
                    if (willPlay) {
                      setState(() => _showControls = false);
                    } else {
                      _hideTimer?.cancel();
                      setState(() => _showControls = true);
                    }
                    _showTransientHint(
                      willPlay ? '继续播放' : '已暂停',
                      icon: willPlay
                          ? Icons.play_arrow_rounded
                          : Icons.pause_rounded,
                    );
                  },
                  onLongPressStart: () {
                    final v = _core.controller?.value;
                    if (v == null || !v.isInitialized || !v.isPlaying) {
                      return false;
                    }
                    HapticFeedback.lightImpact();
                    _hideTimer?.cancel();
                    _speedBeforeBoost = _core.speed;
                    _baseBoostSpeed =
                        BilibiliPlayerGestureLogic.computeLongPressInitialSpeed(
                          _core.speed,
                        );
                    _boostSpeed = _baseBoostSpeed;
                    _isLongPressBoosting = true;
                    _showControls = false;
                    _core.setSpeed(_boostSpeed);
                    setState(() {});
                    return true;
                  },
                  onLongPressMove: (dxFromOrigin) {
                    if (!_isLongPressBoosting) return;
                    final next =
                        BilibiliPlayerGestureLogic.resolveLongPressBoostSpeed(
                          dxFromOrigin,
                          baseBoost: _baseBoostSpeed,
                        );
                    if ((next - _boostSpeed).abs() > 0.01) {
                      HapticFeedback.selectionClick();
                      setState(() => _boostSpeed = next);
                      _core.setSpeed(next);
                    }
                  },
                  onLongPressEnd: _endLongPressBoost,
                  onSeekStart: () {
                    final v = _core.controller?.value;
                    if (v == null ||
                        !v.isInitialized ||
                        v.duration <= Duration.zero) {
                      return false;
                    }
                    _hideTimer?.cancel();
                    setState(() {
                      _activeOverlayDragMode = PlayerDragMode.seek;
                      _showControls = false;
                      _seekDragStartPos = v.position;
                      _seekDragTargetPos = v.position;
                      _seekCancelled = false;
                    });
                    return true;
                  },
                  onSeekUpdate: (dxFromDown, startY, currentY) {
                    final v = _core.controller?.value;
                    if (v == null || !v.isInitialized || viewport.width <= 0) {
                      return;
                    }
                    final nextTarget =
                        BilibiliPlayerGestureLogic.computeSeekTarget(
                          startPosition: _seekDragStartPos,
                          totalDuration: v.duration,
                          dx: dxFromDown,
                          width: viewport.width,
                        );
                    final nextCancelled =
                        BilibiliPlayerGestureLogic.shouldCancelSeek(
                          startY: startY,
                          currentY: currentY,
                        );
                    if (nextCancelled != _seekCancelled) {
                      HapticFeedback.selectionClick();
                    }
                    setState(() {
                      _seekDragTargetPos = nextTarget;
                      _seekCancelled = nextCancelled;
                    });
                  },
                  onSeekEnd: () {
                    if (!_seekCancelled && _seekDragTargetPos != null) {
                      _core.seekTo(_seekDragTargetPos!);
                    }
                    setState(() {
                      _activeOverlayDragMode = PlayerDragMode.none;
                      _seekDragTargetPos = null;
                      _seekCancelled = false;
                    });
                  },
                  onSeekCancel: () {
                    setState(() {
                      _activeOverlayDragMode = PlayerDragMode.none;
                      _seekDragTargetPos = null;
                      _seekCancelled = false;
                    });
                  },
                  onBrightnessStart: () {
                    _hideTimer?.cancel();
                    _dragStartLevel = _core.brightness;
                    setState(() {
                      _activeOverlayDragMode = PlayerDragMode.brightness;
                      _showControls = false;
                    });
                  },
                  onBrightnessUpdate: (cumulativeDeltaY) {
                    if (viewport.height <= 0) return;
                    final next =
                        (_dragStartLevel +
                                cumulativeDeltaY /
                                    math.max(120.0, viewport.height * 0.68))
                            .clamp(0.01, 1.0);
                    unawaited(_core.setBrightness(next));
                  },
                  onVolumeStart: () {
                    _hideTimer?.cancel();
                    _dragStartLevel = _core.volume;
                    setState(() {
                      _activeOverlayDragMode = PlayerDragMode.volume;
                      _showControls = false;
                    });
                  },
                  onVolumeUpdate: (cumulativeDeltaY) {
                    if (viewport.height <= 0) return;
                    final next =
                        (_dragStartLevel +
                                cumulativeDeltaY /
                                    math.max(120.0, viewport.height * 0.68))
                            .clamp(0.0, 1.0);
                    _core.setVolume(next);
                  },
                  onVerticalDragEnd: () {
                    setState(() {
                      _activeOverlayDragMode = PlayerDragMode.none;
                    });
                  },
                  onPinchStart: () {
                    _hideTimer?.cancel();
                    _pinchBaseScale = _videoScale;
                    _pinchBaseOffset = _videoOffset;
                    setState(() {
                      _isPinching = true;
                      _activeOverlayDragMode = PlayerDragMode.pinchZoom;
                      _showControls = false;
                    });
                  },
                  onPinchUpdate: (scaleRatio, focalDelta) {
                    final nextScale =
                        BilibiliPlayerGestureLogic.computePinchScale(
                          baseScale: _pinchBaseScale,
                          gestureScale: scaleRatio,
                        );
                    final nextOffset =
                        BilibiliPlayerGestureLogic.clampPanOffset(
                          offset: _pinchBaseOffset + focalDelta,
                          scale: nextScale,
                          viewport: viewport,
                        );
                    setState(() {
                      _videoScale = nextScale;
                      _videoOffset = nextOffset;
                    });
                    _showTransientHint(
                      '画面缩放 ${(nextScale * 100).round()}%',
                      icon: Icons.pinch_rounded,
                    );
                  },
                  onPinchEnd: () {
                    setState(() {
                      _isPinching = false;
                      _activeOverlayDragMode = PlayerDragMode.none;
                      if (_videoScale <= 1.03) {
                        _videoScale = 1.0;
                        _videoOffset = Offset.zero;
                      }
                    });
                  },
                ),
              ),

              if (_core.isInitializing)
                const IgnorePointer(
                  key: ValueKey<String>('player_loading_overlay'),
                  child: Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  ),
                ),

              if (_core.error != null)
                Center(
                  key: const ValueKey<String>('player_error_overlay'),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        const Icon(
                          Icons.error_outline_rounded,
                          color: Colors.white70,
                          size: 38,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          _core.error!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white),
                        ),
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _core.retry,
                          icon: const Icon(Icons.refresh_rounded),
                          label: const Text('重试加载'),
                        ),
                      ],
                    ),
                  ),
                ),

              if ((_core.isInitializing || _core.error != null) &&
                  (widget.isFullscreen || widget.onBack != null))
                Positioned(
                  key: const ValueKey<String>('player_error_back'),
                  top: 4,
                  left: 4,
                  child: IconButton(
                    color: Colors.white,
                    icon: const Icon(Icons.arrow_back_rounded),
                    onPressed: widget.isFullscreen
                        ? _exitFullscreen
                        : widget.onBack,
                  ),
                ),

              // 长按倍速提示（档位高亮 + 左右滑调速）
              if (_isLongPressBoosting)
                Positioned(
                  key: const ValueKey<String>('player_boost_pill'),
                  top: 16,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: Center(
                      child: _LongPressBoostPill(
                        activeSpeed: _boostSpeed,
                        baseBoostSpeed: _baseBoostSpeed,
                        accentColor: theme.colorScheme.primary,
                      ),
                    ),
                  ),
                ),

              // 进度拖拽 / Slider 拖动预览提示（全部透传点击，避免遮挡双击/单击）
              if (showSeekOverlay)
                IgnorePointer(
                  key: const ValueKey<String>('player_center_overlay'),
                  child: Center(
                    child: _seekCancelled
                        ? const _FloatingPill(
                            icon: Icons.close_rounded,
                            text: '松手取消进度调整',
                            backgroundColor: Color(0xAD9F1239),
                          )
                        : _SeekPreviewPill(
                            target: _seekDragTargetPos!,
                            start: _seekDragStartPos,
                            duration: ctrl.value.duration,
                            accentColor: theme.colorScheme.primary,
                            showCancelHint: true,
                          ),
                  ),
                )
              else if (showSliderPreview)
                IgnorePointer(
                  key: const ValueKey<String>('player_center_overlay'),
                  child: Center(
                    child: _SeekPreviewPill(
                      target: _sliderDragPos!,
                      start: _sliderDragStartPos ?? ctrl.value.position,
                      duration: ctrl.value.duration,
                      accentColor: theme.colorScheme.primary,
                      showCancelHint: false,
                    ),
                  ),
                )
              else if (showBarOverlay)
                IgnorePointer(
                  key: const ValueKey<String>('player_center_overlay'),
                  child: Center(
                    child: _LevelBarPill(
                      icon: _activeOverlayDragMode == PlayerDragMode.brightness
                          ? Icons.brightness_6_rounded
                          : (_core.volume <= 0.01
                                ? Icons.volume_off_rounded
                                : Icons.volume_up_rounded),
                      value: _activeOverlayDragMode == PlayerDragMode.brightness
                          ? _core.brightness
                          : _core.volume,
                      label: _activeOverlayDragMode == PlayerDragMode.brightness
                          ? '${(_core.brightness * 100).round()}%'
                          : '${(_core.volume * 100).round()}%',
                      accentColor: theme.colorScheme.primary,
                    ),
                  ),
                )
              else if (_transientHint != null && !_isLongPressBoosting)
                IgnorePointer(
                  key: const ValueKey<String>('player_center_overlay'),
                  child: Center(
                    child: _FloatingPill(
                      icon: _transientIcon,
                      text: _transientHint!,
                    ),
                  ),
                ),

              // 全屏放大后提供还原画面快捷按钮
              if (widget.isFullscreen && _videoScale > 1.02 && !_isPinching)
                Positioned(
                  key: const ValueKey<String>('player_reset_zoom'),
                  bottom: _showControls && !_core.isLocked ? 78 : 18,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: GestureDetector(
                      onTap: () => setState(() {
                        _videoScale = 1.0;
                        _videoOffset = Offset.zero;
                      }),
                      child: const _FloatingPill(
                        icon: Icons.zoom_out_map_rounded,
                        text: '还原画面',
                      ),
                    ),
                  ),
                ),

              // 隐藏控制栏或手势拖拽进度时的底部迷你进度条
              if (showMiniBar)
                Positioned(
                  key: const ValueKey<String>('player_mini_bar'),
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: ValueListenableBuilder<VideoPlayerValue>(
                      valueListenable: ctrl,
                      builder: (context, value, _) {
                        final durMs = value.duration.inMilliseconds;
                        final displayPos = showSeekOverlay
                            ? (_seekCancelled
                                  ? _seekDragStartPos
                                  : _seekDragTargetPos!)
                            : value.position;
                        final progress = durMs > 0
                            ? (displayPos.inMilliseconds / durMs).clamp(
                                0.0,
                                1.0,
                              )
                            : 0.0;
                        return LinearProgressIndicator(
                          value: progress,
                          minHeight: showSeekOverlay ? 3.5 : 2,
                          backgroundColor: Colors.white24,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            showSeekOverlay && _seekCancelled
                                ? const Color(0xFFEF4444)
                                : theme.colorScheme.primary,
                          ),
                        );
                      },
                    ),
                  ),
                ),

              // 控制栏 HUD（平滑淡入淡出）
              if (ctrl != null && !_core.isLocked)
                IgnorePointer(
                  key: const ValueKey<String>('player_hud_layer'),
                  ignoring: !hudVisible,
                  child: AnimatedOpacity(
                    opacity: hudVisible ? 1 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: BilibiliPlayerHud(
                      valueListenable: ctrl,
                      title: _core.title,
                      speed: _core.speed,
                      qualityLabel: _core.currentSource?.name ?? '画质',
                      showQualityButton:
                          !_core.isLocal && _core.sources.isNotEmpty,
                      isFullscreen: widget.isFullscreen,
                      sliderDragPos: _sliderDragPos,
                      onBack: widget.onBack,
                      onTogglePlay: () {
                        _core.togglePlayPause();
                        _restartHideTimer();
                      },
                      onToggleFullscreen: () {
                        if (widget.isFullscreen) {
                          _exitFullscreen();
                        } else {
                          _enterFullscreen();
                        }
                      },
                      onOpenQuality: _openQualityPicker,
                      onOpenSpeed: _openSpeedPicker,
                      onSliderDragStart: (pos) {
                        _hideTimer?.cancel();
                        setState(() {
                          _sliderDragStartPos = pos;
                          _sliderDragPos = pos;
                        });
                      },
                      onSliderDragChanged: (pos) {
                        setState(() => _sliderDragPos = pos);
                      },
                      onSliderDragEnd: (pos) {
                        unawaited(_core.seekTo(pos));
                        setState(() {
                          _sliderDragStartPos = null;
                          _sliderDragPos = null;
                        });
                        _restartHideTimer();
                      },
                      onSliderDragCancel: _clearSliderDrag,
                    ),
                  ),
                ),

              // 全屏防误触锁屏/解锁悬浮按钮（对齐 Bilibili 左侧居中位置）
              if (showLockButton)
                Positioned.fill(
                  key: const ValueKey<String>('player_lock_layer'),
                  child: SafeArea(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 16),
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: const ValueKey<String>('player_lock_button'),
                            customBorder: const CircleBorder(),
                            onTap: () {
                              final nextLocked = !_core.isLocked;
                              _core.setLocked(nextLocked);
                              setState(() {
                                _showControls = true;
                                if (nextLocked) {
                                  _sliderDragStartPos = null;
                                  _sliderDragPos = null;
                                }
                              });
                              _showTransientHint(
                                nextLocked ? '已锁定屏幕手势' : '已解锁',
                                icon: nextLocked
                                    ? Icons.lock_outline_rounded
                                    : Icons.lock_open_rounded,
                              );
                              _restartHideTimer();
                            },
                            child: _PlayerGlassPill(
                              padding: const EdgeInsets.all(11),
                              child: Icon(
                                _core.isLocked
                                    ? Icons.lock_rounded
                                    : Icons.lock_open_rounded,
                                color: Colors.white,
                                size: 22,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );

    if (widget.isFullscreen) {
      return PopScope(
        canPop: !_core.isLocked,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            unawaited(_restorePortraitSystemUi());
          } else {
            setState(() => _showControls = true);
            _showTransientHint(
              '屏幕已锁定，点击左侧锁图标解锁',
              icon: Icons.lock_outline_rounded,
            );
            _restartHideTimer();
          }
        },
        child: playerContent,
      );
    }
    return playerContent;
  }
}

class _PlayerGlassPill extends StatelessWidget {
  const _PlayerGlassPill({
    required this.child,
    required this.padding,
    this.color = tint,
  });

  static const tint = Color(0x8A1E1626);
  final Widget child;
  final EdgeInsets padding;
  final Color color;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(22));
    final solid = MediaQuery.highContrastOf(context);
    final content = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: solid ? color.withAlpha(255) : color,
        borderRadius: radius,
        border: Border.all(color: const Color(0x3DFFE4EF), width: 0.7),
      ),
      child: DefaultTextStyle.merge(
        style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        child: child,
      ),
    );
    return DecoratedBox(
      decoration: const BoxDecoration(
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
            color: Color(0x33180E1E),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: solid
            ? content
            : BackdropFilter(
                filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: content,
              ),
      ),
    );
  }
}

class _LongPressBoostPill extends StatelessWidget {
  const _LongPressBoostPill({
    required this.activeSpeed,
    required this.baseBoostSpeed,
    required this.accentColor,
  });

  final double activeSpeed;
  final double baseBoostSpeed;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    final stops = baseBoostSpeed >= 3.0
        ? const <double>[2.0, 3.0]
        : const <double>[1.5, 2.0, 3.0];

    return _PlayerGlassPill(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),

      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          const Icon(Icons.fast_forward_rounded, color: Colors.white, size: 17),
          const SizedBox(width: 6),
          for (var i = 0; i < stops.length; i++) ...<Widget>[
            if (i > 0)
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  '·',
                  style: TextStyle(color: Colors.white38, fontSize: 12),
                ),
              ),
            Text(
              '${stops[i].toStringAsFixed(1)}x',
              style: TextStyle(
                color: (stops[i] - activeSpeed).abs() < 0.01
                    ? accentColor
                    : Colors.white54,
                fontWeight: (stops[i] - activeSpeed).abs() < 0.01
                    ? FontWeight.w800
                    : FontWeight.w500,
                fontSize: 13,
              ),
            ),
          ],
          const SizedBox(width: 8),
          const Flexible(
            child: Text(
              '倍速播放中 · 左右滑调速',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 12,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _FloatingPill extends StatelessWidget {
  const _FloatingPill({
    this.icon,
    required this.text,
    this.backgroundColor = _PlayerGlassPill.tint,
  });

  final IconData? icon;
  final String text;
  final Color backgroundColor;

  @override
  Widget build(BuildContext context) {
    return _PlayerGlassPill(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      color: backgroundColor,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (icon != null) ...<Widget>[
            Icon(icon, color: Colors.white, size: 18),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              text,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SeekPreviewPill extends StatelessWidget {
  const _SeekPreviewPill({
    required this.target,
    required this.start,
    required this.duration,
    required this.accentColor,
    required this.showCancelHint,
  });

  final Duration target;
  final Duration start;
  final Duration duration;
  final Color accentColor;
  final bool showCancelHint;

  @override
  Widget build(BuildContext context) {
    final diffSec = (target - start).inSeconds;
    final deltaText = diffSec >= 0 ? '+${diffSec}s' : '${diffSec}s';
    final durMs = duration.inMilliseconds;
    final progress = durMs > 0
        ? (target.inMilliseconds / durMs).clamp(0.0, 1.0)
        : 0.0;

    return _PlayerGlassPill(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),

      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Wrap(
            alignment: WrapAlignment.center,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: <Widget>[
              Text(
                '${FormatUtils.formatDuration(target)} / '
                '${FormatUtils.formatDuration(duration)}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: 14,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                deltaText,
                style: TextStyle(
                  color: accentColor,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: 120,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 3.5,
                backgroundColor: Colors.white24,
                valueColor: AlwaysStoppedAnimation<Color>(accentColor),
              ),
            ),
          ),
          if (showCancelHint) ...<Widget>[
            const SizedBox(height: 6),
            const Text(
              '上滑取消',
              style: TextStyle(color: Colors.white60, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }
}

class _LevelBarPill extends StatelessWidget {
  const _LevelBarPill({
    required this.icon,
    required this.value,
    required this.label,
    required this.accentColor,
  });

  final IconData icon;
  final double value;
  final String label;
  final Color accentColor;

  @override
  Widget build(BuildContext context) {
    return _PlayerGlassPill(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),

      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          SizedBox(
            width: 110,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: value.clamp(0.0, 1.0),
                minHeight: 4,
                backgroundColor: Colors.white24,
                valueColor: AlwaysStoppedAnimation<Color>(accentColor),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              fontSize: 12.5,
            ),
          ),
        ],
      ),
    );
  }
}

class BilibiliVideoProgressBar extends StatefulWidget {
  const BilibiliVideoProgressBar({
    super.key,
    required this.position,
    required this.duration,
    this.bufferedPosition = Duration.zero,
    required this.isFullscreen,
    required this.onSeekStart,
    required this.onSeekUpdate,
    required this.onSeekEnd,
    this.onSeekCancel,
  });

  final Duration position;
  final Duration duration;
  final Duration bufferedPosition;
  final bool isFullscreen;
  final ValueChanged<Duration> onSeekStart;
  final ValueChanged<Duration> onSeekUpdate;
  final ValueChanged<Duration> onSeekEnd;
  final VoidCallback? onSeekCancel;

  static Duration positionForLocalDx({
    required double dx,
    required double width,
    required Duration duration,
    required bool isFullscreen,
    required TextDirection textDirection,
  }) {
    final horizontalPadding = isFullscreen ? 12.0 : 10.0;
    final trackWidth = width - horizontalPadding * 2;
    if (trackWidth <= 0 || duration <= Duration.zero) {
      return Duration.zero;
    }
    final rawFraction = ((dx - horizontalPadding) / trackWidth).clamp(0.0, 1.0);
    final fraction = textDirection == TextDirection.rtl
        ? 1.0 - rawFraction
        : rawFraction;
    return Duration(milliseconds: (duration.inMilliseconds * fraction).round());
  }

  @override
  State<BilibiliVideoProgressBar> createState() =>
      _BilibiliVideoProgressBarState();
}

class _BilibiliVideoProgressBarState extends State<BilibiliVideoProgressBar> {
  int? _activePointerId;
  Duration? _pendingTarget;

  @override
  void dispose() {
    if (_activePointerId != null) {
      _activePointerId = null;
      _pendingTarget = null;
      // 帧结束时 State 已卸载，提前保存回调，避免访问失效的 widget。
      final cancel = widget.onSeekCancel;
      WidgetsBinding.instance.addPostFrameCallback((_) => cancel?.call());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);
    final activeColor = Theme.of(context).colorScheme.primary;
    final displayPos = _pendingTarget ?? widget.position;
    final durMs = widget.duration.inMilliseconds;
    final valueFraction = durMs > 0
        ? (displayPos.inMilliseconds / durMs).clamp(0.0, 1.0)
        : 0.0;
    final bufferedFraction = durMs > 0
        ? (widget.bufferedPosition.inMilliseconds / durMs).clamp(0.0, 1.0)
        : 0.0;
    final height = widget.isFullscreen ? 28.0 : 24.0;
    final horizontalPadding = widget.isFullscreen ? 12.0 : 10.0;
    final trackHeight = widget.isFullscreen ? 3.0 : 2.5;
    final thumbRadius =
        (widget.isFullscreen ? 6.0 : 5.0) +
        (_activePointerId != null ? 1.5 : 0.0);
    final overlayRadius = widget.isFullscreen ? 12.0 : 10.0;

    return Semantics(
      slider: true,
      value: '${(valueFraction * 100).round()}%',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          return Listener(
            behavior: HitTestBehavior.opaque,
            onPointerDown: (event) {
              if (widget.duration <= Duration.zero ||
                  _activePointerId != null ||
                  (event.kind == PointerDeviceKind.mouse &&
                      (event.buttons & kPrimaryButton) == 0)) {
                return;
              }
              final target = BilibiliVideoProgressBar.positionForLocalDx(
                dx: event.localPosition.dx,
                width: width,
                duration: widget.duration,
                isFullscreen: widget.isFullscreen,
                textDirection: textDirection,
              );
              setState(() {
                _activePointerId = event.pointer;
                _pendingTarget = target;
              });
              widget.onSeekStart(widget.position);
              widget.onSeekUpdate(target);
            },
            onPointerMove: (event) {
              if (event.pointer != _activePointerId) return;
              final target = BilibiliVideoProgressBar.positionForLocalDx(
                dx: event.localPosition.dx,
                width: width,
                duration: widget.duration,
                isFullscreen: widget.isFullscreen,
                textDirection: textDirection,
              );
              setState(() => _pendingTarget = target);
              widget.onSeekUpdate(target);
            },
            onPointerUp: (event) {
              if (event.pointer != _activePointerId) return;
              final target = BilibiliVideoProgressBar.positionForLocalDx(
                dx: event.localPosition.dx,
                width: width,
                duration: widget.duration,
                isFullscreen: widget.isFullscreen,
                textDirection: textDirection,
              );
              setState(() {
                _activePointerId = null;
                _pendingTarget = null;
              });
              widget.onSeekEnd(target);
            },
            onPointerCancel: (event) {
              if (event.pointer != _activePointerId) return;
              setState(() {
                _activePointerId = null;
                _pendingTarget = null;
              });
              widget.onSeekCancel?.call();
            },
            child: SizedBox(
              width: double.infinity,
              height: height,
              child: CustomPaint(
                painter: _VideoProgressBarPainter(
                  progress: valueFraction,
                  bufferedProgress: bufferedFraction,
                  horizontalPadding: horizontalPadding,
                  trackHeight: trackHeight,
                  thumbRadius: thumbRadius,
                  overlayRadius: overlayRadius,
                  isDragging: _activePointerId != null,
                  activeColor: activeColor,
                  textDirection: textDirection,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _VideoProgressBarPainter extends CustomPainter {
  const _VideoProgressBarPainter({
    required this.progress,
    required this.bufferedProgress,
    required this.horizontalPadding,
    required this.trackHeight,
    required this.thumbRadius,
    required this.overlayRadius,
    required this.isDragging,
    required this.activeColor,
    required this.textDirection,
  });

  final double progress;
  final double bufferedProgress;
  final double horizontalPadding;
  final double trackHeight;
  final double thumbRadius;
  final double overlayRadius;
  final bool isDragging;
  final Color activeColor;
  final TextDirection textDirection;

  @override
  void paint(Canvas canvas, Size size) {
    final trackLeft = horizontalPadding;
    final trackRight = math.max(trackLeft, size.width - horizontalPadding);
    final trackWidth = trackRight - trackLeft;
    if (trackWidth <= 0) return;

    final centerY = size.height / 2;
    final trackTop = centerY - trackHeight / 2;
    final trackRadius = Radius.circular(trackHeight / 2);

    final trackPaint = Paint()..color = Colors.white24;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(trackLeft, trackTop, trackWidth, trackHeight),
        trackRadius,
      ),
      trackPaint,
    );

    final isRtl = textDirection == TextDirection.rtl;
    if (bufferedProgress > 0) {
      final bufferedPaint = Paint()..color = Colors.white38;
      final bufferedLen = trackWidth * bufferedProgress;
      final bufferedRect = isRtl
          ? Rect.fromLTWH(
              trackRight - bufferedLen,
              trackTop,
              bufferedLen,
              trackHeight,
            )
          : Rect.fromLTWH(trackLeft, trackTop, bufferedLen, trackHeight);
      canvas.drawRRect(
        RRect.fromRectAndRadius(bufferedRect, trackRadius),
        bufferedPaint,
      );
    }

    final activeLen = trackWidth * progress;
    final activePaint = Paint()..color = activeColor;
    final activeRect = isRtl
        ? Rect.fromLTWH(
            trackRight - activeLen,
            trackTop,
            activeLen,
            trackHeight,
          )
        : Rect.fromLTWH(trackLeft, trackTop, activeLen, trackHeight);
    if (activeLen > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(activeRect, trackRadius),
        activePaint,
      );
    }

    final thumbX = isRtl ? trackRight - activeLen : trackLeft + activeLen;
    final thumbCenter = Offset(thumbX, centerY);
    if (isDragging) {
      canvas.drawCircle(
        thumbCenter,
        overlayRadius,
        Paint()..color = activeColor.withValues(alpha: 0.22),
      );
    }
    canvas.drawCircle(thumbCenter, thumbRadius, activePaint);
  }

  @override
  bool shouldRepaint(covariant _VideoProgressBarPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.bufferedProgress != bufferedProgress ||
        oldDelegate.horizontalPadding != horizontalPadding ||
        oldDelegate.trackHeight != trackHeight ||
        oldDelegate.thumbRadius != thumbRadius ||
        oldDelegate.overlayRadius != overlayRadius ||
        oldDelegate.isDragging != isDragging ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.textDirection != textDirection;
  }
}

class BilibiliPlayerHud extends StatelessWidget {
  const BilibiliPlayerHud({
    super.key,
    required this.valueListenable,
    required this.title,
    required this.speed,
    this.qualityLabel,
    this.showQualityButton = false,
    required this.isFullscreen,
    this.sliderDragPos,
    this.onBack,
    required this.onTogglePlay,
    required this.onToggleFullscreen,
    required this.onOpenQuality,
    required this.onOpenSpeed,
    required this.onSliderDragStart,
    required this.onSliderDragChanged,
    required this.onSliderDragEnd,
    this.onSliderDragCancel,
  });

  final ValueListenable<VideoPlayerValue> valueListenable;
  final String title;
  final double speed;
  final String? qualityLabel;
  final bool showQualityButton;
  final bool isFullscreen;
  final Duration? sliderDragPos;
  final VoidCallback? onBack;
  final VoidCallback onTogglePlay;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onOpenQuality;
  final VoidCallback onOpenSpeed;
  final ValueChanged<Duration> onSliderDragStart;
  final ValueChanged<Duration> onSliderDragChanged;
  final ValueChanged<Duration> onSliderDragEnd;
  final VoidCallback? onSliderDragCancel;

  Widget _wrapSafeArea(
    Widget child, {
    required bool top,
    required bool bottom,
  }) {
    if (!isFullscreen) return child;
    return SafeArea(top: top, bottom: bottom, child: child);
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<VideoPlayerValue>(
      valueListenable: valueListenable,
      builder: (context, value, _) {
        final duration = value.duration;
        final position = sliderDragPos ?? value.position;
        var bufferedEnd = Duration.zero;
        for (final range in value.buffered) {
          if (range.end > bufferedEnd) {
            bufferedEnd = range.end;
          }
        }

        final topBar = Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(
            children: <Widget>[
              if (isFullscreen || onBack != null)
                IconButton(
                  color: Colors.white,
                  icon: const Icon(Icons.arrow_back_rounded),
                  onPressed: isFullscreen ? onToggleFullscreen : onBack,
                ),
              if (isFullscreen)
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              else
                const Spacer(),
            ],
          ),
        );

        final sliderWidget = BilibiliVideoProgressBar(
          key: const ValueKey<String>('player_progress_bar'),
          position: position,
          duration: duration,
          bufferedPosition: bufferedEnd,
          isFullscreen: isFullscreen,
          onSeekStart: onSliderDragStart,
          onSeekUpdate: onSliderDragChanged,
          onSeekEnd: onSliderDragEnd,
          onSeekCancel: onSliderDragCancel,
        );

        final buttonStyle = isFullscreen
            ? TextButton.styleFrom(foregroundColor: Colors.white)
            : TextButton.styleFrom(
                foregroundColor: Colors.white,
                minimumSize: const Size(0, 32),
                padding: const EdgeInsets.symmetric(horizontal: 8),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              );
        final iconConstraints = BoxConstraints(
          minWidth: isFullscreen ? 42 : 34,
          minHeight: isFullscreen ? 40 : 34,
        );

        final bottomBar = Padding(
          padding: EdgeInsets.fromLTRB(8, 0, 8, isFullscreen ? 6 : 2),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              sliderWidget,
              SizedBox(
                height: isFullscreen ? 40 : 34,
                child: Row(
                  children: <Widget>[
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: iconConstraints,
                      iconSize: isFullscreen ? 24 : 21,
                      color: Colors.white,
                      icon: Icon(
                        value.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      onPressed: onTogglePlay,
                    ),
                    const SizedBox(width: 2),
                    Expanded(
                      child: Text(
                        '${FormatUtils.formatDuration(position)} / '
                        '${FormatUtils.formatDuration(duration)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                    TextButton(
                      style: buttonStyle,
                      onPressed: onOpenSpeed,
                      child: Text(
                        '${speed}x',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                    if (showQualityButton)
                      TextButton(
                        style: buttonStyle,
                        onPressed: onOpenQuality,
                        child: Text(
                          qualityLabel ?? '画质',
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    IconButton(
                      padding: EdgeInsets.zero,
                      constraints: iconConstraints,
                      iconSize: isFullscreen ? 24 : 21,
                      color: Colors.white,
                      icon: Icon(
                        isFullscreen
                            ? Icons.fullscreen_exit_rounded
                            : Icons.fullscreen_rounded,
                      ),
                      onPressed: onToggleFullscreen,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );

        return Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // 纯视觉渐变背景，绝不拦截任何点击或滑动手势。
            const IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      Color(0xAA000000),
                      Colors.transparent,
                      Colors.transparent,
                      Color(0xCC000000),
                    ],
                    stops: <double>[0.0, 0.28, 0.65, 1.0],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _wrapSafeArea(topBar, top: true, bottom: false),
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: _wrapSafeArea(bottomBar, top: false, bottom: true),
            ),
          ],
        );
      },
    );
  }
}
