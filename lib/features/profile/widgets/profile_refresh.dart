import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/widgets/omnime_refresh_pill.dart';

class ProfileRefresh extends StatefulWidget {
  const ProfileRefresh({
    super.key,
    required this.child,
    required this.onRefresh,
  });
  final Widget child;
  final Future<void> Function() onRefresh;

  @override
  State<ProfileRefresh> createState() => _ProfileRefreshState();
}

class _ProfileRefreshState extends State<ProfileRefresh> {
  static const _threshold = 68.0;
  final _pull = ValueNotifier<double>(0);
  bool _busy = false;
  bool _armed = false;

  @override
  void dispose() {
    _pull.dispose();
    super.dispose();
  }

  bool _track(ScrollNotification n) {
    if (n.depth != 0 || _busy) return false;
    if (n is ScrollUpdateNotification && n.dragDetails != null) {
      _pull.value = (-n.metrics.pixels).clamp(0.0, 140.0);
      if (!_armed && _pull.value >= _threshold) {
        _armed = true;
        HapticFeedback.mediumImpact();
      } else if (_pull.value < _threshold * .72) {
        _armed = false;
      }
    }
    return false;
  }

  Future<void> _release({bool cancelled = false}) async {
    final refresh = _armed && !cancelled && !_busy;
    _armed = false;
    _pull.value = 0;
    if (!refresh) return;
    setState(() => _busy = true);
    try {
      await Future.wait([
        widget.onRefresh(),
        Future<void>.delayed(const Duration(milliseconds: 650)),
      ]);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      Listener(
        onPointerUp: (_) => _release(),
        onPointerCancel: (_) => _release(cancelled: true),
        child: NotificationListener<ScrollNotification>(
          onNotification: _track,
          child: widget.child,
        ),
      ),
      OmnimeRefreshGlassPill(
        pullOffsetListenable: _pull,
        triggerOffset: _threshold,
        isRefreshing: _busy,
      ),
    ],
  );
}
