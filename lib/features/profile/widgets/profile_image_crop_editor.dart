import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/omnime_colors.dart';
import '../../streak/widgets/community.dart' show ice, ink, muted;

const int kMaxCropInputBytes = 20 * 1024 * 1024;
const double kMaxCropScale = 4.0;

/// Scale factor so a [src] image fully covers a [viewport] box.
double coverBaseScale(Size src, Size viewport) {
  if (src.width <= 0 || src.height <= 0) return 1.0;
  return math.max(viewport.width / src.width, viewport.height / src.height);
}

/// Clamps pan [offset] so the scaled image always covers the entire [viewport].
Offset clampCoverOffset({
  required Size src,
  required Size viewport,
  required double scale,
  required Offset offset,
}) {
  final displayScale = coverBaseScale(src, viewport) * scale.clamp(1.0, kMaxCropScale);
  final maxDx = math.max(0.0, (src.width * displayScale - viewport.width) / 2.0);
  final maxDy = math.max(0.0, (src.height * displayScale - viewport.height) / 2.0);
  return Offset(
    offset.dx.clamp(-maxDx, maxDx),
    offset.dy.clamp(-maxDy, maxDy),
  );
}

/// Returns the exact source-pixel rect currently visible inside [viewport].
Rect computeCoverCropRect({
  required Size src,
  required Size viewport,
  required double scale,
  required Offset offset,
}) {
  final safeScale = scale.clamp(1.0, kMaxCropScale);
  final clamped = clampCoverOffset(
    src: src,
    viewport: viewport,
    scale: safeScale,
    offset: offset,
  );
  final displayScale = coverBaseScale(src, viewport) * safeScale;
  final displayW = src.width * displayScale;
  final displayH = src.height * displayScale;
  final imageLeft = (viewport.width - displayW) / 2.0 + clamped.dx;
  final imageTop = (viewport.height - displayH) / 2.0 + clamped.dy;

  final cropW = (viewport.width / displayScale).clamp(1.0, src.width);
  final cropH = (viewport.height / displayScale).clamp(1.0, src.height);
  final cropLeft = ((-imageLeft) / displayScale).clamp(0.0, src.width - cropW);
  final cropTop = ((-imageTop) / displayScale).clamp(0.0, src.height - cropH);
  return Rect.fromLTWH(cropLeft, cropTop, cropW, cropH);
}

/// Opens a full-screen pan/zoom crop editor and returns cropped PNG bytes, or `null` if cancelled.
Future<Uint8List?> showProfileImageCropEditor(
  BuildContext context, {
  required Uint8List sourceBytes,
  required bool isCircle,
  required int outputWidth,
  required int outputHeight,
  required String title,
  String? hint,
}) {
  return Navigator.of(context, rootNavigator: true).push<Uint8List>(
    MaterialPageRoute<Uint8List>(
      fullscreenDialog: true,
      builder: (_) => ProfileImageCropEditor(
        sourceBytes: sourceBytes,
        isCircle: isCircle,
        outputWidth: outputWidth,
        outputHeight: outputHeight,
        title: title,
        hint: hint,
      ),
    ),
  );
}

class ProfileImageCropEditor extends StatefulWidget {
  const ProfileImageCropEditor({
    super.key,
    required this.sourceBytes,
    required this.isCircle,
    required this.outputWidth,
    required this.outputHeight,
    required this.title,
    this.hint,
  });

  final Uint8List sourceBytes;
  final bool isCircle;
  final int outputWidth;
  final int outputHeight;
  final String title;
  final String? hint;

  @override
  State<ProfileImageCropEditor> createState() => _ProfileImageCropEditorState();
}

class _ProfileImageCropEditorState extends State<ProfileImageCropEditor> {
  ui.Image? _image;
  String? _loadError;
  bool _exporting = false;
  bool _interacting = false;

  double _scale = 1.0;
  Offset _offset = Offset.zero;
  double _startScale = 1.0;
  Offset _startOffset = Offset.zero;
  Offset _startFocal = Offset.zero;

  Size _lastViewport = Size.zero;

  @override
  void initState() {
    super.initState();
    unawaited(_decodeImage());
  }

  Future<void> _decodeImage() async {
    if (widget.sourceBytes.isEmpty ||
        widget.sourceBytes.lengthInBytes > kMaxCropInputBytes) {
      if (mounted) {
        setState(() => _loadError = 'Ukuran gambar terlalu besar atau kosong.');
      }
      return;
    }
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(widget.sourceBytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final srcW = descriptor.width;
      final srcH = descriptor.height;
      if (srcW <= 0 ||
          srcH <= 0 ||
          srcW > 8192 ||
          srcH > 8192 ||
          srcW * srcH > 40000000) {
        if (mounted) {
          setState(
            () => _loadError = 'Dimensi gambar terlalu besar. Pilih file lain.',
          );
        }
        return;
      }
      const maxDecodeSide = 2048;
      int? targetW;
      int? targetH;
      if (srcW > maxDecodeSide || srcH > maxDecodeSide) {
        if (srcW >= srcH) {
          targetW = maxDecodeSide;
        } else {
          targetH = maxDecodeSide;
        }
      }
      codec = await descriptor.instantiateCodec(
        targetWidth: targetW,
        targetHeight: targetH,
      );
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() => _image = frame.image);
    } catch (_) {
      if (mounted) {
        setState(() => _loadError = 'Gambar tidak bisa dibaca. Coba file lain.');
      }
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  @override
  void dispose() {
    _image?.dispose();
    _image = null;
    super.dispose();
  }

  Size _viewportFor(BoxConstraints constraints) {
    final maxW = math.max(120.0, constraints.maxWidth - (widget.isCircle ? 48.0 : 28.0));
    final maxH = math.max(120.0, constraints.maxHeight - 48.0);
    final aspect = widget.outputWidth / widget.outputHeight;
    if (maxW / maxH > aspect) {
      return Size(maxH * aspect, maxH);
    }
    return Size(maxW, maxW / aspect);
  }

  Size get _srcSize {
    final img = _image;
    if (img == null) return Size.zero;
    return Size(img.width.toDouble(), img.height.toDouble());
  }

  void _applyScale(double nextScale) {
    final img = _image;
    if (img == null || _lastViewport.isEmpty) return;
    final clampedScale = nextScale.clamp(1.0, kMaxCropScale);
    setState(() {
      _scale = clampedScale;
      _offset = clampCoverOffset(
        src: _srcSize,
        viewport: _lastViewport,
        scale: clampedScale,
        offset: _offset,
      );
    });
  }

  void _resetTransform() {
    HapticFeedback.selectionClick();
    setState(() {
      _scale = 1.0;
      _offset = Offset.zero;
    });
  }

  void _onDoubleTap() {
    HapticFeedback.selectionClick();
    _applyScale(_scale > 1.25 ? 1.0 : 2.0);
  }

  void _onScaleStart(ScaleStartDetails details) {
    _startScale = _scale;
    _startOffset = _offset;
    _startFocal = details.focalPoint;
    if (!_interacting) setState(() => _interacting = true);
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_image == null || _lastViewport.isEmpty) return;
    final nextScale = (_startScale * details.scale).clamp(1.0, kMaxCropScale);
    final ratio = nextScale / _startScale;
    final delta = details.focalPoint - _startFocal;
    final rawOffset = Offset(
      _startOffset.dx * ratio + delta.dx,
      _startOffset.dy * ratio + delta.dy,
    );
    setState(() {
      _scale = nextScale;
      _offset = clampCoverOffset(
        src: _srcSize,
        viewport: _lastViewport,
        scale: nextScale,
        offset: rawOffset,
      );
    });
  }

  void _onScaleEnd(ScaleEndDetails _) {
    if (_interacting) setState(() => _interacting = false);
  }

  Future<void> _applyCrop() async {
    final img = _image;
    if (img == null || _exporting || _lastViewport.isEmpty) return;
    HapticFeedback.lightImpact();
    setState(() => _exporting = true);

    ui.Picture? picture;
    ui.Image? cropped;
    try {
      final cropRect = computeCoverCropRect(
        src: _srcSize,
        viewport: _lastViewport,
        scale: _scale,
        offset: _offset,
      );
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      final dst = Rect.fromLTWH(
        0,
        0,
        widget.outputWidth.toDouble(),
        widget.outputHeight.toDouble(),
      );
      canvas.drawImageRect(
        img,
        cropRect,
        dst,
        Paint()..filterQuality = FilterQuality.high,
      );
      picture = recorder.endRecording();
      cropped = await picture.toImage(widget.outputWidth, widget.outputHeight);
      final data = await cropped.toByteData(format: ui.ImageByteFormat.png);
      if (!mounted) return;
      if (data == null) {
        setState(() => _loadError = 'Gagal memproses potongan gambar.');
        return;
      }
      Navigator.of(context).pop(data.buffer.asUint8List());
    } catch (_) {
      if (mounted) {
        setState(() => _loadError = 'Gagal memproses potongan gambar.');
      }
    } finally {
      cropped?.dispose();
      picture?.dispose();
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final hintText =
        widget.hint ??
        (widget.isCircle
            ? 'Geser dan perbesar untuk memposisikan foto di lingkaran.'
            : 'Geser dan perbesar untuk mengatur posisi banner.');

    return Scaffold(
      backgroundColor: OmnimeColors.obsidian,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  TextButton(
                    onPressed: _exporting
                        ? null
                        : () => Navigator.of(context).pop(),
                    child: Text('Batal', style: ink(14, muted)),
                  ),
                  Expanded(
                    child: Text(
                      widget.title,
                      textAlign: TextAlign.center,
                      style: ink(17, Colors.white, FontWeight.w700),
                    ),
                  ),
                  FilledButton(
                    onPressed: (_image == null || _exporting) ? null : _applyCrop,
                    style: FilledButton.styleFrom(
                      backgroundColor: OmnimeColors.primaryBlue,
                      foregroundColor: Colors.white,
                      minimumSize: const Size(88, 38),
                      shape: const StadiumBorder(),
                    ),
                    child: _exporting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Terapkan',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loadError != null && _image == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _loadError!,
                          textAlign: TextAlign.center,
                          style: ink(14, OmnimeColors.dangerText),
                        ),
                      ),
                    )
                  : _image == null
                  ? const Center(
                      child: CircularProgressIndicator(
                        color: OmnimeColors.primaryBlue,
                      ),
                    )
                  : LayoutBuilder(
                      builder: (context, constraints) {
                        final viewport = _viewportFor(constraints);
                        _lastViewport = viewport;
                        final src = _srcSize;
                        final clamped = clampCoverOffset(
                          src: src,
                          viewport: viewport,
                          scale: _scale,
                          offset: _offset,
                        );
                        final displayScale =
                            coverBaseScale(src, viewport) * _scale;
                        final displayW = src.width * displayScale;
                        final displayH = src.height * displayScale;
                        final vpLeft =
                            (constraints.maxWidth - viewport.width) / 2.0;
                        final vpTop =
                            (constraints.maxHeight - viewport.height) / 2.0;
                        final imgLeft =
                            vpLeft + (viewport.width - displayW) / 2.0 + clamped.dx;
                        final imgTop =
                            vpTop + (viewport.height - displayH) / 2.0 + clamped.dy;

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onDoubleTap: _onDoubleTap,
                          onScaleStart: _onScaleStart,
                          onScaleUpdate: _onScaleUpdate,
                          onScaleEnd: _onScaleEnd,
                          child: ClipRect(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                Positioned(
                                  left: imgLeft,
                                  top: imgTop,
                                  width: displayW,
                                  height: displayH,
                                  child: RawImage(
                                    image: _image,
                                    fit: BoxFit.fill,
                                    filterQuality: FilterQuality.medium,
                                  ),
                                ),
                                IgnorePointer(
                                  child: CustomPaint(
                                    painter: _CropMaskPainter(
                                      viewportRect: Rect.fromLTWH(
                                        vpLeft,
                                        vpTop,
                                        viewport.width,
                                        viewport.height,
                                      ),
                                      isCircle: widget.isCircle,
                                      showGrid: _interacting && !widget.isCircle,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      const Icon(LucideIcons.zoom_out, size: 16, color: muted),
                      Expanded(
                        child: Slider(
                          value: _scale,
                          min: 1.0,
                          max: kMaxCropScale,
                          activeColor: OmnimeColors.primaryBlue,
                          inactiveColor: Colors.white24,
                          onChanged: _image == null ? null : _applyScale,
                        ),
                      ),
                      const Icon(LucideIcons.zoom_in, size: 16, color: muted),
                      const SizedBox(width: 6),
                      TextButton(
                        onPressed:
                            (_image == null ||
                                (_scale == 1.0 && _offset == Offset.zero))
                            ? null
                            : _resetTransform,
                        child: Text('Reset', style: ink(13, ice)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    hintText,
                    textAlign: TextAlign.center,
                    style: ink(12.5, muted, FontWeight.w400),
                  ),
                  if (_loadError != null && _image != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      _loadError!,
                      textAlign: TextAlign.center,
                      style: ink(12, OmnimeColors.dangerText),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CropMaskPainter extends CustomPainter {
  const _CropMaskPainter({
    required this.viewportRect,
    required this.isCircle,
    required this.showGrid,
  });

  final Rect viewportRect;
  final bool isCircle;
  final bool showGrid;

  @override
  void paint(Canvas canvas, Size size) {
    final full = Path()..addRect(Offset.zero & size);
    final hole = Path();
    if (isCircle) {
      hole.addOval(viewportRect);
    } else {
      hole.addRRect(
        RRect.fromRectAndRadius(viewportRect, const Radius.circular(16)),
      );
    }
    final mask = Path.combine(PathOperation.difference, full, hole);
    canvas.drawPath(
      mask,
      Paint()..color = Colors.black.withValues(alpha: 0.68),
    );

    final borderPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..color = Colors.white.withValues(alpha: 0.72);
    if (isCircle) {
      canvas.drawOval(viewportRect, borderPaint);
    } else {
      canvas.drawRRect(
        RRect.fromRectAndRadius(viewportRect, const Radius.circular(16)),
        borderPaint,
      );
    }

    if (showGrid) {
      final gridPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = Colors.white.withValues(alpha: 0.28);
      for (var i = 1; i <= 2; i++) {
        final x = viewportRect.left + viewportRect.width * i / 3;
        final y = viewportRect.top + viewportRect.height * i / 3;
        canvas.drawLine(
          Offset(x, viewportRect.top),
          Offset(x, viewportRect.bottom),
          gridPaint,
        );
        canvas.drawLine(
          Offset(viewportRect.left, y),
          Offset(viewportRect.right, y),
          gridPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CropMaskPainter oldDelegate) =>
      oldDelegate.viewportRect != viewportRect ||
      oldDelegate.isCircle != isCircle ||
      oldDelegate.showGrid != showGrid;
}
