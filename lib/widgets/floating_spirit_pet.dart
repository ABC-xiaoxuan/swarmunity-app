import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/mobile_theme.dart';
import '../core/pet_sprite_cache.dart';
import '../models/pet_models.dart';

/// 播放开源 `vlln/whale-girl` (MIT) 水平 256×256 精灵图帧动画 + 轻量 6 套节日头饰叠加层。
/// 绝不自绘鱼身，100% 复用节点按需下载并本地缓存的开源 PNG 精灵图。
class WhaleGirlSpriteView extends StatefulWidget {
  const WhaleGirlSpriteView({
    super.key,
    required this.spriteCache,
    required this.animState,
    required this.festivalId,
    this.size = 76,
    this.flipX = false,
    this.active = true,
  });

  final PetSpriteCache spriteCache;
  final String animState;
  final String festivalId;
  final double size;
  final bool flipX;
  final bool active;

  @override
  State<WhaleGirlSpriteView> createState() => _WhaleGirlSpriteViewState();
}

class _WhaleGirlSpriteViewState extends State<WhaleGirlSpriteView>
    with WidgetsBindingObserver {
  ui.Image? _image;
  Timer? _frameTimer;
  Timer? _motionTimer;
  int _frameIndex = 0;
  bool _pingPongForward = true;
  bool _appForeground = true;
  /// 低功耗步进相位（空闲态 ~6 FPS、互动态 ~12 FPS），替代 120Hz 满频 Ticker，
  /// 将待机 GPU 提交频率降低约 90%+，并允许 LTPO 高刷屏自动回落低刷新率省电。
  final ValueNotifier<int> _motionTick = ValueNotifier<int>(0);
  int _motionIntervalMs = 0;

  WhaleGirlAnimSpec get _spec =>
      kWhaleGirlAnims[widget.animState] ?? kWhaleGirlAnims['idle']!;

  bool get _shouldAnimate => widget.active && _appForeground;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadSprite();
    _syncAnimationRunning();
  }

  int _desiredMotionIntervalMs() {
    final m = _spec.motion;
    if (m == 'shake' || m == 'tilt') return 80; // ~12.5 FPS 轻快互动
    if (m == 'float' || m == 'wiggle') return 120; // ~8.3 FPS 柔和浮动
    return 180; // ~5.5 FPS 极低功耗静态呼吸
  }

  void _syncAnimationRunning() {
    if (_shouldAnimate) {
      final targetMs = _desiredMotionIntervalMs();
      if (_motionTimer == null || _motionIntervalMs != targetMs) {
        _motionTimer?.cancel();
        _motionIntervalMs = targetMs;
        _motionTimer = Timer.periodic(Duration(milliseconds: targetMs), (_) {
          if (!mounted || !_shouldAnimate) return;
          _motionTick.value = (_motionTick.value + 1) % 24;
        });
      }
      if (_frameTimer == null) {
        _scheduleNextFrame();
      }
    } else {
      _motionTimer?.cancel();
      _motionTimer = null;
      _motionIntervalMs = 0;
      _frameTimer?.cancel();
      _frameTimer = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final fg = state == AppLifecycleState.resumed;
    if (fg != _appForeground) {
      _appForeground = fg;
      _syncAnimationRunning();
    }
  }

  @override
  void didUpdateWidget(covariant WhaleGirlSpriteView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animState != widget.animState ||
        oldWidget.spriteCache != widget.spriteCache) {
      _frameIndex = 0;
      _pingPongForward = true;
      _loadSprite();
      _frameTimer?.cancel();
      _frameTimer = null;
      _syncAnimationRunning();
    } else if (oldWidget.active != widget.active) {
      _syncAnimationRunning();
    }
  }

  Future<void> _loadSprite() async {
    final targetState = widget.animState;
    final img = await widget.spriteCache.getSprite(targetState);
    if (!mounted || widget.animState != targetState) return;
    setState(() => _image = img);
  }

  void _scheduleNextFrame() {
    _frameTimer?.cancel();
    _frameTimer = null;
    if (!_shouldAnimate) return;
    final spec = _spec;
    if (spec.frames <= 1) return;

    int delayMs;
    if (spec.playback == 'blink') {
      // 自然眨眼节奏：睁眼停留 ~3.2s，半闭 90ms，闭眼 120ms
      delayMs = _frameIndex == 0
          ? 3000
          : _frameIndex == 1
              ? 95
              : 130;
    } else {
      delayMs = (1000 / spec.fps).round().clamp(110, 1200);
    }

    _frameTimer = Timer(Duration(milliseconds: delayMs), () {
      if (!mounted) return;
      setState(() {
        if (spec.playback == 'pingpong') {
          if (_pingPongForward) {
            if (_frameIndex + 1 < spec.frames) {
              _frameIndex++;
            } else {
              _pingPongForward = false;
              _frameIndex = math.max(0, spec.frames - 2);
            }
          } else {
            if (_frameIndex - 1 >= 0) {
              _frameIndex--;
            } else {
              _pingPongForward = true;
              _frameIndex = math.min(spec.frames - 1, 1);
            }
          }
        } else if (spec.playback == 'once') {
          if (_frameIndex + 1 < spec.frames) {
            _frameIndex++;
          } else {
            return;
          }
        } else {
          _frameIndex = (_frameIndex + 1) % spec.frames;
        }
      });
      _scheduleNextFrame();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _frameTimer?.cancel();
    _motionTimer?.cancel();
    _motionTick.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final spec = _spec;
    final img = _image;
    final showHat = widget.festivalId.isNotEmpty &&
        widget.festivalId != 'none' &&
        widget.animState != 'sleep' &&
        widget.animState != 'drag';

    return RepaintBoundary(
      child: ValueListenableBuilder<int>(
        valueListenable: _motionTick,
        builder: (context, step, child) {
          final t = (step / 24.0) * 2 * math.pi;
          double dx = 0;
          double dy = 0;
          double angle = 0;
          switch (spec.motion) {
            case 'float':
              dy = math.sin(t) * 2.6;
            case 'tilt':
              angle = math.sin(t * 2) * 0.13;
            case 'shake':
              dx = math.sin(t * 4) * 2.2;
            case 'wiggle':
              angle = math.sin(t * 1.5) * 0.055;
            default:
              dy = math.sin(t) * 1.2;
          }

          return Transform.translate(
            offset: Offset(dx, dy),
            child: Transform.rotate(
              angle: angle,
              child: child,
            ),
          );
        },
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (img != null)
              Transform.flip(
                flipX: widget.flipX,
                child: CustomPaint(
                  size: Size.square(widget.size),
                  painter: _SpriteFramePainter(
                    image: img,
                    frameCount: spec.frames,
                    frameIndex: _frameIndex.clamp(0, spec.frames - 1),
                  ),
                ),
              )
            else
              Container(
                width: widget.size * 0.72,
                height: widget.size * 0.72,
                decoration: BoxDecoration(
                  color: MobileTheme.bgCard.withValues(alpha: 0.92),
                  shape: BoxShape.circle,
                  border: Border.all(color: MobileTheme.border),
                ),
                alignment: Alignment.center,
                child: Text(
                  '🐳',
                  style: TextStyle(fontSize: widget.size * 0.36),
                ),
              ),
            if (showHat)
              Positioned(
                top: -widget.size * 0.10,
                child: IgnorePointer(
                  child: CustomPaint(
                    size: Size(widget.size * 0.56, widget.size * 0.34),
                    painter: _FestivalHatPainter(themeId: widget.festivalId),
                  ),
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }
}

class _SpriteFramePainter extends CustomPainter {
  const _SpriteFramePainter({
    required this.image,
    required this.frameCount,
    required this.frameIndex,
  });

  final ui.Image image;
  final int frameCount;
  final int frameIndex;

  @override
  void paint(Canvas canvas, Size size) {
    final safeFrames = frameCount <= 0 ? 1 : frameCount;
    final fw = image.width / safeFrames;
    final fh = image.height.toDouble();
    final src = Rect.fromLTWH(frameIndex * fw, 0, fw, fh);
    final dst = Offset.zero & size;
    final paint = Paint()
      ..filterQuality = FilterQuality.medium
      ..isAntiAlias = true;
    canvas.drawImageRect(image, src, dst, paint);
  }

  @override
  bool shouldRepaint(covariant _SpriteFramePainter oldDelegate) {
    return oldDelegate.image != image ||
        oldDelegate.frameIndex != frameIndex ||
        oldDelegate.frameCount != frameCount;
  }
}

/// 6 套节日矢量头饰（仅绘制帽饰/发饰本身，搭配开源 `whale-girl` 精灵图使用）。
class _FestivalHatPainter extends CustomPainter {
  const _FestivalHatPainter({required this.themeId});

  final String themeId;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    switch (themeId) {
      case 'christmas':
        // 经典圣诞红帽 + 白绒边 + 小绒球
        final hatPath = Path()
          ..moveTo(w * 0.16, h * 0.82)
          ..quadraticBezierTo(w * 0.45, h * 0.02, w * 0.86, h * 0.32)
          ..quadraticBezierTo(w * 0.72, h * 0.62, w * 0.80, h * 0.82)
          ..close();
        canvas.drawPath(
          hatPath,
          Paint()..color = const Color(0xFFDC2626),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.10, h * 0.74, w * 0.74, h * 0.24),
            Radius.circular(h * 0.12),
          ),
          Paint()..color = Colors.white,
        );
        canvas.drawCircle(
          Offset(w * 0.87, h * 0.34),
          h * 0.16,
          Paint()..color = Colors.white,
        );

      case 'spring_festival':
        // 春节祥云小红帽 + 金色顶珠
        final cap = Path()
          ..moveTo(w * 0.18, h * 0.86)
          ..quadraticBezierTo(w * 0.50, h * 0.10, w * 0.82, h * 0.86)
          ..close();
        canvas.drawPath(cap, Paint()..color = const Color(0xFFB91C1C));
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.15, h * 0.76, w * 0.70, h * 0.22),
            Radius.circular(h * 0.10),
          ),
          Paint()..color = const Color(0xFFF59E0B),
        );
        canvas.drawCircle(
          Offset(w * 0.50, h * 0.28),
          h * 0.14,
          Paint()..color = const Color(0xFFFBBF24),
        );

      case 'sakura':
        // 樱花五瓣发饰
        final center = Offset(w * 0.66, h * 0.58);
        final petalPaint = Paint()..color = const Color(0xFFF9A8D4);
        for (var i = 0; i < 5; i++) {
          final a = i * 2 * math.pi / 5;
          canvas.drawCircle(
            center + Offset(math.cos(a) * h * 0.22, math.sin(a) * h * 0.22),
            h * 0.17,
            petalPaint,
          );
        }
        canvas.drawCircle(
          center,
          h * 0.11,
          Paint()..color = const Color(0xFFFDE047),
        );

      case 'mid_autumn':
        // 中秋玉兔耳 + 金色小满月
        final earPaint = Paint()..color = const Color(0xFFFFFBEB);
        final innerPaint = Paint()..color = const Color(0xFFFDA4AF);
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(w * 0.34, h * 0.48),
            width: w * 0.20,
            height: h * 0.84,
          ),
          earPaint,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(w * 0.34, h * 0.52),
            width: w * 0.10,
            height: h * 0.52,
          ),
          innerPaint,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(w * 0.66, h * 0.48),
            width: w * 0.20,
            height: h * 0.84,
          ),
          earPaint,
        );
        canvas.drawOval(
          Rect.fromCenter(
            center: Offset(w * 0.66, h * 0.52),
            width: w * 0.10,
            height: h * 0.52,
          ),
          innerPaint,
        );
        canvas.drawCircle(
          Offset(w * 0.50, h * 0.78),
          h * 0.16,
          Paint()..color = const Color(0xFFFBBF24),
        );

      case 'halloween':
        // 万圣节女巫尖顶帽 + 橙色缎带
        final cone = Path()
          ..moveTo(w * 0.22, h * 0.78)
          ..lineTo(w * 0.52, h * 0.04)
          ..lineTo(w * 0.78, h * 0.78)
          ..close();
        canvas.drawPath(cone, Paint()..color = const Color(0xFF312E81));
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.06, h * 0.76, w * 0.88, h * 0.18),
            Radius.circular(h * 0.09),
          ),
          Paint()..color = const Color(0xFF1E1B4B),
        );
        canvas.drawRect(
          Rect.fromLTWH(w * 0.26, h * 0.64, w * 0.48, h * 0.13),
          Paint()..color = const Color(0xFFF97316),
        );

      case 'birthday':
        // 生日金色小皇冠 + 彩珠
        final crown = Path()
          ..moveTo(w * 0.20, h * 0.86)
          ..lineTo(w * 0.24, h * 0.26)
          ..lineTo(w * 0.40, h * 0.54)
          ..lineTo(w * 0.50, h * 0.16)
          ..lineTo(w * 0.60, h * 0.54)
          ..lineTo(w * 0.76, h * 0.26)
          ..lineTo(w * 0.80, h * 0.86)
          ..close();
        canvas.drawPath(crown, Paint()..color = const Color(0xFFF59E0B));
        canvas.drawCircle(
          Offset(w * 0.50, h * 0.16),
          h * 0.11,
          Paint()..color = const Color(0xFFF43F5E),
        );
        canvas.drawCircle(
          Offset(w * 0.24, h * 0.26),
          h * 0.09,
          Paint()..color = const Color(0xFF38BDF8),
        );
        canvas.drawCircle(
          Offset(w * 0.76, h * 0.26),
          h * 0.09,
          Paint()..color = const Color(0xFF34D399),
        );
    }
  }

  @override
  bool shouldRepaint(covariant _FestivalHatPainter oldDelegate) =>
      oldDelegate.themeId != themeId;
}

/// 可自由拖拽、自动贴边吸附、支持一键贴边半隐藏的原生悬浮大肥鱼挂件。
class FloatingSpiritPetOverlay extends StatefulWidget {
  const FloatingSpiritPetOverlay({
    super.key,
    required this.spriteCache,
    required this.petState,
    required this.baseAnimState,
    this.transientAnimState,
    this.bubbleText,
    this.isVisible = true,
    required this.onTapOpenSheet,
    required this.onDoubleTapPat,
  });

  final PetSpriteCache spriteCache;
  final PetState petState;
  final String baseAnimState;
  final String? transientAnimState;
  final String? bubbleText;
  final bool isVisible;
  final VoidCallback onTapOpenSheet;
  final VoidCallback onDoubleTapPat;

  @override
  State<FloatingSpiritPetOverlay> createState() =>
      _FloatingSpiritPetOverlayState();
}

class _FloatingSpiritPetOverlayState extends State<FloatingSpiritPetOverlay> {
  bool _initialized = false;
  double _x = 0;
  double _y = 0;
  bool _dragging = false;
  bool _dockedRight = true;
  bool _tucked = false;

  static const double _petSize = 74.0;
  static const double _overlayPad = 6.0;
  static const double _overlaySize = _petSize + _overlayPad * 2;

  void _ensureInitialPos(Size screen) {
    if (_initialized) return;
    _initialized = true;
    _x = (screen.width - _overlaySize - 4)
        .clamp(4.0, math.max(4.0, screen.width - _overlaySize));
    _y = (screen.height - 190).clamp(96.0, screen.height - 160);
    _dockedRight = true;
  }

  @override
  Widget build(BuildContext context) {
    MobileTheme.watch(context);
    final media = MediaQuery.of(context);
    // 被子页面遮盖或软键盘弹起时自动暂时卸载挂件，彻底零 GPU 动画空耗且绝不遮挡输入
    if (!widget.isVisible || media.viewInsets.bottom > 80) {
      return const SizedBox.shrink();
    }
    final screen = media.size;
    _ensureInitialPos(screen);

    final minY = media.padding.top + 64.0;
    final maxY = math.max(minY + 40, screen.height - media.padding.bottom - 132.0);
    final clampedY = _y.clamp(minY, maxY);

    final festivalId = resolveActivePetFestival(widget.petState.config);
    final effectiveAnim = _dragging
        ? 'drag'
        : (widget.transientAnimState ?? widget.baseAnimState);

    if (_tucked) {
      // 贴边半隐藏胶囊（支持直接上下拖动调整高度，点一下展开，绝不遮挡阅读或输入）
      return Positioned(
        top: clampedY + 14,
        right: _dockedRight ? 0 : null,
        left: _dockedRight ? null : 0,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => setState(() => _tucked = false),
          onVerticalDragUpdate: (details) {
            setState(() {
              _y = (_y + details.delta.dy).clamp(minY, maxY);
            });
          },
          child: Container(
            width: 30,
            height: 48,
            decoration: BoxDecoration(
              color: MobileTheme.bgCard.withValues(alpha: 0.94),
              borderRadius: _dockedRight
                  ? const BorderRadius.horizontal(left: Radius.circular(14))
                  : const BorderRadius.horizontal(right: Radius.circular(14)),
              border: Border.all(color: MobileTheme.border, width: 0.9),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.10),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('🐳', style: TextStyle(fontSize: 14)),
                Icon(
                  _dockedRight
                      ? Icons.chevron_left_rounded
                      : Icons.chevron_right_rounded,
                  size: 14,
                  color: MobileTheme.textMuted,
                ),
              ],
            ),
          ),
        ),
      );
    }

    final double clampedX =
        _x.clamp(4.0, math.max(4.0, screen.width - _overlaySize - 4)).toDouble();
    final bubble = widget.bubbleText?.trim() ?? '';
    final showBubble = bubble.isNotEmpty &&
        widget.petState.config.bubbleEnabled &&
        !_dragging;

    return Positioned(
      left: clampedX,
      top: clampedY,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (showBubble)
            Positioned(
              bottom: _overlaySize + 4,
              right: _dockedRight ? 0 : null,
              left: _dockedRight ? null : 0,
              child: GestureDetector(
                onTap: widget.onTapOpenSheet,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 210),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6.5,
                    ),
                    decoration: BoxDecoration(
                      color: MobileTheme.bgCard.withValues(alpha: 0.96),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: MobileTheme.border),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.10),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Text(
                      bubble,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        height: 1.35,
                        color: MobileTheme.text,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          SizedBox(
            width: _overlaySize,
            height: _overlaySize,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: _overlayPad,
                  top: _overlayPad,
                  child: GestureDetector(
                    onTap: widget.onTapOpenSheet,
                    onDoubleTap: () {
                      HapticFeedback.lightImpact();
                      widget.onDoubleTapPat();
                    },
                    onLongPress: () {
                      HapticFeedback.selectionClick();
                      setState(() => _tucked = true);
                    },
                    onPanStart: (_) => setState(() => _dragging = true),
                    onPanUpdate: (details) {
                      setState(() {
                        _x = (_x + details.delta.dx)
                            .clamp(-12.0, screen.width - _overlaySize + 12.0);
                        _y = (_y + details.delta.dy).clamp(minY, maxY);
                      });
                    },
                    onPanEnd: (_) {
                      final centerX = _x + _overlaySize / 2;
                      final snapRight = centerX >= screen.width / 2;
                      // 如果拖得非常贴边（超出边缘），直接顺滑收起贴边隐藏
                      final shouldTuck =
                          _x < -4.0 || (_x + _overlaySize) > (screen.width + 4.0);
                      setState(() {
                        _dragging = false;
                        _dockedRight = snapRight;
                        _x = snapRight ? (screen.width - _overlaySize - 4) : 4;
                        if (shouldTuck) _tucked = true;
                      });
                    },
                    child: WhaleGirlSpriteView(
                      spriteCache: widget.spriteCache,
                      animState: effectiveAnim,
                      festivalId: festivalId,
                      size: _petSize,
                      flipX: !_dockedRight,
                    ),
                  ),
                ),
                // 右上角一键贴边收起按钮：位于 Stack 边界内、独立于灵宠双击竞技场，34×34 完整可命中热区
                Positioned(
                  top: 0,
                  right: _dockedRight ? 0 : null,
                  left: _dockedRight ? null : 0,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _tucked = true);
                    },
                    child: SizedBox(
                      width: 34,
                      height: 34,
                      child: Center(
                        child: Container(
                          width: 20,
                          height: 20,
                          decoration: BoxDecoration(
                            color: MobileTheme.bgCard.withValues(alpha: 0.92),
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: MobileTheme.border,
                              width: 0.8,
                            ),
                          ),
                          child: Icon(
                            _dockedRight
                                ? Icons.chevron_right_rounded
                                : Icons.chevron_left_rounded,
                            size: 13,
                            color: MobileTheme.textMuted,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
